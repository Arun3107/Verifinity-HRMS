-- Phase 1: leave-day counting and the monthly leave report use each employee's own
-- holiday calendar (their client site's, or company-wide when unassigned), so an India
-- holiday no longer reduces leave days for Philippines staff.
-- Full function bodies from the baseline; only the holiday lookup changes.

CREATE OR REPLACE FUNCTION public.calculate_employee_working_leave_days(p_employee_id uuid, p_start_date date, p_end_date date, p_is_half_day boolean DEFAULT false, p_half_day_date date DEFAULT NULL::date)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_date date;
  v_days numeric := 0;
  v_has_approved_schedule boolean;
  v_is_working_day boolean;
  v_half_day_is_working boolean := false;
begin
  if p_employee_id is null
    or p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
  then
    raise exception 'A valid employee and leave date range are required.';
  end if;

  if public.leave_year_for_date(p_start_date)
    <> public.leave_year_for_date(p_end_date)
  then
    raise exception 'Leave cannot span March 31. Submit separate requests for each leave year.';
  end if;

  for v_date in
    select generate_series(
      p_start_date,
      p_end_date,
      interval '1 day'
    )::date
  loop
    select exists (
      select 1
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = p_employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <= v_date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >= v_date
        )
    )
    into v_has_approved_schedule;

    if v_has_approved_schedule then
      select coalesce(employee_schedule_days.is_working_day, false)
      into v_is_working_day
      from public.employee_schedule_versions
      join public.employee_schedule_days
        on employee_schedule_days.schedule_version_id =
          employee_schedule_versions.id
      where employee_schedule_versions.employee_id = p_employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <= v_date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >= v_date
        )
        and employee_schedule_days.iso_weekday =
          extract(isodow from v_date)::integer
      order by employee_schedule_versions.effective_from desc
      limit 1;
    else
      v_is_working_day := extract(isodow from v_date) < 6;
    end if;

    v_is_working_day := coalesce(v_is_working_day, false)
      and not exists (
        select 1
        from public.employee_holiday_on(p_employee_id, v_date)
      );

    if v_is_working_day then
      v_days := v_days + 1;

      if coalesce(p_is_half_day, false)
        and p_half_day_date = v_date
      then
        v_half_day_is_working := true;
      end if;
    end if;
  end loop;

  if coalesce(p_is_half_day, false) then
    if p_half_day_date is null
      or p_half_day_date < p_start_date
      or p_half_day_date > p_end_date
      or not v_half_day_is_working
    then
      raise exception 'Half-day date must be a scheduled working day within the leave period.';
    end if;

    v_days := greatest(v_days - 0.5, 0);
  end if;

  if v_days <= 0 then
    raise exception 'Selected dates do not contain a scheduled working day.';
  end if;

  return v_days;
end;
$function$

;

CREATE OR REPLACE FUNCTION public.get_monthly_leave_report(p_start_date date, p_end_date date)
 RETURNS TABLE(employee_id uuid, employee_code text, employee_name text, department_id uuid, department_name text, leave_type_id uuid, leave_type_name text, is_lop boolean, days numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor_role text;
begin
  select profiles.role
  into v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  if p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
  then
    raise exception 'A valid report date range is required.';
  end if;

  return query
  with approved_leave_dates as (
    select
      leave_requests.employee_id,
      leave_requests.leave_type_id,
      leave_requests.is_half_day,
      coalesce(
        leave_requests.half_day_date,
        leave_requests.start_date
      ) as half_day_date,
      leave_types.name as leave_type_name,
      leave_types.code as leave_type_code,
      leave_types.is_paid,
      leave_date.work_date
    from public.leave_requests
    join public.leave_types
      on leave_types.id = leave_requests.leave_type_id
    cross join lateral generate_series(
      greatest(leave_requests.start_date, p_start_date),
      least(leave_requests.end_date, p_end_date),
      interval '1 day'
    ) as leave_date(work_date)
    where leave_requests.status = 'approved'
      and leave_requests.start_date <= p_end_date
      and leave_requests.end_date >= p_start_date
  ),
  scheduled_leave_dates as (
    select approved_leave_dates.*
    from approved_leave_dates
    left join lateral (
      select employee_schedule_versions.id
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id =
          approved_leave_dates.employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <=
          approved_leave_dates.work_date::date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >=
            approved_leave_dates.work_date::date
        )
      order by
        employee_schedule_versions.effective_from desc,
        employee_schedule_versions.created_at desc
      limit 1
    ) as active_schedule on true
    left join public.employee_schedule_days
      on employee_schedule_days.schedule_version_id = active_schedule.id
      and employee_schedule_days.iso_weekday =
        extract(isodow from approved_leave_dates.work_date)::integer
    where not exists (
      select 1
      from public.employee_holiday_on(approved_leave_dates.employee_id, approved_leave_dates.work_date::date)
    )
      and (
        (
          active_schedule.id is not null
          and coalesce(employee_schedule_days.is_working_day, false)
        )
        or (
          active_schedule.id is null
          and extract(isodow from approved_leave_dates.work_date) < 6
        )
      )
  )
  select
    profiles.id,
    profiles.employee_code,
    profiles.full_name,
    profiles.department_id,
    coalesce(departments.name, 'Unassigned'),
    scheduled_leave_dates.leave_type_id,
    scheduled_leave_dates.leave_type_name,
    (
      coalesce(scheduled_leave_dates.is_paid, false) = false
      or lower(coalesce(scheduled_leave_dates.leave_type_code, '')) in (
        'lop',
        'loss_of_pay',
        'leave_without_pay',
        'unpaid_leave'
      )
      or lower(scheduled_leave_dates.leave_type_name) in (
        'lop',
        'loss of pay'
      )
    ) as is_lop,
    sum(
      case
        when coalesce(scheduled_leave_dates.is_half_day, false)
          and scheduled_leave_dates.half_day_date =
            scheduled_leave_dates.work_date::date
          then 0.5
        else 1
      end
    )::numeric as days
  from scheduled_leave_dates
  join public.profiles
    on profiles.id = scheduled_leave_dates.employee_id
  left join public.departments
    on departments.id = profiles.department_id
  group by
    profiles.id,
    profiles.employee_code,
    profiles.full_name,
    profiles.department_id,
    departments.name,
    scheduled_leave_dates.leave_type_id,
    scheduled_leave_dates.leave_type_name,
    scheduled_leave_dates.leave_type_code,
    scheduled_leave_dates.is_paid;
end;
$function$

;

-- Holidays that apply to the signed-in employee in a date range (for the leave form preview).
create or replace function public.get_my_holidays(p_start_date date, p_end_date date)
returns table (holiday_date date, name text)
language sql
stable
security definer
set search_path = public
as $$
  select days.day::date, holiday.name
  from generate_series(p_start_date, least(p_end_date, p_start_date + 400), interval '1 day') as days(day)
  cross join lateral public.employee_holiday_on(public.my_profile_id(), days.day::date) as holiday
  where public.my_profile_id() is not null
  order by 1;
$$;

revoke execute on function public.get_my_holidays(date, date) from public, anon;
grant execute on function public.get_my_holidays(date, date) to authenticated;
