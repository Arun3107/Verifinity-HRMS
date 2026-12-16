-- Phase 2: client-approved leave and a negative paid-leave balance.
--
-- Client approval
--   * A leave request can carry one proof file (the client's approval email or a
--     screenshot) in the private bucket leave-attachments at <employee_id>/<request_id>/<file>.
--     PNG, JPG, PDF, EML, MSG up to 5 MB. Only the employee and Admin/HR can open it.
--   * The employee or Admin/HR attach it while the request is pending or approved.
--   * Admin/HR tick "client approved" (proof required). That makes the leave billable at
--     the site's client-approved leave hours (Phase 1 hours rules). Unticking reverts it.
--   * Every attach, remove, tick and untick is written to audit_logs against the request.
--
-- Negative balance
--   * Paid leave may take the balance down to -leave_settings.max_negative_balance days
--     (default 5), counting pending requests.
--   * A request that would go further is split when submitted: the earliest days, up to
--     the limit, stay paid leave; the remaining days become a separate Leave Without Pay
--     request. Both share split_group_id and go through approval as usual.
--     preview_leave_request shows the split before the employee submits.
--   * Approval re-checks the same limit.
--   * Carry-forward into the next leave year still starts from zero when the closing
--     balance is negative (unchanged baseline behaviour).

alter table public.leave_settings
  add column max_negative_balance numeric(4,1) not null default 5
    check (max_negative_balance >= 0);

alter table public.leave_requests
  add column split_group_id uuid,
  add column attachment_file_name text,
  add column client_approved_by uuid references public.profiles(id),
  add column client_approved_at timestamptz;

comment on column public.leave_requests.attachment_path is
  'Client approval proof in the leave-attachments bucket: <employee_id>/<request_id>/<file>.';

create or replace function public.leave_max_negative_balance()
returns numeric
language sql
stable
security definer
set search_path to 'public'
as $$
  select coalesce((select max_negative_balance from public.leave_settings limit 1), 5);
$$;

grant execute on function public.leave_max_negative_balance() to authenticated;

-- ---------------------------------------------------------------------------
-- Proof files
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'leave-attachments',
  'leave-attachments',
  false,
  5242880,
  array['image/png', 'image/jpeg', 'application/pdf', 'message/rfc822', 'application/vnd.ms-outlook']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- Attach or remove: the employee on their own request, or Admin/HR, while the request is
-- pending or approved.
create or replace function public.can_change_leave_attachment(p_request_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.leave_requests
    cross join public.timesheet_attachment_actor() actor
    where leave_requests.id = p_request_id
      and leave_requests.status in ('pending_manager', 'pending_hr', 'approved')
      and (actor.profile_id = leave_requests.employee_id or actor.role in ('admin', 'hr'))
  );
$$;

create or replace function public.can_change_leave_attachment_object(p_object_name text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_employee_id uuid;
  v_request_id uuid;
begin
  v_employee_id := split_part(p_object_name, '/', 1)::uuid;
  v_request_id := split_part(p_object_name, '/', 2)::uuid;

  return exists (
      select 1
      from public.leave_requests
      where leave_requests.id = v_request_id
        and leave_requests.employee_id = v_employee_id
    )
    and public.can_change_leave_attachment(v_request_id);
exception
  when invalid_text_representation then
    return false;
end;
$$;

revoke all on function public.can_change_leave_attachment(uuid) from public, anon;
revoke all on function public.can_change_leave_attachment_object(text) from public, anon;
grant execute on function public.can_change_leave_attachment(uuid) to authenticated;
grant execute on function public.can_change_leave_attachment_object(text) to authenticated;

-- Read uses the same rule as day attachments: the employee (first path segment) or Admin/HR.
drop policy if exists "leave_attachments_storage_select" on storage.objects;
create policy "leave_attachments_storage_select" on storage.objects
  for select to authenticated
  using (bucket_id = 'leave-attachments' and public.can_read_timesheet_attachment_object(name));

drop policy if exists "leave_attachments_storage_insert" on storage.objects;
create policy "leave_attachments_storage_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'leave-attachments' and public.can_change_leave_attachment_object(name));

drop policy if exists "leave_attachments_storage_delete" on storage.objects;
create policy "leave_attachments_storage_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'leave-attachments' and public.can_change_leave_attachment_object(name));

-- Record an uploaded proof file. Returns the path of the file it replaced (or null) so the
-- client can delete it.
create or replace function public.set_leave_attachment(
  p_request_id uuid,
  p_storage_path text,
  p_file_name text
)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_request public.leave_requests%rowtype;
begin
  select actor.profile_id into v_actor_id from public.timesheet_attachment_actor() actor;
  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select leave_requests.* into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
  for update;
  if not found then
    raise exception 'Leave request was not found.';
  end if;

  if not public.can_change_leave_attachment(p_request_id) then
    raise exception 'The proof can only be changed on your own pending or approved leave.';
  end if;

  if p_storage_path is null
    or split_part(p_storage_path, '/', 1) <> v_request.employee_id::text
    or split_part(p_storage_path, '/', 2) <> v_request.id::text
  then
    raise exception 'The file was not stored under this leave request.';
  end if;

  if not exists (
    select 1 from storage.objects
    where objects.bucket_id = 'leave-attachments' and objects.name = p_storage_path
  ) then
    raise exception 'The uploaded file was not found.';
  end if;

  if nullif(trim(p_file_name), '') is null then
    raise exception 'A file name is required.';
  end if;

  update public.leave_requests
  set attachment_path = p_storage_path,
      attachment_file_name = left(trim(p_file_name), 200),
      updated_at = now()
  where leave_requests.id = p_request_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id, 'leave_attachment_added', 'leave_request', p_request_id,
    case when v_request.attachment_path is null then null
         else jsonb_build_object('file_name', v_request.attachment_file_name) end,
    jsonb_build_object('file_name', left(trim(p_file_name), 200))
  );

  return v_request.attachment_path;
