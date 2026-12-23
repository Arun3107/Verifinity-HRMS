-- Paid leave needs the client's approval, provided by whoever applies.
--
--   * The employee (or the Admin/HR/manager who applied on their behalf) attaches the
--     client's approval. Only they can attach, replace or remove it, and only while the
--     request is pending. Approvers no longer attach files or tick "client approved".
--   * Paid leave (leave_types.is_paid) can't be approved without that file. Leave Without
--     Pay doesn't need one.
--   * Approving paid leave confirms the client's approval: client_approved is set with the
--     approver and time, so the leave is billed at the site's client-approved leave hours.
--   * Existing approved leave is left unchanged.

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
      and leave_requests.status in ('pending_manager', 'pending_hr')
      and actor.profile_id in (leave_requests.employee_id, leave_requests.submitted_by)
  );
$$;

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
    raise exception 'The client approval can only be changed by whoever applied, while the leave is pending.';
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
    raise exception 'The client approval can only be changed by whoever applied, while the leave is pending.';
  end if;

  if v_request.attachment_path is null then
    return null;
  end if;

  if v_request.client_approved then
    raise exception 'This leave is already client approved, so its proof can''t be removed.';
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
  v_is_paid boolean;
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

    select leave_types.deducts_balance, leave_types.is_paid
    into v_deducts_balance, v_is_paid
    from public.leave_types
    where leave_types.id = v_request.leave_type_id;

    if coalesce(v_is_paid, false) and v_request.attachment_path is null then
      raise exception 'Paid leave needs the client''s approval attached by the employee before it can be approved. Ask them to attach it, or reject the request.';
    end if;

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
      client_approved = coalesce(v_is_paid, false) or leave_requests.client_approved,
      client_approved_by = case when coalesce(v_is_paid, false) then v_actor_id else leave_requests.client_approved_by end,
      client_approved_at = case when coalesce(v_is_paid, false) then now() else leave_requests.client_approved_at end,
      manager_comments = nullif(trim(p_comments), ''),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;

    if coalesce(v_is_paid, false) then
      insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
      values (
        v_actor_id, 'leave_client_approved', 'leave_request', p_request_id,
        jsonb_build_object('client_approved', false),
        jsonb_build_object('client_approved', true, 'file_name', v_request.attachment_file_name)
      );
    end if;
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
