-- Admin and HR may approve or return their own submitted timesheet week.
-- Same function as 20261215120000 without the "You cannot approve your own timesheet" check.
-- Who acted is still recorded (approved_by and timesheet_week_history.acted_by).

create or replace function public.review_timesheet_week(p_week_id uuid, p_action text, p_comments text default '')
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required to review timesheets.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;


  if v_week.status <> 'submitted' then
    raise exception 'Only a submitted timesheet can be reviewed.';
  end if;

  if p_action = 'approve' then
    update public.timesheet_weeks
    set status = 'approved', manager_comments = nullif(trim(p_comments), ''),
        approved_by = v_actor_id, approved_at = now(), updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;
  elsif p_action = 'return' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A return reason is required.';
    end if;

    update public.timesheet_weeks
    set status = 'returned', manager_comments = trim(p_comments),
        approved_by = null, approved_at = null, updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;
  else
    raise exception 'Unsupported timesheet review action.';
  end if;

  insert into public.timesheet_week_history (week_id, employee_id, action, previous_status, new_status, comments, acted_by)
  values (v_week.id, v_week.employee_id, case when p_action = 'approve' then 'approved' else 'returned' end,
          'submitted', v_week.status, nullif(trim(p_comments), ''), v_actor_id);

  return to_jsonb(v_week);
end;
$$;
