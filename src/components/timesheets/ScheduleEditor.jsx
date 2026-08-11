import { useMemo, useState } from "react";
import { CalendarClock, CheckCircle2 } from "lucide-react";
import { createEmployeeScheduleVersion } from "../../services/timesheetService";

const WEEKDAYS = [
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
  "Sunday",
];

function createInitialDays() {
  return WEEKDAYS.map((name, index) => ({
    iso_weekday: index + 1,
    name,
    is_working_day: false,
    login_time: "10:00",
    logout_time: "19:00",
  }));
}

function createDaysFromSchedule(schedule) {
  if (!schedule?.days?.length) return createInitialDays();

  return WEEKDAYS.map((name, index) => {
    const scheduleDay = schedule.days.find(
      (day) => day.iso_weekday === index + 1,
    );

    return {
      iso_weekday: index + 1,
      name,
      is_working_day: Boolean(scheduleDay?.is_working_day),
      login_time: scheduleDay?.login_time?.slice(0, 5) || "10:00",
      logout_time: scheduleDay?.logout_time?.slice(0, 5) || "19:00",
    };
  });
}

function getNextEffectiveDate(schedule) {
  const today = new Date().toISOString().slice(0, 10);
  if (!schedule?.effective_from || schedule.effective_from < today) {
    return today;
  }

  const nextDate = new Date(`${schedule.effective_from}T00:00:00`);
  nextDate.setDate(nextDate.getDate() + 1);
  return nextDate.toISOString().slice(0, 10);
}

const fieldStyle = {
  width: "100%",
  minWidth: 0,
  padding: "10px 11px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  background: "#ffffff",
  color: "#0f172a",
  colorScheme: "light",
  fontSize: 13,
  boxSizing: "border-box",
};

