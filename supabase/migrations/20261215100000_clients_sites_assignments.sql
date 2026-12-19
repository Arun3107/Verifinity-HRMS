-- Phase 1: clients, client sites (client x country), attendance policies,
-- employee assignments and per-site holiday calendars.
--
-- Rates, currency and invoices stay in the billing app (exordiom-sow-app).
-- clients.external_client_id links a client to its record there.

-- ---------------------------------------------------------------------------
-- Clients and sites
-- ---------------------------------------------------------------------------
create table public.clients (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  external_client_id text,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint clients_name_not_blank check (length(trim(name)) > 0)
);
create unique index clients_name_key on public.clients (lower(trim(name)));
create unique index clients_external_client_id_key
  on public.clients (external_client_id) where external_client_id is not null;

comment on table public.clients is
  'Client companies employees are placed with. Rates and invoices live in the billing app.';
comment on column public.clients.external_client_id is
  'Client id in the billing app (exordiom-sow-app), used to match hours to invoices.';

create table public.client_sites (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients(id),
  name text not null,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  timezone text not null,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint client_sites_name_not_blank check (length(trim(name)) > 0),
  constraint client_sites_timezone_valid check (now() at time zone timezone is not null)
);
create unique index client_sites_client_name_key
  on public.client_sites (client_id, lower(trim(name)));
create index client_sites_client_idx on public.client_sites (client_id);

comment on table public.client_sites is
  'A client at one location (e.g. Netlify - India). Holidays and attendance policy attach here.';

-- ---------------------------------------------------------------------------
-- Attendance policy per site, versioned by effective date
-- ---------------------------------------------------------------------------
create table public.client_site_policies (
  id uuid primary key default gen_random_uuid(),
  client_site_id uuid not null references public.client_sites(id),
  effective_from date not null,
  standard_daily_hours numeric(4,2) not null default 8
    check (standard_daily_hours > 0 and standard_daily_hours <= 24),
  standard_weekly_hours numeric(5,2) not null default 40
    check (standard_weekly_hours > 0 and standard_weekly_hours <= 168),
  daily_overtime_after_hours numeric(4,2) not null default 8
    check (daily_overtime_after_hours > 0 and daily_overtime_after_hours <= 24),
  overtime_multiplier numeric(4,2) not null default 1.5 check (overtime_multiplier >= 1),
  holiday_work_multiplier numeric(4,2) not null default 2 check (holiday_work_multiplier >= 1),
  overtime_requires_client_approval boolean not null default true,
  client_approved_leave_billable_hours numeric(4,2) not null default 8
    check (client_approved_leave_billable_hours >= 0 and client_approved_leave_billable_hours <= 24),
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (client_site_id, effective_from)
);

comment on table public.client_site_policies is
  'Attendance rules per client site. The row with the latest effective_from on or before a date applies.';

-- ---------------------------------------------------------------------------
-- Which site an employee works for, over time
-- ---------------------------------------------------------------------------
create table public.employee_assignments (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.profiles(id),
  client_site_id uuid not null references public.client_sites(id),
  effective_from date not null,
  effective_to date,
  is_billable boolean not null default true,
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (effective_to is null or effective_to >= effective_from)
);
create index employee_assignments_employee_idx
  on public.employee_assignments (employee_id, effective_from desc);
create index employee_assignments_site_idx on public.employee_assignments (client_site_id);

comment on table public.employee_assignments is
  'Employee placement at a client site. One assignment per employee per date; no overlaps.';

create or replace function public.prevent_overlapping_employee_assignments()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('employee_assignment:' || new.employee_id::text, 0));

  if exists (
    select 1
    from public.employee_assignments other
    where other.employee_id = new.employee_id
      and other.id <> new.id
      and daterange(other.effective_from, other.effective_to, '[]')
        && daterange(new.effective_from, new.effective_to, '[]')
  ) then
    raise exception 'This employee already has an assignment overlapping % to %.',
      new.effective_from, coalesce(new.effective_to::text, 'open-ended');
  end if;

  new.updated_at := now();
  return new;
end;
$$;

create trigger prevent_overlapping_employee_assignments
before insert or update on public.employee_assignments
for each row execute function public.prevent_overlapping_employee_assignments();

-- ---------------------------------------------------------------------------
-- Holidays per site. client_site_id null = company-wide (internal staff).
-- ---------------------------------------------------------------------------
alter table public.holiday_calendar
  add column client_site_id uuid references public.client_sites(id);

alter table public.holiday_calendar
  drop constraint holiday_calendar_holiday_date_key;

alter table public.holiday_calendar
  add constraint holiday_calendar_date_site_key
  unique nulls not distinct (holiday_date, client_site_id);

create index holiday_calendar_site_date_idx
  on public.holiday_calendar (client_site_id, holiday_date);

comment on column public.holiday_calendar.client_site_id is
  'Site the holiday applies to. Null = company-wide, used only for employees with no client assignment on that date.';

-- ---------------------------------------------------------------------------
-- Lookup helpers
-- ---------------------------------------------------------------------------
create or replace function public.employee_client_site_on(p_employee_id uuid, p_date date)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select employee_assignments.client_site_id
  from public.employee_assignments
  where employee_assignments.employee_id = p_employee_id
    and employee_assignments.effective_from <= p_date
    and (employee_assignments.effective_to is null or employee_assignments.effective_to >= p_date)
  order by employee_assignments.effective_from desc
  limit 1;
$$;

