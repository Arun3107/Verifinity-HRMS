-- Proof is mandatory for every overtime or holiday-work hour.
--
-- * Approving overtime always needs at least one attachment on the day, whatever the
--   site's "overtime requires client approval" setting and whether or not the day has a
--   client site. (Rejecting still needs only a note.)
-- * A week cannot be submitted while any of its days has overtime or holiday work and no
--   attachment. The message lists those dates. The automatic Monday close is unchanged:
--   such days then wait in review until the employee adds proof.
--
-- Both functions are otherwise unchanged from 20261220140000 (decide) and
-- 20261215120000 (submit).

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

  -- Proof is mandatory for all overtime and holiday work.
  if p_decision = 'approve' and not exists (
    select 1 from public.timesheet_entry_attachments
    where timesheet_entry_attachments.entry_id = p_entry_id
  ) then
    raise exception 'Overtime needs proof. The employee must attach the client''s approval to this day first.';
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

revoke all on function public.decide_timesheet_overtime(uuid, text, text) from public, anon;
grant execute on function public.decide_timesheet_overtime(uuid, text, text) to authenticated;

CREATE OR REPLACE FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_previous_status text;
  v_last_required_date date;
  v_week_timezone text;
  v_missing_entries integer;
  v_unproven_dates text;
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
    raise exception 'No working days are scheduled for this week, so there is nothing to submit. Set a work schedule in My Schedule or ask HR.';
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

  -- Every day with overtime or holiday work needs proof before the week can be submitted.
  select string_agg(to_char(timesheet_entries.work_date, 'DD Mon'), ', ' order by timesheet_entries.work_date)
  into v_unproven_dates
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id
    and timesheet_entries.overtime_hours + timesheet_entries.holiday_work_hours > 0
    and not exists (
      select 1 from public.timesheet_entry_attachments
      where timesheet_entry_attachments.entry_id = timesheet_entries.id
    );

  if v_unproven_dates is not null then
    raise exception 'Attach proof (the client''s approval) for the overtime on %, then submit.', v_unproven_dates;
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
$$;

revoke execute on function public.submit_timesheet_week(uuid) from public, anon;
grant execute on function public.submit_timesheet_week(uuid) to authenticated;
