import { supabase } from "./supabaseClient";
import { getLocalDateKey, parseDateOnly } from "../utils/leaveUtils";

function getMonthRange(monthKey) {
  const [year, month] = monthKey.split("-").map(Number);

  if (!year || !month || month < 1 || month > 12) {
    throw new Error("Select a valid report month.");
  }

  const start = new Date(year, month - 1, 1);
  const end = new Date(year, month, 0);

  return {
    start,
    end,
    startDate: getLocalDateKey(start),
    endDate: getLocalDateKey(end),
  };
}

function aggregateEmployeeDays(requests, predicate = () => true) {
  const rows = new Map();

  for (const request of requests) {
    if (!predicate(request)) continue;

    const days = Number(request.days || 0);

    if (!request.employee_id || days <= 0) continue;

    const current = rows.get(request.employee_id) || {
      employeeId: request.employee_id,
      employeeCode: request.employee_code || "-",
      employeeName: request.employee_name || "Unknown employee",
      departmentId: request.department_id || "",
      departmentName: request.department_name || "Unassigned",
      days: 0,
    };

    current.days += days;
    rows.set(request.employee_id, current);
  }

  return [...rows.values()]
    .map((row) => ({
      ...row,
      days: Math.round(row.days * 2) / 2,
    }))
    .sort(
      (first, second) =>
        first.departmentName.localeCompare(second.departmentName) ||
        first.employeeName.localeCompare(second.employeeName),
    );
}

export async function getMonthlyLeaveReports(monthKey) {
  const { startDate, endDate } = getMonthRange(monthKey);
  const { data, error } = await supabase.rpc("get_monthly_leave_report", {
    p_start_date: startDate,
    p_end_date: endDate,
  });

  if (error) throw error;

  const requests = data || [];

  return {
    leaveTaken: aggregateEmployeeDays(requests),
    lop: aggregateEmployeeDays(requests, (request) => request.is_lop),
  };
}

function formatTimesheetTime(value, timezone) {
  if (!value) return "";

  return new Intl.DateTimeFormat("en-IN", {
    hour: "2-digit",
    minute: "2-digit",
    hour12: true,
    timeZone: timezone || "UTC",
  }).format(new Date(value));
}

export async function getTimesheetReport(startDate, endDate) {
  if (!startDate || !endDate || endDate < startDate) {
    throw new Error("Select a valid timesheet report date range.");
  }

  const { data: entries, error } = await supabase
    .from("timesheet_entries")
    .select(
      `
      id,
      work_date,
      working_timezone,
      actual_login_at,
      actual_logout_at,
      hours_worked,
      day_status,
      employee_remarks,
      edit_reason,
      manually_modified,
      employee:profiles!timesheet_entries_employee_id_fkey (
        id,
        employee_code,
        full_name,
        department_id
      ),
      week:timesheet_weeks!timesheet_entries_week_id_fkey (
        week_start,
        week_end,
        status
      ),
      leave_type:leave_types (
        name
      )
    `,
    )
    .gte("work_date", startDate)
    .lte("work_date", endDate)
    .order("work_date")
    .order("employee_id");

  if (error) throw error;

  const departmentIds = [
    ...new Set(
      (entries || [])
        .map((entry) => entry.employee?.department_id)
        .filter(Boolean),
    ),
  ];
  const departments = new Map();

  if (departmentIds.length > 0) {
    const { data, error: departmentError } = await supabase
      .from("departments")
      .select("id, name")
      .in("id", departmentIds);

    if (departmentError) throw departmentError;

    for (const department of data || []) {
      departments.set(department.id, department.name);
    }
  }

  return (entries || []).map((entry) => ({
    id: entry.id,
    employeeId: entry.employee?.id || "",
    employeeCode: entry.employee?.employee_code || "-",
    employeeName: entry.employee?.full_name || "Unknown employee",
    departmentId: entry.employee?.department_id || "",
    departmentName:
      departments.get(entry.employee?.department_id) || "Unassigned",
    weekStart: entry.week?.week_start || "",
    weekEnd: entry.week?.week_end || "",
    workDate: entry.work_date,
    day: new Intl.DateTimeFormat("en-IN", { weekday: "long" }).format(
      parseDateOnly(entry.work_date),
    ),
    timezone: entry.working_timezone,
    login: formatTimesheetTime(
      entry.actual_login_at,
      entry.working_timezone,
    ),
    logout: formatTimesheetTime(
      entry.actual_logout_at,
      entry.working_timezone,
    ),
    hoursWorked: Number(entry.hours_worked || 0),
    dayStatus: entry.day_status,
    leaveType: entry.leave_type?.name || "",
    employeeRemarks: entry.employee_remarks || "",
    editReason: entry.edit_reason || "",
    manuallyModified: Boolean(entry.manually_modified),
    recordStatus: entry.week?.status || "",
  }));
}