-- Policy for a site on a date. Falls back to defaults (8h/day, 40h/week, 2x holiday work)
-- when a site has no policy yet or the employee has no site.
create or replace function public.client_site_policy_on(p_client_site_id uuid, p_date date)
returns table (
  standard_daily_hours numeric,
  standard_weekly_hours numeric,
  daily_overtime_after_hours numeric,
  overtime_multiplier numeric,
  holiday_work_multiplier numeric,
  overtime_requires_client_approval boolean,
  client_approved_leave_billable_hours numeric
)
language sql
stable
security definer
set search_path = public
as $$
  select
    coalesce(p.standard_daily_hours, 8),
    coalesce(p.standard_weekly_hours, 40),
    coalesce(p.daily_overtime_after_hours, 8),
    coalesce(p.overtime_multiplier, 1.5),
    coalesce(p.holiday_work_multiplier, 2),
    coalesce(p.overtime_requires_client_approval, true),
    coalesce(p.client_approved_leave_billable_hours, 8)
  from (select 1) as defaults
  left join lateral (
    select client_site_policies.*
    from public.client_site_policies
    where client_site_policies.client_site_id = p_client_site_id
      and client_site_policies.effective_from <= p_date
    order by client_site_policies.effective_from desc
    limit 1
  ) as p on true;
$$;

-- Holiday for an employee on a date: their site's calendar when assigned,
-- otherwise the company-wide calendar.
create or replace function public.employee_holiday_on(p_employee_id uuid, p_date date)
returns table (id uuid, name text, client_site_id uuid)
language sql
stable
security definer
set search_path = public
as $$
  select holiday_calendar.id, holiday_calendar.name, holiday_calendar.client_site_id
  from public.holiday_calendar
  where holiday_calendar.holiday_date = p_date
    and holiday_calendar.is_active = true
    and holiday_calendar.client_site_id is not distinct from
      public.employee_client_site_on(p_employee_id, p_date)
  limit 1;
$$;

-- ---------------------------------------------------------------------------
-- Keep timesheets in step when assignments change
-- ---------------------------------------------------------------------------
create or replace function public.refresh_timesheets_after_assignment_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee_id uuid := coalesce(new.employee_id, old.employee_id);
  v_from date := least(coalesce(new.effective_from, old.effective_from), coalesce(old.effective_from, new.effective_from));
  v_to date := greatest(
    coalesce(new.effective_to, current_date + 13),
    coalesce(old.effective_to, current_date + 13)
  );
  v_week_start date;
begin
  -- Only regenerate a bounded window: from the earlier start up to two weeks ahead.
  v_to := least(v_to, current_date + 13);
  v_week_start := (v_from - (extract(isodow from v_from)::integer - 1))::date;

  while v_week_start <= v_to loop
    perform public.generate_timesheet_week(v_employee_id, v_week_start);
    v_week_start := v_week_start + 7;
  end loop;

  -- Days the employee already filled in are kept by the generator, so recompute their
  -- site / paid / billable hours explicitly. Approved and locked weeks stay frozen.
  update public.timesheet_entries
  set updated_at = now()
  from public.timesheet_weeks
  where timesheet_weeks.id = timesheet_entries.week_id
    and timesheet_entries.employee_id = v_employee_id
    and timesheet_entries.work_date between v_from and v_to
    and timesheet_weeks.status in ('draft', 'returned', 'submitted');

  return coalesce(new, old);
end;
$$;

create trigger refresh_timesheets_after_assignment_change
after insert or update or delete on public.employee_assignments
for each row execute function public.refresh_timesheets_after_assignment_change();

-- ---------------------------------------------------------------------------
-- Row-level security
-- ---------------------------------------------------------------------------
alter table public.clients enable row level security;
alter table public.client_sites enable row level security;
alter table public.client_site_policies enable row level security;
alter table public.employee_assignments enable row level security;

create policy clients_select on public.clients
  for select to authenticated using (true);
create policy clients_manage_hr_admin on public.clients
  for all to authenticated using (public.is_hr_admin()) with check (public.is_hr_admin());

create policy client_sites_select on public.client_sites
  for select to authenticated using (true);
create policy client_sites_manage_hr_admin on public.client_sites
  for all to authenticated using (public.is_hr_admin()) with check (public.is_hr_admin());

create policy client_site_policies_select on public.client_site_policies
  for select to authenticated using (true);
create policy client_site_policies_manage_hr_admin on public.client_site_policies
  for all to authenticated using (public.is_hr_admin()) with check (public.is_hr_admin());

create policy employee_assignments_select on public.employee_assignments
  for select to authenticated
  using (public.is_admin_like() or public.timesheet_can_manage_employee(employee_id));
create policy employee_assignments_manage_hr_admin on public.employee_assignments
  for all to authenticated using (public.is_hr_admin()) with check (public.is_hr_admin());

-- Default-deny for the anonymous role (see findings S9).
revoke all on public.clients, public.client_sites, public.client_site_policies,
  public.employee_assignments from anon;
revoke execute on function public.employee_client_site_on(uuid, date),
  public.client_site_policy_on(uuid, date),
  public.employee_holiday_on(uuid, date),
  public.refresh_timesheets_after_assignment_change(),
  public.prevent_overlapping_employee_assignments()
  from public, anon;
grant execute on function public.employee_client_site_on(uuid, date),
  public.client_site_policy_on(uuid, date),
  public.employee_holiday_on(uuid, date)
  to authenticated;
