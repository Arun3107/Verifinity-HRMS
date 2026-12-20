-- Overtime proof comes from the employee; Admin/HR only audit it.
--
-- Before: Admin/HR could add or remove files on another employee's day (submitted week, or
-- approved week with pending overtime), and the employee could not add proof once the week
-- was submitted. A rejected day stayed rejected even after proof arrived.
--
-- Now:
--   * Only the employee the day belongs to can add or remove its files.
--     - Draft or returned week: any day, as before.
--     - Submitted or approved week: only days whose overtime is pending or rejected, so the
--       client's approval can be attached when it arrives. Never once the week is locked.
--   * Admin/HR can still open every file and approve or reject overtime (unchanged), but
--     cannot add or remove files on anyone else's day. On their own timesheet they follow
--     the same employee rules. This replaces the Admin/HR attachment rights that
--     20261220130000_allow_self_timesheet_approval and
--     20261220140000_admin_self_overtime_decision gave this function. An admin may still
--     approve or reject their own overtime (decide_timesheet_overtime is unchanged here).
--   * When the employee adds a file to a day whose overtime was rejected, the overtime goes
--     back to pending for Admin/HR to review again. The reset is written to audit_logs.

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
      and actor.profile_id = timesheet_entries.employee_id
      and (
        timesheet_weeks.status in ('draft', 'returned')
        or (
          timesheet_weeks.status in ('submitted', 'approved')
          and timesheet_entries.overtime_status in ('pending', 'rejected')
        )
      )
  );
$$;

-- New proof on a rejected day sends the overtime back to pending.
create or replace function public.reopen_overtime_after_new_proof()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_entry public.timesheet_entries%rowtype;
begin
  select timesheet_entries.* into v_entry
  from public.timesheet_entries
  where timesheet_entries.id = new.entry_id;

  if v_entry.overtime_status <> 'rejected' or new.uploaded_by <> v_entry.employee_id then
    return new;
  end if;

  -- compute_timesheet_entry_hours keeps 'pending' and clears the old decision.
  update public.timesheet_entries
  set overtime_status = 'pending',
      overtime_decided_hours = null,
      updated_at = now()
  where timesheet_entries.id = new.entry_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, old_value, new_value)
  values (
    new.uploaded_by,
    'timesheet_overtime_reopened',
    'timesheet_entry',
    new.entry_id,
    jsonb_build_object(
      'overtime_status', 'rejected',
      'edit_reason', v_entry.overtime_decision_note
    ),
    jsonb_build_object('overtime_status', 'pending', 'file_name', new.file_name)
  );

  return new;
end;
$$;

revoke execute on function public.reopen_overtime_after_new_proof() from public, anon, authenticated;

drop trigger if exists reopen_overtime_after_new_proof on public.timesheet_entry_attachments;
create trigger reopen_overtime_after_new_proof
after insert on public.timesheet_entry_attachments
for each row execute function public.reopen_overtime_after_new_proof();
