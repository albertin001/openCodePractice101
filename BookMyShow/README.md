# BookMyShow — System Design: Domain Entities and Database Schema

## Original question

> User  
> Movie  
> City  
> Theatre  
> Screen  
> Seat  
> Show  
> ShowSeat  
> Booking  
> Payment
>
> Explain these entities/schemas with the context of BookMyShow.

## 1. Overview

In a BookMyShow-style movie-ticketing system, these ten entities represent the core domain model for discovering movies, selecting theatres, reserving seats, creating bookings and processing payments.

The major architectural distinction is between **physical infrastructure** (Theatre, Screen, Seat) and **time-dependent inventory** (Show, ShowSeat). Booking and Payment represent the commercial and financial transactions respectively.

This is an educational system-design proposal, not a claim about BookMyShow's proprietary internal database.

### Companion code

- [schema.sql](schema.sql): PostgreSQL DDL for all ten entities, constraints, indexes, atomic multi-seat reservation function, and an example of its use. The SQL targets PostgreSQL 14+ and is intended for a fresh practice database.

## 2. Entity relationship diagram (ERD)

```mermaid
erDiagram
    CITY ||--o{ THEATRE : contains
    THEATRE ||--o{ SCREEN : contains
    SCREEN ||--o{ SEAT : contains
    SCREEN ||--o{ SHOW : hosts
    MOVIE ||--o{ SHOW : screened_in
    SHOW ||--o{ SHOW_SEAT : has_inventory
    SEAT ||--o{ SHOW_SEAT : becomes_inventory
    APP_USER ||--o{ BOOKING : creates
    SHOW ||--o{ BOOKING : receives
    BOOKING o|--o{ SHOW_SEAT : currently_reserves
    BOOKING ||--o{ PAYMENT : has_attempts
```

A ShowSeat references exactly one physical Seat and one Show. It may currently belong to zero or one Booking. A Booking may reserve several ShowSeats. In the core model this is a current allocation, not a permanent purchase-history record.

## 3. Individual entities and schemas

PK = primary key, FK = foreign key, UQ = unique constraint. Logical enums below are represented in the SQL implementation using CHECK constraints. Timestamps for business events use a timezone-aware type (TIMESTAMPTZ).

### 3.1 User

Represents a customer who uses the platform to search for movies and purchase tickets. The physical table is named `app_user` to avoid a SQL keyword collision.

| Column | Data type | Constraint / purpose |
|---|---|---|
| user_id | BIGINT | PK |
| name | VARCHAR(100) | NOT NULL |
| email | VARCHAR(255) | UQ; optional if phone is provided |
| phone | VARCHAR(20) | UQ; optional if email is provided |
| password_hash | VARCHAR(255) | Store a hash, never plaintext; optional for passwordless login |
| status | VARCHAR(20) | ACTIVE, BLOCKED |
| created_at | TIMESTAMPTZ | Account creation |

**Relationship:** One User can have many Bookings.

### 3.2 Movie

Represents movie-related metadata, independent of where or when the movie is screened.

| Column | Data type | Constraint / purpose |
|---|---|---|
| movie_id | BIGINT | PK |
| title | VARCHAR(255) | NOT NULL |
| description | TEXT | Synopsis |
| duration_minutes | INT | Positive runtime |
| release_date | DATE | Release date |
| certification | VARCHAR(20) | Age/content classification |
| original_language | VARCHAR(50) | Original movie language |
| poster_url | VARCHAR(512) | Poster metadata |
| trailer_url | VARCHAR(512) | Trailer metadata |
| created_at | TIMESTAMPTZ | Record creation |

Example: A movie has a runtime of 165 minutes and is available in several languages and formats.

**Relationship:** One Movie can have many Shows across multiple theatres and cities.

A production-grade design can normalize genres, cast, languages and available movie formats into separate tables.

### 3.3 City

Represents a geographical market where theatres are available.

| Column | Data type | Constraint / purpose |
|---|---|---|
| city_id | BIGINT | PK |
| name | VARCHAR(100) | City name |
| state | VARCHAR(100) | State / region |
| country | VARCHAR(100) | Country |
| latitude | DECIMAL(9,6) | Geographic coordinate |
| longitude | DECIMAL(9,6) | Geographic coordinate |
| timezone | VARCHAR(50) | IANA time zone, e.g. Asia/Kolkata |
| is_active | BOOLEAN | Discovery availability |

Examples: Durgapur, Asansol, Kolkata, Bengaluru.

**Relationship:** One City can have many Theatres.

### 3.4 Theatre

Represents a physical cinema establishment that contains one or more screens.

