-- =============================================================================
-- SmartPark v2 — Migration 003: Seed Data
-- =============================================================================
-- Run AFTER 002_rls_policies.sql.
--
-- Seeds:
--   • 20 parking slots across 2 floors (A1-A10 on Floor 1, B1-B10 on Floor 2)
--   • Floor 1: 7 Standard, 2 VIP, 1 Handicap
--   • Floor 2: 7 Standard, 2 VIP, 1 Handicap
--
-- Test users (create via Supabase Auth first, then reference by UUID):
--   See the README for how to create auth users and wire up the UUIDs below.
--
-- NOTE: parking_slots seed runs unconditionally. User/vehicle seeds use
-- DO $$ ... $$ blocks that skip gracefully if the auth users don't exist yet.
-- =============================================================================

-- =============================================================================
-- Parking Slots — Floor 1 (slots A1–A10)
-- =============================================================================
-- position_x / position_y: percentage coordinates on the floor plan image.
-- These values map to a 10-slot layout where slots are arranged in two rows
-- of 5, separated by a central driving lane.
-- Adjust these values after uploading your actual floor plan image.
-- =============================================================================
INSERT INTO parking_slots (slot_number, floor, slot_type, is_available, position_x, position_y)
VALUES
  -- Row 1 (top, y ≈ 20%)
  ('A1',  1, 'Standard',  TRUE,  8.0,  20.0),
  ('A2',  1, 'Standard',  TRUE, 22.0,  20.0),
  ('A3',  1, 'VIP',       TRUE, 36.0,  20.0),
  ('A4',  1, 'Standard',  TRUE, 50.0,  20.0),
  ('A5',  1, 'Standard',  TRUE, 64.0,  20.0),

  -- Row 2 (bottom, y ≈ 65%)
  ('A6',  1, 'Standard',  TRUE,  8.0,  65.0),
  ('A7',  1, 'Standard',  TRUE, 22.0,  65.0),
  ('A8',  1, 'VIP',       TRUE, 36.0,  65.0),
  ('A9',  1, 'Standard',  TRUE, 50.0,  65.0),
  ('A10', 1, 'Handicap',  TRUE, 64.0,  65.0)

ON CONFLICT (slot_number) DO NOTHING;

-- =============================================================================
-- Parking Slots — Floor 2 (slots B1–B10)
-- =============================================================================
INSERT INTO parking_slots (slot_number, floor, slot_type, is_available, position_x, position_y)
VALUES
  -- Row 1 (top)
  ('B1',  2, 'Standard',  TRUE,  8.0,  20.0),
  ('B2',  2, 'Standard',  TRUE, 22.0,  20.0),
  ('B3',  2, 'VIP',       TRUE, 36.0,  20.0),
  ('B4',  2, 'Standard',  TRUE, 50.0,  20.0),
  ('B5',  2, 'Handicap',  TRUE, 64.0,  20.0),

  -- Row 2 (bottom)
  ('B6',  2, 'Standard',  TRUE,  8.0,  65.0),
  ('B7',  2, 'Standard',  TRUE, 22.0,  65.0),
  ('B8',  2, 'VIP',       TRUE, 36.0,  65.0),
  ('B9',  2, 'Standard',  TRUE, 50.0,  65.0),
  ('B10', 2, 'Standard',  TRUE, 64.0,  65.0)

ON CONFLICT (slot_number) DO NOTHING;

-- =============================================================================
-- Test Users
-- =============================================================================
-- You cannot INSERT into auth.users directly from SQL — Supabase Auth manages
-- that table. Follow the README to create these users via the Supabase Auth
-- dashboard or the management API, then paste the returned UUIDs below.
--
-- After creating the users in Auth, run only the block(s) below:
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Replace the UUIDs below with the real UUIDs from Supabase Auth.
-- Leave them as-is if you haven't created the auth users yet — the DO block
-- will skip silently if the UUID doesn't exist in auth.users.
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  -- ⚠️  REPLACE THESE with real UUIDs from Supabase Auth Dashboard → Users
  v_admin_id  UUID := '00000000-0000-0000-0000-000000000001';
  v_user1_id  UUID := '00000000-0000-0000-0000-000000000002';
  v_user2_id  UUID := '00000000-0000-0000-0000-000000000003';
BEGIN

  -- ------------------------------------------------------------------
  -- Admin profile (is_admin = TRUE, user_type = 'VIP')
  -- Auth email: admin@smartpark.dev  |  password: Admin@SmartPark1
  -- ------------------------------------------------------------------
  IF EXISTS (SELECT 1 FROM auth.users WHERE id = v_admin_id) THEN
    INSERT INTO profiles (id, name, phone, user_type, is_admin)
    VALUES (v_admin_id, 'SmartPark Admin', '+970-599-000001', 'VIP', TRUE)
    ON CONFLICT (id) DO UPDATE
      SET name     = EXCLUDED.name,
          is_admin = TRUE,
          user_type = 'VIP';

    RAISE NOTICE 'Admin profile seeded: %', v_admin_id;
  ELSE
    RAISE NOTICE 'Admin auth user not found (UUID: %). Create via Auth dashboard first.', v_admin_id;
  END IF;

  -- ------------------------------------------------------------------
  -- Regular user 1 (Normal tier)
  -- Auth email: habeeb@smartpark.dev  |  password: User@SmartPark1
  -- ------------------------------------------------------------------
  IF EXISTS (SELECT 1 FROM auth.users WHERE id = v_user1_id) THEN
    INSERT INTO profiles (id, name, phone, user_type, is_admin)
    VALUES (v_user1_id, 'Habeeb Mazooz', '+970-599-000002', 'Normal', FALSE)
    ON CONFLICT (id) DO NOTHING;

    -- Seed vehicle for user 1
    INSERT INTO vehicles (user_id, plate_number, model, color)
    VALUES (v_user1_id, '1-23456', 'Toyota Corolla', 'White')
    ON CONFLICT (plate_number) DO NOTHING;

    RAISE NOTICE 'User 1 profile + vehicle seeded: %', v_user1_id;
  ELSE
    RAISE NOTICE 'User 1 auth user not found (UUID: %). Create via Auth dashboard first.', v_user1_id;
  END IF;

  -- ------------------------------------------------------------------
  -- Regular user 2 (VIP tier)
  -- Auth email: asem@smartpark.dev  |  password: User@SmartPark1
  -- ------------------------------------------------------------------
  IF EXISTS (SELECT 1 FROM auth.users WHERE id = v_user2_id) THEN
    INSERT INTO profiles (id, name, phone, user_type, is_admin)
    VALUES (v_user2_id, 'Asem Waleed', '+970-599-000003', 'VIP', FALSE)
    ON CONFLICT (id) DO NOTHING;

    -- Seed vehicle for user 2
    INSERT INTO vehicles (user_id, plate_number, model, color)
    VALUES (v_user2_id, '2-78901', 'Hyundai Elantra', 'Silver')
    ON CONFLICT (plate_number) DO NOTHING;

    RAISE NOTICE 'User 2 profile + vehicle seeded: %', v_user2_id;
  ELSE
    RAISE NOTICE 'User 2 auth user not found (UUID: %). Create via Auth dashboard first.', v_user2_id;
  END IF;

END $$;

-- =============================================================================
-- Verification queries — run these to confirm the seed worked
-- =============================================================================
-- SELECT slot_number, floor, slot_type, is_available FROM parking_slots ORDER BY floor, slot_number;
-- SELECT id, name, user_type, is_admin FROM profiles;
-- SELECT plate_number, model FROM vehicles;
