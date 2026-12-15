import { useState } from "react";
import { X } from "lucide-react";
import {
  formatTimeInTimezone,
  formatTimesheetDate,
  toTimezoneDateTimeInput,
  updateTimesheetEntry,
} from "../../services/timesheetService";

function nextDateKey(dateKey) {
  const date = new Date(`${dateKey}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + 1);
  return date.toISOString().slice(0, 10);
}

function scheduledTime(entry, field, fallback) {
  const local = toTimezoneDateTimeInput(entry?.[field], entry?.working_timezone);
  return local ? local.slice(11, 16) : fallback;
}

/**
 * Enter the same start and end time for several days of one week.
 * Each day is saved through the same call as the single-day form, so the
 * database rules (editable weeks and days, audit trail) apply unchanged.
 * entries: the days the employee may edit; entries with needsHours are ticked first.
 */
export default function TimesheetBulkEditModal({ entries, onClose, onSaved }) {
  const [selectedIds, setSelectedIds] = useState(
    () => new Set(entries.filter((entry) => entry.needsHours).map((entry) => entry.id)),
  );
  const firstScheduled = entries.find((entry) => entry.scheduled_login_at);
  const [startTime, setStartTime] = useState(() =>
    scheduledTime(firstScheduled, "scheduled_login_at", "09:00"),
  );
  const [endTime, setEndTime] = useState(() =>
    scheduledTime(firstScheduled, "scheduled_logout_at", "17:00"),
  );
  const [remarks, setRemarks] = useState("");
  const [saving, setSaving] = useState(false);
  const [progress, setProgress] = useState("");
  const [errorText, setErrorText] = useState("");

  const selectedEntries = entries.filter((entry) => selectedIds.has(entry.id));
  const overwriteCount = selectedEntries.filter((entry) => entry.actual_login_at).length;
  const endsNextDay = startTime && endTime && endTime <= startTime;

  function toggle(entryId) {
    setSelectedIds((current) => {
      const next = new Set(current);
      if (next.has(entryId)) next.delete(entryId);
      else next.add(entryId);
      return next;
    });
  }

  function selectWhere(predicate) {
    setSelectedIds(new Set(entries.filter(predicate).map((entry) => entry.id)));
  }

  async function handleSubmit(event) {
    event.preventDefault();
    setErrorText("");

    if (!selectedEntries.length) {
      setErrorText("Select at least one day.");
      return;
    }
    if (!startTime || !endTime) {
      setErrorText("Start and end times are required.");
      return;
    }

    setSaving(true);
    const failures = [];
    const failedIds = new Set();
    for (const [index, entry] of selectedEntries.entries()) {
      setProgress(`Saving ${index + 1} of ${selectedEntries.length}...`);
      try {
        await updateTimesheetEntry(entry.id, {
          actualLoginLocal: `${entry.work_date}T${startTime}`,
          actualLogoutLocal: `${endsNextDay ? nextDateKey(entry.work_date) : entry.work_date}T${endTime}`,
          remarks: remarks || entry.employee_remarks || "",
        });
      } catch (error) {
        console.error(error);
        failures.push(`${formatTimesheetDate(entry.work_date)}: ${error.message || "not saved"}`);
        failedIds.add(entry.id);
      }
    }
    setProgress("");
    setSaving(false);
    await onSaved();

    if (failures.length) {
      setSelectedIds(failedIds);
      setErrorText(
        `${selectedEntries.length - failures.length} of ${selectedEntries.length} day(s) saved. Not saved: ${failures.join("; ")}. Only the days not saved are still selected.`,
      );
      return;
    }
    onClose();
  }

  const labelStyle = { fontSize: 12, fontWeight: 800, color: "#475569" };
  const inputStyle = {
    display: "block",
    width: "100%",
    marginTop: 6,
    padding: "9px 10px",
    border: "1px solid #cbd5e1",
    borderRadius: 10,
    fontSize: 13,
    boxSizing: "border-box",
  };
  const linkButtonStyle = {
    border: 0,
    background: "transparent",
    color: "#2563eb",
    fontSize: 11,
    fontWeight: 850,
    cursor: "pointer",
    padding: 0,
  };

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
          width: "min(600px, 100%)",
          maxHeight: "calc(100vh - 40px)",
          overflowY: "auto",
          padding: 22,
          borderRadius: 20,
          background: "#ffffff",
          boxShadow: "0 24px 60px rgba(15,23,42,0.3)",
          boxSizing: "border-box",
        }}
      >
        <div style={{ display: "flex", justifyContent: "space-between", gap: 16 }}>
          <div>
            <div style={{ fontSize: 18, fontWeight: 900, color: "#0f172a" }}>
              Bulk Edit Hours
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              Enter the same hours for several days. Times are in each day's working timezone.
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={saving}
            style={{ border: 0, background: "transparent", color: "#64748b", cursor: "pointer" }}
          >
            <X size={20} />
          </button>
        </div>

        <div
          style={{
            display: "flex",
            gap: 14,
            alignItems: "center",
            marginTop: 16,
            fontSize: 11,
            color: "#64748b",
            fontWeight: 750,
          }}
        >
          Select:
          <button type="button" style={linkButtonStyle} onClick={() => selectWhere((entry) => entry.needsHours)}>
            Days without hours
          </button>
          <button type="button" style={linkButtonStyle} onClick={() => selectWhere((entry) => entry.scheduled_login_at)}>
            All working days
          </button>
          <button type="button" style={linkButtonStyle} onClick={() => setSelectedIds(new Set())}>
            None
          </button>
        </div>

        <div
          style={{
            marginTop: 8,
            border: "1px solid #e2e8f0",
            borderRadius: 12,
            overflow: "hidden",
          }}
        >
          {entries.map((entry) => {
            const hasHours = Boolean(entry.actual_login_at);
            return (
              <label
                key={entry.id}
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 10,
                  padding: "9px 12px",
                  borderBottom: "1px solid #f1f5f9",
                  fontSize: 12,
                  color: "#334155",
                  cursor: "pointer",
                  background: selectedIds.has(entry.id) ? "#eff6ff" : "#ffffff",
                }}
              >
                <input
                  type="checkbox"
                  checked={selectedIds.has(entry.id)}
                  onChange={() => toggle(entry.id)}
                  disabled={saving}
                />
                <span style={{ width: 120, fontWeight: 800 }}>
                  {new Intl.DateTimeFormat("en-IN", { weekday: "short" }).format(
                    new Date(`${entry.work_date}T00:00:00`),
                  )}{" "}
                  {formatTimesheetDate(entry.work_date)}
                </span>
                <span style={{ color: "#64748b" }}>
                  {hasHours
                    ? `Has hours ${formatTimeInTimezone(entry.actual_login_at, entry.working_timezone)}–${formatTimeInTimezone(entry.actual_logout_at, entry.working_timezone)}`
                    : entry.holiday_id
                      ? "Holiday (hours count as holiday work)"
                      : entry.scheduled_login_at
                        ? "Working day, no hours yet"
                        : "Day off (hours count as overtime)"}
                </span>
              </label>
            );
          })}
        </div>

        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
            gap: 12,
            marginTop: 16,
          }}
        >
          <label style={labelStyle}>
            Start
            <input
              type="time"
              required
              value={startTime}
              onChange={(event) => setStartTime(event.target.value)}
              disabled={saving}
              style={inputStyle}
            />
          </label>
          <label style={labelStyle}>
            End
            <input
              type="time"
              required
              value={endTime}
              onChange={(event) => setEndTime(event.target.value)}
              disabled={saving}
              style={inputStyle}
            />
          </label>
        </div>
        {endsNextDay && (
          <div style={{ marginTop: 6, fontSize: 11, color: "#64748b", fontWeight: 750 }}>
            The end time is earlier than the start, so it is saved as the next day (overnight shift).
          </div>
        )}

        <label style={{ ...labelStyle, display: "block", marginTop: 12 }}>
          Remarks (optional)
          <input
            type="text"
            value={remarks}
            onChange={(event) => setRemarks(event.target.value)}
            placeholder="Applied to every selected day; leave empty to keep existing remarks"
            disabled={saving}
            style={inputStyle}
          />
        </label>

        {overwriteCount > 0 && (
          <div
            style={{
              marginTop: 12,
              padding: 10,
              borderRadius: 10,
              background: "#fff7ed",
              color: "#9a3412",
              fontSize: 12,
              fontWeight: 750,
            }}
          >
            {overwriteCount} selected day(s) already have hours. They will be replaced.
          </div>
        )}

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

        <div style={{ display: "flex", justifyContent: "flex-end", alignItems: "center", gap: 10, marginTop: 18 }}>
          {progress && <span style={{ fontSize: 12, color: "#64748b" }}>{progress}</span>}
          <button
            type="button"
            onClick={onClose}
            disabled={saving}
            style={{
              padding: "10px 14px",
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              background: "#ffffff",
              color: "#334155",
              fontSize: 12,
              fontWeight: 850,
              cursor: "pointer",
            }}
          >
            Cancel
          </button>
          <button
            type="submit"
            disabled={saving || !selectedEntries.length}
            style={{
              padding: "10px 14px",
              border: 0,
              borderRadius: 10,
              background: "#2563eb",
              color: "#ffffff",
              fontSize: 12,
              fontWeight: 850,
              cursor: saving || !selectedEntries.length ? "not-allowed" : "pointer",
              opacity: saving || !selectedEntries.length ? 0.5 : 1,
            }}
          >
            {saving ? "Saving..." : `Apply to ${selectedEntries.length} day(s)`}
          </button>
        </div>
      </form>
    </div>
  );
}
