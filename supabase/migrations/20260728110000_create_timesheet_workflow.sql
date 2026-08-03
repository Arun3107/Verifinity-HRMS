alter table public.profiles
add column if not exists last_working_date date;

do $block$
begin
  if not exists (
    select 1
    from pg_constraint
    where pg_constraint.conname = 'profiles_last_working_date_check'
      and pg_constraint.conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
    add constraint profiles_last_working_date_check
    check (
      last_working_date is null
      or date_of_joining is null
      or last_working_date >= date_of_joining
    );
  end if;
end;
$block$;

create table if not exists public.timesheet_weeks (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.profiles(id),
  manager_id uuid references public.profiles(id),
  week_start date not null,
  week_end date not null,
  status text not null default 'draft' check (
    status in ('draft', 'submitted', 'returned', 'approved', 'locked')
  ),
  submitted_by uuid references public.profiles(id),
  submitted_at timestamptz,
  manager_comments text,
  approved_by uuid references public.profiles(id),
  approved_at timestamptz,
  locked_by uuid references public.profiles(id),
  locked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id, week_start),
  check (extract(isodow from week_start) = 1),
  check (week_end = week_start + 6)
);

create index if not exists timesheet_weeks_status_start_idx
on public.timesheet_weeks(status, week_start desc);

create index if not exists timesheet_weeks_manager_start_idx
on public.timesheet_weeks(manager_id, week_start desc);

create table if not exists public.timesheet_entries (
  id uuid primary key default gen_random_uuid(),
  week_id uuid not null references public.timesheet_weeks(id) on delete cascade,
  employee_id uuid not null references public.profiles(id),
  schedule_version_id uuid references public.employee_schedule_versions(id),
  work_date date not null,
  working_timezone text not null,
  scheduled_login_at timestamptz,
  scheduled_logout_at timestamptz,
  generated_login_at timestamptz,
  generated_logout_at timestamptz,
  actual_login_at timestamptz,
  actual_logout_at timestamptz,
  hours_worked numeric generated always as (
    case
      when actual_login_at is null or actual_logout_at is null then 0
      else round(
        (extract(epoch from (actual_logout_at - actual_login_at)) / 3600)::numeric,
        2
      )
    end
  ) stored,
  day_status text not null check (
    day_status in (
      'worked',
      'modified',
      'worked_non_scheduled',
      'weekly_off',
      'approved_leave',
      'loss_of_pay',
      'company_holiday',
      'not_joined',
      'after_last_working_date',
      'missing_entry'
    )
  ),
  leave_request_id uuid references public.leave_requests(id),
  leave_type_id uuid references public.leave_types(id),
  holiday_id uuid references public.holiday_calendar(id),
  is_full_day_leave boolean not null default false,
  employee_remarks text,
  edit_reason text,
  entry_source text not null check (
    entry_source in (
      'schedule_generated',
      'leave',
      'holiday',
      'system',
      'employee_added',
      'admin_corrected'
    )
  ),
  manually_modified boolean not null default false,
  last_modified_by uuid references public.profiles(id),
  last_modified_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id, work_date),
  check (
    (
      actual_login_at is null
      and actual_logout_at is null
    )
    or (
      actual_login_at is not null
      and actual_logout_at is not null
      and actual_logout_at > actual_login_at
    )
  ),
  check (
    (
      scheduled_login_at is null
      and scheduled_logout_at is null
    )
    or (
      scheduled_login_at is not null
      and scheduled_logout_at is not null
      and scheduled_logout_at > scheduled_login_at
    )
  )
);

create index if not exists timesheet_entries_week_date_idx
on public.timesheet_entries(week_id, work_date);

create index if not exists timesheet_entries_modified_idx
on public.timesheet_entries(work_date desc)
where manually_modified = true;

create index if not exists timesheet_entries_leave_request_idx
on public.timesheet_entries(leave_request_id)
where leave_request_id is not null;

