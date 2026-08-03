create table if not exists public.employee_profile_change_requests (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.profiles(id),
  payload jsonb not null,
  status text not null default 'pending' check (
    status in ('pending', 'changes_requested', 'approved', 'rejected')
  ),
  submitted_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  review_comments text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists employee_profile_change_requests_active_idx
on public.employee_profile_change_requests(employee_id)
where status in ('pending', 'changes_requested');

alter table public.employee_profile_change_requests enable row level security;

drop policy if exists employee_profile_change_requests_select
on public.employee_profile_change_requests;

create policy employee_profile_change_requests_select
on public.employee_profile_change_requests
for select
to authenticated
using (
  employee_id = public.leave_actor_profile_id()
  or public.current_user_role() in ('admin', 'hr')
);

revoke all privileges
on table public.employee_profile_change_requests
from anon;

revoke insert, update, delete
on table public.employee_profile_change_requests
from authenticated;

grant select
on table public.employee_profile_change_requests
to authenticated;

alter table public.employee_documents
add column if not exists review_status text not null default 'approved';

do $block$
begin
  if not exists (
    select 1
    from pg_constraint
    where pg_constraint.conname = 'employee_documents_review_status_check'
      and pg_constraint.conrelid = 'public.employee_documents'::regclass
  ) then
    alter table public.employee_documents
    add constraint employee_documents_review_status_check
    check (
      review_status in (
        'approved',
        'pending',
        'changes_requested',
        'rejected'
      )
    );
  end if;
end;
$block$;

update public.employee_documents
set review_status = 'approved'
where is_current = true
  and review_status is distinct from 'approved';

create index if not exists employee_documents_pending_review_idx
on public.employee_documents(employee_id, uploaded_at desc)
where review_status in ('pending', 'changes_requested');

alter table public.employee_assets
add column if not exists review_status text not null default 'approved';

alter table public.employee_assets
add column if not exists supersedes_asset_id uuid
references public.employee_assets(id);

drop index if exists public.employee_assets_serial_number_idx;

create unique index employee_assets_serial_number_idx
on public.employee_assets(lower(trim(serial_number)))
where review_status = 'approved';

do $block$
begin
  if not exists (
    select 1
    from pg_constraint
    where pg_constraint.conname = 'employee_assets_review_status_check'
      and pg_constraint.conrelid = 'public.employee_assets'::regclass
  ) then
    alter table public.employee_assets
    add constraint employee_assets_review_status_check
    check (
      review_status in (
        'approved',
        'pending',
        'changes_requested',
        'rejected',
        'replaced'
      )
    );
  end if;
end;
$block$;

create index if not exists employee_assets_pending_review_idx
on public.employee_assets(employee_id, updated_at desc)
where review_status in ('pending', 'changes_requested');

do $block$
begin
  if to_regprocedure(
    'public.submit_employee_onboarding_apply_immediately(text,text,text,text,text,text,text,text,text,date,text,text,text,text,text,text,boolean,text,text,text)'
  ) is null then
    alter function public.submit_employee_onboarding(
      text,
      text,
      text,
      text,
      text,
      text,
      text,
      text,
      text,
      date,
      text,
      text,
      text,
      text,
      text,
      text,
      boolean,
      text,
      text,
      text
    ) rename to submit_employee_onboarding_apply_immediately;
  end if;
end;
$block$;

revoke all on function public.submit_employee_onboarding_apply_immediately(
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  date,
  text,
  text,
  text,
  text,
  text,
  text,
  boolean,
  text,
  text,
  text
) from public, anon, authenticated;

create or replace function public.submit_employee_onboarding(
  p_phone text,
  p_personal_email text,
  p_bank_account_number text,
  p_bank_ifsc text,
  p_bank_name text,
  p_pan_number text,
  p_aadhaar_number text,
  p_uan_number text,
  p_pf_number text,
  p_date_of_birth date,
  p_gender text,
  p_earlier_epf_member text,
  p_earlier_eps_member text,
  p_previous_epf_account_number text,
  p_father_spouse_name text,
  p_marital_status text,
  p_pf_declaration_agreed boolean,
  p_emergency_contact_name text,
  p_emergency_contact_phone text,
  p_address text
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
  v_missing_documents text;
  v_payload jsonb;
begin
  select profiles.id, profiles.onboarding_status
  into v_employee_id, v_previous_status
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  for update;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if v_previous_status = 'submitted' then
    raise exception 'Profile changes are already under HR review.';
  end if;

  if v_previous_status not in ('approved', 'changes_requested') then
    return public.submit_employee_onboarding_apply_immediately(
      p_phone,
      p_personal_email,
      p_bank_account_number,
      p_bank_ifsc,
      p_bank_name,
      p_pan_number,
      p_aadhaar_number,
      p_uan_number,
      p_pf_number,
      p_date_of_birth,
      p_gender,
      p_earlier_epf_member,
      p_earlier_eps_member,
      p_previous_epf_account_number,
      p_father_spouse_name,
      p_marital_status,
      p_pf_declaration_agreed,
      p_emergency_contact_name,
      p_emergency_contact_phone,
      p_address
    );
  end if;

  if nullif(trim(p_phone), '') is null
    or nullif(trim(p_personal_email), '') is null
    or nullif(trim(p_bank_account_number), '') is null
    or nullif(trim(p_bank_ifsc), '') is null
    or nullif(trim(p_bank_name), '') is null
    or nullif(trim(p_pan_number), '') is null
    or nullif(trim(p_aadhaar_number), '') is null
    or nullif(trim(p_emergency_contact_name), '') is null
    or nullif(trim(p_emergency_contact_phone), '') is null
    or nullif(trim(p_address), '') is null
  then
    raise exception 'Complete all required onboarding fields before submission.';
  end if;

  if lower(trim(p_personal_email))
    !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
  then
    raise exception 'Enter a valid personal email address.';
  end if;

  if upper(trim(p_pan_number)) !~ '^[A-Z]{5}[0-9]{4}[A-Z]$' then
    raise exception 'Enter a valid PAN number.';
  end if;

  if regexp_replace(p_aadhaar_number, '[^0-9]', '', 'g') !~ '^[0-9]{12}$' then
    raise exception 'Enter a valid 12-digit Aadhaar number.';
  end if;

  if upper(trim(p_bank_ifsc)) !~ '^[A-Z]{4}0[A-Z0-9]{6}$' then
    raise exception 'Enter a valid bank IFSC code.';
  end if;

  select string_agg(required_document.document_type, ', ')
  into v_missing_documents
  from (
    values
      ('pan_card'),
      ('aadhaar_card'),
      ('cancelled_cheque')
  ) as required_document(document_type)
  where not exists (
    select 1
    from public.employee_documents
    where employee_documents.employee_id = v_employee_id
      and employee_documents.document_type = required_document.document_type
      and (
        employee_documents.is_current = true
        or employee_documents.review_status in ('pending', 'changes_requested')
      )
  );

  if v_missing_documents is not null then
    raise exception 'Upload all required documents before submission: %.',
      v_missing_documents;
  end if;

  v_payload := jsonb_build_object(
    'phone', trim(p_phone),
    'personal_email', lower(trim(p_personal_email)),
    'bank_account_number', trim(p_bank_account_number),
    'bank_ifsc', upper(trim(p_bank_ifsc)),
    'bank_name', trim(p_bank_name),
    'pan_number', upper(trim(p_pan_number)),
    'aadhaar_number', regexp_replace(p_aadhaar_number, '[^0-9]', '', 'g'),
    'uan_number', nullif(trim(p_uan_number), ''),
    'pf_number', nullif(trim(p_pf_number), ''),
    'date_of_birth', p_date_of_birth,
    'gender', nullif(trim(p_gender), ''),
    'earlier_epf_member', nullif(trim(p_earlier_epf_member), ''),
    'earlier_eps_member', nullif(trim(p_earlier_eps_member), ''),
    'previous_epf_account_number',
      nullif(trim(p_previous_epf_account_number), ''),
    'father_spouse_name', nullif(trim(p_father_spouse_name), ''),
    'marital_status', nullif(trim(p_marital_status), ''),
    'pf_declaration_agreed', coalesce(p_pf_declaration_agreed, false),
    'emergency_contact_name', trim(p_emergency_contact_name),
    'emergency_contact_phone', trim(p_emergency_contact_phone),
    'address', trim(p_address)
  );

  insert into public.employee_profile_change_requests (
    employee_id,
    payload,
    status,
    submitted_at,
    reviewed_by,
    reviewed_at,
    review_comments,
    updated_at
  )
  values (
    v_employee_id,
    v_payload,
    'pending',
    now(),
    null,
    null,
    null,
    now()
  )
  on conflict (employee_id)
    where status in ('pending', 'changes_requested')
  do update set
    payload = excluded.payload,
    status = 'pending',
    submitted_at = now(),
    reviewed_by = null,
    reviewed_at = null,
    review_comments = null,
    updated_at = now();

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
    'Profile changes submitted for review.',
    v_employee_id
  );

  return to_jsonb(v_profile);
end;
$function$;

revoke all on function public.submit_employee_onboarding(
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  date,
  text,
  text,
  text,
  text,
  text,
  text,
  boolean,
  text,
  text,
  text
) from public;

grant execute on function public.submit_employee_onboarding(
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  text,
  date,
  text,
  text,
  text,
  text,
  text,
  text,
  boolean,
  text,
  text,
  text
) to authenticated;

do $block$
begin
  if to_regprocedure(
    'public.register_employee_onboarding_document_immediate(text,text,text,text)'
  ) is null then
    alter function public.register_employee_onboarding_document(
      text,
      text,
      text,
      text
    ) rename to register_employee_onboarding_document_immediate;
  end if;
end;
$block$;

revoke all on function public.register_employee_onboarding_document_immediate(
  text,
  text,
  text,
  text
) from public, anon, authenticated;

create or replace function public.register_employee_onboarding_document(
  p_document_type text,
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
  v_employee_id uuid;
  v_onboarding_status text;
  v_document public.employee_documents%rowtype;
begin
  select profiles.id, profiles.onboarding_status
  into v_employee_id, v_onboarding_status
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if v_onboarding_status = 'submitted' then
    raise exception 'Profile changes are already under HR review.';
  end if;

  if v_onboarding_status not in ('approved', 'changes_requested') then
    return public.register_employee_onboarding_document_immediate(
      p_document_type,
      p_file_name,
      p_file_path,
      p_storage_bucket
    );
  end if;

  if p_document_type not in (
    'pan_card',
    'aadhaar_card',
    'cancelled_cheque',
    'uan_pf_document'
  ) then
    raise exception 'Unsupported onboarding document type.';
  end if;

  if nullif(trim(p_file_name), '') is null
    or nullif(trim(p_file_path), '') is null
    or p_file_path not like v_employee_id::text || '/%'
    or lower(trim(p_file_name)) !~ '\.(pdf|jpe?g|png)$'
  then
    raise exception 'Invalid document metadata.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_employee_id::text || ':' || p_document_type, 0)
  );

  update public.employee_documents
  set
    review_status = 'rejected',
    replaced_at = now()
  where employee_documents.employee_id = v_employee_id
    and employee_documents.document_type = p_document_type
    and employee_documents.is_current = false
    and employee_documents.review_status in ('pending', 'changes_requested');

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
    v_employee_id,
    p_document_type,
    trim(p_file_name),
    trim(p_file_path),
    coalesce(nullif(trim(p_storage_bucket), ''), 'employee-documents'),
    v_employee_id,
    false,
    'pending'
  )
  returning * into v_document;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_employee_id,
    'employee_document_change_staged',
    'employee_document',
    v_document.id,
    to_jsonb(v_document)
  );

  return to_jsonb(v_document);
