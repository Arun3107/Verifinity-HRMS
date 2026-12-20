import { useEffect, useMemo, useState } from "react";
import { CalendarRange, ChevronLeft, ChevronRight } from "lucide-react";
import SelectField from "../../components/common/SelectField";
import {
  LeavePage,
  LeaveSection,
  LoadingText,
} from "../../components/leave/LeaveManagementUI";
import { getHolidayCalendar, getLeaveCalendar } from "../../services/leaveService";
import PageMessage from "../../components/common/PageMessage";

function dateKey(date) {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

function monthStart(date) {
  return new Date(date.getFullYear(), date.getMonth(), 1);
}

const PENDING_STATUSES = ["pending_manager", "pending_hr"];

// Month grid of who is on leave. Admin/HR see everyone; managers see their team. Shows the
// leave type only (no reasons or files).
export default function LeaveCalendarPage() {
  const [month, setMonth] = useState(() => monthStart(new Date()));
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");
  const [clientFilter, setClientFilter] = useState("");
  const [siteFilter, setSiteFilter] = useState("");
  const [showPending, setShowPending] = useState(true);
  // Holidays, keyed by client site ("" = company-wide), to leave them blank like weekends.
  const [holidaysBySite, setHolidaysBySite] = useState(new Map());

  useEffect(() => {
    let active = true;
    getHolidayCalendar()
      .then((data) => {
        if (!active) return;
        const map = new Map();
        data.forEach((holiday) => {
          const site = holiday.client_site_id || "";
          if (!map.has(site)) map.set(site, new Set());
          map.get(site).add(holiday.holiday_date);
        });
        setHolidaysBySite(map);
      })
      // Without holidays the calendar still works; holidays just show as leave.
      .catch((error) => console.error(error));
    return () => {
      active = false;
    };
  }, []);

  const days = useMemo(() => {
    const result = [];
    const date = new Date(month);
    while (date.getMonth() === month.getMonth()) {
      result.push(new Date(date));
      date.setDate(date.getDate() + 1);
    }
    return result;
  }, [month]);

  useEffect(() => {
    let active = true;
    const end = new Date(month.getFullYear(), month.getMonth() + 1, 0);
    getLeaveCalendar({ startDate: dateKey(month), endDate: dateKey(end) })
      .then((data) => {
        if (!active) return;
        setRows(data);
        setErrorText("");
      })
      .catch((error) => {
        console.error(error);
        if (active) setErrorText(error.message || "Unable to load the leave calendar.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [month]);

  // Filter options come from the leave shown this month.
  const clients = useMemo(() => {
    const map = new Map();
    rows.forEach((row) => row.client_id && map.set(row.client_id, row.client_name));
    return [...map.entries()].sort((a, b) => a[1].localeCompare(b[1]));
  }, [rows]);

  const sites = useMemo(() => {
    const map = new Map();
    rows
      .filter((row) => !clientFilter || row.client_id === clientFilter)
      .forEach((row) => row.client_site_id && map.set(row.client_site_id, row.client_site_name));
    return [...map.entries()].sort((a, b) => a[1].localeCompare(b[1]));
  }, [rows, clientFilter]);

  const visibleRows = rows.filter(
    (row) =>
      (!clientFilter || row.client_id === clientFilter) &&
      (!siteFilter || row.client_site_id === siteFilter) &&
      (showPending || !PENDING_STATUSES.includes(row.status)),
  );

  // One line per employee, with their leave by day.
  const people = useMemo(() => {
    const map = new Map();
    visibleRows.forEach((row) => {
      const person = map.get(row.employee_id) || {
        id: row.employee_id,
        name: row.employee_name,
        code: row.employee_code,
        site: row.client_site_name
          ? `${row.client_name} – ${row.client_site_name}`
          : "No client",
        byDay: {},
      };
      // Same holidays the leave day count uses: the employee's site calendar,
      // or the company-wide one when they have no site.
      const holidays = holidaysBySite.get(row.client_site_id || "");
      days.forEach((day) => {
        const key = dateKey(day);
        // Weekends and holidays inside a leave range are not leave days, so leave them blank.
        const weekend = day.getDay() === 0 || day.getDay() === 6;
        const holiday = holidays?.has(key);
        if (!weekend && !holiday && key >= row.start_date && key <= row.end_date) {
          person.byDay[key] = {
            type: row.leave_type_name,
            isPaid: row.leave_type_is_paid,
            pending: PENDING_STATUSES.includes(row.status),
            half: row.is_half_day && (row.half_day_date || row.start_date) === key,
          };
        }
      });
      map.set(row.employee_id, person);
    });
    return [...map.values()].sort((a, b) => a.name.localeCompare(b.name));
  }, [visibleRows, days, holidaysBySite]);

  const todayKey = dateKey(new Date());
  const outToday = people.filter((person) => person.byDay[todayKey] && !person.byDay[todayKey].pending);

  function changeMonth(offset) {
    setLoading(true);
    setMonth((current) => new Date(current.getFullYear(), current.getMonth() + offset, 1));
  }

  return (
    <LeavePage
      icon={CalendarRange}
      title="Leave Calendar"
      description="Who is on leave each day. Admin/HR see everyone; managers see their team."
    >
      <LeaveSection
        icon={CalendarRange}
        title={month.toLocaleDateString("en-GB", { month: "long", year: "numeric" })}
        description={
          month.getMonth() === new Date().getMonth() && month.getFullYear() === new Date().getFullYear()
            ? `${outToday.length} ${outToday.length === 1 ? "person is" : "people are"} on approved leave today.`
            : "Approved and pending leave for the month."
        }
        action={
          <div style={{ display: "flex", gap: 6 }}>
            <button type="button" onClick={() => changeMonth(-1)} style={navButtonStyle}>
              <ChevronLeft size={16} /> Previous
            </button>
            <button
              type="button"
              onClick={() => {
                setLoading(true);
                setMonth(monthStart(new Date()));
              }}
              style={navButtonStyle}
            >
              This month
            </button>
            <button type="button" onClick={() => changeMonth(1)} style={navButtonStyle}>
              Next <ChevronRight size={16} />
            </button>
          </div>
        }
      >
        <div
          style={{
            display: "flex",
            flexWrap: "wrap",
            gap: 12,
            alignItems: "end",
            marginBottom: 14,
          }}
        >
          <label style={filterLabelStyle}>
            Client
            <SelectField
              value={clientFilter}
              onChange={(event) => {
                setClientFilter(event.target.value);
                setSiteFilter("");
              }}
              style={selectStyle}
            >
              <option value="">All clients</option>
              {clients.map(([id, name]) => (
                <option key={id} value={id}>
                  {name}
                </option>
              ))}
            </SelectField>
          </label>
          <label style={filterLabelStyle}>
            Site
            <SelectField
              value={siteFilter}
              onChange={(event) => setSiteFilter(event.target.value)}
              style={selectStyle}
            >
              <option value="">All sites</option>
              {sites.map(([id, name]) => (
                <option key={id} value={id}>
                  {name}
                </option>
              ))}
            </SelectField>
          </label>
          <label style={{ ...filterLabelStyle, flexDirection: "row", alignItems: "center", gap: 8 }}>
            <input
              type="checkbox"
              checked={showPending}
              onChange={(event) => setShowPending(event.target.checked)}
            />
            Show pending requests
          </label>
        </div>

        <PageMessage tone="error" onClose={() => setErrorText("")}>{errorText}</PageMessage>

        {loading ? (
          <LoadingText />
        ) : people.length === 0 ? (
          <div style={{ padding: 18, color: "#64748b", fontSize: 13 }}>
            Nobody is on leave this month{clientFilter || siteFilter ? " for this filter" : ""}.
          </div>
        ) : (
          <div style={{ overflowX: "auto", border: "1px solid #e2e8f0", borderRadius: 12 }}>
            <table style={{ borderCollapse: "collapse", fontSize: 11, minWidth: "100%" }}>
              <thead>
                <tr>
                  <th className="calendar-name" style={{ ...headCellStyle, textAlign: "left", minWidth: 180, position: "sticky", left: 0, zIndex: 1 }}>
                    Employee
                  </th>
                  {days.map((day) => {
                    const weekend = day.getDay() === 0 || day.getDay() === 6;
                    const isToday = dateKey(day) === todayKey;
                    return (
                      <th
                        key={dateKey(day)}
                        style={{
                          ...headCellStyle,
                          background: isToday ? "#dbeafe" : weekend ? "#f1f5f9" : "#f8fafc",
                          color: weekend ? "#94a3b8" : "#475569",
                        }}
                      >
                        <div>{day.toLocaleDateString("en-GB", { weekday: "narrow" })}</div>
                        <div>{day.getDate()}</div>
                      </th>
                    );
                  })}
                </tr>
              </thead>
              <tbody>
                {people.map((person) => (
                  <tr key={person.id}>
                    <td className="calendar-name"
                      style={{
                        padding: "7px 10px",
                        borderTop: "1px solid #e2e8f0",
                        background: "#ffffff",
                        position: "sticky",
                        left: 0,
                      }}
                    >
                      <div style={{ fontWeight: 800, color: "#0f172a", fontSize: 12 }}>{person.name}</div>
                      <div style={{ color: "#64748b" }}>
                        {person.code || "-"} · {person.site}
                      </div>
                    </td>
                    {days.map((day) => {
                      const key = dateKey(day);
                      const leave = person.byDay[key];
                      const weekend = day.getDay() === 0 || day.getDay() === 6;
                      const color = leave?.isPaid === false ? "#f97316" : "#6366f1";
                      return (
                        <td
                          key={key}
                          title={
                            leave
                              ? `${person.name}: ${leave.type}${leave.half ? " (half day)" : ""}${leave.pending ? " – pending approval" : ""}`
                              : ""
                          }
                          style={{
                            width: 26,
                            height: 34,
                            borderTop: "1px solid #e2e8f0",
                            borderLeft: "1px solid #f1f5f9",
                            background: weekend ? "#f8fafc" : "#ffffff",
                            padding: 3,
                          }}
                        >
                          {leave && (
                            <div
                              style={{
                                height: leave.half ? "50%" : "100%",
                                marginTop: leave.half ? "50%" : 0,
                                minHeight: 10,
                                borderRadius: 4,
                                background: leave.pending
                                  ? `repeating-linear-gradient(45deg, ${color}33, ${color}33 3px, #ffffff 3px, #ffffff 6px)`
                                  : color,
                                border: leave.pending ? `1px dashed ${color}` : "none",
                              }}
                            />
                          )}
                        </td>
                      );
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        <div style={{ display: "flex", flexWrap: "wrap", gap: 16, marginTop: 12, color: "#475569", fontSize: 12 }}>
          <Legend color="#6366f1">Paid leave</Legend>
          <Legend color="#f97316">Leave without pay</Legend>
          <Legend color="#6366f1" pending>
            Pending approval
          </Legend>
          <span>Short bar = half day · Hover a day for details</span>
        </div>
      </LeaveSection>
    </LeavePage>
  );
}

function Legend({ color, pending, children }) {
  return (
    <span style={{ display: "inline-flex", alignItems: "center", gap: 6 }}>
      <span
        style={{
          width: 14,
          height: 14,
          borderRadius: 4,
          background: pending
            ? `repeating-linear-gradient(45deg, ${color}33, ${color}33 3px, #ffffff 3px, #ffffff 6px)`
            : color,
          border: pending ? `1px dashed ${color}` : "none",
        }}
      />
      {children}
    </span>
  );
}

const navButtonStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 4,
  padding: "7px 11px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  background: "#ffffff",
  color: "#334155",
  fontSize: 12,
  fontWeight: 800,
  cursor: "pointer",
};

const filterLabelStyle = {
  display: "flex",
  flexDirection: "column",
  gap: 6,
  minWidth: 200,
  fontSize: 12,
  fontWeight: 800,
  color: "#475569",
};

const selectStyle = {
  padding: "9px 11px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  background: "#ffffff",
  color: "#0f172a",
  fontSize: 13,
};

const headCellStyle = {
  padding: "6px 2px",
  borderBottom: "1px solid #e2e8f0",
  background: "#f8fafc",
  color: "#475569",
  fontWeight: 800,
  textAlign: "center",
  minWidth: 26,
};
