alter table public.timesheet_weeks
alter column status set default 'approved';

update public.timesheet_weeks
set
  status = 'approved',
  approved_at = coalesce(approved_at, now()),
  updated_at = now()
where status <> 'locked';

update public.employee_schedule_versions
set
  status = 'rejected',
  review_comments = coalesce(
    review_comments,
    'Closed when employee schedule requests were disabled.'
  ),
  updated_at = now()
where status in ('draft', 'submitted');

do $block$
begin
  if to_regprocedure(
    'public.generate_timesheet_week_without_auto_approval(uuid,date)'
  ) is null then
    alter function public.generate_timesheet_week(uuid, date)
    rename to generate_timesheet_week_without_auto_approval;
  end if;
end;
$block$;

revoke all on function public.generate_timesheet_week_without_auto_approval(
  uuid,
  date
) from public, anon, authenticated;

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
  v_existing_status text;
  v_result jsonb;
  v_week jsonb;
begin
  select timesheet_weeks.status
  into v_existing_status
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  if v_existing_status = 'approved' then
    update public.timesheet_weeks
    set status = 'draft'
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  v_result := public.generate_timesheet_week_without_auto_approval(
    p_employee_id,
    p_week_start
  );

  update public.timesheet_weeks
  set
    status = 'approved',
    approved_at = coalesce(approved_at, now()),
    updated_at = now()
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
    and timesheet_weeks.status <> 'locked'
  returning to_jsonb(timesheet_weeks) into v_week;

  if v_week is null then
    select to_jsonb(timesheet_weeks)
    into v_week
    from public.timesheet_weeks
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  return jsonb_build_object(
    'week',
    v_week,
    'entries',
    coalesce(v_result -> 'entries', '[]'::jsonb)
  );
end;
$function$;

revoke all on function public.generate_timesheet_week(uuid, date) from public;
grant execute on function public.generate_timesheet_week(uuid, date)
to authenticated, service_role;

do $block$
begin
  if to_regprocedure(
    'public.update_timesheet_entry_without_auto_approval(uuid,timestamp without time zone,timestamp without time zone,text,text)'
  ) is null then
    alter function public.update_timesheet_entry(
      uuid,
      timestamp,
      timestamp,
      text,
      text
    )
    rename to update_timesheet_entry_without_auto_approval;
  end if;
end;
$block$;

revoke all on function public.update_timesheet_entry_without_auto_approval(
  uuid,
  timestamp,
  timestamp,
  text,
  text
) from public, anon, authenticated;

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
  v_week_id uuid;
  v_week_status text;
  v_result jsonb;
begin
  select
    timesheet_entries.week_id,
    timesheet_weeks.status
  into
    v_week_id,
    v_week_status
  from public.timesheet_entries
  join public.timesheet_weeks
    on timesheet_weeks.id = timesheet_entries.week_id
  where timesheet_entries.id = p_entry_id
  for update of timesheet_weeks;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  if v_week_status = 'approved' then
    update public.timesheet_weeks
    set status = 'draft'
    where timesheet_weeks.id = v_week_id;
  end if;

  v_result := public.update_timesheet_entry_without_auto_approval(
    p_entry_id,
    p_actual_login_local,
    p_actual_logout_local,
    p_employee_remarks,
    p_edit_reason
  );

  if v_week_status = 'approved' then
    update public.timesheet_weeks
    set
      status = 'approved',
      approved_at = coalesce(approved_at, now()),
      updated_at = now()
    where timesheet_weeks.id = v_week_id;
  end if;

  return v_result;
end;
$function$;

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

do $block$
begin
  if to_regprocedure(
    'public.create_employee_schedule_version_admin_internal(uuid,text,date,text,jsonb,boolean,boolean)'
  ) is null then
    alter function public.create_employee_schedule_version(
      uuid,
      text,
      date,
      text,
      jsonb,
      boolean,
      boolean
    )
    rename to create_employee_schedule_version_admin_internal;
  end if;
end;
$block$;

revoke all on function public.create_employee_schedule_version_admin_internal(
  uuid,
  text,
  date,
  text,
  jsonb,
  boolean,
  boolean
) from public, anon, authenticated;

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
  v_result jsonb;
  v_schedule_id uuid;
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
    raise exception 'You can only update your own work schedule.';
  end if;

  v_result := public.create_employee_schedule_version_admin_internal(
    v_target_employee_id,
    p_working_timezone,
    p_effective_from,
    p_change_reason,
    p_days,
    true,
    false
  );

  v_schedule_id := (v_result -> 'schedule' ->> 'id')::uuid;

  update public.employee_schedule_versions
  set
    status = 'approved',
    reviewed_by = v_actor_id,
    reviewed_at = now(),
    review_comments = null,
    updated_at = now()
  where employee_schedule_versions.id = v_schedule_id
  returning * into v_schedule;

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

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    'schedule_saved_and_activated',
    'employee_schedule_version',
    v_schedule_id,
    to_jsonb(v_schedule)
  );

  select *
  into v_schedule
  from public.employee_schedule_versions
  where employee_schedule_versions.id = v_schedule_id;

  return jsonb_build_object(
    'schedule',
    to_jsonb(v_schedule),
    'days',
    coalesce(v_result -> 'days', '[]'::jsonb)
  );
end;
$function$;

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

revoke execute on function public.submit_employee_schedule_version(uuid)
from authenticated;

revoke execute on function public.review_employee_schedule_version(
  uuid,
  text,
  text
) from authenticated;

revoke execute on function public.submit_timesheet_week(uuid)
from authenticated;

revoke execute on function public.review_timesheet_week(uuid, text, text)
from authenticated;

revoke execute on function public.unlock_timesheet_week(uuid, text)
from authenticated;
