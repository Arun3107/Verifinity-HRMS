import { useEffect, useMemo, useState } from "react";
import {
  BarChart3,
  CalendarDays,
  Clock3,
  Download,
  IndianRupee,
  Search,
} from "lucide-react";
import SelectField from "../../components/common/SelectField";
import { SectionSkeleton } from "../../components/common/LoadingSkeleton";
import {
  LeavePage,
  LeaveSection,
} from "../../components/leave/LeaveManagementUI";
import {
  getMonthlyLeaveReports,
  getTimesheetReport,
} from "../../services/reportService";
import PageMessage from "../../components/common/PageMessage";

function getCurrentMonthKey() {
  const today = new Date();
  const month = String(today.getMonth() + 1).padStart(2, "0");

  return `${today.getFullYear()}-${month}`;
}

function getCurrentDateRange() {
  const today = new Date();
  const endDate = today.toISOString().slice(0, 10);
  const startDate = new Date(today.getFullYear(), today.getMonth(), 1)
    .toISOString()
    .slice(0, 10);

  return { startDate, endDate };
}

function formatDays(value) {
  const days = Number(value || 0);
  return days === 1 ? "1 day" : `${days} days`;
}

function escapeCsvValue(value) {
  const text = String(value ?? "");
  return `"${text.replaceAll('"', '""')}"`;
}

function downloadLeaveCsv(rows, fileName) {
  const csv = [
    ["Employee", "Employee ID", "Department", "Days"],
    ...rows.map((row) => [
      row.employeeName,
      row.employeeCode,
      row.departmentName,
      row.days,
    ]),
  ]
    .map((row) => row.map(escapeCsvValue).join(","))
    .join("\n");
  const url = URL.createObjectURL(
    new Blob([csv], { type: "text/csv;charset=utf-8" }),
  );
  const anchor = document.createElement("a");

  anchor.href = url;
  anchor.download = fileName;
  anchor.click();
  URL.revokeObjectURL(url);
}

function downloadTimesheetCsv(rows, fileName) {
  const csv = [
    [
      "Employee",
      "Employee ID",
      "Department",
      "Week Start",
      "Week End",
      "Work Date",
      "Day",
      "Timezone",
      "Login",
      "Logout",
      "Hours Worked",
      "Day Status",
      "Leave Type",
      "Employee Remarks",
      "Edit Reason",
      "Manually Modified",
      "Record Status",
    ],
    ...rows.map((row) => [
      row.employeeName,
      row.employeeCode,
      row.departmentName,
      row.weekStart,
      row.weekEnd,
      row.workDate,
      row.day,
      row.timezone,
      row.login,
      row.logout,
      row.hoursWorked,
      row.dayStatus,
      row.leaveType,
      row.employeeRemarks,
      row.editReason,
      row.manuallyModified ? "Yes" : "No",
      row.recordStatus,
    ]),
  ]
    .map((row) => row.map(escapeCsvValue).join(","))
    .join("\n");
  const url = URL.createObjectURL(
    new Blob([csv], { type: "text/csv;charset=utf-8" }),
  );
  const anchor = document.createElement("a");

  anchor.href = url;
  anchor.download = fileName;
  anchor.click();
  URL.revokeObjectURL(url);
}

const headerDateFieldStyle = {
  display: "block",
  marginTop: 7,
  border: "1px solid rgba(255,255,255,0.35)",
  borderRadius: 11,
  padding: "10px 12px",
  background: "#ffffff",
  color: "#0f172a",
  colorScheme: "light",
  fontWeight: 750,
  cursor: "pointer",
};

function ReportDateField({ label, value, min, max, onChange }) {
  return (
    <label style={{ color: "#cbd5e1", fontSize: 12, fontWeight: 800 }}>
      {label}
      <input
        type="date"
        value={value}
        min={min}
        max={max}
        onChange={(event) => onChange(event.target.value)}
        onClick={(event) => event.currentTarget.showPicker?.()}
        style={headerDateFieldStyle}
      />
    </label>
  );
}

function SummaryCard({ label, value, tone = "#2563eb" }) {
  return (
    <div
      style={{
        border: "1px solid #e2e8f0",
        borderRadius: 14,
        padding: 16,
        background: "#f8fafc",
      }}
    >
      <div style={{ color: "#64748b", fontSize: 12, fontWeight: 800 }}>
        {label}
      </div>
      <div
        style={{
          marginTop: 7,
          color: tone,
          fontSize: 25,
          fontWeight: 900,
        }}
      >
        {value}
      </div>
    </div>
  );
}

