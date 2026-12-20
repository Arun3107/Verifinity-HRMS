-- Unpaid-to-client break per site: on a scheduled working day with hours, the site's
-- break_hours (default 1) is taken off billable hours. Example: 09:00-17:00 worked = 8 h
-- worked, 8 h paid, 7 h billable. Worked and paid hours, and overtime, are unchanged.
--
-- Saving a site policy now recalculates that site's open weeks (draft, returned,
-- submitted) from the policy's effective date, so a changed break applies straight away.
-- Approved and locked weeks stay as they are.

alter table public.client_site_policies
  add column break_hours numeric(4,2) not null default 1
    check (break_hours >= 0 and break_hours <= 12);

comment on column public.client_site_policies.break_hours is
  'Break per scheduled working day, taken off billable hours (not paid hours). Default 1 h.';

-- The return type gains break_hours, so the function has to be dropped and recreated.
drop function public.client_site_policy_on(uuid, date);

create function public.client_site_policy_on(p_client_site_id uuid, p_date date)
returns table (
  standard_daily_hours numeric,
  standard_weekly_hours numeric,
  daily_overtime_after_hours numeric,
  overtime_multiplier numeric,
  holiday_work_multiplier numeric,
  overtime_requires_client_approval boolean,
  client_approved_leave_billable_hours numeric,
  break_hours numeric
)
language sql
stable
security definer
set search_path = public
as $$
  select
    coalesce(p.standard_daily_hours, 8),
    coalesce(p.standard_weekly_hours, 40),
    coalesce(p.daily_overtime_after_hours, 8),
    coalesce(p.overtime_multiplier, 1.5),
    coalesce(p.holiday_work_multiplier, 2),
    coalesce(p.overtime_requires_client_approval, true),
    coalesce(p.client_approved_leave_billable_hours, 8),
    coalesce(p.break_hours, 1)
  from (select 1) as defaults
  left join lateral (
    select client_site_policies.*
    from public.client_site_policies
    where client_site_policies.client_site_id = p_client_site_id
      and client_site_policies.effective_from <= p_date
    order by client_site_policies.effective_from desc
    limit 1
  ) as p on true;
$$;

revoke execute on function public.client_site_policy_on(uuid, date) from public, anon;
grant execute on function public.client_site_policy_on(uuid, date) to authenticated;

-- Same as 20261217100000 except: on a scheduled working day, billable hours are paid
-- hours minus the site's break.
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
      new.billable_hours := greatest(new.paid_hours - v_policy.break_hours, 0);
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

-- Recalculate a site's open weeks when its policy is saved or changed.
create or replace function public.recompute_entries_after_site_policy_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_site_id uuid := coalesce(new.client_site_id, old.client_site_id);
  v_from date := least(coalesce(new.effective_from, old.effective_from), coalesce(old.effective_from, new.effective_from));
begin
  update public.timesheet_entries
  set updated_at = now()
  from public.timesheet_weeks
  where timesheet_weeks.id = timesheet_entries.week_id
    and timesheet_entries.client_site_id = v_site_id
    and timesheet_entries.work_date >= v_from
    and timesheet_weeks.status in ('draft', 'returned', 'submitted');

  return coalesce(new, old);
end;
$$;

revoke execute on function public.recompute_entries_after_site_policy_change() from public, anon, authenticated;

create trigger recompute_entries_after_site_policy_change
after insert or update or delete on public.client_site_policies
for each row execute function public.recompute_entries_after_site_policy_change();

-- Apply the default 1 h break to open weeks now. Approved and locked weeks are not touched.
update public.timesheet_entries
set updated_at = now()
from public.timesheet_weeks
where timesheet_weeks.id = timesheet_entries.week_id
  and timesheet_weeks.status in ('draft', 'returned', 'submitted')
  and timesheet_entries.billable_hours > 0;
