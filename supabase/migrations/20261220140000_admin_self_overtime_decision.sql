-- An admin may approve or reject overtime on their own timesheet days, and add the proof
-- attachment that a site may require for it. HR still cannot decide their own overtime.
-- Same functions as 20261217100000 except for those two self checks.

create or replace function public.decide_timesheet_overtime(
  p_entry_id uuid,
  p_decision text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_entry public.timesheet_entries%rowtype;
  v_week_status text;
  v_requires_proof boolean;
  v_old_status text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Only Admin/HR can approve or reject overtime.';
  end if;

  if p_decision not in ('approve', 'reject') then
    raise exception 'Choose approve or reject.';
  end if;

  select timesheet_entries.* into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id
  for update;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  if v_entry.employee_id = v_actor_id and v_actor_role <> 'admin' then
    raise exception 'Only an admin can decide overtime on their own timesheet.';
  end if;

  if v_entry.overtime_hours + v_entry.holiday_work_hours = 0 then
    raise exception 'This day has no overtime or holiday work.';
  end if;

  select timesheet_weeks.status into v_week_status
  from public.timesheet_weeks
  where timesheet_weeks.id = v_entry.week_id;

  if v_week_status = 'locked' then
    raise exception 'This timesheet is locked; overtime can no longer be changed.';
  end if;

  if p_decision = 'reject' and nullif(trim(p_note), '') is null then
    raise exception 'A note is required when rejecting overtime.';
  end if;

  if p_decision = 'approve' and v_entry.client_site_id is not null then
    select policy.overtime_requires_client_approval into v_requires_proof
    from public.client_site_policy_on(v_entry.client_site_id, v_entry.work_date) policy;

    if coalesce(v_requires_proof, true) and not exists (
      select 1 from public.timesheet_entry_attachments
      where timesheet_entry_attachments.entry_id = p_entry_id
    ) then
      raise exception 'This client requires approval for overtime. Attach the client''s approval to the day first.';
    end if;
  end if;

  v_old_status := v_entry.overtime_status;

  update public.timesheet_entries
  set
    overtime_status = case when p_decision = 'approve' then 'approved' else 'rejected' end,
    overtime_decided_hours = v_entry.overtime_hours + v_entry.holiday_work_hours,
    overtime_decided_by = v_actor_id,
    overtime_decided_at = now(),
    overtime_decision_note = nullif(trim(p_note), ''),
    updated_at = now()
  where timesheet_entries.id = p_entry_id
  returning * into v_entry;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id,
    case when p_decision = 'approve' then 'timesheet_overtime_approved' else 'timesheet_overtime_rejected' end,
    'timesheet_entry',
    p_entry_id,
    jsonb_build_object('overtime_status', v_old_status),
    jsonb_build_object(
      'overtime_status', v_entry.overtime_status,
      'overtime_hours', v_entry.overtime_hours,
      'holiday_work_hours', v_entry.holiday_work_hours,
      'billable_hours', v_entry.billable_hours,
      'edit_reason', v_entry.overtime_decision_note
    )
  );

  return to_jsonb(v_entry);
end;
$$;

create or replace function public.can_change_timesheet_attachment(p_entry_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.timesheet_entries
    join public.timesheet_weeks
      on timesheet_weeks.id = timesheet_entries.week_id
    cross join public.timesheet_attachment_actor() actor
    where timesheet_entries.id = p_entry_id
      and (
        (
          (actor.profile_id = timesheet_entries.employee_id or actor.role in ('admin', 'hr'))
          and timesheet_weeks.status in ('draft', 'returned')
        )
        or (
          (actor.profile_id <> timesheet_entries.employee_id or actor.role = 'admin')
          and actor.role in ('admin', 'hr')
          and (
            timesheet_weeks.status = 'submitted'
            or (timesheet_weeks.status = 'approved' and timesheet_entries.overtime_status = 'pending')
          )
        )
      )
  );
$$;
