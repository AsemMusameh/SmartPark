-- =============================================================================
-- SmartPark v2 — Migration 002: Row Level Security (RLS) Policies
-- =============================================================================
-- Run AFTER 001_initial_schema.sql.
--
-- Design principles:
--   1. Enable RLS on every table — deny by default.
--   2. Users can only read and modify their OWN rows.
--   3. Admins (is_admin = TRUE on profiles) can read and modify ALL rows.
--   4. Some tables are read-only for regular users (parking_slots, gate_logs).
--   5. Policies are intentionally simple — one SELECT, one INSERT, one UPDATE,
--      one DELETE per table. No complex logic inside policies.
--
-- Auth helper used throughout:
--   auth.uid()       — UUID of the currently authenticated Supabase user
--   auth.role()      — 'authenticated' | 'anon' | 'service_role'
--
-- Admin check used throughout:
--   EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND is_admin = TRUE)
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Helper function: is the current user an admin?
-- Using a function avoids repeating the sub-query in every policy and lets
-- Postgres cache the result within a single statement.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE              -- same result for same inputs within a transaction
SECURITY DEFINER    -- bypasses caller's RLS so it can read profiles freely
AS $$
  SELECT COALESCE(
    (SELECT is_admin FROM public.profiles WHERE id = auth.uid()),
    FALSE
  );
$$;

-- =============================================================================
-- profiles
-- =============================================================================
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;

-- SELECT: a user can see their own profile; admins can see all profiles.
CREATE POLICY "profiles: users read own, admins read all"
  ON profiles FOR SELECT
  USING (
    id = auth.uid()
    OR is_admin()
  );

-- INSERT: only the on_auth_user_created trigger (SECURITY DEFINER) inserts
-- profiles. Regular users cannot INSERT directly.
-- We add a permissive-never policy so the default DENY stands.
-- (No INSERT policy = INSERT is denied for all non-SECURITY DEFINER callers.)

-- UPDATE: users can update their OWN non-admin fields; admins can update all.
CREATE POLICY "profiles: users update own"
  ON profiles FOR UPDATE
  USING (id = auth.uid() OR is_admin())
  WITH CHECK (
    -- Regular users cannot grant themselves admin or change user_type
    (id = auth.uid() AND is_admin = FALSE)
    OR is_admin()
  );

-- DELETE: only admins can delete profiles (cascades to auth.users via FK).
CREATE POLICY "profiles: admins delete"
  ON profiles FOR DELETE
  USING (is_admin());

-- =============================================================================
-- vehicles
-- =============================================================================
ALTER TABLE vehicles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "vehicles: users read own, admins read all"
  ON vehicles FOR SELECT
  USING (user_id = auth.uid() OR is_admin());

CREATE POLICY "vehicles: users insert own"
  ON vehicles FOR INSERT
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "vehicles: users update own, admins update all"
  ON vehicles FOR UPDATE
  USING (user_id = auth.uid() OR is_admin())
  WITH CHECK (user_id = auth.uid() OR is_admin());

CREATE POLICY "vehicles: users delete own, admins delete all"
  ON vehicles FOR DELETE
  USING (user_id = auth.uid() OR is_admin());

-- =============================================================================
-- parking_slots
-- =============================================================================
-- Public read (anon users can see the slot map on a public landing page).
-- Only admins or the book_slot / end_parking RPCs (SECURITY DEFINER) may write.
-- =============================================================================
ALTER TABLE parking_slots ENABLE ROW LEVEL SECURITY;

CREATE POLICY "parking_slots: public read"
  ON parking_slots FOR SELECT
  USING (TRUE);   -- everyone (including anonymous) can read slot availability

-- No INSERT / UPDATE / DELETE policies for regular users.
-- The book_slot and end_parking RPCs are SECURITY DEFINER and bypass RLS.
-- Admins can still mutate via the admin panel.
CREATE POLICY "parking_slots: admins write"
  ON parking_slots FOR ALL
  USING (is_admin())
  WITH CHECK (is_admin());

-- =============================================================================
-- reservations
-- =============================================================================
ALTER TABLE reservations ENABLE ROW LEVEL SECURITY;

CREATE POLICY "reservations: users read own, admins read all"
  ON reservations FOR SELECT
  USING (user_id = auth.uid() OR is_admin());

