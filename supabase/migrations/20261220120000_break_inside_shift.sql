-- The break is part of the shift, not taken out of the regular hours.
--
-- Shift = "Overtime after" hours + break (defaults 8 + 1 = 9 h). On a scheduled working day:
--   paid     = worked, up to the shift
--   billable = paid - break
--   overtime = worked beyond the shift
-- Examples with the defaults: 9-17 (8 h) -> 8 paid, 7 billable, 0 OT;
-- 9-18 (9 h) -> 9 paid, 8 billable, 0 OT; 9-19 (10 h) -> 9 paid, 8 billable, 1 OT.
--
-- Same function as 20261220110000 except for those three lines. Open weeks are
-- recalculated; approved and locked weeks are not touched.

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
  v_shift numeric;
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
      v_shift := v_policy.daily_overtime_after_hours + v_policy.break_hours;
      new.paid_hours := least(v_worked, v_shift);
      new.billable_hours := greatest(new.paid_hours - v_policy.break_hours, 0);
      new.overtime_hours := greatest(v_worked - v_shift, 0);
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

update public.timesheet_entries
set updated_at = now()
from public.timesheet_weeks
where timesheet_weeks.id = timesheet_entries.week_id
  and timesheet_weeks.status in ('draft', 'returned', 'submitted')
  and timesheet_entries.scheduled_login_at is not null
  and timesheet_entries.actual_login_at is not null
  and timesheet_entries.actual_logout_at is not null;
