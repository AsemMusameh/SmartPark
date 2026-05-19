-- =============================================================================
-- SmartPark v2 — Migration 001: Initial Schema
-- =============================================================================
-- Run this first. Creates all tables, constraints, indexes, and stored
-- procedures. No RLS policies here — those live in 002_rls_policies.sql.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Extensions
-- ---------------------------------------------------------------------------
-- gen_random_uuid() requires pgcrypto on older Postgres; on Supabase (Postgres
-- 15+) it is available by default via the uuid-ossp extension, but we enable
-- both to be safe.
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ---------------------------------------------------------------------------
-- Helper: auto-update updated_at columns
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =============================================================================
-- TABLE: profiles
-- =============================================================================
-- Mirrors auth.users (Supabase Auth). Created automatically on user sign-up
-- via the trigger below. Never insert into this table directly from the app —
-- call supabase.auth.signUp() and the trigger handles it.
-- =============================================================================
CREATE TABLE IF NOT EXISTS profiles (
  id          UUID        PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  name        TEXT        NOT NULL,
  phone       TEXT,
  user_type   TEXT        NOT NULL DEFAULT 'Normal'
                          CHECK (user_type IN ('VIP', 'Normal')),
  is_admin    BOOLEAN     NOT NULL DEFAULT FALSE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Trigger: keep updated_at current on every UPDATE
CREATE TRIGGER trg_profiles_updated_at
  BEFORE UPDATE ON profiles
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- Trigger: auto-create a profile row when a new auth.users row is inserted
-- (Supabase fires this on every successful signUp).
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.profiles (id, name, phone)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'name', split_part(NEW.email, '@', 1)),
    NEW.raw_user_meta_data->>'phone'
  );
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Drop before re-create so re-running this migration is idempotent
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION handle_new_user();

-- =============================================================================
-- TABLE: vehicles
-- =============================================================================
-- A user may own multiple vehicles. plate_number is globally unique — the same
-- physical plate cannot be registered to two accounts.
-- =============================================================================
CREATE TABLE IF NOT EXISTS vehicles (
  id            UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       UUID        NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  plate_number  TEXT        NOT NULL,
  model         TEXT,
  color         TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT uq_vehicles_plate UNIQUE (plate_number)
);

-- Indexes on every column used in WHERE / JOIN
CREATE INDEX IF NOT EXISTS idx_vehicles_user_id ON vehicles(user_id);
CREATE INDEX IF NOT EXISTS idx_vehicles_plate   ON vehicles(plate_number);

-- =============================================================================
-- TABLE: parking_slots
-- =============================================================================
-- Static master data for the physical parking facility.
-- position_x / position_y are percentage offsets used by the indoor Leaflet
-- overlay to render slot polygons without knowing the image dimensions.
-- =============================================================================
CREATE TABLE IF NOT EXISTS parking_slots (
  id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  slot_number  TEXT        NOT NULL,
  floor        INTEGER     NOT NULL DEFAULT 1
                           CHECK (floor BETWEEN 1 AND 10),
  slot_type    TEXT        NOT NULL DEFAULT 'Standard'
                           CHECK (slot_type IN ('Standard', 'VIP', 'Handicap')),
  is_available BOOLEAN     NOT NULL DEFAULT TRUE,
  position_x   FLOAT,      -- % from left edge of floor plan image (0-100)
  position_y   FLOAT,      -- % from top  edge of floor plan image (0-100)
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  CONSTRAINT uq_slots_number UNIQUE (slot_number)
);

CREATE INDEX IF NOT EXISTS idx_slots_available ON parking_slots(is_available);
CREATE INDEX IF NOT EXISTS idx_slots_floor     ON parking_slots(floor);
CREATE INDEX IF NOT EXISTS idx_slots_type      ON parking_slots(slot_type);

