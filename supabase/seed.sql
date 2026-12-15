-- Local development seed. Applied by `supabase db reset` against the LOCAL database only.
-- Contains no production personal data. Test users sign in with email + password
-- through the dev-only login on the sign-in page (shown only when VITE_ENABLE_DEV_LOGIN=true).
-- All test users share the password: devpassword

-- Storage bucket used for employee documents and offer letters.
insert into storage.buckets (id, name, public)
values ('employee-documents', 'employee-documents', false)
on conflict (id) do nothing;

-- Leave policy (same values as production). Leave types must exist first:
-- a trigger on leave_settings recalculates balances and needs the paid_leave type.
insert into public.leave_types (id, code, name, is_paid, deducts_balance, is_active)
values
  ('f4c3b155-e423-4e80-a843-e36f263b5fa1', 'paid_leave', 'Paid Leave', true, true, true),
  ('df57b688-6601-4681-a167-10336e8ecf68', 'lwp', 'Leave Without Pay', false, false, true)
on conflict (id) do nothing;

insert into public.leave_settings (id, paid_leave_per_year, monthly_credit, hr_approval_required, carry_forward_enabled, max_carry_forward)
values ('1740caa1-87df-4540-bcec-b194c52e1de7', 18.00, 1.50, false, true, 12.00)
on conflict (id) do nothing;

-- Generic sample departments (production uses client names here).
insert into public.departments (id, name, is_active)
values
  ('00000000-0000-0000-0000-00000000d001', 'Management', true),
  ('00000000-0000-0000-0000-00000000d002', 'Client A', true),
  ('00000000-0000-0000-0000-00000000d003', 'Client B', true)
on conflict (id) do nothing;

-- Test logins: one per role.
do $seed$
declare
  v_user record;
begin
  for v_user in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin@dev.test',    'Dev Admin',    'admin',    null::uuid),
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'hr@dev.test',       'Dev HR',       'hr',       null::uuid),
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'manager@dev.test',  'Dev Manager',  'manager',  null::uuid),
      ('00000000-0000-0000-0000-0000000000a4'::uuid, 'employee@dev.test', 'Dev Employee', 'employee', '00000000-0000-0000-0000-0000000000b3'::uuid),
      ('00000000-0000-0000-0000-0000000000a5'::uuid, 'payroll@dev.test',  'Dev Payroll',  'payroll',  null::uuid)
    ) as t(auth_id, email, full_name, role, manager_profile_id)
  loop
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
      created_at, updated_at, confirmation_token, recovery_token,
      email_change, email_change_token_new
    )
    values (
      '00000000-0000-0000-0000-000000000000', v_user.auth_id, 'authenticated', 'authenticated',
      v_user.email, extensions.crypt('devpassword', extensions.gen_salt('bf')),
      now(), '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', v_user.full_name),
      now(), now(), '', '', '', ''
    )
    on conflict (id) do nothing;

    insert into auth.identities (id, user_id, provider_id, identity_data, provider, created_at, updated_at, last_sign_in_at)
    values (
      gen_random_uuid(), v_user.auth_id, v_user.auth_id::text,
      jsonb_build_object('sub', v_user.auth_id::text, 'email', v_user.email, 'email_verified', true),
      'email', now(), now(), now()
    )
    on conflict do nothing;
  end loop;
end;
$seed$;

-- Profiles linked to the test logins. Profile ids end in b1..b5; the employee reports to the manager.
insert into public.profiles (
  id, auth_user_id, employee_code, full_name, verifinity_email, department_id, designation,
  manager_id, date_of_joining, employment_status, role, onboarding_status, is_active
)
values
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'DEV001', 'Dev Admin',    'admin@dev.test',    '00000000-0000-0000-0000-00000000d001', 'Administrator', null, '2026-01-01', 'active', 'admin',    'approved', true),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000a2', 'DEV002', 'Dev HR',       'hr@dev.test',       '00000000-0000-0000-0000-00000000d001', 'HR',            null, '2026-01-01', 'active', 'hr',       'approved', true),
  ('00000000-0000-0000-0000-0000000000b3', '00000000-0000-0000-0000-0000000000a3', 'DEV003', 'Dev Manager',  'manager@dev.test',  '00000000-0000-0000-0000-00000000d002', 'Team Lead',     null, '2026-01-01', 'active', 'manager',  'approved', true),
  ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000a4', 'DEV004', 'Dev Employee', 'employee@dev.test', '00000000-0000-0000-0000-00000000d002', 'Engineer',      '00000000-0000-0000-0000-0000000000b3', '2026-01-01', 'active', 'employee', 'approved', true),
  ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000000a5', 'DEV005', 'Dev Payroll',  'payroll@dev.test',  '00000000-0000-0000-0000-00000000d001', 'Payroll',       null, '2026-01-01', 'active', 'payroll',  'approved', true)
on conflict (id) do nothing;
