-- Phase 1: paid / billable / overtime / holiday-work hours on every timesheet entry,
-- site-aware holidays in timesheet generation, and client approval on leave.
--
-- Hours rules (per entry, recalculated on every insert/update by a trigger):
--   worked hours        = actual logout - actual login
--   scheduled work day  : billable = paid = worked up to the site's daily overtime
--                         threshold (default 8h); anything above is overtime_hours.
--   non-scheduled day   : all worked hours are overtime_hours (paid/billable 0 until
--                         overtime approval exists - Phase 2).
--   holiday (site or company calendar): paid = standard daily hours; any hours worked
--                         are holiday_work_hours (paid at the site's holiday multiplier,
--                         default 2x) and billable.
--   paid leave          : leave_hours = standard (half for a half day); paid = leave + worked.
--                         Billable only on scheduled days and only if the client approved
--                         the leave (client_approved_leave_billable_hours, default 8).
--                         Leave on a non-working day: 0 worked, still paid.
--   loss of pay         : paid/billable = hours actually worked (half-day LOP), else 0.
--   non-billable assignment, or no client assignment: billable = 0.
-- Pay rates, currency and invoice amounts stay in the billing app.

alter table public.leave_requests
  add column client_approved boolean not null default false;

comment on column public.leave_requests.client_approved is
  'Client has approved this leave; such leave is billable (default 8h per working day). Evidence upload follows in Phase 2.';

alter table public.timesheet_entries
  add column client_site_id uuid references public.client_sites(id),
  add column is_holiday boolean not null default false,
  add column leave_hours numeric(5,2) not null default 0,
  add column paid_hours numeric(5,2) not null default 0,
  add column billable_hours numeric(5,2) not null default 0,
  add column overtime_hours numeric(5,2) not null default 0,
  add column holiday_work_hours numeric(5,2) not null default 0;

create index timesheet_entries_site_date_idx
  on public.timesheet_entries (client_site_id, work_date);

create or replace function public.compute_timesheet_entry_hours()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_worked numeric := 0;
  v_policy record;
  v_assignment record;
  v_billable_assignment boolean := false;
  v_leave record;
  v_is_working_day boolean := new.scheduled_login_at is not null;
  v_leave_share numeric;
begin
  if new.actual_login_at is not null and new.actual_logout_at is not null then
    v_worked := round((extract(epoch from (new.actual_logout_at - new.actual_login_at)) / 3600)::numeric, 2);
  end if;

  select employee_assignments.client_site_id, employee_assignments.is_billable
  into v_assignment
  from public.employee_assignments
  where employee_assignments.employee_id = new.employee_id
    and employee_assignments.effective_from <= new.work_date
    and (employee_assignments.effective_to is null or employee_assignments.effective_to >= new.work_date)
  order by employee_assignments.effective_from desc
  limit 1;

  new.client_site_id := v_assignment.client_site_id;
  v_billable_assignment := coalesce(v_assignment.is_billable, false);

  select * into v_policy
  from public.client_site_policy_on(new.client_site_id, new.work_date);

  new.is_holiday := new.holiday_id is not null;
  new.leave_hours := 0;
  new.paid_hours := 0;
  new.billable_hours := 0;
  new.overtime_hours := 0;
  new.holiday_work_hours := 0;

  if new.day_status in ('not_joined', 'after_last_working_date', 'upcoming') then
    null;

  elsif new.holiday_id is not null then
    new.paid_hours := v_policy.standard_daily_hours;
    new.holiday_work_hours := v_worked;
    new.billable_hours := v_worked;

  elsif new.leave_request_id is not null then
    select leave_requests.client_approved
    into v_leave
    from public.leave_requests
    where leave_requests.id = new.leave_request_id;

    v_leave_share := case when new.is_full_day_leave then 1 else 0.5 end;

    if new.day_status = 'loss_of_pay' then
      new.paid_hours := v_worked;
      new.billable_hours := v_worked;
    else
      new.leave_hours := v_policy.standard_daily_hours * v_leave_share;
      new.paid_hours := new.leave_hours + v_worked;
      new.billable_hours := v_worked
        + case
            when v_is_working_day and coalesce(v_leave.client_approved, false)
              then v_policy.client_approved_leave_billable_hours * v_leave_share
            else 0
          end;
    end if;

  elsif v_worked > 0 then
    if v_is_working_day then
      new.paid_hours := least(v_worked, v_policy.daily_overtime_after_hours);
      new.billable_hours := new.paid_hours;
      new.overtime_hours := greatest(v_worked - v_policy.daily_overtime_after_hours, 0);
    else
      new.overtime_hours := v_worked;
    end if;
  end if;

  if not v_billable_assignment then
    new.billable_hours := 0;
  end if;

  return new;
end;
$$;

create trigger compute_timesheet_entry_hours
before insert or update on public.timesheet_entries
for each row execute function public.compute_timesheet_entry_hours();

