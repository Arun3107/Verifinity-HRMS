-- Admin/HR edit an employee's details in one save: name, work email and phone as well as the
-- job and access fields that update_employee_employment_info already covered (that function
-- stays for compatibility).
--
-- Work email is also the sign-in identity. A profile is linked to a login on the person's
-- first sign-in with that email. If the email of a linked profile changes, the link is
-- cleared so the next sign-in has to use the new email; the old login loses access.
--
-- An admin or HR user can't remove their own Admin/HR role or block their own sign-in here,
-- so nobody locks themselves out by mistake.

create or replace function public.update_employee_details(
  p_employee_id uuid,
  p_full_name text,
  p_verifinity_email text,
  p_phone text,
  p_employee_code text,
  p_department_id uuid,
  p_designation text,
  p_manager_id uuid,
  p_date_of_joining date,
  p_employment_status text,
  p_role text,
  p_is_active boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_old public.profiles%rowtype;
  v_profile public.profiles%rowtype;
  v_name text := nullif(trim(p_full_name), '');
  v_email text := lower(nullif(trim(p_verifinity_email), ''));
  v_status text := coalesce(nullif(trim(p_employment_status), ''), 'active');
  v_email_changed boolean;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  select * into v_old from public.profiles where profiles.id = p_employee_id for update;
  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  if v_name is null then
    raise exception 'Enter the employee''s full name.';
  end if;

  if v_email is null or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Enter a valid work email, like name@verifinity.com.';
  end if;

  if exists (
    select 1 from public.profiles
    where lower(profiles.verifinity_email) = v_email and profiles.id <> p_employee_id
  ) then
    raise exception 'Another employee already uses %.', v_email;
  end if;

  if p_role not in ('employee', 'manager', 'admin', 'hr', 'payroll') then
    raise exception 'Unsupported employee role.';
  end if;

  if v_status not in ('active', 'probation', 'notice_period', 'inactive') then
    raise exception 'Unsupported employment status.';
  end if;

  if p_manager_id is not null and p_manager_id = p_employee_id then
    raise exception 'An employee can''t be their own reporting manager.';
  end if;

  if p_employee_id = v_actor_id and (p_role not in ('admin', 'hr') or not coalesce(p_is_active, false)) then
    raise exception 'You can''t remove your own Admin/HR access or block your own sign-in. Ask another admin.';
  end if;

  v_email_changed := lower(coalesce(v_old.verifinity_email, '')) <> v_email;

  update public.profiles
  set
    full_name = v_name,
    verifinity_email = v_email,
    phone = nullif(trim(p_phone), ''),
    auth_user_id = case when v_email_changed then null else profiles.auth_user_id end,
    employee_code = nullif(trim(p_employee_code), ''),
    department_id = p_department_id,
    designation = nullif(trim(p_designation), ''),
    manager_id = p_manager_id,
    date_of_joining = p_date_of_joining,
    employment_status = v_status,
    role = p_role,
    is_active = coalesce(p_is_active, false),
    updated_at = now()
  where profiles.id = p_employee_id
  returning * into v_profile;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (v_actor_id, 'employee_details_updated', 'profile', p_employee_id, to_jsonb(v_old), to_jsonb(v_profile));

  return to_jsonb(v_profile);
end;
$$;

revoke execute on function public.update_employee_details(
  uuid, text, text, text, text, uuid, text, uuid, date, text, text, boolean
) from public, anon;
grant execute on function public.update_employee_details(
  uuid, text, text, text, text, uuid, text, uuid, date, text, text, boolean
) to authenticated;