export default function ScheduleEditor({
  employeeId = null,
  employeeName = "",
  initialSchedule = null,
  approveImmediately = false,
  onSaved,
}) {
  const [workingTimezone, setWorkingTimezone] = useState(
    initialSchedule?.working_timezone ||
      Intl.DateTimeFormat().resolvedOptions().timeZone ||
      "Asia/Kolkata",
  );
  const [effectiveFrom, setEffectiveFrom] = useState(() =>
    getNextEffectiveDate(initialSchedule),
  );
  const [changeReason, setChangeReason] = useState("");
  const [days, setDays] = useState(() =>
    createDaysFromSchedule(initialSchedule),
  );
  const [saving, setSaving] = useState(false);
  const [errorText, setErrorText] = useState("");
  const [successText, setSuccessText] = useState("");

  const timezoneOptions = useMemo(() => {
    if (typeof Intl.supportedValuesOf === "function") {
      return Intl.supportedValuesOf("timeZone");
    }

    return [
      "Asia/Kolkata",
      "Asia/Dubai",
      "Europe/London",
      "America/New_York",
      "America/Chicago",
      "America/Los_Angeles",
      "UTC",
    ];
  }, []);

  function updateDay(index, field, value) {
    setDays((current) =>
      current.map((day, dayIndex) =>
        dayIndex === index ? { ...day, [field]: value } : day,
      ),
    );
  }

  async function handleSubmit(event) {
    event.preventDefault();
    setErrorText("");
    setSuccessText("");

    if (!effectiveFrom || !workingTimezone) {
      setErrorText("Timezone and effective-from date are required.");
      return;
    }

    if (!days.some((day) => day.is_working_day)) {
      setErrorText("Select at least one working day.");
      return;
    }

    setSaving(true);

    try {
      const result = await createEmployeeScheduleVersion({
        employeeId,
        workingTimezone,
        effectiveFrom,
        changeReason,
        approveImmediately,
        submit: true,
        days: days.map((day) => ({
          iso_weekday: day.iso_weekday,
          is_working_day: day.is_working_day,
          login_time: day.is_working_day ? day.login_time : null,
          logout_time: day.is_working_day ? day.logout_time : null,
        })),
      });

      setSuccessText(
        result?.schedule?.status === "approved"
          ? "Schedule saved."
          : "Schedule submitted for approval.",
      );
      setChangeReason("");
      onSaved?.(result);
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to save the schedule.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <form onSubmit={handleSubmit}>
      <div
        style={{
          display: "flex",
          alignItems: "center",
          gap: 10,
          marginBottom: 16,
        }}
      >
        <div
          style={{
            width: 40,
            height: 40,
            borderRadius: 12,
            display: "grid",
            placeItems: "center",
            background: "#eff6ff",
            color: "#2563eb",
          }}
        >
          <CalendarClock size={20} />
        </div>
        <div>
          <div style={{ fontSize: 16, fontWeight: 900, color: "#0f172a" }}>
            {employeeName ? `${employeeName}'s Schedule` : "Employee Schedule"}
          </div>
          <div style={{ marginTop: 3, fontSize: 12, color: "#64748b" }}>
            Saving creates a new effective-dated schedule version.
          </div>
        </div>
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))",
          gap: 12,
          marginBottom: 15,
        }}
      >
        <label style={{ fontSize: 12, fontWeight: 800, color: "#475569" }}>
          Working timezone
          <input
            list="timesheet-timezones"
            value={workingTimezone}
            onChange={(event) => setWorkingTimezone(event.target.value)}
            style={{ ...fieldStyle, marginTop: 6 }}
            required
          />
          <datalist id="timesheet-timezones">
            {timezoneOptions.map((timezone) => (
              <option key={timezone} value={timezone} />
            ))}
          </datalist>
        </label>

        <label style={{ fontSize: 12, fontWeight: 800, color: "#475569" }}>
          Effective from
          <input
            type="date"
            value={effectiveFrom}
            onChange={(event) => setEffectiveFrom(event.target.value)}
            style={{ ...fieldStyle, marginTop: 6 }}
            required
          />
        </label>
      </div>

      <div
        style={{
          overflowX: "auto",
          border: "1px solid #e2e8f0",
          borderRadius: 12,
        }}
      >
        <table
          style={{
            width: "100%",
            minWidth: 620,
            borderCollapse: "collapse",
            tableLayout: "fixed",
          }}
        >
          <thead style={{ background: "#f8fafc" }}>
            <tr>
              {["Day", "Working", "Login", "Logout"].map((header) => (
                <th
                  key={header}
                  style={{
                    padding: "10px 12px",
                    textAlign: "left",
                    color: "#475569",
                    fontSize: 11,
                    fontWeight: 900,
                    borderBottom: "1px solid #e2e8f0",
                  }}
                >
                  {header}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {days.map((day, index) => (
              <tr key={day.iso_weekday}>
                <td
                  style={{
                    padding: "9px 12px",
                    borderBottom: "1px solid #f1f5f9",
                    fontSize: 13,
                    fontWeight: 800,
                    color: "#0f172a",
                  }}
                >
                  {day.name}
                </td>
                <td
                  style={{
                    padding: "9px 12px",
                    borderBottom: "1px solid #f1f5f9",
                  }}
                >
                  <input
                    type="checkbox"
                    checked={day.is_working_day}
                    onChange={(event) =>
                      updateDay(index, "is_working_day", event.target.checked)
                    }
                    style={{
                      width: 17,
                      height: 17,
                      appearance: "auto",
                      accentColor: "#2563eb",
                      colorScheme: "light",
                    }}
                  />
                </td>
                <td
                  style={{
                    padding: "7px 10px",
                    borderBottom: "1px solid #f1f5f9",
                  }}
                >
                  <input
                    type="time"
                    value={day.login_time}
                    disabled={!day.is_working_day}
                    onChange={(event) =>
                      updateDay(index, "login_time", event.target.value)
                    }
                    onClick={(event) => event.currentTarget.showPicker?.()}
                    style={{
                      ...fieldStyle,
                      opacity: day.is_working_day ? 1 : 0.45,
                    }}
                  />
                </td>
                <td
                  style={{
                    padding: "7px 10px",
                    borderBottom: "1px solid #f1f5f9",
                  }}
                >
                  <input
                    type="time"
                    value={day.logout_time}
                    disabled={!day.is_working_day}
                    onChange={(event) =>
                      updateDay(index, "logout_time", event.target.value)
                    }
                    onClick={(event) => event.currentTarget.showPicker?.()}
                    style={{
                      ...fieldStyle,
                      opacity: day.is_working_day ? 1 : 0.45,
                    }}
                  />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <label
        style={{
          display: "block",
          marginTop: 14,
          fontSize: 12,
          fontWeight: 800,
          color: "#475569",
        }}
      >
        Reason for schedule change
        <textarea
          value={changeReason}
          onChange={(event) => setChangeReason(event.target.value)}
          placeholder="Optional reason for this schedule change"
          rows={2}
          style={{ ...fieldStyle, marginTop: 6, resize: "vertical" }}
        />
      </label>

      {errorText && (
        <div
          style={{
            marginTop: 12,
            padding: 10,
            borderRadius: 10,
            background: "#fef2f2",
            color: "#b91c1c",
            fontSize: 12,
            fontWeight: 700,
          }}
        >
          {errorText}
        </div>
      )}

      {successText && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 7,
            marginTop: 12,
            padding: 10,
            borderRadius: 10,
            background: "#ecfdf5",
            color: "#166534",
            fontSize: 12,
            fontWeight: 800,
          }}
        >
          <CheckCircle2 size={16} />
          {successText}
        </div>
      )}

      <button
        type="submit"
        disabled={saving}
        style={{
          marginTop: 14,
          padding: "10px 16px",
          border: 0,
          borderRadius: 10,
          background: "#2563eb",
          color: "#ffffff",
          fontWeight: 850,
          cursor: saving ? "wait" : "pointer",
          opacity: saving ? 0.65 : 1,
        }}
      >
        {saving ? "Saving..." : "Save Schedule"}
      </button>
    </form>
  );
}
