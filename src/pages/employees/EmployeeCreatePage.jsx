import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import {
  ArrowLeft,
  CalendarDays,
  FileCheck2,
  IdCard,
  Save,
  UserPlus,
} from "lucide-react";
import SelectField from "../../components/common/SelectField";
import {
  countryLabel,
  createAssignment,
  getActiveSites,
  getSiteShiftHours,
  siteLabel,
} from "../../services/clientService";
import { createEmployeeScheduleVersion } from "../../services/timesheetService";
import {
  createEmployeeProfile,
  getDepartments,
  getManagerOptions,
  uploadEmployeeSignedOfferLetter,
} from "../../services/employeeService";

const inputStyle = {
  width: "100%",
  padding: "12px 14px",
  border: "1px solid #d8dee8",
  borderRadius: 12,
  fontSize: 14,
  boxSizing: "border-box",
  background: "#ffffff",
  color: "#111827",
  outline: "none",
  minHeight: 46,
};

const labelStyle = {
  display: "block",
  fontSize: 12,
  fontWeight: 800,
  color: "#334155",
  marginBottom: 8,
  letterSpacing: "0.02em",
};

const hintStyle = { marginTop: 6, fontSize: 12, color: "#64748b", lineHeight: 1.4 };

const DEFAULT_START = "09:00";

// "09:00" + 9 h -> "18:00"; wraps past midnight for overnight shifts.
function addHours(time, hours) {
  const [h, m] = time.split(":").map(Number);
  const total = (((h * 60 + m + Math.round(hours * 60)) % 1440) + 1440) % 1440;
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}

const sectionCardStyle = {
  background: "#ffffff",
  border: "1px solid #e5e7eb",
  borderRadius: 20,
  padding: 24,
  maxWidth: 1120,
  boxShadow: "0 14px 34px rgba(15, 23, 42, 0.06)",
};

