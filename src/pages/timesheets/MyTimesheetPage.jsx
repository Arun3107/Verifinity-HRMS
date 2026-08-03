import { useCallback, useEffect, useMemo, useState } from "react";
import {
  AlertCircle,
  CalendarClock,
  ChevronLeft,
  ChevronRight,
  Clock3,
  Edit3,
  RefreshCcw,
  Settings2,
} from "lucide-react";
import ScheduleEditor from "../../components/timesheets/ScheduleEditor";
import TimesheetEntryEditModal from "../../components/timesheets/TimesheetEntryEditModal";
import {
  formatTimeInTimezone,
  formatTimesheetDate,
  getEmployeeSchedules,
  getTimesheetWeek,
  getWeekEndKey,
  getWeekStartKey,
  shiftWeekKey,
} from "../../services/timesheetService";

const DAY_STATUS_LABELS = {
  worked: "Worked",
  modified: "Modified",
  worked_non_scheduled: "Worked — Non-scheduled",
  weekly_off: "Weekly Off",
  approved_leave: "Approved Leave",
  loss_of_pay: "Loss of Pay",
  company_holiday: "Company Holiday",
  not_joined: "Not Joined",
  after_last_working_date: "After Last Working Date",
  missing_entry: "Missing Entry",
  upcoming: "Upcoming",
};

const WEEK_STATUS_LABELS = {
  draft: "Draft",
  submitted: "Submitted",
  returned: "Returned",
  approved: "Approved",
  locked: "Locked",
};

function getStatusTone(status) {
  if (["approved", "worked"].includes(status)) {
    return { background: "#dcfce7", color: "#166534" };
  }
  if (["returned", "modified", "worked_non_scheduled"].includes(status)) {
    return { background: "#ffedd5", color: "#9a3412" };
  }
  if (["missing_entry", "loss_of_pay"].includes(status)) {
    return { background: "#fee2e2", color: "#991b1b" };
  }
  if (["submitted", "approved_leave", "company_holiday"].includes(status)) {
    return { background: "#dbeafe", color: "#1d4ed8" };
  }
  return { background: "#f1f5f9", color: "#475569" };
}

function StatusBadge({ status, label }) {
  const tone = getStatusTone(status);

  return (
    <span
      style={{
        display: "inline-flex",
        alignItems: "center",
        padding: "5px 8px",
        borderRadius: 999,
        background: tone.background,
        color: tone.color,
        fontSize: 10,
        lineHeight: 1.2,
        fontWeight: 900,
        whiteSpace: "nowrap",
      }}
    >
      {label || DAY_STATUS_LABELS[status] || status}
    </span>
  );
}

function getDateKeyInTimezone(timezone) {
  return new Intl.DateTimeFormat("en-CA", {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    timeZone: timezone || "UTC",
  }).format(new Date());
}

function SummaryCard({ icon: Icon, label, value, tone, background }) {
  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 11,
        padding: 14,
        borderRadius: 15,
        border: "1px solid #e2e8f0",
        background: "#ffffff",
      }}
    >
      <div
        style={{
          width: 40,
          height: 40,
          display: "grid",
          placeItems: "center",
          borderRadius: 12,
          color: tone,
          background,
        }}
      >
        <Icon size={19} />
      </div>
      <div>
        <div style={{ fontSize: 21, fontWeight: 900, color: "#0f172a" }}>
          {value}
        </div>
        <div
          style={{
            marginTop: 3,
            color: "#64748b",
            fontSize: 11,
            fontWeight: 800,
          }}
        >
          {label}
        </div>
      </div>
    </div>
  );
}

