-- Baseline: full public schema dumped from production (hmmutoblpnfzpmybncrz) on 2026-12-15.
-- Production was built by hand in the SQL editor, so this dump is the source of truth.
-- Older migrations are kept for history in supabase/migrations_legacy/ and are not applied.




SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";






COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "public"."admin_create_department"("p_name" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_role text;
  v_clean_name text;
  v_department public.departments%rowtype;
begin
  select profiles.role
  into v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  v_clean_name := nullif(trim(p_name), '');

  if v_clean_name is null then
    raise exception 'Department name is required.';
  end if;

  if char_length(v_clean_name) > 80 then
    raise exception 'Department name must be 80 characters or less.';
  end if;

  if exists (
    select 1
    from public.departments
    where lower(trim(departments.name)) = lower(v_clean_name)
  ) then
    raise exception 'A department with this name already exists.';
  end if;

  insert into public.departments (name, is_active)
  values (v_clean_name, true)
  returning * into v_department;

  return to_jsonb(v_department);
end;
$$;


ALTER FUNCTION "public"."admin_create_department"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_role text;
  v_clean_name text;
  v_department public.departments%rowtype;
begin
  select profiles.role
  into v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  v_clean_name := nullif(trim(p_name), '');

  if v_clean_name is null then
    raise exception 'Department name is required.';
  end if;

  if char_length(v_clean_name) > 80 then
    raise exception 'Department name must be 80 characters or less.';
  end if;

  if exists (
    select 1
    from public.departments
    where lower(trim(departments.name)) = lower(v_clean_name)
      and departments.id <> p_department_id
  ) then
    raise exception 'A department with this name already exists.';
  end if;

  update public.departments
  set
    name = v_clean_name,
    is_active = coalesce(p_is_active, false)
  where departments.id = p_department_id
  returning * into v_department;

  if not found then
    raise exception 'Department was not found.';
  end if;

  return to_jsonb(v_department);
end;
$$;


ALTER FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."asset_actor_profile_id"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select profiles.id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;
$$;


ALTER FUNCTION "public"."asset_actor_profile_id"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean DEFAULT false, "p_half_day_date" "date" DEFAULT NULL::"date") RETURNS numeric
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_date date;
  v_days numeric := 0;
  v_has_approved_schedule boolean;
  v_is_working_day boolean;
  v_half_day_is_working boolean := false;
begin
  if p_employee_id is null
    or p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
  then
    raise exception 'A valid employee and leave date range are required.';
  end if;

  if public.leave_year_for_date(p_start_date)
    <> public.leave_year_for_date(p_end_date)
  then
    raise exception 'Leave cannot span March 31. Submit separate requests for each leave year.';
  end if;

  for v_date in
    select generate_series(
      p_start_date,
      p_end_date,
      interval '1 day'
    )::date
  loop
    select exists (
      select 1
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = p_employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <= v_date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >= v_date
        )
    )
    into v_has_approved_schedule;

    if v_has_approved_schedule then
      select coalesce(employee_schedule_days.is_working_day, false)
      into v_is_working_day
      from public.employee_schedule_versions
      join public.employee_schedule_days
        on employee_schedule_days.schedule_version_id =
          employee_schedule_versions.id
      where employee_schedule_versions.employee_id = p_employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <= v_date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >= v_date
        )
        and employee_schedule_days.iso_weekday =
          extract(isodow from v_date)::integer
      order by employee_schedule_versions.effective_from desc
      limit 1;
    else
      v_is_working_day := extract(isodow from v_date) < 6;
    end if;

    v_is_working_day := coalesce(v_is_working_day, false)
      and not exists (
        select 1
        from public.holiday_calendar
        where holiday_calendar.holiday_date = v_date
          and holiday_calendar.is_active = true
      );

    if v_is_working_day then
      v_days := v_days + 1;

      if coalesce(p_is_half_day, false)
        and p_half_day_date = v_date
      then
        v_half_day_is_working := true;
      end if;
    end if;
  end loop;

  if coalesce(p_is_half_day, false) then
    if p_half_day_date is null
      or p_half_day_date < p_start_date
      or p_half_day_date > p_end_date
      or not v_half_day_is_working
    then
      raise exception 'Half-day date must be a scheduled working day within the leave period.';
    end if;

    v_days := greatest(v_days - 0.5, 0);
  end if;

  if v_days <= 0 then
    raise exception 'Selected dates do not contain a scheduled working day.';
  end if;

  return v_days;
end;
$$;


ALTER FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean DEFAULT false, "p_half_day_date" "date" DEFAULT NULL::"date") RETURNS numeric
    LANGUAGE "plpgsql" STABLE
    AS $$

declare

  total_days numeric(6,2);

begin

  select count(*)::numeric

  into total_days

  from generate_series(p_start_date, p_end_date, interval '1 day') d

  where extract(isodow from d) not in (6, 7)

    and not exists (

      select 1

      from public.holiday_calendar h

      where h.holiday_date = d::date

        and h.is_active = true

    );

  if p_is_half_day = true then

    if p_half_day_date is null then

      total_days := greatest(total_days - 0.5, 0);

    elsif p_half_day_date between p_start_date and p_end_date

      and extract(isodow from p_half_day_date) not in (6, 7)

      and not exists (

        select 1

        from public.holiday_calendar h

        where h.holiday_date = p_half_day_date

          and h.is_active = true

      )

    then

      total_days := greatest(total_days - 0.5, 0);

    end if;

  end if;

  return total_days;

end;

$$;


ALTER FUNCTION "public"."calculate_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean DEFAULT false, "p_half_day_date" "date" DEFAULT NULL::"date") RETURNS numeric
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_days numeric;
begin
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid leave date range is required.';
  end if;

  if public.leave_year_for_date(p_start_date)
    <> public.leave_year_for_date(p_end_date)
  then
    raise exception 'Leave cannot span March 31. Submit separate requests for each leave year.';
  end if;

  select count(*)::numeric
  into v_days
  from generate_series(p_start_date, p_end_date, interval '1 day') as dates(day)
  where extract(isodow from dates.day) < 6
    and not exists (
      select 1
      from public.holiday_calendar
      where holiday_calendar.holiday_date = dates.day::date
        and holiday_calendar.is_active = true
    );

  if coalesce(p_is_half_day, false) then
    if p_half_day_date is null
      or p_half_day_date < p_start_date
      or p_half_day_date > p_end_date
      or extract(isodow from p_half_day_date) >= 6
      or exists (
        select 1
        from public.holiday_calendar
        where holiday_calendar.holiday_date = p_half_day_date
          and holiday_calendar.is_active = true
      )
    then
      raise exception 'Half-day date must be a working day within the leave period.';
    end if;

    v_days := greatest(v_days - 0.5, 0);
  end if;

  if v_days <= 0 then
    raise exception 'Selected dates do not contain a working leave day.';
  end if;

  return v_days;
end;
$$;


ALTER FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
      and (
        profiles.id::text = split_part(p_object_name, '/', 1)
        or profiles.role in ('admin', 'hr', 'payroll')
      )
  );
$$;


ALTER FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."can_review_employee_profiles"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
      and profiles.role in ('admin', 'hr', 'payroll')
  );
$$;


ALTER FUNCTION "public"."can_review_employee_profiles"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_employee_id uuid;
  v_request public.leave_requests%rowtype;
begin
  select profiles.id
  into v_employee_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
  limit 1;

  update public.leave_requests
  set status = 'cancelled', updated_at = now()
  where leave_requests.id = p_request_id
    and leave_requests.employee_id = v_employee_id
    and leave_requests.status = 'pending_manager'
  returning * into v_request;

  if not found then
    raise exception 'Only your pending leave request can be cancelled.';
  end if;

  return to_jsonb(v_request);
end;
$$;


ALTER FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_code" "text",
    "full_name" "text" NOT NULL,
    "verifinity_email" "text" NOT NULL,
    "phone" "text",
    "department_id" "uuid",
    "designation" "text",
    "manager_id" "uuid",
    "date_of_joining" "date",
    "employment_status" "text" DEFAULT 'active'::"text" NOT NULL,
    "role" "text" DEFAULT 'employee'::"text" NOT NULL,
    "onboarding_status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "auth_user_id" "uuid",
    "onboarding_submitted_at" timestamp with time zone,
    "onboarding_reviewed_at" timestamp with time zone,
    "onboarding_reviewed_by" "uuid",
    "onboarding_review_comments" "text",
    "last_working_date" "date",
    CONSTRAINT "profiles_last_working_date_check" CHECK ((("last_working_date" IS NULL) OR ("date_of_joining" IS NULL) OR ("last_working_date" >= "date_of_joining"))),
    CONSTRAINT "profiles_onboarding_status_check" CHECK (("onboarding_status" = ANY (ARRAY['pending'::"text", 'invited'::"text", 'submitted'::"text", 'changes_requested'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_employee_profile"("p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") RETURNS "public"."profiles"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  new_profile public.profiles;
begin
  if not exists (
    select 1
    from public.profiles
    where auth_user_id = auth.uid()
      and lower(role) in ('admin', 'hr')
      and is_active = true
  ) then
    raise exception 'Only HR/Admin can create employees';
  end if;

  insert into public.profiles (
    full_name,
    verifinity_email,
    auth_user_id,
    department_id,
    designation,
    manager_id,
    date_of_joining,
    employment_status,
    role,
    onboarding_status,
    is_active
  )
  values (
    p_full_name,
    lower(trim(p_verifinity_email)),
    null,
    p_department_id,
    p_designation,
    p_manager_id,
    p_date_of_joining,
    p_employment_status,
    p_role,
    'invited',
    true
  )
  returning * into new_profile;

  return new_profile;
end;
$$;


ALTER FUNCTION "public"."create_employee_profile"("p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_employee_profile"("p_employee_code" "text", "p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") RETURNS "public"."profiles"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
DECLARE
    new_profile public.profiles;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM public.profiles
        WHERE auth_user_id = auth.uid()
          AND lower(role) IN ('admin', 'hr')
          AND is_active = true
    ) THEN
        RAISE EXCEPTION 'Only HR/Admin can create employees';
    END IF;

    INSERT INTO public.profiles (
        employee_code,
        full_name,
        verifinity_email,
        auth_user_id,
        department_id,
        designation,
        manager_id,
        date_of_joining,
        employment_status,
        role,
        onboarding_status,
        is_active
    )
    VALUES (
        NULLIF(trim(p_employee_code), ''),
        p_full_name,
        lower(trim(p_verifinity_email)),
        NULL,
        p_department_id,
        p_designation,
        p_manager_id,
        p_date_of_joining,
        p_employment_status,
        p_role,
        'invited',
        true
    )
    RETURNING * INTO new_profile;

    RETURN new_profile;
END;
$$;


ALTER FUNCTION "public"."create_employee_profile"("p_employee_code" "text", "p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean DEFAULT true, "p_approve_immediately" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_target_employee_id uuid;
  v_date_of_joining date;
  v_status text;
  v_day_count integer;
  v_distinct_day_count integer;
  v_schedule public.employee_schedule_versions%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  v_target_employee_id := coalesce(p_employee_id, v_actor_id);

  if v_target_employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'Only Admin or HR can create a schedule for another employee.';
  end if;

  select profiles.date_of_joining
  into v_date_of_joining
  from public.profiles
  where profiles.id = v_target_employee_id
    and profiles.is_active = true;

  if not found then
    raise exception 'An active employee must be selected.';
  end if;

  if p_effective_from is null then
    raise exception 'An effective-from date is required.';
  end if;

  if v_date_of_joining is not null and p_effective_from < v_date_of_joining then
    raise exception 'A schedule cannot start before the employee joining date.';
  end if;

  if nullif(trim(p_working_timezone), '') is null
    or not exists (
      select 1
      from pg_timezone_names
      where pg_timezone_names.name = trim(p_working_timezone)
    )
  then
    raise exception 'Select a valid working timezone.';
  end if;

  if jsonb_typeof(p_days) <> 'array' then
    raise exception 'A seven-day weekly schedule is required.';
  end if;

  select count(*), count(distinct schedule_day.iso_weekday)
  into v_day_count, v_distinct_day_count
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  );

  if v_day_count <> 7 or v_distinct_day_count <> 7 then
    raise exception 'Provide one schedule row for every day from Monday to Sunday.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_days) as schedule_day(
      iso_weekday integer,
      is_working_day boolean,
      login_time time,
      logout_time time
    )
    where schedule_day.iso_weekday not between 1 and 7
      or schedule_day.is_working_day is null
      or (
        schedule_day.is_working_day = true
        and (
          schedule_day.login_time is null
          or schedule_day.logout_time is null
        )
      )
      or (
        schedule_day.is_working_day = false
        and (
          schedule_day.login_time is not null
          or schedule_day.logout_time is not null
        )
      )
  ) then
    raise exception 'Each working day requires login and logout times.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_target_employee_id::text || ':schedule', 0)
  );

  if exists (
    select 1
    from public.employee_schedule_versions
    where employee_schedule_versions.employee_id = v_target_employee_id
      and employee_schedule_versions.effective_from = p_effective_from
      and employee_schedule_versions.status <> 'rejected'
  ) then
    raise exception 'A schedule already exists for this effective-from date.';
  end if;

  v_status := case
    when v_target_employee_id = v_actor_id then 'approved'
    when coalesce(p_approve_immediately, false) then 'approved'
    when coalesce(p_submit, true) then 'submitted'
    else 'draft'
  end;

  insert into public.employee_schedule_versions (
    employee_id,
    working_timezone,
    effective_from,
    status,
    change_reason,
    submitted_by,
    submitted_at,
    reviewed_by,
    reviewed_at,
    created_by
  )
  values (
    v_target_employee_id,
    trim(p_working_timezone),
    p_effective_from,
    v_status,
    nullif(trim(p_change_reason), ''),
    case when v_status in ('submitted', 'approved') then v_actor_id end,
    case when v_status in ('submitted', 'approved') then now() end,
    case when v_status = 'approved' then v_actor_id end,
    case when v_status = 'approved' then now() end,
    v_actor_id
  )
  returning * into v_schedule;

  insert into public.employee_schedule_days (
    schedule_version_id,
    iso_weekday,
    is_working_day,
    login_time,
    logout_time
  )
  select
    v_schedule.id,
    schedule_day.iso_weekday,
    schedule_day.is_working_day,
    schedule_day.login_time,
    schedule_day.logout_time
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  )
  order by schedule_day.iso_weekday;

  if v_status = 'approved' then
    with approved_versions as (
      select
        employee_schedule_versions.id,
        lead(employee_schedule_versions.effective_from) over (
          partition by employee_schedule_versions.employee_id
          order by employee_schedule_versions.effective_from
        ) as next_effective_from
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = v_target_employee_id
        and employee_schedule_versions.status = 'approved'
    )
    update public.employee_schedule_versions
    set
      effective_to = approved_versions.next_effective_from - 1,
      updated_at = now()
    from approved_versions
    where employee_schedule_versions.id = approved_versions.id
      and employee_schedule_versions.effective_to is distinct from
        approved_versions.next_effective_from - 1;
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    case
      when v_status = 'approved' then 'schedule_created_and_approved'
      when v_status = 'submitted' then 'schedule_submitted'
      else 'schedule_draft_created'
    end,
    'employee_schedule_version',
    v_schedule.id,
    to_jsonb(v_schedule)
  );

  return jsonb_build_object(
    'schedule', to_jsonb(v_schedule),
    'days', (
      select coalesce(jsonb_agg(to_jsonb(employee_schedule_days)
        order by employee_schedule_days.iso_weekday), '[]'::jsonb)
      from public.employee_schedule_days
      where employee_schedule_days.schedule_version_id = v_schedule.id
    )
  );
end;
$$;


