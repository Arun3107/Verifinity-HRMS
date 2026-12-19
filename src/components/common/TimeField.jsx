// 12-hour time picker (hour, minute, AM/PM) so times read the same as the rest
// of the app, whatever the computer's clock setting. Value is "HH:MM" (24-hour).

const HOURS = Array.from({ length: 12 }, (_, index) => index + 1);
const MINUTE_STEP = 5;

function pad(value) {
  return String(value).padStart(2, "0");
}

function parse(value) {
  const [h, m] = String(value || "").split(":").map(Number);
  if (!Number.isFinite(h) || !Number.isFinite(m)) return null;
  return { hour12: h % 12 || 12, minute: m, pm: h >= 12 };
}

function toValue({ hour12, minute, pm }) {
  const hour24 = (hour12 % 12) + (pm ? 12 : 0);
  return `${pad(hour24)}:${pad(minute)}`;
}

const boxStyle = {
  display: "flex",
  alignItems: "center",
  gap: 4,
  width: "100%",
  minWidth: 0,
  padding: "4px 4px 4px 8px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  background: "#ffffff",
  boxSizing: "border-box",
};

const selectStyle = {
  appearance: "none",
  WebkitAppearance: "none",
  border: 0,
  background: "transparent",
  color: "#0f172a",
  fontSize: 14,
  fontWeight: 700,
  fontVariantNumeric: "tabular-nums",
  padding: "6px 4px",
  textAlign: "center",
  cursor: "pointer",
  outline: "none",
};

export default function TimeField({ value, onChange, disabled, label = "Time", style }) {
  const parts = parse(value) || { hour12: 9, minute: 0, pm: false };
  const minutes = Array.from({ length: 60 / MINUTE_STEP }, (_, index) => index * MINUTE_STEP);
  // Keep a stored time that isn't on the 5-minute grid selectable.
  if (!minutes.includes(parts.minute)) minutes.push(parts.minute);
  minutes.sort((a, b) => a - b);

  function update(change) {
    onChange(toValue({ ...parts, ...change }));
  }

  return (
    <div
      role="group"
      aria-label={label}
      style={{ ...boxStyle, opacity: disabled ? 0.55 : 1, ...style }}
    >
      <select
        aria-label={`${label} hour`}
        value={parts.hour12}
        disabled={disabled}
        onChange={(event) => update({ hour12: Number(event.target.value) })}
        style={selectStyle}
      >
        {HOURS.map((hour) => (
          <option key={hour} value={hour}>{pad(hour)}</option>
        ))}
      </select>
      <span style={{ color: "#94a3b8", fontWeight: 800 }}>:</span>
      <select
        aria-label={`${label} minute`}
        value={parts.minute}
        disabled={disabled}
        onChange={(event) => update({ minute: Number(event.target.value) })}
        style={selectStyle}
      >
        {minutes.map((minute) => (
          <option key={minute} value={minute}>{pad(minute)}</option>
        ))}
      </select>
      <div
        style={{
          display: "inline-flex",
          marginLeft: "auto",
          padding: 2,
          borderRadius: 8,
          background: "#f1f5f9",
        }}
      >
        {[
          ["AM", false],
          ["PM", true],
        ].map(([text, pm]) => {
          const active = parts.pm === pm;
          return (
            <button
              key={text}
              type="button"
              disabled={disabled}
              aria-pressed={active}
              aria-label={`${label} ${text}`}
              onClick={() => update({ pm })}
              style={{
                padding: "5px 9px",
                border: 0,
                borderRadius: 6,
                background: active ? "#2563eb" : "transparent",
                color: active ? "#ffffff" : "#475569",
                fontSize: 11,
                fontWeight: 850,
                cursor: disabled ? "not-allowed" : "pointer",
              }}
            >
              {text}
            </button>
          );
        })}
      </div>
    </div>
  );
}

// Date plus 12-hour time; value is "YYYY-MM-DDTHH:MM", like a datetime-local input.
export function DateTimeField({ value, onChange, disabled, label = "Date and time", dateStyle }) {
  const [date = "", time = ""] = String(value || "").split("T");

  return (
    <div style={{ display: "grid", gap: 6 }}>
      <input
        type="date"
        aria-label={`${label} date`}
        value={date}
        disabled={disabled}
        required
        onChange={(event) => onChange(`${event.target.value}T${time || "09:00"}`)}
        onClick={(event) => event.currentTarget.showPicker?.()}
        style={dateStyle}
      />
      <TimeField
        label={label}
        value={time.slice(0, 5)}
        disabled={disabled}
        onChange={(nextTime) => onChange(`${date}T${nextTime}`)}
      />
    </div>
  );
}
