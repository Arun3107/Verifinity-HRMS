import { OVERTIME_STATUS_LABELS } from "../../services/timesheetService";

const TONES = {
  pending: { background: "#fff7ed", color: "#9a3412", border: "#fed7aa" },
  approved: { background: "#f0fdf4", color: "#166534", border: "#bbf7d0" },
  rejected: { background: "#fef2f2", color: "#991b1b", border: "#fecaca" },
};

const HINTS = {
  pending: "Waiting for Admin/HR. Only approved overtime counts toward pay and billing.",
  approved: "Approved: counts toward pay and billing.",
  rejected: "Rejected: not paid or billed as overtime.",
};

// Small tag showing whether a day's overtime / holiday work is approved.
export default function OvertimeStatusTag({ entry }) {
  const status = entry?.overtime_status;
  if (!status || status === "none") return null;

  const tone = TONES[status];
  const note = entry.overtime_decision_note ? ` Note: ${entry.overtime_decision_note}` : "";

  return (
    <span
      title={`${HINTS[status]}${note}`}
      style={{
        display: "inline-block",
        marginTop: 3,
        padding: "1px 7px",
        border: `1px solid ${tone.border}`,
        borderRadius: 999,
        background: tone.background,
        color: tone.color,
        fontSize: 10,
        fontWeight: 800,
        whiteSpace: "nowrap",
      }}
    >
      {OVERTIME_STATUS_LABELS[status]}
    </span>
  );
}
