-- Phase 1: documents and screenshots attached to a timesheet day (for example a client's
-- approval email or a screenshot of a login issue).
--
-- Files live in a private bucket at <employee_id>/<entry_id>/<file>. Only the employee and
-- Admin/HR can read them; managers and payroll cannot. Files open through short-lived
-- signed URLs. The same rules as editing hours decide who may add or remove a file:
--   * anyone allowed on the timesheet while the week is draft or returned;
--   * Admin/HR on another employee's submitted week (as with corrections);
--   * nobody once the week is approved or locked.
-- Every add and remove is written to audit_logs against the entry, so it shows in the
-- entry's audit history.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'timesheet-attachments',
  'timesheet-attachments',
  false,
  5242880,
  array[
    'image/png',
    'image/jpeg',
    'application/pdf',
    'message/rfc822',
    'application/vnd.ms-outlook'
  ]
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create table if not exists public.timesheet_entry_attachments (
  id uuid primary key default gen_random_uuid(),
  entry_id uuid not null references public.timesheet_entries(id) on delete cascade,
  employee_id uuid not null references public.profiles(id) on delete cascade,
  storage_path text not null unique,
  file_name text not null,
  mime_type text not null,
  size_bytes integer not null check (size_bytes > 0 and size_bytes <= 5242880),
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create index if not exists timesheet_entry_attachments_entry_idx
  on public.timesheet_entry_attachments (entry_id);

alter table public.timesheet_entry_attachments enable row level security;

-- The active profile behind the current login.
create or replace function public.timesheet_attachment_actor()
returns table (profile_id uuid, role text)
language sql
stable
security definer
set search_path to 'public'
as $$
  select profiles.id, profiles.role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;
$$;

-- Read: the employee the file belongs to, or Admin/HR.
create or replace function public.can_read_timesheet_attachment(p_employee_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.timesheet_attachment_actor() actor
    where actor.profile_id = p_employee_id
       or actor.role in ('admin', 'hr')
  );
$$;

-- Add or remove: same rules as editing that day's hours.
create or replace function public.can_change_timesheet_attachment(p_entry_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.timesheet_entries
    join public.timesheet_weeks
      on timesheet_weeks.id = timesheet_entries.week_id
    cross join public.timesheet_attachment_actor() actor
    where timesheet_entries.id = p_entry_id
      and (
        (
          (actor.profile_id = timesheet_entries.employee_id or actor.role in ('admin', 'hr'))
          and timesheet_weeks.status in ('draft', 'returned')
        )
        or (
          actor.profile_id <> timesheet_entries.employee_id
          and actor.role in ('admin', 'hr')
          and timesheet_weeks.status = 'submitted'
        )
      )
  );
$$;

-- Storage object paths are <employee_id>/<entry_id>/<file>.
create or replace function public.can_read_timesheet_attachment_object(p_object_name text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  return public.can_read_timesheet_attachment(split_part(p_object_name, '/', 1)::uuid);
exception
  when invalid_text_representation then
    return false;
end;
$$;

create or replace function public.can_change_timesheet_attachment_object(p_object_name text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  v_employee_id uuid;
  v_entry_id uuid;
begin
  v_employee_id := split_part(p_object_name, '/', 1)::uuid;
  v_entry_id := split_part(p_object_name, '/', 2)::uuid;

  return exists (
      select 1
      from public.timesheet_entries
      where timesheet_entries.id = v_entry_id
        and timesheet_entries.employee_id = v_employee_id
    )
    and public.can_change_timesheet_attachment(v_entry_id);
exception
  when invalid_text_representation then
    return false;
end;
$$;

revoke all on function public.timesheet_attachment_actor() from public, anon;
revoke all on function public.can_read_timesheet_attachment(uuid) from public, anon;
revoke all on function public.can_change_timesheet_attachment(uuid) from public, anon;
revoke all on function public.can_read_timesheet_attachment_object(text) from public, anon;
revoke all on function public.can_change_timesheet_attachment_object(text) from public, anon;
grant execute on function public.timesheet_attachment_actor() to authenticated;
grant execute on function public.can_read_timesheet_attachment(uuid) to authenticated;
grant execute on function public.can_change_timesheet_attachment(uuid) to authenticated;
grant execute on function public.can_read_timesheet_attachment_object(text) to authenticated;
grant execute on function public.can_change_timesheet_attachment_object(text) to authenticated;

drop policy if exists "timesheet_attachments_storage_select" on storage.objects;
create policy "timesheet_attachments_storage_select" on storage.objects
  for select to authenticated
  using (bucket_id = 'timesheet-attachments' and public.can_read_timesheet_attachment_object(name));

drop policy if exists "timesheet_attachments_storage_insert" on storage.objects;
create policy "timesheet_attachments_storage_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'timesheet-attachments' and public.can_change_timesheet_attachment_object(name));

drop policy if exists "timesheet_attachments_storage_delete" on storage.objects;
create policy "timesheet_attachments_storage_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'timesheet-attachments' and public.can_change_timesheet_attachment_object(name));

-- Rows are read directly (RLS); they are only written through the functions below.
drop policy if exists "timesheet_entry_attachments_select" on public.timesheet_entry_attachments;
create policy "timesheet_entry_attachments_select" on public.timesheet_entry_attachments
  for select to authenticated
  using (public.can_read_timesheet_attachment(employee_id));

revoke all on public.timesheet_entry_attachments from anon;
revoke insert, update, delete on public.timesheet_entry_attachments from authenticated;
grant select on public.timesheet_entry_attachments to authenticated;

-- Record a file the client has just uploaded to storage.
create or replace function public.add_timesheet_entry_attachment(
  p_entry_id uuid,
  p_storage_path text,
  p_file_name text,
  p_mime_type text,
  p_size_bytes integer
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_entry public.timesheet_entries%rowtype;
  v_attachment public.timesheet_entry_attachments%rowtype;
begin
  select actor.profile_id into v_actor_id from public.timesheet_attachment_actor() actor;
  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_entries.* into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id
  for update;
  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  if not public.can_change_timesheet_attachment(p_entry_id) then
    raise exception 'Attachments can only be changed while the timesheet can be edited.';
  end if;

  if p_storage_path is null
    or split_part(p_storage_path, '/', 1) <> v_entry.employee_id::text
    or split_part(p_storage_path, '/', 2) <> v_entry.id::text
  then
    raise exception 'The file was not stored under this timesheet day.';
  end if;

  if not exists (
    select 1 from storage.objects
    where objects.bucket_id = 'timesheet-attachments'
      and objects.name = p_storage_path
  ) then
    raise exception 'The uploaded file was not found.';
  end if;

  if nullif(trim(p_file_name), '') is null then
    raise exception 'A file name is required.';
  end if;

  if (
    select count(*) from public.timesheet_entry_attachments
    where timesheet_entry_attachments.entry_id = p_entry_id
  ) >= 5 then
    raise exception 'A day can have at most 5 attachments. Remove one first.';
  end if;

  insert into public.timesheet_entry_attachments
    (entry_id, employee_id, storage_path, file_name, mime_type, size_bytes, uploaded_by)
  values
    (p_entry_id, v_entry.employee_id, p_storage_path, left(trim(p_file_name), 200), p_mime_type, p_size_bytes, v_actor_id)
  returning * into v_attachment;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id,
    'timesheet_attachment_added',
    'timesheet_entry',
    p_entry_id,
    null,
    jsonb_build_object('file_name', v_attachment.file_name, 'size_bytes', v_attachment.size_bytes)
  );

  return to_jsonb(v_attachment);
end;
$$;

-- Remove the record; returns the storage path so the client deletes the file.
create or replace function public.remove_timesheet_entry_attachment(p_attachment_id uuid)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_actor_id uuid;
  v_attachment public.timesheet_entry_attachments%rowtype;
begin
  select actor.profile_id into v_actor_id from public.timesheet_attachment_actor() actor;
  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_entry_attachments.* into v_attachment
  from public.timesheet_entry_attachments
  where timesheet_entry_attachments.id = p_attachment_id
  for update;
  if not found then
    raise exception 'Attachment was not found.';
  end if;

  if not public.can_change_timesheet_attachment(v_attachment.entry_id) then
    raise exception 'Attachments can only be changed while the timesheet can be edited.';
  end if;

  delete from public.timesheet_entry_attachments
  where timesheet_entry_attachments.id = p_attachment_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    v_actor_id,
    'timesheet_attachment_removed',
    'timesheet_entry',
    v_attachment.entry_id,
    jsonb_build_object('file_name', v_attachment.file_name, 'size_bytes', v_attachment.size_bytes),
    null
  );

  return v_attachment.storage_path;
end;
$$;

revoke all on function public.add_timesheet_entry_attachment(uuid, text, text, text, integer) from public, anon;
revoke all on function public.remove_timesheet_entry_attachment(uuid) from public, anon;
grant execute on function public.add_timesheet_entry_attachment(uuid, text, text, text, integer) to authenticated;
grant execute on function public.remove_timesheet_entry_attachment(uuid) to authenticated;
