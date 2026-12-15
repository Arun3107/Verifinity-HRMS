create table if not exists public.employee_schedule_versions (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.profiles(id),
  working_timezone text not null,
  effective_from date not null,
  effective_to date,
  status text not null default 'draft' check (
    status in ('draft', 'submitted', 'approved', 'rejected')
  ),
  change_reason text,
  submitted_by uuid references public.profiles(id),
  submitted_at timestamptz,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  review_comments text,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (effective_to is null or effective_to >= effective_from)
);

create unique index if not exists employee_schedule_versions_employee_date_idx
on public.employee_schedule_versions(employee_id, effective_from)
where status <> 'rejected';

create index if not exists employee_schedule_versions_employee_status_idx
on public.employee_schedule_versions(employee_id, status, effective_from desc);

create table if not exists public.employee_schedule_days (
  id uuid primary key default gen_random_uuid(),
  schedule_version_id uuid not null
    references public.employee_schedule_versions(id) on delete cascade,
  iso_weekday smallint not null check (iso_weekday between 1 and 7),
  is_working_day boolean not null default false,
  login_time time,
  logout_time time,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (schedule_version_id, iso_weekday),
  check (
    (
      is_working_day = true
      and login_time is not null
      and logout_time is not null
    )
    or (
      is_working_day = false
      and login_time is null
      and logout_time is null
    )
  )
);

create or replace function public.timesheet_actor_profile_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $function$
  select profiles.id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;
$function$;

create or replace function public.timesheet_can_manage_employee(
  p_employee_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from public.profiles as actor
    where actor.auth_user_id = auth.uid()
      and actor.is_active = true
      and (
        actor.id = p_employee_id
        or actor.role in ('admin', 'hr')
        or exists (
          select 1
          from public.profiles as employee
          where employee.id = p_employee_id
            and employee.manager_id = actor.id
        )
      )
  );
$function$;

alter table public.employee_schedule_versions enable row level security;
alter table public.employee_schedule_days enable row level security;

drop policy if exists employee_schedule_versions_select
on public.employee_schedule_versions;

create policy employee_schedule_versions_select
on public.employee_schedule_versions
for select
to authenticated
using (public.timesheet_can_manage_employee(employee_id));

drop policy if exists employee_schedule_days_select
on public.employee_schedule_days;

create policy employee_schedule_days_select
on public.employee_schedule_days
for select
to authenticated
using (
  exists (
    select 1
    from public.employee_schedule_versions
    where employee_schedule_versions.id =
      employee_schedule_days.schedule_version_id
      and public.timesheet_can_manage_employee(
        employee_schedule_versions.employee_id
      )
  )
);

revoke all privileges
on table
  public.employee_schedule_versions,
  public.employee_schedule_days
from anon;

revoke insert, update, delete
on table
  public.employee_schedule_versions,
  public.employee_schedule_days
from authenticated;

grant select
on table
  public.employee_schedule_versions,
  public.employee_schedule_days
to authenticated;

