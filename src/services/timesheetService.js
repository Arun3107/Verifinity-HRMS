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
      overtime_status,
      overtime_decision_note,
      overtime_decided_at,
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
      attachments:timesheet_entry_attachments (count),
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
    .order("effective_from", { ascending: false })
    .order("created_at", { ascending: false });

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
      employee_id,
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
      overtime_status,
      overtime_decision_note,
      overtime_decided_at,
      leave_hours,
      is_holiday,
      client_site_id,
      day_status,
      is_full_day_leave,
      employee_remarks,
      edit_reason,
      entry_source,
      manually_modified,
      attachments:timesheet_entry_attachments (count),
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
 * The employee's client-site assignments that overlap the week starting weekStart.
 */
export async function getWeekAssignments(employeeId, weekStart) {
  const weekEnd = getWeekEndKey(weekStart);
  const { data, error } = await supabase
    .from("employee_assignments")
    .select(
      "id, client_site_id, effective_from, effective_to, is_billable, site:client_sites (id, name, client:clients (id, name))",
    )
    .eq("employee_id", employeeId)
    .lte("effective_from", weekEnd)
    .or(`effective_to.is.null,effective_to.gte.${weekStart}`)
    .order("effective_from");

  if (error) throw error;
  return data || [];
}

function assignmentOn(assignments, dateKey) {
  return assignments.find(
    (assignment) =>
      assignment.effective_from <= dateKey &&
      (!assignment.effective_to || assignment.effective_to >= dateKey),
  );
}

function weekDateKeys(weekStart) {
  return Array.from({ length: 7 }, (_, index) => {
    const date = parseDateKey(weekStart);
    date.setDate(date.getDate() + index);
    return toDateKey(date);
  });
}

/**
 * Tells the employee which client site this week's hours belong to and whether they are billed.
 * Returns { tone, lines } for a banner; tone is "info" when everything is billable, else "warning".
 */
export function describeWeekAssignment(assignments = [], weekStart) {
  if (!weekStart) return null;

  const days = weekDateKeys(weekStart);
  const weekEnd = days[6];

  if (!assignments.length) {
    return {
      tone: "warning",
      lines: [
        "Not assigned to a client site this week, so your hours aren't billed to a client and the company holiday calendar applies.",
        "If you work for a client, ask HR to assign you.",
      ],
    };
  }

  const shortDate = (key) => formatTimesheetDate(key, { includeYear: false });
  const lines = assignments.map((assignment) => {
    const site = assignment.site;
    const name = site?.client?.name ? `${site.client.name} – ${site.name}` : site?.name || "Client site";
    const from = assignment.effective_from > weekStart ? ` from ${shortDate(assignment.effective_from)}` : "";
    const to =
      assignment.effective_to && assignment.effective_to < weekEnd
        ? ` until ${shortDate(assignment.effective_to)}`
        : "";
    return `${name}${from}${to} · ${assignment.is_billable ? "Billable" : "Not billable"}`;
  });

  const uncovered = days.filter((day) => !assignmentOn(assignments, day)).length;
  const anyNotBillable = assignments.some((assignment) => !assignment.is_billable);

  if (uncovered) {
    lines.push(`No client site on ${uncovered} day(s) this week; hours on those days aren't billed.`);
  }
  if (anyNotBillable) {
    lines.push("Hours at a site marked Not billable aren't billed to the client.");
  }
  if (uncovered || anyNotBillable) {
    lines.push("Ask HR if this is wrong.");
  }

  return { tone: uncovered || anyNotBillable ? "warning" : "info", lines };
}

/**
 * Explains billable hours that are missing because a day had no client assignment,
 * or (when assignments are given) because the day's assignment is not billable.
 * Returns "" when every day with hours is billable.
 */
export function unassignedBillableNote(entries = [], assignments = null) {
  const daysWithHours = entries.filter(
    (entry) => Number(entry.hours_worked || 0) > 0 || Number(entry.paid_hours || 0) > 0,
  );
  const unassigned = daysWithHours.filter((entry) => !entry.client_site_id);
  const notBillable = assignments
    ? daysWithHours.filter(
        (entry) =>
          entry.client_site_id && assignmentOn(assignments, entry.work_date)?.is_billable === false,
      )
    : [];

  const notes = [];
  if (unassigned.length) {
    notes.push(
      unassigned.length === daysWithHours.length
        ? "Not billable: no client assignment for this week"
        : `${unassigned.length} day(s) not billable: no client assignment`,
    );
  }
  if (notBillable.length) {
    notes.push(
      notBillable.length === daysWithHours.length
        ? "Not billable: this week's client assignment is marked not billable"
        : `${notBillable.length} day(s) not billable: client assignment marked not billable`,
    );
  }
  return notes.join(" · ");
}

// ---- Day attachments (documents and screenshots on a timesheet day) ----

const ATTACHMENT_BUCKET = "timesheet-attachments";
export const ATTACHMENT_MAX_BYTES = 5 * 1024 * 1024;
export const ATTACHMENT_MAX_PER_DAY = 5;
const ATTACHMENT_TYPES = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  pdf: "application/pdf",
  eml: "message/rfc822",
  msg: "application/vnd.ms-outlook",
};
export const ATTACHMENT_ACCEPT = Object.keys(ATTACHMENT_TYPES)
  .map((extension) => `.${extension}`)
  .join(",");

