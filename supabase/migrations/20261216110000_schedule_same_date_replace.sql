-- Saving a schedule again with the same effective-from date replaces that
-- version instead of failing. The earlier version is kept with status
-- 'replaced' (history and audit stay intact) and is ignored everywhere a
-- schedule is looked up, since those lookups only read 'approved' versions.
-- A change that still needs approval cannot replace an approved version.

alter table public.employee_schedule_versions
  drop constraint if exists employee_schedule_versions_status_check;
alter table public.employee_schedule_versions
  add constraint employee_schedule_versions_status_check
  check (status = any (array['draft', 'submitted', 'approved', 'rejected', 'replaced']));

drop index if exists public.employee_schedule_versions_employee_date_idx;
create unique index employee_schedule_versions_employee_date_idx
  on public.employee_schedule_versions (employee_id, effective_from)
  where status not in ('rejected', 'replaced');

CREATE OR REPLACE FUNCTION public.create_employee_schedule_version(p_employee_id uuid, p_working_timezone text, p_effective_from date, p_change_reason text, p_days jsonb, p_submit boolean DEFAULT true, p_approve_immediately boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_target_employee_id uuid;
  v_date_of_joining date;
  v_status text;
  v_day_count integer;
  v_distinct_day_count integer;
  v_schedule public.employee_schedule_versions%rowtype;
  v_existing public.employee_schedule_versions%rowtype;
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

  v_status := case
    when v_target_employee_id = v_actor_id then 'approved'
    when coalesce(p_approve_immediately, false) then 'approved'
    when coalesce(p_submit, true) then 'submitted'
    else 'draft'
  end;

  -- Same effective-from date: replace the earlier version, keeping it in history.
  select * into v_existing
  from public.employee_schedule_versions
  where employee_schedule_versions.employee_id = v_target_employee_id
    and employee_schedule_versions.effective_from = p_effective_from
    and employee_schedule_versions.status not in ('rejected', 'replaced')
  for update;

  if found then
    if v_existing.status = 'approved' and v_status <> 'approved' then
      raise exception 'An approved schedule already starts on this date. Choose a later date, or ask Admin/HR to change it.';
    end if;

    update public.employee_schedule_versions
    set status = 'replaced', updated_at = now()
    where employee_schedule_versions.id = v_existing.id;

    insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
    values (
      v_actor_id,
      'schedule_replaced',
      'employee_schedule_version',
      v_existing.id,
      to_jsonb(v_existing),
      jsonb_build_object('status', 'replaced')
    );
  end if;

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

    -- The refresh trigger ran when the version row was inserted, before its
    -- days existed. Touch the row now so the affected weeks are rebuilt with
    -- the new days.
    update public.employee_schedule_versions
    set status = employee_schedule_versions.status, updated_at = clock_timestamp()
    where employee_schedule_versions.id = v_schedule.id;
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
$function$

;

CREATE OR REPLACE FUNCTION public.create_employee_schedule_version_admin_internal(p_employee_id uuid, p_working_timezone text, p_effective_from date, p_change_reason text, p_days jsonb, p_submit boolean DEFAULT true, p_approve_immediately boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_target_employee_id uuid;
  v_date_of_joining date;
  v_status text;
  v_day_count integer;
  v_distinct_day_count integer;
  v_schedule public.employee_schedule_versions%rowtype;
  v_existing public.employee_schedule_versions%rowtype;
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

  v_status := case
    when coalesce(p_approve_immediately, false) then 'approved'
    when coalesce(p_submit, true) then 'submitted'
    else 'draft'
  end;

  -- Same effective-from date: replace the earlier version, keeping it in history.
  select * into v_existing
  from public.employee_schedule_versions
  where employee_schedule_versions.employee_id = v_target_employee_id
    and employee_schedule_versions.effective_from = p_effective_from
    and employee_schedule_versions.status not in ('rejected', 'replaced')
  for update;

  if found then
    if v_existing.status = 'approved' and v_status <> 'approved' then
      raise exception 'An approved schedule already starts on this date. Choose a later date, or ask Admin/HR to change it.';
    end if;

    update public.employee_schedule_versions
    set status = 'replaced', updated_at = now()
    where employee_schedule_versions.id = v_existing.id;

    insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
    values (
      v_actor_id,
      'schedule_replaced',
      'employee_schedule_version',
      v_existing.id,
      to_jsonb(v_existing),
      jsonb_build_object('status', 'replaced')
    );
  end if;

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

    -- The refresh trigger ran when the version row was inserted, before its
    -- days existed. Touch the row now so the affected weeks are rebuilt with
    -- the new days.
    update public.employee_schedule_versions
    set status = employee_schedule_versions.status, updated_at = clock_timestamp()
    where employee_schedule_versions.id = v_schedule.id;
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
$function$

;
