create or replace function public.calculate_employee_working_leave_days(
  p_employee_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean default false,
  p_half_day_date date default null
)
returns numeric
language plpgsql
stable
security definer
set search_path = public
as $function$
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
        from public.holiday_calendar
        where holiday_calendar.holiday_date = v_date
          and holiday_calendar.is_active = true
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
$function$;

create or replace function public.validate_employee_leave_request(
  p_employee_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean,
  p_half_day_date date,
  p_exclude_request_id uuid default null
)
returns numeric
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_calculated_days numeric;
  v_deducts_balance boolean;
  v_available_balance numeric;
  v_reserved_days numeric;
  v_leave_year integer;
  v_date_of_joining date;
begin
  select leave_types.deducts_balance
  into v_deducts_balance
  from public.leave_types
  where leave_types.id = p_leave_type_id
    and leave_types.is_active = true;

  if not found then
    raise exception 'Selected leave type is not active.';
  end if;

  select profiles.date_of_joining
  into v_date_of_joining
  from public.profiles
  where profiles.id = p_employee_id;

  if v_date_of_joining is not null and p_start_date < v_date_of_joining then
    raise exception 'Leave cannot be submitted before the employee joining date.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));

  v_calculated_days := public.calculate_employee_working_leave_days(
    p_employee_id,
    p_start_date,
    p_end_date,
    p_is_half_day,
    p_half_day_date
  );
  v_leave_year := public.leave_year_for_date(p_start_date);

  if exists (
    select 1
    from public.leave_requests
    where leave_requests.employee_id = p_employee_id
      and leave_requests.status in ('pending_manager', 'pending_hr', 'approved')
      and leave_requests.id is distinct from p_exclude_request_id
      and p_start_date <= leave_requests.end_date
      and p_end_date >= leave_requests.start_date
  ) then
    raise exception 'The selected dates overlap an existing leave request.';
  end if;

  if coalesce(v_deducts_balance, false) then
    perform public.sync_leave_balances_from_policy(p_employee_id);

    select leave_balances.available_balance
    into v_available_balance
    from public.leave_balances
    join public.leave_types
      on leave_types.id = leave_balances.leave_type_id
    where leave_balances.employee_id = p_employee_id
      and leave_balances.leave_year = v_leave_year
      and leave_types.code = 'paid_leave'
    limit 1;

    select coalesce(sum(leave_requests.calculated_days), 0)
    into v_reserved_days
    from public.leave_requests
    join public.leave_types
      on leave_types.id = leave_requests.leave_type_id
    where leave_requests.employee_id = p_employee_id
      and leave_requests.status in ('pending_manager', 'pending_hr')
      and leave_requests.id is distinct from p_exclude_request_id
      and leave_types.deducts_balance = true
      and public.leave_year_for_date(leave_requests.start_date) = v_leave_year;

    if v_calculated_days
      > greatest(coalesce(v_available_balance, 0) - v_reserved_days, 0)
    then
      raise exception 'Insufficient available leave after pending requests are reserved.';
    end if;
  end if;

  return v_calculated_days;
end;
$function$;

revoke all on function public.calculate_employee_working_leave_days(
  uuid,
  date,
  date,
  boolean,
  date
) from public;
