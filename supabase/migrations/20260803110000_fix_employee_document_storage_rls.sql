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
        or profiles.role in ('admin', 'hr')
      )
  );
$function$;

revoke all on function public.can_access_employee_document_object(text)
from public;
grant execute on function public.can_access_employee_document_object(text)
to authenticated;

drop policy if exists employee_documents_storage_select
on storage.objects;

create policy employee_documents_storage_select
on storage.objects
for select
to authenticated
using (
  bucket_id = 'employee-documents'
  and public.can_access_employee_document_object(name)
);

drop policy if exists employee_documents_storage_insert
on storage.objects;

create policy employee_documents_storage_insert
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'employee-documents'
  and public.can_access_employee_document_object(name)
);

drop policy if exists employee_documents_storage_delete
on storage.objects;

create policy employee_documents_storage_delete
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'employee-documents'
  and public.can_access_employee_document_object(name)
);
