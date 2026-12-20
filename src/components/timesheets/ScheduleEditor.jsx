import { useMemo, useState } from "react";
import { CalendarClock, CheckCircle2, Copy, Moon } from "lucide-react";
import SelectField from "../common/SelectField";
import InfoTip from "../common/InfoTip";
import TimeField from "../common/TimeField";
import ConfirmDialog from "../common/ConfirmDialog";
import {
  createEmployeeScheduleVersion,
  formatTimesheetDate,
} from "../../services/timesheetService";
import { describeScheduleDays } from "../../utils/scheduleFormat";

const WEEKDAYS = [
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
  "Sunday",
];

const DEFAULT_LOGIN = "10:00";
const DEFAULT_LOGOUT = "19:00";

// Browsers on some systems report old timezone names; store the current ones.
const TIMEZONE_ALIASES = {
  "Asia/Calcutta": "Asia/Kolkata",
  "Asia/Katmandu": "Asia/Kathmandu",
  "Asia/Saigon": "Asia/Ho_Chi_Minh",
  "Asia/Rangoon": "Asia/Yangon",
};

// Where Verifinity's people work today; shown first in the list.
const COMMON_TIMEZONES = [
  ["Asia/Kolkata", "India"],
  ["Asia/Manila", "Philippines"],
  ["UTC", "UTC"],
];

function normalizeTimezone(timezone) {
  return TIMEZONE_ALIASES[timezone] || timezone;
}

function utcOffsetLabel(timezone) {
  try {
    const part = new Intl.DateTimeFormat("en-US", {
      timeZone: timezone,
      timeZoneName: "shortOffset",
    })
      .formatToParts(new Date())
      .find((item) => item.type === "timeZoneName");
    return part?.value === "GMT" ? "UTC" : part?.value?.replace("GMT", "UTC") || "";
  } catch {
    return "";
  }
}

function minutesOf(time) {
  const [hours, minutes] = (time || "00:00").split(":").map(Number);
  return hours * 60 + minutes;
}

// Hours in a shift; an end at or before the start runs into the next day.
function shiftHours(login, logout) {
  let minutes = minutesOf(logout) - minutesOf(login);
  if (minutes <= 0) minutes += 24 * 60;
  return minutes / 60;
}

function formatHours(value) {
  return Number.isInteger(value) ? `${value} h` : `${value.toFixed(2)} h`;
}

function createDays(workingDayNumbers = [1, 2, 3, 4, 5]) {
  return WEEKDAYS.map((name, index) => ({
    iso_weekday: index + 1,
    name,
    is_working_day: workingDayNumbers.includes(index + 1),
    login_time: DEFAULT_LOGIN,
    logout_time: DEFAULT_LOGOUT,
  }));
}

function createDaysFromSchedule(schedule) {
  // A new schedule starts as Monday to Friday, which is what most people work.
  if (!schedule?.days?.length) return createDays();

  return WEEKDAYS.map((name, index) => {
    const scheduleDay = schedule.days.find(
      (day) => day.iso_weekday === index + 1,
    );

    return {
      iso_weekday: index + 1,
      name,
      is_working_day: Boolean(scheduleDay?.is_working_day),
      login_time: scheduleDay?.login_time?.slice(0, 5) || DEFAULT_LOGIN,
      logout_time: scheduleDay?.logout_time?.slice(0, 5) || DEFAULT_LOGOUT,
    };
  });
}

// Compares what matters for a schedule: timezone and each day's working flag and times.
function scheduleSignature(timezone, days) {
  return JSON.stringify([
    normalizeTimezone(timezone),
    days.map((day) =>
      day.is_working_day
        ? [day.iso_weekday, day.login_time.slice(0, 5), day.logout_time.slice(0, 5)]
        : [day.iso_weekday],
    ),
  ]);
}

// Changes start today by default. If the latest version starts in the future,
// default to its date so saving replaces it rather than stacking another one.
function getNextEffectiveDate(schedule) {
  const today = new Date().toISOString().slice(0, 10);
  if (!schedule?.effective_from || schedule.effective_from < today) {
    return today;
  }
  return schedule.effective_from;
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

const labelStyle = { display: "block", fontSize: 12, fontWeight: 800, color: "#475569" };

const quickButtonStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 5,
  padding: "6px 10px",
  border: "1px solid #cbd5e1",
  borderRadius: 999,
  background: "#ffffff",
  color: "#334155",
  fontSize: 12,
  fontWeight: 800,
  cursor: "pointer",
};