function ReportTable({ rows, emptyText }) {
  return (
    <div
      style={{
        border: "1px solid #e2e8f0",
        borderRadius: 12,
        overflowX: "auto",
      }}
    >
      <table
        style={{
          width: "100%",
          borderCollapse: "collapse",
          tableLayout: "fixed",
          fontSize: 13,
        }}
      >
        <thead>
          <tr
            style={{
              background: "#f1f5f9",
              color: "#475569",
              textAlign: "left",
            }}
          >
            <th style={{ width: "34%", padding: "11px 13px" }}>Employee</th>
            <th style={{ width: "20%", padding: "11px 13px" }}>Employee ID</th>
            <th style={{ width: "30%", padding: "11px 13px" }}>Department</th>
            <th style={{ width: "16%", padding: "11px 13px" }}>Days</th>
          </tr>
        </thead>
        <tbody>
          {rows.length === 0 ? (
            <tr>
              <td
                colSpan="4"
                style={{
                  padding: 26,
                  color: "#64748b",
                  textAlign: "center",
                }}
              >
                {emptyText}
              </td>
            </tr>
          ) : (
            rows.map((row) => (
              <tr key={row.employeeId} style={{ borderTop: "1px solid #e2e8f0" }}>
                <td
                  style={{
                    padding: "10px 13px",
                    color: "#0f172a",
                    fontWeight: 800,
                    overflowWrap: "anywhere",
                  }}
                >
                  {row.employeeName}
                </td>
                <td style={{ padding: "10px 13px", color: "#475569" }}>
                  {row.employeeCode}
                </td>
                <td
                  style={{
                    padding: "10px 13px",
                    color: "#475569",
                    overflowWrap: "anywhere",
                  }}
                >
                  {row.departmentName}
                </td>
                <td
                  style={{
                    padding: "10px 13px",
                    color: "#0f172a",
                    fontWeight: 850,
                  }}
                >
                  {row.days}
                </td>
              </tr>
            ))
          )}
        </tbody>
      </table>
    </div>
  );
}