end;
$$;

-- Remove the proof. Not allowed while the leave is ticked as client approved.
create or replace function public.remove_leave_attachment(p_request_id uuid)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_request public.leave_requests%rowtype;
begin
  select actor.profile_id into v_actor_id from public.timesheet_attachment_actor() actor;
  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select leave_requests.* into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
  for update;
  if not found then
    raise exception 'Leave request was not found.';
  end if;

  if not public.can_change_leave_attachment(p_request_id) then
    raise exception 'The proof can only be changed on your own pending or approved leave.';
  end if;

  if v_request.attachment_path is null then
    return null;
  end if;

  if v_request.client_approved then
    raise exception 'This leave is marked client approved. Admin/HR must untick that before the proof is removed.';
  end if;

  update public.leave_requests
  set attachment_path = null,
      attachment_file_name = null,
      updated_at = now()
  where leave_requests.id = p_request_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id, 'leave_attachment_removed', 'leave_request', p_request_id,
    jsonb_build_object('file_name', v_request.attachment_file_name), null
  );

  return v_request.attachment_path;
end;
$$;

-- Admin/HR mark a leave as client approved (proof required) or undo it.
create or replace function public.set_leave_client_approved(
  p_request_id uuid,
  p_approved boolean
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_request public.leave_requests%rowtype;
begin
  select profiles.id, profiles.role into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid() and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Only Admin/HR can mark leave as client approved.';
  end if;

  select leave_requests.* into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
  for update;
  if not found then
    raise exception 'Leave request was not found.';
  end if;

  if v_request.employee_id = v_actor_id then
    raise exception 'You cannot mark your own leave as client approved.';
  end if;

  if v_request.status not in ('pending_manager', 'pending_hr', 'approved') then
    raise exception 'Only pending or approved leave can be marked client approved.';
  end if;

  if p_approved and v_request.attachment_path is null then
    raise exception 'Attach the client''s approval to the leave first.';
  end if;

  if v_request.client_approved = coalesce(p_approved, false) then
    return to_jsonb(v_request);
  end if;

  update public.leave_requests
  set client_approved = coalesce(p_approved, false),
      client_approved_by = case when p_approved then v_actor_id end,
      client_approved_at = case when p_approved then now() end,
      updated_at = now()
  where leave_requests.id = p_request_id
  returning * into v_request;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id,
    case when p_approved then 'leave_client_approved' else 'leave_client_approval_removed' end,
    'leave_request', p_request_id,
    jsonb_build_object('client_approved', not coalesce(p_approved, false)),
    jsonb_build_object('client_approved', coalesce(p_approved, false))
  );

  return to_jsonb(v_request);
end;
$$;