function attachmentMimeType(fileName) {
  const extension = fileName.split(".").pop()?.toLowerCase();
  return ATTACHMENT_TYPES[extension] || null;
}

export async function getEntryAttachments(entryId) {
  const { data, error } = await supabase
    .from("timesheet_entry_attachments")
    .select("id, entry_id, storage_path, file_name, mime_type, size_bytes, created_at")
    .eq("entry_id", entryId)
    .order("created_at");

  if (error) throw error;
  return data || [];
}

// Number of attachments on an entry the current user can see (embedded in entry queries).
export function attachmentCount(entry) {
  return entry?.attachments?.[0]?.count || 0;
}

export async function uploadEntryAttachment(entry, file) {
  const mimeType = attachmentMimeType(file.name);
  if (!mimeType) {
    throw new Error("Only PNG, JPG, PDF, EML and MSG files can be attached.");
  }
  if (file.size > ATTACHMENT_MAX_BYTES) {
    throw new Error(`${file.name} is larger than 5 MB.`);
  }

  const safeFileName = file.name.replace(/[^a-zA-Z0-9._-]/g, "_");
  const filePath = `${entry.employee_id}/${entry.id}/${Date.now()}-${safeFileName}`;

  const { error: uploadError } = await supabase.storage
    .from(ATTACHMENT_BUCKET)
    // Re-wrap so the upload carries our MIME type: browsers often leave .eml/.msg untyped,
    // and supabase-js sends a File's own type (application/octet-stream), which the bucket rejects.
    .upload(filePath, new Blob([file], { type: mimeType }), { contentType: mimeType, upsert: false });

  if (uploadError) throw uploadError;

  const { data, error } = await supabase.rpc("add_timesheet_entry_attachment", {
    p_entry_id: entry.id,
    p_storage_path: filePath,
    p_file_name: file.name,
    p_mime_type: mimeType,
    p_size_bytes: file.size,
  });

  if (error) {
    await supabase.storage.from(ATTACHMENT_BUCKET).remove([filePath]);
    throw error;
  }

  return data;
}

export async function removeEntryAttachment(attachmentId) {
  const { data: storagePath, error } = await supabase.rpc(
    "remove_timesheet_entry_attachment",
    { p_attachment_id: attachmentId },
  );

  if (error) throw error;

  if (storagePath) {
    await supabase.storage.from(ATTACHMENT_BUCKET).remove([storagePath]);
  }
}

// Short-lived link (5 minutes) to open an attachment.
export async function createAttachmentSignedUrl(storagePath) {
  const { data, error } = await supabase.storage
    .from(ATTACHMENT_BUCKET)
    .createSignedUrl(storagePath, 60 * 5);

  if (error) throw error;
  return data?.signedUrl;
}

export function formatFileSize(bytes) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

// Days outside any work schedule are stored as missing_entry; show them as not scheduled.
export function displayDayStatus(entry) {
  if (
    entry?.day_status === "missing_entry" &&
    !entry.scheduled_login_at &&
    !entry.actual_login_at
  ) {
    return "not_scheduled";
  }
  return entry?.day_status;
}

// Month a week belongs to: the month of its Thursday (ISO-week convention), so a week that
// spans two months counts toward the month holding most of its days.
export function weekMonthKey(weekStart) {
  const date = parseDateKey(weekStart);
  date.setDate(date.getDate() + 3);
  return toDateKey(new Date(date.getFullYear(), date.getMonth(), 1));
}

// Totals for one employee's entries in a calendar month (only weeks already generated).
export async function getMonthTotals(employeeId, monthKey) {
  const start = parseDateKey(monthKey);
  const end = new Date(start.getFullYear(), start.getMonth() + 1, 0);

  const { data, error } = await supabase
    .from("timesheet_entries")
    .select(
      "hours_worked, paid_hours, billable_hours, overtime_hours, holiday_work_hours, day_status, scheduled_login_at, leave_type_id",
    )
    .eq("employee_id", employeeId)
    .gte("work_date", monthKey)
    .lte("work_date", toDateKey(end));

  if (error) throw error;

  const sum = (field) =>
    (data || []).reduce((total, row) => total + Number(row[field] || 0), 0);

  return {
    worked: sum("hours_worked"),
    paid: sum("paid_hours"),
    billable: sum("billable_hours"),
    overtime: sum("overtime_hours") + sum("holiday_work_hours"),
    missingDays: (data || []).filter(
      (row) =>
        row.day_status === "missing_entry" &&
        row.scheduled_login_at &&
        !row.leave_type_id,
    ).length,
    lossOfPayDays: (data || []).filter((row) => row.day_status === "loss_of_pay")
      .length,
  };
}

// Admin/HR approve or reject a day's overtime / holiday work. A note is required to reject.
export async function decideOvertime(entryId, decision, note = "") {
  const { data, error } = await supabase.rpc("decide_timesheet_overtime", {
    p_entry_id: entryId,
    p_decision: decision,
    p_note: note,
  });

  if (error) throw error;
  return data;
}

export const OVERTIME_STATUS_LABELS = {
  pending: "OT pending",
  approved: "OT approved",
  rejected: "OT rejected",
};