create or replace function public.create_employee_schedule_version(
  p_employee_id uuid,
  p_working_timezone text,
  p_effective_from date,
  p_change_reason text,
  p_days jsonb,
  p_submit boolean default true,
  p_approve_immediately boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_target_employee_id uuid;
  v_date_of_joining date;
  v_status text;
  v_day_count integer;
  v_distinct_day_count integer;
  v_schedule public.employee_schedule_versions%rowtype;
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

  v_target_employee_id := coalesce(p_employee_id, v_actor_id);

  if v_target_employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'Only Admin or HR can create a schedule for another employee.';
  end if;

  if coalesce(p_approve_immediately, false)
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'Only Admin or HR can approve a schedule immediately.';
  end if;

  select profiles.date_of_joining
  into v_date_of_joining
  from public.profiles
  where profiles.id = v_target_employee_id
    and profiles.is_active = true;

  if not found then
    raise exception 'An active employee must be selected.';
  end if;

  if p_effective_from is null then
    raise exception 'An effective-from date is required.';
  end if;

  if v_date_of_joining is not null and p_effective_from < v_date_of_joining then
    raise exception 'A schedule cannot start before the employee joining date.';
  end if;

  if nullif(trim(p_working_timezone), '') is null
    or not exists (
      select 1
      from pg_timezone_names
      where pg_timezone_names.name = trim(p_working_timezone)
    )
  then
    raise exception 'Select a valid working timezone.';
  end if;

  if jsonb_typeof(p_days) <> 'array' then
    raise exception 'A seven-day weekly schedule is required.';
  end if;

  select count(*), count(distinct schedule_day.iso_weekday)
  into v_day_count, v_distinct_day_count
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  );

  if v_day_count <> 7 or v_distinct_day_count <> 7 then
    raise exception 'Provide one schedule row for every day from Monday to Sunday.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_days) as schedule_day(
      iso_weekday integer,
      is_working_day boolean,
      login_time time,
      logout_time time
    )
    where schedule_day.iso_weekday not between 1 and 7
      or schedule_day.is_working_day is null
      or (
        schedule_day.is_working_day = true
        and (
          schedule_day.login_time is null
          or schedule_day.logout_time is null
        )
      )
      or (
        schedule_day.is_working_day = false
        and (
          schedule_day.login_time is not null
          or schedule_day.logout_time is not null
        )
      )
  ) then
    raise exception 'Each working day requires login and logout times.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_target_employee_id::text || ':schedule', 0)
  );

  if exists (
    select 1
    from public.employee_schedule_versions
    where employee_schedule_versions.employee_id = v_target_employee_id
      and employee_schedule_versions.effective_from = p_effective_from
      and employee_schedule_versions.status <> 'rejected'
  ) then
    raise exception 'A schedule already exists for this effective-from date.';
  end if;

  v_status := case
    when coalesce(p_approve_immediately, false) then 'approved'
    when coalesce(p_submit, true) then 'submitted'
    else 'draft'
  end;

  insert into public.employee_schedule_versions (
    employee_id,
    working_timezone,
    effective_from,
    status,
    change_reason,
    submitted_by,
    submitted_at,
    reviewed_by,
    reviewed_at,
    created_by
  )
  values (
    v_target_employee_id,
    trim(p_working_timezone),
    p_effective_from,
    v_status,
    nullif(trim(p_change_reason), ''),
    case when v_status in ('submitted', 'approved') then v_actor_id end,
    case when v_status in ('submitted', 'approved') then now() end,
    case when v_status = 'approved' then v_actor_id end,
    case when v_status = 'approved' then now() end,
    v_actor_id
  )
  returning * into v_schedule;

  insert into public.employee_schedule_days (
    schedule_version_id,
    iso_weekday,
    is_working_day,
    login_time,
    logout_time
  )
  select
    v_schedule.id,
    schedule_day.iso_weekday,
    schedule_day.is_working_day,
    schedule_day.login_time,
    schedule_day.logout_time
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  )
  order by schedule_day.iso_weekday;

  if v_status = 'approved' then
    with approved_versions as (
      select
        employee_schedule_versions.id,
        lead(employee_schedule_versions.effective_from) over (
          partition by employee_schedule_versions.employee_id
          order by employee_schedule_versions.effective_from
        ) as next_effective_from
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = v_target_employee_id
        and employee_schedule_versions.status = 'approved'
    )
    update public.employee_schedule_versions
    set
      effective_to = approved_versions.next_effective_from - 1,
      updated_at = now()
    from approved_versions
    where employee_schedule_versions.id = approved_versions.id
      and employee_schedule_versions.effective_to is distinct from
        approved_versions.next_effective_from - 1;
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    case
      when v_status = 'approved' then 'schedule_created_and_approved'
      when v_status = 'submitted' then 'schedule_submitted'
      else 'schedule_draft_created'
    end,
    'employee_schedule_version',
    v_schedule.id,
    to_jsonb(v_schedule)
  );

  return jsonb_build_object(
    'schedule', to_jsonb(v_schedule),
    'days', (
      select coalesce(jsonb_agg(to_jsonb(employee_schedule_days)
        order by employee_schedule_days.iso_weekday), '[]'::jsonb)
      from public.employee_schedule_days
      where employee_schedule_days.schedule_version_id = v_schedule.id
    )
  );
end;
$function$;

