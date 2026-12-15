# Verifinity HRMS

Employee management, onboarding, leave and timesheets. React + Vite frontend; Supabase (Postgres, Auth, Storage) backend; deployed on Vercel.

## Local development

Local development runs against a **local Supabase in Docker**, never the production project.

Prerequisites: Node, Docker Desktop (running).

```bash
npm install
npx supabase start        # first run downloads images; applies migrations + supabase/seed.sql
npx supabase status -o env
```

Create `.env.local` (git-ignored; overrides `.env`, which points at production):

```
VITE_SUPABASE_URL=<API_URL from status>
VITE_SUPABASE_ANON_KEY=<ANON_KEY from status>
VITE_ENABLE_DEV_LOGIN=true
```

Then `npm run dev` and open http://localhost:5173. The sign-in page shows a **Dev login** panel
(dev server only) with one button per test role: admin, hr, manager, employee, payroll.
Test users and data come from `supabase/seed.sql` and contain no production data.

Reset the local database to a clean baseline + seed: `npx supabase db reset --local`.

Notes:
- Supabase Studio is disabled in `supabase/config.jsonc` (its container hung on start). Use `psql postgresql://postgres:postgres@127.0.0.1:54322/postgres` instead.
- Without a `.env.local`, `npm run dev` talks to **production**.

## Database migrations

- `supabase/migrations/20260819000000_baseline_prod_schema.sql` is a full schema dump of production taken on 2026-12-15. Production was originally changed by hand in the SQL editor, so this dump is the source of truth.
- `supabase/migrations_legacy/` keeps the earlier hand-applied migrations for history. They are not applied.
- New changes go in new files under `supabase/migrations/`, are tested locally with `npx supabase db reset --local`, and are applied to production only after review.
