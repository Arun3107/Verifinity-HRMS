create or replace function public.register_employee_signed_offer_letter(
  p_employee_id uuid,
  p_file_name text,
  p_file_path text,
  p_storage_bucket text default 'employee-documents'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_document public.employee_documents%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required to upload an offer letter.';
  end if;

  if not exists (
    select 1
    from public.profiles
    where profiles.id = p_employee_id
      and profiles.is_active = true
      and profiles.role <> 'payroll'
  ) then
    raise exception 'An active employee must be selected.';
  end if;

  if nullif(trim(p_file_name), '') is null
    or nullif(trim(p_file_path), '') is null
    or p_file_path not like p_employee_id::text || '/signed_offer_letter/%'
    or lower(trim(p_file_name)) !~ '\.(pdf|jpe?g|png)$'
  then
    raise exception 'Upload a valid signed offer letter in PDF, JPG, or PNG format.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_employee_id::text || ':signed_offer_letter', 0)
  );

  update public.employee_documents
  set
    is_current = false,
    review_status = 'rejected',
    replaced_at = now()
  where employee_documents.employee_id = p_employee_id
    and employee_documents.document_type = 'signed_offer_letter'
    and employee_documents.is_current = true;

  insert into public.employee_documents (
    employee_id,
    document_type,
    file_name,
    file_path,
    storage_bucket,
    uploaded_by,
    is_current,
    review_status
  )
  values (
    p_employee_id,
    'signed_offer_letter',
    trim(p_file_name),
    trim(p_file_path),
    coalesce(nullif(trim(p_storage_bucket), ''), 'employee-documents'),
    v_actor_id,
    true,
    'approved'
  )
  returning * into v_document;

  return to_jsonb(v_document);
end;
$function$;

revoke all on function public.register_employee_signed_offer_letter(
  uuid,
  text,
  text,
  text
) from public, anon;
grant execute on function public.register_employee_signed_offer_letter(
  uuid,
  text,
  text,
  text
) to authenticated;

drop policy if exists employee_documents_select_signed_offer_letter
on public.employee_documents;

create policy employee_documents_select_signed_offer_letter
on public.employee_documents
for select
to authenticated
using (
  employee_documents.document_type = 'signed_offer_letter'
  and (
    employee_documents.employee_id = public.leave_actor_profile_id()
    or public.can_review_employee_profiles()
  )
);