create table if not exists public.timesheet_week_history (
  id uuid primary key default gen_random_uuid(),
  week_id uuid not null references public.timesheet_weeks(id) on delete cascade,
  employee_id uuid not null references public.profiles(id),
  action text not null check (
    action in (
      'submitted',
      'submitted_on_behalf',
      'returned',
      'approved',
      'approved_on_behalf',
      'unlocked'
    )
  ),
  previous_status text,
  new_status text not null,
  comments text,
  acted_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create index if not exists timesheet_week_history_week_idx
on public.timesheet_week_history(week_id, created_at desc);

alter table public.timesheet_weeks enable row level security;
alter table public.timesheet_entries enable row level security;
alter table public.timesheet_week_history enable row level security;

drop policy if exists timesheet_weeks_select
on public.timesheet_weeks;

create policy timesheet_weeks_select
on public.timesheet_weeks
for select
to authenticated
using (public.timesheet_can_manage_employee(employee_id));

drop policy if exists timesheet_entries_select
on public.timesheet_entries;

create policy timesheet_entries_select
on public.timesheet_entries
for select
to authenticated
using (public.timesheet_can_manage_employee(employee_id));

drop policy if exists timesheet_week_history_select
on public.timesheet_week_history;

create policy timesheet_week_history_select
on public.timesheet_week_history
for select
to authenticated
using (public.timesheet_can_manage_employee(employee_id));

revoke all privileges
on table
  public.timesheet_weeks,
  public.timesheet_entries,
  public.timesheet_week_history
from anon;

revoke insert, update, delete
on table
  public.timesheet_weeks,
  public.timesheet_entries,
  public.timesheet_week_history
from authenticated;

grant select
on table
  public.timesheet_weeks,
  public.timesheet_entries,
  public.timesheet_week_history
to authenticated;

create or replace function public.generate_timesheet_week(
  p_employee_id uuid,
  p_week_start date
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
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
      select holiday_calendar.id, holiday_calendar.name
      into v_holiday
      from public.holiday_calendar
      where holiday_calendar.holiday_date = v_work_date
        and holiday_calendar.is_active = true
      limit 1;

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
          v_generated_login_at := v_scheduled_login_at;
          v_generated_logout_at := v_scheduled_logout_at;
          v_actual_login_at := v_scheduled_login_at;
          v_actual_logout_at := v_scheduled_logout_at;
          v_day_status := 'worked';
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
$function$;

create or replace function public.generate_all_timesheet_weeks(
  p_week_start date
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_actor_role text;
  v_employee record;
  v_generated integer := 0;
begin
  if p_week_start is null or extract(isodow from p_week_start) <> 1 then
    raise exception 'A Monday week-start date is required.';
  end if;

  if v_auth_role not in ('', 'service_role') then
    select profiles.role
    into v_actor_role
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
    limit 1;

    if v_actor_role not in ('admin', 'hr') then
      raise exception 'Admin or HR access is required.';
    end if;
  end if;

  for v_employee in
    select profiles.id
    from public.profiles
    where profiles.is_active = true
      and (
        profiles.date_of_joining is null
        or profiles.date_of_joining <= p_week_start + 6
      )
      and (
        profiles.last_working_date is null
        or profiles.last_working_date >= p_week_start
      )
  loop
    perform public.generate_timesheet_week(v_employee.id, p_week_start);
    v_generated := v_generated + 1;
  end loop;

  return jsonb_build_object('generated_weeks', v_generated);
end;
$function$;

create or replace function public.update_timesheet_entry(
  p_entry_id uuid,
  p_actual_login_local timestamp,
  p_actual_logout_local timestamp,
  p_employee_remarks text,
  p_edit_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_entry public.timesheet_entries%rowtype;
  v_week_status text;
  v_actual_login_at timestamptz;
  v_actual_logout_at timestamptz;
  v_old_value jsonb;
  v_times_changed boolean;
  v_new_status text;
  v_new_source text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_entries.*
  into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id
  for update;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  select timesheet_weeks.status
  into v_week_status
  from public.timesheet_weeks
  where timesheet_weeks.id = v_entry.week_id;

  if v_entry.employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'You cannot edit this timesheet entry.';
  end if;

  if v_week_status not in ('draft', 'returned') then
    raise exception 'Only a draft or returned timesheet can be edited.';
  end if;

  if v_entry.is_full_day_leave then
    raise exception 'A full-day approved leave entry does not require work times.';
  end if;

  if v_entry.work_date >
    (now() at time zone v_entry.working_timezone)::date
  then
    raise exception 'Future actual times cannot be edited.';
  end if;

  if p_actual_login_local is null or p_actual_logout_local is null then
    raise exception 'Both actual login and logout times are required.';
  end if;

  v_actual_login_at :=
    p_actual_login_local at time zone v_entry.working_timezone;
  v_actual_logout_at :=
    p_actual_logout_local at time zone v_entry.working_timezone;

  if v_actual_logout_at <= v_actual_login_at then
    raise exception 'Actual logout must be after actual login.';
  end if;

  v_times_changed :=
    v_entry.actual_login_at is distinct from v_actual_login_at
    or v_entry.actual_logout_at is distinct from v_actual_logout_at;

  if (v_times_changed or v_actor_role in ('admin', 'hr'))
    and nullif(trim(p_edit_reason), '') is null
  then
    raise exception 'An edit reason is required when changing generated times.';
  end if;

  v_old_value := to_jsonb(v_entry);
  v_new_status := case
    when v_entry.leave_request_id is not null then v_entry.day_status
    when v_entry.scheduled_login_at is null then 'worked_non_scheduled'
    when v_times_changed then 'modified'
    else 'worked'
  end;
  v_new_source := case
    when v_actor_role in ('admin', 'hr') then 'admin_corrected'
    when v_entry.scheduled_login_at is null then 'employee_added'
    else v_entry.entry_source
  end;

  update public.timesheet_entries
  set
    actual_login_at = v_actual_login_at,
    actual_logout_at = v_actual_logout_at,
    day_status = v_new_status,
    employee_remarks = nullif(trim(p_employee_remarks), ''),
    edit_reason = nullif(trim(p_edit_reason), ''),
    entry_source = v_new_source,
    manually_modified = true,
    last_modified_by = v_actor_id,
    last_modified_at = now(),
    updated_at = now()
  where timesheet_entries.id = p_entry_id
  returning * into v_entry;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    old_value,
    new_value
  )
  values (
    v_actor_id,
    case
      when v_actor_role in ('admin', 'hr') then 'timesheet_entry_admin_corrected'
      else 'timesheet_entry_edited'
    end,
    'timesheet_entry',
    v_entry.id,
    v_old_value,
    to_jsonb(v_entry) || jsonb_build_object(
      'required_edit_reason',
      nullif(trim(p_edit_reason), '')
    )
  );

  return to_jsonb(v_entry);
end;
$function$;

create or replace function public.submit_timesheet_week(
  p_week_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_previous_status text;
  v_last_required_date date;
  v_week_timezone text;
  v_missing_entries integer;
  v_action text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;

  if v_week.employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'You cannot submit this employee timesheet.';
  end if;

  if v_week.status not in ('draft', 'returned') then
    raise exception 'Only a draft or returned timesheet can be submitted.';
  end if;

  select max(timesheet_entries.work_date)
    filter (where timesheet_entries.scheduled_login_at is not null)
  into v_last_required_date
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id;

  if v_last_required_date is null then
    raise exception 'An approved employee schedule is required before submission.';
  end if;

  select timesheet_entries.working_timezone
  into v_week_timezone
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id
    and timesheet_entries.work_date = v_last_required_date
  limit 1;

  if (now() at time zone coalesce(v_week_timezone, 'UTC'))::date
    < v_last_required_date
  then
    raise exception 'Submit after the final scheduled working day of this week.';
  end if;

  select count(*)
  into v_missing_entries
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id
    and (
      timesheet_entries.day_status = 'missing_entry'
      or (
        timesheet_entries.scheduled_login_at is not null
        and timesheet_entries.day_status not in (
          'company_holiday',
          'not_joined',
          'after_last_working_date'
        )
        and timesheet_entries.is_full_day_leave = false
        and (
          timesheet_entries.actual_login_at is null
          or timesheet_entries.actual_logout_at is null
        )
      )
    );

  if v_missing_entries > 0 then
    raise exception 'Complete all scheduled working-day entries before submission.';
  end if;

  v_previous_status := v_week.status;
  v_action := case
    when v_week.employee_id = v_actor_id then 'submitted'
    else 'submitted_on_behalf'
  end;

  update public.timesheet_weeks
  set
    status = 'submitted',
    submitted_by = v_actor_id,
    submitted_at = now(),
    manager_comments = null,
    approved_by = null,
    approved_at = null,
    updated_at = now()
  where timesheet_weeks.id = v_week.id
  returning * into v_week;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    v_action,
    v_previous_status,
    'submitted',
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$function$;

create or replace function public.review_timesheet_week(
  p_week_id uuid,
  p_action text,
  p_comments text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_history_action text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null
    or v_actor_role not in ('manager', 'admin', 'hr')
  then
    raise exception 'Manager, Admin, or HR access is required.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;

  if v_week.employee_id = v_actor_id then
    raise exception 'You cannot approve your own timesheet.';
  end if;

  if v_actor_role = 'manager'
    and v_week.manager_id is distinct from v_actor_id
    and not exists (
      select 1
      from public.profiles
      where profiles.id = v_week.employee_id
        and profiles.manager_id = v_actor_id
    )
  then
    raise exception 'You can only review timesheets for your direct reports.';
  end if;

  if v_week.status <> 'submitted' then
    raise exception 'Only a submitted timesheet can be reviewed.';
  end if;

  if p_action = 'approve' then
    update public.timesheet_weeks
    set
      status = 'approved',
      manager_comments = nullif(trim(p_comments), ''),
      approved_by = v_actor_id,
      approved_at = now(),
      updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;

    v_history_action := case
      when v_actor_role in ('admin', 'hr') then 'approved_on_behalf'
      else 'approved'
    end;
  elsif p_action = 'return' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A return reason is required.';
    end if;

    update public.timesheet_weeks
    set
      status = 'returned',
      manager_comments = trim(p_comments),
      approved_by = null,
      approved_at = null,
      updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;

    v_history_action := 'returned';
  else
    raise exception 'Unsupported timesheet review action.';
  end if;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    comments,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    v_history_action,
    'submitted',
    v_week.status,
    nullif(trim(p_comments), ''),
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$function$;

create or replace function public.unlock_timesheet_week(
  p_week_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_previous_status text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'An unlock reason is required.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
    and timesheet_weeks.status in ('approved', 'locked')
  for update;

  if not found then
    raise exception 'Only an approved or locked timesheet can be unlocked.';
  end if;

  v_previous_status := v_week.status;

  update public.timesheet_weeks
  set
    status = 'returned',
    manager_comments = concat('Admin unlock: ', trim(p_reason)),
    approved_by = null,
    approved_at = null,
    locked_by = null,
    locked_at = null,
    updated_at = now()
  where timesheet_weeks.id = v_week.id
  returning * into v_week;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    comments,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    'unlocked',
    v_previous_status,
    'returned',
    trim(p_reason),
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$function$;

create or replace function public.get_timesheet_entry_audit(
  p_entry_id uuid
)
returns table (
  id uuid,
  action text,
  actor_id uuid,
  actor_name text,
  old_value jsonb,
  new_value jsonb,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $function$
declare
  v_employee_id uuid;
begin
  select timesheet_entries.employee_id
  into v_employee_id
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id;

  if v_employee_id is null
    or not public.timesheet_can_manage_employee(v_employee_id)
  then
    raise exception 'You cannot view this timesheet audit.';
  end if;

  return query
  select
    audit_logs.id,
    audit_logs.action,
    audit_logs.actor_id,
    profiles.full_name,
    audit_logs.old_value,
    audit_logs.new_value,
    audit_logs.created_at
  from public.audit_logs
  left join public.profiles
    on profiles.id = audit_logs.actor_id
  where audit_logs.entity_type = 'timesheet_entry'
    and audit_logs.entity_id = p_entry_id
  order by audit_logs.created_at desc;
end;
$function$;

create or replace function public.update_employee_timesheet_lifecycle(
  p_employee_id uuid,
  p_last_working_date date
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_date_of_joining date;
  v_old_value jsonb;
  v_profile public.profiles%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  select profiles.date_of_joining, to_jsonb(profiles)
  into v_date_of_joining, v_old_value
  from public.profiles
  where profiles.id = p_employee_id
  for update;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  if p_last_working_date is not null
    and v_date_of_joining is not null
    and p_last_working_date < v_date_of_joining
  then
    raise exception 'Last working date cannot be before the joining date.';
  end if;

  update public.profiles
  set
    last_working_date = p_last_working_date,
    updated_at = now()
  where profiles.id = p_employee_id
  returning * into v_profile;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    old_value,
    new_value
  )
  values (
    v_actor_id,
    'timesheet_lifecycle_updated',
    'profile',
    p_employee_id,
    v_old_value,
    to_jsonb(v_profile)
  );

  return to_jsonb(v_profile);
end;
$function$;

revoke all on function public.generate_timesheet_week(uuid, date) from public;
grant execute on function public.generate_timesheet_week(uuid, date)
to authenticated, service_role;

revoke all on function public.generate_all_timesheet_weeks(date) from public;
grant execute on function public.generate_all_timesheet_weeks(date)
to authenticated, service_role;

revoke all on function public.update_timesheet_entry(
  uuid,
  timestamp,
  timestamp,
  text,
  text
) from public;
grant execute on function public.update_timesheet_entry(
  uuid,
  timestamp,
  timestamp,
  text,
  text
) to authenticated;

revoke all on function public.submit_timesheet_week(uuid) from public;
grant execute on function public.submit_timesheet_week(uuid)
to authenticated;

revoke all on function public.review_timesheet_week(uuid, text, text)
from public;
grant execute on function public.review_timesheet_week(uuid, text, text)
to authenticated;

revoke all on function public.unlock_timesheet_week(uuid, text) from public;
grant execute on function public.unlock_timesheet_week(uuid, text)
to authenticated;

revoke all on function public.get_timesheet_entry_audit(uuid) from public;
grant execute on function public.get_timesheet_entry_audit(uuid)
to authenticated;

revoke all on function public.update_employee_timesheet_lifecycle(uuid, date)
from public;
grant execute on function public.update_employee_timesheet_lifecycle(uuid, date)
to authenticated;