ALTER FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_employee_schedule_version_admin_internal"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean DEFAULT true, "p_approve_immediately" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_target_employee_id uuid;
  v_date_of_joining date;
  v_status text;
  v_day_count integer;
  v_distinct_day_count integer;
  v_schedule public.employee_schedule_versions%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  v_target_employee_id := coalesce(p_employee_id, v_actor_id);

  if v_target_employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'Only Admin or HR can create a schedule for another employee.';
  end if;

  if coalesce(p_approve_immediately, false)
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'Only Admin or HR can approve a schedule immediately.';
  end if;

  select profiles.date_of_joining
  into v_date_of_joining
  from public.profiles
  where profiles.id = v_target_employee_id
    and profiles.is_active = true;

  if not found then
    raise exception 'An active employee must be selected.';
  end if;

  if p_effective_from is null then
    raise exception 'An effective-from date is required.';
  end if;

  if v_date_of_joining is not null and p_effective_from < v_date_of_joining then
    raise exception 'A schedule cannot start before the employee joining date.';
  end if;

  if nullif(trim(p_working_timezone), '') is null
    or not exists (
      select 1
      from pg_timezone_names
      where pg_timezone_names.name = trim(p_working_timezone)
    )
  then
    raise exception 'Select a valid working timezone.';
  end if;

  if jsonb_typeof(p_days) <> 'array' then
    raise exception 'A seven-day weekly schedule is required.';
  end if;

  select count(*), count(distinct schedule_day.iso_weekday)
  into v_day_count, v_distinct_day_count
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  );

  if v_day_count <> 7 or v_distinct_day_count <> 7 then
    raise exception 'Provide one schedule row for every day from Monday to Sunday.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_days) as schedule_day(
      iso_weekday integer,
      is_working_day boolean,
      login_time time,
      logout_time time
    )
    where schedule_day.iso_weekday not between 1 and 7
      or schedule_day.is_working_day is null
      or (
        schedule_day.is_working_day = true
        and (
          schedule_day.login_time is null
          or schedule_day.logout_time is null
        )
      )
      or (
        schedule_day.is_working_day = false
        and (
          schedule_day.login_time is not null
          or schedule_day.logout_time is not null
        )
      )
  ) then
    raise exception 'Each working day requires login and logout times.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_target_employee_id::text || ':schedule', 0)
  );

  if exists (
    select 1
    from public.employee_schedule_versions
    where employee_schedule_versions.employee_id = v_target_employee_id
      and employee_schedule_versions.effective_from = p_effective_from
      and employee_schedule_versions.status <> 'rejected'
  ) then
    raise exception 'A schedule already exists for this effective-from date.';
  end if;

  v_status := case
    when coalesce(p_approve_immediately, false) then 'approved'
    when coalesce(p_submit, true) then 'submitted'
    else 'draft'
  end;

  insert into public.employee_schedule_versions (
    employee_id,
    working_timezone,
    effective_from,
    status,
    change_reason,
    submitted_by,
    submitted_at,
    reviewed_by,
    reviewed_at,
    created_by
  )
  values (
    v_target_employee_id,
    trim(p_working_timezone),
    p_effective_from,
    v_status,
    nullif(trim(p_change_reason), ''),
    case when v_status in ('submitted', 'approved') then v_actor_id end,
    case when v_status in ('submitted', 'approved') then now() end,
    case when v_status = 'approved' then v_actor_id end,
    case when v_status = 'approved' then now() end,
    v_actor_id
  )
  returning * into v_schedule;

  insert into public.employee_schedule_days (
    schedule_version_id,
    iso_weekday,
    is_working_day,
    login_time,
    logout_time
  )
  select
    v_schedule.id,
    schedule_day.iso_weekday,
    schedule_day.is_working_day,
    schedule_day.login_time,
    schedule_day.logout_time
  from jsonb_to_recordset(p_days) as schedule_day(
    iso_weekday integer,
    is_working_day boolean,
    login_time time,
    logout_time time
  )
  order by schedule_day.iso_weekday;

  if v_status = 'approved' then
    with approved_versions as (
      select
        employee_schedule_versions.id,
        lead(employee_schedule_versions.effective_from) over (
          partition by employee_schedule_versions.employee_id
          order by employee_schedule_versions.effective_from
        ) as next_effective_from
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = v_target_employee_id
        and employee_schedule_versions.status = 'approved'
    )
    update public.employee_schedule_versions
    set
      effective_to = approved_versions.next_effective_from - 1,
      updated_at = now()
    from approved_versions
    where employee_schedule_versions.id = approved_versions.id
      and employee_schedule_versions.effective_to is distinct from
        approved_versions.next_effective_from - 1;
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    case
      when v_status = 'approved' then 'schedule_created_and_approved'
      when v_status = 'submitted' then 'schedule_submitted'
      else 'schedule_draft_created'
    end,
    'employee_schedule_version',
    v_schedule.id,
    to_jsonb(v_schedule)
  );

  return jsonb_build_object(
    'schedule', to_jsonb(v_schedule),
    'days', (
      select coalesce(jsonb_agg(to_jsonb(employee_schedule_days)
        order by employee_schedule_days.iso_weekday), '[]'::jsonb)
      from public.employee_schedule_days
      where employee_schedule_days.schedule_version_id = v_schedule.id
    )
  );
end;
$$;


ALTER FUNCTION "public"."create_employee_schedule_version_admin_internal"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."current_user_is_hr_admin"() RETURNS boolean
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1
    from public.profiles
    where auth_user_id = auth.uid()
      and lower(role) in ('admin', 'hr')
      and is_active = true
  );
$$;


ALTER FUNCTION "public"."current_user_is_hr_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."current_user_role"() RETURNS "text"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select role
  from public.profiles
  where id = auth.uid()
$$;


ALTER FUNCTION "public"."current_user_role"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_leave_request_date_rules"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(new.is_half_day, false) then
    new.half_day_date := new.start_date;
  else
    new.half_day_date := null;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."enforce_leave_request_date_rules"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_actor_role text;
  v_employee record;
  v_generated integer := 0;
begin
  if p_week_start is null or extract(isodow from p_week_start) <> 1 then
    raise exception 'A Monday week-start date is required.';
  end if;

  if v_auth_role not in ('', 'service_role') then
    select profiles.role
    into v_actor_role
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
    limit 1;

    if v_actor_role not in ('admin', 'hr') then
      raise exception 'Admin or HR access is required.';
    end if;
  end if;

  for v_employee in
    select profiles.id
    from public.profiles
    where profiles.is_active = true
      and (
        profiles.date_of_joining is null
        or profiles.date_of_joining <= p_week_start + 6
      )
      and (
        profiles.last_working_date is null
        or profiles.last_working_date >= p_week_start
      )
  loop
    perform public.generate_timesheet_week(v_employee.id, p_week_start);
    v_generated := v_generated + 1;
  end loop;

  return jsonb_build_object('generated_weeks', v_generated);
end;
$$;


ALTER FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_current_and_next_timesheets"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_actor_role text;
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
  v_current_result jsonb;
  v_next_result jsonb;
begin
  if v_auth_role not in ('', 'service_role') then
    select profiles.role
    into v_actor_role
    from public.profiles
    where profiles.auth_user_id = auth.uid()
      and profiles.is_active = true
    limit 1;

    if v_actor_role not in ('admin', 'hr') then
      raise exception 'Admin or HR access is required.';
    end if;
  end if;

  v_current_result :=
    public.generate_all_timesheet_weeks(v_current_week);
  v_next_result :=
    public.generate_all_timesheet_weeks(v_current_week + 7);

  return jsonb_build_object(
    'current_week', v_current_result,
    'next_week', v_next_result
  );
end;
$$;


ALTER FUNCTION "public"."generate_current_and_next_timesheets"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_existing_status text;
  v_week public.timesheet_weeks%rowtype;
begin
  select timesheet_weeks.status
  into v_existing_status
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  if v_existing_status = 'approved' then
    update public.timesheet_weeks
    set status = 'draft'
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  perform public.generate_timesheet_week_without_auto_approval(
    p_employee_id,
    p_week_start
  );

  select *
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.employee_id = p_employee_id
    and timesheet_weeks.week_start = p_week_start
  for update;

  update public.timesheet_entries
  set
    actual_login_at = null,
    actual_logout_at = null,
    day_status = 'upcoming',
    updated_at = now()
  where timesheet_entries.week_id = v_week.id
    and v_week.status <> 'locked'
    and timesheet_entries.manually_modified = false
    and timesheet_entries.scheduled_login_at is not null
    and timesheet_entries.leave_request_id is null
    and timesheet_entries.holiday_id is null
    and timesheet_entries.work_date >
      (now() at time zone timesheet_entries.working_timezone)::date;

  update public.timesheet_weeks
  set
    status = 'approved',
    approved_at = coalesce(approved_at, now()),
    updated_at = now()
  where timesheet_weeks.id = v_week.id
    and timesheet_weeks.status <> 'locked'
  returning * into v_week;

  if not found then
    select *
    into v_week
    from public.timesheet_weeks
    where timesheet_weeks.employee_id = p_employee_id
      and timesheet_weeks.week_start = p_week_start;
  end if;

  return jsonb_build_object(
    'week',
    to_jsonb(v_week),
    'entries',
    (
      select coalesce(
        jsonb_agg(
          to_jsonb(timesheet_entries)
          order by timesheet_entries.work_date
        ),
        '[]'::jsonb
      )
      from public.timesheet_entries
      where timesheet_entries.week_id = v_week.id
    )
  );
end;
$$;


ALTER FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_timesheet_week_without_auto_approval"("p_employee_id" "uuid", "p_week_start" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_auth_role text := coalesce(auth.role(), '');
  v_profile record;
  v_week public.timesheet_weeks%rowtype;
  v_work_date date;
  v_schedule record;
  v_schedule_day record;
  v_holiday record;
  v_leave record;
  v_timezone text;
  v_scheduled_login_at timestamptz;
  v_scheduled_logout_at timestamptz;
  v_generated_login_at timestamptz;
  v_generated_logout_at timestamptz;
  v_actual_login_at timestamptz;
  v_actual_logout_at timestamptz;
  v_day_status text;
  v_entry_source text;
  v_is_full_day_leave boolean;
  v_leave_type_id uuid;
  v_leave_request_id uuid;
  v_holiday_id uuid;
  v_schedule_version_id uuid;
begin
  if p_employee_id is null
    or p_week_start is null
    or extract(isodow from p_week_start) <> 1
  then
    raise exception 'A valid employee and Monday week-start date are required.';
  end if;

  if v_auth_role not in ('', 'service_role')
    and not public.timesheet_can_manage_employee(p_employee_id)
  then
    raise exception 'You cannot generate this employee timesheet.';
  end if;

  select
    profiles.id,
    profiles.manager_id,
    profiles.date_of_joining,
    profiles.last_working_date
  into v_profile
  from public.profiles
  where profiles.id = p_employee_id;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_employee_id::text || ':' || p_week_start::text, 0)
  );

  insert into public.timesheet_weeks (
    employee_id,
    manager_id,
    week_start,
    week_end
  )
  values (
    p_employee_id,
    v_profile.manager_id,
    p_week_start,
    p_week_start + 6
  )
  on conflict (employee_id, week_start)
  do update set
    manager_id = case
      when timesheet_weeks.status in ('draft', 'returned')
        then excluded.manager_id
      else timesheet_weeks.manager_id
    end,
    updated_at = case
      when timesheet_weeks.status in ('draft', 'returned')
        then now()
      else timesheet_weeks.updated_at
    end
  returning * into v_week;

  for v_work_date in
    select generate_series(
      p_week_start,
      p_week_start + 6,
      interval '1 day'
    )::date
  loop
    v_timezone := 'UTC';
    v_scheduled_login_at := null;
    v_scheduled_logout_at := null;
    v_generated_login_at := null;
    v_generated_logout_at := null;
    v_actual_login_at := null;
    v_actual_logout_at := null;
    v_day_status := 'missing_entry';
    v_entry_source := 'system';
    v_is_full_day_leave := false;
    v_leave_type_id := null;
    v_leave_request_id := null;
    v_holiday_id := null;
    v_schedule_version_id := null;

    select
      employee_schedule_versions.id,
      employee_schedule_versions.working_timezone
    into v_schedule
    from public.employee_schedule_versions
    where employee_schedule_versions.employee_id = p_employee_id
      and employee_schedule_versions.status = 'approved'
      and employee_schedule_versions.effective_from <= v_work_date
      and (
        employee_schedule_versions.effective_to is null
        or employee_schedule_versions.effective_to >= v_work_date
      )
    order by employee_schedule_versions.effective_from desc
    limit 1;

    if found then
      v_schedule_version_id := v_schedule.id;
      v_timezone := v_schedule.working_timezone;

      select
        employee_schedule_days.is_working_day,
        employee_schedule_days.login_time,
        employee_schedule_days.logout_time
      into v_schedule_day
      from public.employee_schedule_days
      where employee_schedule_days.schedule_version_id = v_schedule.id
        and employee_schedule_days.iso_weekday =
          extract(isodow from v_work_date)::integer;

      if coalesce(v_schedule_day.is_working_day, false) then
        v_scheduled_login_at :=
          (v_work_date + v_schedule_day.login_time) at time zone v_timezone;
        v_scheduled_logout_at :=
          (
            v_work_date
            + case
              when v_schedule_day.logout_time <= v_schedule_day.login_time
                then 1
              else 0
            end
            + v_schedule_day.logout_time
          ) at time zone v_timezone;
      end if;
    end if;

    if v_profile.date_of_joining is not null
      and v_work_date < v_profile.date_of_joining
    then
      v_scheduled_login_at := null;
      v_scheduled_logout_at := null;
      v_day_status := 'not_joined';
    elsif v_profile.last_working_date is not null
      and v_work_date > v_profile.last_working_date
    then
      v_scheduled_login_at := null;
      v_scheduled_logout_at := null;
      v_day_status := 'after_last_working_date';
    else
      select holiday_calendar.id, holiday_calendar.name
      into v_holiday
      from public.holiday_calendar
      where holiday_calendar.holiday_date = v_work_date
        and holiday_calendar.is_active = true
      limit 1;

      if found then
        v_holiday_id := v_holiday.id;
        v_day_status := 'company_holiday';
        v_entry_source := 'holiday';
      else
        select
          leave_requests.id,
          leave_requests.leave_type_id,
          leave_requests.is_half_day,
          leave_requests.half_day_date,
          leave_types.code,
          leave_types.name,
          leave_types.is_paid
        into v_leave
        from public.leave_requests
        join public.leave_types
          on leave_types.id = leave_requests.leave_type_id
        where leave_requests.employee_id = p_employee_id
          and leave_requests.status = 'approved'
          and v_work_date between
            leave_requests.start_date and leave_requests.end_date
        order by leave_requests.created_at desc
        limit 1;

        if found then
          v_leave_request_id := v_leave.id;
          v_leave_type_id := v_leave.leave_type_id;
          v_is_full_day_leave := not (
            coalesce(v_leave.is_half_day, false)
            and coalesce(v_leave.half_day_date, v_work_date) = v_work_date
          );
          v_day_status := case
            when coalesce(v_leave.is_paid, false) = false
              or lower(coalesce(v_leave.code, '')) in (
                'lop',
                'loss_of_pay',
                'leave_without_pay',
                'unpaid_leave'
              )
              then 'loss_of_pay'
            else 'approved_leave'
          end;
          v_entry_source := 'leave';

          if not v_is_full_day_leave then
            v_generated_login_at := null;
            v_generated_logout_at := null;
            v_actual_login_at := null;
            v_actual_logout_at := null;
          end if;
        elsif v_scheduled_login_at is not null then
          v_generated_login_at := v_scheduled_login_at;
          v_generated_logout_at := v_scheduled_logout_at;
          v_actual_login_at := v_scheduled_login_at;
          v_actual_logout_at := v_scheduled_logout_at;
          v_day_status := 'worked';
          v_entry_source := 'schedule_generated';
        elsif v_schedule_version_id is not null then
          v_day_status := 'weekly_off';
          v_entry_source := 'schedule_generated';
        end if;
      end if;
    end if;

    insert into public.timesheet_entries (
      week_id,
      employee_id,
      schedule_version_id,
      work_date,
      working_timezone,
      scheduled_login_at,
      scheduled_logout_at,
      generated_login_at,
      generated_logout_at,
      actual_login_at,
      actual_logout_at,
      day_status,
      leave_request_id,
      leave_type_id,
      holiday_id,
      is_full_day_leave,
      entry_source
    )
    values (
      v_week.id,
      p_employee_id,
      v_schedule_version_id,
      v_work_date,
      v_timezone,
      v_scheduled_login_at,
      v_scheduled_logout_at,
      v_generated_login_at,
      v_generated_logout_at,
      v_actual_login_at,
      v_actual_logout_at,
      v_day_status,
      v_leave_request_id,
      v_leave_type_id,
      v_holiday_id,
      v_is_full_day_leave,
      v_entry_source
    )
    on conflict (employee_id, work_date)
    do update set
      week_id = excluded.week_id,
      schedule_version_id = excluded.schedule_version_id,
      working_timezone = excluded.working_timezone,
      scheduled_login_at = excluded.scheduled_login_at,
      scheduled_logout_at = excluded.scheduled_logout_at,
      generated_login_at = excluded.generated_login_at,
      generated_logout_at = excluded.generated_logout_at,
      actual_login_at = excluded.actual_login_at,
      actual_logout_at = excluded.actual_logout_at,
      day_status = excluded.day_status,
      leave_request_id = excluded.leave_request_id,
      leave_type_id = excluded.leave_type_id,
      holiday_id = excluded.holiday_id,
      is_full_day_leave = excluded.is_full_day_leave,
      entry_source = excluded.entry_source,
      updated_at = now()
    where timesheet_entries.manually_modified = false
      and v_week.status in ('draft', 'returned');
  end loop;

  select *
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = v_week.id;

  return jsonb_build_object(
    'week', to_jsonb(v_week),
    'entries', (
      select coalesce(
        jsonb_agg(to_jsonb(timesheet_entries)
          order by timesheet_entries.work_date),
        '[]'::jsonb
      )
      from public.timesheet_entries
      where timesheet_entries.week_id = v_week.id
    )
  );
end;
$$;


