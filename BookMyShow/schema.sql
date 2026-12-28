-- BookMyShow-style database schema (PostgreSQL 14+).
-- Run once against a fresh practice database using psql -v ON_ERROR_STOP=1.
-- Educational example; not BookMyShow's internal schema.
-- Requires permission to enable the standard btree_gist extension.
BEGIN;

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. User
CREATE TABLE app_user (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    email VARCHAR(255) UNIQUE,
    phone VARCHAR(20) UNIQUE,
    password_hash VARCHAR(255),
    status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('ACTIVE', 'BLOCKED')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (email IS NOT NULL OR phone IS NOT NULL)
);

-- 2. Movie
CREATE TABLE movie (
    movie_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title VARCHAR(255) NOT NULL,
    description TEXT,
    duration_minutes INT NOT NULL CHECK (duration_minutes > 0),
    release_date DATE,
    certification VARCHAR(20),
    original_language VARCHAR(50),
    poster_url VARCHAR(512),
    trailer_url VARCHAR(512),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 3. City
CREATE TABLE city (
    city_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    state VARCHAR(100) NOT NULL,
    country VARCHAR(100) NOT NULL,
    latitude NUMERIC(9,6) CHECK (latitude BETWEEN -90 AND 90),
    longitude NUMERIC(9,6) CHECK (longitude BETWEEN -180 AND 180),
    timezone VARCHAR(50) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (name, state, country)
);

-- 4. Theatre
CREATE TABLE theatre (
    theatre_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_id BIGINT NOT NULL REFERENCES city(city_id),
    name VARCHAR(255) NOT NULL,
    address TEXT NOT NULL,
    latitude NUMERIC(9,6) CHECK (latitude BETWEEN -90 AND 90),
    longitude NUMERIC(9,6) CHECK (longitude BETWEEN -180 AND 180),
    status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('ACTIVE', 'INACTIVE')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX idx_theatre_city ON theatre (city_id);

-- 5. Screen
CREATE TABLE screen (
    screen_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    theatre_id BIGINT NOT NULL REFERENCES theatre(theatre_id),
    name VARCHAR(100) NOT NULL,
    screen_type VARCHAR(50) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE'
        CHECK (status IN ('ACTIVE', 'INACTIVE')),
    UNIQUE (theatre_id, name)
);

-- 6. Seat: physical inventory only, never a per-show booking status.
CREATE TABLE seat (
    seat_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    screen_id BIGINT NOT NULL REFERENCES screen(screen_id),
    row_label VARCHAR(10) NOT NULL,
    seat_number INT NOT NULL CHECK (seat_number > 0),
    seat_type VARCHAR(20) NOT NULL
        CHECK (seat_type IN ('REGULAR', 'PREMIUM', 'VIP', 'RECLINER')),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE (screen_id, row_label, seat_number),
    UNIQUE (seat_id, screen_id)  -- composite FK target for ShowSeat
);

-- 7. Show (movie_show avoids keyword ambiguity).
-- Include cleaning/setup buffer in the scheduled occupancy interval.
CREATE TABLE movie_show (
    show_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    movie_id BIGINT NOT NULL REFERENCES movie(movie_id),
    screen_id BIGINT NOT NULL REFERENCES screen(screen_id),
    start_time TIMESTAMPTZ NOT NULL,
    end_time TIMESTAMPTZ NOT NULL,
    language VARCHAR(50) NOT NULL,
    format VARCHAR(20) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'SCHEDULED'
        CHECK (status IN ('SCHEDULED', 'CANCELLED', 'COMPLETED')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (end_time > start_time),
    UNIQUE (show_id, screen_id),
    EXCLUDE USING gist (
        screen_id WITH =,
        tstzrange(start_time, end_time, '[)') WITH &&
    ) WHERE (status <> 'CANCELLED')
);
CREATE INDEX idx_show_movie_time ON movie_show (movie_id, start_time);
CREATE INDEX idx_show_screen_time ON movie_show (screen_id, start_time);

-- 9. Booking is declared before ShowSeat because ShowSeat references it.
CREATE TABLE booking (
    booking_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_reference VARCHAR(50) NOT NULL UNIQUE,
    user_id BIGINT NOT NULL REFERENCES app_user(user_id),
    show_id BIGINT NOT NULL REFERENCES movie_show(show_id),
    ticket_amount NUMERIC(10,2) NOT NULL CHECK (ticket_amount >= 0),
    convenience_fee NUMERIC(10,2) NOT NULL DEFAULT 0
        CHECK (convenience_fee >= 0),
    tax_amount NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
    discount_amount NUMERIC(10,2) NOT NULL DEFAULT 0
        CHECK (discount_amount >= 0),
    total_amount NUMERIC(10,2) GENERATED ALWAYS AS
        (ticket_amount + convenience_fee + tax_amount - discount_amount)
        STORED,
    status VARCHAR(20) NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'PAYMENT_PENDING', 'CONFIRMED',
                          'EXPIRED', 'FAILED', 'CANCELLED')),
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    confirmed_at TIMESTAMPTZ,
    CHECK (total_amount >= 0),
    CHECK (expires_at > created_at),
    CHECK (status <> 'CONFIRMED' OR confirmed_at IS NOT NULL),
    UNIQUE (booking_id, show_id)  -- composite FK target for ShowSeat
);
CREATE INDEX idx_booking_user_time ON booking (user_id, created_at DESC);
CREATE INDEX idx_booking_show ON booking (show_id);
CREATE INDEX idx_booking_expiry ON booking (expires_at)
    WHERE status IN ('PENDING', 'PAYMENT_PENDING');

-- 8. ShowSeat: time-dependent inventory.
-- screen_id is deliberately duplicated to enforce that the seat and show
-- belong to the same screen using composite foreign keys.
CREATE TABLE show_seat (
    show_seat_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    show_id BIGINT NOT NULL,
    seat_id BIGINT NOT NULL,
    screen_id BIGINT NOT NULL,
    booking_id BIGINT,
    price NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    status VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE'
        CHECK (status IN ('AVAILABLE', 'LOCKED', 'BOOKED', 'BLOCKED')),
    locked_until TIMESTAMPTZ,
    version BIGINT NOT NULL DEFAULT 0 CHECK (version >= 0),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (show_id, seat_id),
    FOREIGN KEY (show_id, screen_id)
        REFERENCES movie_show(show_id, screen_id),
    FOREIGN KEY (seat_id, screen_id) REFERENCES seat(seat_id, screen_id),
    FOREIGN KEY (booking_id, show_id) REFERENCES booking(booking_id, show_id),
    CHECK (
        (status = 'LOCKED' AND booking_id IS NOT NULL AND locked_until IS NOT NULL)
        OR (status = 'BOOKED' AND booking_id IS NOT NULL AND locked_until IS NULL)
        OR (status IN ('AVAILABLE', 'BLOCKED')
            AND booking_id IS NULL AND locked_until IS NULL)
    )
);
CREATE INDEX idx_show_seat_status ON show_seat (show_id, status);
CREATE INDEX idx_show_seat_booking ON show_seat (booking_id)
    WHERE booking_id IS NOT NULL;
CREATE INDEX idx_show_seat_expiry ON show_seat (locked_until)
    WHERE status = 'LOCKED';
CREATE INDEX idx_show_seat_physical ON show_seat (seat_id);

-- 10. Payment
CREATE TABLE payment (
    payment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_id BIGINT NOT NULL REFERENCES booking(booking_id),
    amount NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    currency CHAR(3) NOT NULL DEFAULT 'INR',
    payment_method VARCHAR(20) NOT NULL
        CHECK (payment_method IN ('UPI', 'CREDIT_CARD', 'DEBIT_CARD',
                                 'NET_BANKING', 'WALLET')),
    payment_gateway VARCHAR(50) NOT NULL,
    gateway_transaction_id VARCHAR(255),
    idempotency_key VARCHAR(100) NOT NULL UNIQUE,
    status VARCHAR(20) NOT NULL DEFAULT 'INITIATED'
        CHECK (status IN ('INITIATED', 'PROCESSING', 'SUCCESS', 'FAILED',
                         'REFUNDED', 'PARTIALLY_REFUNDED')),
    failure_reason VARCHAR(255),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMPTZ,
    UNIQUE (payment_gateway, gateway_transaction_id)
);
CREATE INDEX idx_payment_booking ON payment (booking_id);

-- Under a one-full-payment-per-booking business rule, protect the local
-- canonical payment record. An external duplicate charge must still be
-- recorded in an event/reconciliation ledger and handled by compensation.
CREATE UNIQUE INDEX uq_paid_booking ON payment (booking_id)
    WHERE status IN ('SUCCESS', 'REFUNDED', 'PARTIALLY_REFUNDED');

-- Atomic multi-seat reservation.
-- p_show_seat_ids contains ShowSeat IDs, NOT physical Seat IDs.
-- Prices are obtained from the DB; fee/tax/discount are trusted server inputs.
-- The caller must commit promptly and not call the payment gateway while
-- this transaction is open. Errors roll back all writes in the statement.
CREATE FUNCTION reserve_show_seats(
    p_booking_reference VARCHAR(50),
    p_user_id BIGINT,
    p_show_id BIGINT,
    p_show_seat_ids BIGINT[],
    p_convenience_fee NUMERIC DEFAULT 0,
    p_tax_amount NUMERIC DEFAULT 0,
    p_discount_amount NUMERIC DEFAULT 0
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_requested INT;
    v_found INT := 0;
    v_updated INT;
    v_ticket_amount NUMERIC(10,2) := 0;
    v_start_time TIMESTAMPTZ;
    v_expiry TIMESTAMPTZ;
    v_now TIMESTAMPTZ;
    v_booking_id BIGINT;
    v_seat RECORD;
BEGIN
    v_requested := cardinality(p_show_seat_ids);

    IF v_requested IS NULL OR v_requested = 0 OR
       EXISTS (SELECT 1 FROM unnest(p_show_seat_ids) AS ids(id)
               WHERE id IS NULL) OR
       v_requested <> (SELECT count(DISTINCT id)
                       FROM unnest(p_show_seat_ids) AS ids(id)) THEN
        RAISE EXCEPTION 'Provide a nonempty list of distinct ShowSeat IDs';
    END IF;

    -- The shared lock prevents concurrent changes to this show while
    -- this short reservation transaction runs.
    SELECT start_time INTO v_start_time
    FROM movie_show
    WHERE show_id = p_show_id AND status = 'SCHEDULED'
    FOR SHARE;
    IF NOT FOUND OR v_start_time <= clock_timestamp() THEN
        RAISE EXCEPTION 'Show is not available for booking';
    END IF;

    -- Lock all requested ShowSeat rows in ID order to reduce deadlocks.
    -- Competing transactions wait and then see the latest committed state.
    FOR v_seat IN
        SELECT ss.show_seat_id, ss.price, ss.status
        FROM show_seat AS ss
        JOIN seat AS s ON s.seat_id = ss.seat_id
        WHERE ss.show_id = p_show_id
          AND ss.show_seat_id = ANY(p_show_seat_ids)
          AND s.is_active
        ORDER BY ss.show_seat_id
        FOR UPDATE OF ss
    LOOP
        IF v_seat.status <> 'AVAILABLE' THEN
            RAISE EXCEPTION 'ShowSeat % is unavailable', v_seat.show_seat_id;
        END IF;
        v_found := v_found + 1;
        v_ticket_amount := v_ticket_amount + v_seat.price;
    END LOOP;

    IF v_found <> v_requested THEN
        RAISE EXCEPTION 'One or more ShowSeat IDs do not belong to this show or are inactive';
    END IF;

    -- Start the hold after lock acquisition; never allow a hold beyond show start.
    v_now := clock_timestamp();
    IF v_start_time <= v_now THEN
        RAISE EXCEPTION 'Show has already started';
    END IF;
    v_expiry := LEAST(v_now + INTERVAL '5 minutes', v_start_time);

    INSERT INTO booking (
        booking_reference, user_id, show_id, ticket_amount,
        convenience_fee, tax_amount, discount_amount, expires_at, created_at
    )
    VALUES (
        p_booking_reference, p_user_id, p_show_id, v_ticket_amount,
        p_convenience_fee, p_tax_amount, p_discount_amount, v_expiry, v_now
    )
    RETURNING booking_id INTO v_booking_id;

    -- Conditional reservation update, equivalent to the single-seat example,
    -- but applied atomically to all selected IDs. No separate read/write gap.
    UPDATE show_seat
    SET status = 'LOCKED',
        booking_id = v_booking_id,
        locked_until = v_expiry,
        version = version + 1,
        updated_at = v_now
    WHERE show_id = p_show_id
      AND show_seat_id = ANY(p_show_seat_ids)
      AND status = 'AVAILABLE';

    GET DIAGNOSTICS v_updated = ROW_COUNT;

    IF v_updated <> v_requested THEN
        RAISE EXCEPTION 'Seat reservation conflict; aborting entire booking';
    END IF;

    RETURN v_booking_id;
END;
$$;

COMMIT;

-- Example usage: substitute IDs from your own populated practice database.
-- SELECT reserve_show_seats('BMS-EXAMPLE-001', 101, 502,
--                           ARRAY[1001, 1002, 1003]::BIGINT[],
--                           60.00, 10.80, 0.00);
--
-- Conceptual original single-seat reservation query:
-- UPDATE show_seat
-- SET status = 'LOCKED', booking_id = :booking_id,
--     locked_until = clock_timestamp() + INTERVAL '5 minutes',
--     version = version + 1, updated_at = clock_timestamp()
-- WHERE show_seat_id = :show_seat_id AND status = 'AVAILABLE';
-- Check affected-row count before committing. Use the complete function above
-- instead for actual multi-seat operations and coordinated booking deadlines.
--
-- Not implemented here: payment gateway initiation/finalization, expiry worker,
-- refund ledger, historical BookingItem, and ticket delivery. These must
-- coordinate state transitions in short transactions and handle late payments.
