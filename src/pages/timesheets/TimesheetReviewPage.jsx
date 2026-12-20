import { useCallback, useEffect, useMemo, useState } from "react";
import {
  AlertTriangle,
  CalendarClock,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Clock3,
  Edit3,
  History,
  RefreshCcw,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Users,
  X,
} from "lucide-react";
import SelectField from "../../components/common/SelectField";
import ConfirmDialog from "../../components/common/ConfirmDialog";
import { SectionSkeleton } from "../../components/common/LoadingSkeleton";
import { LeavePage } from "../../components/leave/LeaveManagementUI";
import ScheduleEditor from "../../components/timesheets/ScheduleEditor";
import TimesheetEntryEditModal from "../../components/timesheets/TimesheetEntryEditModal";
import OvertimeStatusTag from "../../components/timesheets/OvertimeStatusTag";
import DayTag from "../../components/timesheets/DayTag";
import {
  AttachmentBadge,
  TimesheetAttachmentsModal,
} from "../../components/timesheets/TimesheetAttachments";
import { useAuth } from "../../hooks/useAuth";
import {
  attachmentCount,
  decideOvertime,
  formatTimeInTimezone,
  formatTimesheetDate,
  generateAllTimesheets,
  getTimesheetAdminEmployees,
  getTimesheetEntryAudit,
  getWeekEndKey,
  getTimesheetReviewWeeks,
  getWeekStartKey,
  reviewTimesheetWeek,
  shiftWeekKey,
  unassignedBillableNote,
  updateEmployeeTimesheetLifecycle,
} from "../../services/timesheetService";

const EDITABLE_WEEK_STATUSES = ["draft", "returned"];
const sumHours = (entries, field) =>
  entries.reduce((sum, entry) => sum + Number(entry[field] || 0), 0);

const adminRoles = new Set(["admin", "hr"]);

function badgeTone(status) {
  if (status === "approved") {
    return { background: "#dcfce7", color: "#166534" };
  }
  if (status === "submitted") {
    return { background: "#dbeafe", color: "#1d4ed8" };
  }
  if (["returned", "modified", "worked_non_scheduled"].includes(status)) {
    return { background: "#ffedd5", color: "#9a3412" };
  }
  if (["missing_entry", "loss_of_pay"].includes(status)) {
    return { background: "#fee2e2", color: "#991b1b" };
  }
  return { background: "#f1f5f9", color: "#475569" };
}

function Badge({ status, children }) {
  const tone = badgeTone(status);
  return (
    <span
      style={{
        display: "inline-flex",
        padding: "5px 8px",
        borderRadius: 999,
        background: tone.background,
        color: tone.color,
        fontSize: 10,
        fontWeight: 900,
        textTransform: "capitalize",
        whiteSpace: "nowrap",
      }}
    >
      {children || status}
    </span>
  );
}

const AUDIT_ACTION_LABELS = {
  timesheet_entry_edited: "entered or changed hours",
  timesheet_entry_admin_corrected: "corrected hours (Admin/HR)",
  timesheet_attachment_added: "attached a file",
  timesheet_attachment_removed: "removed a file",
  timesheet_overtime_approved: "approved overtime",
  timesheet_overtime_rejected: "rejected overtime",
  timesheet_overtime_reopened: "added proof; overtime back to pending",
};

const AUDIT_FIELDS = [
  ["actual_login_at", "Start", "time"],
  ["actual_logout_at", "End", "time"],
  ["hours_worked", "Worked", "hours"],
  ["paid_hours", "Paid", "hours"],
  ["billable_hours", "Billable", "hours"],
  ["overtime_hours", "Overtime", "hours"],
  ["holiday_work_hours", "Holiday work", "hours"],
  ["day_status", "Status", "status"],
  ["employee_remarks", "Remarks", "text"],
];

// Lists what an audit record changed, e.g. "Start: – → 09:00 am".
function describeAuditChanges(row, timezone) {
  const before = row.old_value || {};
  const after = row.new_value || {};
  if (row.action === "timesheet_attachment_added") {
    return [{ label: "File", before: "–", after: after.file_name || "–" }];
  }
  if (row.action === "timesheet_attachment_removed") {
    return [{ label: "File", before: before.file_name || "–", after: "–" }];
  }
  if (row.action === "timesheet_overtime_reopened") {
    return [
      { label: "Overtime", before: "rejected", after: "pending" },
      { label: "Proof", before: "–", after: after.file_name || "–" },
    ];
  }
  if (
    row.action === "timesheet_overtime_approved" ||
    row.action === "timesheet_overtime_rejected"
  ) {
    return [
      {
        label: "Overtime",
        before: before.overtime_status || "–",
        after: after.overtime_status || "–",
      },
      {
        label: "Hours",
        before: "",
        after: `${Number(after.overtime_hours || 0).toFixed(2)} OT, ${Number(after.holiday_work_hours || 0).toFixed(2)} holiday`,
      },
    ];
  }
  const format = (value, kind) => {
    if (value === null || value === undefined || value === "") return "–";
    if (kind === "time") return formatTimeInTimezone(value, timezone);
    if (kind === "hours") return Number(value).toFixed(2);
    if (kind === "status") return String(value).replaceAll("_", " ");
    return String(value);
  };
  return AUDIT_FIELDS.filter(
    ([field, , kind]) => format(before[field], kind) !== format(after[field], kind),
  ).map(([field, label, kind]) => ({
    label,
    before: format(before[field], kind),
    after: format(after[field], kind),
  }));
}