-- Recalculate entries when a leave's client approval changes (approved weeks included,
-- since client approval often arrives after the week is closed).
create or replace function public.recompute_entries_after_leave_client_approval()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.timesheet_entries
  set updated_at = now()
  where timesheet_entries.leave_request_id = new.id;
  return new;
end;
$$;

create trigger recompute_entries_after_leave_client_approval
after update of client_approved on public.leave_requests
for each row
when (old.client_approved is distinct from new.client_approved)
execute function public.recompute_entries_after_leave_client_approval();

revoke execute on function public.compute_timesheet_entry_hours(),
  public.recompute_entries_after_leave_client_approval()
  from public, anon, authenticated;

-- Timesheet generation: site-aware holidays, and actual hours are no longer pre-filled
-- from the schedule (employees must enter them). Otherwise unchanged from the baseline.
CREATE OR REPLACE FUNCTION "public"."generate_timesheet_week_without_auto_approval"("p_employee_id" "uuid", "p_week_start" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_profile record;
  v_week public.timesheet_weeks%rowtype;
  v_work_date date;
  v_schedule record;
  v_schedule_day record;
  v_holiday record;
  v_leave record;
  v_timezone text;
  v_scheduled_login_at timestamptz;
  v_scheduled_logout_at timestamptz;
  v_generated_login_at timestamptz;
  v_generated_logout_at timestamptz;
  v_actual_login_at timestamptz;
  v_actual_logout_at timestamptz;
  v_day_status text;
  v_entry_source text;
  v_is_full_day_leave boolean;
  v_leave_type_id uuid;
  v_leave_request_id uuid;
  v_holiday_id uuid;
  v_schedule_version_id uuid;
begin
  if p_employee_id is null
    or p_week_start is null
    or extract(isodow from p_week_start) <> 1
  then
    raise exception 'A valid employee and Monday week-start date are required.';
  end if;

  if v_auth_role not in ('', 'service_role')
    and not public.timesheet_can_manage_employee(p_employee_id)
  then
    raise exception 'You cannot generate this employee timesheet.';
  end if;

  select
    profiles.id,
    profiles.manager_id,
    profiles.date_of_joining,
    profiles.last_working_date
  into v_profile
  from public.profiles
  where profiles.id = p_employee_id;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_employee_id::text || ':' || p_week_start::text, 0)
  );

  insert into public.timesheet_weeks (
    employee_id,
    manager_id,
    week_start,
    week_end
  )
  values (
    p_employee_id,
    v_profile.manager_id,
    p_week_start,
    p_week_start + 6
  )
  on conflict (employee_id, week_start)
  do update set
    manager_id = case
      when timesheet_weeks.status in ('draft', 'returned')
        then excluded.manager_id
      else timesheet_weeks.manager_id
    end,
    updated_at = case
      when timesheet_weeks.status in ('draft', 'returned')
        then now()
      else timesheet_weeks.updated_at
    end
  returning * into v_week;

  for v_work_date in
    select generate_series(
      p_week_start,
      p_week_start + 6,
      interval '1 day'
    )::date
  loop
    v_timezone := 'UTC';
    v_scheduled_login_at := null;
    v_scheduled_logout_at := null;
    v_generated_login_at := null;
    v_generated_logout_at := null;
    v_actual_login_at := null;
    v_actual_logout_at := null;
    v_day_status := 'missing_entry';
    v_entry_source := 'system';
    v_is_full_day_leave := false;
    v_leave_type_id := null;
    v_leave_request_id := null;
    v_holiday_id := null;
    v_schedule_version_id := null;

    select
      employee_schedule_versions.id,
      employee_schedule_versions.working_timezone
    into v_schedule
    from public.employee_schedule_versions
    where employee_schedule_versions.employee_id = p_employee_id
      and employee_schedule_versions.status = 'approved'
      and employee_schedule_versions.effective_from <= v_work_date
      and (
        employee_schedule_versions.effective_to is null
        or employee_schedule_versions.effective_to >= v_work_date
      )
    order by employee_schedule_versions.effective_from desc
    limit 1;

    if found then
      v_schedule_version_id := v_schedule.id;
      v_timezone := v_schedule.working_timezone;

      select
        employee_schedule_days.is_working_day,
        employee_schedule_days.login_time,
        employee_schedule_days.logout_time
      into v_schedule_day
      from public.employee_schedule_days
      where employee_schedule_days.schedule_version_id = v_schedule.id
        and employee_schedule_days.iso_weekday =
          extract(isodow from v_work_date)::integer;

      if coalesce(v_schedule_day.is_working_day, false) then
        v_scheduled_login_at :=
          (v_work_date + v_schedule_day.login_time) at time zone v_timezone;
        v_scheduled_logout_at :=
          (
            v_work_date
            + case
              when v_schedule_day.logout_time <= v_schedule_day.login_time
                then 1
              else 0
            end
            + v_schedule_day.logout_time
          ) at time zone v_timezone;
      end if;
    end if;

    if v_profile.date_of_joining is not null
      and v_work_date < v_profile.date_of_joining
    then
      v_scheduled_login_at := null;
      v_scheduled_logout_at := null;
      v_day_status := 'not_joined';
    elsif v_profile.last_working_date is not null
      and v_work_date > v_profile.last_working_date
    then
      v_scheduled_login_at := null;
      v_scheduled_logout_at := null;
      v_day_status := 'after_last_working_date';
    else
      -- Phase 1: the employee's client-site calendar when assigned,
      -- otherwise the company-wide calendar.
      select site_holiday.id, site_holiday.name
      into v_holiday
      from public.employee_holiday_on(p_employee_id, v_work_date) as site_holiday;

      if found then
        v_holiday_id := v_holiday.id;
        v_day_status := 'company_holiday';
        v_entry_source := 'holiday';
      else
        select
          leave_requests.id,
          leave_requests.leave_type_id,
          leave_requests.is_half_day,
          leave_requests.half_day_date,
          leave_types.code,
          leave_types.name,
          leave_types.is_paid
        into v_leave
        from public.leave_requests
        join public.leave_types
          on leave_types.id = leave_requests.leave_type_id
        where leave_requests.employee_id = p_employee_id
          and leave_requests.status = 'approved'
          and v_work_date between
            leave_requests.start_date and leave_requests.end_date
        order by leave_requests.created_at desc
        limit 1;

        if found then
          v_leave_request_id := v_leave.id;
          v_leave_type_id := v_leave.leave_type_id;
          v_is_full_day_leave := not (
            coalesce(v_leave.is_half_day, false)
            and coalesce(v_leave.half_day_date, v_work_date) = v_work_date
          );
          v_day_status := case
            when coalesce(v_leave.is_paid, false) = false
              or lower(coalesce(v_leave.code, '')) in (
                'lop',
                'loss_of_pay',
                'leave_without_pay',
                'unpaid_leave'
              )
              then 'loss_of_pay'
            else 'approved_leave'
          end;
          v_entry_source := 'leave';

          if not v_is_full_day_leave then
            v_generated_login_at := null;
            v_generated_logout_at := null;
            v_actual_login_at := null;
            v_actual_logout_at := null;
          end if;
        elsif v_scheduled_login_at is not null then
          -- Phase 1: hours are no longer pre-filled from the schedule. The scheduled
          -- times are kept as a suggestion; the employee must enter actual hours.
          v_generated_login_at := v_scheduled_login_at;
          v_generated_logout_at := v_scheduled_logout_at;
          v_actual_login_at := null;
          v_actual_logout_at := null;
          v_day_status := 'missing_entry';
          v_entry_source := 'schedule_generated';
        elsif v_schedule_version_id is not null then
          v_day_status := 'weekly_off';
          v_entry_source := 'schedule_generated';
        end if;
      end if;
    end if;

    insert into public.timesheet_entries (
      week_id,
      employee_id,
      schedule_version_id,
      work_date,
      working_timezone,
      scheduled_login_at,
      scheduled_logout_at,
      generated_login_at,
      generated_logout_at,
      actual_login_at,
      actual_logout_at,
      day_status,
      leave_request_id,
      leave_type_id,
      holiday_id,
      is_full_day_leave,
      entry_source
    )
    values (
      v_week.id,
      p_employee_id,
      v_schedule_version_id,
      v_work_date,
      v_timezone,
      v_scheduled_login_at,
      v_scheduled_logout_at,
      v_generated_login_at,
      v_generated_logout_at,
      v_actual_login_at,
      v_actual_logout_at,
      v_day_status,
      v_leave_request_id,
      v_leave_type_id,
      v_holiday_id,
      v_is_full_day_leave,
      v_entry_source
    )
    on conflict (employee_id, work_date)
    do update set
      week_id = excluded.week_id,
      schedule_version_id = excluded.schedule_version_id,
      working_timezone = excluded.working_timezone,
      scheduled_login_at = excluded.scheduled_login_at,
      scheduled_logout_at = excluded.scheduled_logout_at,
      generated_login_at = excluded.generated_login_at,
      generated_logout_at = excluded.generated_logout_at,
      actual_login_at = excluded.actual_login_at,
      actual_logout_at = excluded.actual_logout_at,
      day_status = excluded.day_status,
      leave_request_id = excluded.leave_request_id,
      leave_type_id = excluded.leave_type_id,
      holiday_id = excluded.holiday_id,
      is_full_day_leave = excluded.is_full_day_leave,
      entry_source = excluded.entry_source,
      updated_at = now()
    where timesheet_entries.manually_modified = false
      and v_week.status in ('draft', 'returned');
  end loop;

  select *
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = v_week.id;

  return jsonb_build_object(
    'week', to_jsonb(v_week),
    'entries', (
      select coalesce(
        jsonb_agg(to_jsonb(timesheet_entries)
          order by timesheet_entries.work_date),
        '[]'::jsonb
      )
      from public.timesheet_entries
      where timesheet_entries.week_id = v_week.id
    )
  );
end;
$$;


-- Backfill hours on existing entries (fires compute_timesheet_entry_hours).
update public.timesheet_entries set updated_at = updated_at;