end;
$function$;

revoke all on function public.register_employee_onboarding_document(
  text,
  text,
  text,
  text
) from public;

grant execute on function public.register_employee_onboarding_document(
  text,
  text,
  text,
  text
) to authenticated;

create or replace function public.save_own_employee_asset(
  p_asset_type text,
  p_make text,
  p_serial_number text,
  p_issued_date date,
  p_asset_condition text,
  p_asset_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_onboarding_status text;
  v_clean_asset_type text;
  v_clean_make text;
  v_clean_serial_number text;
  v_existing public.employee_assets%rowtype;
  v_pending public.employee_assets%rowtype;
begin
  select profiles.id, profiles.onboarding_status
  into v_actor_id, v_onboarding_status
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if v_onboarding_status = 'submitted' then
    raise exception 'Profile changes are already under HR review.';
  end if;

  v_clean_asset_type := nullif(trim(p_asset_type), '');
  v_clean_make := nullif(trim(p_make), '');
  v_clean_serial_number := nullif(trim(p_serial_number), '');

  if v_clean_asset_type is null
    or v_clean_make is null
    or v_clean_serial_number is null
    or p_issued_date is null
    or p_asset_condition is null
  then
    raise exception 'Complete all asset details before saving.';
  end if;

  if char_length(v_clean_asset_type) > 80
    or char_length(v_clean_make) > 120
    or char_length(v_clean_serial_number) > 120
  then
    raise exception 'One or more asset details exceed the allowed length.';
  end if;

  if p_issued_date > current_date then
    raise exception 'Date issued cannot be in the future.';
  end if;

  if lower(trim(p_asset_condition)) not in ('new', 'used') then
    raise exception 'Asset condition must be New or Used.';
  end if;

  if p_asset_id is not null then
    select *
    into v_existing
    from public.employee_assets
    where employee_assets.id = p_asset_id
      and employee_assets.employee_id = v_actor_id
      and employee_assets.review_status not in ('rejected', 'replaced')
    for update;

    if not found then
      raise exception 'Asset was not found or cannot be edited.';
    end if;
  end if;

  if exists (
    select 1
    from public.employee_assets
    where lower(trim(employee_assets.serial_number)) =
      lower(v_clean_serial_number)
      and employee_assets.review_status in (
        'approved',
        'pending',
        'changes_requested'
      )
      and employee_assets.id is distinct from p_asset_id
      and employee_assets.id is distinct from v_existing.supersedes_asset_id
      and employee_assets.id is distinct from v_existing.id
  ) then
    raise exception 'An asset with this serial number already exists.';
  end if;

  if v_existing.id is not null
    and v_existing.review_status in ('pending', 'changes_requested')
  then
    update public.employee_assets
    set
      asset_type = v_clean_asset_type,
      make = v_clean_make,
      serial_number = v_clean_serial_number,
      issued_date = p_issued_date,
      asset_condition = lower(trim(p_asset_condition)),
      review_status = 'pending',
      updated_by = v_actor_id,
      updated_at = now()
    where employee_assets.id = v_existing.id
    returning * into v_pending;
  else
    insert into public.employee_assets (
      employee_id,
      asset_type,
      make,
      serial_number,
      issued_date,
      asset_condition,
      created_by,
      updated_by,
      review_status,
      supersedes_asset_id
    )
    values (
      v_actor_id,
      v_clean_asset_type,
      v_clean_make,
      v_clean_serial_number,
      p_issued_date,
      lower(trim(p_asset_condition)),
      v_actor_id,
      v_actor_id,
      'pending',
      v_existing.id
    )
    returning * into v_pending;
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    old_value,
    new_value
  )
  values (
    v_actor_id,
    'employee_asset_change_staged',
    'employee_asset',
    v_pending.id,
    case when v_existing.id is null then null else to_jsonb(v_existing) end,
    to_jsonb(v_pending)
  );

  return to_jsonb(v_pending);