ALTER FUNCTION "public"."generate_timesheet_week_without_auto_approval"("p_employee_id" "uuid", "p_week_start" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_basic_profile_by_id"("p_profile_id" "uuid") RETURNS TABLE("id" "uuid", "full_name" "text", "designation" "text", "verifinity_email" "text")
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
    SELECT
        p.id,
        p.full_name,
        p.designation,
        p.verifinity_email
    FROM public.profiles p
    WHERE p.id = p_profile_id
      AND p.is_active = true;
$$;


ALTER FUNCTION "public"."get_basic_profile_by_id"("p_profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") RETURNS TABLE("employee_id" "uuid", "employee_code" "text", "employee_name" "text", "department_id" "uuid", "department_name" "text", "leave_type_id" "uuid", "leave_type_name" "text", "is_lop" boolean, "days" numeric)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_role text;
begin
  select profiles.role
  into v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  if p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
  then
    raise exception 'A valid report date range is required.';
  end if;

  return query
  with approved_leave_dates as (
    select
      leave_requests.employee_id,
      leave_requests.leave_type_id,
      leave_requests.is_half_day,
      coalesce(
        leave_requests.half_day_date,
        leave_requests.start_date
      ) as half_day_date,
      leave_types.name as leave_type_name,
      leave_types.code as leave_type_code,
      leave_types.is_paid,
      leave_date.work_date
    from public.leave_requests
    join public.leave_types
      on leave_types.id = leave_requests.leave_type_id
    cross join lateral generate_series(
      greatest(leave_requests.start_date, p_start_date),
      least(leave_requests.end_date, p_end_date),
      interval '1 day'
    ) as leave_date(work_date)
    where leave_requests.status = 'approved'
      and leave_requests.start_date <= p_end_date
      and leave_requests.end_date >= p_start_date
  ),
  scheduled_leave_dates as (
    select approved_leave_dates.*
    from approved_leave_dates
    left join lateral (
      select employee_schedule_versions.id
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id =
          approved_leave_dates.employee_id
        and employee_schedule_versions.status = 'approved'
        and employee_schedule_versions.effective_from <=
          approved_leave_dates.work_date::date
        and (
          employee_schedule_versions.effective_to is null
          or employee_schedule_versions.effective_to >=
            approved_leave_dates.work_date::date
        )
      order by
        employee_schedule_versions.effective_from desc,
        employee_schedule_versions.created_at desc
      limit 1
    ) as active_schedule on true
    left join public.employee_schedule_days
      on employee_schedule_days.schedule_version_id = active_schedule.id
      and employee_schedule_days.iso_weekday =
        extract(isodow from approved_leave_dates.work_date)::integer
    where not exists (
      select 1
      from public.holiday_calendar
      where holiday_calendar.holiday_date =
          approved_leave_dates.work_date::date
        and holiday_calendar.is_active = true
    )
      and (
        (
          active_schedule.id is not null
          and coalesce(employee_schedule_days.is_working_day, false)
        )
        or (
          active_schedule.id is null
          and extract(isodow from approved_leave_dates.work_date) < 6
        )
      )
  )
  select
    profiles.id,
    profiles.employee_code,
    profiles.full_name,
    profiles.department_id,
    coalesce(departments.name, 'Unassigned'),
    scheduled_leave_dates.leave_type_id,
    scheduled_leave_dates.leave_type_name,
    (
      coalesce(scheduled_leave_dates.is_paid, false) = false
      or lower(coalesce(scheduled_leave_dates.leave_type_code, '')) in (
        'lop',
        'loss_of_pay',
        'leave_without_pay',
        'unpaid_leave'
      )
      or lower(scheduled_leave_dates.leave_type_name) in (
        'lop',
        'loss of pay'
      )
    ) as is_lop,
    sum(
      case
        when coalesce(scheduled_leave_dates.is_half_day, false)
          and scheduled_leave_dates.half_day_date =
            scheduled_leave_dates.work_date::date
          then 0.5
        else 1
      end
    )::numeric as days
  from scheduled_leave_dates
  join public.profiles
    on profiles.id = scheduled_leave_dates.employee_id
  left join public.departments
    on departments.id = profiles.department_id
  group by
    profiles.id,
    profiles.employee_code,
    profiles.full_name,
    profiles.department_id,
    departments.name,
    scheduled_leave_dates.leave_type_id,
    scheduled_leave_dates.leave_type_name,
    scheduled_leave_dates.leave_type_code,
    scheduled_leave_dates.is_paid;
end;
$$;


ALTER FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") RETURNS TABLE("id" "uuid", "action" "text", "actor_id" "uuid", "actor_name" "text", "old_value" "jsonb", "new_value" "jsonb", "created_at" timestamp with time zone)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_employee_id uuid;
begin
  select timesheet_entries.employee_id
  into v_employee_id
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id;

  if v_employee_id is null
    or not public.timesheet_can_manage_employee(v_employee_id)
  then
    raise exception 'You cannot view this timesheet audit.';
  end if;

  return query
  select
    audit_logs.id,
    audit_logs.action,
    audit_logs.actor_id,
    profiles.full_name,
    audit_logs.old_value,
    audit_logs.new_value,
    audit_logs.created_at
  from public.audit_logs
  left join public.profiles
    on profiles.id = audit_logs.actor_id
  where audit_logs.entity_type = 'timesheet_entry'
    and audit_logs.entity_id = p_entry_id
  order by audit_logs.created_at desc;
end;
$$;


ALTER FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_admin_like"() RETURNS boolean
    LANGUAGE "sql" STABLE
    AS $$

  select exists (

    select 1

    from public.profiles

    where auth_user_id = auth.uid()

      and role in ('admin', 'hr', 'payroll')

      and is_active = true

  )

$$;


ALTER FUNCTION "public"."is_admin_like"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_hr_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE
    AS $$

  select exists (

    select 1

    from public.profiles

    where auth_user_id = auth.uid()

      and role in ('admin', 'hr')

      and is_active = true

  )

$$;


ALTER FUNCTION "public"."is_hr_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."leave_actor_profile_id"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select profiles.id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
  limit 1;
$$;


ALTER FUNCTION "public"."leave_actor_profile_id"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."leave_year_for_date"("p_date" "date") RETURNS integer
    LANGUAGE "sql" IMMUTABLE STRICT
    AS $$
  select case
    when extract(month from p_date)::integer <= 3
      then extract(year from p_date)::integer - 1
    else extract(year from p_date)::integer
  end;
$$;


ALTER FUNCTION "public"."leave_year_for_date"("p_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."link_profile_by_email"() RETURNS TABLE("id" "uuid", "auth_user_id" "uuid", "full_name" "text", "verifinity_email" "text", "role" "text", "onboarding_status" "text", "is_active" boolean)
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.profiles p
  set auth_user_id = auth.uid()
  where p.auth_user_id is null
    and lower(p.verifinity_email) = lower(auth.jwt() ->> 'email');

  return query
  select
    p.id,
    p.auth_user_id,
    p.full_name,
    p.verifinity_email,
    p.role,
    p.onboarding_status,
    p.is_active
  from public.profiles p
  where p.auth_user_id = auth.uid()
  limit 1;
end;
$$;


ALTER FUNCTION "public"."link_profile_by_email"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_request public.leave_requests%rowtype;
  v_employee_manager_id uuid;
  v_deducts_balance boolean;
  v_available_balance numeric;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('manager', 'admin', 'hr') then
    raise exception 'Manager, HR, or admin access is required.';
  end if;

  select leave_requests.*
  into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
  for update;

  if not found then
    raise exception 'Leave request was not found.';
  end if;

  select profiles.manager_id
  into v_employee_manager_id
  from public.profiles
  where profiles.id = v_request.employee_id;

  if v_actor_role = 'manager'
    and v_employee_manager_id is distinct from v_actor_id
  then
    raise exception 'You can only act on leave requests from your direct reports.';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(v_request.employee_id::text, 0)
  );

  if p_action = 'approve' then
    if v_request.status not in ('pending_manager', 'pending_hr') then
      raise exception 'Only a pending leave request can be approved.';
    end if;

    select leave_types.deducts_balance
    into v_deducts_balance
    from public.leave_types
    where leave_types.id = v_request.leave_type_id;

    if coalesce(v_deducts_balance, false) then
      perform public.sync_leave_balances_from_policy(v_request.employee_id);

      select leave_balances.available_balance
      into v_available_balance
      from public.leave_balances
      join public.leave_types
        on leave_types.id = leave_balances.leave_type_id
      where leave_balances.employee_id = v_request.employee_id
        and leave_balances.leave_year =
          public.leave_year_for_date(v_request.start_date)
        and leave_types.code = 'paid_leave'
      limit 1;

      if v_request.calculated_days > coalesce(v_available_balance, 0) then
        raise exception 'The employee no longer has enough available leave.';
      end if;
    end if;

    update public.leave_requests
    set
      status = 'approved',
      manager_status = 'approved',
      manager_comments = nullif(trim(p_comments), ''),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  elsif p_action = 'reject' then
    if v_request.status not in ('pending_manager', 'pending_hr') then
      raise exception 'Only a pending leave request can be rejected.';
    end if;

    if nullif(trim(p_comments), '') is null then
      raise exception 'A rejection reason is required.';
    end if;

    update public.leave_requests
    set
      status = 'rejected',
      manager_status = 'rejected',
      manager_comments = trim(p_comments),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  elsif p_action = 'revoke' then
    if v_request.status <> 'approved' then
      raise exception 'Only an approved leave request can be revoked.';
    end if;

    if nullif(trim(p_comments), '') is null then
      raise exception 'A revocation reason is required.';
    end if;

    update public.leave_requests
    set
      status = 'cancelled',
      manager_status = 'rejected',
      manager_comments = concat('Revoked: ', trim(p_comments)),
      manager_action_at = now(),
      current_approval_level = 'completed',
      updated_at = now()
    where leave_requests.id = p_request_id
    returning * into v_request;
  else
    raise exception 'Unsupported manager leave action.';
  end if;

  return to_jsonb(v_request);
end;
$$;


ALTER FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."my_profile_id"() RETURNS "uuid"
    LANGUAGE "sql" STABLE
    AS $$

  select id

  from public.profiles

  where auth_user_id = auth.uid()

  limit 1

$$;


ALTER FUNCTION "public"."my_profile_id"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."preserve_closed_leave_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if old.leave_year < public.leave_year_for_date(current_date) then
    return old;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."preserve_closed_leave_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."recalculate_leave_balances"("p_employee_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  paid_leave_type_id uuid;
  target_year integer;
  affected_count integer := 0;
begin
  target_year := extract(year from current_date)::integer;

  select id
  into paid_leave_type_id
  from public.leave_types
  where code = 'paid_leave'
  limit 1;

  if paid_leave_type_id is null then
    raise exception 'Paid Leave type not found.';
  end if;

  insert into public.leave_balances (
    employee_id,
    leave_type_id,
    leave_year,
    opening_balance,
    credited,
    used,
    adjusted
  )
  select
    p.id,
    paid_leave_type_id,
    target_year,
    0,
    0,
    0,
    0
  from public.profiles p
  where p.is_active = true
    and p.employment_status = 'active'
    and (p_employee_id is null or p.id = p_employee_id)
  on conflict (employee_id, leave_type_id, leave_year) do nothing;

  update public.leave_balances lb
  set
    credited = coalesce(credits.total_credited, 0),
    used = coalesce(usage.total_used, 0),
    adjusted = coalesce(adjustments.total_adjusted, 0),
    updated_at = now()
  from public.profiles p
  left join (
    select
      employee_id,
      leave_type_id,
      credit_year,
      sum(credited_days) as total_credited
    from public.leave_monthly_credits
    group by employee_id, leave_type_id, credit_year
  ) credits
    on credits.employee_id = p.id
  left join (
    select
      lr.employee_id,
      lr.leave_type_id,
      extract(year from lr.start_date)::integer as leave_year,
      sum(lr.calculated_days) as total_used
    from public.leave_requests lr
    join public.leave_types lt on lt.id = lr.leave_type_id
    where lr.status = 'approved'
      and lt.deducts_balance = true
    group by lr.employee_id, lr.leave_type_id, extract(year from lr.start_date)
  ) usage
    on usage.employee_id = p.id
  left join (
    select
      employee_id,
      leave_type_id,
      extract(year from effective_date)::integer as leave_year,
      sum(adjustment_days) as total_adjusted
    from public.leave_adjustments
    group by employee_id, leave_type_id, extract(year from effective_date)
  ) adjustments
    on adjustments.employee_id = p.id
  where p.id = lb.employee_id
    and lb.leave_type_id = paid_leave_type_id
    and lb.leave_year = target_year
    and (
      credits.leave_type_id is null
      or credits.leave_type_id = lb.leave_type_id
    )
    and (
      credits.credit_year is null
      or credits.credit_year = lb.leave_year
    )
    and (
      usage.leave_type_id is null
      or usage.leave_type_id = lb.leave_type_id
    )
    and (
      usage.leave_year is null
      or usage.leave_year = lb.leave_year
    )
    and (
      adjustments.leave_type_id is null
      or adjustments.leave_type_id = lb.leave_type_id
    )
    and (
      adjustments.leave_year is null
      or adjustments.leave_year = lb.leave_year
    )
    and (p_employee_id is null or lb.employee_id = p_employee_id);

  get diagnostics affected_count = row_count;

  return jsonb_build_object(
    'success', true,
    'year', target_year,
    'affected_balances', affected_count
  );
end;
$$;


ALTER FUNCTION "public"."recalculate_leave_balances"("p_employee_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."refresh_current_timesheet_after_profile_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
begin
  perform public.generate_timesheet_week(new.id, v_current_week);
  return new;
end;
$$;


ALTER FUNCTION "public"."refresh_current_timesheet_after_profile_change"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."refresh_timesheets_after_holiday_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_holiday_date date;
  v_old_holiday_date date;
  v_week_start date;
  v_employee record;
begin
  v_holiday_date := case
    when tg_op = 'DELETE' then old.holiday_date
    else new.holiday_date
  end;
  v_old_holiday_date := case
    when tg_op = 'UPDATE' then old.holiday_date
    else null
  end;
  v_week_start := (
    v_holiday_date
    - (extract(isodow from v_holiday_date)::integer - 1)
  )::date;

  for v_employee in
    select profiles.id
    from public.profiles
    where profiles.is_active = true
  loop
    perform public.generate_timesheet_week(v_employee.id, v_week_start);

    if v_old_holiday_date is not null
      and v_old_holiday_date is distinct from v_holiday_date
    then
      perform public.generate_timesheet_week(
        v_employee.id,
        (
          v_old_holiday_date
          - (extract(isodow from v_old_holiday_date)::integer - 1)
        )::date
      );
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."refresh_timesheets_after_holiday_change"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."refresh_timesheets_after_leave_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_employee_id uuid;
  v_start_date date;
  v_end_date date;
  v_week_start date;
  v_final_week date;
  v_old_was_approved boolean :=
    tg_op <> 'INSERT' and old.status = 'approved';
  v_new_is_approved boolean :=
    tg_op <> 'DELETE' and new.status = 'approved';
begin
  if not v_old_was_approved and not v_new_is_approved then
    if tg_op = 'DELETE' then
      return old;
    end if;

    return new;
  end if;

  v_employee_id := case
    when tg_op = 'DELETE' then old.employee_id
    else new.employee_id
  end;

  v_start_date := case
    when tg_op = 'INSERT' then new.start_date
    when tg_op = 'DELETE' then old.start_date
    else least(old.start_date, new.start_date)
  end;

  v_end_date := case
    when tg_op = 'INSERT' then new.end_date
    when tg_op = 'DELETE' then old.end_date
    else greatest(old.end_date, new.end_date)
  end;

  v_week_start := (
    v_start_date - (extract(isodow from v_start_date)::integer - 1)
  )::date;
  v_final_week := (
    v_end_date - (extract(isodow from v_end_date)::integer - 1)
  )::date;

  while v_week_start <= v_final_week loop
    perform public.generate_timesheet_week(v_employee_id, v_week_start);
    v_week_start := v_week_start + 7;
  end loop;

  if tg_op = 'UPDATE'
    and old.employee_id is distinct from new.employee_id
  then
    v_week_start := (
      old.start_date - (extract(isodow from old.start_date)::integer - 1)
    )::date;
    v_final_week := (
      old.end_date - (extract(isodow from old.end_date)::integer - 1)
    )::date;

    while v_week_start <= v_final_week loop
      perform public.generate_timesheet_week(old.employee_id, v_week_start);
      v_week_start := v_week_start + 7;
    end loop;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."refresh_timesheets_after_leave_change"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."refresh_timesheets_after_schedule_change"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_effective_week date;
  v_current_week date :=
    (current_date - (extract(isodow from current_date)::integer - 1))::date;
begin
  if new.status <> 'approved'
    or (
      tg_op = 'UPDATE'
      and old.status = 'approved'
      and old.updated_at = new.updated_at
    )
  then
    return new;
  end if;

  v_effective_week := (
    new.effective_from
    - (extract(isodow from new.effective_from)::integer - 1)
  )::date;

  perform public.generate_timesheet_week(new.employee_id, v_effective_week);

  if v_current_week <> v_effective_week
    and new.effective_from <= v_current_week + 6
    and (
      new.effective_to is null
      or new.effective_to >= v_current_week
    )
  then
    perform public.generate_timesheet_week(new.employee_id, v_current_week);
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."refresh_timesheets_after_schedule_change"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text" DEFAULT 'employee-documents'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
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
$_$;


ALTER FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."register_employee_onboarding_document_immediate"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text" DEFAULT 'employee-documents'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
declare
  v_employee_id uuid;
  v_document public.employee_documents%rowtype;
begin
  select profiles.id
  into v_employee_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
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
    is_current = false,
    replaced_at = now()
  where employee_documents.employee_id = v_employee_id
    and employee_documents.document_type = p_document_type
    and employee_documents.is_current = true;

  insert into public.employee_documents (
    employee_id,
    document_type,
    file_name,
    file_path,
    storage_bucket,
    uploaded_by,
    is_current
  )
  values (
    v_employee_id,
    p_document_type,
    trim(p_file_name),
    trim(p_file_path),
    coalesce(nullif(trim(p_storage_bucket), ''), 'employee-documents'),
    v_employee_id,
    true
  )
  returning * into v_document;

  return to_jsonb(v_document);
end;
$_$;


ALTER FUNCTION "public"."register_employee_onboarding_document_immediate"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."register_employee_signed_offer_letter"("p_employee_id" "uuid", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text" DEFAULT 'employee-documents'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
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
$_$;


ALTER FUNCTION "public"."register_employee_signed_offer_letter"("p_employee_id" "uuid", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
    and profiles.role in ('admin', 'hr', 'payroll')
  limit 1;

  if v_actor_id is null then
    raise exception 'Admin, HR, or onboarding reviewer access is required.';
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
$$;


ALTER FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_employee_onboarding_without_staging"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_previous_status text;
  v_new_status text;
  v_profile public.profiles%rowtype;
  v_missing_documents text;
  v_payroll_complete boolean;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr', 'payroll') then
    raise exception 'Admin, HR, or onboarding reviewer access is required.';
  end if;

  select profiles.onboarding_status
  into v_previous_status
  from public.profiles
  where profiles.id = p_employee_id
  for update;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  if v_previous_status <> 'submitted' then
    raise exception 'Only a submitted onboarding profile can be reviewed.';
  end if;

  if p_action = 'approve' then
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
      where employee_documents.employee_id = p_employee_id
        and employee_documents.document_type = required_document.document_type
        and employee_documents.is_current = true
    );

    select exists (
      select 1
      from public.employee_payroll_details
      where employee_payroll_details.employee_id = p_employee_id
        and nullif(trim(employee_payroll_details.bank_account_number), '') is not null
        and nullif(trim(employee_payroll_details.bank_ifsc), '') is not null
        and nullif(trim(employee_payroll_details.bank_name), '') is not null
        and nullif(trim(employee_payroll_details.pan_number), '') is not null
        and nullif(trim(employee_payroll_details.aadhaar_number), '') is not null
        and nullif(trim(employee_payroll_details.personal_email), '') is not null
        and nullif(trim(employee_payroll_details.emergency_contact_name), '') is not null
        and nullif(trim(employee_payroll_details.emergency_contact_phone), '') is not null
        and nullif(trim(employee_payroll_details.address), '') is not null
    )
    into v_payroll_complete;

    if v_missing_documents is not null or not coalesce(v_payroll_complete, false) then
      raise exception 'Required onboarding information or documents are incomplete.';
    end if;

    v_new_status := 'approved';
  elsif p_action = 'request_changes' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A reason is required when requesting changes.';
    end if;

    v_new_status := 'changes_requested';
  else
    raise exception 'Unsupported onboarding review action.';
  end if;

  update public.profiles
  set
    onboarding_status = v_new_status,
    onboarding_reviewed_at = now(),
    onboarding_reviewed_by = v_actor_id,
    onboarding_review_comments = nullif(trim(p_comments), ''),
    updated_at = now()
  where profiles.id = p_employee_id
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
    p_employee_id,
    case
      when p_action = 'approve' then 'approved'
      else 'changes_requested'
    end,
    v_previous_status,
    v_new_status,
    nullif(trim(p_comments), ''),
    v_actor_id
  );

  return to_jsonb(v_profile);
end;
$$;


ALTER FUNCTION "public"."review_employee_onboarding_without_staging"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_employee_schedule_version"("p_schedule_version_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_schedule public.employee_schedule_versions%rowtype;
  v_previous_schedule jsonb;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select employee_schedule_versions.*
  into v_schedule
  from public.employee_schedule_versions
  where employee_schedule_versions.id = p_schedule_version_id
  for update;

  if not found then
    raise exception 'Schedule version was not found.';
  end if;

  if v_schedule.employee_id = v_actor_id then
    raise exception 'You cannot review your own schedule.';
  end if;

  if v_actor_role not in ('admin', 'hr')
    and not exists (
      select 1
      from public.profiles
      where profiles.id = v_schedule.employee_id
        and profiles.manager_id = v_actor_id
    )
  then
    raise exception 'You can only review schedules for your direct reports.';
  end if;

  if v_schedule.status <> 'submitted' then
    raise exception 'Only a submitted schedule can be reviewed.';
  end if;

  v_previous_schedule := to_jsonb(v_schedule);

  if p_action = 'approve' then
    update public.employee_schedule_versions
    set
      status = 'approved',
      reviewed_by = v_actor_id,
      reviewed_at = now(),
      review_comments = nullif(trim(p_comments), ''),
      updated_at = now()
    where employee_schedule_versions.id = p_schedule_version_id
    returning * into v_schedule;

    with approved_versions as (
      select
        employee_schedule_versions.id,
        lead(employee_schedule_versions.effective_from) over (
          partition by employee_schedule_versions.employee_id
          order by employee_schedule_versions.effective_from
        ) as next_effective_from
      from public.employee_schedule_versions
      where employee_schedule_versions.employee_id = v_schedule.employee_id
        and employee_schedule_versions.status = 'approved'
    )
    update public.employee_schedule_versions
    set
      effective_to = approved_versions.next_effective_from - 1,
      updated_at = now()
    from approved_versions
    where employee_schedule_versions.id = approved_versions.id
      and employee_schedule_versions.effective_to is distinct from
        approved_versions.next_effective_from - 1;
  elsif p_action = 'reject' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A rejection reason is required.';
    end if;

    update public.employee_schedule_versions
    set
      status = 'rejected',
      reviewed_by = v_actor_id,
      reviewed_at = now(),
      review_comments = trim(p_comments),
      updated_at = now()
    where employee_schedule_versions.id = p_schedule_version_id
    returning * into v_schedule;
  else
    raise exception 'Unsupported schedule review action.';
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
    case
      when p_action = 'approve' then 'schedule_approved'
      else 'schedule_rejected'
    end,
    'employee_schedule_version',
    v_schedule.id,
    v_previous_schedule,
    to_jsonb(v_schedule)
  );

  return to_jsonb(v_schedule);
end;
$$;


ALTER FUNCTION "public"."review_employee_schedule_version"("p_schedule_version_id" "uuid", "p_action" "text", "p_comments" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_timesheet_week"("p_week_id" "uuid", "p_action" "text", "p_comments" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_history_action text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null
    or v_actor_role not in ('manager', 'admin', 'hr')
  then
    raise exception 'Manager, Admin, or HR access is required.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;

  if v_week.employee_id = v_actor_id then
    raise exception 'You cannot approve your own timesheet.';
  end if;

  if v_actor_role = 'manager'
    and v_week.manager_id is distinct from v_actor_id
    and not exists (
      select 1
      from public.profiles
      where profiles.id = v_week.employee_id
        and profiles.manager_id = v_actor_id
    )
  then
    raise exception 'You can only review timesheets for your direct reports.';
  end if;

  if v_week.status <> 'submitted' then
    raise exception 'Only a submitted timesheet can be reviewed.';
  end if;

  if p_action = 'approve' then
    update public.timesheet_weeks
    set
      status = 'approved',
      manager_comments = nullif(trim(p_comments), ''),
      approved_by = v_actor_id,
      approved_at = now(),
      updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;

    v_history_action := case
      when v_actor_role in ('admin', 'hr') then 'approved_on_behalf'
      else 'approved'
    end;
  elsif p_action = 'return' then
    if nullif(trim(p_comments), '') is null then
      raise exception 'A return reason is required.';
    end if;

    update public.timesheet_weeks
    set
      status = 'returned',
      manager_comments = trim(p_comments),
      approved_by = null,
      approved_at = null,
      updated_at = now()
    where timesheet_weeks.id = v_week.id
    returning * into v_week;

    v_history_action := 'returned';
  else
    raise exception 'Unsupported timesheet review action.';
  end if;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    comments,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    v_history_action,
    'submitted',
    v_week.status,
    nullif(trim(p_comments), ''),
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$$;


ALTER FUNCTION "public"."review_timesheet_week"("p_week_id" "uuid", "p_action" "text", "p_comments" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."run_monthly_leave_credit"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  paid_leave_type_id uuid;
  monthly_credit_days numeric(6,2);
  current_year integer;
  current_month integer;
  inserted_count integer := 0;
begin
  current_year := extract(year from current_date)::integer;
  current_month := extract(month from current_date)::integer;

  select id
  into paid_leave_type_id
  from public.leave_types
  where code = 'paid_leave'
  limit 1;

  if paid_leave_type_id is null then
    raise exception 'Paid Leave type not found.';
  end if;

  select monthly_credit
  into monthly_credit_days
  from public.leave_settings
  limit 1;

  if monthly_credit_days is null then
    monthly_credit_days := 1.5;
  end if;

  insert into public.leave_monthly_credits (
    employee_id,
    leave_type_id,
    credit_year,
    credit_month,
    credited_days
  )
  select
    p.id,
    paid_leave_type_id,
    current_year,
    current_month,
    monthly_credit_days
  from public.profiles p
  where p.is_active = true
    and p.employment_status = 'active'
    and p.date_of_joining is not null
    and p.date_of_joining <= current_date
  on conflict (employee_id, leave_type_id, credit_year, credit_month) do nothing;

  get diagnostics inserted_count = row_count;

  perform public.recalculate_leave_balances(null);

  return jsonb_build_object(
    'success', true,
    'credit_year', current_year,
    'credit_month', current_month,
    'monthly_credit', monthly_credit_days,
    'credits_inserted', inserted_count
  );
end;
$$;


ALTER FUNCTION "public"."run_monthly_leave_credit"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
$$;


ALTER FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_leave_request_submission_context"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if new.submitted_by is null then
    new.submitted_by := new.employee_id;
  end if;

  new.submitted_on_behalf := new.submitted_by is distinct from new.employee_id;

  if new.manager_id is null then
    select profiles.manager_id
    into new.manager_id
    from public.profiles
    where profiles.id = new.employee_id;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."set_leave_request_submission_context"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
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
$_$;


ALTER FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_employee_onboarding_apply_immediately"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
declare
  v_employee_id uuid;
  v_previous_status text;
  v_profile public.profiles%rowtype;
  v_missing_documents text;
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
      and employee_documents.is_current = true
  );

  if v_missing_documents is not null then
    raise exception 'Upload all required documents before submission: %.',
      v_missing_documents;
  end if;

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
    v_employee_id,
    trim(p_bank_account_number),
    upper(trim(p_bank_ifsc)),
    trim(p_bank_name),
    upper(trim(p_pan_number)),
    regexp_replace(p_aadhaar_number, '[^0-9]', '', 'g'),
    nullif(trim(p_uan_number), ''),
    nullif(trim(p_pf_number), ''),
    p_date_of_birth,
    nullif(trim(p_gender), ''),
    nullif(trim(p_earlier_epf_member), ''),
    nullif(trim(p_earlier_eps_member), ''),
    nullif(trim(p_previous_epf_account_number), ''),
    nullif(trim(p_father_spouse_name), ''),
    nullif(trim(p_marital_status), ''),
    coalesce(p_pf_declaration_agreed, false),
    lower(trim(p_personal_email)),
    trim(p_emergency_contact_name),
    trim(p_emergency_contact_phone),
    trim(p_address),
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
    previous_epf_account_number = excluded.previous_epf_account_number,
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
    phone = trim(p_phone),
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
    acted_by
  )
  values (
    v_employee_id,
    'submitted',
    v_previous_status,
    'submitted',
    v_employee_id
  );

  return to_jsonb(v_profile);
end;
$_$;


ALTER FUNCTION "public"."submit_employee_onboarding_apply_immediately"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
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
$$;


ALTER FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_employee_schedule_version"("p_schedule_version_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_schedule public.employee_schedule_versions%rowtype;
begin
  select profiles.id
  into v_actor_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  update public.employee_schedule_versions
  set
    status = 'submitted',
    submitted_by = v_actor_id,
    submitted_at = now(),
    updated_at = now()
  where employee_schedule_versions.id = p_schedule_version_id
    and employee_schedule_versions.employee_id = v_actor_id
    and employee_schedule_versions.status = 'draft'
  returning * into v_schedule;

  if not found then
    raise exception 'Only your own draft schedule can be submitted.';
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    entity_type,
    entity_id,
    new_value
  )
  values (
    v_actor_id,
    'schedule_submitted',
    'employee_schedule_version',
    v_schedule.id,
    to_jsonb(v_schedule)
  );

  return to_jsonb(v_schedule);
