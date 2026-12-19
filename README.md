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

## Production deploys

Merging to `main` runs `.github/workflows/deploy-production.yml`:

1. applies pending migrations to the production database (`supabase db push`);
2. only if that succeeds, triggers the Vercel production deploy through a deploy hook.

Vercel does not deploy `main` by itself (`git.deploymentEnabled` in `vercel.json`), so the site
can't go live before the database it needs. Branch previews still deploy automatically.
If a migration fails, nothing is deployed: fix it and re-run the workflow from the Actions tab.

Test migrations on staging (`npx supabase db push --linked` with the CLI linked to staging)
before merging: the workflow applies them to production without asking.

One-time setup, in GitHub → Settings → Environments → **Production** (Vercel already created it):

| Kind | Name | Value |
|------|------|-------|
| Variable | `SUPABASE_PROJECT_REF` | the production project's ref (Supabase → Project Settings → General) |
| Secret | `SUPABASE_ACCESS_TOKEN` | a Supabase personal access token (supabase.com → Account → Access Tokens) |
| Secret (optional) | `SUPABASE_DB_PASSWORD` | only if linking asks for it: the production database password (Project Settings → Database) |
| Secret | `VERCEL_DEPLOY_HOOK` | Vercel → Project Settings → Git → Deploy Hooks → create one for branch `main` |

Optionally add **required reviewers** to the environment, so each production deploy waits for approval.
Until everything is set, the workflow stops at its first step and nothing is migrated or deployed.
