-- Test databases only (local or staging), never production.
-- Creates the login onboard@dev.test with the seed test password, for testing onboarding
-- end to end with a fresh employee: create an employee with this email in Create Employee first (or after);
-- the first sign-in links the login to that profile by email (link_profile_by_email).
do $$
declare
  v_id uuid := '00000000-0000-0000-0000-0000000000a7';
begin
  insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
    created_at, updated_at, confirmation_token, recovery_token,
    email_change, email_change_token_new
  )
  values (
    '00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
    'onboard@dev.test', extensions.crypt('devpassword', extensions.gen_salt('bf')),
    now(), '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', 'Onboard Test'),
    now(), now(), '', '', '', ''
  )
  on conflict (id) do nothing;

  insert into auth.identities (id, user_id, provider_id, identity_data, provider, created_at, updated_at, last_sign_in_at)
  values (
    gen_random_uuid(), v_id, v_id::text,
    jsonb_build_object('sub', v_id::text, 'email', 'onboard@dev.test', 'email_verified', true),
    'email', now(), now(), now()
  )
  on conflict do nothing;
end;
$$;
