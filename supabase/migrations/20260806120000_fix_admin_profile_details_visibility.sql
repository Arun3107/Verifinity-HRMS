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
      and profiles.role in ('admin', 'hr')
  );
$function$;

revoke all on function public.can_review_employee_profiles() from public;
grant execute on function public.can_review_employee_profiles()
to authenticated;

drop policy if exists employee_payroll_details_select_self_admin
on public.employee_payroll_details;

create policy employee_payroll_details_select_self_admin
on public.employee_payroll_details
for select
to authenticated
using (
  employee_id = public.leave_actor_profile_id()
  or public.can_review_employee_profiles()
);

drop policy if exists employee_profile_change_requests_select
on public.employee_profile_change_requests;

create policy employee_profile_change_requests_select
on public.employee_profile_change_requests
for select
to authenticated
using (
  employee_id = public.leave_actor_profile_id()
  or public.can_review_employee_profiles()
);
