# SmartPark v2 — Supabase Setup

This directory contains all database migrations for the SmartPark v2 Supabase project.
Run them **in order**. Each migration is idempotent — safe to re-run if something goes wrong.

---

## Directory layout

```
supabase/
├── migrations/
│   ├── 001_initial_schema.sql   ← tables, indexes, constraints, RPCs
│   ├── 002_rls_policies.sql     ← Row Level Security policies + GRANT statements
│   └── 003_seed_data.sql        ← 20 parking slots + test user scaffolding
└── README.md                    ← you are here
```

---

## Prerequisites

- A Supabase account at [supabase.com](https://supabase.com) (free tier is fine for development)
- The Supabase CLI installed (optional but recommended for local dev):
  ```bash
  npm install -g supabase
  # or on macOS:
  brew install supabase/tap/supabase
  ```

---

## Step 1 — Create a Supabase project

1. Go to [app.supabase.com](https://app.supabase.com) and sign in.
2. Click **New project**.
3. Fill in:
   - **Name:** `smartpark-v2`
   - **Database password:** choose a strong password and save it — you'll need it for the CLI.
   - **Region:** pick the region closest to Palestine (e.g., `eu-central-1` Frankfurt).
4. Click **Create new project** and wait ~2 minutes for provisioning.

---

## Step 2 — Run migration 001 (schema)

### Option A — Supabase SQL Editor (easiest, no CLI needed)

1. In the Supabase dashboard, open **SQL Editor** (left sidebar).
2. Click **New query**.
3. Paste the full contents of `001_initial_schema.sql`.
4. Click **Run** (or press `Ctrl+Enter` / `Cmd+Enter`).
5. You should see: `Success. No rows returned.`

Verify by opening **Table Editor** — you should see the tables:
`profiles`, `vehicles`, `parking_slots`, `reservations`, `payments`, `gate_logs`, `vehicle_locations`.

### Option B — Supabase CLI (recommended for team projects)

```bash
# From the repo root
supabase link --project-ref <YOUR_PROJECT_REF>
# (Project ref is in Project Settings → General → Reference ID)

supabase db push --file supabase/migrations/001_initial_schema.sql
```

---

## Step 3 — Run migration 002 (RLS policies)

Repeat Step 2 with `002_rls_policies.sql`.

After running, verify RLS is active:
1. Go to **Table Editor** → click any table (e.g., `profiles`).
2. Click the **RLS** button (top-right). It should show **"RLS enabled"** with your policies listed.

Or run this verification query in the SQL Editor:

```sql
SELECT tablename, rowsecurity
FROM pg_tables
WHERE schemaname = 'public'
ORDER BY tablename;
```

Every table should show `rowsecurity = true`.

---

## Step 4 — Create test users in Supabase Auth

You must create Auth users **before** running the seed migration, because
`003_seed_data.sql` references them by UUID.

### Option A — Supabase Dashboard

1. Go to **Authentication → Users** in the Supabase dashboard.
2. Click **Add user → Create new user** for each of the following:

| Role  | Email                     | Password          |
|-------|---------------------------|-------------------|
| Admin | `admin@smartpark.dev`     | `Admin@SmartPark1` |
| User 1 | `habeeb@smartpark.dev`   | `User@SmartPark1`  |
| User 2 | `asem@smartpark.dev`     | `User@SmartPark1`  |

3. After creating each user, click on the user row and copy the **User UID** (a UUID).

### Option B — Supabase Management API

```bash
# Set your service role key (from Project Settings → API → service_role)
export SUPABASE_SERVICE_KEY="your-service-role-key"
export SUPABASE_URL="https://your-project-ref.supabase.co"

curl -X POST "$SUPABASE_URL/auth/v1/admin/users" \
  -H "apikey: $SUPABASE_SERVICE_KEY" \
  -H "Authorization: Bearer $SUPABASE_SERVICE_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "email": "admin@smartpark.dev",
    "password": "Admin@SmartPark1",
    "email_confirm": true,
    "user_metadata": { "name": "SmartPark Admin" }
  }'
# Note the "id" field in the response — that is the UUID.
```

Repeat for `habeeb@smartpark.dev` and `asem@smartpark.dev`.

---

## Step 5 — Update UUIDs in migration 003

Open `003_seed_data.sql` and replace the placeholder UUIDs with the real ones
you copied in Step 4:

```sql
-- Find this block near the top of the DO $$ block:
v_admin_id  UUID := '00000000-0000-0000-0000-000000000001';  -- ← paste admin UUID here
v_user1_id  UUID := '00000000-0000-0000-0000-000000000002';  -- ← paste habeeb UUID here
v_user2_id  UUID := '00000000-0000-0000-0000-000000000003';  -- ← paste asem UUID here
```

---

## Step 6 — Run migration 003 (seed data)

Paste the updated `003_seed_data.sql` into the SQL Editor and run it.

Check the output messages:

```
NOTICE: Admin profile seeded: <uuid>
NOTICE: User 1 profile + vehicle seeded: <uuid>
NOTICE: User 2 profile + vehicle seeded: <uuid>
```

If you see `"auth user not found"` instead, the UUID you pasted doesn't match
a user in `auth.users`. Go back to Step 4 and recopy the UUIDs.

Verify the seed with these queries:

```sql
-- Should return 20 rows
SELECT slot_number, floor, slot_type, is_available
FROM parking_slots
ORDER BY floor, slot_number;

-- Should return 3 rows
SELECT id, name, user_type, is_admin FROM profiles;

-- Should return 2 rows (one vehicle per regular user)
SELECT plate_number, model, color FROM vehicles;
```

---

## Step 7 — Enable Realtime on parking_slots

SmartPark uses Supabase Realtime to push slot updates to all connected browsers instantly.

1. Go to **Database → Replication** (or **Database → Publications**) in the dashboard.
2. Find the `supabase_realtime` publication.
3. Click **Edit** and enable the `parking_slots` table.
4. Click **Save**.

Alternatively, run this in the SQL Editor:

```sql
-- Add parking_slots to the realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE parking_slots;

-- Verify
SELECT tablename FROM pg_publication_tables
WHERE pubname = 'supabase_realtime';
```

---

## Step 8 — Copy API keys to your .env files

1. Go to **Project Settings → API** in the Supabase dashboard.
2. Copy:
   - **Project URL** → `VITE_SUPABASE_URL` (frontend) and `SUPABASE_URL` (backend)
   - **anon public key** → `VITE_SUPABASE_ANON_KEY` (frontend only)
   - **service_role secret key** → `SUPABASE_SERVICE_KEY` (backend only — never expose this in the frontend)

### `frontend/.env`
```env
VITE_SUPABASE_URL=https://your-project-ref.supabase.co
VITE_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6...
VITE_FLASK_URL=http://localhost:5000
```

### `backend/.env`
```env
SUPABASE_URL=https://your-project-ref.supabase.co
SUPABASE_SERVICE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6...
FRONTEND_URL=http://localhost:5173
FLASK_SECRET_KEY=change-this-to-a-long-random-string
PARKING_LAT=32.2211
PARKING_LNG=35.2544
GEOFENCE_RADIUS_M=300
PRICE_PER_HOUR=2.50
FLASK_DEBUG=1
```

> ⚠️ **Never commit `.env` files.** Both are already in `.gitignore`.
> Commit only `.env.example` files with placeholder values.

---

## Verifying the full setup

After completing all 8 steps, run this checklist query to confirm everything is in order:

```sql
-- 1. All tables exist
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'public'
ORDER BY table_name;
-- Expected: gate_logs, parking_slots, payments, profiles, reservations, vehicle_locations, vehicles

-- 2. RLS is enabled on all tables
SELECT tablename, rowsecurity FROM pg_tables
WHERE schemaname = 'public' ORDER BY tablename;
-- All should show rowsecurity = true

-- 3. RPCs exist
SELECT routine_name FROM information_schema.routines
WHERE routine_schema = 'public' AND routine_type = 'FUNCTION'
ORDER BY routine_name;
-- Expected: book_slot, end_parking, handle_new_user, is_admin, update_updated_at_column

-- 4. Slots are seeded
SELECT COUNT(*) FROM parking_slots;
-- Expected: 20

-- 5. Realtime is enabled
SELECT tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime';
-- Expected: parking_slots (at minimum)
```

---

## Troubleshooting

| Error | Cause | Fix |
|-------|-------|-----|
| `relation "auth.users" does not exist` | Running outside Supabase | Use the Supabase SQL Editor, not a plain psql connection |
| `duplicate key value violates unique constraint` | Migration run twice | Safe to ignore — all INSERTs use `ON CONFLICT DO NOTHING` |
| `NOTICE: auth user not found` | UUID mismatch in 003 | Re-copy the UUID from Auth → Users and update the seed file |
| RLS blocks your test query | You're logged in as anon | Use the service role key in the SQL Editor, or add `SET role = postgres;` |
| `permission denied for table profiles` | RLS policy missing | Re-run `002_rls_policies.sql` |

---

## Re-running migrations (full reset)

If you need a clean slate during development:

```sql
-- ⚠️  DESTRUCTIVE — drops all SmartPark tables. Use only in development.
DROP TABLE IF EXISTS vehicle_locations, gate_logs, payments, reservations, parking_slots, vehicles, profiles CASCADE;
DROP FUNCTION IF EXISTS book_slot, end_parking, handle_new_user, is_admin, update_updated_at_column CASCADE;
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
```

Then re-run `001`, `002`, and `003` in order.
