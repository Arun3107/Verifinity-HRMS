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