end;
$$;


ALTER FUNCTION "public"."submit_employee_schedule_version"("p_schedule_version_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_employee_id uuid;
  v_calculated_days numeric;
  v_request public.leave_requests%rowtype;
begin
  select profiles.id
  into v_employee_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_employee_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'A leave reason is required.';
  end if;

  v_calculated_days := public.validate_employee_leave_request(
    v_employee_id,
    p_leave_type_id,
    p_start_date,
    p_end_date,
    p_is_half_day,
    p_half_day_date,
    null
  );

  insert into public.leave_requests (
    employee_id,
    leave_type_id,
    start_date,
    end_date,
    is_half_day,
    half_day_date,
    calculated_days,
    reason,
    status,
    updated_at
  )
  values (
    v_employee_id,
    p_leave_type_id,
    p_start_date,
    p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_half_day_date else null end,
    v_calculated_days,
    trim(p_reason),
    'pending_manager',
    now()
  )
  returning * into v_request;

  return to_jsonb(v_request);
end;
$$;


ALTER FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_employee_manager_id uuid;
  v_calculated_days numeric;
  v_request public.leave_requests%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role <> 'admin' then
    raise exception 'Admin access is required to submit leave for an employee.';
  end if;

  select profiles.manager_id
  into v_employee_manager_id
  from public.profiles
  where profiles.id = p_employee_id
    and profiles.is_active = true;

  if not found then
    raise exception 'An active employee must be selected.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'A leave reason is required.';
  end if;

  v_calculated_days := public.validate_employee_leave_request(
    p_employee_id,
    p_leave_type_id,
    p_start_date,
    p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_start_date else null end,
    null
  );

  insert into public.leave_requests (
    employee_id,
    manager_id,
    leave_type_id,
    start_date,
    end_date,
    is_half_day,
    half_day_date,
    calculated_days,
    reason,
    status,
    submitted_by,
    submitted_on_behalf,
    updated_at
  )
  values (
    p_employee_id,
    v_employee_manager_id,
    p_leave_type_id,
    p_start_date,
    p_end_date,
    coalesce(p_is_half_day, false),
    case when p_is_half_day then p_start_date else null end,
    v_calculated_days,
    trim(p_reason),
    'pending_manager',
    v_actor_id,
    true,
    now()
  )
  returning * into v_request;

  return to_jsonb(v_request);
end;
$$;


ALTER FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_previous_status text;
  v_last_required_date date;
  v_week_timezone text;
  v_missing_entries integer;
  v_action text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
  for update;

  if not found then
    raise exception 'Timesheet week was not found.';
  end if;

  if v_week.employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'You cannot submit this employee timesheet.';
  end if;

  if v_week.status not in ('draft', 'returned') then
    raise exception 'Only a draft or returned timesheet can be submitted.';
  end if;

  select max(timesheet_entries.work_date)
    filter (where timesheet_entries.scheduled_login_at is not null)
  into v_last_required_date
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id;

  if v_last_required_date is null then
    raise exception 'An approved employee schedule is required before submission.';
  end if;

  select timesheet_entries.working_timezone
  into v_week_timezone
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id
    and timesheet_entries.work_date = v_last_required_date
  limit 1;

  if (now() at time zone coalesce(v_week_timezone, 'UTC'))::date
    < v_last_required_date
  then
    raise exception 'Submit after the final scheduled working day of this week.';
  end if;

  select count(*)
  into v_missing_entries
  from public.timesheet_entries
  where timesheet_entries.week_id = v_week.id
    and (
      timesheet_entries.day_status = 'missing_entry'
      or (
        timesheet_entries.scheduled_login_at is not null
        and timesheet_entries.day_status not in (
          'company_holiday',
          'not_joined',
          'after_last_working_date'
        )
        and timesheet_entries.is_full_day_leave = false
        and (
          timesheet_entries.actual_login_at is null
          or timesheet_entries.actual_logout_at is null
        )
      )
    );

  if v_missing_entries > 0 then
    raise exception 'Complete all scheduled working-day entries before submission.';
  end if;

  v_previous_status := v_week.status;
  v_action := case
    when v_week.employee_id = v_actor_id then 'submitted'
    else 'submitted_on_behalf'
  end;

  update public.timesheet_weeks
  set
    status = 'submitted',
    submitted_by = v_actor_id,
    submitted_at = now(),
    manager_comments = null,
    approved_by = null,
    approved_at = null,
    updated_at = now()
  where timesheet_weeks.id = v_week.id
  returning * into v_week;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    v_action,
    v_previous_status,
    'submitted',
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$$;


ALTER FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_all_leave_balances"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  perform public.sync_leave_balances_from_policy(null);
  return null;
end;
$$;


ALTER FUNCTION "public"."sync_all_leave_balances"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_employee_leave_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if tg_op = 'DELETE' then
    perform public.sync_leave_balances_from_policy(old.employee_id);
    return old;
  end if;

  if tg_op = 'UPDATE' and old.employee_id <> new.employee_id then
    perform public.sync_leave_balances_from_policy(old.employee_id);
  end if;

  perform public.sync_leave_balances_from_policy(new.employee_id);
  return new;
end;
$$;


ALTER FUNCTION "public"."sync_employee_leave_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_paid_leave_type_id uuid;
  v_paid_leave_per_year numeric;
  v_monthly_credit numeric;
  v_carry_forward_enabled boolean;
  v_max_carry_forward numeric;
  v_leave_year integer := case
    when extract(month from current_date)::integer <= 3
      then extract(year from current_date)::integer - 1
    else extract(year from current_date)::integer
  end;
  v_first_leave_year integer;
  v_calculation_year integer;
  v_period_start date;
  v_next_period_start date;
  v_accrual_start date;
  v_accrual_end date;
  v_opening_balance numeric;
  v_credited numeric;
  v_used numeric;
  v_adjusted numeric;
  v_available_balance numeric;
  v_eligible_months integer;
  v_affected_balances integer := 0;
  v_employee record;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    select profiles.id, profiles.role
    into v_actor_id, v_actor_role
    from public.profiles
    where profiles.auth_user_id = auth.uid()
    limit 1;

    if v_actor_id is null then
      raise exception 'No employee profile is linked to this login.';
    end if;

    if p_employee_id is null then
      if v_actor_role not in ('admin', 'hr') then
        raise exception 'Only HR or admin can recalculate all leave balances.';
      end if;
    elsif p_employee_id <> v_actor_id
      and v_actor_role not in ('admin', 'hr')
      and not exists (
        select 1
        from public.profiles
        where profiles.id = p_employee_id
          and profiles.manager_id = v_actor_id
      )
    then
      raise exception 'You cannot recalculate this employee leave balance.';
    end if;
  end if;

  select leave_types.id
  into v_paid_leave_type_id
  from public.leave_types
  where leave_types.code = 'paid_leave'
    and leave_types.is_active = true
  limit 1;

  if v_paid_leave_type_id is null then
    raise exception 'Active paid_leave leave type is not configured.';
  end if;

  select
    leave_settings.paid_leave_per_year,
    leave_settings.monthly_credit,
    leave_settings.carry_forward_enabled,
    leave_settings.max_carry_forward
  into
    v_paid_leave_per_year,
    v_monthly_credit,
    v_carry_forward_enabled,
    v_max_carry_forward
  from public.leave_settings
  limit 1;

  if not found then
    raise exception 'Leave policy is not configured.';
  end if;

  v_paid_leave_per_year := greatest(coalesce(v_paid_leave_per_year, 0), 0);
  v_monthly_credit := greatest(
    coalesce(v_monthly_credit, v_paid_leave_per_year / 12),
    0
  );
  v_max_carry_forward := greatest(coalesce(v_max_carry_forward, 0), 0);

  for v_employee in
    select profiles.id, profiles.date_of_joining
    from public.profiles
    where (
      p_employee_id is not null
      and profiles.id = p_employee_id
    )
    or (
      p_employee_id is null
      and profiles.is_active = true
    )
  loop
    if v_employee.date_of_joining is null then
      v_first_leave_year := v_leave_year;
    elsif extract(month from v_employee.date_of_joining)::integer <= 3 then
      v_first_leave_year :=
        extract(year from v_employee.date_of_joining)::integer - 1;
    else
      v_first_leave_year :=
        extract(year from v_employee.date_of_joining)::integer;
    end if;

    v_first_leave_year := least(v_first_leave_year, v_leave_year);
    v_opening_balance := 0;

    for v_calculation_year in v_first_leave_year..v_leave_year
    loop
      v_period_start := make_date(v_calculation_year, 4, 1);
      v_next_period_start := make_date(v_calculation_year + 1, 4, 1);
      v_accrual_start := greatest(
        coalesce(v_employee.date_of_joining, v_period_start),
        v_period_start
      );
      v_accrual_end := least(current_date, v_next_period_start - 1);

      if v_employee.date_of_joining is null
        or v_employee.date_of_joining > current_date
        or v_accrual_start > v_accrual_end
      then
        v_eligible_months := 0;
      else
        v_eligible_months :=
          (
            extract(year from v_accrual_end)::integer
            - extract(year from v_accrual_start)::integer
          ) * 12
          + extract(month from v_accrual_end)::integer
          - extract(month from v_accrual_start)::integer
          + 1;
      end if;

      v_credited := round(
        least(
          greatest(v_eligible_months, 0) * v_monthly_credit,
          v_paid_leave_per_year
        ) * 2
      ) / 2;

      select coalesce(sum(leave_requests.calculated_days), 0)
      into v_used
      from public.leave_requests
      where leave_requests.employee_id = v_employee.id
        and leave_requests.leave_type_id = v_paid_leave_type_id
        and leave_requests.status = 'approved'
        and leave_requests.start_date >= v_period_start
        and leave_requests.start_date < v_next_period_start;

      select coalesce(sum(leave_adjustments.adjustment_days), 0)
      into v_adjusted
      from public.leave_adjustments
      where leave_adjustments.employee_id = v_employee.id
        and leave_adjustments.leave_type_id = v_paid_leave_type_id
        and leave_adjustments.created_at >= v_period_start
        and leave_adjustments.created_at < v_next_period_start;

      v_available_balance := greatest(
        v_opening_balance + v_credited + v_adjusted - v_used,
        0
      );

      update public.leave_balances
      set
        opening_balance = v_opening_balance,
        credited = v_credited,
        used = v_used,
        adjusted = v_adjusted,
        updated_at = now()
      where leave_balances.employee_id = v_employee.id
        and leave_balances.leave_type_id = v_paid_leave_type_id
        and leave_balances.leave_year = v_calculation_year;

      if not found then
        insert into public.leave_balances (
          employee_id,
          leave_type_id,
          leave_year,
          opening_balance,
          credited,
          used,
          adjusted
        )
        values (
          v_employee.id,
          v_paid_leave_type_id,
          v_calculation_year,
          v_opening_balance,
          v_credited,
          v_used,
          v_adjusted
        );
      end if;

      select leave_balances.available_balance
      into v_available_balance
      from public.leave_balances
      where leave_balances.employee_id = v_employee.id
        and leave_balances.leave_type_id = v_paid_leave_type_id
        and leave_balances.leave_year = v_calculation_year
      limit 1;

      v_affected_balances := v_affected_balances + 1;
      v_opening_balance := case
        when coalesce(v_carry_forward_enabled, false)
          then least(
            greatest(coalesce(v_available_balance, 0), 0),
            v_max_carry_forward
          )
        else 0
      end;
    end loop;
  end loop;

  return jsonb_build_object('affected_balances', v_affected_balances);
end;
$$;


ALTER FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_profile_leave_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  perform public.sync_leave_balances_from_policy(new.id);
  return new;
end;
$$;


ALTER FUNCTION "public"."sync_profile_leave_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."timesheet_actor_profile_id"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select profiles.id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;
$$;


ALTER FUNCTION "public"."timesheet_actor_profile_id"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1
    from public.profiles as actor
    where actor.auth_user_id = auth.uid()
      and actor.is_active = true
      and (
        actor.id = p_employee_id
        or actor.role in ('admin', 'hr')
        or exists (
          select 1
          from public.profiles as employee
          where employee.id = p_employee_id
            and employee.manager_id = actor.id
        )
      )
  );