end;
$function$;

revoke all on function public.save_own_employee_asset(
  text,
  text,
  text,
  date,
  text,
  uuid
) from public;

grant execute on function public.save_own_employee_asset(
  text,
  text,
  text,
  date,
  text,
  uuid
) to authenticated;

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

  if p_section = 'documents' then
    if not exists (
      select 1
      from public.employee_documents
      where employee_documents.employee_id = v_employee_id
        and employee_documents.is_current = false
        and employee_documents.review_status in (
          'pending',
          'changes_requested'
        )
    ) then
      raise exception 'Upload a document change before submitting.';
    end if;

    update public.employee_documents
    set review_status = 'pending'
    where employee_documents.employee_id = v_employee_id
      and employee_documents.is_current = false
      and employee_documents.review_status = 'changes_requested';
  else
    if not exists (
      select 1
      from public.employee_assets
      where employee_assets.employee_id = v_employee_id
        and employee_assets.review_status in (
          'pending',
          'changes_requested'
        )
    ) then
      raise exception 'Add or edit an asset before submitting.';
    end if;

    update public.employee_assets
    set review_status = 'pending'
    where employee_assets.employee_id = v_employee_id
      and employee_assets.review_status = 'changes_requested';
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

do $block$
begin
  if to_regprocedure(
    'public.review_employee_onboarding_without_staging(uuid,text,text)'
  ) is null then
    alter function public.review_employee_onboarding(uuid, text, text)
    rename to review_employee_onboarding_without_staging;
  end if;