-- =============================================================================
-- TABLE: reservations
-- =============================================================================
-- One row per booking session. Transitions:
--   Pending → Active  (when user actually arrives / admin confirms)
--   Active  → Completed (when parking ends and payment is recorded)
--   Pending | Active → Cancelled
-- =============================================================================
CREATE TABLE IF NOT EXISTS reservations (
  id             UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID          NOT NULL REFERENCES profiles(id),
  slot_id        UUID          NOT NULL REFERENCES parking_slots(id),
  vehicle_id     UUID          NOT NULL REFERENCES vehicles(id),
  status         TEXT          NOT NULL DEFAULT 'Pending'
                               CHECK (status IN ('Pending', 'Active', 'Completed', 'Cancelled')),
  start_time     TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  end_time       TIMESTAMPTZ,
  duration_hours NUMERIC(5,2),
  created_at     TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_reservations_user_id ON reservations(user_id);
CREATE INDEX IF NOT EXISTS idx_reservations_slot_id ON reservations(slot_id);
CREATE INDEX IF NOT EXISTS idx_reservations_status  ON reservations(status);
-- Composite: most list queries filter by user AND status
CREATE INDEX IF NOT EXISTS idx_reservations_user_status
  ON reservations(user_id, status);

-- =============================================================================
-- TABLE: payments
-- =============================================================================
-- One payment row per reservation. A reservation may have zero payments
-- (if it was cancelled before payment) or exactly one completed payment.
-- transaction_ref is the reference returned by the payment gateway (or a
-- manual receipt number for cash payments).
-- =============================================================================
CREATE TABLE IF NOT EXISTS payments (
  id              UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  reservation_id  UUID          NOT NULL REFERENCES reservations(id),
  user_id         UUID          NOT NULL REFERENCES profiles(id),
  amount          NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
  method          TEXT          NOT NULL DEFAULT 'Online'
                                CHECK (method IN ('Cash', 'Card', 'Online')),
  status          TEXT          NOT NULL DEFAULT 'Pending'
                                CHECK (status IN ('Pending', 'Completed', 'Failed', 'Refunded')),
  transaction_ref TEXT          UNIQUE,
  paid_at         TIMESTAMPTZ,
  created_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_payments_reservation_id ON payments(reservation_id);
CREATE INDEX IF NOT EXISTS idx_payments_user_id        ON payments(user_id);
CREATE INDEX IF NOT EXISTS idx_payments_status         ON payments(status);

-- =============================================================================
-- TABLE: gate_logs
-- =============================================================================
-- Append-only audit log of every gate event. Written by the Flask
-- microservice after every plate scan. image_url points to a Supabase
-- Storage object (the captured webcam frame).
-- =============================================================================
CREATE TABLE IF NOT EXISTS gate_logs (
  id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  plate_number TEXT        NOT NULL,
  vehicle_id   UUID        REFERENCES vehicles(id) ON DELETE SET NULL,
  gate_type    TEXT        NOT NULL CHECK (gate_type IN ('Entry', 'Exit')),
  action       TEXT        NOT NULL CHECK (action IN ('Opened', 'Denied')),
  reason       TEXT,
  image_url    TEXT,       -- Supabase Storage signed URL
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_gate_logs_plate   ON gate_logs(plate_number);
-- DESC index: admin panel almost always queries "most recent N entries"
CREATE INDEX IF NOT EXISTS idx_gate_logs_created ON gate_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_gate_logs_action  ON gate_logs(action);

-- =============================================================================
-- TABLE: vehicle_locations
-- =============================================================================
-- GPS breadcrumb trail per user. The Flutter / React GPS hook inserts a row
-- every ~15 seconds while tracking is active. This table can grow large —
-- consider a cron job (pg_cron) to delete rows older than 24h in production.
-- =============================================================================
CREATE TABLE IF NOT EXISTS vehicle_locations (
  id          UUID              PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID              NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  latitude    DOUBLE PRECISION  NOT NULL CHECK (latitude  BETWEEN -90  AND 90),
  longitude   DOUBLE PRECISION  NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  accuracy    FLOAT,            -- metres, as reported by the browser Geolocation API
  recorded_at TIMESTAMPTZ       NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_locations_user_id  ON vehicle_locations(user_id);
-- DESC: queries always look at "latest position for user X"
CREATE INDEX IF NOT EXISTS idx_locations_recorded ON vehicle_locations(recorded_at DESC);
-- Composite: fetch latest row for a given user efficiently
CREATE INDEX IF NOT EXISTS idx_locations_user_recorded
  ON vehicle_locations(user_id, recorded_at DESC);

-- =============================================================================
-- STORED PROCEDURE: book_slot
-- =============================================================================
-- Atomically books a parking slot. Runs inside a transaction with a
-- row-level lock (SELECT ... FOR UPDATE) to prevent the race condition
-- where two users book the same slot simultaneously.
--
-- Returns:
--   reservation_id  UUID    — the newly created reservation, or NULL on failure
--   success         BOOLEAN — true if booking succeeded
--   message         TEXT    — human-readable reason on failure
--
-- Usage from Supabase JS client:
--   const { data, error } = await supabase.rpc('book_slot', {
--     p_user_id: user.id, p_slot_id: slotId, p_vehicle_id: vehicleId
--   })
-- =============================================================================
CREATE OR REPLACE FUNCTION book_slot(
  p_user_id   UUID,
  p_slot_id   UUID,
  p_vehicle_id UUID
)
RETURNS TABLE (
  reservation_id  UUID,
  success         BOOLEAN,
  message         TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER   -- runs as the function owner (bypasses RLS) so it can lock
AS $$
DECLARE
  v_slot          parking_slots%ROWTYPE;
  v_reservation   reservations%ROWTYPE;
  v_vehicle_owner UUID;
BEGIN
  -- 1. Verify the vehicle belongs to the requesting user
  SELECT user_id INTO v_vehicle_owner
  FROM vehicles
  WHERE id = p_vehicle_id;

  IF v_vehicle_owner IS DISTINCT FROM p_user_id THEN
    RETURN QUERY SELECT NULL::UUID, FALSE, 'Vehicle does not belong to this user';
    RETURN;
  END IF;

  -- 2. Lock the slot row so no concurrent transaction can book it
  SELECT * INTO v_slot
  FROM parking_slots
  WHERE id = p_slot_id
  FOR UPDATE;                    -- row-level lock — fixes the race condition

  IF NOT FOUND THEN
    RETURN QUERY SELECT NULL::UUID, FALSE, 'Slot not found';
    RETURN;
  END IF;

  -- 3. Confirm it is still available (another session may have just booked it)
  IF NOT v_slot.is_available THEN
    RETURN QUERY SELECT NULL::UUID, FALSE, 'Slot is no longer available';
    RETURN;
  END IF;

  -- 4. VIP slot check
  IF v_slot.slot_type = 'VIP' THEN
    PERFORM 1 FROM profiles WHERE id = p_user_id AND user_type = 'VIP';
    IF NOT FOUND THEN
      RETURN QUERY SELECT NULL::UUID, FALSE, 'VIP slot requires a VIP account';
      RETURN;
    END IF;
  END IF;

  -- 5. Mark slot as occupied
  UPDATE parking_slots
  SET is_available = FALSE
  WHERE id = p_slot_id;

  -- 6. Create reservation
  INSERT INTO reservations (user_id, slot_id, vehicle_id, status)
  VALUES (p_user_id, p_slot_id, p_vehicle_id, 'Active')
  RETURNING * INTO v_reservation;

  RETURN QUERY SELECT v_reservation.id, TRUE, 'Slot booked successfully';
END;
$$;

-- =============================================================================
-- STORED PROCEDURE: end_parking
-- =============================================================================
-- Ends an active reservation: calculates duration, frees the slot, and
-- creates a pending payment record. Called when the user taps "End Parking".
--
-- Returns: duration_hours, amount_due, payment_id
-- =============================================================================
CREATE OR REPLACE FUNCTION end_parking(
  p_reservation_id UUID,
  p_user_id        UUID,
  p_price_per_hour NUMERIC DEFAULT 2.50
)
RETURNS TABLE (
  success        BOOLEAN,
  message        TEXT,
  duration_hours NUMERIC,
  amount_due     NUMERIC,
  payment_id     UUID
)
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_res       reservations%ROWTYPE;
  v_hours     NUMERIC(5,2);
  v_amount    NUMERIC(10,2);
  v_payment   payments%ROWTYPE;
BEGIN
  -- Lock the reservation row
  SELECT * INTO v_res
  FROM reservations
  WHERE id = p_reservation_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, 'Reservation not found', NULL::NUMERIC, NULL::NUMERIC, NULL::UUID;
    RETURN;
  END IF;

  -- Ownership check
  IF v_res.user_id IS DISTINCT FROM p_user_id THEN
    RETURN QUERY SELECT FALSE, 'Not your reservation', NULL::NUMERIC, NULL::NUMERIC, NULL::UUID;
    RETURN;
  END IF;

  IF v_res.status <> 'Active' THEN
    RETURN QUERY SELECT FALSE, 'Reservation is not active', NULL::NUMERIC, NULL::NUMERIC, NULL::UUID;
    RETURN;
  END IF;

  -- Calculate duration (minimum 0.25h = 15 minutes)
  v_hours  := GREATEST(
    ROUND(EXTRACT(EPOCH FROM (NOW() - v_res.start_time)) / 3600.0, 2),
    0.25
  );
  v_amount := ROUND(v_hours * p_price_per_hour, 2);

  -- Complete the reservation
  UPDATE reservations
  SET status         = 'Completed',
      end_time       = NOW(),
      duration_hours = v_hours
  WHERE id = p_reservation_id;

  -- Free the slot
  UPDATE parking_slots
  SET is_available = TRUE
  WHERE id = v_res.slot_id;

  -- Create a pending payment record
  INSERT INTO payments (reservation_id, user_id, amount, method, status)
  VALUES (p_reservation_id, p_user_id, v_amount, 'Online', 'Pending')
  RETURNING * INTO v_payment;

  RETURN QUERY SELECT TRUE, 'Parking ended', v_hours, v_amount, v_payment.id;
END;
$$;
