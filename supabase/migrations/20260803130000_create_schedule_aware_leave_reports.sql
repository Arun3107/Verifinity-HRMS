create or replace function public.get_monthly_leave_report(
  p_start_date date,
  p_end_date date
)
returns table (
  employee_id uuid,
  employee_code text,
  employee_name text,
  department_id uuid,
  department_name text,
  leave_type_id uuid,
  leave_type_name text,
  is_lop boolean,
  days numeric
)
language plpgsql
stable
security definer
set search_path = public
as $function$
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
      from public.holiday_calendar
      where holiday_calendar.holiday_date =
          approved_leave_dates.work_date::date
        and holiday_calendar.is_active = true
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
$function$;

revoke all on function public.get_monthly_leave_report(date, date)
from public;

grant execute on function public.get_monthly_leave_report(date, date)
to authenticated;