| Column | Data type | Constraint / purpose |
|---|---|---|
| theatre_id | BIGINT | PK |
| city_id | BIGINT | FK → City |
| name | VARCHAR(255) | Theatre name |
| address | TEXT | Physical address |
| latitude | DECIMAL(9,6) | Geographic coordinate |
| longitude | DECIMAL(9,6) | Geographic coordinate |
| status | VARCHAR(20) | ACTIVE, INACTIVE |
| created_at | TIMESTAMPTZ | Record creation |

**Relationships:** Many Theatres belong to one City; one Theatre contains many Screens.

### 3.5 Screen

Represents an individual auditorium within a theatre. For example, a multiplex may have five independent screens, each running different movies at different times and each with its own seating arrangement.

| Column | Data type | Constraint / purpose |
|---|---|---|
| screen_id | BIGINT | PK |
| theatre_id | BIGINT | FK → Theatre |
| name | VARCHAR(100) | Auditorium name |
| screen_type | VARCHAR(50) | 2D, IMAX, Dolby Cinema, etc. |
| status | VARCHAR(20) | ACTIVE, INACTIVE |

**Relationships:** One Screen contains many Seats and hosts many Shows over time.

### 3.6 Seat

Represents a permanent physical seat inside a screen.

| Column | Data type | Constraint / purpose |
|---|---|---|
| seat_id | BIGINT | PK |
| screen_id | BIGINT | FK → Screen |
| row_label | VARCHAR(10) | e.g. A |
| seat_number | INT | e.g. 7 |
| seat_type | VARCHAR(20) | REGULAR, PREMIUM, VIP, RECLINER |
| is_active | BOOLEAN | Whether physical seat is usable |

**Unique constraint:** (screen_id, row_label, seat_number).

Example seating arrangement:

| Row | Category | Seats |
|---|---|---|
| A–C | Regular | 1–10 in each row |
| D | Premium | 1–10 |
| E | Recliner | 1–10 |

**Important:** The Seat entity should not contain an `is_booked` field. A physical seat can be booked for a morning show but available for an evening show. Booking status belongs to ShowSeat.

### 3.7 Show

Represents a particular screening of a movie on a screen during a specific time interval. The physical table is named `movie_show` for clarity.

| Column | Data type | Constraint / purpose |
|---|---|---|
| show_id | BIGINT | PK |
| movie_id | BIGINT | FK → Movie |
| screen_id | BIGINT | FK → Screen |
| start_time | TIMESTAMPTZ | Screening starts |
| end_time | TIMESTAMPTZ | Screening ends |
| language | VARCHAR(50) | Spoken/dubbed language |
| format | VARCHAR(20) | 2D, 3D, IMAX, IMAX_3D, etc. |
| status | VARCHAR(20) | SCHEDULED, CANCELLED, COMPLETED |
| created_at | TIMESTAMPTZ | Creation time |

Example:

| Show ID | Movie | Screen | Start time |
|---|---|---|---|
| 501 | Movie A | Screen 1 | 10:00 AM |
| 502 | Movie A | Screen 1 | 2:00 PM |
| 503 | Movie B | Screen 1 | 6:00 PM |
| 504 | Movie A | Screen 2 | 10:30 AM |

The system must prevent overlapping shows on the same screen, accounting for cleaning and preparation time. The sample SQL uses a GiST exclusion constraint for overlapping non-cancelled intervals; include turnaround time in the scheduled occupancy interval when applying that design.

**Relationship:** One Show has many ShowSeats.

### 3.8 ShowSeat — the most important entity

Represents the availability, reservation status and price of a physical seat for a particular show.

| Column | Data type | Constraint / purpose |
|---|---|---|
| show_seat_id | BIGINT | PK |
| show_id | BIGINT | FK → Show |
| seat_id | BIGINT | FK → Seat |
| screen_id | BIGINT | Ensures the physical seat belongs to the show's screen |
| booking_id | BIGINT | Nullable FK → Booking; current allocation |
| price | NUMERIC(10,2) | Per-show ticket price |
| status | VARCHAR(20) | AVAILABLE, LOCKED, BOOKED, BLOCKED |
| locked_until | TIMESTAMPTZ | Expiry for temporary reservation |
| version | BIGINT | Incremented on changes; supports optimistic concurrency |
| updated_at | TIMESTAMPTZ | Last update |

**Unique constraint:** (show_id, seat_id).

The sample schema also uses composite foreign keys to prevent a ShowSeat from referencing a seat in the wrong screen or a booking for a different show.

#### Why do we need both Seat and ShowSeat?

Consider a screen with 200 physical seats and four shows per day.

| Entity | Number of records |
|---|---:|
| Screen | 1 |
| Seat | 200 |
| Show | 4 |
| ShowSeat | 800 |

The same physical seat, A7 (seat_id = 107), can have different availability and pricing in four shows:

