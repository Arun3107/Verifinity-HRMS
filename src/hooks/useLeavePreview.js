import { useEffect, useState } from "react";
import { previewLeaveRequest } from "../services/leaveService";

// Asks the server how a new paid-leave request would be booked: paid days and, past the
// negative-balance limit, Leave Without Pay days. Returns null until there is something to show.
// Pass enabled=false (for example while editing, or for a type that doesn't use the balance) to skip.
export function useLeavePreview({
  enabled,
  employeeId = null,
  leaveTypeId,
  startDate,
  endDate,
  isHalfDay = false,
  halfDayDate = null,
}) {
  const [preview, setPreview] = useState(null);

  const key =
    enabled && leaveTypeId && startDate && endDate && endDate >= startDate
      ? [employeeId || "", leaveTypeId, startDate, endDate, isHalfDay, halfDayDate || ""].join("|")
      : "";

  useEffect(() => {
    if (!key) return undefined;
    let active = true;
    const [employee, type, start, end, half, halfDate] = key.split("|");
    const timer = setTimeout(() => {
      previewLeaveRequest({
        employee_id: employee || null,
        leave_type_id: type,
        start_date: start,
        end_date: end,
        is_half_day: half === "true",
        half_day_date: half === "true" ? halfDate || start : null,
      })
        .then((result) => {
          if (active) setPreview({ key, result });
        })
        .catch(() => {
          if (active) setPreview(null);
        });
    }, 300);
    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [key]);

  // Only show a result for the inputs currently on screen.
  return key && preview?.key === key ? preview.result : null;
}