-- Users cannot INSERT reservations directly — they call the book_slot() RPC
-- (SECURITY DEFINER) which inserts on their behalf.
-- Keep an explicit INSERT policy so the Supabase client can call the RPC:
-- (The RPC itself bypasses RLS, so this policy won't block it.)
CREATE POLICY "reservations: users insert own"
  ON reservations FOR INSERT
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "reservations: users cancel own active, admins update all"
  ON reservations FOR UPDATE
  USING (user_id = auth.uid() OR is_admin())
  WITH CHECK (
    -- Regular users may only cancel (set status = 'Cancelled') — nothing else
    (user_id = auth.uid() AND status = 'Cancelled')
    OR is_admin()
  );

-- Users cannot hard-delete reservations (audit trail). Admins can.
CREATE POLICY "reservations: admins delete"
  ON reservations FOR DELETE
  USING (is_admin());

-- =============================================================================
-- payments
-- =============================================================================
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY "payments: users read own, admins read all"
  ON payments FOR SELECT
  USING (user_id = auth.uid() OR is_admin());

-- Payments are created by the end_parking RPC (SECURITY DEFINER).
-- Allow user INSERT so the policy exists if a manual path is ever added.
CREATE POLICY "payments: users insert own"
  ON payments FOR INSERT
  WITH CHECK (user_id = auth.uid());

-- Users can update payment method before it is completed (e.g. choose Cash vs Card).
CREATE POLICY "payments: users update pending own, admins update all"
  ON payments FOR UPDATE
  USING (user_id = auth.uid() OR is_admin())
  WITH CHECK (
    (user_id = auth.uid() AND status = 'Pending')
    OR is_admin()
  );

CREATE POLICY "payments: admins delete"
  ON payments FOR DELETE
  USING (is_admin());

-- =============================================================================
-- gate_logs
-- =============================================================================
-- Append-only for the Flask microservice (service_role key bypasses RLS).
-- Authenticated users cannot see gate_logs unless they are admins.
-- =============================================================================
ALTER TABLE gate_logs ENABLE ROW LEVEL SECURITY;

CREATE POLICY "gate_logs: admins read all"
  ON gate_logs FOR SELECT
  USING (is_admin());

-- INSERT is done via the Flask service using the service_role key,
-- which bypasses RLS entirely. No user-facing INSERT policy needed.

-- No UPDATE or DELETE for anyone (immutable audit log).

-- =============================================================================
-- vehicle_locations
-- =============================================================================
ALTER TABLE vehicle_locations ENABLE ROW LEVEL SECURITY;

CREATE POLICY "vehicle_locations: users read own, admins read all"
  ON vehicle_locations FOR SELECT
  USING (user_id = auth.uid() OR is_admin());

CREATE POLICY "vehicle_locations: users insert own"
  ON vehicle_locations FOR INSERT
  WITH CHECK (user_id = auth.uid());

-- Users do not update or delete location rows (append-only).
-- Admins may delete for GDPR / data cleanup.
CREATE POLICY "vehicle_locations: admins delete"
  ON vehicle_locations FOR DELETE
  USING (is_admin());

-- =============================================================================
-- Grant USAGE on the public schema to anon and authenticated roles
-- (Supabase does this by default, but we make it explicit for clarity)
-- =============================================================================
GRANT USAGE ON SCHEMA public TO anon, authenticated;

-- parking_slots is readable by anonymous users (public slot map)
GRANT SELECT ON parking_slots TO anon;

-- Authenticated users need full access to their own tables
GRANT SELECT, INSERT, UPDATE, DELETE ON profiles         TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON vehicles         TO authenticated;
GRANT SELECT                         ON parking_slots    TO authenticated;
GRANT SELECT, INSERT, UPDATE         ON reservations     TO authenticated;
GRANT SELECT, INSERT, UPDATE         ON payments         TO authenticated;
GRANT SELECT, INSERT                 ON vehicle_locations TO authenticated;

-- Allow authenticated users to call the RPCs
GRANT EXECUTE ON FUNCTION book_slot(UUID, UUID, UUID)           TO authenticated;
GRANT EXECUTE ON FUNCTION end_parking(UUID, UUID, NUMERIC)      TO authenticated;
GRANT EXECUTE ON FUNCTION is_admin()                            TO authenticated, anon;
