create or replace function public.refresh_timesheets_after_schedule_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_effective_week date;
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
begin
  if new.status <> 'approved'
    or (
      tg_op = 'UPDATE'
      and old.status = 'approved'
      and old.updated_at = new.updated_at
    )
  then
    return new;
  end if;

  v_effective_week := (
    new.effective_from
    - (extract(isodow from new.effective_from)::integer - 1)
  )::date;

  perform public.generate_timesheet_week(new.employee_id, v_effective_week);

  if v_current_week <> v_effective_week
    and new.effective_from <= v_current_week + 6
    and (
      new.effective_to is null
      or new.effective_to >= v_current_week
    )
  then
    perform public.generate_timesheet_week(new.employee_id, v_current_week);
  end if;

  return new;
end;
$function$;

drop trigger if exists refresh_timesheets_after_schedule_change
on public.employee_schedule_versions;

create trigger refresh_timesheets_after_schedule_change
after insert or update of status, effective_from, effective_to
on public.employee_schedule_versions
for each row execute function public.refresh_timesheets_after_schedule_change();

create or replace function public.refresh_timesheets_after_leave_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_employee_id uuid;
  v_start_date date;
  v_end_date date;
  v_week_start date;
  v_final_week date;
  v_old_was_approved boolean :=
    tg_op <> 'INSERT' and old.status = 'approved';
  v_new_is_approved boolean :=
    tg_op <> 'DELETE' and new.status = 'approved';
begin
  if not v_old_was_approved and not v_new_is_approved then
    if tg_op = 'DELETE' then
      return old;
    end if;

    return new;
  end if;

  v_employee_id := case
    when tg_op = 'DELETE' then old.employee_id
    else new.employee_id
  end;

  v_start_date := case
    when tg_op = 'INSERT' then new.start_date
    when tg_op = 'DELETE' then old.start_date
    else least(old.start_date, new.start_date)
  end;

  v_end_date := case
    when tg_op = 'INSERT' then new.end_date
    when tg_op = 'DELETE' then old.end_date
    else greatest(old.end_date, new.end_date)
  end;

  v_week_start := (
    v_start_date - (extract(isodow from v_start_date)::integer - 1)
  )::date;
  v_final_week := (
    v_end_date - (extract(isodow from v_end_date)::integer - 1)
  )::date;

  while v_week_start <= v_final_week loop
    perform public.generate_timesheet_week(v_employee_id, v_week_start);
    v_week_start := v_week_start + 7;
  end loop;

  if tg_op = 'UPDATE'
    and old.employee_id is distinct from new.employee_id
  then
    v_week_start := (
      old.start_date - (extract(isodow from old.start_date)::integer - 1)
    )::date;
    v_final_week := (
      old.end_date - (extract(isodow from old.end_date)::integer - 1)
    )::date;

    while v_week_start <= v_final_week loop
      perform public.generate_timesheet_week(old.employee_id, v_week_start);
      v_week_start := v_week_start + 7;
    end loop;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$function$;

drop trigger if exists refresh_timesheets_after_leave_change
on public.leave_requests;

create trigger refresh_timesheets_after_leave_change
after insert or update or delete
on public.leave_requests
for each row execute function public.refresh_timesheets_after_leave_change();

create or replace function public.refresh_timesheets_after_holiday_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_holiday_date date;
  v_old_holiday_date date;
  v_week_start date;
  v_employee record;
begin
  v_holiday_date := case
    when tg_op = 'DELETE' then old.holiday_date
    else new.holiday_date
  end;
  v_old_holiday_date := case
    when tg_op = 'UPDATE' then old.holiday_date
    else null
  end;
  v_week_start := (
    v_holiday_date
    - (extract(isodow from v_holiday_date)::integer - 1)
  )::date;

  for v_employee in
    select profiles.id
    from public.profiles
    where profiles.is_active = true
  loop
    perform public.generate_timesheet_week(v_employee.id, v_week_start);

    if v_old_holiday_date is not null
      and v_old_holiday_date is distinct from v_holiday_date
    then
      perform public.generate_timesheet_week(
        v_employee.id,
        (
          v_old_holiday_date
          - (extract(isodow from v_old_holiday_date)::integer - 1)
        )::date
      );
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$function$;

drop trigger if exists refresh_timesheets_after_holiday_change
on public.holiday_calendar;

create trigger refresh_timesheets_after_holiday_change
after insert or update or delete
on public.holiday_calendar
for each row execute function public.refresh_timesheets_after_holiday_change();

create or replace function public.refresh_current_timesheet_after_profile_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
begin
  perform public.generate_timesheet_week(new.id, v_current_week);
  return new;
end;
$function$;

drop trigger if exists refresh_current_timesheet_after_profile_change
on public.profiles;

create trigger refresh_current_timesheet_after_profile_change
after update of
  manager_id,
  date_of_joining,
  last_working_date,
  is_active
on public.profiles
for each row execute function public.refresh_current_timesheet_after_profile_change();

create or replace function public.generate_current_and_next_timesheets()
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_actor_role text;
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
  v_current_result jsonb;
  v_next_result jsonb;
begin
  if v_auth_role not in ('', 'service_role') then
    select profiles.role
    into v_actor_role
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
    limit 1;

    if v_actor_role not in ('admin', 'hr') then
      raise exception 'Admin or HR access is required.';
    end if;
  end if;

  v_current_result :=
    public.generate_all_timesheet_weeks(v_current_week);
  v_next_result :=
    public.generate_all_timesheet_weeks(v_current_week + 7);

  return jsonb_build_object(
    'current_week', v_current_result,
    'next_week', v_next_result
  );
end;
$function$;

revoke all on function public.generate_current_and_next_timesheets()
from public;
grant execute on function public.generate_current_and_next_timesheets()
to authenticated, service_role;

do $block$
declare
  v_job_id bigint;
begin
  if exists (
    select 1
    from pg_extension
    where pg_extension.extname = 'pg_cron'
  ) then
    select jobid
    into v_job_id
    from cron.job
    where jobname = 'verifinity-timesheet-daily'
    limit 1;

    if v_job_id is null then
      perform cron.schedule(
        'verifinity-timesheet-daily',
        '15 0 * * *',
        'select public.generate_current_and_next_timesheets();'
      );
    end if;
  end if;
end;
$block$;