function AuditModal({ entry, onClose }) {
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");

  useEffect(() => {
    let active = true;

    getTimesheetEntryAudit(entry.id)
      .then((data) => {
        if (active) setRows(data);
      })
      .catch((error) => {
        if (active) setErrorText(error.message);
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [entry.id]);

  return (
    <div
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 100,
        display: "grid",
        placeItems: "center",
        padding: 20,
        background: "rgba(15,23,42,0.58)",
      }}
    >
      <div
        style={{
          width: "min(760px, 100%)",
          maxHeight: "80vh",
          overflowY: "auto",
          padding: 20,
          borderRadius: 18,
          background: "#ffffff",
        }}
      >
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            gap: 12,
          }}
        >
          <div>
            <div style={{ fontSize: 18, fontWeight: 900, color: "#0f172a" }}>
              Entry Audit History
            </div>
            <div style={{ marginTop: 4, color: "#64748b", fontSize: 12 }}>
              {formatTimesheetDate(entry.work_date)}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            style={{ border: 0, background: "transparent", cursor: "pointer" }}
          >
            <X size={20} />
          </button>
        </div>

        {loading ? (
          <SectionSkeleton rows={4} compact />
        ) : errorText ? (
          <div style={{ marginTop: 14, color: "#b91c1c" }}>{errorText}</div>
        ) : rows.length === 0 ? (
          <div style={{ padding: 24, color: "#64748b" }}>
            No manual changes recorded.
          </div>
        ) : (
          <div style={{ display: "grid", gap: 10, marginTop: 16 }}>
            {rows.map((row) => (
              <div
                key={row.id}
                style={{
                  padding: 12,
                  border: "1px solid #e2e8f0",
                  borderRadius: 12,
                  background: "#f8fafc",
                }}
              >
                <div
                  style={{
                    display: "flex",
                    justifyContent: "space-between",
                    gap: 10,
                    fontSize: 11,
                  }}
                >
                  <strong style={{ color: "#0f172a" }}>
                    {row.actor_name || "System"}{" "}
                    {AUDIT_ACTION_LABELS[row.action] ||
                      String(row.action || "").replaceAll("_", " ")}
                  </strong>
                  <span style={{ color: "#64748b" }}>
                    {new Date(row.created_at).toLocaleString("en-IN")}
                  </span>
                </div>
                {(() => {
                  const changes = describeAuditChanges(
                    row,
                    entry.working_timezone,
                  );
                  return changes.length ? (
                    <div
                      style={{
                        display: "flex",
                        flexWrap: "wrap",
                        gap: "4px 14px",
                        marginTop: 7,
                        color: "#334155",
                        fontSize: 11,
                      }}
                    >
                      {changes.map((change) => (
                        <span key={change.label}>
                          <strong>{change.label}:</strong> {change.before} →{" "}
                          {change.after}
                        </span>
                      ))}
                    </div>
                  ) : (
                    <div style={{ marginTop: 7, color: "#64748b", fontSize: 11 }}>
                      Saved with no change to hours.
                    </div>
                  );
                })()}
                {(row.new_value?.required_edit_reason ||
                  row.new_value?.edit_reason) && (
                  <div
                    style={{
                      marginTop: 7,
                      color: "#9a3412",
                      fontSize: 11,
                      fontWeight: 750,
                    }}
                  >
                    Reason:{" "}
                    {row.new_value?.required_edit_reason ||
                      row.new_value?.edit_reason}
                  </div>
                )}
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

export default function TimesheetReviewPage() {
  const { role, profile } = useAuth();
  const isAdmin = adminRoles.has(role);
  const [activeTab, setActiveTab] = useState("weeks");
  const [weekStart, setWeekStart] = useState(getWeekStartKey);
  const [statusFilter, setStatusFilter] = useState("submitted");
  const [returnComments, setReturnComments] = useState({});
  const [employeeFilter, setEmployeeFilter] = useState("");
  const [correctedOnly, setCorrectedOnly] = useState(false);
  const [search, setSearch] = useState("");
  const [weeks, setWeeks] = useState([]);
  const [employees, setEmployees] = useState([]);
  const [selectedScheduleEmployee, setSelectedScheduleEmployee] =
    useState(null);
  const [lastWorkingDate, setLastWorkingDate] = useState("");
  const [expandedWeekId, setExpandedWeekId] = useState("");
  const [actionId, setActionId] = useState("");
  const [auditEntry, setAuditEntry] = useState(null);
  const [editingEntry, setEditingEntry] = useState(null);
  const [attachmentsView, setAttachmentsView] = useState(null);
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");
  const [successText, setSuccessText] = useState("");
  const [rejectingEntry, setRejectingEntry] = useState(null);
  const [rejectNote, setRejectNote] = useState("");
  const [rejectError, setRejectError] = useState("");

  const mondayOptions = useMemo(() => {
    const currentMonday = getWeekStartKey();

    return Array.from({ length: 53 }, (_, index) => {
      const offset = -index;
      const monday = shiftWeekKey(currentMonday, offset);
      const weekEnd = getWeekEndKey(monday);

      return {
        value: monday,
        label: `Monday ${formatTimesheetDate(monday)} – ${formatTimesheetDate(weekEnd)}`,
      };
    });
  }, []);

  const loadData = useCallback(async () => {
    setLoading(true);
    setErrorText("");

    try {
      const requests = [
        getTimesheetReviewWeeks({ weekStart, status: statusFilter }),
      ];

      if (isAdmin) requests.push(getTimesheetAdminEmployees());

      const [weekData, employeeData = []] = await Promise.all(requests);
      setWeeks(weekData);
      setEmployees(employeeData);
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to load timesheets.");
    } finally {
      setLoading(false);
    }
  }, [isAdmin, statusFilter, weekStart]);

  // Refresh attachment counts without the loading state, so open dialogs stay put.
  const refreshQuietly = useCallback(async () => {
    try {
      setWeeks(await getTimesheetReviewWeeks({ weekStart, status: statusFilter }));
    } catch (error) {
      console.error(error);
    }
  }, [statusFilter, weekStart]);

  useEffect(() => {
    let active = true;
    const requests = [
      getTimesheetReviewWeeks({ weekStart, status: statusFilter }),
    ];

    if (isAdmin) requests.push(getTimesheetAdminEmployees());

    Promise.all(requests)
      .then(([weekData, employeeData = []]) => {
        if (!active) return;
        setWeeks(weekData);
        setEmployees(employeeData);
      })
      .catch((error) => {
        console.error(error);
        if (active) {
          setErrorText(error.message || "Unable to load timesheets.");
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [isAdmin, statusFilter, weekStart]);

  const filteredWeeks = useMemo(() => {
    const query = search.trim().toLowerCase();

    return weeks.filter((week) => {
      if (!isAdmin && week.employee_id === profile?.id) return false;

      const matchesEmployee =
        !employeeFilter || week.employee_id === employeeFilter;
      const matchesSearch =
        !query ||
        week.employee?.full_name?.toLowerCase().includes(query) ||
        week.employee?.employee_code?.toLowerCase().includes(query);
      const matchesCorrected =
        !correctedOnly ||
        (week.entries || []).some((entry) => entry.entry_source === "admin_corrected");
      return matchesEmployee && matchesSearch && matchesCorrected;
    });
  }, [employeeFilter, isAdmin, correctedOnly, profile?.id, search, weeks]);

  const summary = useMemo(
    () =>
      filteredWeeks.reduce(
        (result, week) => {
          const entries = week.entries || [];
          result.hours += entries.reduce(
            (sum, entry) => sum + Number(entry.hours_worked || 0),
            0,
          );
          result.leave += entries.filter(
            (entry) => entry.leave_type,
          ).length;
          // Scheduled working days that are past and still have no hours.
          result.missing += entries.filter(
            (entry) =>
              entry.day_status === "missing_entry" &&
              entry.scheduled_login_at &&
              !entry.leave_type,
          ).length;
          result.overtimePending += entries.filter(
            (entry) => entry.overtime_status === "pending",
          ).length;
          return result;
        },
        { hours: 0, leave: 0, missing: 0, overtimePending: 0 },
      ),
    [filteredWeeks],
  );

  function openRejectOvertime(entry) {
    setRejectNote("");
    setRejectError("");
    setRejectingEntry(entry);
  }

  async function confirmRejectOvertime() {
    const note = rejectNote.trim();
    if (!note) {
      setRejectError("Add a note so the employee knows why the overtime is rejected.");
      return;
    }
    const entry = rejectingEntry;
    setRejectingEntry(null);
    await handleOvertime(entry, "reject", note);
  }

  async function handleOvertime(entry, decision, note = "") {
    setActionId(`ot:${entry.id}`);
    setErrorText("");
    setSuccessText("");
    try {
      await decideOvertime(entry.id, decision, note);
      setSuccessText(
        `Overtime on ${formatTimesheetDate(entry.work_date)} ${decision === "approve" ? "approved" : "rejected"}.`,
      );
      await refreshQuietly();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to update the overtime.");
    } finally {
      setActionId("");
    }
  }

  async function handleReview(week, action) {
    const comments = (returnComments[week.id] || "").trim();
    if (action === "return" && !comments) {
      setErrorText("Add a note for the employee explaining what to correct.");
      return;
    }

    setActionId(`${action}:${week.id}`);
    setErrorText("");
    setSuccessText("");
    try {
      await reviewTimesheetWeek(week.id, action, comments);
      setSuccessText(
        action === "approve"
          ? `Approved ${week.employee?.full_name || "the"} timesheet.`
          : `Returned to ${week.employee?.full_name || "the employee"} for correction.`,
      );
      setReturnComments((current) => ({ ...current, [week.id]: "" }));
      await loadData();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to review the timesheet.");
    } finally {
      setActionId("");
    }
  }

  async function handleGenerateAll() {
    setActionId("generate");
    try {
      const result = await generateAllTimesheets(weekStart);
      setSuccessText(
        `${result?.generated_weeks || 0} employee timesheet(s) generated.`,
      );
      await loadData();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to generate timesheets.");
    } finally {
      setActionId("");
    }
  }

  async function handleLifecycleSave() {
    if (!selectedScheduleEmployee) return;

    setActionId("lifecycle");
    try {
      await updateEmployeeTimesheetLifecycle(
        selectedScheduleEmployee.id,
        lastWorkingDate,
      );
      setEmployees((current) =>
        current.map((employee) =>
          employee.id === selectedScheduleEmployee.id
            ? { ...employee, last_working_date: lastWorkingDate || null }
            : employee,
        ),
      );
      setSelectedScheduleEmployee((current) => ({
        ...current,
        last_working_date: lastWorkingDate || null,
      }));
      setSuccessText("Employee timesheet lifecycle updated.");
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to update the employee lifecycle.");
    } finally {
      setActionId("");
    }
  }

  return (
    <LeavePage
      icon={Clock3}
      title={isAdmin ? "Timesheet Management" : "Team Timesheets"}
      description="Review weekly hours, schedule records, and modified exceptions."
      headerContent={
        isAdmin ? (
          <button
            type="button"
            onClick={handleGenerateAll}
            disabled={actionId === "generate"}
            style={heroButtonStyle}
          >
            <RefreshCcw size={16} />
            Generate Week
          </button>
        ) : null
      }
    >

      <div
        style={{
          display: "flex",
          gap: 8,
          padding: 6,
          border: "1px solid #e2e8f0",
          borderRadius: 14,
          background: "#ffffff",
          width: "fit-content",
          boxShadow: "0 8px 24px rgba(15,23,42,0.05)",
        }}
      >
        {[
          ["weeks", "Weekly Records"],
          ...(isAdmin ? [["configure", "Configure Schedule"]] : []),
        ].map(([id, label]) => (
          <button
            key={id}
            type="button"
            onClick={() => setActiveTab(id)}
            style={{
              padding: "8px 12px",
              border:
                activeTab === id ? "1px solid #bfdbfe" : "1px solid transparent",
              borderRadius: 8,
              background: activeTab === id ? "#eff6ff" : "transparent",
              color: activeTab === id ? "#1d4ed8" : "#64748b",
              fontSize: 12,
              fontWeight: 850,
              cursor: "pointer",
            }}
          >
            {label}
          </button>
        ))}
      </div>

      {errorText && <Message tone="error">{errorText}</Message>}
      {successText && <Message tone="success">{successText}</Message>}

      {activeTab === "weeks" && (
        <>
          <div className="stat-grid"
            style={{
              display: "grid",
              gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))",
              gap: 11,
              marginTop: 14,
            }}
          >
            <Metric
              icon={Users}
              label="Weeks"
              value={filteredWeeks.length}
              tone="#2563eb"
              background="#eff6ff"
            />
            <Metric
              icon={Clock3}
              label="Total Hours"
              value={summary.hours.toFixed(2)}
              tone="#059669"
              background="#ecfdf5"
            />
            <Metric
              icon={AlertTriangle}
              label="Days Without Hours"
              value={summary.missing}
              tone="#ea580c"
              background="#fff7ed"
            />
            <Metric
              icon={CalendarClock}
              label="Leave Entries"
              value={summary.leave}
              tone="#7c3aed"
              background="#f5f3ff"
            />
            <Metric
              icon={AlertTriangle}
              label="Overtime Pending"
              value={summary.overtimePending}
              tone="#b45309"
              background="#fffbeb"
            />
          </div>

          <div
            style={{
              display: "grid",
              gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))",
              gap: 10,
              marginTop: 13,
              padding: 18,
              border: "1px solid #e2e8f0",
              borderRadius: 18,
              background: "#ffffff",
              boxShadow: "0 10px 28px rgba(15,23,42,0.05)",
            }}
          >
            <div
              style={{
                gridColumn: "1 / -1",
                display: "flex",
                alignItems: "center",
                gap: 11,
                paddingBottom: 4,
              }}
            >
              <div style={sectionIconStyle}>
                <SlidersHorizontal size={18} />
              </div>
              <div>
                <div style={sectionTitleStyle}>Timesheet Filters</div>
                <div style={sectionDescriptionStyle}>
                  Narrow records by week, status, employee, or exceptions.
                </div>
              </div>
            </div>
            <label style={{ ...filterLabelStyle, gridColumn: "span 2" }}>
              Week
              <SelectField
                value={weekStart}
                onChange={(event) => setWeekStart(event.target.value)}
                wrapperStyle={{ marginTop: 5 }}
                style={{ ...filterFieldStyle, marginTop: 0 }}
              >
                {mondayOptions.map((option) => (
                  <option key={option.value} value={option.value}>
                    {option.label}
                  </option>
                ))}
              </SelectField>
            </label>
            <label style={filterLabelStyle}>
              Status
              <SelectField
                value={statusFilter}
                onChange={(event) => setStatusFilter(event.target.value)}
                wrapperStyle={{ marginTop: 5 }}
                style={{ ...filterFieldStyle, marginTop: 0 }}
              >
                <option value="submitted">Waiting for review</option>
                <option value="draft">Draft (not submitted)</option>
                <option value="returned">Returned</option>
                <option value="approved">Approved</option>
                <option value="locked">Locked</option>
                <option value="all">All statuses</option>
              </SelectField>
            </label>
            {isAdmin && (
              <label style={filterLabelStyle}>
                Employee
                <SelectField
                  value={employeeFilter}
                  onChange={(event) => setEmployeeFilter(event.target.value)}
                  wrapperStyle={{ marginTop: 5 }}
                  style={{ ...filterFieldStyle, marginTop: 0 }}
                >
                  <option value="">All employees</option>
                  {employees.map((employee) => (
                    <option key={employee.id} value={employee.id}>
                      {employee.full_name}
                    </option>
                  ))}
                </SelectField>
              </label>
            )}
            <label style={filterLabelStyle}>
              Search
              <span style={{ position: "relative", display: "block" }}>
                <Search
                  size={15}
                  style={{
                    position: "absolute",
                    left: 10,
                    top: "50%",
                    transform: "translateY(-50%)",
                    color: "#94a3b8",
                  }}
                />
                <input
                  value={search}
                  onChange={(event) => setSearch(event.target.value)}
                  placeholder="Name or employee code"
                  style={{ ...filterFieldStyle, paddingLeft: 32 }}
                />
              </span>
            </label>
            <label
              style={{
                ...filterLabelStyle,
                display: "flex",
                alignItems: "center",
                gap: 8,
                alignSelf: "end",
                minHeight: 37,
              }}
            >
              <input
                type="checkbox"
                checked={correctedOnly}
                onChange={(event) => setCorrectedOnly(event.target.checked)}
                style={{ width: 16, height: 16, accentColor: "#4f46e5" }}
              />
              Corrected by Admin/HR only
            </label>
          </div>

          <div
            style={{
              marginTop: 13,
              border: "1px solid #e2e8f0",
              borderRadius: 20,
              background: "#ffffff",
              overflow: "hidden",
              boxShadow: "0 12px 32px rgba(15,23,42,0.06)",
            }}
          >
            <div
              style={{
                display: "flex",
                justifyContent: "space-between",
                alignItems: "center",
                gap: 12,
                padding: "17px 18px",
                borderBottom: "1px solid #e2e8f0",
                background: "#ffffff",
              }}
            >
              <div style={{ display: "flex", alignItems: "center", gap: 11 }}>
                <div style={sectionIconStyle}>
                  <ShieldCheck size={18} />
                </div>
                <div>
                  <div style={sectionTitleStyle}>Weekly Timesheet Records</div>
                  <div style={sectionDescriptionStyle}>
                    Expand an employee record to review daily entries.
                  </div>
                </div>
              </div>
              <Badge status="approved">
                {filteredWeeks.length} record{filteredWeeks.length === 1 ? "" : "s"}
              </Badge>
            </div>
            {loading ? (
              <SectionSkeleton rows={6} />
            ) : filteredWeeks.length === 0 ? (
              <div style={{ padding: 30, textAlign: "center", color: "#64748b" }}>
                {statusFilter === "submitted" && weeks.length === 0 ? (
                  <>
                    Nothing is waiting for review this week.{" "}
                    <button
                      type="button"
                      onClick={() => setStatusFilter("all")}
                      style={{
                        border: "none",
                        background: "none",
                        padding: 0,
                        color: "#2563eb",
                        fontWeight: 800,
                        cursor: "pointer",
                      }}
                    >
                      Show all timesheets for this week
                    </button>
                  </>
                ) : (
                  "No timesheet weeks match these filters."
                )}
              </div>
            ) : (
              filteredWeeks.map((week) => {
                const entries = week.entries || [];
                const totalHours = sumHours(entries, "hours_worked");
                const billableHours = sumHours(entries, "billable_hours");
                const lopDays = entries.filter(
                  (entry) => entry.day_status === "loss_of_pay",
                ).length;
                const leaveDays = entries.filter(
                  (entry) => entry.leave_type,
                ).length;
                // Admin/HR can also correct someone else's submitted week while reviewing it.
                const weekEditable =
                  EDITABLE_WEEK_STATUSES.includes(week.status) ||
                  (week.status === "submitted" &&
                    week.employee_id !== profile?.id);
                // Admin/HR decide other people's overtime; an admin may also decide their own.
                const canDecideOvertime =
                  isAdmin && (week.employee_id !== profile?.id || role === "admin");
                const billableNote = unassignedBillableNote(entries);
                const expanded = expandedWeekId === week.id;

                return (
                  <div
                    key={week.id}
                    style={{ borderBottom: "1px solid #e2e8f0" }}
                  >
                    <button className="review-week-row"
                      type="button"
                      onClick={() =>
                        setExpandedWeekId(expanded ? "" : week.id)
                      }
                      style={{
                        width: "100%",
                        display: "grid",
                        gridTemplateColumns:
                          "36px minmax(220px, 1.3fr) repeat(4, minmax(90px, .6fr))",
                        alignItems: "center",
                        gap: 10,
                        padding: 14,
                        border: 0,
                        background: expanded ? "#f8fafc" : "#ffffff",
                        textAlign: "left",
                        cursor: "pointer",
                      }}
                    >
                      {expanded ? (
                        <ChevronDown size={18} />
                      ) : (
                        <ChevronRight size={18} />
                      )}
                      <div>
                        <div
                          style={{
                            color: "#0f172a",
                            fontSize: 13,
                            fontWeight: 900,
                          }}
                        >
                          {week.employee?.full_name || "Unknown employee"}
                        </div>
                        <div
                          style={{
                            marginTop: 3,
                            color: "#64748b",
                            fontSize: 10,
                          }}
                        >
                          {week.employee?.employee_code || "-"} ·{" "}
                          {formatTimesheetDate(week.week_start)}–{" "}
                          {formatTimesheetDate(week.week_end)}
                        </div>
                      </div>
                      <strong>{totalHours.toFixed(2)} hrs</strong>
                      <span title={billableNote || undefined}>
                        {billableHours.toFixed(2)} billable
                        {billableNote && (
                          <span
                            style={{
                              display: "block",
                              marginTop: 2,
                              color: "#9a3412",
                              fontSize: 10,
                              fontWeight: 750,
                            }}
                          >
                            {billableNote.startsWith("Not billable")
                              ? "No client assignment"
                              : billableNote}
                          </span>
                        )}
                      </span>
                      <span>
                        {leaveDays} leave
                        {lopDays > 0 && ` · ${lopDays} LOP`}
                      </span>
                      <Badge status={week.status}>
                        {week.auto_closed_at && week.status === "submitted"
                          ? "auto-closed"
                          : week.status}
                      </Badge>
                    </button>

                    {expanded && (
                      <div style={{ padding: "0 14px 16px" }}>
                        <div style={{ overflowX: "auto" }}>
                          <table
                            style={{
                              width: "100%",
                              minWidth: 900,
                              borderCollapse: "collapse",
                              tableLayout: "fixed",
                            }}
                          >
                            <thead style={{ background: "#f1f5f9" }}>
                              <tr>
                                {[
                                  "Date",
                                  "Start",
                                  "End",
                                  "Worked",
                                  "Paid",
                                  "Billable",
                                  "OT / Holiday",
                                  "Remarks",
                                  "Actions",
                                ].map((header) => (
                                  <th key={header} style={tableHeaderStyle}>
                                    {header}
                                  </th>
                                ))}
                              </tr>
                            </thead>
                            <tbody>
                              {entries.map((entry) => (
                                <tr
                                  key={entry.id}
                                  style={{
                                    background: entry.entry_source === "admin_corrected"
                                      ? "#fff7ed"
                                      : "#ffffff",
                                  }}
                                >
                                  <td style={tableCellStyle}>
                                    <div>{formatTimesheetDate(entry.work_date)}</div>
                                    <DayTag entry={entry} />
                                  </td>
                                  <td style={tableCellStyle}>
                                    {formatTimeInTimezone(
                                      entry.actual_login_at,
                                      entry.working_timezone,
                                    )}
                                  </td>
                                  <td style={tableCellStyle}>
                                    {formatTimeInTimezone(
                                      entry.actual_logout_at,
                                      entry.working_timezone,
                                    )}
                                  </td>
                                  <td style={tableCellStyle}>
                                    {Number(entry.hours_worked || 0).toFixed(2)}
                                  </td>
                                  <td style={tableCellStyle}>
                                    {Number(entry.paid_hours || 0).toFixed(2)}
                                  </td>
                                  <td style={tableCellStyle}>
                                    {Number(entry.billable_hours || 0).toFixed(2)}
                                  </td>
                                  <td style={tableCellStyle}>
                                    {Number(entry.overtime_hours || 0) > 0 &&
                                      `${Number(entry.overtime_hours).toFixed(2)} OT `}
                                    {Number(entry.holiday_work_hours || 0) > 0 &&
                                      `${Number(entry.holiday_work_hours).toFixed(2)} holiday`}
                                    {!Number(entry.overtime_hours || 0) &&
                                      !Number(entry.holiday_work_hours || 0) &&
                                      "-"}
                                    <div>
                                      <OvertimeStatusTag entry={entry} />
                                    </div>
                                    {canDecideOvertime &&
                                      entry.overtime_status &&
                                      entry.overtime_status !== "none" &&
                                      week.status !== "locked" && (
                                        <div
                                          style={{
                                            display: "flex",
                                            flexWrap: "wrap",
                                            gap: 4,
                                            marginTop: 4,
                                          }}
                                        >
                                          {entry.overtime_status !== "approved" && (
                                            <button
                                              type="button"
                                              disabled={actionId === `ot:${entry.id}`}
                                              onClick={() => handleOvertime(entry, "approve")}
                                              title="Count this overtime toward pay and billing. Needs the employee's proof (the client's approval) attached."
                                              style={{ ...otButtonStyle, color: "#166534", borderColor: "#bbf7d0" }}
                                            >
                                              Approve
                                            </button>
                                          )}
                                          {entry.overtime_status !== "rejected" && (
                                            <button
                                              type="button"
                                              disabled={actionId === `ot:${entry.id}`}
                                              onClick={() => openRejectOvertime(entry)}
                                              style={{ ...otButtonStyle, color: "#991b1b", borderColor: "#fecaca" }}
                                            >
                                              Reject
                                            </button>
                                          )}
                                          {entry.overtime_status === "pending" &&
                                            !attachmentCount(entry) && (
                                              <span
                                                title="The employee attaches the client's approval from their timesheet."
                                                style={{ fontSize: 10, color: "#9a3412", alignSelf: "center" }}
                                              >
                                                Waiting for employee's proof
                                              </span>
                                            )}
                                        </div>
                                      )}
                                  </td>
                                  <td
                                    title={[entry.employee_remarks, entry.edit_reason && `Correction: ${entry.edit_reason}`]
                                      .filter(Boolean)
                                      .join("\n")}
                                    style={tableCellStyle}
                                  >
                                    {entry.employee_remarks || (!entry.edit_reason && "-")}
                                    {entry.edit_reason && (
                                      <div style={{ fontSize: 11, color: "#64748b" }}>
                                        Correction: {entry.edit_reason}
                                      </div>
                                    )}
                                  </td>
                                  <td style={tableCellStyle}>
                                    <div
                                      style={{
                                        display: "flex",
                                        alignItems: "center",
                                        gap: 5,
                                      }}
                                    >
                                      <AttachmentBadge
                                        count={attachmentCount(entry)}
                                        onClick={() =>
                                          // Admin/HR audit the employee's proof; they don't change it.
                                          setAttachmentsView({ entry, canChange: false })
                                        }
                                      />
                                      {isAdmin &&
                                        weekEditable &&
                                        !entry.is_full_day_leave && (
                                          <button
                                            type="button"
                                            onClick={() =>
                                              setEditingEntry(entry)
                                            }
                                            style={smallButtonStyle}
                                          >
                                            <Edit3 size={14} />
                                            Correct
                                          </button>
                                        )}
                                      {(entry.manually_modified ||
                                        attachmentCount(entry) > 0) && (
                                        <button
                                          type="button"
                                          onClick={() => setAuditEntry(entry)}
                                          style={smallButtonStyle}
                                        >
                                          <History size={14} />
                                          Audit
                                        </button>
                                      )}
                                      {!entry.manually_modified &&
                                        !attachmentCount(entry) &&
                                        !(isAdmin && weekEditable) &&
                                        "-"}
                                    </div>
                                  </td>
                                </tr>
                              ))}
                            </tbody>
                          </table>
                        </div>

                        {week.manager_comments && (
                          <div style={{ marginTop: 10, fontSize: 12, color: "#475569" }}>
                            Last review note: “{week.manager_comments}”
                          </div>
                        )}

                        {isAdmin && week.status === "submitted" && (
                          <div
                            style={{
                              display: "flex",
                              gap: 10,
                              alignItems: "flex-end",
                              flexWrap: "wrap",
                              marginTop: 12,
                              padding: 12,
                              border: "1px solid #e2e8f0",
                              borderRadius: 12,
                              background: "#f8fafc",
                            }}
                          >
                            <label
                              style={{
                                flex: "1 1 320px",
                                fontSize: 11,
                                fontWeight: 800,
                                color: "#475569",
                              }}
                            >
                              Note to employee (required to return)
                              <input
                                value={returnComments[week.id] || ""}
                                onChange={(event) =>
                                  setReturnComments((current) => ({
                                    ...current,
                                    [week.id]: event.target.value,
                                  }))
                                }
                                placeholder="What should be corrected?"
                                style={{ ...filterFieldStyle, marginTop: 5 }}
                              />
                            </label>
                            <button
                              type="button"
                              onClick={() => handleReview(week, "return")}
                              disabled={Boolean(actionId)}
                              style={{ ...smallButtonStyle, padding: "9px 12px", color: "#9a3412" }}
                            >
                              <RefreshCcw size={14} />
                              {actionId === `return:${week.id}` ? "Returning..." : "Return"}
                            </button>
                            <button
                              type="button"
                              onClick={() => handleReview(week, "approve")}
                              disabled={Boolean(actionId)}
                              style={{
                                ...smallButtonStyle,
                                padding: "9px 12px",
                                background: "#16a34a",
                                borderColor: "#16a34a",
                                color: "#ffffff",
                              }}
                            >
                              <CheckCircle2 size={14} />
                              {actionId === `approve:${week.id}` ? "Approving..." : "Approve"}
                            </button>
                          </div>
                        )}

                        {isAdmin && !weekEditable && week.status !== "submitted" && (
                          <div style={{ marginTop: 10, fontSize: 11, color: "#64748b" }}>
                            Hours can only be corrected on draft or returned weeks.
                          </div>
                        )}
                        {isAdmin && week.status === "submitted" && (
                          <div style={{ marginTop: 8, fontSize: 11, color: "#64748b" }}>
                            {weekEditable
                              ? "Use Correct to fix hours yourself (a reason is required and recorded), or return the week so the employee fixes it."
                              : "This is your own timesheet. You can approve it, or return it to edit your hours."}
                          </div>
                        )}
                      </div>
                    )}
                  </div>
                );
              })
            )}
          </div>
        </>
      )}

      {activeTab === "configure" && isAdmin && (
        <section style={panelStyle}>
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 11,
              marginBottom: 18,
            }}
          >
            <div style={sectionIconStyle}>
              <CalendarClock size={18} />
            </div>
            <div>
              <div style={sectionTitleStyle}>Configure Employee Schedule</div>
              <div style={sectionDescriptionStyle}>
                Select an employee to manage lifecycle dates and work schedules.
              </div>
            </div>
          </div>
          <label style={filterLabelStyle}>
            Select Employee
            <SelectField
              value={selectedScheduleEmployee?.id || ""}
              onChange={(event) => {
                const employee =
                  employees.find(
                    (employee) => employee.id === event.target.value,
                  ) || null;
                setSelectedScheduleEmployee(employee);
                setLastWorkingDate(employee?.last_working_date || "");
              }}
              wrapperStyle={{ maxWidth: 420, marginTop: 5 }}
              style={{ ...filterFieldStyle, marginTop: 0 }}
            >
              <option value="">Choose an employee</option>
              {employees.map((employee) => (
                <option key={employee.id} value={employee.id}>
                  {employee.full_name} ({employee.employee_code || "No code"})
                </option>
              ))}
            </SelectField>
          </label>

          {selectedScheduleEmployee && (
            <div style={{ marginTop: 18 }}>
              <div
                style={{
                  display: "grid",
                  gridTemplateColumns: "minmax(200px, 320px) auto",
                  alignItems: "end",
                  gap: 10,
                  marginBottom: 18,
                  padding: 13,
                  border: "1px solid #e2e8f0",
                  borderRadius: 12,
                  background: "#f8fafc",
                }}
              >
                <label style={filterLabelStyle}>
                  Last Working Date
                  <input
                    type="date"
                    min={selectedScheduleEmployee.date_of_joining || undefined}
                    value={lastWorkingDate}
                    onChange={(event) =>
                      setLastWorkingDate(event.target.value)
                    }
                    style={filterFieldStyle}
                  />
                </label>
                <button
                  type="button"
                  disabled={actionId === "lifecycle"}
                  onClick={handleLifecycleSave}
                  style={{
                    ...actionButtonStyle,
                    background: "#475569",
                    height: 36,
                  }}
                >
                  Save Lifecycle
                </button>
              </div>
              <ScheduleEditor
                key={selectedScheduleEmployee.id}
                employeeId={selectedScheduleEmployee.id}
                employeeName={selectedScheduleEmployee.full_name}
                approveImmediately
                onSaved={async () => {
                  setSuccessText("Schedule saved for the employee.");
                  await loadData();
                }}
              />
            </div>
          )}
        </section>
      )}

      {rejectingEntry && (
        <ConfirmDialog
          title="Reject overtime?"
          confirmLabel="Reject overtime"
          onConfirm={confirmRejectOvertime}
          onCancel={() => setRejectingEntry(null)}
        >
          <div>
            {formatTimesheetDate(rejectingEntry.work_date)}: the extra hours won't count
            toward pay or billing. The employee will see your note.
          </div>
          <textarea
            aria-label="Reason for rejecting the overtime"
            placeholder="Why is this overtime rejected?"
            value={rejectNote}
            onChange={(event) => {
              setRejectNote(event.target.value);
              if (rejectError) setRejectError("");
            }}
            rows={3}
            style={{
              width: "100%",
              marginTop: 12,
              padding: "9px 11px",
              border: `1px solid ${rejectError ? "#dc2626" : "#cbd5e1"}`,
              borderRadius: 10,
              font: "inherit",
              boxSizing: "border-box",
              resize: "vertical",
            }}
          />
          {rejectError && (
            <div role="alert" style={{ marginTop: 6, color: "#b91c1c", fontWeight: 700 }}>
              {rejectError}
            </div>
          )}
        </ConfirmDialog>
      )}
      {auditEntry && (
        <AuditModal entry={auditEntry} onClose={() => setAuditEntry(null)} />
      )}
      {editingEntry && (
        <TimesheetEntryEditModal
          entry={editingEntry}
          adminMode
          onClose={() => setEditingEntry(null)}
          onSaved={loadData}
          onAttachmentsChanged={refreshQuietly}
        />
      )}
      {attachmentsView && (
        <TimesheetAttachmentsModal
          entry={attachmentsView.entry}
          canChange={attachmentsView.canChange}
          onClose={() => setAttachmentsView(null)}
          onChanged={refreshQuietly}
        />
      )}
    </LeavePage>
  );
}

function Message({ tone, children }) {
  const success = tone === "success";
  const Icon = success ? CheckCircle2 : AlertTriangle;
  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 9,
        marginTop: 12,
        padding: "11px 13px",
        border: `1px solid ${success ? "#a7f3d0" : "#fecaca"}`,
        borderRadius: 12,
        background: success ? "#ecfdf5" : "#fef2f2",
        color: success ? "#166534" : "#b91c1c",
        fontSize: 12,
        fontWeight: 750,
      }}
    >
      <Icon size={17} />
      {children}
    </div>
  );
}

function Metric({ icon: Icon, label, value, tone, background }) {
  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 10,
        padding: 15,
        border: "1px solid #e2e8f0",
        borderRadius: 16,
        background: "#ffffff",
        boxShadow: "0 8px 24px rgba(15,23,42,0.045)",
      }}
    >
      <div
        style={{
          width: 40,
          height: 40,
          display: "grid",
          placeItems: "center",
          borderRadius: 10,
          background,
          color: tone,
        }}
      >
        <Icon size={18} />
      </div>
      <div>
        <div style={{ fontSize: 21, fontWeight: 900, color: "#0f172a" }}>
          {value}
        </div>
        <div style={{ marginTop: 2, fontSize: 10, color: "#64748b" }}>
          {label}
        </div>
      </div>
    </div>
  );
}

const heroButtonStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 7,
  padding: "10px 13px",
  border: "1px solid rgba(255,255,255,0.24)",
  borderRadius: 10,
  background: "rgba(255,255,255,0.1)",
  color: "#ffffff",
  fontWeight: 850,
  cursor: "pointer",
};

const filterLabelStyle = {
  fontSize: 11,
  fontWeight: 850,
  color: "#475569",
};

const filterFieldStyle = {
  width: "100%",
  boxSizing: "border-box",
  marginTop: 5,
  padding: "9px 10px",
  border: "1px solid #cbd5e1",
  borderRadius: 9,
  background: "#ffffff",
  color: "#0f172a",
  fontSize: 12,
};

const tableHeaderStyle = {
  padding: "9px",
  borderBottom: "1px solid #e2e8f0",
  color: "#475569",
  fontSize: 9,
  fontWeight: 900,
  textAlign: "left",
  textTransform: "uppercase",
};

const tableCellStyle = {
  padding: "9px",
  borderBottom: "1px solid #f1f5f9",
  color: "#475569",
  fontSize: 11,
  overflow: "hidden",
  textOverflow: "ellipsis",
  whiteSpace: "nowrap",
};

const smallButtonStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 4,
  padding: "6px 8px",
  border: "1px solid #cbd5e1",
  borderRadius: 7,
  background: "#ffffff",
  color: "#2563eb",
  fontSize: 10,
  fontWeight: 850,
  cursor: "pointer",
};

const actionButtonStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 5,
  padding: "9px 12px",
  border: 0,
  borderRadius: 9,
  color: "#ffffff",
  fontSize: 11,
  fontWeight: 850,
  cursor: "pointer",
};

const panelStyle = {
  marginTop: 13,
  padding: 22,
  border: "1px solid #e2e8f0",
  borderRadius: 20,
  background: "#ffffff",
  boxShadow: "0 12px 32px rgba(15,23,42,0.06)",
};

const sectionIconStyle = {
  width: 38,
  height: 38,
  flex: "0 0 auto",
  display: "grid",
  placeItems: "center",
  borderRadius: 11,
  background: "#eff6ff",
  color: "#2563eb",
};

const sectionTitleStyle = {
  color: "#0f172a",
  fontSize: 14,
  fontWeight: 900,
};

const sectionDescriptionStyle = {
  marginTop: 3,
  color: "#64748b",
  fontSize: 11,
};

const otButtonStyle = {
  padding: "2px 7px",
  border: "1px solid #cbd5e1",
  borderRadius: 7,
  background: "#ffffff",
  color: "#1d4ed8",
  fontSize: 10,
  fontWeight: 800,
  cursor: "pointer",
};