create or replace function public.submit_employee_schedule_version(
  p_schedule_version_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_schedule public.employee_schedule_versions%rowtype;
begin
  select profiles.id
  into v_actor_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  update public.employee_schedule_versions
  set
    status = 'submitted',
    submitted_by = v_actor_id,
    submitted_at = now(),
    updated_at = now()
  where employee_schedule_versions.id = p_schedule_version_id
    and employee_schedule_versions.employee_id = v_actor_id
    and employee_schedule_versions.status = 'draft'
  returning * into v_schedule;

  if not found then
    raise exception 'Only your own draft schedule can be submitted.';
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    'schedule_submitted',
    'employee_schedule_version',
    v_schedule.id,
    to_jsonb(v_schedule)
  );

  return to_jsonb(v_schedule);
end;
$function$;

create or replace function public.review_employee_schedule_version(
  p_schedule_version_id uuid,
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
  v_schedule public.employee_schedule_versions%rowtype;
  v_previous_schedule jsonb;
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

  select employee_schedule_versions.*
  into v_schedule
  from public.employee_schedule_versions
  where employee_schedule_versions.id = p_schedule_version_id
  for update;

  if not found then
    raise exception 'Schedule version was not found.';
  end if;

  if v_schedule.employee_id = v_actor_id then
    raise exception 'You cannot review your own schedule.';
  end if;

  if v_actor_role not in ('admin', 'hr')
    and not exists (
      select 1
      from public.profiles
      where profiles.id = v_schedule.employee_id
        and profiles.manager_id = v_actor_id
    )
  then
    raise exception 'You can only review schedules for your direct reports.';
  end if;

  if v_schedule.status <> 'submitted' then
    raise exception 'Only a submitted schedule can be reviewed.';
  end if;

  v_previous_schedule := to_jsonb(v_schedule);

  if p_action = 'approve' then
    update public.employee_schedule_versions
    set
      status = 'approved',
      reviewed_by = v_actor_id,
      reviewed_at = now(),
      review_comments = nullif(trim(p_comments), ''),
      updated_at = now()
    where employee_schedule_versions.id = p_schedule_version_id
    returning * into v_schedule;

    with approved_versions as (
      select
        employee_schedule_versions.id,
        lead(employee_schedule_versions.effective_from) over (
          partition by employee_schedule_versions.employee_id
          order by employee_schedule_versions.effective_from
        ) as next_effective_from
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = v_schedule.employee_id
        and employee_schedule_versions.status = 'approved'
    )
    update public.employee_schedule_versions
    set
      effective_to = approved_versions.next_effective_from - 1,
      updated_at = now()
    from approved_versions
    where employee_schedule_versions.id = approved_versions.id
      and employee_schedule_versions.effective_to is distinct from
        approved_versions.next_effective_from - 1;
  elsif p_action = 'reject' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A rejection reason is required.';
    end if;

    update public.employee_schedule_versions
    set
      status = 'rejected',
      reviewed_by = v_actor_id,
      reviewed_at = now(),
      review_comments = trim(p_comments),
      updated_at = now()
    where employee_schedule_versions.id = p_schedule_version_id
    returning * into v_schedule;
  else
    raise exception 'Unsupported schedule review action.';
  end if;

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
      when p_action = 'approve' then 'schedule_approved'
      else 'schedule_rejected'
    end,
    'employee_schedule_version',
    v_schedule.id,
    v_previous_schedule,
    to_jsonb(v_schedule)
  );

  return to_jsonb(v_schedule);
end;
$function$;

revoke all on function public.timesheet_actor_profile_id() from public;
grant execute on function public.timesheet_actor_profile_id() to authenticated;

revoke all on function public.timesheet_can_manage_employee(uuid) from public;
grant execute on function public.timesheet_can_manage_employee(uuid)
to authenticated;

revoke all on function public.create_employee_schedule_version(
  uuid,
  text,
  date,
  text,
  jsonb,
  boolean,
  boolean
) from public;
grant execute on function public.create_employee_schedule_version(
  uuid,
  text,
  date,
  text,
  jsonb,
  boolean,
  boolean
) to authenticated;

revoke all on function public.submit_employee_schedule_version(uuid)
from public;
grant execute on function public.submit_employee_schedule_version(uuid)
to authenticated;

revoke all on function public.review_employee_schedule_version(
  uuid,
  text,
  text
) from public;
grant execute on function public.review_employee_schedule_version(
  uuid,
  text,
  text
) to authenticated;