$$;


ALTER FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."unlock_timesheet_week"("p_week_id" "uuid", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_week public.timesheet_weeks%rowtype;
  v_previous_status text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'An unlock reason is required.';
  end if;

  select timesheet_weeks.*
  into v_week
  from public.timesheet_weeks
  where timesheet_weeks.id = p_week_id
    and timesheet_weeks.status in ('approved', 'locked')
  for update;

  if not found then
    raise exception 'Only an approved or locked timesheet can be unlocked.';
  end if;

  v_previous_status := v_week.status;

  update public.timesheet_weeks
  set
    status = 'returned',
    manager_comments = concat('Admin unlock: ', trim(p_reason)),
    approved_by = null,
    approved_at = null,
    locked_by = null,
    locked_at = null,
    updated_at = now()
  where timesheet_weeks.id = v_week.id
  returning * into v_week;

  insert into public.timesheet_week_history (
    week_id,
    employee_id,
    action,
    previous_status,
    new_status,
    comments,
    acted_by
  )
  values (
    v_week.id,
    v_week.employee_id,
    'unlocked',
    v_previous_status,
    'returned',
    trim(p_reason),
    v_actor_id
  );

  return to_jsonb(v_week);
end;
$$;


ALTER FUNCTION "public"."unlock_timesheet_week"("p_week_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_role text;
  v_profile public.profiles%rowtype;
begin
  select profiles.role
  into v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  if p_role not in ('employee', 'manager', 'admin', 'hr', 'payroll') then
    raise exception 'Unsupported employee role.';
  end if;

  update public.profiles
  set
    employee_code = nullif(trim(p_employee_code), ''),
    department_id = p_department_id,
    designation = nullif(trim(p_designation), ''),
    manager_id = p_manager_id,
    date_of_joining = p_date_of_joining,
    employment_status = coalesce(nullif(trim(p_employment_status), ''), 'active'),
    role = p_role,
    is_active = coalesce(p_is_active, false),
    updated_at = now()
  where profiles.id = p_employee_id
  returning * into v_profile;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  return to_jsonb(v_profile);
end;
$$;


ALTER FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_date_of_joining date;
  v_old_value jsonb;
  v_profile public.profiles%rowtype;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null or v_actor_role not in ('admin', 'hr') then
    raise exception 'Admin or HR access is required.';
  end if;

  select profiles.date_of_joining, to_jsonb(profiles)
  into v_date_of_joining, v_old_value
  from public.profiles
  where profiles.id = p_employee_id
  for update;

  if not found then
    raise exception 'Employee profile was not found.';
  end if;

  if p_last_working_date is not null
    and v_date_of_joining is not null
    and p_last_working_date < v_date_of_joining
  then
    raise exception 'Last working date cannot be before the joining date.';
  end if;

  update public.profiles
  set
    last_working_date = p_last_working_date,
    updated_at = now()
  where profiles.id = p_employee_id
  returning * into v_profile;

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
    'timesheet_lifecycle_updated',
    'profile',
    p_employee_id,
    v_old_value,
    to_jsonb(v_profile)
  );

  return to_jsonb(v_profile);
end;
$$;


ALTER FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_employee_id uuid;
  v_calculated_days numeric;
  v_request public.leave_requests%rowtype;
begin
  select profiles.id
  into v_employee_id
  from public.profiles
  where profiles.auth_user_id = auth.uid()
  limit 1;

  select *
  into v_request
  from public.leave_requests
  where leave_requests.id = p_request_id
    and leave_requests.employee_id = v_employee_id
    and leave_requests.status = 'pending_manager'
  for update;

  if not found then
    raise exception 'Only your pending leave request can be edited.';
  end if;

  if nullif(trim(p_reason), '') is null then
    raise exception 'A leave reason is required.';
  end if;

  v_calculated_days := public.validate_employee_leave_request(
    v_employee_id,
    p_leave_type_id,
    p_start_date,
    p_end_date,
    p_is_half_day,
    p_half_day_date,
    p_request_id
  );

  update public.leave_requests
  set
    leave_type_id = p_leave_type_id,
    start_date = p_start_date,
    end_date = p_end_date,
    is_half_day = coalesce(p_is_half_day, false),
    half_day_date = case when p_is_half_day then p_half_day_date else null end,
    calculated_days = v_calculated_days,
    reason = trim(p_reason),
    updated_at = now()
  where leave_requests.id = p_request_id
  returning * into v_request;

  return to_jsonb(v_request);
end;
$$;


ALTER FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_week_id uuid;
  v_week_status text;
  v_result jsonb;
begin
  select
    timesheet_entries.week_id,
    timesheet_weeks.status
  into
    v_week_id,
    v_week_status
  from public.timesheet_entries
  join public.timesheet_weeks
    on timesheet_weeks.id = timesheet_entries.week_id
  where timesheet_entries.id = p_entry_id
  for update of timesheet_weeks;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  if v_week_status = 'approved' then
    update public.timesheet_weeks
    set status = 'draft'
    where timesheet_weeks.id = v_week_id;
  end if;

  v_result := public.update_timesheet_entry_without_auto_approval(
    p_entry_id,
    p_actual_login_local,
    p_actual_logout_local,
    p_employee_remarks,
    p_edit_reason
  );

  if v_week_status = 'approved' then
    update public.timesheet_weeks
    set
      status = 'approved',
      approved_at = coalesce(approved_at, now()),
      updated_at = now()
    where timesheet_weeks.id = v_week_id;
  end if;

  return v_result;
end;
$$;


ALTER FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_timesheet_entry_without_auto_approval"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_actor_id uuid;
  v_actor_role text;
  v_entry public.timesheet_entries%rowtype;
  v_week_status text;
  v_actual_login_at timestamptz;
  v_actual_logout_at timestamptz;
  v_old_value jsonb;
  v_times_changed boolean;
  v_new_status text;
  v_new_source text;
begin
  select profiles.id, profiles.role
  into v_actor_id, v_actor_role
  from public.profiles
  where profiles.auth_user_id = auth.uid()
    and profiles.is_active = true
  limit 1;

  if v_actor_id is null then
    raise exception 'No active employee profile is linked to this login.';
  end if;

  select timesheet_entries.*
  into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = p_entry_id
  for update;

  if not found then
    raise exception 'Timesheet entry was not found.';
  end if;

  select timesheet_weeks.status
  into v_week_status
  from public.timesheet_weeks
  where timesheet_weeks.id = v_entry.week_id;

  if v_entry.employee_id <> v_actor_id
    and v_actor_role not in ('admin', 'hr')
  then
    raise exception 'You cannot edit this timesheet entry.';
  end if;

  if v_week_status not in ('draft', 'returned') then
    raise exception 'Only a draft or returned timesheet can be edited.';
  end if;

  if v_entry.is_full_day_leave then
    raise exception 'A full-day approved leave entry does not require work times.';
  end if;

  if v_entry.work_date >
    (now() at time zone v_entry.working_timezone)::date
  then
    raise exception 'Future actual times cannot be edited.';
  end if;

  if p_actual_login_local is null or p_actual_logout_local is null then
    raise exception 'Both actual login and logout times are required.';
  end if;

  v_actual_login_at :=
    p_actual_login_local at time zone v_entry.working_timezone;
  v_actual_logout_at :=
    p_actual_logout_local at time zone v_entry.working_timezone;

  if v_actual_logout_at <= v_actual_login_at then
    raise exception 'Actual logout must be after actual login.';
  end if;

  v_times_changed :=
    v_entry.actual_login_at is distinct from v_actual_login_at
    or v_entry.actual_logout_at is distinct from v_actual_logout_at;

  if (v_times_changed or v_actor_role in ('admin', 'hr'))
    and nullif(trim(p_edit_reason), '') is null
  then
    raise exception 'An edit reason is required when changing generated times.';
  end if;

  v_old_value := to_jsonb(v_entry);
  v_new_status := case
    when v_entry.leave_request_id is not null then v_entry.day_status
    when v_entry.scheduled_login_at is null then 'worked_non_scheduled'
    when v_times_changed then 'modified'
    else 'worked'
  end;
  v_new_source := case
    when v_actor_role in ('admin', 'hr') then 'admin_corrected'
    when v_entry.scheduled_login_at is null then 'employee_added'
    else v_entry.entry_source
  end;

  update public.timesheet_entries
  set
    actual_login_at = v_actual_login_at,
    actual_logout_at = v_actual_logout_at,
    day_status = v_new_status,
    employee_remarks = nullif(trim(p_employee_remarks), ''),
    edit_reason = nullif(trim(p_edit_reason), ''),
    entry_source = v_new_source,
    manually_modified = true,
    last_modified_by = v_actor_id,
    last_modified_at = now(),
    updated_at = now()
  where timesheet_entries.id = p_entry_id
  returning * into v_entry;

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
    case
      when v_actor_role in ('admin', 'hr') then 'timesheet_entry_admin_corrected'
      else 'timesheet_entry_edited'
    end,
    'timesheet_entry',
    v_entry.id,
    v_old_value,
    to_jsonb(v_entry) || jsonb_build_object(
      'required_edit_reason',
      nullif(trim(p_edit_reason), '')
    )
  );

  return to_jsonb(v_entry);
end;
$$;


ALTER FUNCTION "public"."update_timesheet_entry_without_auto_approval"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid" DEFAULT NULL::"uuid") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_calculated_days numeric;
  v_deducts_balance boolean;
  v_available_balance numeric;
  v_reserved_days numeric;
  v_leave_year integer;
  v_date_of_joining date;
