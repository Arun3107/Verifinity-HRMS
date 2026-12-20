import { useCallback, useEffect, useMemo, useState } from "react";
import {
  AlertCircle,
  CalendarClock,
  ChevronLeft,
  ChevronRight,
  Clock3,
  Edit3,
  RefreshCcw,
  Send,
  Settings2,
} from "lucide-react";
import { TableSkeletonRows } from "../../components/common/LoadingSkeleton";
import ScheduleEditor from "../../components/timesheets/ScheduleEditor";
import { describeScheduleDays } from "../../utils/scheduleFormat";
import TimesheetEntryEditModal from "../../components/timesheets/TimesheetEntryEditModal";
import TimesheetBulkEditModal from "../../components/timesheets/TimesheetBulkEditModal";
import OvertimeStatusTag from "../../components/timesheets/OvertimeStatusTag";
import DayTag from "../../components/timesheets/DayTag";
import ConfirmDialog from "../../components/common/ConfirmDialog";
import { useIsMobile } from "../../hooks/useIsMobile";
import {
  AttachmentBadge,
  TimesheetAttachmentsModal,
} from "../../components/timesheets/TimesheetAttachments";
import {
  formatTimeInTimezone,
  formatTimesheetDate,
  attachmentCount,
  describeWeekAssignment,
  getEmployeeSchedules,
  getMonthTotals,
  getTimesheetWeek,
  getWeekAssignments,
  getWeekEndKey,
  getWeekStartKey,
  shiftWeekKey,
  submitTimesheetWeek,
  unassignedBillableNote,
  weekMonthKey,
} from "../../services/timesheetService";

const EDITABLE_WEEK_STATUSES = ["draft", "returned"];
const NON_EDITABLE_DAY_STATUSES = ["not_joined", "after_last_working_date"];

const hours = (value) => Number(value || 0).toFixed(2);

function weekStatusMessage(week) {
  switch (week?.status) {
    case "returned":
      return {
        tone: "warning",
        text: `Returned by Admin/HR${week.manager_comments ? `: "${week.manager_comments}"` : ""}. Correct your hours and submit again.`,
      };
    case "submitted":
      return {
        tone: "info",
        text: week.auto_closed_at
          ? "Not submitted by the Monday deadline, so the system closed it. Working days without hours were marked loss of pay. It is waiting for Admin/HR review; ask HR to return it if you need to correct it."
          : "Submitted. Waiting for Admin/HR review; you can't edit it unless it is returned.",
      };
    case "approved":
      return { tone: "success", text: "Approved by Admin/HR." };
    case "locked":
      return { tone: "info", text: "Locked for payroll. No further changes." };
    default:
      return {
        tone: "neutral",
        text: "Enter your start and end time for every working day, then submit. Deadline: end of Monday after the week ends; days still empty then become loss of pay.",
      };
  }
}

const MESSAGE_TONES = {
  warning: { background: "#fff7ed", color: "#9a3412", border: "#fed7aa" },
  info: { background: "#eff6ff", color: "#1d4ed8", border: "#bfdbfe" },
  success: { background: "#f0fdf4", color: "#166534", border: "#bbf7d0" },
  neutral: { background: "#f8fafc", color: "#334155", border: "#e2e8f0" },
};

const WEEK_STATUS_LABELS = {
  draft: "Draft",
  submitted: "Submitted",
  returned: "Returned",
  approved: "Approved",
  locked: "Locked",
};

function getStatusTone(status) {
  if (["approved", "worked"].includes(status)) {
    return { background: "#dcfce7", color: "#166534" };
  }
  if (["returned", "modified", "worked_non_scheduled"].includes(status)) {
    return { background: "#ffedd5", color: "#9a3412" };
  }
  if (["missing_entry", "loss_of_pay"].includes(status)) {
    return { background: "#fee2e2", color: "#991b1b" };
  }
  if (["submitted", "approved_leave", "company_holiday"].includes(status)) {
    return { background: "#dbeafe", color: "#1d4ed8" };
  }
  return { background: "#f1f5f9", color: "#475569" };
}

function StatusBadge({ status, label }) {
  const tone = getStatusTone(status);

  return (
    <span
      style={{
        display: "inline-flex",
        alignItems: "center",
        padding: "5px 8px",
        borderRadius: 999,
        background: tone.background,
        color: tone.color,
        fontSize: 10,
        lineHeight: 1.2,
        fontWeight: 900,
        whiteSpace: "nowrap",
      }}
    >
      {label || status}
    </span>
  );
}


// Which days the employee may enter hours for. Shared by the row buttons and bulk edit.
// Holidays and days off stay editable so holiday or extra work can be recorded.
function entryEditState(entry, isWeekEditable) {
  const canEdit =
    isWeekEditable &&
    entry.work_date <= getDateKeyInTimezone(entry.working_timezone) &&
    !entry.is_full_day_leave &&
    !NON_EDITABLE_DAY_STATUSES.includes(entry.day_status);
  const needsHours = Boolean(
    canEdit && entry.scheduled_login_at && !entry.holiday_id && !entry.actual_login_at,
  );
  return { canEdit, needsHours };
}

