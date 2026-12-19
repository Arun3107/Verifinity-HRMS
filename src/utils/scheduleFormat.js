// Plain-text summaries of schedule versions, shared by the schedule editor and history.

export const WEEKDAY_SHORT = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

// "17:30" or "17:30:00" -> "05:30 pm", matching how times show elsewhere.
export function formatClockTime(value) {
  const [hours, minutes] = String(value || "").split(":").map(Number);
  if (!Number.isFinite(hours) || !Number.isFinite(minutes)) return "-";
  const suffix = hours >= 12 ? "pm" : "am";
  return `${String(hours % 12 || 12).padStart(2, "0")}:${String(minutes).padStart(2, "0")} ${suffix}`;
}

// Summarises a schedule version's days, e.g. "Mon–Fri 09:00 am–05:00 pm · Sat, Sun off".
// Consecutive days with the same hours are grouped.
export function describeScheduleDays(days = []) {
  const byWeekday = new Map(days.map((day) => [day.iso_weekday, day]));
  const groups = [];
  const offDays = [];

  for (let weekday = 1; weekday <= 7; weekday += 1) {
    const day = byWeekday.get(weekday);
    if (!day?.is_working_day) {
      offDays.push(WEEKDAY_SHORT[weekday - 1]);
      continue;
    }
    const hoursText = `${formatClockTime(day.login_time)}–${formatClockTime(day.logout_time)}`;
    const last = groups[groups.length - 1];
    if (last && last.hoursText === hoursText && last.to === weekday - 1) {
      last.to = weekday;
    } else {
      groups.push({ from: weekday, to: weekday, hoursText });
    }
  }

  const parts = groups.map(({ from, to, hoursText }) => {
    const span =
      from === to
        ? WEEKDAY_SHORT[from - 1]
        : `${WEEKDAY_SHORT[from - 1]}–${WEEKDAY_SHORT[to - 1]}`;
    return `${span} ${hoursText}`;
  });
  if (offDays.length) parts.push(`${offDays.join(", ")} off`);
  return parts.length ? parts.join(" · ") : "No days set";
}