export default function ScheduleEditor({
  employeeId = null,
  employeeName = "",
  initialSchedule = null,
  approveImmediately = false,
  savedNotice = "",
  onSaved,
}) {
  const [workingTimezone, setWorkingTimezone] = useState(() =>
    normalizeTimezone(
      initialSchedule?.working_timezone ||
        Intl.DateTimeFormat().resolvedOptions().timeZone ||
        "Asia/Kolkata",
    ),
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
  const [infoText, setInfoText] = useState("");
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [successText, setSuccessText] = useState(savedNotice);

  const otherTimezones = useMemo(() => {
    const common = new Set(COMMON_TIMEZONES.map(([zone]) => zone));
    const all =
      typeof Intl.supportedValuesOf === "function"
        ? Intl.supportedValuesOf("timeZone")
        : ["Asia/Dubai", "Europe/London", "America/New_York", "America/Los_Angeles"];
    const zones = new Set(all.map(normalizeTimezone));
    // Keep a stored zone that isn't in this browser's list selectable.
    zones.add(workingTimezone);
    return [...zones].filter((zone) => !common.has(zone)).sort();
  }, [workingTimezone]);

  const workingDays = days.filter((day) => day.is_working_day);
  const weeklyHours = workingDays.reduce(
    (total, day) => total + shiftHours(day.login_time, day.logout_time),
    0,
  );
  const firstWorkingDay = workingDays[0];

  function updateDay(index, field, value) {
    setDays((current) =>
      current.map((day, dayIndex) =>
        dayIndex === index ? { ...day, [field]: value } : day,
      ),
    );
  }

  function setWorkingDays(dayNumbers) {
    setDays((current) =>
      current.map((day) => ({
        ...day,
        is_working_day: dayNumbers.includes(day.iso_weekday),
      })),
    );
  }

  function copyFirstDayHours() {
    if (!firstWorkingDay) return;
    setDays((current) =>
      current.map((day) =>
        day.is_working_day
          ? {
              ...day,
              login_time: firstWorkingDay.login_time,
              logout_time: firstWorkingDay.logout_time,
            }
          : day,
      ),
    );
  }

  // Same days, hours and timezone as the version in effect: saving would only add a duplicate.
  const unchanged = Boolean(
    initialSchedule?.days?.length &&
      scheduleSignature(workingTimezone, days) ===
        scheduleSignature(
          initialSchedule.working_timezone,
          createDaysFromSchedule(initialSchedule),
        ),
  );
  const replacesSameDate = initialSchedule?.effective_from === effectiveFrom;

  async function handleSubmit(event) {
    event.preventDefault();
    setErrorText("");
    setInfoText("");
    setSuccessText("");

    if (!effectiveFrom || !workingTimezone) {
      setErrorText("Timezone and effective-from date are required.");
      return;
    }

    if (!workingDays.length) {
      setErrorText("Select at least one working day.");
      return;
    }

    if (workingDays.some((day) => !day.login_time || !day.logout_time)) {
      setErrorText("Every working day needs a start and end time.");
      return;
    }

    if (unchanged) {
      setInfoText(
        `Nothing to save: this is the same as the current schedule (effective ${formatTimesheetDate(initialSchedule.effective_from)}). Change a day, time or timezone first.`,
      );
      return;
    }

    setConfirmOpen(true);
  }

  async function saveSchedule() {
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
      setConfirmOpen(false);
      onSaved?.(result);
    } catch (error) {
      console.error(error);
      setConfirmOpen(false);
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
            {employeeName ? `${employeeName}'s Schedule` : "Work Schedule"}
          </div>
          <div style={{ marginTop: 3, fontSize: 12, color: "#64748b" }}>
            Choose the working days and usual hours. Saving applies them from the
            date below; saving again for the same date replaces that version.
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
        <label style={labelStyle}>
          Working timezone
          <InfoTip text="The timezone your hours are in. Times on your timesheet are shown in this timezone." />
          <SelectField
            value={workingTimezone}
            onChange={(event) => setWorkingTimezone(event.target.value)}
            style={fieldStyle}
            wrapperStyle={{ marginTop: 6 }}
            required
          >
            <optgroup label="Common">
              {COMMON_TIMEZONES.map(([zone, name]) => (
                <option key={zone} value={zone}>
                  {name} · {zone} ({utcOffsetLabel(zone)})
                </option>
              ))}
            </optgroup>
            <optgroup label="All timezones">
              {otherTimezones.map((zone) => (
                <option key={zone} value={zone}>
                  {zone.replaceAll("_", " ")} ({utcOffsetLabel(zone)})
                </option>
              ))}
            </optgroup>
          </SelectField>
        </label>

        <label style={labelStyle}>
          Effective from
          <InfoTip text="The first day this schedule applies. Earlier weeks keep the schedule they had." />
          <input
            type="date"
            value={effectiveFrom}
            onChange={(event) => setEffectiveFrom(event.target.value)}
            onClick={(event) => event.currentTarget.showPicker?.()}
            style={{ ...fieldStyle, marginTop: 6 }}
            required
          />
        </label>
      </div>

      <div
        style={{
          display: "flex",
          flexWrap: "wrap",
          alignItems: "center",
          gap: 8,
          marginBottom: 10,
        }}
      >
        <span style={{ fontSize: 12, fontWeight: 800, color: "#64748b" }}>Quick set:</span>
        <button type="button" style={quickButtonStyle} onClick={() => setWorkingDays([1, 2, 3, 4, 5])}>
          Mon–Fri
        </button>
        <button type="button" style={quickButtonStyle} onClick={() => setWorkingDays([1, 2, 3, 4, 5, 6])}>
          Mon–Sat
        </button>
        <button
          type="button"
          style={{ ...quickButtonStyle, opacity: firstWorkingDay ? 1 : 0.5 }}
          onClick={copyFirstDayHours}
          disabled={!firstWorkingDay}
          title="Give every working day the same hours as the first one"
        >
          <Copy size={13} />
          {firstWorkingDay ? `Use ${firstWorkingDay.name}'s hours for all days` : "Use the same hours for all days"}
        </button>
      </div>

      <div style={{ border: "1px solid #e2e8f0", borderRadius: 12, overflowX: "auto" }}>
        {days.map((day, index) => {
          const hours = shiftHours(day.login_time, day.logout_time);
          const overnight = minutesOf(day.logout_time) <= minutesOf(day.login_time);

          return (
            <div className="schedule-day-row"
              key={day.iso_weekday}
              style={{
                display: "grid",
                gridTemplateColumns: "minmax(100px, 1fr) auto minmax(380px, 3fr)",
                alignItems: "center",
                gap: 12,
                minHeight: 56,
                padding: "8px 12px",
                borderTop: index ? "1px solid #f1f5f9" : 0,
                background: day.is_working_day ? "#ffffff" : "#f8fafc",
              }}
            >
              <div style={{ fontSize: 13, fontWeight: 800, color: day.is_working_day ? "#0f172a" : "#64748b" }}>
                {day.name}
              </div>

              <button
                type="button"
                role="switch"
                aria-checked={day.is_working_day}
                aria-label={`${day.name} is a working day`}
                onClick={() => updateDay(index, "is_working_day", !day.is_working_day)}
                style={{
                  display: "inline-flex",
                  alignItems: "center",
                  gap: 8,
                  padding: "5px 10px 5px 5px",
                  border: `1px solid ${day.is_working_day ? "#bfdbfe" : "#e2e8f0"}`,
                  borderRadius: 999,
                  background: day.is_working_day ? "#eff6ff" : "#ffffff",
                  color: day.is_working_day ? "#1d4ed8" : "#64748b",
                  fontSize: 12,
                  fontWeight: 850,
                  cursor: "pointer",
                  minWidth: 112,
                }}
              >
                <span
                  aria-hidden="true"
                  style={{
                    position: "relative",
                    width: 30,
                    height: 18,
                    borderRadius: 999,
                    background: day.is_working_day ? "#2563eb" : "#cbd5e1",
                    transition: "background 120ms",
                    flexShrink: 0,
                  }}
                >
                  <span
                    style={{
                      position: "absolute",
                      top: 2,
                      left: day.is_working_day ? 14 : 2,
                      width: 14,
                      height: 14,
                      borderRadius: 999,
                      background: "#ffffff",
                      transition: "left 120ms",
                    }}
                  />
                </span>
                {day.is_working_day ? "Working" : "Day off"}
              </button>

              {day.is_working_day ? (
                <div style={{ display: "flex", alignItems: "center", gap: 8, minWidth: 0 }}>
                  <TimeField
                    label={`${day.name} start`}
                    value={day.login_time}
                    onChange={(value) => updateDay(index, "login_time", value)}
                    style={{ flex: 1 }}
                  />
                  <span style={{ color: "#94a3b8", fontSize: 13 }}>to</span>
                  <TimeField
                    label={`${day.name} end`}
                    value={day.logout_time}
                    onChange={(value) => updateDay(index, "logout_time", value)}
                    style={{ flex: 1 }}
                  />
                  <span
                    title={overnight ? "Ends the next day (overnight shift)" : undefined}
                    style={{
                      display: "inline-flex",
                      alignItems: "center",
                      gap: 3,
                      minWidth: 58,
                      justifyContent: "flex-end",
                      color: "#475569",
                      fontSize: 12,
                      fontWeight: 800,
                    }}
                  >
                    {overnight && <Moon size={12} color="#7c3aed" />}
                    {formatHours(hours)}
                  </span>
                </div>
              ) : (
                <div style={{ color: "#94a3b8", fontSize: 12, fontWeight: 700 }}>
                  Not working
                </div>
              )}
            </div>
          );
        })}
      </div>

      <div
        style={{
          marginTop: 10,
          fontSize: 12,
          fontWeight: 800,
          color: workingDays.length ? "#334155" : "#b91c1c",
        }}
      >
        {workingDays.length
          ? `${workingDays.length} working day${workingDays.length === 1 ? "" : "s"} · ${formatHours(weeklyHours)} a week`
          : "No working days selected yet."}
        {days.some(
          (day) => day.is_working_day && minutesOf(day.logout_time) <= minutesOf(day.login_time),
        ) && (
          <span style={{ marginLeft: 8, color: "#6d28d9", fontWeight: 700 }}>
            An end time earlier than the start means the shift ends the next day.
          </span>
        )}
      </div>

      <label style={{ ...labelStyle, marginTop: 14 }}>
        Reason for change (optional)
        <textarea
          value={changeReason}
          onChange={(event) => setChangeReason(event.target.value)}
          placeholder="For example: moved to the evening shift"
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

      {infoText && (
        <div
          role="status"
          style={{
            marginTop: 12,
            padding: 10,
            borderRadius: 10,
            background: "#eff6ff",
            color: "#1d4ed8",
            fontSize: 12,
            fontWeight: 700,
          }}
        >
          {infoText}
        </div>
      )}

      {confirmOpen && (
        <ConfirmDialog
          title="Save this schedule?"
          confirmLabel="Save Schedule"
          busy={saving}
          onConfirm={saveSchedule}
          onCancel={() => setConfirmOpen(false)}
        >
          <div>
            From <strong>{formatTimesheetDate(effectiveFrom)}</strong>
            {employeeName ? `, ${employeeName}'s` : ", your"} schedule will be:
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
            {describeScheduleDays(days)}
            <div style={{ marginTop: 4, fontSize: 12, fontWeight: 600, color: "#64748b" }}>
              {workingDays.length} working day{workingDays.length === 1 ? "" : "s"} ·{" "}
              {formatHours(weeklyHours)} a week · {workingTimezone}
            </div>
          </div>
          {replacesSameDate && (
            <div style={{ color: "#92400e" }}>
              This replaces the version saved for that date. The old one stays in the history.
            </div>
          )}
          <div style={{ marginTop: 6, color: "#64748b", fontSize: 12 }}>
            Days with hours already entered keep those hours; upcoming days follow the new schedule.
          </div>
        </ConfirmDialog>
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
