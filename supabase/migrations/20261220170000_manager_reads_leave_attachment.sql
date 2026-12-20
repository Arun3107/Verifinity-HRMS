-- Let an employee's reporting manager open the client-approval file on that employee's leave.
--
-- Managers approve leave, so they need to see the client's approval. Until now only the
-- employee and Admin/HR could read files in leave-attachments (the rule shared with timesheet
-- day attachments). Timesheet attachments keep that rule; only leave files change here.
-- Read only: managers still cannot upload, replace or remove the file.
--
-- Path layout: <employee_id>/<request_id>/<file>.

create or replace function public.can_read_leave_attachment_object(p_object_name text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_employee_id uuid := split_part(p_object_name, '/', 1)::uuid;
begin
  return public.can_read_timesheet_attachment(v_employee_id)
    or exists (
      select 1
      from public.timesheet_attachment_actor() actor
      join public.profiles employee on employee.id = v_employee_id
      where employee.manager_id = actor.profile_id
    );
exception
  when invalid_text_representation then
    return false;
end;
$$;

revoke all on function public.can_read_leave_attachment_object(text) from public, anon;
grant execute on function public.can_read_leave_attachment_object(text) to authenticated;

drop policy if exists "leave_attachments_storage_select" on storage.objects;
create policy "leave_attachments_storage_select" on storage.objects
  for select to authenticated
  using (bucket_id = 'leave-attachments' and public.can_read_leave_attachment_object(name));