revoke all on function public.set_leave_attachment(uuid, text, text) from public, anon;
revoke all on function public.remove_leave_attachment(uuid) from public, anon;
revoke all on function public.set_leave_client_approved(uuid, boolean) from public, anon;
grant execute on function public.set_leave_attachment(uuid, text, text) to authenticated;
grant execute on function public.remove_leave_attachment(uuid) to authenticated;
grant execute on function public.set_leave_client_approved(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Negative balance and Leave Without Pay split
-- ---------------------------------------------------------------------------

-- How a request would be booked: which days stay paid leave and which become Leave Without
-- Pay. Only leave types that use the balance are ever split.
create or replace function public.plan_leave_request(
  p_employee_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean,
  p_half_day_date date,
  p_exclude_request_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_deducts_balance boolean;
  v_total numeric;
  v_available numeric := 0;
  v_reserved numeric := 0;
  v_limit numeric := public.leave_max_negative_balance();
  v_allowance numeric;
  v_date date;
  v_day numeric;
  v_cumulative numeric := 0;
  v_paid_end date;
  v_lwp_start date;
begin
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid leave date range is required.';
  end if;

  select leave_types.deducts_balance into v_deducts_balance
  from public.leave_types
  where leave_types.id = p_leave_type_id and leave_types.is_active = true;

  if not found then
    raise exception 'Selected leave type is not active.';
  end if;

  v_total := public.calculate_employee_working_leave_days(
    p_employee_id, p_start_date, p_end_date, p_is_half_day, p_half_day_date
  );

  if not coalesce(v_deducts_balance, false) then
    return jsonb_build_object(
      'total_days', v_total, 'paid_days', v_total, 'lwp_days', 0,
      'paid_start_date', p_start_date, 'paid_end_date', p_end_date,
      'lwp_start_date', null, 'lwp_end_date', null,
      'uses_balance', false
    );
  end if;

  perform public.sync_leave_balances_from_policy(p_employee_id);

  select leave_balances.available_balance into v_available
  from public.leave_balances
  join public.leave_types on leave_types.id = leave_balances.leave_type_id
  where leave_balances.employee_id = p_employee_id
    and leave_balances.leave_year = public.leave_year_for_date(p_start_date)
    and leave_types.code = 'paid_leave'
  limit 1;

  select coalesce(sum(leave_requests.calculated_days), 0) into v_reserved
  from public.leave_requests
  join public.leave_types on leave_types.id = leave_requests.leave_type_id
  where leave_requests.employee_id = p_employee_id
    and leave_requests.status in ('pending_manager', 'pending_hr')
    and leave_requests.id is distinct from p_exclude_request_id
    and leave_types.deducts_balance = true
    and public.leave_year_for_date(leave_requests.start_date) = public.leave_year_for_date(p_start_date);

  v_allowance := coalesce(v_available, 0) - v_reserved + v_limit;

  if v_total <= v_allowance then
    v_paid_end := p_end_date;
  else
    -- Walk the days: paid leave runs until the next working day would pass the limit.
    v_date := p_start_date;
    while v_date <= p_end_date loop
      -- The day counter refuses a range with no working day; a single day off counts 0.
      begin
        v_day := public.calculate_employee_working_leave_days(
          p_employee_id, v_date, v_date,
          coalesce(p_is_half_day, false) and v_date = p_half_day_date,
          case when coalesce(p_is_half_day, false) and v_date = p_half_day_date then v_date end
        );
      exception when others then
        v_day := 0;
      end;
      if v_day > 0 and v_cumulative + v_day > v_allowance then
        v_lwp_start := v_date;
        exit;
      end if;
      v_cumulative := v_cumulative + v_day;
      v_date := v_date + 1;
    end loop;

    -- No paid day at all (e.g. the request starts on a weekend): it is all without pay.
    if v_cumulative = 0 then
      v_lwp_start := p_start_date;
    end if;
    v_paid_end := case when v_lwp_start > p_start_date then v_lwp_start - 1 end;
  end if;

  return jsonb_build_object(
    'total_days', v_total,
    'paid_days', case when v_lwp_start is null then v_total else v_cumulative end,
    'lwp_days', case when v_lwp_start is null then 0 else v_total - v_cumulative end,
    'paid_start_date', case when v_paid_end is not null then p_start_date end,
    'paid_end_date', v_paid_end,
    'lwp_start_date', v_lwp_start,
    'lwp_end_date', case when v_lwp_start is not null then p_end_date end,
    'available_balance', coalesce(v_available, 0),
    'reserved_days', v_reserved,
    'max_negative_balance', v_limit,
    'uses_balance', true
  );
end;
$$;

revoke all on function public.plan_leave_request(uuid, uuid, date, date, boolean, date, uuid) from public, anon, authenticated;

-- What the employee (or Admin, for someone else) sees before submitting.
create or replace function public.preview_leave_request(
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean default false,
  p_half_day_date date default null,
  p_employee_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
begin
  select profiles.id, profiles.role into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid() and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if p_employee_id is not null and p_employee_id <> v_actor_id and v_actor_role not in ('admin', 'hr') then
    raise exception 'You cannot preview leave for another employee.';
  end if;

  return public.plan_leave_request(
    coalesce(p_employee_id, v_actor_id), p_leave_type_id, p_start_date, p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then coalesce(p_half_day_date, p_start_date) end,
    null
  );
end;
$$;

revoke all on function public.preview_leave_request(uuid, date, date, boolean, date, uuid) from public, anon;
grant execute on function public.preview_leave_request(uuid, date, date, boolean, date, uuid) to authenticated;

-- Insert one request, or a paid part plus a Leave Without Pay part when the balance limit
-- would be passed. Returns the first part, with a "split" summary when there are two.
create or replace function public.create_leave_request_parts(
  p_employee_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean,
  p_half_day_date date,
  p_reason text,
  p_manager_id uuid,
  p_submitted_by uuid,
  p_on_behalf boolean
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_plan jsonb;
  v_lwp_type_id uuid;
  v_group uuid;
  v_parts jsonb := '[]'::jsonb;
  v_part record;
  v_days numeric;
  v_request public.leave_requests%rowtype;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));

  v_plan := public.plan_leave_request(
    p_employee_id, p_leave_type_id, p_start_date, p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_half_day_date end,
    null
  );

  if (v_plan ->> 'lwp_days')::numeric > 0 then
    select leave_types.id into v_lwp_type_id
    from public.leave_types
    where leave_types.code = 'lwp' and leave_types.is_active = true;

    if v_lwp_type_id is null then
      raise exception 'Not enough leave balance, and no active Leave Without Pay type to book the extra days.';
    end if;

    -- Two requests share a group id only when there is a paid part as well.
    if (v_plan ->> 'paid_days')::numeric > 0 then
      v_group := gen_random_uuid();
    end if;
  end if;

  for v_part in
    select * from (values
      (p_leave_type_id, (v_plan ->> 'paid_start_date')::date, (v_plan ->> 'paid_end_date')::date, 1),
      (v_lwp_type_id, (v_plan ->> 'lwp_start_date')::date, (v_plan ->> 'lwp_end_date')::date, 2)
    ) as parts(leave_type_id, start_date, end_date, part_no)
    where parts.start_date is not null and parts.leave_type_id is not null
    order by part_no
  loop
    v_days := public.validate_employee_leave_request(
      p_employee_id,
      v_part.leave_type_id,
      v_part.start_date,
      v_part.end_date,
      coalesce(p_is_half_day, false)
        and p_half_day_date between v_part.start_date and v_part.end_date,
      case when coalesce(p_is_half_day, false)
             and p_half_day_date between v_part.start_date and v_part.end_date
           then p_half_day_date end,
      null
    );

    insert into public.leave_requests (
      employee_id, manager_id, leave_type_id, start_date, end_date, is_half_day,
      half_day_date, calculated_days, reason, status, submitted_by, submitted_on_behalf,
      split_group_id, updated_at
    )
    values (
      p_employee_id, p_manager_id, v_part.leave_type_id, v_part.start_date, v_part.end_date,
      coalesce(p_is_half_day, false) and p_half_day_date between v_part.start_date and v_part.end_date,
      case when coalesce(p_is_half_day, false)
             and p_half_day_date between v_part.start_date and v_part.end_date
           then p_half_day_date end,
      v_days, trim(p_reason), 'pending_manager', p_submitted_by, coalesce(p_on_behalf, false),
      v_group, now()
    )
    returning * into v_request;

    v_parts := v_parts || jsonb_build_array(to_jsonb(v_request));
  end loop;

  return (v_parts -> 0) || jsonb_build_object(
    'parts', v_parts,
    'split', jsonb_array_length(v_parts) > 1,
    'paid_days', (v_plan ->> 'paid_days')::numeric,
    'lwp_days', (v_plan ->> 'lwp_days')::numeric
  );
end;
$$;

revoke all on function public.create_leave_request_parts(uuid, uuid, date, date, boolean, date, text, uuid, uuid, boolean) from public, anon, authenticated;

-- Employee submission: same checks as the baseline, then booked through the split.
create or replace function public.submit_leave_request(
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean,
  p_half_day_date date,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_employee_id uuid;
begin
  select profiles.id into v_employee_id
  from public.profiles
  where profiles.auth_user_id = auth.uid() and profiles.is_active = true
  limit 1;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'A leave reason is required.';
  end if;

  return public.create_leave_request_parts(
    v_employee_id, p_leave_type_id, p_start_date, p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_half_day_date end,
    p_reason, null, null, false
  );
end;
$$;

-- Admin submitting for an employee: same checks as the baseline, then the split.
create or replace function public.submit_leave_request_for_employee(
  p_employee_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_is_half_day boolean,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_employee_manager_id uuid;
begin
  select profiles.id, profiles.role into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid() and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role <> 'admin' then
    raise exception 'Admin access is required to submit leave for an employee.';
  end if;

  select profiles.manager_id into v_employee_manager_id
  from public.profiles
  where profiles.id = p_employee_id and profiles.is_active = true;

  if not found then
    raise exception 'An active employee must be selected.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'A leave reason is required.';
  end if;

  return public.create_leave_request_parts(
    p_employee_id, p_leave_type_id, p_start_date, p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_start_date end,
    p_reason, v_employee_manager_id, v_actor_id, true
  );
end;
$$;

-- The two functions below are the baseline versions with only the balance check changed
-- to allow the negative limit.

CREATE OR REPLACE FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid" DEFAULT NULL::"uuid") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
      > coalesce(v_available_balance, 0) - v_reserved_days + public.leave_max_negative_balance()
    then
      raise exception 'This leave would take the balance below the allowed negative limit. Cancel it and apply again so the extra days are booked as Leave Without Pay.';
    end if;
  end if;

  return v_calculated_days;
end;
$$;


CREATE OR REPLACE FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_request public.leave_requests%rowtype;
  v_employee_manager_id uuid;
  v_deducts_balance boolean;
  v_available_balance numeric;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('manager', 'admin', 'hr') then
    raise exception 'Manager, HR, or admin access is required.';
  end if;

  select leave_requests.*
  into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
  for update;

  if not found then
    raise exception 'Leave request was not found.';
  end if;

  select profiles.manager_id
  into v_employee_manager_id
  from public.profiles
  where profiles.id = v_request.employee_id;

  if v_actor_role = 'manager'
    and v_employee_manager_id is distinct from v_actor_id
  then
    raise exception 'You can only act on leave requests from your direct reports.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_request.employee_id::text, 0)
  );

  if p_action = 'approve' then
    if v_request.status not in ('pending_manager', 'pending_hr') then
      raise exception 'Only a pending leave request can be approved.';
    end if;

    select leave_types.deducts_balance
    into v_deducts_balance
    from public.leave_types
    where leave_types.id = v_request.leave_type_id;

    if coalesce(v_deducts_balance, false) then
      perform public.sync_leave_balances_from_policy(v_request.employee_id);

      select leave_balances.available_balance
      into v_available_balance
      from public.leave_balances
      join public.leave_types
        on leave_types.id = leave_balances.leave_type_id
      where leave_balances.employee_id = v_request.employee_id
        and leave_balances.leave_year =
          public.leave_year_for_date(v_request.start_date)
        and leave_types.code = 'paid_leave'
      limit 1;

      if v_request.calculated_days > coalesce(v_available_balance, 0) + public.leave_max_negative_balance() then
        raise exception 'Approving this would take the employee below the allowed negative leave balance.';
      end if;
    end if;

    update public.leave_requests
    set
      status = 'approved',
      manager_status = 'approved',
      manager_comments = nullif(trim(p_comments), ''),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  elsif p_action = 'reject' then
    if v_request.status not in ('pending_manager', 'pending_hr') then
      raise exception 'Only a pending leave request can be rejected.';
    end if;

    if nullif(trim(p_comments), '') is null then
      raise exception 'A rejection reason is required.';
    end if;

    update public.leave_requests
    set
      status = 'rejected',
      manager_status = 'rejected',
      manager_comments = trim(p_comments),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  elsif p_action = 'revoke' then
    if v_request.status <> 'approved' then
      raise exception 'Only an approved leave request can be revoked.';
    end if;

    if nullif(trim(p_comments), '') is null then
      raise exception 'A revocation reason is required.';
    end if;

    update public.leave_requests
    set
      status = 'cancelled',
      manager_status = 'rejected',
      manager_comments = concat('Revoked: ', trim(p_comments)),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  else
    raise exception 'Unsupported manager leave action.';
  end if;

  return to_jsonb(v_request);
end;
$$;