export default function MyTimesheetPage() {
  const [activeTab, setActiveTab] = useState("timesheet");
  const [weekStart, setWeekStart] = useState(getWeekStartKey);
  const [week, setWeek] = useState(null);
  const [schedules, setSchedules] = useState([]);
  const [editingEntry, setEditingEntry] = useState(null);
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");

  const loadWeek = useCallback(async () => {
    setLoading(true);
    setErrorText("");

    try {
      const [weekData, scheduleData] = await Promise.all([
        getTimesheetWeek(weekStart),
        getEmployeeSchedules(),
      ]);
      setWeek(weekData);
      setSchedules(scheduleData);
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to load the timesheet.");
    } finally {
      setLoading(false);
    }
  }, [weekStart]);

  useEffect(() => {
    let active = true;

    Promise.all([getTimesheetWeek(weekStart), getEmployeeSchedules()])
      .then(([weekData, scheduleData]) => {
        if (!active) return;
        setWeek(weekData);
        setSchedules(scheduleData);
      })
      .catch((error) => {
        console.error(error);
        if (active) {
          setErrorText(error.message || "Unable to load the timesheet.");
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [weekStart]);

  const totals = useMemo(() => {
    const entries = week?.entries || [];
    return {
      hours: entries.reduce(
        (sum, entry) => sum + Number(entry.hours_worked || 0),
        0,
      ),
      missing: entries.filter((entry) => {
        if (
          entry.leave_request_id ||
          ["upcoming", "approved_leave", "loss_of_pay"].includes(
            entry.day_status,
          )
        ) {
          return false;
        }

        return (
          entry.day_status === "missing_entry" ||
          (entry.scheduled_login_at &&
            !entry.is_full_day_leave &&
            entry.day_status !== "company_holiday" &&
            (!entry.actual_login_at || !entry.actual_logout_at))
        );
      }).length,
      modified: entries.filter((entry) => entry.manually_modified).length,
      leave: entries.filter((entry) => entry.leave_request_id).length,
    };
  }, [week]);

  const isEditable = week?.status !== "locked";

  return (
    <div
      style={{
        width: "100%",
        minWidth: 0,
        paddingBottom: 32,
        boxSizing: "border-box",
      }}
    >
      <section
        style={{
          position: "relative",
          overflow: "hidden",
          padding: 28,
          marginBottom: 22,
          borderRadius: 28,
          color: "#ffffff",
          background:
            "radial-gradient(circle at top left, rgba(37, 99, 235, 0.20), transparent 30%), linear-gradient(135deg, #0f172a 0%, #172554 48%, #0f172a 100%)",
          boxShadow: "0 24px 60px rgba(15, 23, 42, 0.20)",
        }}
      >
        <div
          style={{
            position: "absolute",
            right: -80,
            top: -80,
            width: 260,
            height: 260,
            borderRadius: 999,
            background: "rgba(14, 165, 233, 0.18)",
            filter: "blur(2px)",
          }}
        />

        <div
          style={{
            position: "relative",
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: 22,
            flexWrap: "wrap",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
            <div
              style={{
                width: 74,
                height: 74,
                borderRadius: 24,
                background: "linear-gradient(135deg, #2563eb, #06b6d4)",
                display: "grid",
                placeItems: "center",
                boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.24)",
                flexShrink: 0,
              }}
            >
              <Clock3 size={30} />
            </div>

            <div>
              <h1
                style={{
                  margin: 0,
                  color: "#ffffff",
                  fontSize: 32,
                  lineHeight: 1.08,
                  fontWeight: 900,
                  letterSpacing: "-0.04em",
                }}
              >
                My Timesheet
              </h1>
              <p
                style={{
                  margin: "10px 0 0",
                  color: "#cbd5e1",
                  fontSize: 15,
                }}
              >
                {activeTab === "timesheet"
                  ? "Review generated entries and correct exceptions only."
                  : "Update working days and shift times with an effective date."}
              </p>
            </div>
          </div>

          <div
            style={{
              display: "flex",
              alignItems: "stretch",
              justifyContent: "flex-end",
              gap: 10,
              flex: "1 1 360px",
              flexWrap: "wrap",
            }}
          >
            {activeTab === "timesheet" && (
              <div
                style={{
                  minWidth: 230,
                  padding: "11px 13px",
                  border: "1px solid rgba(255,255,255,0.14)",
                  borderRadius: 13,
                  background: "rgba(255,255,255,0.08)",
                }}
              >
                <div
                  style={{ color: "#93c5fd", fontSize: 10, fontWeight: 850 }}
                >
                  SELECTED WEEK
                </div>
                <div style={{ marginTop: 4, fontSize: 12, fontWeight: 800 }}>
                  {formatTimesheetDate(weekStart)} –{" "}
                  {formatTimesheetDate(getWeekEndKey(weekStart))}
                </div>
              </div>
            )}

            <button
              type="button"
              onClick={loadWeek}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 7,
                padding: "11px 14px",
                border: "1px solid rgba(255,255,255,0.20)",
                borderRadius: 13,
                background: "rgba(255,255,255,0.10)",
                color: "#ffffff",
                fontWeight: 850,
                cursor: "pointer",
              }}
            >
              <RefreshCcw size={17} />
              Refresh
            </button>
          </div>
        </div>
      </section>

      <div
        style={{
          display: "flex",
          gap: 8,
          width: "fit-content",
          marginTop: 0,
          padding: 6,
          borderRadius: 12,
          background: "#e2e8f0",
        }}
      >
        {[
          ["timesheet", "Weekly Timesheet", Clock3],
          ["schedule", "My Schedule", Settings2],
        ].map(([id, label, Icon]) => (
          <button
            key={id}
            type="button"
            onClick={() => setActiveTab(id)}
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 6,
              padding: "8px 12px",
              border: 0,
              borderRadius: 8,
              background: activeTab === id ? "#ffffff" : "transparent",
              color: activeTab === id ? "#0f172a" : "#64748b",
              fontSize: 12,
              fontWeight: 850,
              cursor: "pointer",
              boxShadow:
                activeTab === id ? "0 2px 8px rgba(15,23,42,0.08)" : "none",
            }}
          >
            <Icon size={15} />
            {label}
          </button>
        ))}
      </div>

      {activeTab === "timesheet" && (
        <>
      <div
        style={{
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
          marginTop: 17,
          padding: 12,
          border: "1px solid #e2e8f0",
          borderRadius: 14,
          background: "#ffffff",
        }}
      >
        <button
          type="button"
          onClick={() => {
            setLoading(true);
            setWeekStart(shiftWeekKey(weekStart, -1));
          }}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            border: 0,
            background: "transparent",
            color: "#334155",
            fontWeight: 850,
            cursor: "pointer",
          }}
        >
          <ChevronLeft size={18} />
          Previous
        </button>
        <div style={{ textAlign: "center" }}>
          <div style={{ fontSize: 13, fontWeight: 900, color: "#0f172a" }}>
            {formatTimesheetDate(weekStart)} –{" "}
            {formatTimesheetDate(getWeekEndKey(weekStart))}
          </div>
          <div style={{ marginTop: 4 }}>
            <StatusBadge
              status={week?.status || "draft"}
              label={WEEK_STATUS_LABELS[week?.status] || "Draft"}
            />
          </div>
        </div>
        <button
          type="button"
          onClick={() => {
            setLoading(true);
            setWeekStart(shiftWeekKey(weekStart, 1));
          }}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            border: 0,
            background: "transparent",
            color: "#334155",
            fontWeight: 850,
            cursor: "pointer",
          }}
        >
          Next
          <ChevronRight size={18} />
        </button>
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(180px, 1fr))",
          gap: 12,
          marginTop: 14,
        }}
      >
        <SummaryCard
          icon={Clock3}
          label="Weekly Hours"
          value={totals.hours.toFixed(2)}
          tone="#2563eb"
          background="#eff6ff"
        />
        <SummaryCard
          icon={AlertCircle}
          label="Missing Entries"
          value={totals.missing}
          tone="#dc2626"
          background="#fef2f2"
        />
        <SummaryCard
          icon={Edit3}
          label="Modified Entries"
          value={totals.modified}
          tone="#ea580c"
          background="#fff7ed"
        />
        <SummaryCard
          icon={CalendarClock}
          label="Leave Days"
          value={totals.leave}
          tone="#0891b2"
          background="#ecfeff"
        />
      </div>

      {errorText && (
        <div
          style={{
            marginTop: 12,
            padding: 12,
            borderRadius: 12,
            background: "#fef2f2",
            color: "#b91c1c",
            fontSize: 12,
            fontWeight: 750,
          }}
        >
          {errorText}
        </div>
      )}

      <section
        style={{
          marginTop: 15,
          border: "1px solid #e2e8f0",
          borderRadius: 18,
          background: "#ffffff",
          overflow: "hidden",
        }}
      >
        <div
          style={{
            padding: "15px 17px",
            borderBottom: "1px solid #e2e8f0",
          }}
        >
          <div style={{ fontSize: 16, fontWeight: 900, color: "#0f172a" }}>
            Weekly Entries
          </div>
          <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
            Times are displayed in each entry’s working timezone.
          </div>
        </div>

        <div style={{ overflowX: "auto" }}>
          <table
            style={{
              width: "100%",
              minWidth: 950,
              borderCollapse: "collapse",
              tableLayout: "fixed",
            }}
          >
            <thead style={{ background: "#f8fafc" }}>
              <tr>
                {[
                  ["Date", 120],
                  ["Day", 95],
                  ["Login", 115],
                  ["Logout", 115],
                  ["Hours", 75],
                  ["Status", 150],
                  ["Remarks / Reason", 260],
                  ["Action", 90],
                ].map(([header, width]) => (
                  <th
                    key={header}
                    style={{
                      width,
                      padding: "11px 10px",
                      textAlign: "left",
                      borderBottom: "1px solid #e2e8f0",
                      color: "#475569",
                      fontSize: 10,
                      fontWeight: 900,
                      textTransform: "uppercase",
                      letterSpacing: 0.5,
                    }}
                  >
                    {header}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <tr>
                  <td
                    colSpan={8}
                    style={{ padding: 28, textAlign: "center", color: "#64748b" }}
                  >
                    Loading timesheet...
                  </td>
                </tr>
              ) : (
                (week?.entries || []).map((entry) => {
                  const canEditDate =
                    entry.work_date <=
                    getDateKeyInTimezone(entry.working_timezone);
                  const canEdit =
                    isEditable &&
                    canEditDate &&
                    !entry.is_full_day_leave &&
                    entry.day_status !== "company_holiday" &&
                    entry.day_status !== "not_joined" &&
                    entry.day_status !== "after_last_working_date";

                  return (
                    <tr
                      key={entry.id}
                      style={{
                        background: entry.manually_modified
                          ? "#fff7ed"
                          : "#ffffff",
                      }}
                    >
                      <td style={tableCellStyle}>
                        {formatTimesheetDate(entry.work_date)}
                      </td>
                      <td style={tableCellStyle}>
                        {new Intl.DateTimeFormat("en-IN", {
                          weekday: "short",
                        }).format(new Date(`${entry.work_date}T00:00:00`))}
                      </td>
                      <td style={tableCellStyle}>
                        {formatTimeInTimezone(
                          entry.actual_login_at,
                          entry.working_timezone,
                        )}
                      </td>
                      <td style={tableCellStyle}>
                        {formatTimeInTimezone(
                          entry.actual_logout_at,
                          entry.working_timezone,
                        )}
                      </td>
                      <td
                        style={{
                          ...tableCellStyle,
                          fontWeight: 900,
                          color: "#0f172a",
                        }}
                      >
                        {Number(entry.hours_worked || 0).toFixed(2)}
                      </td>
                      <td style={tableCellStyle}>
                        <StatusBadge
                          status={entry.day_status}
                          label={
                            entry.leave_type?.name ||
                            entry.holiday?.name ||
                            DAY_STATUS_LABELS[entry.day_status]
                          }
                        />
                      </td>
                      <td style={tableCellStyle}>
                        <div
                          title={entry.employee_remarks || ""}
                          style={{
                            overflow: "hidden",
                            textOverflow: "ellipsis",
                            whiteSpace: "nowrap",
                            fontSize: 12,
                          }}
                        >
                          {entry.employee_remarks || "-"}
                        </div>
                        {entry.edit_reason && (
                          <div
                            title={entry.edit_reason}
                            style={{
                              marginTop: 3,
                              overflow: "hidden",
                              textOverflow: "ellipsis",
                              whiteSpace: "nowrap",
                              color: "#9a3412",
                              fontSize: 10,
                              fontWeight: 750,
                            }}
                          >
                            Reason: {entry.edit_reason}
                          </div>
                        )}
                      </td>
                      <td style={tableCellStyle}>
                        <button
                          type="button"
                          disabled={!canEdit}
                          onClick={() => setEditingEntry(entry)}
                          title={
                            canEdit
                              ? "Edit this entry"
                              : "This entry cannot be edited"
                          }
                          style={{
                            display: "inline-flex",
                            alignItems: "center",
                            gap: 5,
                            padding: "7px 9px",
                            border: "1px solid #cbd5e1",
                            borderRadius: 8,
                            background: "#ffffff",
                            color: "#2563eb",
                            fontSize: 11,
                            fontWeight: 850,
                            cursor: canEdit ? "pointer" : "not-allowed",
                            opacity: canEdit ? 1 : 0.4,
                          }}
                        >
                          <Edit3 size={14} />
                          Edit
                        </button>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>

        <div
          style={{
            display: "flex",
            justifyContent: "flex-end",
            alignItems: "center",
            gap: 12,
            padding: 15,
            borderTop: "1px solid #e2e8f0",
            background: "#f8fafc",
          }}
        >
          <div style={{ fontSize: 12, color: "#64748b", fontWeight: 750 }}>
            {totals.missing > 0
              ? `${totals.missing} entry(s) need attention`
              : "Timesheet is up to date"}
          </div>
        </div>
      </section>
        </>
      )}

      {activeTab === "schedule" && (
        <section
          style={{
            marginTop: 15,
            padding: 18,
            border: "1px solid #e2e8f0",
            borderRadius: 18,
            background: "#ffffff",
          }}
        >
          <ScheduleEditor
            key={schedules[0]?.id || "new-schedule"}
            initialSchedule={schedules[0] || null}
            onSaved={loadWeek}
          />

          <div
            style={{
              marginTop: 20,
              paddingTop: 16,
              borderTop: "1px solid #e2e8f0",
            }}
          >
            <div style={{ fontSize: 15, fontWeight: 900, color: "#0f172a" }}>
              Schedule History
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              Previous versions remain available for historical timesheets.
            </div>

            <div style={{ display: "grid", gap: 9, marginTop: 12 }}>
              {schedules.length === 0 ? (
                <div
                  style={{
                    padding: 20,
                    borderRadius: 12,
                    background: "#f8fafc",
                    color: "#64748b",
                    fontSize: 12,
                    textAlign: "center",
                  }}
                >
                  No schedule versions found.
                </div>
              ) : (
                schedules.map((schedule) => (
                  <div
                    key={schedule.id}
                    style={{
                      display: "flex",
                      justifyContent: "space-between",
                      alignItems: "center",
                      gap: 12,
                      padding: 12,
                      border: "1px solid #e2e8f0",
                      borderRadius: 12,
                      background: "#f8fafc",
                    }}
                  >
                    <div>
                      <div
                        style={{
                          color: "#0f172a",
                          fontSize: 12,
                          fontWeight: 900,
                        }}
                      >
                        Effective {formatTimesheetDate(schedule.effective_from)}
                        {schedule.effective_to
                          ? ` to ${formatTimesheetDate(schedule.effective_to)}`
                          : " onwards"}
                      </div>
                      <div
                        style={{
                          marginTop: 4,
                          color: "#64748b",
                          fontSize: 11,
                        }}
                      >
                        {schedule.working_timezone}
                        {schedule.change_reason
                          ? ` · ${schedule.change_reason}`
                          : ""}
                      </div>
                    </div>
                    <StatusBadge
                      status={schedule.status}
                      label={
                        schedule.status === "approved"
                          ? "Saved Version"
                          : schedule.status.replaceAll("_", " ")
                      }
                    />
                  </div>
                ))
              )}
            </div>
          </div>
        </section>
      )}

      {editingEntry && (
        <TimesheetEntryEditModal
          entry={editingEntry}
          onClose={() => setEditingEntry(null)}
          onSaved={loadWeek}
        />
      )}
    </div>
  );
}

const tableCellStyle = {
  padding: "10px",
  borderBottom: "1px solid #f1f5f9",
  color: "#475569",
  fontSize: 12,
  verticalAlign: "middle",
  overflow: "hidden",
};