begin
  select leave_types.deducts_balance
  into v_deducts_balance
  from public.leave_types
  where leave_types.id = p_leave_type_id
    and leave_types.is_active = true;

  if not found then
    raise exception 'Selected leave type is not active.';
  end if;

  select profiles.date_of_joining
  into v_date_of_joining
  from public.profiles
  where profiles.id = p_employee_id;

  if v_date_of_joining is not null and p_start_date < v_date_of_joining then
    raise exception 'Leave cannot be submitted before the employee joining date.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_employee_id::text, 0));

  v_calculated_days := public.calculate_employee_working_leave_days(
    p_employee_id,
    p_start_date,
    p_end_date,
    p_is_half_day,
    p_half_day_date
  );
  v_leave_year := public.leave_year_for_date(p_start_date);

  if exists (
    select 1
    from public.leave_requests
    where leave_requests.employee_id = p_employee_id
      and leave_requests.status in ('pending_manager', 'pending_hr', 'approved')
      and leave_requests.id is distinct from p_exclude_request_id
      and p_start_date <= leave_requests.end_date
      and p_end_date >= leave_requests.start_date
  ) then
    raise exception 'The selected dates overlap an existing leave request.';
  end if;

  if coalesce(v_deducts_balance, false) then
    perform public.sync_leave_balances_from_policy(p_employee_id);

    select leave_balances.available_balance
    into v_available_balance
    from public.leave_balances
    join public.leave_types
      on leave_types.id = leave_balances.leave_type_id
    where leave_balances.employee_id = p_employee_id
      and leave_balances.leave_year = v_leave_year
      and leave_types.code = 'paid_leave'
    limit 1;

    select coalesce(sum(leave_requests.calculated_days), 0)
    into v_reserved_days
    from public.leave_requests
    join public.leave_types
      on leave_types.id = leave_requests.leave_type_id
    where leave_requests.employee_id = p_employee_id
      and leave_requests.status in ('pending_manager', 'pending_hr')
      and leave_requests.id is distinct from p_exclude_request_id
      and leave_types.deducts_balance = true
      and public.leave_year_for_date(leave_requests.start_date) = v_leave_year;

    if v_calculated_days
      > greatest(coalesce(v_available_balance, 0) - v_reserved_days, 0)
    then
      raise exception 'Insufficient available leave after pending requests are reserved.';
    end if;
  end if;

  return v_calculated_days;
end;
$$;


ALTER FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."audit_logs" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "actor_id" "uuid",
    "action" "text" NOT NULL,
    "entity_type" "text" NOT NULL,
    "entity_id" "uuid",
    "old_value" "jsonb",
    "new_value" "jsonb",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."audit_logs" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."departments" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "name" "text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."departments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_assets" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "asset_type" "text" NOT NULL,
    "make" "text" NOT NULL,
    "serial_number" "text" NOT NULL,
    "issued_date" "date" NOT NULL,
    "asset_condition" "text" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "review_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "supersedes_asset_id" "uuid",
    CONSTRAINT "employee_assets_asset_condition_check" CHECK (("asset_condition" = ANY (ARRAY['new'::"text", 'used'::"text"]))),
    CONSTRAINT "employee_assets_asset_type_check" CHECK ((("char_length"(TRIM(BOTH FROM "asset_type")) >= 1) AND ("char_length"(TRIM(BOTH FROM "asset_type")) <= 80))),
    CONSTRAINT "employee_assets_issued_date_check" CHECK (("issued_date" <= CURRENT_DATE)),
    CONSTRAINT "employee_assets_make_check" CHECK ((("char_length"(TRIM(BOTH FROM "make")) >= 1) AND ("char_length"(TRIM(BOTH FROM "make")) <= 120))),
    CONSTRAINT "employee_assets_review_status_check" CHECK (("review_status" = ANY (ARRAY['approved'::"text", 'pending'::"text", 'changes_requested'::"text", 'rejected'::"text", 'replaced'::"text"]))),
    CONSTRAINT "employee_assets_serial_number_check" CHECK ((("char_length"(TRIM(BOTH FROM "serial_number")) >= 1) AND ("char_length"(TRIM(BOTH FROM "serial_number")) <= 120)))
);


ALTER TABLE "public"."employee_assets" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_documents" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "document_type" "text" NOT NULL,
    "file_name" "text" NOT NULL,
    "file_path" "text" NOT NULL,
    "storage_bucket" "text" DEFAULT 'employee-documents'::"text" NOT NULL,
    "uploaded_by" "uuid",
    "uploaded_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "notes" "text",
    "is_current" boolean DEFAULT true NOT NULL,
    "replaced_at" timestamp with time zone,
    "review_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    CONSTRAINT "employee_documents_review_status_check" CHECK (("review_status" = ANY (ARRAY['approved'::"text", 'pending'::"text", 'changes_requested'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."employee_documents" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_payroll_details" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "bank_account_number" "text",
    "bank_ifsc" "text",
    "bank_name" "text",
    "pan_number" "text",
    "aadhaar_number" "text",
    "uan_number" "text",
    "pf_number" "text",
    "emergency_contact_name" "text",
    "emergency_contact_phone" "text",
    "address" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "date_of_birth" "date",
    "gender" "text",
    "earlier_epf_member" "text",
    "earlier_eps_member" "text",
    "previous_epf_account_number" "text",
    "father_spouse_name" "text",
    "marital_status" "text",
    "pf_declaration_agreed" boolean DEFAULT false,
    "personal_email" "text"
);


ALTER TABLE "public"."employee_payroll_details" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_profile_change_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "payload" "jsonb" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "submitted_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    "review_comments" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "employee_profile_change_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'changes_requested'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."employee_profile_change_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_schedule_days" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "schedule_version_id" "uuid" NOT NULL,
    "iso_weekday" smallint NOT NULL,
    "is_working_day" boolean DEFAULT false NOT NULL,
    "login_time" time without time zone,
    "logout_time" time without time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "employee_schedule_days_check" CHECK (((("is_working_day" = true) AND ("login_time" IS NOT NULL) AND ("logout_time" IS NOT NULL)) OR (("is_working_day" = false) AND ("login_time" IS NULL) AND ("logout_time" IS NULL)))),
    CONSTRAINT "employee_schedule_days_iso_weekday_check" CHECK ((("iso_weekday" >= 1) AND ("iso_weekday" <= 7)))
);


