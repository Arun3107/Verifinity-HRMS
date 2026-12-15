drop policy if exists employee_assets_select
on public.employee_assets;

create policy employee_assets_select
on public.employee_assets
for select
to authenticated
using (
  employee_id = public.asset_actor_profile_id()
  or public.can_review_employee_profiles()
);
