do $block$
begin
  update public.profiles
  set
    full_name = 'Arun Shukla',
    role = 'payroll',
    designation = 'Payroll User',
    employment_status = 'active',
    onboarding_status = 'approved',
    is_active = true,
    updated_at = now()
  where lower(trim(profiles.verifinity_email)) = 'shukla354@gmail.com';

  if not found then
    insert into public.profiles (
      id,
      full_name,
      verifinity_email,
      role,
      designation,
      employment_status,
      onboarding_status,
      is_active
    )
    values (
      gen_random_uuid(),
      'Arun Shukla',
      'shukla354@gmail.com',
      'payroll',
      'Payroll User',
      'active',
      'approved',
      true
    );
  end if;
end;
$block$;