function TimesheetReportTable({ rows }) {
  return (
    <div
      style={{
        border: "1px solid #e2e8f0",
        borderRadius: 12,
        overflowX: "auto",
      }}
    >
      <table
        style={{
          width: "100%",
          minWidth: 1080,
          borderCollapse: "collapse",
          tableLayout: "fixed",
          fontSize: 12,
        }}
      >
        <thead>
          <tr
            style={{
              background: "#f1f5f9",
              color: "#475569",
              textAlign: "left",
            }}
          >
            {[
              ["Employee", 190],
              ["Department", 150],
              ["Work Date", 110],
              ["Day", 90],
              ["Login", 100],
              ["Logout", 100],
              ["Hours", 75],
              ["Status", 135],
              ["Leave Type", 130],
            ].map(([header, width]) => (
              <th key={header} style={{ width, padding: "11px 12px" }}>
                {header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.length === 0 ? (
            <tr>
              <td
                colSpan="9"
                style={{ padding: 26, color: "#64748b", textAlign: "center" }}
              >
                No timesheet entries found for the selected filters.
              </td>
            </tr>
          ) : (
            rows.map((row) => (
              <tr key={row.id} style={{ borderTop: "1px solid #e2e8f0" }}>
                <td style={reportCellStyle}>
                  <strong style={{ color: "#0f172a" }}>
                    {row.employeeName}
                  </strong>
                  <div style={{ marginTop: 2, color: "#64748b", fontSize: 10 }}>
                    {row.employeeCode}
                  </div>
                </td>
                <td style={reportCellStyle}>{row.departmentName}</td>
                <td style={reportCellStyle}>{row.workDate}</td>
                <td style={reportCellStyle}>{row.day}</td>
                <td style={reportCellStyle}>{row.login || "-"}</td>
                <td style={reportCellStyle}>{row.logout || "-"}</td>
                <td style={{ ...reportCellStyle, fontWeight: 850 }}>
                  {row.hoursWorked.toFixed(2)}
                </td>
                <td style={reportCellStyle}>
                  {row.dayStatus.replaceAll("_", " ")}
                </td>
                <td style={reportCellStyle}>{row.leaveType || "-"}</td>
              </tr>
            ))
          )}
        </tbody>
      </table>
    </div>
  );
}

const reportCellStyle = {
  padding: "10px 12px",
  color: "#475569",
  overflow: "hidden",
  textOverflow: "ellipsis",
  whiteSpace: "nowrap",
};

export default function ReportsPage() {
  const [month, setMonth] = useState(getCurrentMonthKey);
  const [startDate, setStartDate] = useState(
    () => getCurrentDateRange().startDate,
  );
  const [endDate, setEndDate] = useState(() => getCurrentDateRange().endDate);
  const [activeReport, setActiveReport] = useState("leave");
  const [reports, setReports] = useState({ leaveTaken: [], lop: [] });
  const [timesheetRows, setTimesheetRows] = useState([]);
  const [search, setSearch] = useState("");
  const [department, setDepartment] = useState("all");
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");

  useEffect(() => {
    let isMounted = true;

    async function loadReports() {
      setLoading(true);
      setErrorText("");

      try {
        if (activeReport === "timesheet") {
          const data = await getTimesheetReport(startDate, endDate);
          if (isMounted) setTimesheetRows(data);
        } else {
          const data = await getMonthlyLeaveReports(month);
          if (isMounted) setReports(data);
        }
      } catch (error) {
        console.error(error);
        if (isMounted) {
          setErrorText(error.message || "Unable to load the selected report.");
        }
      } finally {
        if (isMounted) setLoading(false);
      }
    }

    loadReports();

    return () => {
      isMounted = false;
    };
  }, [activeReport, endDate, month, startDate]);

  const sourceRows =
    activeReport === "timesheet"
      ? timesheetRows
      : activeReport === "leave"
        ? reports.leaveTaken
        : reports.lop;
  const departments = useMemo(
    () =>
      [...new Set(sourceRows.map((row) => row.departmentName))].sort((a, b) =>
        a.localeCompare(b),
      ),
    [sourceRows],
  );
  const filteredRows = sourceRows.filter((row) => {
    const query = search.trim().toLowerCase();
    const matchesSearch =
      !query ||
      `${row.employeeName} ${row.employeeCode} ${row.departmentName}`
        .toLowerCase()
        .includes(query);
    const matchesDepartment =
      department === "all" || row.departmentName === department;

    return matchesSearch && matchesDepartment;
  });
  const totalDays =
    Math.round(
      filteredRows.reduce((sum, row) => sum + Number(row.days || 0), 0) * 2,
    ) / 2;
  const totalHours = filteredRows.reduce(
    (sum, row) => sum + Number(row.hoursWorked || 0),
    0,
  );
  const employeeCount = new Set(
    filteredRows.map((row) => row.employeeId).filter(Boolean),
  ).size;
  const reportTitle =
    activeReport === "timesheet"
      ? "Timesheet Report"
      : activeReport === "leave"
        ? "Monthly Leave Taken"
        : "Monthly LOP";

  function selectReport(report) {
    setActiveReport(report);
    setDepartment("all");
    setSearch("");
  }

  return (
    <LeavePage
      icon={BarChart3}
      title="Reports"
      description="Download HR reports from one place using report-specific filters."
      headerContent={
        activeReport === "timesheet" ? (
          <div style={{ display: "flex", gap: 9, flexWrap: "wrap" }}>
            <ReportDateField
              label="FROM DATE"
              value={startDate}
              max={endDate}
              onChange={setStartDate}
            />
            <ReportDateField
              label="TO DATE"
              value={endDate}
              min={startDate}
              onChange={setEndDate}
            />
          </div>
        ) : (
          <label style={{ color: "#cbd5e1", fontSize: 12, fontWeight: 800 }}>
            REPORT MONTH
            <input
              type="month"
              value={month}
              onChange={(event) => setMonth(event.target.value)}
              onClick={(event) => event.currentTarget.showPicker?.()}
              style={headerDateFieldStyle}
            />
          </label>
        )
      }
    >
      <PageMessage tone="error" onClose={() => setErrorText("")}>{errorText}</PageMessage>

      <div
        style={{
          display: "inline-flex",
          gap: 6,
          padding: 6,
          marginBottom: 18,
          border: "1px solid #e2e8f0",
          borderRadius: 14,
          background: "#ffffff",
        }}
      >
        {[
          {
            id: "leave",
            label: "Monthly Leave Taken",
            icon: CalendarDays,
          },
          { id: "lop", label: "Monthly LOP", icon: IndianRupee },
          { id: "timesheet", label: "Timesheet", icon: Clock3 },
        ].map((report) => {
          const Icon = report.icon;
          const isActive = activeReport === report.id;

          return (
            <button
              key={report.id}
              type="button"
              onClick={() => selectReport(report.id)}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 8,
                border: 0,
                borderRadius: 10,
                padding: "10px 14px",
                background: isActive ? "#2563eb" : "transparent",
                color: isActive ? "#ffffff" : "#475569",
                fontWeight: 800,
                cursor: "pointer",
              }}
            >
              <Icon size={16} />
              {report.label}
            </button>
          );
        })}
      </div>

      <LeaveSection
        icon={
          activeReport === "timesheet"
            ? Clock3
            : activeReport === "leave"
              ? CalendarDays
              : IndianRupee
        }
        title={reportTitle}
        description={
          activeReport === "timesheet"
            ? "Actual timesheet records only. No billing rates, amounts, or commercial fields are included."
            : "Only approved leave is included. Effective employee schedules, holidays, and half-days are calculated automatically."
        }
        action={
          <button
            type="button"
            disabled={filteredRows.length === 0}
            onClick={() => {
              if (activeReport === "timesheet") {
                downloadTimesheetCsv(
                  filteredRows,
                  `timesheet-${startDate}-to-${endDate}.csv`,
                );
                return;
              }

              downloadLeaveCsv(
                filteredRows,
                `${activeReport === "leave" ? "monthly-leave" : "monthly-lop"}-${month}.csv`,
              );
            }}
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 7,
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              padding: "9px 12px",
              background: "#ffffff",
              color: "#334155",
              cursor: filteredRows.length === 0 ? "not-allowed" : "pointer",
              opacity: filteredRows.length === 0 ? 0.55 : 1,
              fontWeight: 800,
            }}
          >
            <Download size={15} />
            Export CSV
          </button>
        }
      >
        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
            gap: 12,
            marginBottom: 16,
          }}
        >
          <SummaryCard label="Employees" value={employeeCount} />
          <SummaryCard
            label={
              activeReport === "timesheet"
                ? "Total Hours"
                : activeReport === "leave"
                  ? "Total Leave Days"
                  : "Total LOP Days"
            }
            value={
              activeReport === "timesheet"
                ? totalHours.toFixed(2)
                : formatDays(totalDays)
            }
            tone={
              activeReport === "timesheet"
                ? "#0f766e"
                : activeReport === "leave"
                  ? "#2563eb"
                  : "#b45309"
            }
          />
        </div>

        <div
          style={{
            display: "grid",
            gridTemplateColumns:
              "minmax(min(100%, 320px), 1fr) minmax(180px, 260px)",
            gap: 10,
            marginBottom: 14,
          }}
        >
          <label
            style={{
              display: "flex",
              alignItems: "center",
              gap: 9,
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              padding: "0 11px",
              color: "#64748b",
            }}
          >
            <Search size={16} />
            <input
              value={search}
              onChange={(event) => setSearch(event.target.value)}
              placeholder="Search employee or department"
              style={{
                width: "100%",
                border: 0,
                outline: 0,
                padding: "10px 0",
                background: "transparent",
                color: "#0f172a",
              }}
            />
          </label>

          <SelectField
            value={department}
            onChange={(event) => setDepartment(event.target.value)}
            wrapperStyle={{ width: 220, flex: "0 0 auto" }}
            style={{
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              padding: "10px 11px",
              background: "#ffffff",
              color: "#0f172a",
            }}
          >
            <option value="all">All departments</option>
            {departments.map((departmentName) => (
              <option key={departmentName} value={departmentName}>
                {departmentName}
              </option>
            ))}
          </SelectField>
        </div>

        {loading ? (
          <SectionSkeleton rows={6} />
        ) : activeReport === "timesheet" ? (
          <TimesheetReportTable rows={filteredRows} />
        ) : (
          <ReportTable
            rows={filteredRows}
            emptyText={`No approved ${activeReport === "leave" ? "leave" : "LOP"} found for this month.`}
          />
        )}
      </LeaveSection>
    </LeavePage>
  );
}
