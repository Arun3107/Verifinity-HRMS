create or replace function public.admin_create_department(p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_role text;
  v_clean_name text;
  v_department public.departments%rowtype;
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

  v_clean_name := nullif(trim(p_name), '');

  if v_clean_name is null then
    raise exception 'Department name is required.';
  end if;

  if char_length(v_clean_name) > 80 then
    raise exception 'Department name must be 80 characters or less.';
  end if;

  if exists (
    select 1
    from public.departments
    where lower(trim(departments.name)) = lower(v_clean_name)
  ) then
    raise exception 'A department with this name already exists.';
  end if;

  insert into public.departments (name, is_active)
  values (v_clean_name, true)
  returning * into v_department;

  return to_jsonb(v_department);
end;
$function$;

create or replace function public.admin_update_department(
  p_department_id uuid,
  p_name text,
  p_is_active boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_role text;
  v_clean_name text;
  v_department public.departments%rowtype;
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

  v_clean_name := nullif(trim(p_name), '');

  if v_clean_name is null then
    raise exception 'Department name is required.';
  end if;

  if char_length(v_clean_name) > 80 then
    raise exception 'Department name must be 80 characters or less.';
  end if;

  if exists (
    select 1
    from public.departments
    where lower(trim(departments.name)) = lower(v_clean_name)
      and departments.id <> p_department_id
  ) then
    raise exception 'A department with this name already exists.';
  end if;

  update public.departments
  set
    name = v_clean_name,
    is_active = coalesce(p_is_active, false)
  where departments.id = p_department_id
  returning * into v_department;

  if not found then
    raise exception 'Department was not found.';
  end if;

  return to_jsonb(v_department);
end;
$function$;

revoke insert, update, delete
on table public.departments
from anon, authenticated;

revoke all on function public.admin_create_department(text) from public;
grant execute on function public.admin_create_department(text)
to authenticated;

revoke all on function public.admin_update_department(uuid, text, boolean)
from public;
grant execute on function public.admin_update_department(uuid, text, boolean)
to authenticated;