end;
$block$;

revoke all on function public.review_employee_onboarding_without_staging(
  uuid,
  text,
  text
) from public, anon, authenticated;

create or replace function public.review_employee_onboarding(
  p_employee_id uuid,
  p_action text,
  p_comments text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_actor_id uuid;
  v_payload jsonb;
  v_result jsonb;
  v_profile public.profiles%rowtype;
begin
  select profiles.id
  into v_actor_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
    and profiles.role in ('admin', 'hr')
  limit 1;

  if v_actor_id is null then
    raise exception 'Admin or HR access is required.';
  end if;

  v_result := public.review_employee_onboarding_without_staging(
    p_employee_id,
    p_action,
    p_comments
  );

  if p_action = 'approve' then
    select employee_profile_change_requests.payload
    into v_payload
    from public.employee_profile_change_requests
    where employee_profile_change_requests.employee_id = p_employee_id
      and employee_profile_change_requests.status in (
        'pending',
        'changes_requested'
      )
    order by employee_profile_change_requests.submitted_at desc
    limit 1
    for update;

    if v_payload is not null then
      insert into public.employee_payroll_details (
        employee_id,
        bank_account_number,
        bank_ifsc,
        bank_name,
        pan_number,
        aadhaar_number,
        uan_number,
        pf_number,
        date_of_birth,
        gender,
        earlier_epf_member,
        earlier_eps_member,
        previous_epf_account_number,
        father_spouse_name,
        marital_status,
        pf_declaration_agreed,
        personal_email,
        emergency_contact_name,
        emergency_contact_phone,
        address,
        updated_at
      )
      values (
        p_employee_id,
        v_payload ->> 'bank_account_number',
        v_payload ->> 'bank_ifsc',
        v_payload ->> 'bank_name',
        v_payload ->> 'pan_number',
        v_payload ->> 'aadhaar_number',
        nullif(v_payload ->> 'uan_number', ''),
        nullif(v_payload ->> 'pf_number', ''),
        nullif(v_payload ->> 'date_of_birth', '')::date,
        nullif(v_payload ->> 'gender', ''),
        nullif(v_payload ->> 'earlier_epf_member', ''),
        nullif(v_payload ->> 'earlier_eps_member', ''),
        nullif(v_payload ->> 'previous_epf_account_number', ''),
        nullif(v_payload ->> 'father_spouse_name', ''),
        nullif(v_payload ->> 'marital_status', ''),
        coalesce((v_payload ->> 'pf_declaration_agreed')::boolean, false),
        v_payload ->> 'personal_email',
        v_payload ->> 'emergency_contact_name',
        v_payload ->> 'emergency_contact_phone',
        v_payload ->> 'address',
        now()
      )
      on conflict (employee_id)
      do update set
        bank_account_number = excluded.bank_account_number,
        bank_ifsc = excluded.bank_ifsc,
        bank_name = excluded.bank_name,
        pan_number = excluded.pan_number,
        aadhaar_number = excluded.aadhaar_number,
        uan_number = excluded.uan_number,
        pf_number = excluded.pf_number,
        date_of_birth = excluded.date_of_birth,
        gender = excluded.gender,
        earlier_epf_member = excluded.earlier_epf_member,
        earlier_eps_member = excluded.earlier_eps_member,
        previous_epf_account_number =
          excluded.previous_epf_account_number,
        father_spouse_name = excluded.father_spouse_name,
        marital_status = excluded.marital_status,
        pf_declaration_agreed = excluded.pf_declaration_agreed,
        personal_email = excluded.personal_email,
        emergency_contact_name = excluded.emergency_contact_name,
        emergency_contact_phone = excluded.emergency_contact_phone,
        address = excluded.address,
        updated_at = now();

      update public.profiles
      set
        phone = v_payload ->> 'phone',
        updated_at = now()
      where profiles.id = p_employee_id;

      update public.employee_profile_change_requests
      set
        status = 'approved',
        reviewed_by = v_actor_id,
        reviewed_at = now(),
        review_comments = nullif(trim(p_comments), ''),
        updated_at = now()
      where employee_profile_change_requests.employee_id = p_employee_id
        and employee_profile_change_requests.status in (
          'pending',
          'changes_requested'
        );
    end if;

    update public.employee_documents as current_document
    set
      is_current = false,
      replaced_at = now()
    where current_document.employee_id = p_employee_id
      and current_document.is_current = true
      and exists (
        select 1
        from public.employee_documents as pending_document
        where pending_document.employee_id = p_employee_id
          and pending_document.document_type = current_document.document_type
          and pending_document.review_status = 'pending'
          and pending_document.is_current = false
      );

    update public.employee_documents
    set
      is_current = true,
      review_status = 'approved',
      replaced_at = null
    where employee_documents.employee_id = p_employee_id
      and employee_documents.is_current = false
      and employee_documents.review_status = 'pending';

    update public.employee_assets as replaced_asset
    set
      review_status = 'replaced',
      updated_at = now()
    where replaced_asset.employee_id = p_employee_id
      and replaced_asset.review_status = 'approved'
      and exists (
        select 1
        from public.employee_assets as pending_asset
        where pending_asset.employee_id = p_employee_id
          and pending_asset.review_status = 'pending'
          and pending_asset.supersedes_asset_id = replaced_asset.id
      );

    update public.employee_assets
    set
      review_status = 'approved',
      updated_by = v_actor_id,
      updated_at = now()
    where employee_assets.employee_id = p_employee_id
      and employee_assets.review_status = 'pending';
  elsif p_action = 'request_changes' then
    update public.employee_profile_change_requests
    set
      status = 'changes_requested',
      reviewed_by = v_actor_id,
      reviewed_at = now(),
      review_comments = trim(p_comments),
      updated_at = now()
    where employee_profile_change_requests.employee_id = p_employee_id
      and employee_profile_change_requests.status = 'pending';

    update public.employee_documents
    set review_status = 'changes_requested'
    where employee_documents.employee_id = p_employee_id
      and employee_documents.review_status = 'pending';

    update public.employee_assets
    set
      review_status = 'changes_requested',
      updated_at = now()
    where employee_assets.employee_id = p_employee_id
      and employee_assets.review_status = 'pending';
  end if;

  select *
  into v_profile
  from public.profiles
  where profiles.id = p_employee_id;

  return to_jsonb(v_profile);
end;
$function$;

revoke all on function public.review_employee_onboarding(uuid, text, text)
from public;

grant execute on function public.review_employee_onboarding(uuid, text, text)
to authenticated;
