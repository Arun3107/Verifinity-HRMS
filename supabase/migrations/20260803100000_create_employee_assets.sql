create table if not exists public.employee_assets (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.profiles(id),
  asset_type text not null,
  make text not null,
  serial_number text not null,
  issued_date date not null,
  asset_condition text not null check (
    asset_condition in ('new', 'used')
  ),
  created_by uuid not null references public.profiles(id),
  updated_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (char_length(trim(asset_type)) between 1 and 80),
  check (char_length(trim(make)) between 1 and 120),
  check (char_length(trim(serial_number)) between 1 and 120),
  check (issued_date <= current_date)
);

create unique index if not exists employee_assets_serial_number_idx
on public.employee_assets(lower(trim(serial_number)));

create index if not exists employee_assets_employee_issued_idx
on public.employee_assets(employee_id, issued_date desc);

create or replace function public.asset_actor_profile_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $function$
  select profiles.id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;
$function$;

revoke all on function public.asset_actor_profile_id() from public;
grant execute on function public.asset_actor_profile_id() to authenticated;

alter table public.employee_assets enable row level security;

drop policy if exists employee_assets_select
on public.employee_assets;

create policy employee_assets_select
on public.employee_assets
for select
to authenticated
using (
  employee_id = public.asset_actor_profile_id()
  or public.current_user_role() in ('admin', 'hr')
);

revoke all privileges on table public.employee_assets from anon;
revoke insert, update, delete on table public.employee_assets
from authenticated;
grant select on table public.employee_assets to authenticated;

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
  v_clean_asset_type text;
  v_clean_make text;
  v_clean_serial_number text;
  v_asset public.employee_assets%rowtype;
  v_old_value jsonb;
begin
  select profiles.id
  into v_actor_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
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

  if char_length(v_clean_asset_type) > 80 then
    raise exception 'Asset type must be 80 characters or less.';
  end if;

  if char_length(v_clean_make) > 120 then
    raise exception 'Asset make must be 120 characters or less.';
  end if;

  if char_length(v_clean_serial_number) > 120 then
    raise exception 'Serial number must be 120 characters or less.';
  end if;

  if p_issued_date > current_date then
    raise exception 'Date issued cannot be in the future.';
  end if;

  if lower(trim(p_asset_condition)) not in ('new', 'used') then
    raise exception 'Asset condition must be New or Used.';
  end if;

  if exists (
    select 1
    from public.employee_assets
    where lower(trim(employee_assets.serial_number)) =
      lower(v_clean_serial_number)
      and employee_assets.id is distinct from p_asset_id
  ) then
    raise exception 'An asset with this serial number already exists.';
  end if;

  if p_asset_id is null then
    insert into public.employee_assets (
      employee_id,
      asset_type,
      make,
      serial_number,
      issued_date,
      asset_condition,
      created_by,
      updated_by
    )
    values (
      v_actor_id,
      v_clean_asset_type,
      v_clean_make,
      v_clean_serial_number,
      p_issued_date,
      lower(trim(p_asset_condition)),
      v_actor_id,
      v_actor_id
    )
    returning * into v_asset;

    insert into public.audit_logs (
      actor_id,
      action,
      entity_type,
      entity_id,
      new_value
    )
    values (
      v_actor_id,
      'employee_asset_created',
      'employee_asset',
      v_asset.id,
      to_jsonb(v_asset)
    );
  else
    select to_jsonb(employee_assets)
    into v_old_value
    from public.employee_assets
    where employee_assets.id = p_asset_id
      and employee_assets.employee_id = v_actor_id
    for update;

    if not found then
      raise exception 'Asset was not found or cannot be edited.';
    end if;

    update public.employee_assets
    set
      asset_type = v_clean_asset_type,
      make = v_clean_make,
      serial_number = v_clean_serial_number,
      issued_date = p_issued_date,
      asset_condition = lower(trim(p_asset_condition)),
      updated_by = v_actor_id,
      updated_at = now()
    where employee_assets.id = p_asset_id
    returning * into v_asset;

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
      'employee_asset_updated',
      'employee_asset',
      v_asset.id,
      v_old_value,
      to_jsonb(v_asset)
    );
  end if;

  return to_jsonb(v_asset);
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