ALTER TABLE "public"."employee_schedule_days" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."employee_schedule_versions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "working_timezone" "text" NOT NULL,
    "effective_from" "date" NOT NULL,
    "effective_to" "date",
    "status" "text" DEFAULT 'draft'::"text" NOT NULL,
    "change_reason" "text",
    "submitted_by" "uuid",
    "submitted_at" timestamp with time zone,
    "reviewed_by" "uuid",
    "reviewed_at" timestamp with time zone,
    "review_comments" "text",
    "created_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "employee_schedule_versions_check" CHECK ((("effective_to" IS NULL) OR ("effective_to" >= "effective_from"))),
    CONSTRAINT "employee_schedule_versions_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'submitted'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."employee_schedule_versions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."holiday_calendar" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "holiday_date" "date" NOT NULL,
    "name" "text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."holiday_calendar" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_adjustments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "leave_type_id" "uuid" NOT NULL,
    "adjustment_days" numeric(6,2) NOT NULL,
    "reason" "text" NOT NULL,
    "adjusted_by" "uuid" NOT NULL,
    "effective_date" "date" DEFAULT CURRENT_DATE NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_adjustments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_approval_history" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "leave_request_id" "uuid" NOT NULL,
    "action_by" "uuid" NOT NULL,
    "action_role" "text" NOT NULL,
    "action" "text" NOT NULL,
    "comments" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_approval_history" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_balances" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "leave_type_id" "uuid" NOT NULL,
    "leave_year" integer NOT NULL,
    "opening_balance" numeric(6,2) DEFAULT 0 NOT NULL,
    "credited" numeric(6,2) DEFAULT 0 NOT NULL,
    "used" numeric(6,2) DEFAULT 0 NOT NULL,
    "adjusted" numeric(6,2) DEFAULT 0 NOT NULL,
    "available_balance" numeric(6,2) GENERATED ALWAYS AS (((("opening_balance" + "credited") + "adjusted") - "used")) STORED,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_balances" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_monthly_credits" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "leave_type_id" "uuid" NOT NULL,
    "credit_year" integer NOT NULL,
    "credit_month" integer NOT NULL,
    "credited_days" numeric(6,2) DEFAULT 1.5 NOT NULL,
    "credited_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_monthly_credits" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "leave_type_id" "uuid" NOT NULL,
    "start_date" "date" NOT NULL,
    "end_date" "date" NOT NULL,
    "is_half_day" boolean DEFAULT false NOT NULL,
    "half_day_date" "date",
    "calculated_days" numeric(6,2) DEFAULT 0 NOT NULL,
    "reason" "text" NOT NULL,
    "attachment_path" "text",
    "status" "text" DEFAULT 'pending_manager'::"text" NOT NULL,
    "manager_id" "uuid",
    "manager_status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "manager_comments" "text",
    "manager_action_at" timestamp with time zone,
    "hr_status" "text" DEFAULT 'not_required'::"text" NOT NULL,
    "hr_comments" "text",
    "hr_action_at" timestamp with time zone,
    "current_approval_level" "text" DEFAULT 'manager'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "submitted_by" "uuid",
    "submitted_on_behalf" boolean DEFAULT false NOT NULL,
    CONSTRAINT "leave_requests_date_check" CHECK (("end_date" >= "start_date")),
    CONSTRAINT "leave_requests_hr_status_check" CHECK (("hr_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'not_required'::"text"]))),
    CONSTRAINT "leave_requests_manager_status_check" CHECK (("manager_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'not_required'::"text"]))),
    CONSTRAINT "leave_requests_status_check" CHECK (("status" = ANY (ARRAY['pending_manager'::"text", 'pending_hr'::"text", 'approved'::"text", 'rejected'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."leave_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_settings" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "paid_leave_per_year" numeric(5,2) DEFAULT 18 NOT NULL,
    "monthly_credit" numeric(5,2) DEFAULT 1.5 NOT NULL,
    "hr_approval_required" boolean DEFAULT false NOT NULL,
    "carry_forward_enabled" boolean DEFAULT false NOT NULL,
    "max_carry_forward" numeric(5,2) DEFAULT 0 NOT NULL,
    "updated_by" "uuid",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."leave_types" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "code" "text" NOT NULL,
    "name" "text" NOT NULL,
    "is_paid" boolean DEFAULT false NOT NULL,
    "deducts_balance" boolean DEFAULT false NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."leave_types" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."onboarding_review_history" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "previous_status" "text",
    "new_status" "text" NOT NULL,
    "comments" "text",
    "acted_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "onboarding_review_history_action_check" CHECK (("action" = ANY (ARRAY['submitted'::"text", 'approved'::"text", 'changes_requested'::"text"])))
);


ALTER TABLE "public"."onboarding_review_history" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."timesheet_entries" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "week_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "schedule_version_id" "uuid",
    "work_date" "date" NOT NULL,
    "working_timezone" "text" NOT NULL,
    "scheduled_login_at" timestamp with time zone,
    "scheduled_logout_at" timestamp with time zone,
    "generated_login_at" timestamp with time zone,
    "generated_logout_at" timestamp with time zone,
    "actual_login_at" timestamp with time zone,
    "actual_logout_at" timestamp with time zone,
    "hours_worked" numeric GENERATED ALWAYS AS (
CASE
    WHEN (("actual_login_at" IS NULL) OR ("actual_logout_at" IS NULL)) THEN (0)::numeric
    ELSE "round"((EXTRACT(epoch FROM ("actual_logout_at" - "actual_login_at")) / (3600)::numeric), 2)
END) STORED,
    "day_status" "text" NOT NULL,
    "leave_request_id" "uuid",
    "leave_type_id" "uuid",
    "holiday_id" "uuid",
    "is_full_day_leave" boolean DEFAULT false NOT NULL,
    "employee_remarks" "text",
    "edit_reason" "text",
    "entry_source" "text" NOT NULL,
    "manually_modified" boolean DEFAULT false NOT NULL,
    "last_modified_by" "uuid",
    "last_modified_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "timesheet_entries_check" CHECK (((("actual_login_at" IS NULL) AND ("actual_logout_at" IS NULL)) OR (("actual_login_at" IS NOT NULL) AND ("actual_logout_at" IS NOT NULL) AND ("actual_logout_at" > "actual_login_at")))),
    CONSTRAINT "timesheet_entries_check1" CHECK (((("scheduled_login_at" IS NULL) AND ("scheduled_logout_at" IS NULL)) OR (("scheduled_login_at" IS NOT NULL) AND ("scheduled_logout_at" IS NOT NULL) AND ("scheduled_logout_at" > "scheduled_login_at")))),
    CONSTRAINT "timesheet_entries_day_status_check" CHECK (("day_status" = ANY (ARRAY['worked'::"text", 'modified'::"text", 'worked_non_scheduled'::"text", 'weekly_off'::"text", 'approved_leave'::"text", 'loss_of_pay'::"text", 'company_holiday'::"text", 'not_joined'::"text", 'after_last_working_date'::"text", 'missing_entry'::"text", 'upcoming'::"text"]))),
    CONSTRAINT "timesheet_entries_entry_source_check" CHECK (("entry_source" = ANY (ARRAY['schedule_generated'::"text", 'leave'::"text", 'holiday'::"text", 'system'::"text", 'employee_added'::"text", 'admin_corrected'::"text"])))
);


ALTER TABLE "public"."timesheet_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."timesheet_week_history" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "week_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "previous_status" "text",
    "new_status" "text" NOT NULL,
    "comments" "text",
    "acted_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "timesheet_week_history_action_check" CHECK (("action" = ANY (ARRAY['submitted'::"text", 'submitted_on_behalf'::"text", 'returned'::"text", 'approved'::"text", 'approved_on_behalf'::"text", 'unlocked'::"text"])))
);


ALTER TABLE "public"."timesheet_week_history" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."timesheet_weeks" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "manager_id" "uuid",
    "week_start" "date" NOT NULL,
    "week_end" "date" NOT NULL,
    "status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    "submitted_at" timestamp with time zone,
    "manager_comments" "text",
    "approved_by" "uuid",
    "approved_at" timestamp with time zone,
    "locked_by" "uuid",
    "locked_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "timesheet_weeks_check" CHECK (("week_end" = ("week_start" + 6))),
    CONSTRAINT "timesheet_weeks_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'submitted'::"text", 'returned'::"text", 'approved'::"text", 'locked'::"text"]))),
    CONSTRAINT "timesheet_weeks_week_start_check" CHECK ((EXTRACT(isodow FROM "week_start") = (1)::numeric))
);


ALTER TABLE "public"."timesheet_weeks" OWNER TO "postgres";


ALTER TABLE ONLY "public"."audit_logs"
    ADD CONSTRAINT "audit_logs_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."departments"
    ADD CONSTRAINT "departments_name_key" UNIQUE ("name");



ALTER TABLE ONLY "public"."departments"
    ADD CONSTRAINT "departments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_assets"
    ADD CONSTRAINT "employee_assets_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_documents"
    ADD CONSTRAINT "employee_documents_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_payroll_details"
    ADD CONSTRAINT "employee_payroll_details_employee_id_key" UNIQUE ("employee_id");



ALTER TABLE ONLY "public"."employee_payroll_details"
    ADD CONSTRAINT "employee_payroll_details_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_profile_change_requests"
    ADD CONSTRAINT "employee_profile_change_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_schedule_days"
    ADD CONSTRAINT "employee_schedule_days_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."employee_schedule_days"
    ADD CONSTRAINT "employee_schedule_days_schedule_version_id_iso_weekday_key" UNIQUE ("schedule_version_id", "iso_weekday");



ALTER TABLE ONLY "public"."employee_schedule_versions"
    ADD CONSTRAINT "employee_schedule_versions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."holiday_calendar"
    ADD CONSTRAINT "holiday_calendar_holiday_date_key" UNIQUE ("holiday_date");



ALTER TABLE ONLY "public"."holiday_calendar"
    ADD CONSTRAINT "holiday_calendar_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_adjustments"
    ADD CONSTRAINT "leave_adjustments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_approval_history"
    ADD CONSTRAINT "leave_approval_history_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_balances"
    ADD CONSTRAINT "leave_balances_employee_id_leave_type_id_leave_year_key" UNIQUE ("employee_id", "leave_type_id", "leave_year");



ALTER TABLE ONLY "public"."leave_balances"
    ADD CONSTRAINT "leave_balances_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_monthly_credits"
    ADD CONSTRAINT "leave_monthly_credits_employee_id_leave_type_id_credit_year_key" UNIQUE ("employee_id", "leave_type_id", "credit_year", "credit_month");



ALTER TABLE ONLY "public"."leave_monthly_credits"
    ADD CONSTRAINT "leave_monthly_credits_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_requests"
    ADD CONSTRAINT "leave_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_settings"
    ADD CONSTRAINT "leave_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."leave_types"
    ADD CONSTRAINT "leave_types_code_key" UNIQUE ("code");



ALTER TABLE ONLY "public"."leave_types"
    ADD CONSTRAINT "leave_types_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."onboarding_review_history"
    ADD CONSTRAINT "onboarding_review_history_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_auth_user_id_key" UNIQUE ("auth_user_id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_verifinity_email_key" UNIQUE ("verifinity_email");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_employee_id_work_date_key" UNIQUE ("employee_id", "work_date");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."timesheet_week_history"
    ADD CONSTRAINT "timesheet_week_history_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_employee_id_week_start_key" UNIQUE ("employee_id", "week_start");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_pkey" PRIMARY KEY ("id");



CREATE INDEX "employee_assets_employee_issued_idx" ON "public"."employee_assets" USING "btree" ("employee_id", "issued_date" DESC);



CREATE INDEX "employee_assets_pending_review_idx" ON "public"."employee_assets" USING "btree" ("employee_id", "updated_at" DESC) WHERE ("review_status" = ANY (ARRAY['pending'::"text", 'changes_requested'::"text"]));



CREATE UNIQUE INDEX "employee_assets_serial_number_idx" ON "public"."employee_assets" USING "btree" ("lower"(TRIM(BOTH FROM "serial_number"))) WHERE ("review_status" = 'approved'::"text");



CREATE UNIQUE INDEX "employee_documents_one_current_type_idx" ON "public"."employee_documents" USING "btree" ("employee_id", "document_type") WHERE ("is_current" = true);



CREATE INDEX "employee_documents_pending_review_idx" ON "public"."employee_documents" USING "btree" ("employee_id", "uploaded_at" DESC) WHERE ("review_status" = ANY (ARRAY['pending'::"text", 'changes_requested'::"text"]));



CREATE UNIQUE INDEX "employee_profile_change_requests_active_idx" ON "public"."employee_profile_change_requests" USING "btree" ("employee_id") WHERE ("status" = ANY (ARRAY['pending'::"text", 'changes_requested'::"text"]));



CREATE UNIQUE INDEX "employee_schedule_versions_employee_date_idx" ON "public"."employee_schedule_versions" USING "btree" ("employee_id", "effective_from") WHERE ("status" <> 'rejected'::"text");



CREATE INDEX "employee_schedule_versions_employee_status_idx" ON "public"."employee_schedule_versions" USING "btree" ("employee_id", "status", "effective_from" DESC);



CREATE INDEX "idx_holiday_calendar_date" ON "public"."holiday_calendar" USING "btree" ("holiday_date");



CREATE INDEX "idx_leave_balances_employee" ON "public"."leave_balances" USING "btree" ("employee_id");



CREATE INDEX "idx_leave_requests_employee" ON "public"."leave_requests" USING "btree" ("employee_id");



CREATE INDEX "idx_leave_requests_manager" ON "public"."leave_requests" USING "btree" ("manager_id");



CREATE INDEX "idx_leave_requests_status" ON "public"."leave_requests" USING "btree" ("status");



CREATE INDEX "leave_requests_submitted_by_idx" ON "public"."leave_requests" USING "btree" ("submitted_by");



CREATE INDEX "onboarding_review_history_employee_idx" ON "public"."onboarding_review_history" USING "btree" ("employee_id", "created_at" DESC);



CREATE INDEX "profiles_manager_id_idx" ON "public"."profiles" USING "btree" ("manager_id");



CREATE UNIQUE INDEX "profiles_verifinity_email_unique" ON "public"."profiles" USING "btree" ("lower"("verifinity_email"));



CREATE INDEX "timesheet_entries_leave_request_idx" ON "public"."timesheet_entries" USING "btree" ("leave_request_id") WHERE ("leave_request_id" IS NOT NULL);



CREATE INDEX "timesheet_entries_modified_idx" ON "public"."timesheet_entries" USING "btree" ("work_date" DESC) WHERE ("manually_modified" = true);



CREATE INDEX "timesheet_entries_week_date_idx" ON "public"."timesheet_entries" USING "btree" ("week_id", "work_date");



CREATE INDEX "timesheet_week_history_week_idx" ON "public"."timesheet_week_history" USING "btree" ("week_id", "created_at" DESC);



CREATE INDEX "timesheet_weeks_manager_start_idx" ON "public"."timesheet_weeks" USING "btree" ("manager_id", "week_start" DESC);



CREATE INDEX "timesheet_weeks_status_start_idx" ON "public"."timesheet_weeks" USING "btree" ("status", "week_start" DESC);



CREATE OR REPLACE TRIGGER "enforce_leave_request_date_rules" BEFORE INSERT OR UPDATE OF "start_date", "end_date", "is_half_day", "half_day_date" ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_leave_request_date_rules"();



CREATE OR REPLACE TRIGGER "refresh_current_timesheet_after_profile_change" AFTER UPDATE OF "manager_id", "date_of_joining", "last_working_date", "is_active" ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."refresh_current_timesheet_after_profile_change"();



CREATE OR REPLACE TRIGGER "refresh_timesheets_after_holiday_change" AFTER INSERT OR DELETE OR UPDATE ON "public"."holiday_calendar" FOR EACH ROW EXECUTE FUNCTION "public"."refresh_timesheets_after_holiday_change"();



CREATE OR REPLACE TRIGGER "refresh_timesheets_after_leave_change" AFTER INSERT OR DELETE OR UPDATE ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."refresh_timesheets_after_leave_change"();



CREATE OR REPLACE TRIGGER "refresh_timesheets_after_schedule_change" AFTER INSERT OR UPDATE OF "status", "effective_from", "effective_to" ON "public"."employee_schedule_versions" FOR EACH ROW EXECUTE FUNCTION "public"."refresh_timesheets_after_schedule_change"();



CREATE OR REPLACE TRIGGER "set_leave_request_submission_context" BEFORE INSERT ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."set_leave_request_submission_context"();



CREATE OR REPLACE TRIGGER "sync_leave_balance_after_adjustment_change" AFTER INSERT OR DELETE OR UPDATE ON "public"."leave_adjustments" FOR EACH ROW EXECUTE FUNCTION "public"."sync_employee_leave_balance"();



CREATE OR REPLACE TRIGGER "sync_leave_balance_after_profile_change" AFTER INSERT OR UPDATE OF "date_of_joining", "is_active" ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."sync_profile_leave_balance"();



CREATE OR REPLACE TRIGGER "sync_leave_balance_after_request_change" AFTER INSERT OR DELETE OR UPDATE ON "public"."leave_requests" FOR EACH ROW EXECUTE FUNCTION "public"."sync_employee_leave_balance"();



CREATE OR REPLACE TRIGGER "sync_leave_balances_after_policy_change" AFTER INSERT OR UPDATE ON "public"."leave_settings" FOR EACH STATEMENT EXECUTE FUNCTION "public"."sync_all_leave_balances"();



ALTER TABLE ONLY "public"."audit_logs"
    ADD CONSTRAINT "audit_logs_actor_id_fkey" FOREIGN KEY ("actor_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_assets"
    ADD CONSTRAINT "employee_assets_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_assets"
    ADD CONSTRAINT "employee_assets_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_assets"
    ADD CONSTRAINT "employee_assets_supersedes_asset_id_fkey" FOREIGN KEY ("supersedes_asset_id") REFERENCES "public"."employee_assets"("id");



ALTER TABLE ONLY "public"."employee_assets"
    ADD CONSTRAINT "employee_assets_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_documents"
    ADD CONSTRAINT "employee_documents_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."employee_documents"
    ADD CONSTRAINT "employee_documents_uploaded_by_fkey" FOREIGN KEY ("uploaded_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_payroll_details"
    ADD CONSTRAINT "employee_payroll_details_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."employee_profile_change_requests"
    ADD CONSTRAINT "employee_profile_change_requests_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_profile_change_requests"
    ADD CONSTRAINT "employee_profile_change_requests_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_schedule_days"
    ADD CONSTRAINT "employee_schedule_days_schedule_version_id_fkey" FOREIGN KEY ("schedule_version_id") REFERENCES "public"."employee_schedule_versions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."employee_schedule_versions"
    ADD CONSTRAINT "employee_schedule_versions_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_schedule_versions"
    ADD CONSTRAINT "employee_schedule_versions_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_schedule_versions"
    ADD CONSTRAINT "employee_schedule_versions_reviewed_by_fkey" FOREIGN KEY ("reviewed_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."employee_schedule_versions"
    ADD CONSTRAINT "employee_schedule_versions_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."holiday_calendar"
    ADD CONSTRAINT "holiday_calendar_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."leave_adjustments"
    ADD CONSTRAINT "leave_adjustments_adjusted_by_fkey" FOREIGN KEY ("adjusted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."leave_adjustments"
    ADD CONSTRAINT "leave_adjustments_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."leave_adjustments"
    ADD CONSTRAINT "leave_adjustments_leave_type_id_fkey" FOREIGN KEY ("leave_type_id") REFERENCES "public"."leave_types"("id");



ALTER TABLE ONLY "public"."leave_approval_history"
    ADD CONSTRAINT "leave_approval_history_action_by_fkey" FOREIGN KEY ("action_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."leave_approval_history"
    ADD CONSTRAINT "leave_approval_history_leave_request_id_fkey" FOREIGN KEY ("leave_request_id") REFERENCES "public"."leave_requests"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."leave_balances"
    ADD CONSTRAINT "leave_balances_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."leave_balances"
    ADD CONSTRAINT "leave_balances_leave_type_id_fkey" FOREIGN KEY ("leave_type_id") REFERENCES "public"."leave_types"("id");



ALTER TABLE ONLY "public"."leave_monthly_credits"
    ADD CONSTRAINT "leave_monthly_credits_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."leave_monthly_credits"
    ADD CONSTRAINT "leave_monthly_credits_leave_type_id_fkey" FOREIGN KEY ("leave_type_id") REFERENCES "public"."leave_types"("id");



ALTER TABLE ONLY "public"."leave_requests"
    ADD CONSTRAINT "leave_requests_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."leave_requests"
    ADD CONSTRAINT "leave_requests_leave_type_id_fkey" FOREIGN KEY ("leave_type_id") REFERENCES "public"."leave_types"("id");



ALTER TABLE ONLY "public"."leave_requests"
    ADD CONSTRAINT "leave_requests_manager_id_fkey" FOREIGN KEY ("manager_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."leave_requests"
    ADD CONSTRAINT "leave_requests_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."leave_settings"
    ADD CONSTRAINT "leave_settings_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."onboarding_review_history"
    ADD CONSTRAINT "onboarding_review_history_acted_by_fkey" FOREIGN KEY ("acted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."onboarding_review_history"
    ADD CONSTRAINT "onboarding_review_history_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_department_id_fkey" FOREIGN KEY ("department_id") REFERENCES "public"."departments"("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_manager_id_fkey" FOREIGN KEY ("manager_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_onboarding_reviewed_by_fkey" FOREIGN KEY ("onboarding_reviewed_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_holiday_id_fkey" FOREIGN KEY ("holiday_id") REFERENCES "public"."holiday_calendar"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_last_modified_by_fkey" FOREIGN KEY ("last_modified_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_leave_request_id_fkey" FOREIGN KEY ("leave_request_id") REFERENCES "public"."leave_requests"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_leave_type_id_fkey" FOREIGN KEY ("leave_type_id") REFERENCES "public"."leave_types"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_schedule_version_id_fkey" FOREIGN KEY ("schedule_version_id") REFERENCES "public"."employee_schedule_versions"("id");



ALTER TABLE ONLY "public"."timesheet_entries"
    ADD CONSTRAINT "timesheet_entries_week_id_fkey" FOREIGN KEY ("week_id") REFERENCES "public"."timesheet_weeks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."timesheet_week_history"
    ADD CONSTRAINT "timesheet_week_history_acted_by_fkey" FOREIGN KEY ("acted_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_week_history"
    ADD CONSTRAINT "timesheet_week_history_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_week_history"
    ADD CONSTRAINT "timesheet_week_history_week_id_fkey" FOREIGN KEY ("week_id") REFERENCES "public"."timesheet_weeks"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_approved_by_fkey" FOREIGN KEY ("approved_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_locked_by_fkey" FOREIGN KEY ("locked_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_manager_id_fkey" FOREIGN KEY ("manager_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."timesheet_weeks"
    ADD CONSTRAINT "timesheet_weeks_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id");



CREATE POLICY "Admins can insert employee profiles" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK ("public"."current_user_is_hr_admin"());



CREATE POLICY "Admins can manage all profiles" ON "public"."profiles" TO "authenticated" USING (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text"]))) WITH CHECK (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text"])));



CREATE POLICY "Admins can manage documents" ON "public"."employee_documents" TO "authenticated" USING (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text"]))) WITH CHECK (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text"])));



CREATE POLICY "Admins can manage employee documents" ON "public"."employee_documents" TO "authenticated" USING ("public"."current_user_is_hr_admin"()) WITH CHECK ("public"."current_user_is_hr_admin"());



CREATE POLICY "Admins can manage payroll details" ON "public"."employee_payroll_details" TO "authenticated" USING (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text", 'payroll'::"text"]))) WITH CHECK (("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text", 'payroll'::"text"])));



CREATE POLICY "Admins can read all profiles" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("auth_user_id" = "auth"."uid"()) OR ("lower"("verifinity_email") = "lower"(("auth"."jwt"() ->> 'email'::"text"))) OR "public"."current_user_is_hr_admin"()));



CREATE POLICY "Allow authenticated insert departments" ON "public"."departments" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() IS NOT NULL));



CREATE POLICY "Departments readable by authenticated users" ON "public"."departments" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Employees can insert own payroll details" ON "public"."employee_payroll_details" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_payroll_details"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"())))));



CREATE POLICY "Employees can link invited profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ((("auth_user_id" = "auth"."uid"()) OR (("auth_user_id" IS NULL) AND ("lower"("verifinity_email") = "lower"(("auth"."jwt"() ->> 'email'::"text")))))) WITH CHECK (("auth_user_id" = "auth"."uid"()));



CREATE POLICY "Employees can read own documents" ON "public"."employee_documents" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_documents"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"())))) OR "public"."current_user_is_hr_admin"()));



CREATE POLICY "Employees can read own payroll details" ON "public"."employee_payroll_details" FOR SELECT TO "authenticated" USING (((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_payroll_details"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"())))) OR ("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text", 'payroll'::"text"]))));



CREATE POLICY "Employees can read own profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("auth_user_id" = "auth"."uid"()) OR ("lower"("verifinity_email") = "lower"(("auth"."jwt"() ->> 'email'::"text")))));



CREATE POLICY "Employees can update own payroll details" ON "public"."employee_payroll_details" FOR UPDATE TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_payroll_details"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"()))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_payroll_details"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"())))));



CREATE POLICY "Employees can upload own documents" ON "public"."employee_documents" FOR INSERT TO "authenticated" WITH CHECK ((EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "employee_documents"."employee_id") AND ("p"."auth_user_id" = "auth"."uid"())))));



ALTER TABLE "public"."audit_logs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."departments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."employee_assets" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_assets_select" ON "public"."employee_assets" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."asset_actor_profile_id"()) OR "public"."can_review_employee_profiles"()));



ALTER TABLE "public"."employee_documents" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_documents_select_onboarding_reviewers" ON "public"."employee_documents" FOR SELECT TO "authenticated" USING ("public"."can_review_employee_profiles"());



CREATE POLICY "employee_documents_select_signed_offer_letter" ON "public"."employee_documents" FOR SELECT TO "authenticated" USING ((("document_type" = 'signed_offer_letter'::"text") AND (("employee_id" = "public"."leave_actor_profile_id"()) OR "public"."can_review_employee_profiles"())));



ALTER TABLE "public"."employee_payroll_details" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_payroll_details_select_self_admin" ON "public"."employee_payroll_details" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."leave_actor_profile_id"()) OR "public"."can_review_employee_profiles"()));



ALTER TABLE "public"."employee_profile_change_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_profile_change_requests_select" ON "public"."employee_profile_change_requests" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."leave_actor_profile_id"()) OR "public"."can_review_employee_profiles"()));



ALTER TABLE "public"."employee_schedule_days" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_schedule_days_select" ON "public"."employee_schedule_days" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."employee_schedule_versions"
  WHERE (("employee_schedule_versions"."id" = "employee_schedule_days"."schedule_version_id") AND "public"."timesheet_can_manage_employee"("employee_schedule_versions"."employee_id")))));



ALTER TABLE "public"."employee_schedule_versions" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "employee_schedule_versions_select" ON "public"."employee_schedule_versions" FOR SELECT TO "authenticated" USING ("public"."timesheet_can_manage_employee"("employee_id"));



ALTER TABLE "public"."holiday_calendar" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "holiday_calendar_manage_hr_admin" ON "public"."holiday_calendar" TO "authenticated" USING ("public"."is_hr_admin"()) WITH CHECK ("public"."is_hr_admin"());



CREATE POLICY "holiday_calendar_select" ON "public"."holiday_calendar" FOR SELECT TO "authenticated" USING ((("is_active" = true) OR "public"."is_admin_like"()));



ALTER TABLE "public"."leave_adjustments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_adjustments_select_self_manager_admin" ON "public"."leave_adjustments" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."my_profile_id"()) OR "public"."is_admin_like"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "leave_adjustments"."employee_id") AND ("p"."manager_id" = "public"."my_profile_id"()))))));



ALTER TABLE "public"."leave_approval_history" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_approval_history_insert_manager_hr_admin" ON "public"."leave_approval_history" FOR INSERT TO "authenticated" WITH CHECK (("public"."is_hr_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."leave_requests" "lr"
  WHERE (("lr"."id" = "leave_approval_history"."leave_request_id") AND ("lr"."manager_id" = "public"."my_profile_id"()))))));



