create or replace function public.can_review_employee_profiles()
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
      and profiles.role in ('admin', 'hr', 'payroll')
  );
$function$;

revoke all on function public.can_review_employee_profiles() from public;
grant execute on function public.can_review_employee_profiles()
to authenticated;

drop policy if exists profiles_select_onboarding_reviewers
on public.profiles;

create policy profiles_select_onboarding_reviewers
on public.profiles
for select
to authenticated
using (
  public.can_review_employee_profiles()
  and profiles.role <> 'payroll'
);

drop policy if exists employee_documents_select_onboarding_reviewers
on public.employee_documents;

create policy employee_documents_select_onboarding_reviewers
on public.employee_documents
for select
to authenticated
using (public.can_review_employee_profiles());

drop policy if exists onboarding_review_history_select_onboarding_reviewers
on public.onboarding_review_history;

create policy onboarding_review_history_select_onboarding_reviewers
on public.onboarding_review_history
for select
to authenticated
using (public.can_review_employee_profiles());

create or replace function public.can_access_employee_document_object(
  p_object_name text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $function$
  select exists (
    select 1
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
      and (
        profiles.id::text = split_part(p_object_name, '/', 1)
        or profiles.role in ('admin', 'hr', 'payroll')
      )
  );
$function$;

revoke all on function public.can_access_employee_document_object(text)
from public;
grant execute on function public.can_access_employee_document_object(text)
to authenticated;

do $block$
declare
  v_definition text;
  v_old_role_check constant text :=
    'v_actor_role not in (''admin'', ''hr'')';
  v_new_role_check constant text :=
    'v_actor_role not in (''admin'', ''hr'', ''payroll'')';
begin
  select pg_get_functiondef(
    'public.review_employee_onboarding_without_staging(uuid,text,text)'
      ::regprocedure
  )
  into v_definition;

  if position(v_old_role_check in v_definition) = 0 then
    raise exception 'Unable to extend the base onboarding review role check.';
  end if;

  v_definition := replace(
    v_definition,
    v_old_role_check,
    v_new_role_check
  );
  v_definition := replace(
    v_definition,
    'Admin or HR access is required.',
    'Admin, HR, or onboarding reviewer access is required.'
  );

  execute v_definition;
end;
$block$;

do $block$
declare
  v_definition text;
  v_old_role_check constant text :=
    'and profiles.role in (''admin'', ''hr'')';
  v_new_role_check constant text :=
    'and profiles.role in (''admin'', ''hr'', ''payroll'')';
begin
  select pg_get_functiondef(
    'public.review_employee_onboarding(uuid,text,text)'::regprocedure
  )
  into v_definition;

  if position(v_old_role_check in v_definition) = 0 then
    raise exception 'Unable to extend the staged onboarding review role check.';
  end if;

  v_definition := replace(
    v_definition,
    v_old_role_check,
    v_new_role_check
  );
  v_definition := replace(
    v_definition,
    'Admin or HR access is required.',
    'Admin, HR, or onboarding reviewer access is required.'
  );

  execute v_definition;
end;
$block$;

do $block$
begin
  update public.profiles
  set
    full_name = 'Jakshita Vyas',
    role = 'payroll',
    designation = 'External Onboarding Reviewer',
    employment_status = 'active',
    onboarding_status = 'approved',
    is_active = true,
    updated_at = now()
  where lower(trim(profiles.verifinity_email)) =
    'jakshita@jvassociatesconsulting.com';

  if not found then
    insert into public.profiles (
      id,
      full_name,
      verifinity_email,
      role,
      designation,
      employment_status,
      onboarding_status,
      is_active
    )
    values (
      gen_random_uuid(),
      'Jakshita Vyas',
      'jakshita@jvassociatesconsulting.com',
      'payroll',
      'External Onboarding Reviewer',
      'active',
      'approved',
      true
    );
  end if;
end;
$block$;
