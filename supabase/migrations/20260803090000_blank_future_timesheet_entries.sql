do $block$
declare
  v_constraint record;
begin
  for v_constraint in
    select pg_constraint.conname
    from pg_constraint
    join pg_class
      on pg_class.oid = pg_constraint.conrelid
    join pg_namespace
      on pg_namespace.oid = pg_class.relnamespace
    where pg_namespace.nspname = 'public'
      and pg_class.relname = 'timesheet_entries'
      and pg_constraint.contype = 'c'
      and pg_get_constraintdef(pg_constraint.oid) ilike '%day_status%'
  loop
    execute format(
      'alter table public.timesheet_entries drop constraint %I',
      v_constraint.conname
    );
  end loop;
end;
$block$;

alter table public.timesheet_entries
add constraint timesheet_entries_day_status_check
check (
  day_status in (
    'worked',
    'modified',
    'worked_non_scheduled',
    'weekly_off',
    'approved_leave',
    'loss_of_pay',
    'company_holiday',
    'not_joined',
    'after_last_working_date',
    'missing_entry',
    'upcoming'
  )
);

create or replace function public.generate_timesheet_week(
  p_employee_id uuid,
  p_week_start date
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_existing_status text;
  v_week public.timesheet_weeks%rowtype;
begin
  select timesheet_weeks.status
  into v_existing_status
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  if v_existing_status = 'approved' then
    update public.timesheet_weeks
    set status = 'draft'
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  perform public.generate_timesheet_week_without_auto_approval(
    p_employee_id,
    p_week_start
  );

  select *
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  update public.timesheet_entries
  set
    actual_login_at = null,
    actual_logout_at = null,
    day_status = 'upcoming',
    updated_at = now()
  where timesheet_entries.week_id = v_week.id
    and v_week.status <> 'locked'
    and timesheet_entries.manually_modified = false
    and timesheet_entries.scheduled_login_at is not null
    and timesheet_entries.leave_request_id is null
    and timesheet_entries.holiday_id is null
    and timesheet_entries.work_date >
      (now() at time zone timesheet_entries.working_timezone)::date;

  update public.timesheet_weeks
  set
    status = 'approved',
    approved_at = coalesce(approved_at, now()),
    updated_at = now()
  where timesheet_weeks.id = v_week.id
    and timesheet_weeks.status <> 'locked'
  returning * into v_week;

  if not found then
    select *
    into v_week
    from public.timesheet_weeks
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  return jsonb_build_object(
    'week',
    to_jsonb(v_week),
    'entries',
    (
      select coalesce(
        jsonb_agg(
          to_jsonb(timesheet_entries)
          order by timesheet_entries.work_date
        ),
        '[]'::jsonb
      )
      from public.timesheet_entries
      where timesheet_entries.week_id = v_week.id
    )
  );
end;
$function$;

revoke all on function public.generate_timesheet_week(uuid, date) from public;
grant execute on function public.generate_timesheet_week(uuid, date)
to authenticated, service_role;

select public.generate_current_and_next_timesheets();
