-- Phase 1: weekly timesheet submission flow, Friday reminders, Monday loss of pay.
--
-- * Timesheets are no longer auto-approved. Weeks stay draft until the employee submits;
--   only Admin/HR approve or return them (managers can still view their team's weeks).
-- * Friday: a reminder is queued for every unsubmitted current week.
-- * Monday: for last week's unsubmitted timesheets, scheduled working days (no leave or holiday)
--   that have no hours, or only auto-filled hours the employee never edited, become loss of pay.
--   Days the employee edited are kept. HR gets a summary.
-- * Emails go to public.notification_outbox. Sending is done by the send-notifications
--   Edge Function once an email provider is configured; until then rows stay 'pending'.

-- ---------------------------------------------------------------------------
-- Outbox
-- ---------------------------------------------------------------------------
create table public.notification_outbox (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('timesheet_reminder', 'timesheet_lop_hr_summary')),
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
  add column lop_applied_at timestamptz,
  add column reminder_sent_at timestamptz;

-- System actions (the Monday job) have no human actor.
alter table public.timesheet_week_history alter column acted_by drop not null;

alter table public.timesheet_week_history
  drop constraint timesheet_week_history_action_check;
alter table public.timesheet_week_history
  add constraint timesheet_week_history_action_check check (action in (
    'submitted', 'submitted_on_behalf', 'returned', 'approved', 'approved_on_behalf',
    'unlocked', 'auto_loss_of_pay'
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
-- Friday reminders
-- ---------------------------------------------------------------------------
create or replace function public.queue_timesheet_reminders(p_as_of date default current_date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_week_start date := p_as_of - (extract(isodow from p_as_of)::integer - 1);
  v_week record;
  v_queued integer := 0;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    raise exception 'This job runs on a schedule only.';
  end if;

  -- Make sure every active employee has this week generated.
  perform public.generate_all_timesheet_weeks(v_week_start);

  for v_week in
    select timesheet_weeks.id, timesheet_weeks.week_start, timesheet_weeks.week_end,
           profiles.id as employee_id, profiles.full_name, profiles.verifinity_email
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
    insert into public.notification_outbox (
      kind, recipient_profile_id, recipient_email, subject, body, payload, dedupe_key
    )
    values (
      'timesheet_reminder',
      v_week.employee_id,
      v_week.verifinity_email,
      format('Reminder: submit your timesheet for %s – %s',
             to_char(v_week.week_start, 'DD Mon'), to_char(v_week.week_end, 'DD Mon YYYY')),
      format(E'Hi %s,\n\nYour timesheet for %s – %s has not been submitted yet. Please review your hours and submit it today.\n\nIf it is still unsubmitted on Monday, working days you have not confirmed will be recorded as loss of pay.',
             v_week.full_name, to_char(v_week.week_start, 'DD Mon'), to_char(v_week.week_end, 'DD Mon YYYY')),
      jsonb_build_object('week_id', v_week.id, 'week_start', v_week.week_start),
      format('timesheet_reminder:%s', v_week.id)
    )
    on conflict (dedupe_key) do nothing;

    if found then
      v_queued := v_queued + 1;
      update public.timesheet_weeks set reminder_sent_at = now() where id = v_week.id;
    end if;
  end loop;

  return jsonb_build_object('week_start', v_week_start, 'reminders_queued', v_queued);
end;
$$;

-- ---------------------------------------------------------------------------
-- Monday loss of pay
-- ---------------------------------------------------------------------------
create or replace function public.apply_unsubmitted_timesheet_lop(p_as_of date default current_date)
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
      and timesheet_weeks.lop_applied_at is null
    order by profiles.full_name
  loop
    update public.timesheet_entries
    set day_status = 'loss_of_pay',
        entry_source = 'system',
        manually_modified = true,
        edit_reason = 'Timesheet not submitted by Monday: day not confirmed by the employee.',
        last_modified_at = now(),
        updated_at = now()
    where timesheet_entries.week_id = v_week.id
      and timesheet_entries.scheduled_login_at is not null
      and timesheet_entries.holiday_id is null
      and timesheet_entries.leave_request_id is null
      and (
        timesheet_entries.actual_login_at is null
        -- Only auto-filled schedule hours: never confirmed or edited by the employee.
        or timesheet_entries.manually_modified = false
      );

    get diagnostics v_days = row_count;

    update public.timesheet_weeks set lop_applied_at = now(), updated_at = now() where id = v_week.id;

    insert into public.timesheet_week_history (week_id, employee_id, action, previous_status, new_status, comments, acted_by)
    values (v_week.id, v_week.employee_id, 'auto_loss_of_pay', v_week.status, v_week.status,
            format('Not submitted by Monday. %s scheduled day(s) with no hours marked loss of pay.', v_days), null);

    v_weeks := v_weeks + 1;
    v_summary := v_summary || format(E'- %s (%s): %s day(s) marked loss of pay\n',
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
        'timesheet_lop_hr_summary',
        v_hr.id,
        v_hr.verifinity_email,
        format('%s timesheet(s) not submitted for week of %s', v_weeks, to_char(v_week_start, 'DD Mon YYYY')),
        format(E'These timesheets for %s – %s were not submitted by Monday. Scheduled working days the employee had not confirmed have been marked loss of pay; days they edited were kept.\n\n%s\nEmployees can still submit; Admin/HR can correct individual days.',
               to_char(v_week_start, 'DD Mon'), to_char(v_week_start + 6, 'DD Mon YYYY'), v_summary),
        jsonb_build_object('week_start', v_week_start, 'weeks', v_weeks),
        format('timesheet_lop_hr_summary:%s:%s', v_week_start, v_hr.id)
      )
      on conflict (dedupe_key) do nothing;
    end loop;
  end if;

  return jsonb_build_object('week_start', v_week_start, 'weeks_with_loss_of_pay', v_weeks);
end;
$$;

revoke execute on function public.queue_timesheet_reminders(date),
  public.apply_unsubmitted_timesheet_lop(date)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Schedules (UTC). Friday 15:00 IST reminders; Monday 12:00 IST loss of pay.
-- cron.schedule replaces an existing job with the same name.
-- ---------------------------------------------------------------------------
select cron.schedule('hrms_friday_timesheet_reminders', '30 9 * * 5',
  $$select public.queue_timesheet_reminders(current_date)$$);
select cron.schedule('hrms_monday_unsubmitted_timesheet_lop', '30 6 * * 1',
  $$select public.apply_unsubmitted_timesheet_lop(current_date)$$);