function getDateKeyInTimezone(timezone) {
  return new Intl.DateTimeFormat("en-CA", {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    timeZone: timezone || "UTC",
  }).format(new Date());
}

function SummaryCard({ icon: Icon, label, value, tone, background }) {
  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 11,
        padding: 14,
        borderRadius: 15,
        border: "1px solid #e2e8f0",
        background: "#ffffff",
      }}
    >
      <div
        style={{
          width: 40,
          height: 40,
          display: "grid",
          placeItems: "center",
          borderRadius: 12,
          color: tone,
          background,
        }}
      >
        <Icon size={19} />
      </div>
      <div>
        <div style={{ fontSize: 21, fontWeight: 900, color: "#0f172a" }}>
          {value}
        </div>
        <div
          style={{
            marginTop: 3,
            color: "#64748b",
            fontSize: 11,
            fontWeight: 800,
          }}
        >
          {label}
        </div>
      </div>
    </div>
  );
}

export default function MyTimesheetPage() {
  const [activeTab, setActiveTab] = useState("timesheet");
  const [weekStart, setWeekStart] = useState(getWeekStartKey);
  const [week, setWeek] = useState(null);
  const [schedules, setSchedules] = useState([]);
  // Latest version still in use (replaced and rejected ones are history only).
  const editableSchedule =
    schedules.find((schedule) => !["replaced", "rejected"].includes(schedule.status)) || null;
  const [editingEntry, setEditingEntry] = useState(null);
  const [bulkEditing, setBulkEditing] = useState(false);
  const [attachmentsEntry, setAttachmentsEntry] = useState(null);
  const [monthTotals, setMonthTotals] = useState(null);
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [confirmSubmitOpen, setConfirmSubmitOpen] = useState(false);
  const isMobile = useIsMobile();
  const [errorText, setErrorText] = useState("");
  const [successText, setSuccessText] = useState("");
  const [scheduleNotice, setScheduleNotice] = useState("");
  // { weekStart, list }: kept with its week so a stale list never describes another week.
  const [assignments, setAssignments] = useState(null);

  const loadWeek = useCallback(async () => {
    setLoading(true);
    setErrorText("");

    try {
      const [weekData, scheduleData] = await Promise.all([
        getTimesheetWeek(weekStart),
        getEmployeeSchedules(),
      ]);
      setWeek(weekData);
      setSchedules(scheduleData);
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to load the timesheet.");
    } finally {
      setLoading(false);
    }
  }, [weekStart]);

  // Refresh attachment counts without the loading state, so open dialogs stay put.
  const refreshWeekQuietly = useCallback(async () => {
    try {
      setWeek(await getTimesheetWeek(weekStart));
    } catch (error) {
      console.error(error);
    }
  }, [weekStart]);

  // Client-site assignments for the shown week, to explain where the hours are billed.
  const employeeId = week?.employee_id;
  const shownWeekStart = week?.week_start;
  useEffect(() => {
    if (!employeeId || !shownWeekStart) return undefined;
    let active = true;

    getWeekAssignments(employeeId, shownWeekStart)
      .then((result) => {
        if (active) setAssignments({ weekStart: shownWeekStart, list: result });
      })
      .catch((error) => console.error(error));

    return () => {
      active = false;
    };
  }, [employeeId, shownWeekStart]);

  // Month-to-date totals for the month this week belongs to; reloads whenever the week does.
  useEffect(() => {
    if (!week?.employee_id || !week?.week_start) return undefined;
    let active = true;
    const monthKey = weekMonthKey(week.week_start);

    getMonthTotals(week.employee_id, monthKey)
      .then((result) => {
        if (active) setMonthTotals({ ...result, monthKey });
      })
      .catch((error) => console.error(error));

    return () => {
      active = false;
    };
  }, [week]);

  useEffect(() => {
    let active = true;

    Promise.all([getTimesheetWeek(weekStart), getEmployeeSchedules()])
      .then(([weekData, scheduleData]) => {
        if (!active) return;
        setWeek(weekData);
        setSchedules(scheduleData);
      })
      .catch((error) => {
        console.error(error);
        if (active) {
          setErrorText(error.message || "Unable to load the timesheet.");
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [weekStart]);

  const totals = useMemo(() => {
    const entries = week?.entries || [];
    const sum = (field) =>
      entries.reduce((total, entry) => total + Number(entry[field] || 0), 0);
    return {
      hours: sum("hours_worked"),
      paid: sum("paid_hours"),
      billable: sum("billable_hours"),
      overtime: sum("overtime_hours") + sum("holiday_work_hours"),
      missing: entries.filter((entry) => {
        if (
          entry.leave_request_id ||
          ["upcoming", "approved_leave", "loss_of_pay"].includes(
            entry.day_status,
          )
        ) {
          return false;
        }

        return (
          // Without a schedule every day is stored as missing_entry; only working days count.
          (entry.day_status === "missing_entry" && entry.scheduled_login_at) ||
          (entry.scheduled_login_at &&
            !entry.is_full_day_leave &&
            entry.day_status !== "company_holiday" &&
            (!entry.actual_login_at || !entry.actual_logout_at))
        );
      }).length,
      modified: entries.filter((entry) => entry.manually_modified).length,
      leave: entries.filter((entry) => entry.leave_request_id).length,
    };
  }, [week]);

  const isEditable = EDITABLE_WEEK_STATUSES.includes(week?.status || "draft");
  // After submitting, the employee can still attach the client's approval to a day whose
  // overtime is pending or rejected (adding proof to a rejected day sends it back to review).
  const canAddOvertimeProof = (entry) =>
    isEditable ||
    (["submitted", "approved"].includes(week?.status) &&
      ["pending", "rejected"].includes(entry?.overtime_status));
  // The database accepts a submission only after the week's last scheduled working day.
  const workingDaysAhead = (week?.entries || []).some(
    (entry) => entry.day_status === "upcoming" && entry.scheduled_login_at,
  );
  // No scheduled working day (no schedule yet, or the whole week is leave or holidays):
  // there is nothing to fill in or submit.
  const hasWorkingDays = (week?.entries || []).some(
    (entry) => entry.scheduled_login_at,
  );
  // Proof is mandatory for every day with overtime or holiday work.
  const overtimeWithoutProof = (week?.entries || []).filter(
    (entry) =>
      Number(entry.overtime_hours || 0) + Number(entry.holiday_work_hours || 0) > 0 &&
      !attachmentCount(entry),
  );
  const submitBlockedReason = workingDaysAhead
    ? "You can submit after the last working day of this week"
    : totals.missing > 0
      ? "Enter hours for every working day before submitting"
      : overtimeWithoutProof.length > 0
        ? `Attach proof for the overtime on ${overtimeWithoutProof
            .map((entry) => formatTimesheetDate(entry.work_date))
            .join(", ")} before submitting`
        : "";
  const bulkEditableEntries = (week?.entries || [])
    .map((entry) => ({ ...entry, ...entryEditState(entry, isEditable) }))
    .filter((entry) => entry.canEdit);
  const statusMessage = weekStatusMessage(week);
  const messageTone = MESSAGE_TONES[statusMessage.tone];
  const weekAssignments =
    assignments && assignments.weekStart === shownWeekStart ? assignments.list : null;
  const assignmentStatus = weekAssignments
    ? describeWeekAssignment(weekAssignments, shownWeekStart)
    : null;
  const assignmentTone = assignmentStatus ? MESSAGE_TONES[assignmentStatus.tone] : null;
  const billableNote = unassignedBillableNote(week?.entries, weekAssignments);

  async function handleSubmitWeek() {
    if (!week?.id) return;
    setSubmitting(true);
    setErrorText("");
    setSuccessText("");
    try {
      await submitTimesheetWeek(week.id);
      setSuccessText("Timesheet submitted for Admin/HR review.");
      await loadWeek();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to submit the timesheet.");
    } finally {
      setSubmitting(false);
      setConfirmSubmitOpen(false);
    }
  }

  // What a day shows, shared by the desktop table row and the phone card.
  function entryParts(entry) {
    const { canEdit, needsHours } = entryEditState(entry, isEditable);
    const overtimeHours = Number(entry.overtime_hours || 0);
    const holidayHours = Number(entry.holiday_work_hours || 0);
    const clip = isMobile
      ? {}
      : { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" };

    return {
      weekday: new Intl.DateTimeFormat("en-IN", { weekday: "short" }).format(
        new Date(`${entry.work_date}T00:00:00`),
      ),
      start: formatTimeInTimezone(entry.actual_login_at, entry.working_timezone),
      end: formatTimeInTimezone(entry.actual_logout_at, entry.working_timezone),
      hasTimes: Boolean(entry.actual_login_at || entry.actual_logout_at),
      hasExtraHours: overtimeHours > 0 || holidayHours > 0,
      hasRemarks: Boolean(entry.employee_remarks || entry.edit_reason),
      overtime: (
        <>
          {overtimeHours > 0 && `${hours(entry.overtime_hours)} OT`}
          {holidayHours > 0 && `${hours(entry.holiday_work_hours)} holiday`}
          {!overtimeHours && !holidayHours && "-"}
          <div>
            <OvertimeStatusTag entry={entry} />
          </div>
          {canAddOvertimeProof(entry) &&
            (entry.overtime_status === "rejected" ||
              (entry.overtime_status === "pending" && !attachmentCount(entry))) && (
              <button
                type="button"
                onClick={() => setAttachmentsEntry(entry)}
                title="Attach the client's approval for this overtime"
                style={{
                  marginTop: 4,
                  padding: isMobile ? "6px 12px" : "2px 8px",
                  border: "1px solid #fed7aa",
                  borderRadius: 999,
                  background: "#ffffff",
                  color: "#9a3412",
                  fontSize: isMobile ? 12 : 10,
                  fontWeight: 800,
                  cursor: "pointer",
                }}
              >
                {entry.overtime_status === "rejected" ? "Add proof & resubmit" : "Add proof"}
              </button>
            )}
        </>
      ),
      remarks: (
        <>
          <div style={{ display: "flex", alignItems: "center", gap: 6, minWidth: 0 }}>
            <AttachmentBadge
              count={attachmentCount(entry)}
              onClick={() => setAttachmentsEntry(entry)}
            />
            <div title={entry.employee_remarks || ""} style={{ ...clip, fontSize: 12 }}>
              {entry.employee_remarks || (isMobile ? "" : "-")}
            </div>
          </div>
          {entry.edit_reason && (
            <div
              title={entry.edit_reason}
              style={{ ...clip, marginTop: 3, color: "#9a3412", fontSize: isMobile ? 11 : 10, fontWeight: 750 }}
            >
              Reason: {entry.edit_reason}
            </div>
          )}
        </>
      ),
      action: (
        <button
          type="button"
          disabled={!canEdit}
          onClick={() => setEditingEntry(entry)}
          title={canEdit ? "Enter or change hours for this day" : "This day cannot be edited"}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            alignSelf: "flex-start",
            flexShrink: 0,
            padding: isMobile ? "10px 14px" : "7px 9px",
            border: needsHours ? "1px solid #2563eb" : "1px solid #cbd5e1",
            borderRadius: 8,
            background: needsHours ? "#2563eb" : "#ffffff",
            color: needsHours ? "#ffffff" : "#2563eb",
            fontSize: isMobile ? 13 : 11,
            fontWeight: 850,
            cursor: canEdit ? "pointer" : "not-allowed",
            opacity: canEdit ? 1 : 0.4,
          }}
        >
          <Edit3 size={14} />
          {needsHours ? "Add hours" : "Edit"}
        </button>
      ),
    };
  }

  return (
    <div
      style={{
        width: "100%",
        minWidth: 0,
        paddingBottom: 32,
        boxSizing: "border-box",
      }}
    >
      <section className="page-hero"
        style={{
          position: "relative",
          overflow: "hidden",
          padding: 28,
          marginBottom: 22,
          borderRadius: 28,
          color: "#ffffff",
          background:
            "radial-gradient(circle at top left, rgba(37, 99, 235, 0.20), transparent 30%), linear-gradient(135deg, #0f172a 0%, #172554 48%, #0f172a 100%)",
          boxShadow: "0 24px 60px rgba(15, 23, 42, 0.20)",
        }}
      >
        <div
          style={{
            position: "absolute",
            right: -80,
            top: -80,
            width: 260,
            height: 260,
            borderRadius: 999,
            background: "rgba(14, 165, 233, 0.18)",
            filter: "blur(2px)",
          }}
        />

        <div
          style={{
            position: "relative",
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: 22,
            flexWrap: "wrap",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
            <div
              style={{
                width: 74,
                height: 74,
                borderRadius: 24,
                background: "linear-gradient(135deg, #2563eb, #06b6d4)",
                display: "grid",
                placeItems: "center",
                boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.24)",
                flexShrink: 0,
              }}
            >
              <Clock3 size={30} />
            </div>

            <div>
              <h1
                style={{
                  margin: 0,
                  color: "#ffffff",
                  fontSize: 32,
                  lineHeight: 1.08,
                  fontWeight: 900,
                  letterSpacing: "-0.04em",
                }}
              >
                My Timesheet
              </h1>
              <p
                style={{
                  margin: "10px 0 0",
                  color: "#cbd5e1",
                  fontSize: 15,
                }}
              >
                {activeTab === "timesheet"
                  ? "Enter your hours for each working day and submit the week."
                  : "Update working days and shift times with an effective date."}
              </p>
            </div>
          </div>

          <div
            style={{
              display: "flex",
              alignItems: "stretch",
              justifyContent: "flex-end",
              gap: 10,
              flex: "1 1 360px",
              flexWrap: "wrap",
            }}
          >
            {activeTab === "timesheet" && (
              <div
                style={{
                  minWidth: 230,
                  padding: "11px 13px",
                  border: "1px solid rgba(255,255,255,0.14)",
                  borderRadius: 13,
                  background: "rgba(255,255,255,0.08)",
                }}
              >
                <div
                  style={{ color: "#93c5fd", fontSize: 10, fontWeight: 850 }}
                >
                  SELECTED WEEK
                </div>
                <div style={{ marginTop: 4, fontSize: 12, fontWeight: 800 }}>
                  {formatTimesheetDate(weekStart)} –{" "}
                  {formatTimesheetDate(getWeekEndKey(weekStart))}
                </div>
              </div>
            )}

            <button
              type="button"
              onClick={loadWeek}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 7,
                padding: "11px 14px",
                border: "1px solid rgba(255,255,255,0.20)",
                borderRadius: 13,
                background: "rgba(255,255,255,0.10)",
                color: "#ffffff",
                fontWeight: 850,
                cursor: "pointer",
              }}
            >
              <RefreshCcw size={17} />
              Refresh
            </button>
          </div>
        </div>
      </section>

      <div
        style={{
          display: "flex",
          gap: 8,
          width: "fit-content",
          marginTop: 0,
          padding: 6,
          borderRadius: 12,
          background: "#e2e8f0",
        }}
      >
        {[
          ["timesheet", "Weekly Timesheet", Clock3],
          ["schedule", "My Schedule", Settings2],
        ].map(([id, label, Icon]) => (
          <button
            key={id}
            type="button"
            onClick={() => setActiveTab(id)}
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 6,
              padding: "8px 12px",
              border: 0,
              borderRadius: 8,
              background: activeTab === id ? "#ffffff" : "transparent",
              color: activeTab === id ? "#0f172a" : "#64748b",
              fontSize: 12,
              fontWeight: 850,
              cursor: "pointer",
              boxShadow:
                activeTab === id ? "0 2px 8px rgba(15,23,42,0.08)" : "none",
            }}
          >
            <Icon size={15} />
            {label}
          </button>
        ))}
      </div>

      {activeTab === "timesheet" && (
        <>
      <div
        style={{
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
          marginTop: 17,
          padding: 12,
          border: "1px solid #e2e8f0",
          borderRadius: 14,
          background: "#ffffff",
        }}
      >
        <button
          type="button"
          onClick={() => {
            setLoading(true);
            setErrorText("");
            setSuccessText("");
            setWeekStart(shiftWeekKey(weekStart, -1));
          }}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            border: 0,
            background: "transparent",
            color: "#334155",
            fontWeight: 850,
            cursor: "pointer",
          }}
        >
          <ChevronLeft size={18} />
          Previous
        </button>
        <div style={{ textAlign: "center" }}>
          <div style={{ fontSize: 13, fontWeight: 900, color: "#0f172a" }}>
            {formatTimesheetDate(weekStart)} –{" "}
            {formatTimesheetDate(getWeekEndKey(weekStart))}
          </div>
          <div
            style={{
              display: "flex",
              alignItems: "center",
              justifyContent: "center",
              gap: 8,
              marginTop: 4,
            }}
          >
            <StatusBadge
              status={week?.status || "draft"}
              label={WEEK_STATUS_LABELS[week?.status] || "Draft"}
            />
            {weekStart === getWeekStartKey() ? (
              <span style={{ fontSize: 11, fontWeight: 800, color: "#64748b" }}>
                This week
              </span>
            ) : (
              <button
                type="button"
                onClick={() => {
                  setLoading(true);
                  setErrorText("");
                  setSuccessText("");
                  setWeekStart(getWeekStartKey());
                }}
                title="Go back to the current week"
                style={{
                  display: "inline-flex",
                  alignItems: "center",
                  gap: 4,
                  padding: "4px 9px",
                  border: "1px solid #bfdbfe",
                  borderRadius: 999,
                  background: "#eff6ff",
                  color: "#1d4ed8",
                  fontSize: 11,
                  fontWeight: 850,
                  cursor: "pointer",
                }}
              >
                <CalendarClock size={12} />
                Back to this week
              </button>
            )}
          </div>
        </div>
        <button
          type="button"
          onClick={() => {
            setLoading(true);
            setErrorText("");
            setSuccessText("");
            setWeekStart(shiftWeekKey(weekStart, 1));
          }}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            border: 0,
            background: "transparent",
            color: "#334155",
            fontWeight: 850,
            cursor: "pointer",
          }}
        >
          Next
          <ChevronRight size={18} />
        </button>
      </div>

      <div className="stat-grid"
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))",
          gap: 12,
          marginTop: 14,
        }}
      >
        <SummaryCard
          icon={Clock3}
          label="Hours Worked"
          value={hours(totals.hours)}
          tone="#2563eb"
          background="#eff6ff"
        />
        <SummaryCard
          icon={CalendarClock}
          label="Paid Hours"
          value={hours(totals.paid)}
          tone="#0891b2"
          background="#ecfeff"
        />
        <SummaryCard
          icon={Edit3}
          label="Overtime / Holiday Work"
          value={hours(totals.overtime)}
          tone="#ea580c"
          background="#fff7ed"
        />
        <SummaryCard
          icon={AlertCircle}
          label="Days Without Hours"
          value={totals.missing}
          tone="#dc2626"
          background="#fef2f2"
        />
      </div>

      {monthTotals && (
        <div
          style={{
            display: "flex",
            flexWrap: "wrap",
            alignItems: "center",
            gap: "6px 18px",
            marginTop: 12,
            padding: "10px 14px",
            border: "1px solid #e2e8f0",
            borderRadius: 12,
            background: "#ffffff",
            color: "#334155",
            fontSize: 12,
          }}
        >
          <strong style={{ color: "#0f172a" }}>
            {new Date(`${monthTotals.monthKey}T00:00:00`).toLocaleDateString(
              "en-GB",
              { month: "long", year: "numeric" },
            )}{" "}
            month total
          </strong>
          <span>Worked {hours(monthTotals.worked)} h</span>
          <span>Paid {hours(monthTotals.paid)} h</span>
          <span>Billable {hours(monthTotals.billable)} h</span>
          <span>OT / Holiday {hours(monthTotals.overtime)} h</span>
          {monthTotals.missingDays > 0 && (
            <span style={{ color: "#b91c1c", fontWeight: 750 }}>
              {monthTotals.missingDays} day(s) without hours
            </span>
          )}
          {monthTotals.lossOfPayDays > 0 && (
            <span style={{ color: "#b91c1c", fontWeight: 750 }}>
              {monthTotals.lossOfPayDays} loss-of-pay day(s)
            </span>
          )}
        </div>
      )}

      <div
        style={{
          marginTop: 12,
          padding: 12,
          borderRadius: 12,
          border: `1px solid ${messageTone.border}`,
          background: messageTone.background,
          color: messageTone.color,
          fontSize: 12,
          fontWeight: 750,
        }}
      >
        {statusMessage.text}
      </div>

      {assignmentStatus && (
        <div
          style={{
            marginTop: 12,
            padding: 12,
            borderRadius: 12,
            border: `1px solid ${assignmentTone.border}`,
            background: assignmentTone.background,
            color: assignmentTone.color,
            fontSize: 12,
            fontWeight: 750,
            lineHeight: 1.6,
          }}
        >
          <div style={{ textTransform: "uppercase", letterSpacing: 0.6, fontSize: 11, opacity: 0.8 }}>
            Client site this week
          </div>
          {assignmentStatus.lines.map((line) => (
            <div key={line}>{line}</div>
          ))}
        </div>
      )}

      {successText && (
        <div
          style={{
            marginTop: 12,
            padding: 12,
            borderRadius: 12,
            background: "#f0fdf4",
            color: "#166534",
            fontSize: 12,
            fontWeight: 750,
          }}
        >
          {successText}
        </div>
      )}

      {errorText && (
        <div
          style={{
            marginTop: 12,
            padding: 12,
            borderRadius: 12,
            background: "#fef2f2",
            color: "#b91c1c",
            fontSize: 12,
            fontWeight: 750,
          }}
        >
          {errorText}
        </div>
      )}

      <section
        style={{
          marginTop: 15,
          border: "1px solid #e2e8f0",
          borderRadius: 18,
          background: "#ffffff",
          overflow: "hidden",
        }}
      >
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: 12,
            padding: "15px 17px",
            borderBottom: "1px solid #e2e8f0",
          }}
        >
          <div>
            <div style={{ fontSize: 16, fontWeight: 900, color: "#0f172a" }}>
              Weekly Entries
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              Times are displayed in each entry’s working timezone.
            </div>
          </div>
          {!loading && bulkEditableEntries.length > 1 && (
            <button
              type="button"
              onClick={() => setBulkEditing(true)}
              title="Enter the same hours for several days at once"
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 6,
                padding: "9px 12px",
                border: "1px solid #2563eb",
                borderRadius: 10,
                background: "#ffffff",
                color: "#2563eb",
                fontSize: 12,
                fontWeight: 850,
                cursor: "pointer",
                flexShrink: 0,
              }}
            >
              <CalendarClock size={14} />
              Bulk Edit
            </button>
          )}
        </div>

        {isMobile ? (
          <div style={{ display: "grid" }}>
            {loading ? (
              <div style={{ padding: 16, color: "#64748b", fontSize: 13 }}>Loading the week...</div>
            ) : (
              (week?.entries || []).map((entry) => {
                const parts = entryParts(entry);
                return (
                  <article
                    key={entry.id}
                    style={{
                      padding: "12px 14px",
                      borderBottom: "1px solid #e2e8f0",
                      background: entry.manually_modified ? "#fff7ed" : "#ffffff",
                    }}
                  >
                    <div style={{ display: "flex", justifyContent: "space-between", gap: 10 }}>
                      <div style={{ minWidth: 0 }}>
                        <div style={{ fontSize: 14, fontWeight: 900, color: "#0f172a" }}>
                          {parts.weekday}, {formatTimesheetDate(entry.work_date)}
                        </div>
                        <DayTag entry={entry} />
                      </div>
                      {parts.action}
                    </div>
                    {parts.hasTimes && (
                      <div style={{ marginTop: 8, fontSize: 13, color: "#334155", fontWeight: 750 }}>
                        {parts.start} – {parts.end}
                      </div>
                    )}
                    <div
                      style={{
                        display: "grid",
                        gridTemplateColumns: "repeat(3, minmax(0, 1fr))",
                        gap: 8,
                        marginTop: 8,
                      }}
                    >
                      {[
                        ["Worked", hours(entry.hours_worked)],
                        ["Paid", hours(entry.paid_hours)],
                        ["Billable", hours(entry.billable_hours)],
                      ].map(([label, value]) => (
                        <div key={label}>
                          <div style={{ fontSize: 10, fontWeight: 850, color: "#64748b", textTransform: "uppercase" }}>
                            {label}
                          </div>
                          <div style={{ fontSize: 14, fontWeight: 900, color: "#0f172a" }}>{value}</div>
                        </div>
                      ))}
                    </div>
                    {parts.hasExtraHours && (
                      <div style={{ marginTop: 8, fontSize: 12, color: "#334155", fontWeight: 750 }}>
                        {parts.overtime}
                      </div>
                    )}
                    {(parts.hasRemarks || attachmentCount(entry) > 0) && (
                      <div style={{ marginTop: 8, fontSize: 12, color: "#334155" }}>{parts.remarks}</div>
                    )}
                  </article>
                );
              })
            )}
          </div>
        ) : (
        <div style={{ overflowX: "auto" }}>
          <table
            style={{
              width: "100%",
              minWidth: 1100,
              borderCollapse: "collapse",
              tableLayout: "fixed",
            }}
          >
            <thead style={{ background: "#f8fafc" }}>
              <tr>
                {[
                  ["Date", 110],
                  ["Day", 70],
                  ["Start", 100],
                  ["End", 100],
                  ["Worked", 70],
                  ["Paid", 65],
                  ["Billable", 70],
                  ["OT / Holiday", 90],
                  ["Remarks / Reason", 190],
                  ["Action", 100],
                ].map(([header, width]) => (
                  <th
                    key={header}
                    style={{
                      width,
                      padding: "11px 10px",
                      textAlign: "left",
                      borderBottom: "1px solid #e2e8f0",
                      color: "#475569",
                      fontSize: 10,
                      fontWeight: 900,
                      textTransform: "uppercase",
                      letterSpacing: 0.5,
                    }}
                  >
                    {header}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <TableSkeletonRows rows={7} columns={10} />
              ) : (
                (week?.entries || []).map((entry) => {
                  const parts = entryParts(entry);
                  return (
                    <tr
                      key={entry.id}
                      style={{
                        background: entry.manually_modified
                          ? "#fff7ed"
                          : "#ffffff",
                      }}
                    >
                      <td style={tableCellStyle}>
                        <div>{formatTimesheetDate(entry.work_date)}</div>
                        <DayTag entry={entry} />
                      </td>
                      <td style={tableCellStyle}>{parts.weekday}</td>
                      <td style={tableCellStyle}>{parts.start}</td>
                      <td style={tableCellStyle}>{parts.end}</td>
                      <td
                        style={{
                          ...tableCellStyle,
                          fontWeight: 900,
                          color: "#0f172a",
                        }}
                      >
                        {hours(entry.hours_worked)}
                      </td>
                      <td style={tableCellStyle}>{hours(entry.paid_hours)}</td>
                      <td style={tableCellStyle}>
                        {hours(entry.billable_hours)}
                      </td>
                      <td style={tableCellStyle}>{parts.overtime}</td>
                      <td style={tableCellStyle}>{parts.remarks}</td>
                      <td style={tableCellStyle}>{parts.action}</td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
        )}

        <div
          style={{
            display: "flex",
            justifyContent: "flex-end",
            flexDirection: isMobile ? "column" : "row",
            alignItems: isMobile ? "stretch" : "center",
            gap: 12,
            padding: 15,
            borderTop: "1px solid #e2e8f0",
            background: "#f8fafc",
          }}
        >
          <div style={{ fontSize: 12, color: "#64748b", fontWeight: 750 }}>
            {!hasWorkingDays
              ? "No working days are scheduled for this week, so there is nothing to submit. If this is wrong, set your schedule in the My Schedule tab or ask HR."
              : totals.missing > 0
              ? `${totals.missing} working day(s) still need hours`
              : workingDaysAhead
                ? `Up to date. Submit after the last working day · Billable so far: ${hours(totals.billable)} h`
                : overtimeWithoutProof.length > 0
                  ? submitBlockedReason
                  : `Billable this week: ${hours(totals.billable)} h`}
            {hasWorkingDays && billableNote && (
              <span style={{ color: "#9a3412" }}>
                {" · "}
                {billableNote}
              </span>
            )}
          </div>
          {isEditable && week?.id && hasWorkingDays && (
            <button
              type="button"
              onClick={() => setConfirmSubmitOpen(true)}
              disabled={submitting || loading || Boolean(submitBlockedReason)}
              title={
                submitBlockedReason || "Send this week to Admin/HR for review"
              }
              style={{
                display: "inline-flex",
                justifyContent: "center",
                alignItems: "center",
                gap: 6,
                padding: isMobile ? "13px 14px" : "10px 14px",
                border: 0,
                borderRadius: 10,
                background: "#2563eb",
                color: "#ffffff",
                fontSize: 12,
                fontWeight: 850,
                cursor:
                  submitting || submitBlockedReason ? "not-allowed" : "pointer",
                opacity:
                  submitting || loading || submitBlockedReason ? 0.5 : 1,
              }}
            >
              <Send size={14} />
              {submitting ? "Submitting..." : "Submit Week"}
            </button>
          )}
        </div>
      </section>
        </>
      )}

      {activeTab === "schedule" && (
        <section
          style={{
            marginTop: 15,
            padding: 18,
            border: "1px solid #e2e8f0",
            borderRadius: 18,
            background: "#ffffff",
          }}
        >
          <ScheduleEditor
            key={editableSchedule?.id || "new-schedule"}
            initialSchedule={editableSchedule}
            savedNotice={scheduleNotice}
            onSaved={() => {
              setScheduleNotice("Schedule saved.");
              loadWeek();
            }}
          />

          <div
            style={{
              marginTop: 20,
              paddingTop: 16,
              borderTop: "1px solid #e2e8f0",
            }}
          >
            <div style={{ fontSize: 15, fontWeight: 900, color: "#0f172a" }}>
              Schedule History
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              Previous versions remain available for historical timesheets.
            </div>

            <div style={{ display: "grid", gap: 9, marginTop: 12 }}>
              {schedules.length === 0 ? (
                <div
                  style={{
                    padding: 20,
                    borderRadius: 12,
                    background: "#f8fafc",
                    color: "#64748b",
                    fontSize: 12,
                    textAlign: "center",
                  }}
                >
                  No schedule versions found.
                </div>
              ) : (
                schedules.map((schedule) => (
                  <div
                    key={schedule.id}
                    style={{
                      display: "flex",
                      justifyContent: "space-between",
                      alignItems: "center",
                      gap: 12,
                      padding: 12,
                      border: "1px solid #e2e8f0",
                      borderRadius: 12,
                      background: "#f8fafc",
                    }}
                  >
                    <div>
                      <div
                        style={{
                          color: "#0f172a",
                          fontSize: 12,
                          fontWeight: 900,
                        }}
                      >
                        {schedule.status === "replaced"
                          ? `Was effective ${formatTimesheetDate(schedule.effective_from)}; replaced by a later save for the same date`
                          : `Effective ${formatTimesheetDate(schedule.effective_from)}${
                              schedule.effective_to
                                ? ` to ${formatTimesheetDate(schedule.effective_to)}`
                                : " onwards"
                            }`}
                      </div>
                      <div
                        style={{
                          marginTop: 4,
                          color: "#334155",
                          fontSize: 12,
                          fontWeight: 700,
                        }}
                      >
                        {describeScheduleDays(schedule.days)}
                      </div>
                      <div
                        style={{
                          marginTop: 4,
                          color: "#64748b",
                          fontSize: 11,
                        }}
                      >
                        {schedule.working_timezone}
                        {schedule.change_reason
                          ? ` · ${schedule.change_reason}`
                          : ""}
                      </div>
                    </div>
                    <StatusBadge
                      status={schedule.status}
                      label={
                        schedule.status === "approved"
                          ? "Saved Version"
                          : schedule.status === "replaced"
                            ? "Replaced"
                            : schedule.status.replaceAll("_", " ")
                      }
                    />
                  </div>
                ))
              )}
            </div>
          </div>
        </section>
      )}

      {editingEntry && (
        <TimesheetEntryEditModal
          entry={editingEntry}
          onClose={() => setEditingEntry(null)}
          onSaved={loadWeek}
          onAttachmentsChanged={refreshWeekQuietly}
        />
      )}

      {attachmentsEntry && (
        <TimesheetAttachmentsModal
          entry={attachmentsEntry}
          canChange={canAddOvertimeProof(attachmentsEntry)}
          onClose={() => setAttachmentsEntry(null)}
          onChanged={refreshWeekQuietly}
        />
      )}

      {confirmSubmitOpen && (
        <ConfirmDialog
          title="Submit this week?"
          confirmLabel="Submit Week"
          busy={submitting}
          onConfirm={handleSubmitWeek}
          onCancel={() => setConfirmSubmitOpen(false)}
        >
          <div>
            <strong>
              {formatTimesheetDate(weekStart)} – {formatTimesheetDate(getWeekEndKey(weekStart))}
            </strong>{" "}
            goes to Admin/HR for review.
          </div>
          <div
            style={{
              margin: "10px 0",
              padding: "10px 12px",
              borderRadius: 10,
              background: "#f8fafc",
              border: "1px solid #e2e8f0",
              fontWeight: 750,
              color: "#0f172a",
            }}
          >
            Worked {hours(totals.hours)} h · Paid {hours(totals.paid)} h · Billable{" "}
            {hours(totals.billable)} h
            {totals.overtime > 0 && ` · Overtime ${hours(totals.overtime)} h`}
          </div>
          <div style={{ color: "#64748b", fontSize: 12 }}>
            You can't change the hours after submitting unless Admin/HR returns the week.
          </div>
        </ConfirmDialog>
      )}

      {bulkEditing && (
        <TimesheetBulkEditModal
          entries={bulkEditableEntries}
          onClose={() => setBulkEditing(false)}
          onSaved={loadWeek}
        />
      )}
    </div>
  );
}

const tableCellStyle = {
  padding: "10px",
  borderBottom: "1px solid #f1f5f9",
  color: "#475569",
  fontSize: 12,
  verticalAlign: "middle",
  overflow: "hidden",
};