export default function EmployeeCreatePage() {
  const navigate = useNavigate();
  const dateInputRef = useRef(null);

  const [departments, setDepartments] = useState([]);
  const [managers, setManagers] = useState([]);
  const [sites, setSites] = useState([]);
  const [saving, setSaving] = useState(false);
  const [errorText, setErrorText] = useState("");
  const [offerLetter, setOfferLetter] = useState(null);
  const [createdEmployeeId, setCreatedEmployeeId] = useState(null);
  const [assignmentCreated, setAssignmentCreated] = useState(false);
  const [scheduleCreated, setScheduleCreated] = useState(false);
  const [shiftHours, setShiftHours] = useState(9);
  const [schedule, setSchedule] = useState({
    enabled: true,
    start: DEFAULT_START,
    end: addHours(DEFAULT_START, 9),
  });

  const [form, setForm] = useState({
    employeeCode: "",
    fullName: "",
    email: "",
    departmentId: "",
    designation: "",
    managerId: "",
    clientSiteId: "",
    isBillable: true,
    dateOfJoining: "",
    role: "employee",
  });

  useEffect(() => {
    async function loadOptions() {
      try {
        const [departmentData, managerData, siteData] = await Promise.all([
          getDepartments(),
          getManagerOptions(),
          getActiveSites(),
        ]);

        setDepartments(departmentData);
        setManagers(managerData);
        setSites(siteData);
      } catch (error) {
        console.error(error);
        setErrorText(error.message);
      }
    }

    loadOptions();
  }, []);

  const selectedSite = sites.find((site) => site.id === form.clientSiteId);

  // Default shift length follows the chosen site's policy on the joining date.
  useEffect(() => {
    if (!form.clientSiteId) return undefined;
    let cancelled = false;
    const onDate = form.dateOfJoining || new Date().toISOString().slice(0, 10);
    getSiteShiftHours(form.clientSiteId, onDate)
      .then((hours) => {
        if (cancelled) return;
        setShiftHours(hours);
        setSchedule((current) => ({ ...current, end: addHours(current.start, hours) }));
      })
      .catch((error) => console.warn("Could not load the site's shift hours:", error.message));
    return () => {
      cancelled = true;
    };
  }, [form.clientSiteId, form.dateOfJoining]);

  function updateField(field, value) {
    setForm((current) => ({
      ...current,
      [field]: value,
    }));
  }

  async function handleSubmit(event) {
    event.preventDefault();
    setErrorText("");
    setSaving(true);

    try {
      let employeeId = createdEmployeeId;

      if (!employeeId) {
        const result = await createEmployeeProfile({
          ...form,
          employmentStatus: "active",
        });
        employeeId = result.employeeId;
        setCreatedEmployeeId(employeeId);
      }

      if (!employeeId) {
        throw new Error("Employee was created, but its profile ID was not returned.");
      }

      if (form.clientSiteId && !assignmentCreated) {
        try {
          await createAssignment({
            employeeId,
            siteId: form.clientSiteId,
            effectiveFrom: form.dateOfJoining,
            isBillable: form.isBillable,
          });
        } catch (assignmentError) {
          throw new Error(
            `Employee was created, but the client assignment failed: ${assignmentError.message}`,
            { cause: assignmentError },
          );
        }
        setAssignmentCreated(true);
      }

      if (selectedSite && schedule.enabled && !scheduleCreated) {
        try {
          await createEmployeeScheduleVersion({
            employeeId,
            workingTimezone: selectedSite.timezone,
            effectiveFrom: form.dateOfJoining,
            changeReason: "Set when the employee was created",
            approveImmediately: true,
            submit: true,
            days: [1, 2, 3, 4, 5, 6, 7].map((weekday) => {
              const working = weekday <= 5;
              return {
                iso_weekday: weekday,
                is_working_day: working,
                login_time: working ? schedule.start : null,
                logout_time: working ? schedule.end : null,
              };
            }),
          });
        } catch (scheduleError) {
          throw new Error(
            `Employee was created, but the work schedule failed: ${scheduleError.message}`,
            { cause: scheduleError },
          );
        }
        setScheduleCreated(true);
      }

      await uploadEmployeeSignedOfferLetter(employeeId, offerLetter);
      navigate("/employees");
    } catch (error) {
      console.error(error);
      setErrorText(error.message);
    } finally {
      setSaving(false);
    }
  }

  return (
    <div style={{ maxWidth: 1180 }}>
      <button
        type="button"
        onClick={() => navigate("/employees")}
        style={{
          display: "inline-flex",
          alignItems: "center",
          gap: 8,
          border: "1px solid #dbeafe",
          background: "#eff6ff",
          color: "#2563eb",
          cursor: "pointer",
          marginBottom: 18,
          fontWeight: 800,
          borderRadius: 999,
          padding: "8px 12px",
        }}
      >
        <ArrowLeft size={16} />
        Back to Employees
      </button>

      <div
        style={{
          marginBottom: 22,
          display: "flex",
          justifyContent: "space-between",
          alignItems: "flex-start",
          gap: 20,
        }}
      >
        <div>
          <p
            style={{
              margin: "0 0 6px",
              color: "#2563eb",
              fontSize: 12,
              fontWeight: 800,
              letterSpacing: "0.08em",
              textTransform: "uppercase",
            }}
          >
            Admin Portal
          </p>
          <h1
            style={{
              margin: 0,
              color: "#0f172a",
              fontSize: 34,
              lineHeight: 1.08,
              letterSpacing: "-0.04em",
            }}
          >
            Create Employee
          </h1>
          <p style={{ color: "#64748b", margin: "8px 0 0", fontSize: 15 }}>
            Add employment details and the signed offer letter. The employee
            will be active by default.
          </p>
        </div>

        <div
          style={{
            width: 52,
            height: 52,
            borderRadius: 18,
            background: "linear-gradient(135deg, #2563eb, #1d4ed8)",
            color: "white",
            display: "grid",
            placeItems: "center",
            boxShadow: "0 12px 24px rgba(37, 99, 235, 0.22)",
          }}
        >
          <UserPlus size={24} />
        </div>
      </div>

      <form onSubmit={handleSubmit} style={sectionCardStyle}>
        {errorText && (
          <div
            style={{
              background: "#fef2f2",
              color: "#991b1b",
              border: "1px solid #fecaca",
              borderRadius: 10,
              padding: 12,
              marginBottom: 18,
            }}
          >
            {errorText}
          </div>
        )}

        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(auto-fit, minmax(260px, 1fr))",
            gap: 20,
          }}
        >
          <div>
            <label style={labelStyle}>Employee ID *</label>
            <div style={{ position: "relative" }}>
              <IdCard
                size={17}
                style={{
                  position: "absolute",
                  left: 13,
                  top: "50%",
                  transform: "translateY(-50%)",
                  color: "#94a3b8",
                }}
              />
              <input
                style={{ ...inputStyle, paddingLeft: 40 }}
                value={form.employeeCode}
                onChange={(event) =>
                  updateField("employeeCode", event.target.value)
                }
                placeholder="EMP-001"
                required
              />
            </div>
          </div>

          <div>
            <label style={labelStyle}>Full Name *</label>
            <input
              style={inputStyle}
              value={form.fullName}
              onChange={(event) => updateField("fullName", event.target.value)}
              placeholder="Employee full name"
              required
            />
          </div>

          <div>
            <label style={labelStyle}>Verifinity Email *</label>
            <input
              type="email"
              style={inputStyle}
              value={form.email}
              onChange={(event) => updateField("email", event.target.value)}
              placeholder="name@verifinity.com"
              required
            />
          </div>

          <div>
            <label style={labelStyle}>Department</label>
            <SelectField
              style={inputStyle}
              value={form.departmentId}
              onChange={(event) =>
                updateField("departmentId", event.target.value)
              }
            >
              <option value="">Select department</option>
              {departments.map((department) => (
                <option key={department.id} value={department.id}>
                  {department.name}
                </option>
              ))}
            </SelectField>
            <div style={hintStyle}>
              Internal team. The client the employee works for goes in Client &amp; Location.
            </div>
          </div>

          <div>
            <label style={labelStyle}>Designation</label>
            <input
              style={inputStyle}
              value={form.designation}
              onChange={(event) =>
                updateField("designation", event.target.value)
              }
              placeholder="Designation"
            />
          </div>

          <div>
            <label style={labelStyle}>Reporting Manager</label>
            <SelectField
              style={inputStyle}
              value={form.managerId}
              onChange={(event) => updateField("managerId", event.target.value)}
            >
              <option value="">Select manager</option>
              {managers.map((manager) => (
                <option key={manager.id} value={manager.id}>
                  {manager.full_name} -{" "}
                  {manager.designation || manager.verifinity_email}
                </option>
              ))}
            </SelectField>
          </div>

          <div>
            <label style={labelStyle}>Client & Location</label>
            <SelectField
              style={inputStyle}
              value={form.clientSiteId}
              disabled={assignmentCreated}
              onChange={(event) =>
                updateField("clientSiteId", event.target.value)
              }
            >
              <option value="">No client yet</option>
              {sites.map((site) => (
                <option key={site.id} value={site.id}>
                  {siteLabel(site)} ({countryLabel(site.country_code)})
                </option>
              ))}
            </SelectField>
            {form.clientSiteId ? (
              <label
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 8,
                  marginTop: 8,
                  fontSize: 13,
                  fontWeight: 700,
                  color: "#334155",
                  cursor: assignmentCreated ? "default" : "pointer",
                }}
              >
                <input
                  type="checkbox"
                  checked={form.isBillable}
                  disabled={assignmentCreated}
                  onChange={(event) =>
                    updateField("isBillable", event.target.checked)
                  }
                />
                Billable to client
              </label>
            ) : null}
          </div>

          <div>
            <label style={labelStyle}>Date of Joining *</label>
            <div
              style={{ position: "relative", cursor: "pointer" }}
              onClick={() => {
                if (dateInputRef.current?.showPicker) {
                  dateInputRef.current.showPicker();
                } else {
                  dateInputRef.current?.focus();
                }
              }}
            >
              <CalendarDays
                size={17}
                style={{
                  position: "absolute",
                  left: 13,
                  top: "50%",
                  transform: "translateY(-50%)",
                  color: "#94a3b8",
                  pointerEvents: "none",
                }}
              />
              <input
                type="date"
                ref={dateInputRef}
                style={{ ...inputStyle, paddingLeft: 40, cursor: "pointer" }}
                value={form.dateOfJoining}
                required
                onChange={(event) =>
                  updateField("dateOfJoining", event.target.value)
                }
              />
            </div>
          </div>

          <div>
            <label style={labelStyle}>Role</label>
            <SelectField
              style={inputStyle}
              value={form.role}
              onChange={(event) => updateField("role", event.target.value)}
            >
              <option value="employee">Employee</option>
              <option value="manager">Manager</option>
              <option value="admin">Admin</option>
              <option value="hr">HR</option>
            </SelectField>
          </div>

          {selectedSite ? (
            <div style={{ gridColumn: "1 / -1" }}>
              <label style={labelStyle}>Work Schedule</label>
              <label
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 8,
                  fontSize: 13,
                  fontWeight: 700,
                  color: "#334155",
                  cursor: scheduleCreated ? "default" : "pointer",
                }}
              >
                <input
                  type="checkbox"
                  checked={schedule.enabled}
                  disabled={scheduleCreated}
                  onChange={(event) =>
                    setSchedule((current) => ({ ...current, enabled: event.target.checked }))
                  }
                />
                Set a Monday–Friday schedule
              </label>
              {schedule.enabled ? (
                <div style={{ display: "flex", alignItems: "center", gap: 10, marginTop: 10, flexWrap: "wrap" }}>
                  <input
                    type="time"
                    aria-label="Shift start"
                    style={{ ...inputStyle, width: 140 }}
                    value={schedule.start}
                    disabled={scheduleCreated}
                    required
                    onChange={(event) => {
                      const start = event.target.value;
                      setSchedule((current) => ({
                        ...current,
                        start,
                        end: start ? addHours(start, shiftHours) : current.end,
                      }));
                    }}
                  />
                  <span style={{ color: "#64748b", fontWeight: 700 }}>to</span>
                  <input
                    type="time"
                    aria-label="Shift end"
                    style={{ ...inputStyle, width: 140 }}
                    value={schedule.end}
                    disabled={scheduleCreated}
                    required
                    onChange={(event) =>
                      setSchedule((current) => ({ ...current, end: event.target.value }))
                    }
                  />
                </div>
              ) : null}
              <div style={hintStyle}>
                {schedule.enabled
                  ? `Times in ${selectedSite.timezone}. A regular shift at this site is ${shiftHours} h including the break. Starts on the date of joining; change it later in Timesheet Management.`
                  : "No schedule: every day shows as Off until one is set in Timesheet Management."}
              </div>
            </div>
          ) : null}

          <div style={{ gridColumn: "1 / -1" }}>
            <label style={labelStyle}>Signed Offer Letter *</label>
            <label
              style={{
                display: "flex",
                alignItems: "center",
                gap: 12,
                minHeight: 58,
                padding: "10px 14px",
                border: "1px dashed #93c5fd",
                borderRadius: 12,
                background: "#eff6ff",
                color: "#1d4ed8",
                cursor: saving ? "not-allowed" : "pointer",
                boxSizing: "border-box",
              }}
            >
              <FileCheck2 size={20} />
              <span style={{ minWidth: 0 }}>
                <span style={{ display: "block", fontWeight: 800 }}>
                  {offerLetter?.name || "Choose signed offer letter"}
                </span>
                <span
                  style={{
                    display: "block",
                    marginTop: 3,
                    color: "#64748b",
                    fontSize: 11,
                  }}
                >
                  PDF, JPG, or PNG · maximum 5 MB
                </span>
              </span>
              <input
                type="file"
                hidden
                required={!createdEmployeeId}
                disabled={saving}
                accept=".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png"
                onChange={(event) =>
                  setOfferLetter(event.target.files?.[0] || null)
                }
              />
            </label>
          </div>
        </div>

        <div
          style={{
            display: "flex",
            justifyContent: "flex-end",
            gap: 12,
            marginTop: 28,
            paddingTop: 20,
            borderTop: "1px solid #f1f5f9",
          }}
        >
          <button
            type="button"
            onClick={() => navigate("/employees")}
            style={{
              border: "1px solid #d1d5db",
              background: "#ffffff",
              color: "#111827",
              borderRadius: 10,
              padding: "10px 18px",
              cursor: "pointer",
              fontWeight: 700,
              minWidth: 104,
            }}
          >
            Cancel
          </button>

          <button
            type="submit"
            disabled={saving || !offerLetter}
            style={{
              display: "flex",
              alignItems: "center",
              gap: 8,
              border: 0,
              background: "linear-gradient(135deg, #2563eb, #1d4ed8)",
              color: "#ffffff",
              borderRadius: 12,
              padding: "11px 16px",
              cursor: saving || !offerLetter ? "not-allowed" : "pointer",
              fontWeight: 700,
              opacity: saving || !offerLetter ? 0.7 : 1,
              minWidth: 164,
              justifyContent: "center",
            }}
          >
            <Save size={16} />
            {saving ? "Saving..." : "Create Employee"}
          </button>
        </div>
      </form>
    </div>
  );
}