| Show time | Status | Price (INR) |
|---|---|---:|
| 10 AM | BOOKED | 180 |
| 2 PM | AVAILABLE | 220 |
| 6 PM | LOCKED | 300 |
| 10 PM | AVAILABLE | 250 |

The price of the same seat can differ across shows.

For an illustrative selection UI, the 6 PM show can offer regular seats at INR 200, premium seats at INR 300 and recliners at INR 450. Selecting A1 and D1 totals INR 500 before any fees or tax. A client-side selection is only a preference: a server-side reservation is required to guarantee availability.

### 3.9 Booking

Represents a ticket reservation made by a user for a particular show. One Booking can contain multiple ShowSeats.

| Column | Data type | Constraint / purpose |
|---|---|---|
| booking_id | BIGINT | PK |
| booking_reference | VARCHAR(50) | UQ, public reference |
| user_id | BIGINT | FK → User |
| show_id | BIGINT | FK → Show |
| ticket_amount | NUMERIC(10,2) | Sum of seat prices at purchase |
| convenience_fee | NUMERIC(10,2) | Booking fee |
| tax_amount | NUMERIC(10,2) | Tax |
| discount_amount | NUMERIC(10,2) | Discount |
| total_amount | NUMERIC(10,2) | Ticket amount + fee + tax − discount |
| status | VARCHAR(20) | Booking lifecycle |
| expires_at | TIMESTAMPTZ | Reservation deadline |
| created_at | TIMESTAMPTZ | Creation time |
| confirmed_at | TIMESTAMPTZ | Confirmation time |

#### Booking lifecycle

```mermaid
stateDiagram-v2
    [*] --> PENDING
    PENDING --> PAYMENT_PENDING
    PENDING --> EXPIRED
    PAYMENT_PENDING --> CONFIRMED : Verified success
    PAYMENT_PENDING --> EXPIRED : Timeout
    PAYMENT_PENDING --> FAILED : Terminal failure
    CONFIRMED --> CANCELLED
```

A failed payment attempt need not make the booking terminally FAILED if other attempts are still allowed before expiration.

Example API representation (the seats list is not a database array):

| Field | Value |
|---|---|
| booking_id | 9001 |
| user_id | 101 |
| show_id | 502 |
| seats | A5, A6, A7 |
| ticket_amount | INR 600.00 |
| convenience_fee | INR 60.00 |
| tax_amount | INR 10.80 |
| total_amount | INR 670.80 |
| status | CONFIRMED |

In a relational database, maintain the association through ShowSeat or, preferably for permanent history, through a separate BookingItem table.

### 3.10 Payment

Represents an individual payment transaction or payment attempt for a booking.

| Column | Data type | Constraint / purpose |
|---|---|---|
| payment_id | BIGINT | PK |
| booking_id | BIGINT | FK → Booking |
| amount | NUMERIC(10,2) | Attempt amount |
| currency | CHAR(3) | ISO currency, e.g. INR |
| payment_method | VARCHAR(20) | UPI, CREDIT_CARD, DEBIT_CARD, NET_BANKING, WALLET |
| payment_gateway | VARCHAR(50) | Gateway identifier |
| gateway_transaction_id | VARCHAR(255) | Gateway transaction reference |
| idempotency_key | VARCHAR(100) | UQ |
| status | VARCHAR(20) | INITIATED, PROCESSING, SUCCESS, FAILED, REFUNDED, PARTIALLY_REFUNDED |
| failure_reason | VARCHAR(255) | Failure details |
| created_at | TIMESTAMPTZ | Attempt creation |
| completed_at | TIMESTAMPTZ | Completion time |

#### Why is Booking-to-Payment one-to-many?

A user might attempt payment several times against the same booking:

| Payment ID | Booking ID | Method | Status |
|---|---|---|---|
| 7001 | 9001 | UPI | FAILED |
| 7002 | 9001 | Credit card | FAILED |
| 7003 | 9001 | UPI | SUCCESS |

Many payment attempts are possible, but the system must prevent unintended duplicate successful charges. For a single-full-payment model, a partial unique index can protect local records. External payment gateway charges require idempotency, reconciliation and compensation/refunds; a database index alone cannot prevent a second external charge.

## 4. Complete relationship summary

| Parent | Child | Cardinality |
|---|---|---|
| City | Theatre | 1:N |
| Theatre | Screen | 1:N |
| Screen | Seat | 1:N |
| Screen | Show | 1:N |
| Movie | Show | 1:N |
| Show | ShowSeat | 1:N |
| Seat | ShowSeat | 1:N |
| User | Booking | 1:N |
| Show | Booking | 1:N |
| Booking | ShowSeat | 1:N (current allocation; each ShowSeat has 0..1 Booking) |
| Booking | Payment | 1:N |

