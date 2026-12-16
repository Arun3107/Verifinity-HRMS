-- Phase 2: overtime approval.
--
-- Any day with overtime or holiday work (overtime_hours + holiday_work_hours > 0) gets an
-- overtime status: pending -> approved / rejected. Admin/HR decide it with an optional
-- note; they cannot decide their own. When the day is on a client site whose policy
-- requires client approval, approving needs at least one day attachment as proof (for
-- example the client's email). Week approval is not blocked by pending overtime, and
-- overtime can be decided after the week is approved (client approval often arrives
-- later), until the week is locked.
--
-- Only approved overtime counts: on a billable assignment, approved overtime and approved
-- holiday work become billable; pending or rejected hours stay visible but are not billed.
-- Paid hours are unchanged (overtime is paid separately at the site's multiplier, from the
-- approved hours, in the Phase 3 payroll export).
--
-- If the hours change after a decision, the day goes back to pending.

alter table public.timesheet_entries
  add column overtime_status text not null default 'none'
    check (overtime_status in ('none', 'pending', 'approved', 'rejected')),
  add column overtime_decided_hours numeric(5,2),
  add column overtime_decided_by uuid references public.profiles(id),
  add column overtime_decided_at timestamptz,
  add column overtime_decision_note text;

create index timesheet_entries_overtime_pending_idx
  on public.timesheet_entries (overtime_status)
  where overtime_status = 'pending';

-- Same as Phase 1 (20261215110000) except: holiday work and overtime are billable only once
-- approved, and the overtime status is kept in step with the hours.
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
  v_extra numeric;
  v_overtime_approved boolean;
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

  -- Overtime status follows the hours: a decision stands only while the hours it was made
  -- on are unchanged.
  v_extra := new.overtime_hours + new.holiday_work_hours;
  if v_extra = 0 then
    new.overtime_status := 'none';
    new.overtime_decided_hours := null;
    new.overtime_decided_by := null;
    new.overtime_decided_at := null;
    new.overtime_decision_note := null;
  elsif not (
    new.overtime_status in ('approved', 'rejected')
    and new.overtime_decided_hours = v_extra
  ) then
    new.overtime_status := 'pending';
    new.overtime_decided_hours := null;
    new.overtime_decided_by := null;
    new.overtime_decided_at := null;
    new.overtime_decision_note := null;
  end if;

  v_overtime_approved := new.overtime_status = 'approved';
  if v_overtime_approved then
    new.billable_hours := new.billable_hours + new.overtime_hours + new.holiday_work_hours;
  end if;

  if not v_billable_assignment then
    new.billable_hours := 0;
  end if;

  return new;
end;
$$;

revoke execute on function public.compute_timesheet_entry_hours() from public, anon, authenticated;

-- Bring existing rows in line (sets pending where there are extra hours).
update public.timesheet_entries
set updated_at = updated_at
where overtime_hours > 0 or holiday_work_hours > 0;

-- Admin/HR approve or reject a day's overtime.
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

  if v_entry.employee_id = v_actor_id then
    raise exception 'You cannot decide overtime on your own timesheet.';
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

revoke all on function public.decide_timesheet_overtime(uuid, text, text) from public, anon;
grant execute on function public.decide_timesheet_overtime(uuid, text, text) to authenticated;

-- Proof for pending overtime may arrive after the week is approved: Admin/HR may then still
-- add or remove attachments on that day (only while its overtime is pending, never once the
-- week is locked). Otherwise unchanged from 20261216100000.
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
          actor.profile_id <> timesheet_entries.employee_id
          and actor.role in ('admin', 'hr')
          and (
            timesheet_weeks.status = 'submitted'
            or (timesheet_weeks.status = 'approved' and timesheet_entries.overtime_status = 'pending')
          )
        )
      )
  );
$$;
