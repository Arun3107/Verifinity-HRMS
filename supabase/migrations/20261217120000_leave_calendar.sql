-- Phase 2: leave calendar (who is on leave, by day).
--
-- Returns approved and pending leave overlapping a date range, with each employee's client
-- site on the leave's first day. Admin/HR see everyone; managers see their direct reports
-- (and their own leave); everyone else is refused. Only the leave type is returned: no
-- reason, comments or proof files.

create or replace function public.get_leave_calendar(
  p_start_date date,
  p_end_date date,
  p_client_id uuid default null,
  p_client_site_id uuid default null
)
returns table (
  request_id uuid,
  employee_id uuid,
  employee_name text,
  employee_code text,
  leave_type_name text,
  leave_type_is_paid boolean,
  start_date date,
  end_date date,
  is_half_day boolean,
  half_day_date date,
  status text,
  client_id uuid,
  client_name text,
  client_site_id uuid,
  client_site_name text
)
language plpgsql
stable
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

  if v_actor_id is null or v_actor_role not in ('admin', 'hr', 'manager') then
    raise exception 'The leave calendar is available to Admin/HR and managers.';
  end if;

  if p_start_date is null or p_end_date is null or p_end_date < p_start_date
     or p_end_date - p_start_date > 62 then
    raise exception 'Choose a date range of up to two months.';
  end if;

  return query
  select
    leave_requests.id,
    profiles.id,
    profiles.full_name,
    profiles.employee_code,
    leave_types.name,
    leave_types.is_paid,
    leave_requests.start_date,
    leave_requests.end_date,
    leave_requests.is_half_day,
    leave_requests.half_day_date,
    leave_requests.status,
    clients.id,
    clients.name,
    client_sites.id,
    client_sites.name
  from public.leave_requests
  join public.profiles on profiles.id = leave_requests.employee_id
  join public.leave_types on leave_types.id = leave_requests.leave_type_id
  left join lateral (
    select employee_assignments.client_site_id
    from public.employee_assignments
    where employee_assignments.employee_id = leave_requests.employee_id
      and employee_assignments.effective_from <= leave_requests.start_date
      and (employee_assignments.effective_to is null
           or employee_assignments.effective_to >= leave_requests.start_date)
    order by employee_assignments.effective_from desc
    limit 1
  ) assignment on true
  left join public.client_sites on client_sites.id = assignment.client_site_id
  left join public.clients on clients.id = client_sites.client_id
  where leave_requests.status in ('approved', 'pending_manager', 'pending_hr')
    and leave_requests.start_date <= p_end_date
    and leave_requests.end_date >= p_start_date
    and (
      v_actor_role in ('admin', 'hr')
      or profiles.manager_id = v_actor_id
      or profiles.id = v_actor_id
    )
    and (p_client_id is null or clients.id = p_client_id)
    and (p_client_site_id is null or client_sites.id = p_client_site_id)
  order by profiles.full_name, leave_requests.start_date;
end;
$$;

revoke all on function public.get_leave_calendar(date, date, uuid, uuid) from public, anon;
grant execute on function public.get_leave_calendar(date, date, uuid, uuid) to authenticated;
