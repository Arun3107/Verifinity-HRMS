import { useCallback, useEffect, useState } from "react";
import { Briefcase, MapPin, Plus, Save, Settings2, UserPlus, Users, XCircle } from "lucide-react";
import {
  SITE_COUNTRIES,
  countryLabel,
  createAssignment,
  createClient,
  createSite,
  endAssignment,
  getAssignableEmployees,
  getAssignments,
  getClientsWithSites,
  saveSitePolicy,
  updateClient,
} from "../../services/clientService";
import {
  EmptyTableRow,
  FormGrid,
  LeaveAlert,
  LeaveButton,
  LeaveCheckbox,
  LeaveField,
  LeavePage,
  LeaveSection,
  LeaveTable,
  LoadingText,
} from "../../components/leave/LeaveManagementUI";
import { inputStyle, tableCellStyle } from "../../components/leave/leaveStyles";
import { formatLeaveDate } from "../../utils/leaveUtils";
import SelectField from "../../components/common/SelectField";
import ConfirmDialog from "../../components/common/ConfirmDialog";

const today = () => new Date().toISOString().slice(0, 10);

const DEFAULT_POLICY = {
  effective_from: "",
  standard_daily_hours: 8,
  standard_weekly_hours: 40,
  daily_overtime_after_hours: 8,
  overtime_multiplier: 1.5,
  holiday_work_multiplier: 2,
  overtime_requires_client_approval: true,
  client_approved_leave_billable_hours: 8,
  break_hours: 1,
  notes: "",
};

// [field, label, short explanation shown in the info tip]
const POLICY_FIELDS = [
  [
    "standard_daily_hours",
    "Standard hours / day",
    "Hours paid for a holiday or a full day of approved leave (half for a half day).",
  ],
  [
    "standard_weekly_hours",
    "Standard hours / week",
    "The normal working week at this site. Saved for reference; not used in calculations yet.",
  ],
  [
    "daily_overtime_after_hours",
    "Regular billable hours / day",
    "Hours billed for a full working day. The shift is these hours plus the break; only time worked beyond the shift is overtime. All hours on a day off count as overtime.",
  ],
  [
    "break_hours",
    "Break (h / day)",
    "Part of the shift but not billed. With 8 regular hours and a 1 h break the shift is 9 h: 9:00–18:00 = 8 h billable, no overtime; time after 18:00 is overtime.",
  ],
  [
    "overtime_multiplier",
    "Overtime pay multiplier",
    "Pay rate for overtime hours, e.g. 1.5 = time and a half. Saved for the payroll export; not applied yet.",
  ],
  [
    "holiday_work_multiplier",
    "Holiday work multiplier",
    "Pay rate for hours worked on a holiday at this site, e.g. 2 = double pay. Saved for the payroll export; not applied yet.",
  ],
  [
    "client_approved_leave_billable_hours",
    "Billable hours for client-approved leave",
    "When the client has approved an employee's leave, this many hours per leave day are billed to the client (half for a half day).",
  ],
];

const EFFECTIVE_FROM_HINT =
  "The date these rules start. Saving adds a new version; days before this date keep the rules that applied then.";
const OVERTIME_APPROVAL_HINT =
  "Overtime should only be billed once the client approves it. Saved now; the approval step arrives with Phase 2.";

function findSite(clients, siteId) {
  for (const client of clients) {
    const site = client.sites.find((item) => item.id === siteId);
    if (site) return { ...site, client };
  }
  return null;
}

function policyFormFor(site) {
  const latest = site?.policies?.[0];
  return latest
    ? { ...DEFAULT_POLICY, ...latest, notes: latest.notes || "" }
    : { ...DEFAULT_POLICY, effective_from: today() };
}

function cardStyle(selected) {
  return {
    width: "100%",
    textAlign: "left",
    padding: "10px 12px",
    borderRadius: 12,
    border: selected ? "1px solid #2563eb" : "1px solid #e2e8f0",
    background: selected ? "#eff6ff" : "#ffffff",
    cursor: "pointer",
    fontSize: 13,
  };
}

