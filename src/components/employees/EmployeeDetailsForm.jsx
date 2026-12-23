import { useEffect, useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { RotateCcw, Save } from "lucide-react";
import { FormGrid, LeaveButton, LeaveField } from "../leave/LeaveManagementUI";
import { inputStyle } from "../leave/leaveStyles";
import SelectField from "../common/SelectField";
import ConfirmDialog from "../common/ConfirmDialog";
import { getEmployeeById, updateEmployeeDetails } from "../../services/employeeService";
import { getAssignments } from "../../services/clientService";
import { formatLeaveDate } from "../../utils/leaveUtils";
import { employeeFormValues } from "../../utils/employeeForm";

const EMAIL_PATTERN = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const ADMIN_ROLES = ["admin", "hr"];

const ROLE_OPTIONS = [
  ["employee", "Employee"],
  ["manager", "Manager"],
  ["hr", "HR"],
  ["admin", "Admin"],
  ["payroll", "Payroll"],
];

const STATUS_OPTIONS = [
  ["active", "Active"],
  ["probation", "Probation"],
  ["notice_period", "Notice period"],
  ["inactive", "Inactive (left)"],
];

const HINTS = {
  fullName: "The name shown across the app, on timesheets, leave and reports.",
  email:
    "Their work email, which is also how they sign in. If they have signed in before, changing it means they must sign in with the new email; the old one stops working.",
  phone: "Optional. The employee can also update this on their own profile.",
  employeeCode: "Your internal ID for this person, e.g. EMP-001.",
  managerId: "Approves their leave and sees their timesheets.",
  dateOfJoining: "Timesheets and leave start from this date.",
  employmentStatus:
    "For HR records. It doesn't control sign-in; use Sign-in access for that.",
  role: "Employee: their own records. Manager: also their team's leave and timesheets. HR and Admin: everything. Payroll: employee records for payroll.",
  isActive: "Blocked people can't sign in. Their records stay.",
};

function sameValues(a, b) {
  return Object.keys(a).every((key) => String(a[key]).trim() === String(b[key]).trim());
}

function validate(form, { isSelf }) {
  const errors = {};
  if (!form.fullName.trim()) errors.fullName = "Enter the employee's full name.";
  if (!EMAIL_PATTERN.test(form.email.trim())) errors.email = "Enter a valid work email, like name@verifinity.com.";
  if (isSelf && !ADMIN_ROLES.includes(form.role)) {
    errors.role = "You can't remove your own Admin/HR access. Ask another admin.";
  }
  if (isSelf && !form.isActive) errors.isActive = "You can't block your own sign-in.";
  return errors;
}

// Changes that are hard to undo or affect access, explained before saving.
function sensitiveChanges(initial, form, employee) {
  const notes = [];
  const emailChanged = initial.email.trim().toLowerCase() !== form.email.trim().toLowerCase();
  if (emailChanged && employee.auth_user_id) {
    notes.push(
      `Sign-in moves to ${form.email.trim()}. They can no longer sign in with ${initial.email}, and must sign in with the new email.`,
    );
  }
  const wasAdmin = ADMIN_ROLES.includes(initial.role);
  const isAdmin = ADMIN_ROLES.includes(form.role);
  if (!wasAdmin && isAdmin) notes.push(`They get ${form.role === "admin" ? "Admin" : "HR"} access to every employee's records.`);
  if (wasAdmin && !isAdmin) notes.push("They lose Admin/HR access.");
  if (initial.isActive && !form.isActive) notes.push("They can no longer sign in. Their records stay.");
  return notes;
}

function SectionTitle({ children, first = false }) {
  return (
    <div
      style={{
        margin: first ? "0 0 12px" : "22px 0 12px",
        paddingTop: first ? 0 : 18,
        borderTop: first ? 0 : "1px solid #eef2f7",
        color: "#0f172a",
        fontSize: 13,
        fontWeight: 850,
        letterSpacing: "0.02em",
      }}
    >
      {children}
    </div>
  );
}

function FieldError({ message }) {
  if (!message) return null;
  return (
    <div role="alert" style={{ marginTop: 6, color: "#b91c1c", fontSize: 12, fontWeight: 700 }}>
      {message}
    </div>
  );
}

function fieldStyle(error) {
  return error ? { ...inputStyle, borderColor: "#dc2626" } : inputStyle;
}

function CurrentAssignment({ employeeId }) {
  const [assignment, setAssignment] = useState(undefined);

  useEffect(() => {
    let active = true;
    const today = new Date().toISOString().slice(0, 10);
    getAssignments({ employeeId })
      .then((rows) => {
        if (!active) return;
        const current =
          rows.find((row) => row.effective_from <= today && (!row.effective_to || row.effective_to >= today)) ||
          rows.find((row) => row.effective_from > today) ||
          null;
        setAssignment(current);
      })
      .catch(() => active && setAssignment(null));
    return () => {
      active = false;
    };
  }, [employeeId]);

  if (assignment === undefined) return <span style={{ color: "#64748b" }}>Loading…</span>;
  if (!assignment) {
    return (
      <span>
        Not assigned to a client. <Link to="/clients">Assign in Clients &amp; Sites</Link>
      </span>
    );
  }
  const where = `${assignment.site?.client?.name || "Client"} – ${assignment.site?.name || "site"}`;
  const until = assignment.effective_to ? ` to ${formatLeaveDate(assignment.effective_to)}` : "";
  return (
    <span>
      <strong>{where}</strong> from {formatLeaveDate(assignment.effective_from)}
      {until}
      {assignment.is_billable ? "" : " (not billable)"}. <Link to="/clients">Change in Clients &amp; Sites</Link>
    </span>
  );
}

export default function EmployeeDetailsForm({ employee, departments, managers, currentProfileId, onSaved, onError, onSuccess }) {
  const initial = useMemo(() => employeeFormValues(employee), [employee]);
  const [form, setForm] = useState(initial);
  const [errors, setErrors] = useState({});
  const [saving, setSaving] = useState(false);
  const [confirmNotes, setConfirmNotes] = useState(null);

  const isSelf = employee.id === currentProfileId;
  const dirty = !sameValues(initial, form);

  function update(field, value) {
    setForm((current) => ({ ...current, [field]: value }));
    setErrors((current) => {
      const next = { ...current };
      delete next[field];
      return next;
    });
  }

  async function save() {
    setSaving(true);
    onError("");
    try {
      await updateEmployeeDetails(employee.id, form);
      const refreshed = await getEmployeeById(employee.id);
      onSaved(refreshed);
      onSuccess("Employee details saved.");
    } catch (error) {
      onError(error.message || "Unable to save the employee's details.");
    } finally {
      setSaving(false);
      setConfirmNotes(null);
    }
  }

  function handleSubmit(event) {
    event.preventDefault();
    const found = validate(form, { isSelf });
    setErrors(found);
    if (Object.keys(found).length) return;
    const notes = sensitiveChanges(initial, form, employee);
    if (notes.length) {
      setConfirmNotes(notes);
      return;
    }
    save();
  }

  const input = (field, props = {}) => (
    <>
      <input
        style={fieldStyle(errors[field])}
        value={form[field]}
        aria-invalid={Boolean(errors[field])}
        onChange={(event) => update(field, event.target.value)}
        {...props}
      />
      <FieldError message={errors[field]} />
    </>
  );

  return (
    <form onSubmit={handleSubmit} noValidate>
      <SectionTitle first>Contact</SectionTitle>
      <FormGrid minWidth={220}>
        <LeaveField label="Full name" required hint={HINTS.fullName}>
          {input("fullName", { autoComplete: "off" })}
        </LeaveField>
        <LeaveField label="Work email (sign-in)" required hint={HINTS.email}>
          {input("email", { type: "email", inputMode: "email", autoComplete: "off" })}
          <div style={{ marginTop: 6, color: "#64748b", fontSize: 12 }}>
            {employee.auth_user_id ? "Has signed in with this email." : "Hasn't signed in yet."}
          </div>
        </LeaveField>
        <LeaveField label="Phone" hint={HINTS.phone}>
          {input("phone", { type: "tel", inputMode: "tel", placeholder: "Not added" })}
        </LeaveField>
      </FormGrid>

      <SectionTitle>Job</SectionTitle>
      <FormGrid minWidth={220}>
        <LeaveField label="Employee ID" hint={HINTS.employeeCode}>
          {input("employeeCode", { placeholder: "e.g. EMP-001" })}
        </LeaveField>
        <LeaveField label="Department">
          <SelectField style={inputStyle} value={form.departmentId} onChange={(event) => update("departmentId", event.target.value)}>
            <option value="">No department</option>
            {departments.map((department) => (
              <option key={department.id} value={department.id}>
                {department.name}
              </option>
            ))}
          </SelectField>
        </LeaveField>
        <LeaveField label="Designation">
          {input("designation", { placeholder: "e.g. Customer Support Executive" })}
        </LeaveField>
        <LeaveField label="Reporting manager" hint={HINTS.managerId}>
          <SelectField style={inputStyle} value={form.managerId} onChange={(event) => update("managerId", event.target.value)}>
            <option value="">No manager</option>
            {managers
              .filter((manager) => manager.id !== employee.id)
              .map((manager) => (
                <option key={manager.id} value={manager.id}>
                  {manager.full_name} ({manager.verifinity_email})
                </option>
              ))}
          </SelectField>
        </LeaveField>
        <LeaveField label="Date of joining" hint={HINTS.dateOfJoining}>
          {input("dateOfJoining", { type: "date" })}
        </LeaveField>
        <LeaveField label="Employment status" hint={HINTS.employmentStatus}>
          <SelectField
            style={inputStyle}
            value={form.employmentStatus}
            onChange={(event) => update("employmentStatus", event.target.value)}
          >
            {STATUS_OPTIONS.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </SelectField>
        </LeaveField>
      </FormGrid>
      <div style={{ marginTop: 14, color: "#475569", fontSize: 13, lineHeight: 1.5 }}>
        <span style={{ fontWeight: 800, color: "#374151" }}>Client &amp; location: </span>
        <CurrentAssignment employeeId={employee.id} />
      </div>

      <SectionTitle>Access</SectionTitle>
      <FormGrid minWidth={220}>
        <LeaveField label="Role" hint={HINTS.role}>
          <SelectField style={fieldStyle(errors.role)} value={form.role} onChange={(event) => update("role", event.target.value)}>
            {ROLE_OPTIONS.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </SelectField>
          <FieldError message={errors.role} />
        </LeaveField>
        <LeaveField label="Sign-in access" hint={HINTS.isActive}>
          <SelectField
            style={fieldStyle(errors.isActive)}
            value={form.isActive ? "allowed" : "blocked"}
            onChange={(event) => update("isActive", event.target.value === "allowed")}
          >
            <option value="allowed">Allowed</option>
            <option value="blocked">Blocked</option>
          </SelectField>
          <FieldError message={errors.isActive} />
        </LeaveField>
      </FormGrid>

      <div
        className="details-save-bar"
        style={{
          position: dirty ? "sticky" : "static",
          bottom: 0,
          zIndex: 5,
          display: "flex",
          flexWrap: "wrap",
          alignItems: "center",
          justifyContent: "flex-end",
          gap: 10,
          margin: "20px -4px 0",
          padding: "12px 4px",
          borderTop: "1px solid #eef2f7",
          background: "#ffffff",
        }}
      >
        <span style={{ flex: "1 1 200px", color: dirty ? "#9a3412" : "#64748b", fontSize: 12, fontWeight: 700 }}>
          {dirty ? "You have unsaved changes." : "No changes."}
        </span>
        <LeaveButton
          type="button"
          variant="secondary"
          icon={RotateCcw}
          disabled={!dirty || saving}
          onClick={() => {
            setForm(initial);
            setErrors({});
          }}
        >
          Discard
        </LeaveButton>
        <LeaveButton type="submit" icon={Save} disabled={!dirty || saving}>
          {saving ? "Saving…" : "Save changes"}
        </LeaveButton>
      </div>

      {confirmNotes && (
        <ConfirmDialog
          title="Save these changes?"
          confirmLabel="Save changes"
          busy={saving}
          onConfirm={save}
          onCancel={() => setConfirmNotes(null)}
        >
          <ul style={{ margin: 0, paddingLeft: 18, lineHeight: 1.6 }}>
            {confirmNotes.map((note) => (
              <li key={note}>{note}</li>
            ))}
          </ul>
        </ConfirmDialog>
      )}
    </form>
  );
}
