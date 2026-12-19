-- Phase 1: weekly timesheet submission flow, reminders and the Monday deadline.
--
-- * Employees enter their own hours (nothing is pre-filled) and submit each week.
--   Weeks are no longer auto-approved; only Admin/HR approve or return them
--   (managers can still view their team's weeks).
-- * Friday 15:00 IST: reminder to fill in this week's hours.
-- * Monday 09:30 IST: deadline notice for last week's timesheet if it isn't submitted.
-- * End of Monday (00:00 IST Tuesday): last week is closed. Scheduled working days still
--   without hours (no leave or holiday) become loss of pay, filled hours are kept, and the
--   week is submitted by the system into the Admin/HR review queue, so the employee can no
--   longer edit it (Admin/HR can return it). HR gets a summary.
-- * Emails go to public.notification_outbox. Sending is done by the send-notifications
--   Edge Function once an email provider is configured; until then rows stay 'pending'.

-- ---------------------------------------------------------------------------
-- Outbox
-- ---------------------------------------------------------------------------
create table public.notification_outbox (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in (
    'timesheet_reminder', 'timesheet_deadline', 'timesheet_closed_hr_summary'
  )),
  recipient_profile_id uuid references public.profiles(id),
  recipient_email text not null,
  subject text not null,
  body text not null,
  payload jsonb not null default '{}'::jsonb,
  dedupe_key text not null unique,
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed', 'skipped')),
  attempts integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
create index notification_outbox_pending_idx on public.notification_outbox (created_at)
  where status = 'pending';

comment on table public.notification_outbox is
  'Emails waiting to be sent. Written by scheduled database jobs; sent by the send-notifications Edge Function.';

alter table public.notification_outbox enable row level security;
create policy notification_outbox_select_hr_admin on public.notification_outbox
  for select to authenticated using (public.is_hr_admin());
revoke all on public.notification_outbox from anon;
revoke insert, update, delete on public.notification_outbox from authenticated;

-- ---------------------------------------------------------------------------
-- Week bookkeeping
-- ---------------------------------------------------------------------------
alter table public.timesheet_weeks
  add column reminder_sent_at timestamptz,
  add column deadline_notice_sent_at timestamptz,
  add column auto_closed_at timestamptz;

-- System actions (the Monday close) have no human actor.
alter table public.timesheet_week_history alter column acted_by drop not null;

alter table public.timesheet_week_history
  drop constraint timesheet_week_history_action_check;
alter table public.timesheet_week_history
  add constraint timesheet_week_history_action_check check (action in (
    'submitted', 'submitted_on_behalf', 'returned', 'approved', 'approved_on_behalf',
    'unlocked', 'auto_closed'
  ));

-- ---------------------------------------------------------------------------
-- Stop auto-approval
-- ---------------------------------------------------------------------------
-- An earlier hand-applied migration made 'approved' the column default.
alter table public.timesheet_weeks alter column status set default 'draft';

create or replace function public.generate_timesheet_week(p_employee_id uuid, p_week_start date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_week public.timesheet_weeks%rowtype;
begin
  perform public.generate_timesheet_week_without_auto_approval(p_employee_id, p_week_start);

  select *
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  -- Future scheduled days have no actual times yet.
  update public.timesheet_entries
  set
    actual_login_at = null,
    actual_logout_at = null,
    day_status = 'upcoming',
    updated_at = now()
  where timesheet_entries.week_id = v_week.id
    and v_week.status in ('draft', 'returned')
    and timesheet_entries.manually_modified = false
    and timesheet_entries.scheduled_login_at is not null
    and timesheet_entries.leave_request_id is null
    and timesheet_entries.holiday_id is null
    and timesheet_entries.work_date >
      (now() at time zone timesheet_entries.working_timezone)::date;

  return jsonb_build_object(
    'week', to_jsonb(v_week),
    'entries', (
      select coalesce(jsonb_agg(to_jsonb(timesheet_entries) order by timesheet_entries.work_date), '[]'::jsonb)
      from public.timesheet_entries
      where timesheet_entries.week_id = v_week.id
    )
  );
end;
$$;

create or replace function public.update_timesheet_entry(
  p_entry_id uuid,
  p_actual_login_local timestamp without time zone,
  p_actual_logout_local timestamp without time zone,
  p_employee_remarks text,
  p_edit_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Edits are allowed only on draft or returned weeks (checked inside).
  -- Changing a submitted or approved week requires Admin/HR to return or unlock it first.
  return public.update_timesheet_entry_without_auto_approval(
    p_entry_id, p_actual_login_local, p_actual_logout_local, p_employee_remarks, p_edit_reason
  );
end;
$$;

-- Only Admin/HR approve or return timesheets.
create or replace function public.review_timesheet_week(p_week_id uuid, p_action text, p_comments text default '')
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required to review timesheets.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;

  if v_week.employee_id = v_actor_id then
    raise exception 'You cannot approve your own timesheet.';
  end if;

  if v_week.status <> 'submitted' then
    raise exception 'Only a submitted timesheet can be reviewed.';
  end if;

  if p_action = 'approve' then
    update public.timesheet_weeks
    set status = 'approved', manager_comments = nullif(trim(p_comments), ''),
        approved_by = v_actor_id, approved_at = now(), updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;
  elsif p_action = 'return' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A return reason is required.';
    end if;

    update public.timesheet_weeks
    set status = 'returned', manager_comments = trim(p_comments),
        approved_by = null, approved_at = null, updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;
  else
    raise exception 'Unsupported timesheet review action.';
  end if;

  insert into public.timesheet_week_history (week_id, employee_id, action, previous_status, new_status, comments, acted_by)
  values (v_week.id, v_week.employee_id, case when p_action = 'approve' then 'approved' else 'returned' end,
          'submitted', v_week.status, nullif(trim(p_comments), ''), v_actor_id);

  return to_jsonb(v_week);
end;
$$;

-- Weeks that were auto-approved (no reviewer) from the current week onwards go back to draft
-- so employees submit them. Past auto-approved weeks are left as they are.
update public.timesheet_weeks
set status = 'draft', approved_at = null, updated_at = now()
where status = 'approved'
  and approved_by is null
  and week_start >= (current_date - (extract(isodow from current_date)::integer - 1));


-- ---------------------------------------------------------------------------
-- Entering hours
-- ---------------------------------------------------------------------------
-- Employees enter their own hours on draft/returned weeks. A reason is required only
-- when Admin/HR change someone's hours. Status: 'worked' when the hours match the
-- schedule, 'modified' when they differ, 'worked_non_scheduled' on a non-scheduled day.
create or replace function public.update_timesheet_entry_without_auto_approval(
  p_entry_id uuid,
  p_actual_login_local timestamp without time zone,
  p_actual_logout_local timestamp without time zone,
  p_employee_remarks text,
  p_edit_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_entry public.timesheet_entries%rowtype;
  v_week_status text;
  v_actual_login_at timestamptz;
  v_actual_logout_at timestamptz;
  v_old_value jsonb;
  v_is_admin_edit boolean;
  v_new_status text;
  v_new_source text;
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

  select timesheet_entries.*
  into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id
  for update;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  select timesheet_weeks.status
  into v_week_status
  from public.timesheet_weeks
  where timesheet_weeks.id = v_entry.week_id;

  if v_entry.employee_id <> v_actor_id and v_actor_role not in ('admin', 'hr') then
    raise exception 'You cannot edit this timesheet entry.';
  end if;

  v_is_admin_edit := v_entry.employee_id <> v_actor_id;

  -- Employees edit draft/returned weeks. Admin/HR may also correct another employee's
  -- submitted (or auto-closed) week while reviewing it, with a reason; it stays submitted.
  if v_week_status not in ('draft', 'returned')
     and not (v_is_admin_edit and v_week_status = 'submitted')
  then
    raise exception 'This timesheet is % and can no longer be edited. Ask Admin/HR to return it.', v_week_status;
  end if;

  if v_entry.is_full_day_leave then
    raise exception 'A full-day approved leave entry does not take work hours.';
  end if;

  if v_entry.work_date > (now() at time zone v_entry.working_timezone)::date then
    raise exception 'Hours cannot be entered for a future date.';
  end if;

  if p_actual_login_local is null or p_actual_logout_local is null then
    raise exception 'Both start and end times are required.';
  end if;

  v_actual_login_at := p_actual_login_local at time zone v_entry.working_timezone;
  v_actual_logout_at := p_actual_logout_local at time zone v_entry.working_timezone;

  if v_actual_logout_at <= v_actual_login_at then
    raise exception 'End time must be after start time.';
  end if;

  if v_is_admin_edit and nullif(trim(p_edit_reason), '') is null then
    raise exception 'A reason is required when Admin/HR change an employee''s hours.';
  end if;

  v_old_value := to_jsonb(v_entry);
  v_new_status := case
    when v_entry.leave_request_id is not null then v_entry.day_status
    when v_entry.scheduled_login_at is null then 'worked_non_scheduled'
    when v_actual_login_at = v_entry.scheduled_login_at
      and v_actual_logout_at = v_entry.scheduled_logout_at then 'worked'
    else 'modified'
  end;
  v_new_source := case
    when v_is_admin_edit then 'admin_corrected'
    else 'employee_added'
  end;

  update public.timesheet_entries
  set
    actual_login_at = v_actual_login_at,
    actual_logout_at = v_actual_logout_at,
    day_status = v_new_status,
    employee_remarks = nullif(trim(p_employee_remarks), ''),
    edit_reason = nullif(trim(p_edit_reason), ''),
    entry_source = v_new_source,
    manually_modified = true,
    last_modified_by = v_actor_id,
    last_modified_at = now(),
    updated_at = now()
  where timesheet_entries.id = p_entry_id
  returning * into v_entry;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id,
    case when v_is_admin_edit then 'timesheet_entry_admin_corrected' else 'timesheet_entry_edited' end,
    'timesheet_entry',
    v_entry.id,
    v_old_value,
    to_jsonb(v_entry) || jsonb_build_object('edit_reason', nullif(trim(p_edit_reason), ''))
  );

  return to_jsonb(v_entry);
end;
$$;

-- ---------------------------------------------------------------------------
-- Reminder notices (Friday: this week; Monday morning: last week's deadline)
-- ---------------------------------------------------------------------------
create or replace function public.queue_timesheet_notices(p_kind text, p_as_of date default current_date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_this_monday date := p_as_of - (extract(isodow from p_as_of)::integer - 1);
  v_week_start date;
  v_week record;
  v_queued integer := 0;
  v_period text;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    raise exception 'This job runs on a schedule only.';
  end if;

  if p_kind = 'timesheet_reminder' then
    v_week_start := v_this_monday;
  elsif p_kind = 'timesheet_deadline' then
    v_week_start := v_this_monday - 7;
  else
    raise exception 'Unknown notice kind %.', p_kind;
  end if;

  -- Make sure every active employee has the week generated.
  perform public.generate_all_timesheet_weeks(v_week_start);

  for v_week in
    select timesheet_weeks.id, timesheet_weeks.week_start, timesheet_weeks.week_end,
           profiles.id as employee_id, profiles.full_name, profiles.verifinity_email,
           (select count(*) from public.timesheet_entries
             where timesheet_entries.week_id = timesheet_weeks.id
               and timesheet_entries.scheduled_login_at is not null
               and timesheet_entries.holiday_id is null
               and timesheet_entries.leave_request_id is null
               and timesheet_entries.actual_login_at is null
               and timesheet_entries.work_date <= p_as_of) as unfilled_days
    from public.timesheet_weeks
    join public.profiles on profiles.id = timesheet_weeks.employee_id
    where timesheet_weeks.week_start = v_week_start
      and timesheet_weeks.status in ('draft', 'returned')
      and profiles.is_active = true
      and nullif(trim(profiles.verifinity_email), '') is not null
      and exists (
        select 1 from public.timesheet_entries
        where timesheet_entries.week_id = timesheet_weeks.id
          and timesheet_entries.scheduled_login_at is not null
      )
  loop
    v_period := format('%s – %s', to_char(v_week.week_start, 'DD Mon'), to_char(v_week.week_end, 'DD Mon YYYY'));

    insert into public.notification_outbox (
      kind, recipient_profile_id, recipient_email, subject, body, payload, dedupe_key
    )
    values (
      p_kind,
      v_week.employee_id,
      v_week.verifinity_email,
      case p_kind
        when 'timesheet_reminder' then format('Reminder: fill in your hours for %s', v_period)
        else format('Action needed today: submit your timesheet for %s', v_period)
      end,
      case p_kind
        when 'timesheet_reminder' then format(
          E'Hi %s,\n\nPlease fill in your hours for %s before the weekend (%s working day(s) so far have no hours).\n\nYour timesheet must be filled in and submitted by the end of Monday.',
          v_week.full_name, v_period, v_week.unfilled_days)
        else format(
          E'Hi %s,\n\nYour timesheet for %s has not been submitted. Please fill in your hours and submit it today.\n\nAt the end of today the week closes: working days still without hours will be recorded as loss of pay, and the timesheet can then only be changed by HR.',
          v_week.full_name, v_period)
      end,
      jsonb_build_object('week_id', v_week.id, 'week_start', v_week.week_start, 'unfilled_days', v_week.unfilled_days),
      format('%s:%s', p_kind, v_week.id)
    )
    on conflict (dedupe_key) do nothing;

    if found then
      v_queued := v_queued + 1;
      if p_kind = 'timesheet_reminder' then
        update public.timesheet_weeks set reminder_sent_at = now() where id = v_week.id;
      else
        update public.timesheet_weeks set deadline_notice_sent_at = now() where id = v_week.id;
      end if;
    end if;
  end loop;

  return jsonb_build_object('kind', p_kind, 'week_start', v_week_start, 'queued', v_queued);
end;
$$;

-- ---------------------------------------------------------------------------
-- End-of-Monday close of last week
-- ---------------------------------------------------------------------------
-- p_as_of is the Monday whose deadline has passed (the job runs at 00:00 IST Tuesday
-- and passes current_date - 1).
create or replace function public.close_previous_timesheet_week(p_as_of date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_week_start date := p_as_of - (extract(isodow from p_as_of)::integer - 1) - 7;
  v_week record;
  v_days integer;
  v_weeks integer := 0;
  v_summary text := '';
  v_hr record;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    raise exception 'This job runs on a schedule only.';
  end if;

  for v_week in
    select timesheet_weeks.id, timesheet_weeks.employee_id, timesheet_weeks.status,
           profiles.full_name, profiles.employee_code
    from public.timesheet_weeks
    join public.profiles on profiles.id = timesheet_weeks.employee_id
    where timesheet_weeks.week_start = v_week_start
      and timesheet_weeks.status in ('draft', 'returned')
      -- Weeks with no scheduled working day (no schedule, on leave or holiday all week)
      -- need no hours, so they are left alone instead of filling the review queue.
      and exists (
        select 1 from public.timesheet_entries
        where timesheet_entries.week_id = timesheet_weeks.id
          and timesheet_entries.scheduled_login_at is not null
      )
    order by profiles.full_name
  loop
    update public.timesheet_entries
    set day_status = 'loss_of_pay',
        entry_source = 'system',
        manually_modified = true,
        edit_reason = 'No hours entered by the end of Monday deadline.',
        last_modified_at = now(),
        updated_at = now()
    where timesheet_entries.week_id = v_week.id
      and timesheet_entries.scheduled_login_at is not null
      and timesheet_entries.holiday_id is null
      and timesheet_entries.leave_request_id is null
      and timesheet_entries.actual_login_at is null;

    get diagnostics v_days = row_count;

    update public.timesheet_weeks
    set status = 'submitted', submitted_by = null, submitted_at = now(),
        auto_closed_at = now(), updated_at = now()
    where id = v_week.id;

    insert into public.timesheet_week_history (week_id, employee_id, action, previous_status, new_status, comments, acted_by)
    values (v_week.id, v_week.employee_id, 'auto_closed', v_week.status, 'submitted',
            format('Not submitted by the Monday deadline. Closed by the system; %s working day(s) without hours marked loss of pay.', v_days),
            null);

    v_weeks := v_weeks + 1;
    v_summary := v_summary || format(E'- %s (%s): %s day(s) loss of pay\n',
                                     v_week.full_name, coalesce(v_week.employee_code, 'no code'), v_days);
  end loop;

  if v_weeks > 0 then
    for v_hr in
      select profiles.id, profiles.verifinity_email
      from public.profiles
      where profiles.role in ('hr', 'admin')
        and profiles.is_active = true
        and nullif(trim(profiles.verifinity_email), '') is not null
    loop
      insert into public.notification_outbox (
        kind, recipient_profile_id, recipient_email, subject, body, payload, dedupe_key
      )
      values (
        'timesheet_closed_hr_summary',
        v_hr.id,
        v_hr.verifinity_email,
        format('%s timesheet(s) missed the deadline for week of %s', v_weeks, to_char(v_week_start, 'DD Mon YYYY')),
        format(E'These timesheets for %s – %s were not submitted by the end of Monday. They have been closed and sent to the review queue. Working days without hours were marked loss of pay; hours that were entered are kept.\n\n%sReturn a timesheet from Timesheet Management to let the employee correct it.',
               to_char(v_week_start, 'DD Mon'), to_char(v_week_start + 6, 'DD Mon YYYY'), v_summary),
        jsonb_build_object('week_start', v_week_start, 'weeks', v_weeks),
        format('timesheet_closed_hr_summary:%s:%s', v_week_start, v_hr.id)
      )
      on conflict (dedupe_key) do nothing;
    end loop;
  end if;

  return jsonb_build_object('week_start', v_week_start, 'weeks_closed', v_weeks);
end;
$$;

revoke execute on function public.queue_timesheet_notices(text, date),
  public.close_previous_timesheet_week(date)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Schedules (UTC; cron.schedule replaces an existing job with the same name)
--   Friday 15:00 IST        reminder for this week
--   Monday 09:30 IST        deadline notice for last week
--   Tuesday 00:00 IST       close last week (end of Monday IST)
-- ---------------------------------------------------------------------------
select cron.schedule('hrms_timesheet_friday_reminder', '30 9 * * 5',
  $$select public.queue_timesheet_notices('timesheet_reminder', current_date)$$);
select cron.schedule('hrms_timesheet_monday_deadline_notice', '0 4 * * 1',
  $$select public.queue_timesheet_notices('timesheet_deadline', current_date)$$);
select cron.schedule('hrms_timesheet_close_previous_week', '30 18 * * 1',
  $$select public.close_previous_timesheet_week((now() at time zone 'Asia/Kolkata')::date - 1)$$);

-- Clearer message when the week has no scheduled working day (body otherwise unchanged from the baseline).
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
