import { displayDayStatus } from "../../services/timesheetService";

const TONES = {
  leave: { background: "#eff6ff", color: "#1d4ed8", border: "#bfdbfe" },
  holiday: { background: "#f5f3ff", color: "#6d28d9", border: "#ddd6fe" },
  alert: { background: "#fef2f2", color: "#991b1b", border: "#fecaca" },
  muted: { background: "#f8fafc", color: "#64748b", border: "#e2e8f0" },
};

// What, if anything, is worth flagging next to a day's date. Ordinary working days
// (hours entered, matching the schedule or not) get no tag: the hours columns say it.
function dayTag(entry) {
  const status = displayDayStatus(entry);

  if (entry?.holiday_id || status === "company_holiday") {
    return { label: entry.holiday?.name || "Holiday", tone: "holiday", hint: "Site holiday" };
  }
  if (status === "loss_of_pay") {
    return { label: "Loss of Pay", tone: "alert", hint: "Unpaid day" };
  }
  if (entry?.leave_request_id || status === "approved_leave") {
    return { label: entry.leave_type?.name || "Leave", tone: "leave", hint: "Approved leave" };
  }
  if (status === "missing_entry") {
    return { label: "Missing", tone: "alert", hint: "Scheduled working day with no hours entered" };
  }
  if (status === "weekly_off" || status === "not_scheduled") {
    return { label: "Off", tone: "muted", hint: "No working hours scheduled" };
  }
  if (status === "not_joined") {
    return { label: "Not joined", tone: "muted", hint: "Before the joining date" };
  }
  if (status === "after_last_working_date") {
    return { label: "Left", tone: "muted", hint: "After the last working date" };
  }
  return null;
}

// Small tag shown under a day's date for leave, holidays, loss of pay, missing and off days.
export default function DayTag({ entry }) {
  const tag = dayTag(entry);
  if (!tag) return null;

  const tone = TONES[tag.tone];
  return (
    <span
      title={tag.hint}
      style={{
        display: "inline-block",
        marginTop: 3,
        maxWidth: 140,
        overflow: "hidden",
        textOverflow: "ellipsis",
        padding: "1px 7px",
        border: `1px solid ${tone.border}`,
        borderRadius: 999,
        background: tone.background,
        color: tone.color,
        fontSize: 10,
        fontWeight: 800,
        whiteSpace: "nowrap",
        verticalAlign: "top",
      }}
    >
      {tag.label}
    </span>
  );
}