## 5. End-to-end booking flow

1. **Select city and movie:** Retrieve movies and upcoming shows by joining City, Theatre, Screen, Show and Movie.
2. **Select theatre and show:** Retrieve the relevant Show.
3. **Display available seats:** Retrieve ShowSeat joined with Seat.
4. **Select and reserve seats:** Atomically change selected ShowSeat records from AVAILABLE to LOCKED.
5. **Create pending booking:** Generate a Booking record and associate it with the locked seats. Steps 4 and 5 must occur in the same database transaction. The sample reservation function creates the pending record before setting its foreign keys.
6. **Initiate payment:** Create a Payment attempt and move booking to PAYMENT_PENDING.
7. **Verify payment success:** Authenticate the payment gateway's server-side notification; validate the amount, currency and booking reference; process the event idempotently.
8. **Confirm booking:** In one database transaction, ensure the reservation still belongs to this booking and is valid, record payment outcome, set Booking to CONFIRMED, and ShowSeats to BOOKED.
9. **Generate ticket:** Send booking confirmation and a QR code to the user, preferably via a reliable outbox.

## 6. Concurrency: preventing double booking

Suppose 10,000 users simultaneously try to book A7 for the same show. The critical resource is **ShowSeat, not Seat**.

A conditional reservation UPDATE changes a ShowSeat from AVAILABLE to LOCKED only while the current status is AVAILABLE. The SQL statement and a complete multi-seat reservation function are in [schema.sql](schema.sql).

- If exactly one row is updated for a single-seat request, the reservation succeeded, subject to transaction commit.
- If zero rows are updated, the seat is no longer available.
- For a multi-seat request, lock seats in a deterministic ID order and reserve all selected seats in the same transaction. If even one seat cannot be acquired, roll back the entire reservation.
- A version column supports optimistic concurrency, but a single conditional UPDATE plus transaction is enough for the basic lock operation. The sample uses row locking and a conditional UPDATE.
- Keep the database transaction short. Do not hold a row lock across a network call to the payment gateway.

### ShowSeat state transitions

```mermaid
stateDiagram-v2
    [*] --> AVAILABLE
    AVAILABLE --> LOCKED : Reserve
    LOCKED --> BOOKED : Verified payment and valid reservation
    LOCKED --> AVAILABLE : Expiry or release
    AVAILABLE --> BLOCKED : Administrative action
    BLOCKED --> AVAILABLE : Unblock
```

Payment confirmation and seat expiry must be coordinated so that a late payment does not cause double booking. In a production system, an expiry worker should lock the Booking first, check its state and deadline, then clear only the ShowSeat allocations still owned by it in the same transaction. Payment finalization should take locks in the same order, check the deadline and ownership, and never confirm expired or reallocated seats. A successful payment arriving after expiration might require a refund.

## 7. Recommended additional entities for production

The ten original entities are sufficient for a basic system-design interview, but a complete implementation could include:

| Entity | Responsibility |
|---|---|
| BookingItem | Historical seat allocation and purchased price |
| Ticket | Individual QR code and entry validation |
| Refund | Full or partial refund transactions |
| SeatCategory | Seat classification |
| ShowPricing | Dynamic pricing rules |
| MovieLanguage | Supported movie languages |
| MovieGenre | Many-to-many genre mapping |
| TheatreChain | Multiplex operator management |
| Coupon | Promotional discounts |
| BookingStatusHistory | Booking audit history |
| PaymentEvent | Payment gateway events and webhooks |
| OutboxEvent | Reliable asynchronous event publishing |

**BookingItem is particularly important:** ShowSeat represents current inventory, whereas BookingItem preserves historical purchase information after cancellation or reallocation.

## 8. Classification from a system-design perspective

| Classification | Entities |
|---|---|
| Identity | User |
| Catalogue | Movie |
| Geographical data | City |
| Physical infrastructure | Theatre, Screen, Seat |
| Scheduling | Show |
| Inventory management | ShowSeat |
| Order management | Booking |
| Financial transactions | Payment |

**Key interview takeaway:** Seat represents the physical resource, ShowSeat represents its time-dependent inventory, Booking represents the commercial transaction, and Payment represents its financial execution. Keeping those responsibilities separate makes the design easier to scale, maintain and protect against concurrency issues.

## 9. Practice instructions and scope

Create a fresh PostgreSQL practice database, then run:

```sh
psql -v ON_ERROR_STOP=1 -d bookmyshow_practice -f schema.sql
```

The SQL is an educational implementation, not a full payment service or expiry-worker implementation. It requires permission to enable the standard PostgreSQL `btree_gist` extension for schedule overlap protection. Fee, discount and tax inputs must come from trusted server-side calculations. The database should be the source of truth for reservations. No payment gateway integration or UI is included.
