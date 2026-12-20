-- Production had EXECUTE on these two RPCs revoked from "authenticated" (and granted to "anon"),
-- so signed-in users got "permission denied for function submit_timesheet_week".
-- Staging never had that revoke, so the gap didn't show in testing.
-- Both functions are SECURITY DEFINER and check the caller's profile and role themselves:
-- submit allows the week's owner or Admin/HR; review allows manager/Admin/HR.
-- Neither works without a signed-in profile, so "anon" loses nothing it could use.

grant execute on function public.submit_timesheet_week(uuid) to authenticated;
grant execute on function public.review_timesheet_week(uuid, text, text) to authenticated;

revoke execute on function public.submit_timesheet_week(uuid) from anon;
revoke execute on function public.review_timesheet_week(uuid, text, text) from anon;
