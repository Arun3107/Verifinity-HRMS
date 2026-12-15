create or replace function public.submit_employee_related_changes_for_review(
  p_section text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_employee_id uuid;
  v_previous_status text;
  v_profile public.profiles%rowtype;
begin
  if p_section not in ('documents', 'assets') then
    raise exception 'Unsupported profile section.';
  end if;

  select profiles.id, profiles.onboarding_status
  into v_employee_id, v_previous_status
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  for update;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if v_previous_status not in ('approved', 'changes_requested') then
    raise exception 'Only approved or returned profile changes can be submitted.';
  end if;

  update public.profiles
  set
    onboarding_status = 'submitted',
    onboarding_submitted_at = now(),
    onboarding_reviewed_at = null,
    onboarding_reviewed_by = null,
    onboarding_review_comments = null,
    updated_at = now()
  where profiles.id = v_employee_id
  returning * into v_profile;

  insert into public.onboarding_review_history (
    employee_id,
    action,
    previous_status,
    new_status,
    comments,
    acted_by
  )
  values (
    v_employee_id,
    'submitted',
    v_previous_status,
    'submitted',
    concat(initcap(p_section), ' changes submitted for review.'),
    v_employee_id
  );

  return to_jsonb(v_profile);
end;
$function$;

revoke all on function public.submit_employee_related_changes_for_review(text)
from public;
grant execute on function public.submit_employee_related_changes_for_review(text)
to authenticated;
