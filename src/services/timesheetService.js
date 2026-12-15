import { supabase } from "./supabaseClient";

function toDateKey(date) {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function parseDateKey(value) {
  if (!value) return null;

  const [year, month, day] = value.split("-").map(Number);
  const date = new Date(year, month - 1, day);
  return Number.isNaN(date.getTime()) ? null : date;
}

export function getWeekStartKey(value = new Date()) {
  const date = value instanceof Date ? new Date(value) : parseDateKey(value);
  if (!date) throw new Error("A valid week date is required.");

  const isoWeekday = date.getDay() === 0 ? 7 : date.getDay();
  date.setDate(date.getDate() - (isoWeekday - 1));
  return toDateKey(date);
}

export function shiftWeekKey(weekStart, weeks) {
  const date = parseDateKey(weekStart);
  if (!date) throw new Error("A valid week-start date is required.");

  date.setDate(date.getDate() + weeks * 7);
  return toDateKey(date);
}

export function getWeekEndKey(weekStart) {
  const date = parseDateKey(weekStart);
  if (!date) return "";

  date.setDate(date.getDate() + 6);
  return toDateKey(date);
}

export function formatTimesheetDate(value, options = {}) {
  const date = parseDateKey(value);
  if (!date) return "-";

  return date.toLocaleDateString("en-IN", {
    day: "2-digit",
    month: "short",
    year: options.includeYear === false ? undefined : "numeric",
    ...options,
  });
}

export function formatTimeInTimezone(value, timezone) {
  if (!value) return "-";

  return new Intl.DateTimeFormat("en-IN", {
    hour: "2-digit",
    minute: "2-digit",
    hour12: true,
    timeZone: timezone || "UTC",
  }).format(new Date(value));
}

export function toTimezoneDateTimeInput(value, timezone) {
  if (!value) return "";

  const parts = new Intl.DateTimeFormat("en-CA", {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
    timeZone: timezone || "UTC",
  })
    .formatToParts(new Date(value))
    .reduce((result, part) => {
      result[part.type] = part.value;
      return result;
    }, {});

  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`;
}

async function getCurrentTimesheetProfile() {
  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError) throw userError;
  if (!user?.id) throw new Error("You must be signed in.");

  const { data, error } = await supabase
    .from("profiles")
    .select("id, full_name, employee_code, role, manager_id, is_active")
    .eq("auth_user_id", user.id)
    .maybeSingle();

  if (error) throw error;
  if (!data?.id || data.is_active === false) {
    throw new Error("No active employee profile is linked to this login.");
  }

  return data;
}

async function loadTimesheetWeek(employeeId, weekStart) {
  const { data: week, error: weekError } = await supabase
    .from("timesheet_weeks")
    .select(
      `
      id,
      employee_id,
      manager_id,
      week_start,
      week_end,
      status,
      submitted_by,
      submitted_at,
      manager_comments,
      approved_by,
      approved_at,
      locked_by,
      locked_at,
      auto_closed_at,
      created_at,
      updated_at,
      employee:profiles!timesheet_weeks_employee_id_fkey (
        id,
        full_name,
        employee_code,
        designation,
        department_id,
        manager_id
      ),
      approver:profiles!timesheet_weeks_approved_by_fkey (
        id,
        full_name
      )
    `,
    )
    .eq("employee_id", employeeId)
    .eq("week_start", weekStart)
    .maybeSingle();

  if (weekError) throw weekError;
  if (!week) return null;

  const { data: entries, error: entriesError } = await supabase
    .from("timesheet_entries")
    .select(
      `
      id,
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
      hours_worked,
      paid_hours,
      billable_hours,
      overtime_hours,
      holiday_work_hours,
      leave_hours,
      is_holiday,
      client_site_id,
      day_status,
      leave_request_id,
      leave_type_id,
      holiday_id,
      is_full_day_leave,
      employee_remarks,
      edit_reason,
      entry_source,
      manually_modified,
      last_modified_by,
      last_modified_at,
      created_at,
      updated_at,
      leave_type:leave_types (
        id,
        code,
        name,
        is_paid
      ),
      holiday:holiday_calendar (
        id,
        name,
        holiday_date
      )
    `,
    )
    .eq("week_id", week.id)
    .order("work_date");

  if (entriesError) throw entriesError;

  return { ...week, entries: entries || [] };
}

export async function getTimesheetWeek(
  weekStart = getWeekStartKey(),
  employeeId = null,
) {
  const profile = await getCurrentTimesheetProfile();
  const targetEmployeeId = employeeId || profile.id;

  const { error } = await supabase.rpc("generate_timesheet_week", {
    p_employee_id: targetEmployeeId,
    p_week_start: weekStart,
  });

  if (error) throw error;

  return loadTimesheetWeek(targetEmployeeId, weekStart);
}

export async function updateTimesheetEntry(entryId, payload) {
  const { data, error } = await supabase.rpc("update_timesheet_entry", {
    p_entry_id: entryId,
    p_actual_login_local: payload.actualLoginLocal,
    p_actual_logout_local: payload.actualLogoutLocal,
    p_employee_remarks: payload.remarks || "",
    p_edit_reason: payload.editReason || "",
  });

  if (error) throw error;
  return data;
}

export async function submitTimesheetWeek(weekId) {
  const { data, error } = await supabase.rpc("submit_timesheet_week", {
    p_week_id: weekId,
  });

  if (error) throw error;
  return data;
}

/** Admin/HR only. action: "approve" or "return" (return needs comments). */
export async function reviewTimesheetWeek(weekId, action, comments = "") {
  const { data, error } = await supabase.rpc("review_timesheet_week", {
    p_week_id: weekId,
    p_action: action,
    p_comments: comments,
  });

  if (error) throw error;
  return data;
}

export async function getEmployeeSchedules(employeeId = null) {
  const profile = await getCurrentTimesheetProfile();
  const targetEmployeeId = employeeId || profile.id;

  const { data, error } = await supabase
    .from("employee_schedule_versions")
    .select(
      `
      id,
      employee_id,
      working_timezone,
      effective_from,
      effective_to,
      status,
      change_reason,
      submitted_by,
      submitted_at,
      reviewed_by,
      reviewed_at,
      review_comments,
      created_by,
      created_at,
      updated_at,
      days:employee_schedule_days (
        id,
        iso_weekday,
        is_working_day,
        login_time,
        logout_time
      )
    `,
    )
    .eq("employee_id", targetEmployeeId)
    .order("effective_from", { ascending: false });

  if (error) throw error;

  return (data || []).map((schedule) => ({
    ...schedule,
    days: [...(schedule.days || [])].sort(
      (first, second) => first.iso_weekday - second.iso_weekday,
    ),
  }));
}

export async function createEmployeeScheduleVersion(payload) {
  const { data, error } = await supabase.rpc(
    "create_employee_schedule_version",
    {
      p_employee_id: payload.employeeId || null,
      p_working_timezone: payload.workingTimezone,
      p_effective_from: payload.effectiveFrom,
      p_change_reason: payload.changeReason || "",
      p_days: payload.days,
      p_submit: payload.submit !== false,
      p_approve_immediately: Boolean(payload.approveImmediately),
    },
  );

  if (error) throw error;
  return data;
}

export async function getTimesheetReviewWeeks({
  weekStart,
  status = "submitted",
} = {}) {
  let query = supabase
    .from("timesheet_weeks")
    .select(
      `
      id,
      employee_id,
      manager_id,
      week_start,
      week_end,
      status,
      submitted_at,
      auto_closed_at,
      manager_comments,
      approved_by,
      approved_at,
      employee:profiles!timesheet_weeks_employee_id_fkey (
        id,
        full_name,
        employee_code,
        designation,
        department_id,
        manager_id
      ),
      approver:profiles!timesheet_weeks_approved_by_fkey (
        id,
        full_name
      )
    `,
    )
    .order("week_start", { ascending: false })
    .order("submitted_at", { ascending: true });

  if (weekStart) query = query.eq("week_start", weekStart);
  if (status && status !== "all") query = query.eq("status", status);

  const { data: weeks, error } = await query;
  if (error) throw error;

  if (!weeks?.length) return [];

  const weekIds = weeks.map((week) => week.id);
  const { data: entries, error: entriesError } = await supabase
    .from("timesheet_entries")
    .select(
      `
      id,
      week_id,
      work_date,
      working_timezone,
      scheduled_login_at,
      scheduled_logout_at,
      actual_login_at,
      actual_logout_at,
      hours_worked,
      paid_hours,
      billable_hours,
      overtime_hours,
      holiday_work_hours,
      leave_hours,
      is_holiday,
      client_site_id,
      day_status,
      is_full_day_leave,
      employee_remarks,
      edit_reason,
      entry_source,
      manually_modified,
      leave_type:leave_types (
        code,
        name,
        is_paid
      )
    `,
    )
    .in("week_id", weekIds)
    .order("work_date");

  if (entriesError) throw entriesError;

  const entriesByWeek = new Map();
  for (const entry of entries || []) {
    const rows = entriesByWeek.get(entry.week_id) || [];
    rows.push(entry);
    entriesByWeek.set(entry.week_id, rows);
  }

  return weeks.map((week) => ({
    ...week,
    entries: entriesByWeek.get(week.id) || [],
  }));
}

export async function getTimesheetEntryAudit(entryId) {
  const { data, error } = await supabase.rpc("get_timesheet_entry_audit", {
    p_entry_id: entryId,
  });

  if (error) throw error;
  return data || [];
}

export async function getTimesheetAdminEmployees() {
  const { data, error } = await supabase
    .from("profiles")
    .select(
      `
      id,
      employee_code,
      full_name,
      designation,
      department_id,
      manager_id,
      date_of_joining,
      last_working_date,
      is_active
    `,
    )
    .order("full_name");

  if (error) throw error;
  return data || [];
}

export async function generateAllTimesheets(weekStart = getWeekStartKey()) {
  const { data, error } = await supabase.rpc("generate_all_timesheet_weeks", {
    p_week_start: weekStart,
  });

  if (error) throw error;
  return data;
}

export async function updateEmployeeTimesheetLifecycle(
  employeeId,
  lastWorkingDate,
) {
  const { data, error } = await supabase.rpc(
    "update_employee_timesheet_lifecycle",
    {
      p_employee_id: employeeId,
      p_last_working_date: lastWorkingDate || null,
    },
  );

  if (error) throw error;
  return data;
}

export function buildTimesheetExportRows(weeks) {
  return weeks.flatMap((week) =>
    (week.entries || []).map((entry) => ({
      "Employee Name": week.employee?.full_name || "",
      "Employee Code": week.employee?.employee_code || "",
      "Week Start": week.week_start,
      "Week End": week.week_end,
      "Work Date": entry.work_date,
      Day: new Intl.DateTimeFormat("en-IN", { weekday: "long" }).format(
        parseDateKey(entry.work_date),
      ),
      Login: formatTimeInTimezone(
        entry.actual_login_at,
        entry.working_timezone,
      ),
      Logout: formatTimeInTimezone(
        entry.actual_logout_at,
        entry.working_timezone,
      ),
      "Hours Worked": Number(entry.hours_worked || 0),
      "Day Status": entry.day_status,
      "Leave Type": entry.leave_type?.name || "",
      "Employee Remarks": entry.employee_remarks || "",
      "Edit Reason": entry.edit_reason || "",
      "Record Status": week.status,
    })),
  );
}

/**
 * Explains billable hours that are missing because a day had no client assignment.
 * Returns "" when every day with hours belongs to a client site.
 */
export function unassignedBillableNote(entries = []) {
  const daysWithHours = entries.filter(
    (entry) => Number(entry.hours_worked || 0) > 0 || Number(entry.paid_hours || 0) > 0,
  );
  const unassigned = daysWithHours.filter((entry) => !entry.client_site_id);
  if (!unassigned.length) return "";
  if (unassigned.length === daysWithHours.length) {
    return "Not billable: no client assignment for this week";
  }
  return `${unassigned.length} day(s) not billable: no client assignment`;
}