CREATE POLICY "leave_approval_history_select_self_manager_admin" ON "public"."leave_approval_history" FOR SELECT TO "authenticated" USING (("public"."is_admin_like"() OR (EXISTS ( SELECT 1
   FROM "public"."leave_requests" "lr"
  WHERE (("lr"."id" = "leave_approval_history"."leave_request_id") AND (("lr"."employee_id" = "public"."my_profile_id"()) OR ("lr"."manager_id" = "public"."my_profile_id"())))))));



ALTER TABLE "public"."leave_balances" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_balances_select_self_manager_admin" ON "public"."leave_balances" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."my_profile_id"()) OR "public"."is_admin_like"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "leave_balances"."employee_id") AND ("p"."manager_id" = "public"."my_profile_id"()))))));



ALTER TABLE "public"."leave_monthly_credits" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_monthly_credits_manage_hr_admin" ON "public"."leave_monthly_credits" TO "authenticated" USING ("public"."is_hr_admin"()) WITH CHECK ("public"."is_hr_admin"());



CREATE POLICY "leave_monthly_credits_select" ON "public"."leave_monthly_credits" FOR SELECT TO "authenticated" USING (("public"."is_admin_like"() OR ("employee_id" = "public"."my_profile_id"())));



ALTER TABLE "public"."leave_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_requests_insert_self" ON "public"."leave_requests" FOR INSERT TO "authenticated" WITH CHECK (("employee_id" = "public"."my_profile_id"()));



CREATE POLICY "leave_requests_manage_hr_admin" ON "public"."leave_requests" TO "authenticated" USING ("public"."is_hr_admin"()) WITH CHECK ("public"."is_hr_admin"());



CREATE POLICY "leave_requests_select_self_manager_admin" ON "public"."leave_requests" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."leave_actor_profile_id"()) OR "public"."is_admin_like"() OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "employee_profile"
  WHERE (("employee_profile"."id" = "leave_requests"."employee_id") AND ("employee_profile"."manager_id" = "public"."leave_actor_profile_id"()))))));



CREATE POLICY "leave_requests_update_manager" ON "public"."leave_requests" FOR UPDATE TO "authenticated" USING (("manager_id" = "public"."my_profile_id"())) WITH CHECK (("manager_id" = "public"."my_profile_id"()));



CREATE POLICY "leave_requests_update_self_pending" ON "public"."leave_requests" FOR UPDATE TO "authenticated" USING ((("employee_id" = "public"."my_profile_id"()) AND ("status" = 'pending_manager'::"text"))) WITH CHECK (("employee_id" = "public"."my_profile_id"()));



ALTER TABLE "public"."leave_settings" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_settings_select" ON "public"."leave_settings" FOR SELECT TO "authenticated" USING (true);



ALTER TABLE "public"."leave_types" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "leave_types_manage_hr_admin" ON "public"."leave_types" TO "authenticated" USING ("public"."is_hr_admin"()) WITH CHECK ("public"."is_hr_admin"());



CREATE POLICY "leave_types_select" ON "public"."leave_types" FOR SELECT TO "authenticated" USING ((("is_active" = true) OR "public"."is_admin_like"()));



ALTER TABLE "public"."onboarding_review_history" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "onboarding_review_history_select" ON "public"."onboarding_review_history" FOR SELECT TO "authenticated" USING ((("employee_id" = "public"."leave_actor_profile_id"()) OR ("public"."current_user_role"() = ANY (ARRAY['admin'::"text", 'hr'::"text"]))));



CREATE POLICY "onboarding_review_history_select_onboarding_reviewers" ON "public"."onboarding_review_history" FOR SELECT TO "authenticated" USING ("public"."can_review_employee_profiles"());



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles_select_direct_reports" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("manager_id" = "public"."leave_actor_profile_id"()));



CREATE POLICY "profiles_select_onboarding_reviewers" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("public"."can_review_employee_profiles"() AND ("role" <> 'payroll'::"text")));



ALTER TABLE "public"."timesheet_entries" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "timesheet_entries_select" ON "public"."timesheet_entries" FOR SELECT TO "authenticated" USING ("public"."timesheet_can_manage_employee"("employee_id"));



ALTER TABLE "public"."timesheet_week_history" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "timesheet_week_history_select" ON "public"."timesheet_week_history" FOR SELECT TO "authenticated" USING ("public"."timesheet_can_manage_employee"("employee_id"));



ALTER TABLE "public"."timesheet_weeks" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "timesheet_weeks_select" ON "public"."timesheet_weeks" FOR SELECT TO "authenticated" USING ("public"."timesheet_can_manage_employee"("employee_id"));





ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";





GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";











































































































































































REVOKE ALL ON FUNCTION "public"."admin_create_department"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_create_department"("p_name" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."admin_create_department"("p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_create_department"("p_name" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_update_department"("p_department_id" "uuid", "p_name" "text", "p_is_active" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."asset_actor_profile_id"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."asset_actor_profile_id"() TO "anon";
GRANT ALL ON FUNCTION "public"."asset_actor_profile_id"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."asset_actor_profile_id"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."calculate_employee_working_leave_days"("p_employee_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."calculate_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."calculate_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."calculate_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."calculate_working_leave_days"("p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."can_access_employee_document_object"("p_object_name" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."can_review_employee_profiles"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."can_review_employee_profiles"() TO "anon";
GRANT ALL ON FUNCTION "public"."can_review_employee_profiles"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."can_review_employee_profiles"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."cancel_own_leave_request"("p_request_id" "uuid") TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_employee_code" "text", "p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_employee_code" "text", "p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_employee_profile"("p_employee_code" "text", "p_full_name" "text", "p_verifinity_email" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_employee_schedule_version"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_employee_schedule_version_admin_internal"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_employee_schedule_version_admin_internal"("p_employee_id" "uuid", "p_working_timezone" "text", "p_effective_from" "date", "p_change_reason" "text", "p_days" "jsonb", "p_submit" boolean, "p_approve_immediately" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."current_user_is_hr_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."current_user_is_hr_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."current_user_is_hr_admin"() TO "service_role";



GRANT ALL ON FUNCTION "public"."current_user_role"() TO "anon";
GRANT ALL ON FUNCTION "public"."current_user_role"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."current_user_role"() TO "service_role";



GRANT ALL ON FUNCTION "public"."enforce_leave_request_date_rules"() TO "anon";
GRANT ALL ON FUNCTION "public"."enforce_leave_request_date_rules"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."enforce_leave_request_date_rules"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_all_timesheet_weeks"("p_week_start" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."generate_current_and_next_timesheets"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_current_and_next_timesheets"() TO "anon";
GRANT ALL ON FUNCTION "public"."generate_current_and_next_timesheets"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_current_and_next_timesheets"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_timesheet_week"("p_employee_id" "uuid", "p_week_start" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."generate_timesheet_week_without_auto_approval"("p_employee_id" "uuid", "p_week_start" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_timesheet_week_without_auto_approval"("p_employee_id" "uuid", "p_week_start" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_basic_profile_by_id"("p_profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_basic_profile_by_id"("p_profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_basic_profile_by_id"("p_profile_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_monthly_leave_report"("p_start_date" "date", "p_end_date" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_timesheet_entry_audit"("p_entry_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."is_admin_like"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_admin_like"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_admin_like"() TO "service_role";



GRANT ALL ON FUNCTION "public"."is_hr_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_hr_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_hr_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."leave_actor_profile_id"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."leave_actor_profile_id"() TO "anon";
GRANT ALL ON FUNCTION "public"."leave_actor_profile_id"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."leave_actor_profile_id"() TO "service_role";



GRANT ALL ON FUNCTION "public"."leave_year_for_date"("p_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."leave_year_for_date"("p_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."leave_year_for_date"("p_date" "date") TO "service_role";



GRANT ALL ON FUNCTION "public"."link_profile_by_email"() TO "anon";
GRANT ALL ON FUNCTION "public"."link_profile_by_email"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."link_profile_by_email"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."manager_leave_action"("p_request_id" "uuid", "p_action" "text", "p_comments" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."my_profile_id"() TO "anon";
GRANT ALL ON FUNCTION "public"."my_profile_id"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."my_profile_id"() TO "service_role";



GRANT ALL ON FUNCTION "public"."preserve_closed_leave_balance"() TO "anon";
GRANT ALL ON FUNCTION "public"."preserve_closed_leave_balance"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."preserve_closed_leave_balance"() TO "service_role";



GRANT ALL ON FUNCTION "public"."recalculate_leave_balances"("p_employee_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."recalculate_leave_balances"("p_employee_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."recalculate_leave_balances"("p_employee_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."refresh_current_timesheet_after_profile_change"() TO "anon";
GRANT ALL ON FUNCTION "public"."refresh_current_timesheet_after_profile_change"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."refresh_current_timesheet_after_profile_change"() TO "service_role";



GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_holiday_change"() TO "anon";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_holiday_change"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_holiday_change"() TO "service_role";



GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_leave_change"() TO "anon";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_leave_change"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_leave_change"() TO "service_role";



GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_schedule_change"() TO "anon";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_schedule_change"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."refresh_timesheets_after_schedule_change"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."register_employee_onboarding_document"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."register_employee_onboarding_document_immediate"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."register_employee_onboarding_document_immediate"("p_document_type" "text", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."register_employee_signed_offer_letter"("p_employee_id" "uuid", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."register_employee_signed_offer_letter"("p_employee_id" "uuid", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."register_employee_signed_offer_letter"("p_employee_id" "uuid", "p_file_name" "text", "p_file_path" "text", "p_storage_bucket" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."review_employee_onboarding"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."review_employee_onboarding_without_staging"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_employee_onboarding_without_staging"("p_employee_id" "uuid", "p_action" "text", "p_comments" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."review_employee_schedule_version"("p_schedule_version_id" "uuid", "p_action" "text", "p_comments" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_employee_schedule_version"("p_schedule_version_id" "uuid", "p_action" "text", "p_comments" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."review_employee_schedule_version"("p_schedule_version_id" "uuid", "p_action" "text", "p_comments" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."review_timesheet_week"("p_week_id" "uuid", "p_action" "text", "p_comments" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_timesheet_week"("p_week_id" "uuid", "p_action" "text", "p_comments" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."review_timesheet_week"("p_week_id" "uuid", "p_action" "text", "p_comments" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."run_monthly_leave_credit"() TO "anon";
GRANT ALL ON FUNCTION "public"."run_monthly_leave_credit"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."run_monthly_leave_credit"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."save_own_employee_asset"("p_asset_type" "text", "p_make" "text", "p_serial_number" "text", "p_issued_date" "date", "p_asset_condition" "text", "p_asset_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."set_leave_request_submission_context"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_leave_request_submission_context"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_leave_request_submission_context"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."submit_employee_onboarding"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_employee_onboarding_apply_immediately"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_employee_onboarding_apply_immediately"("p_phone" "text", "p_personal_email" "text", "p_bank_account_number" "text", "p_bank_ifsc" "text", "p_bank_name" "text", "p_pan_number" "text", "p_aadhaar_number" "text", "p_uan_number" "text", "p_pf_number" "text", "p_date_of_birth" "date", "p_gender" "text", "p_earlier_epf_member" "text", "p_earlier_eps_member" "text", "p_previous_epf_account_number" "text", "p_father_spouse_name" "text", "p_marital_status" "text", "p_pf_declaration_agreed" boolean, "p_emergency_contact_name" "text", "p_emergency_contact_phone" "text", "p_address" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."submit_employee_related_changes_for_review"("p_section" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_employee_schedule_version"("p_schedule_version_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_employee_schedule_version"("p_schedule_version_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_employee_schedule_version"("p_schedule_version_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."submit_leave_request"("p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."submit_leave_request_for_employee"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."submit_timesheet_week"("p_week_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."sync_all_leave_balances"() TO "anon";
GRANT ALL ON FUNCTION "public"."sync_all_leave_balances"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."sync_all_leave_balances"() TO "service_role";



GRANT ALL ON FUNCTION "public"."sync_employee_leave_balance"() TO "anon";
GRANT ALL ON FUNCTION "public"."sync_employee_leave_balance"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."sync_employee_leave_balance"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."sync_leave_balances_from_policy"("p_employee_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."sync_profile_leave_balance"() TO "anon";
GRANT ALL ON FUNCTION "public"."sync_profile_leave_balance"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."sync_profile_leave_balance"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."timesheet_actor_profile_id"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."timesheet_actor_profile_id"() TO "anon";
GRANT ALL ON FUNCTION "public"."timesheet_actor_profile_id"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."timesheet_actor_profile_id"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."timesheet_can_manage_employee"("p_employee_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."unlock_timesheet_week"("p_week_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."unlock_timesheet_week"("p_week_id" "uuid", "p_reason" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."unlock_timesheet_week"("p_week_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_employee_employment_info"("p_employee_id" "uuid", "p_employee_code" "text", "p_department_id" "uuid", "p_designation" "text", "p_manager_id" "uuid", "p_date_of_joining" "date", "p_employment_status" "text", "p_role" "text", "p_is_active" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") TO "anon";
GRANT ALL ON FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_employee_timesheet_lifecycle"("p_employee_id" "uuid", "p_last_working_date" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_own_leave_request"("p_request_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_timesheet_entry"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_timesheet_entry_without_auto_approval"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_timesheet_entry_without_auto_approval"("p_entry_id" "uuid", "p_actual_login_local" timestamp without time zone, "p_actual_logout_local" timestamp without time zone, "p_employee_remarks" "text", "p_edit_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_employee_leave_request"("p_employee_id" "uuid", "p_leave_type_id" "uuid", "p_start_date" "date", "p_end_date" "date", "p_is_half_day" boolean, "p_half_day_date" "date", "p_exclude_request_id" "uuid") TO "service_role";
























GRANT ALL ON TABLE "public"."audit_logs" TO "anon";
GRANT ALL ON TABLE "public"."audit_logs" TO "authenticated";
GRANT ALL ON TABLE "public"."audit_logs" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."departments" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."departments" TO "authenticated";
GRANT ALL ON TABLE "public"."departments" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_assets" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_assets" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_documents" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_documents" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_documents" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_payroll_details" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_payroll_details" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_payroll_details" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_profile_change_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_profile_change_requests" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_schedule_days" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_schedule_days" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."employee_schedule_versions" TO "authenticated";
GRANT ALL ON TABLE "public"."employee_schedule_versions" TO "service_role";



GRANT ALL ON TABLE "public"."holiday_calendar" TO "anon";
GRANT ALL ON TABLE "public"."holiday_calendar" TO "authenticated";
GRANT ALL ON TABLE "public"."holiday_calendar" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."leave_adjustments" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_adjustments" TO "service_role";



GRANT ALL ON TABLE "public"."leave_approval_history" TO "anon";
GRANT ALL ON TABLE "public"."leave_approval_history" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_approval_history" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."leave_balances" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_balances" TO "service_role";



GRANT ALL ON TABLE "public"."leave_monthly_credits" TO "anon";
GRANT ALL ON TABLE "public"."leave_monthly_credits" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_monthly_credits" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."leave_requests" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."leave_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_requests" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."leave_settings" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_settings" TO "service_role";



GRANT ALL ON TABLE "public"."leave_types" TO "anon";
GRANT ALL ON TABLE "public"."leave_types" TO "authenticated";
GRANT ALL ON TABLE "public"."leave_types" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."onboarding_review_history" TO "authenticated";
GRANT ALL ON TABLE "public"."onboarding_review_history" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."timesheet_entries" TO "authenticated";
GRANT ALL ON TABLE "public"."timesheet_entries" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."timesheet_week_history" TO "authenticated";
GRANT ALL ON TABLE "public"."timesheet_week_history" TO "service_role";



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."timesheet_weeks" TO "authenticated";
GRANT ALL ON TABLE "public"."timesheet_weeks" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";

































-- Storage policies for the employee-documents bucket (from the storage schema dump).
CREATE POLICY "Employees can upload own storage documents" ON "storage"."objects" FOR INSERT TO "authenticated" WITH CHECK ((("bucket_id" = 'employee-documents'::"text") AND (("storage"."foldername"("name"))[1] = ("auth"."uid"())::"text")));

CREATE POLICY "Employees can view own storage documents" ON "storage"."objects" FOR SELECT TO "authenticated" USING ((("bucket_id" = 'employee-documents'::"text") AND (("storage"."foldername"("name"))[1] = ("auth"."uid"())::"text")));

CREATE POLICY "employee_documents_storage_delete" ON "storage"."objects" FOR DELETE TO "authenticated" USING ((("bucket_id" = 'employee-documents'::"text") AND "public"."can_access_employee_document_object"("name")));

CREATE POLICY "employee_documents_storage_insert" ON "storage"."objects" FOR INSERT TO "authenticated" WITH CHECK ((("bucket_id" = 'employee-documents'::"text") AND "public"."can_access_employee_document_object"("name")));

CREATE POLICY "employee_documents_storage_select" ON "storage"."objects" FOR SELECT TO "authenticated" USING ((("bucket_id" = 'employee-documents'::"text") AND "public"."can_access_employee_document_object"("name")));