export default function ClientsPage() {
  const [clients, setClients] = useState([]);
  const [employees, setEmployees] = useState([]);
  const [assignments, setAssignments] = useState([]);
  const [selectedSiteId, setSelectedSiteId] = useState("");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [success, setSuccess] = useState("");
  const [endingAssignment, setEndingAssignment] = useState(null);
  const [endDate, setEndDate] = useState("");
  const [endDateError, setEndDateError] = useState("");

  const [clientForm, setClientForm] = useState({ name: "", externalClientId: "" });
  const [siteForm, setSiteForm] = useState({ clientId: "", countryCode: "IN", name: "" });
  const [policyForm, setPolicyForm] = useState(DEFAULT_POLICY);
  const [assignmentForm, setAssignmentForm] = useState({
    employeeId: "",
    effectiveFrom: today(),
    effectiveTo: "",
    isBillable: true,
  });

  const selectedSite = findSite(clients, selectedSiteId);

  // Selecting a site shows its latest policy in the form.
  function selectSite(siteId, clientData = clients) {
    setSelectedSiteId(siteId);
    setPolicyForm(policyFormFor(findSite(clientData, siteId)));
  }

  const loadClients = useCallback(async () => {
    const data = await getClientsWithSites();
    setClients(data);
    return data;
  }, []);

  useEffect(() => {
    let active = true;
    Promise.all([getClientsWithSites(), getAssignableEmployees()])
      .then(([clientData, employeeData]) => {
        if (!active) return;
        setClients(clientData);
        setEmployees(employeeData);
        const firstSite = clientData.flatMap((client) => client.sites)[0];
        if (firstSite) {
          setSelectedSiteId(firstSite.id);
          setPolicyForm(policyFormFor(findSite(clientData, firstSite.id)));
        }
      })
      .catch((err) => active && setError(err.message || "Unable to load clients."))
      .finally(() => active && setLoading(false));
    return () => {
      active = false;
    };
  }, []);

  // Load the selected site's assignments.
  useEffect(() => {
    if (!selectedSiteId) return undefined;
    let active = true;
    getAssignments({ siteId: selectedSiteId })
      .then((data) => active && setAssignments(data))
      .catch((err) => active && setError(err.message || "Unable to load assignments."));
    return () => {
      active = false;
    };
  }, [selectedSiteId]);

  async function run(action, successMessage) {
    setBusy(true);
    setError("");
    setSuccess("");
    try {
      await action();
      setSuccess(successMessage);
    } catch (err) {
      setError(err.message || "Something went wrong.");
    } finally {
      setBusy(false);
    }
  }

  function handleAddClient(event) {
    event.preventDefault();
    if (!clientForm.name.trim()) {
      setError("Enter a client name.");
      return;
    }
    run(async () => {
      const client = await createClient(clientForm);
      setClientForm({ name: "", externalClientId: "" });
      await loadClients();
      setSiteForm((current) => ({ ...current, clientId: client.id }));
    }, "Client added. Now add its sites.");
  }

  function handleAddSite(event) {
    event.preventDefault();
    const country = SITE_COUNTRIES.find((item) => item.code === siteForm.countryCode);
    if (!siteForm.clientId || !country) {
      setError("Choose a client and a country.");
      return;
    }
    run(async () => {
      const site = await createSite({
        clientId: siteForm.clientId,
        countryCode: country.code,
        timezone: country.timezone,
        name: siteForm.name.trim() || country.label,
      });
      setSiteForm((current) => ({ ...current, name: "" }));
      const data = await loadClients();
      selectSite(site.id, data);
    }, "Site added. Default policy (8h/day, 40h/week, 2× holiday work) applies until you save one.");
  }

  function handleToggleClient(client) {
    run(async () => {
      await updateClient(client.id, { isActive: !client.is_active });
      await loadClients();
    }, client.is_active ? "Client deactivated." : "Client reactivated.");
  }

  function handleSavePolicy(event) {
    event.preventDefault();
    if (!policyForm.effective_from) {
      setError("Choose the date this policy takes effect.");
      return;
    }
    run(async () => {
      await saveSitePolicy(selectedSiteId, policyForm);
      const data = await loadClients();
      setPolicyForm(policyFormFor(findSite(data, selectedSiteId)));
    }, "Policy saved. Timesheet hours use it from its effective date.");
  }

  function handleAddAssignment(event) {
    event.preventDefault();
    if (!assignmentForm.employeeId || !assignmentForm.effectiveFrom) {
      setError("Choose an employee and a start date.");
      return;
    }
    run(async () => {
      await createAssignment({ ...assignmentForm, siteId: selectedSiteId });
      setAssignmentForm((current) => ({ ...current, employeeId: "", effectiveTo: "" }));
      setAssignments(await getAssignments({ siteId: selectedSiteId }));
    }, "Employee assigned. Their open timesheets now follow this site's holidays and policy.");
  }

  function handleEndAssignment(assignment) {
    // Today, or the start date if the assignment hasn't started yet.
    const start = assignment.effective_from;
    setEndDate(start && start > today() ? start : today());
    setEndDateError("");
    setEndingAssignment(assignment);
  }

  async function confirmEndAssignment() {
    const assignment = endingAssignment;
    if (!endDate) {
      setEndDateError("Choose the last day at this site.");
      return;
    }
    if (assignment.effective_from && endDate < assignment.effective_from) {
      setEndDateError(
        `The last day can't be before the start date (${formatLeaveDate(assignment.effective_from)}).`,
      );
      return;
    }
    setEndingAssignment(null);
    await run(async () => {
      await endAssignment(assignment.id, endDate);
      setAssignments(await getAssignments({ siteId: selectedSiteId }));
    }, "Assignment ended.");
  }

  if (loading) return <LoadingText>Loading clients...</LoadingText>;

  const activeClients = clients.filter((client) => client.is_active);

  return (
    <LeavePage
      icon={Briefcase}
      title="Clients & Sites"
      description="Clients, their locations, attendance policy and who works where. Holidays are set per site on the Holiday Management page."
    >
      {error && <LeaveAlert type="error">{error}</LeaveAlert>}
      {success && <LeaveAlert type="success">{success}</LeaveAlert>}

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 320px), 1fr))",
          gap: 18,
          alignItems: "start",
        }}
      >
        <LeaveSection icon={Plus} title="Add Client" description="Link it to the billing app with its client id.">
          <form onSubmit={handleAddClient}>
            <FormGrid minWidth={200}>
              <LeaveField label="Client name" required>
                <input
                  style={inputStyle}
                  value={clientForm.name}
                  onChange={(e) => setClientForm({ ...clientForm, name: e.target.value })}
                  placeholder="Example: Netlify"
                />
              </LeaveField>
              <LeaveField label="Billing app client id">
                <input
                  style={inputStyle}
                  value={clientForm.externalClientId}
                  onChange={(e) => setClientForm({ ...clientForm, externalClientId: e.target.value })}
                  placeholder="Optional"
                />
              </LeaveField>
            </FormGrid>
            <div style={{ marginTop: 14 }}>
              <LeaveButton type="submit" icon={Save} disabled={busy}>Add Client</LeaveButton>
            </div>
          </form>
        </LeaveSection>

        <LeaveSection icon={MapPin} title="Add Site" description="One site per client and country; each has its own holidays.">
          <form onSubmit={handleAddSite}>
            <FormGrid minWidth={160}>
              <LeaveField label="Client" required>
                <SelectField
                  style={inputStyle}
                  value={siteForm.clientId}
                  onChange={(e) => setSiteForm({ ...siteForm, clientId: e.target.value })}
                >
                  <option value="">Choose a client</option>
                  {activeClients.map((client) => (
                    <option key={client.id} value={client.id}>{client.name}</option>
                  ))}
                </SelectField>
              </LeaveField>
              <LeaveField label="Country" required>
                <SelectField
                  style={inputStyle}
                  value={siteForm.countryCode}
                  onChange={(e) => setSiteForm({ ...siteForm, countryCode: e.target.value })}
                >
                  {SITE_COUNTRIES.map((country) => (
                    <option key={country.code} value={country.code}>{country.label}</option>
                  ))}
                </SelectField>
              </LeaveField>
              <LeaveField label="Site name">
                <input
                  style={inputStyle}
                  value={siteForm.name}
                  onChange={(e) => setSiteForm({ ...siteForm, name: e.target.value })}
                  placeholder="Defaults to the country"
                />
              </LeaveField>
            </FormGrid>
            <div style={{ marginTop: 14 }}>
              <LeaveButton type="submit" icon={Save} disabled={busy}>Add Site</LeaveButton>
            </div>
          </form>
        </LeaveSection>
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "minmax(240px, 320px) minmax(0, 1fr)",
          gap: 18,
          marginTop: 18,
          alignItems: "start",
        }}
      >
        <LeaveSection icon={Briefcase} title="Clients" description={`${clients.length} client(s)`}>
          {clients.length === 0 && <p style={{ color: "#64748b", fontSize: 13 }}>No clients yet.</p>}
          <div style={{ display: "grid", gap: 14 }}>
            {clients.map((client) => (
              <div key={client.id} style={{ opacity: client.is_active ? 1 : 0.55 }}>
                <div style={{ display: "flex", justifyContent: "space-between", gap: 8, alignItems: "center" }}>
                  <strong style={{ fontSize: 14, color: "#0f172a" }}>{client.name}</strong>
                  <button
                    type="button"
                    onClick={() => handleToggleClient(client)}
                    disabled={busy}
                    style={{ border: "none", background: "none", color: "#64748b", fontSize: 11, cursor: "pointer" }}
                  >
                    {client.is_active ? "Deactivate" : "Reactivate"}
                  </button>
                </div>
                {client.external_client_id && (
                  <div style={{ fontSize: 11, color: "#64748b" }}>Billing id: {client.external_client_id}</div>
                )}
                <div style={{ display: "grid", gap: 6, marginTop: 6 }}>
                  {client.sites.length === 0 && (
                    <span style={{ fontSize: 12, color: "#94a3b8" }}>No sites yet</span>
                  )}
                  {client.sites.map((site) => (
                    <button
                      key={site.id}
                      type="button"
                      onClick={() => selectSite(site.id)}
                      style={cardStyle(site.id === selectedSiteId)}
                    >
                      {site.name === countryLabel(site.country_code)
                        ? site.name
                        : `${site.name} · ${countryLabel(site.country_code)}`}
                      <div style={{ fontSize: 11, color: "#64748b" }}>{site.timezone}</div>
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </LeaveSection>

        <div style={{ display: "grid", gap: 18, minWidth: 0 }}>
          {!selectedSite ? (
            <LeaveSection icon={MapPin} title="No site selected" description="Add a client and a site to get started." />
          ) : (
            <>
              <LeaveSection
                icon={Settings2}
                title={`Attendance policy · ${selectedSite.client.name} – ${selectedSite.name}`}
                description={
                  selectedSite.policies.length
                    ? `Current version effective ${formatLeaveDate(selectedSite.policies[0].effective_from)}. Save with a new date to start a new version.`
                    : "No policy saved yet; the defaults below apply."
                }
              >
                <form onSubmit={handleSavePolicy}>
                  <FormGrid minWidth={190}>
                    <LeaveField label="Effective from" required hint={EFFECTIVE_FROM_HINT}>
                      <input
                        type="date"
                        style={inputStyle}
                        value={policyForm.effective_from}
                        onChange={(e) => setPolicyForm({ ...policyForm, effective_from: e.target.value })}
                      />
                    </LeaveField>
                    {POLICY_FIELDS.map(([key, label, hint]) => (
                      <LeaveField key={key} label={label} required hint={hint}>
                        <input
                          type="number"
                          step="0.25"
                          min="0"
                          style={inputStyle}
                          value={policyForm[key]}
                          onChange={(e) => setPolicyForm({ ...policyForm, [key]: e.target.value })}
                        />
                      </LeaveField>
                    ))}
                  </FormGrid>
                  <div style={{ marginTop: 14 }}>
                    <LeaveCheckbox
                      label="Overtime needs client approval before it is billed"
                      name="overtime_requires_client_approval"
                      hint={OVERTIME_APPROVAL_HINT}
                      checked={Boolean(policyForm.overtime_requires_client_approval)}
                      onChange={(e) =>
                        setPolicyForm({ ...policyForm, overtime_requires_client_approval: e.target.checked })
                      }
                    />
                  </div>
                  <div style={{ marginTop: 14 }}>
                    <LeaveButton type="submit" icon={Save} disabled={busy}>Save Policy</LeaveButton>
                  </div>
                </form>
              </LeaveSection>

              <LeaveSection
                icon={Users}
                title="People at this site"
                description="An employee can be at one site at a time. End the current assignment before moving them."
              >
                <form onSubmit={handleAddAssignment} style={{ marginBottom: 16 }}>
                  <FormGrid minWidth={170}>
                    <LeaveField label="Employee" required>
                      <SelectField
                        style={inputStyle}
                        value={assignmentForm.employeeId}
                        onChange={(e) => setAssignmentForm({ ...assignmentForm, employeeId: e.target.value })}
                      >
                        <option value="">Choose an employee</option>
                        {employees.map((employee) => (
                          <option key={employee.id} value={employee.id}>
                            {employee.full_name}{employee.employee_code ? ` (${employee.employee_code})` : ""}
                          </option>
                        ))}
                      </SelectField>
                    </LeaveField>
                    <LeaveField label="From" required>
                      <input
                        type="date"
                        style={inputStyle}
                        value={assignmentForm.effectiveFrom}
                        onChange={(e) => setAssignmentForm({ ...assignmentForm, effectiveFrom: e.target.value })}
                      />
                    </LeaveField>
                    <LeaveField label="To (optional)">
                      <input
                        type="date"
                        style={inputStyle}
                        value={assignmentForm.effectiveTo}
                        onChange={(e) => setAssignmentForm({ ...assignmentForm, effectiveTo: e.target.value })}
                      />
                    </LeaveField>
                  </FormGrid>
                  <div style={{ display: "flex", gap: 16, alignItems: "center", marginTop: 14, flexWrap: "wrap" }}>
                    <LeaveCheckbox
                      label="Billable to the client"
                      name="isBillable"
                      checked={assignmentForm.isBillable}
                      onChange={(e) => setAssignmentForm({ ...assignmentForm, isBillable: e.target.checked })}
                    />
                    <LeaveButton type="submit" icon={UserPlus} disabled={busy}>Assign</LeaveButton>
                  </div>
                </form>

                <LeaveTable headers={["Employee", "From", "To", "Billable", "Action"]}>
                  {assignments.length === 0 ? (
                    <EmptyTableRow colSpan={5}>No one assigned to this site yet.</EmptyTableRow>
                  ) : (
                    assignments.map((assignment) => (
                      <tr key={assignment.id}>
                        <td style={{ ...tableCellStyle, fontWeight: 700, color: "#0f172a" }}>
                          {assignment.employee?.full_name}
                          {assignment.employee?.employee_code ? ` (${assignment.employee.employee_code})` : ""}
                        </td>
                        <td style={tableCellStyle}>{formatLeaveDate(assignment.effective_from)}</td>
                        <td style={tableCellStyle}>
                          {assignment.effective_to ? formatLeaveDate(assignment.effective_to) : "Ongoing"}
                        </td>
                        <td style={tableCellStyle}>{assignment.is_billable ? "Yes" : "No"}</td>
                        <td style={tableCellStyle}>
                          {!assignment.effective_to && (
                            <LeaveButton
                              type="button"
                              variant="secondary"
                              icon={XCircle}
                              onClick={() => handleEndAssignment(assignment)}
                              disabled={busy}
                              style={{ borderRadius: 10, padding: "6px 10px" }}
                            >
                              End
                            </LeaveButton>
                          )}
                        </td>
                      </tr>
                    ))
                  )}
                </LeaveTable>
              </LeaveSection>
            </>
          )}
        </div>
      </div>

      {endingAssignment && (
        <ConfirmDialog
          title="End this assignment?"
          confirmLabel="End assignment"
          onConfirm={confirmEndAssignment}
          onCancel={() => setEndingAssignment(null)}
        >
          <div>
            {endingAssignment.employee?.full_name} has worked at this site since{" "}
            {formatLeaveDate(endingAssignment.effective_from)}. From the day after the last
            day, their timesheets stop following this site's holidays and policy.
          </div>
          <label style={{ display: "block", marginTop: 12, fontWeight: 700, color: "#0f172a" }}>
            Last day at this site
            <input
              type="date"
              aria-label="Last day at this site"
              style={{ ...inputStyle, marginTop: 6, borderColor: endDateError ? "#dc2626" : undefined }}
              value={endDate}
              min={endingAssignment.effective_from || undefined}
              onChange={(event) => {
                setEndDate(event.target.value);
                if (endDateError) setEndDateError("");
              }}
            />
          </label>
          {endDateError && (
            <div role="alert" style={{ marginTop: 6, color: "#b91c1c", fontWeight: 700 }}>
              {endDateError}
            </div>
          )}
        </ConfirmDialog>
      )}
    </LeavePage>
  );
}
