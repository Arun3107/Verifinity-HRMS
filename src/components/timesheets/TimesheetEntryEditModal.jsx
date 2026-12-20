import { useState } from "react";
import { X } from "lucide-react";
import {
  formatTimesheetDate,
  toTimezoneDateTimeInput,
  updateTimesheetEntry,
} from "../../services/timesheetService";
import TimesheetAttachments from "./TimesheetAttachments";
import { DateTimeField } from "../common/TimeField";

export default function TimesheetEntryEditModal({
  entry,
  adminMode = false,
  onClose,
  onSaved,
  onAttachmentsChanged,
}) {
  // Empty days start from the scheduled times as a suggestion; nothing is saved until the employee saves.
  const [actualLoginLocal, setActualLoginLocal] = useState(() =>
    toTimezoneDateTimeInput(
      entry.actual_login_at || entry.scheduled_login_at,
      entry.working_timezone,
    ) || `${entry.work_date}T09:00`,
  );
  const [actualLogoutLocal, setActualLogoutLocal] = useState(() =>
    toTimezoneDateTimeInput(
      entry.actual_logout_at || entry.scheduled_logout_at,
      entry.working_timezone,
    ) || `${entry.work_date}T17:00`,
  );
  const [remarks, setRemarks] = useState(entry.employee_remarks || "");
  const [editReason, setEditReason] = useState(entry.edit_reason || "");
  const [saving, setSaving] = useState(false);
  const [errorText, setErrorText] = useState("");

  async function handleSubmit(event) {
    event.preventDefault();
    setErrorText("");

    if (!actualLoginLocal || !actualLogoutLocal) {
      setErrorText("Start and end times are required.");
      return;
    }

    if (adminMode && !editReason.trim()) {
      setErrorText("A reason is required when changing an employee's hours.");
      return;
    }

    setSaving(true);
    try {
      await updateTimesheetEntry(entry.id, {
        actualLoginLocal,
        actualLogoutLocal,
        remarks,
        editReason,
      });
      await onSaved();
      onClose();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to update the entry.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 100,
        display: "grid",
        placeItems: "center",
        padding: 20,
        background: "rgba(15, 23, 42, 0.58)",
      }}
    >
      <form
        onSubmit={handleSubmit}
        style={{
          width: "min(560px, 100%)",
          padding: 22,
          borderRadius: 20,
          background: "#ffffff",
          boxShadow: "0 24px 60px rgba(15,23,42,0.3)",
        }}
      >
        <div
          style={{
            display: "flex",
            alignItems: "flex-start",
            justifyContent: "space-between",
            gap: 16,
          }}
        >
          <div>
            <div style={{ fontSize: 18, fontWeight: 900, color: "#0f172a" }}>
              {adminMode ? "Admin Timesheet Correction" : "Enter Hours"}
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              {formatTimesheetDate(entry.work_date)} · {entry.working_timezone}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            style={{
              border: 0,
              background: "transparent",
              color: "#64748b",
              cursor: "pointer",
            }}
          >
            <X size={20} />
          </button>
        </div>

        {entry.scheduled_login_at === null && (
          <div
            style={{
              marginTop: 14,
              padding: 10,
              borderRadius: 10,
              background: "#eff6ff",
              color: "#1d4ed8",
              fontSize: 12,
              fontWeight: 750,
            }}
          >
            This is a non-scheduled day. Enter the complete worked period.
          </div>
        )}

        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
            gap: 12,
            marginTop: 16,
          }}
        >
          {[
            ["Start", actualLoginLocal, setActualLoginLocal],
            ["End", actualLogoutLocal, setActualLogoutLocal],
          ].map(([label, value, setter]) => (
            <div
              key={label}
              style={{ fontSize: 12, fontWeight: 800, color: "#475569" }}
            >
              {label}
              <DateTimeField
                label={label}
                value={value}
                onChange={setter}
                dateStyle={fieldStyle}
              />
            </div>
          ))}
        </div>

        <label style={labelStyle}>
          Remarks (optional)
          <textarea
            value={remarks}
            onChange={(event) => setRemarks(event.target.value)}
            rows={2}
            style={{ ...fieldStyle, resize: "vertical" }}
          />
        </label>

        {adminMode && (
          <label style={labelStyle}>
            Reason for change (required)
            <textarea
              value={editReason}
              onChange={(event) => setEditReason(event.target.value)}
              rows={2}
              required
              placeholder="Explain why this employee's hours are being changed"
              style={{ ...fieldStyle, resize: "vertical" }}
            />
          </label>
        )}

        {/* Proof comes from the employee; Admin/HR corrections can view files but not change them. */}
        <TimesheetAttachments
          entry={entry}
          canChange={!adminMode}
          onChanged={onAttachmentsChanged}
        />

        {errorText && (
          <div
            style={{
              marginTop: 12,
              padding: 10,
              borderRadius: 10,
              background: "#fef2f2",
              color: "#b91c1c",
              fontSize: 12,
              fontWeight: 750,
            }}
          >
            {errorText}
          </div>
        )}

        <div
          style={{
            display: "flex",
            justifyContent: "flex-end",
            gap: 9,
            marginTop: 18,
          }}
        >
          <button
            type="button"
            onClick={onClose}
            style={{
              padding: "9px 14px",
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              background: "#ffffff",
              color: "#475569",
              fontWeight: 800,
              cursor: "pointer",
            }}
          >
            Cancel
          </button>
          <button
            type="submit"
            disabled={saving}
            style={{
              padding: "9px 14px",
              border: 0,
              borderRadius: 10,
              background: "#2563eb",
              color: "#ffffff",
              fontWeight: 850,
              cursor: saving ? "wait" : "pointer",
              opacity: saving ? 0.65 : 1,
            }}
          >
            {saving ? "Saving..." : adminMode ? "Save Correction" : "Save Hours"}
          </button>
        </div>
      </form>
    </div>
  );
}

const labelStyle = {
  display: "block",
  marginTop: 14,
  fontSize: 12,
  fontWeight: 800,
  color: "#475569",
};

const fieldStyle = {
  width: "100%",
  boxSizing: "border-box",
  marginTop: 6,
  padding: "10px 11px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  background: "#ffffff",
  color: "#0f172a",
  colorScheme: "light",
};
