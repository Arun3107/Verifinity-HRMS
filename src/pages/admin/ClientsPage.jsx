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
import PageMessage from "../../components/common/PageMessage";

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

// The policy fields the form shows, with the database's allowed range for each.
// Weekly hours and the two pay multipliers are not used in any calculation yet, so the
// form doesn't show them; their saved values are kept when the policy is saved.
const POLICY_FIELDS = [
  {
    key: "daily_overtime_after_hours",
    label: "Billable hours per working day",
    hint: "Hours billed to the client for a normal working day. Work beyond these hours plus the break is overtime. All work on a day off is overtime.",
    min: 0,
    minExclusive: true,
    max: 24,
  },
  {
    key: "break_hours",
    label: "Unbilled break per day",
    hint: "Part of the shift and paid to the employee, but not billed to the client.",
    min: 0,
    max: 12,
  },
  {
    key: "standard_daily_hours",
    label: "Paid hours for a holiday or leave day",
    hint: "Hours paid for a holiday at this site, or for a full day of approved leave. A half day gets half.",
    min: 0,
    minExclusive: true,
    max: 24,
  },
  {
    key: "client_approved_leave_billable_hours",
    label: "Billed hours per client-approved leave day",
    hint: "When the client has approved an employee's leave, this many hours are billed for each day of it. A half day gets half.",
    min: 0,
    max: 24,
  },
];

function rangeMessage({ min, minExclusive, max }) {
  return minExclusive ? `Enter more than ${min} and at most ${max}.` : `Enter ${min} to ${max}.`;
}

// Returns { fieldKey: message } for every value the database would refuse.
function validatePolicy(form) {
  const errors = {};
  for (const field of POLICY_FIELDS) {
    const raw = String(form[field.key] ?? "").trim();
    const value = Number(raw);
    if (raw === "" || Number.isNaN(value)) {
      errors[field.key] = "Enter a number of hours.";
    } else if (value > field.max || (field.minExclusive ? value <= field.min : value < field.min)) {
      errors[field.key] = rangeMessage(field);
    }
  }
  const shift = Number(form.daily_overtime_after_hours) + Number(form.break_hours);
  if (!errors.daily_overtime_after_hours && !errors.break_hours && shift > 24) {
    errors.break_hours = "Billable hours plus the break can't be more than 24.";
  }
  return errors;
}

function formatHours(value) {
  return `${Number(value)} h`;
}

// What saving will do, given the date in the form and the site's saved versions.
function saveEffectNote(form, policies) {
  const date = form.effective_from;
  if (!date) return "";
  const recalc = "Open timesheets from that date are recalculated; approved weeks stay as they are.";
  if (policies.some((policy) => policy.effective_from === date)) {
    return `Saving replaces the version from ${formatLeaveDate(date)}. ${recalc}`;
  }
  const latest = policies[0]?.effective_from;
  if (latest && date < latest) {
    return `Saving adds a version from ${formatLeaveDate(date)}, before the current one (${formatLeaveDate(latest)}). It applies until then. ${recalc}`;
  }
  return `Saving adds a new version from ${formatLeaveDate(date)}. Days before it keep the earlier rules. ${recalc}`;
}

const EFFECTIVE_FROM_HINT =
  "The date these rules start. A new date adds a version; the date of an existing version replaces it. Days before this date keep the rules that applied then.";

function clockAfter(startHour, hours) {
  const minutes = Math.round((startHour + hours) * 60) % (24 * 60);
  return `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
}

function round2(value) {
  return Math.round(value * 100) / 100;
}

// Worked examples of the policy's effect, using the same rules as the database's
// compute_timesheet_entry_hours(): paid = worked up to the shift, billable = paid minus the
// break, overtime = work beyond the shift, billed only once approved with the client's proof.
function policyExamples(form) {
  const billable = Number(form.daily_overtime_after_hours);
  const breakHours = Number(form.break_hours);
  const holidayPaid = Number(form.standard_daily_hours);
  const leaveBilled = Number(form.client_approved_leave_billable_hours);
  const shift = round2(billable + breakHours);
  const shortDay = round2(Math.max(Math.min(6, shift - 1), 1));
  const h = (value) => formatHours(round2(value));

  return [
    {
      day: "Working day, full shift",
      worked: `09:00–${clockAfter(9, shift)} = ${h(shift)}`,
      paid: h(shift),
      billable: h(billable),
      overtime: "None",
    },
    {
      day: "Working day, 2 h late",
      worked: `09:00–${clockAfter(9, shift + 2)} = ${h(shift + 2)}`,
      paid: h(shift),
      billable: `${h(billable)}; ${h(billable + 2)} once the overtime is approved`,
      overtime: "2 h, needs approval",
    },
    {
      day: "Working day, left early",
      worked: `09:00–${clockAfter(9, shortDay)} = ${h(shortDay)}`,
      paid: h(shortDay),
      billable: h(Math.max(shortDay - breakHours, 0)),
      overtime: "None",
    },
    {
      day: "Day off (e.g. Saturday), worked",
      worked: "10:00–14:00 = 4 h",
      paid: "0 h as normal hours",
      billable: "0 h; 4 h once approved",
      overtime: "4 h, all of it, needs approval",
    },
    {
      day: "Holiday, not worked",
      worked: "0 h",
      paid: h(holidayPaid),
      billable: "0 h",
      overtime: "None",
    },
    {
      day: "Holiday, worked",
      worked: "10:00–14:00 = 4 h",
      paid: h(holidayPaid),
      billable: "0 h; 4 h once approved",
      overtime: "4 h holiday work, needs approval",
    },
    {
      day: "Full day of approved leave",
      worked: "0 h",
      paid: h(holidayPaid),
      billable: `${h(leaveBilled)} if the client approved the leave, otherwise 0 h`,
      overtime: "None",
    },
    {
      day: "Half day of approved leave",
      worked: "0 h",
      paid: h(holidayPaid / 2),
      billable: `${h(leaveBilled / 2)} if the client approved the leave, otherwise 0 h`,
      overtime: "None",
    },
  ];
}

function PolicyExamples({ form }) {
  const rows = policyExamples(form);
  return (
    <details open style={{ marginTop: 14 }}>
      <summary style={{ cursor: "pointer", color: "#0f172a", fontSize: 13, fontWeight: 850 }}>
        How these numbers work: examples for one employee
      </summary>
      <div style={{ marginTop: 10 }}>
        <LeaveTable
          headers={["Day", "Worked", "Paid", "Billed to client", "Overtime"]}
          columnWidths={["22%", "20%", "14%", "26%", "18%"]}
        >
          {rows.map((row) => (
            <tr key={row.day}>
              <td style={{ ...tableCellStyle, fontWeight: 800 }}>{row.day}</td>
              <td style={tableCellStyle}>{row.worked}</td>
              <td style={tableCellStyle}>{row.paid}</td>
              <td style={tableCellStyle}>{row.billable}</td>
              <td style={tableCellStyle}>{row.overtime}</td>
            </tr>
          ))}
        </LeaveTable>
        <ul style={{ margin: "10px 0 0", paddingLeft: 18, color: "#64748b", fontSize: 12, lineHeight: 1.6 }}>
          <li>
            Overtime and holiday work are billed only after Admin/HR approve them with the client&apos;s
            approval attached by the employee. Overtime pay rates aren&apos;t calculated yet.
          </li>
          <li>Employees assigned here as not billable are billed 0 h on every day.</li>
          <li>Unpaid leave (loss of pay) pays and bills only the hours actually worked.</li>
        </ul>
      </div>
    </details>
  );
}

const DAY_TYPES = [
  ["working", "Scheduled working day"],
  ["off", "Day off (e.g. weekend)"],
  ["holiday", "Holiday at this site"],
  ["leave_full", "Full day of approved leave"],
  ["leave_half", "Half day of approved leave"],
];

function hoursBetween(start, end) {
  if (!start || !end) return 0;
  const [sh, sm] = start.split(":").map(Number);
  const [eh, em] = end.split(":").map(Number);
  let minutes = eh * 60 + em - (sh * 60 + sm);
  if (minutes <= 0) minutes += 24 * 60; // ends after midnight
  return round2(minutes / 60);
}

// One day's hours under the policy in the form, following compute_timesheet_entry_hours().
function computeDay(form, { dayType, worked, overtimeApproved, leaveClientApproved, billableAssignment }) {
  const billable = Number(form.daily_overtime_after_hours);
  const breakHours = Number(form.break_hours);
  const dailyPaid = Number(form.standard_daily_hours);
  const leaveBilled = Number(form.client_approved_leave_billable_hours);
  const result = { paid: 0, billable: 0, overtime: 0, holidayWork: 0, leave: 0 };

  if (dayType === "holiday") {
    result.paid = dailyPaid;
    result.holidayWork = worked;
  } else if (dayType === "leave_full" || dayType === "leave_half") {
    const share = dayType === "leave_full" ? 1 : 0.5;
    result.leave = dailyPaid * share;
    result.paid = result.leave + worked;
    result.billable = worked + (leaveClientApproved ? leaveBilled * share : 0);
  } else if (worked > 0) {
    if (dayType === "working") {
      const shift = billable + breakHours;
      result.paid = Math.min(worked, shift);
      result.billable = Math.max(result.paid - breakHours, 0);
      result.overtime = Math.max(worked - shift, 0);
    } else {
      result.overtime = worked;
    }
  }

  const extra = result.overtime + result.holidayWork;
  if (extra > 0 && overtimeApproved) result.billable += extra;
  if (!billableAssignment) result.billable = 0;
  return Object.fromEntries(Object.entries(result).map(([key, value]) => [key, round2(value)]));
}

function PolicyCalculator({ form }) {
  const [day, setDay] = useState({
    dayType: "working",
    start: "09:00",
    end: "20:00",
    overtimeApproved: false,
    leaveClientApproved: true,
    billableAssignment: true,
  });
  const set = (key, value) => setDay((current) => ({ ...current, [key]: value }));
  const isLeave = day.dayType.startsWith("leave");
  const worked = hoursBetween(day.start, day.end);
  const result = computeDay(form, { ...day, worked });
  const extra = round2(result.overtime + result.holidayWork);

  const cells = [
    ["Worked", formatHours(worked)],
    ["Paid", formatHours(result.paid)],
    ["Billed to client", formatHours(result.billable)],
    [day.dayType === "holiday" ? "Holiday work" : "Overtime", formatHours(extra)],
  ];

  return (
    <div style={{ marginTop: 14, padding: 14, border: "1px solid #e2e8f0", borderRadius: 12, background: "#f8fafc" }}>
      <div style={{ color: "#0f172a", fontSize: 13, fontWeight: 850 }}>Try a day</div>
      <div style={{ marginTop: 2, color: "#64748b", fontSize: 12 }}>
        Uses the values in the form above, before you save. Leave the times empty for a day with no work.
      </div>
      <div style={{ marginTop: 12 }}>
        <FormGrid minWidth={150}>
          <LeaveField label="Day">
            <SelectField style={inputStyle} value={day.dayType} onChange={(e) => set("dayType", e.target.value)}>
              {DAY_TYPES.map(([value, label]) => (
                <option key={value} value={value}>{label}</option>
              ))}
            </SelectField>
          </LeaveField>
          <LeaveField label="Start">
            <input type="time" style={inputStyle} value={day.start} onChange={(e) => set("start", e.target.value)} />
          </LeaveField>
          <LeaveField label="End">
            <input type="time" style={inputStyle} value={day.end} onChange={(e) => set("end", e.target.value)} />
          </LeaveField>
        </FormGrid>
      </div>
      <div style={{ display: "flex", flexWrap: "wrap", columnGap: 18, marginTop: 6 }}>
        {!isLeave && (
          <LeaveCheckbox
            label={day.dayType === "holiday" ? "Holiday work approved" : "Overtime approved"}
            name="calcOvertimeApproved"
            checked={day.overtimeApproved}
            onChange={(e) => set("overtimeApproved", e.target.checked)}
          />
        )}
        {isLeave && (
          <LeaveCheckbox
            label="Client approved the leave"
            name="calcLeaveClientApproved"
            checked={day.leaveClientApproved}
            onChange={(e) => set("leaveClientApproved", e.target.checked)}
          />
        )}
        <LeaveCheckbox
          label="Employee is billable to the client"
          name="calcBillableAssignment"
          checked={day.billableAssignment}
          onChange={(e) => set("billableAssignment", e.target.checked)}
        />
      </div>
      <div className="stat-grid" style={{ display: "grid", gridTemplateColumns: "repeat(4, minmax(0, 1fr))", gap: 10, marginTop: 8 }}>
        {cells.map(([label, value]) => (
          <div key={label} style={{ padding: 12, borderRadius: 10, background: "#ffffff", border: "1px solid #e2e8f0" }}>
            <div style={{ color: "#64748b", fontSize: 10, fontWeight: 850, letterSpacing: "0.04em", textTransform: "uppercase" }}>
              {label}
            </div>
            <div style={{ marginTop: 4, color: "#0f172a", fontSize: 18, fontWeight: 900 }}>{value}</div>
          </div>
        ))}
      </div>
      {extra > 0 && !day.overtimeApproved && day.billableAssignment && (
        <div style={{ marginTop: 8, color: "#9a3412", fontSize: 12, fontWeight: 700 }}>
          The {formatHours(extra)} of {day.dayType === "holiday" ? "holiday work" : "overtime"} is billed only once it&apos;s approved.
        </div>
      )}
    </div>
  );
}

function FieldError({ id, message }) {
  if (!message) return null;
  return (
    <div id={id} role="alert" style={{ marginTop: 6, color: "#b91c1c", fontSize: 12, fontWeight: 700 }}>
      {message}
    </div>
  );
}
const OVERTIME_PROOF_NOTE =
  "Overtime and holiday work always need the client's approval attached by the employee. Only approved overtime is billed.";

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
  const [policyErrors, setPolicyErrors] = useState({});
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
    setPolicyErrors({});
  }

  function updatePolicyField(key, value) {
    setPolicyForm((current) => ({ ...current, [key]: value }));
    setPolicyErrors((current) => {
      const next = { ...current };
      delete next[key];
      return next;
    });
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
    const errors = validatePolicy(policyForm);
    if (!policyForm.effective_from) errors.effective_from = "Choose the date these rules start.";
    setPolicyErrors(errors);
    if (Object.keys(errors).length) return;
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
      // The database refuses overlapping assignments with a terse message; explain it here
      // instead, naming the site and dates that clash.
      const newFrom = assignmentForm.effectiveFrom;
      const newTo = assignmentForm.effectiveTo || "9999-12-31";
      const clash = (await getAssignments({ employeeId: assignmentForm.employeeId })).find(
        (existing) => existing.effective_from <= newTo && (existing.effective_to || "9999-12-31") >= newFrom,
      );
      if (clash) {
        const name = clash.employee?.full_name || "This employee";
        const where =
          clash.client_site_id === selectedSiteId
            ? "this site"
            : `${clash.site?.client?.name || "another client"} – ${clash.site?.name || "another site"}`;
        const until = clash.effective_to ? `to ${formatLeaveDate(clash.effective_to)}` : "with no end date";
        throw new Error(
          `${name} is already assigned to ${where} from ${formatLeaveDate(clash.effective_from)} ${until}. ` +
            (clash.client_site_id === selectedSiteId
              ? "End it in the list below first, or choose dates that don't overlap it."
              : "End it on that site first, or choose dates that don't overlap it."),
        );
      }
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
      <PageMessage tone="error" onClose={() => setError("")}>{error}</PageMessage>
      <PageMessage tone="success" onClose={() => setSuccess("")}>{success}</PageMessage>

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

      <div className="two-pane"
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
                <form onSubmit={handleSavePolicy} noValidate>
                  <FormGrid minWidth={190}>
                    <LeaveField label="Effective from" required hint={EFFECTIVE_FROM_HINT}>
                      <input
                        type="date"
                        style={inputStyle}
                        value={policyForm.effective_from}
                        aria-invalid={Boolean(policyErrors.effective_from)}
                        aria-describedby={policyErrors.effective_from ? "policy-error-effective_from" : undefined}
                        onChange={(e) => updatePolicyField("effective_from", e.target.value)}
                      />
                      <FieldError id="policy-error-effective_from" message={policyErrors.effective_from} />
                    </LeaveField>
                    {POLICY_FIELDS.map((field) => (
                      <LeaveField key={field.key} label={field.label} required hint={field.hint}>
                        <input
                          type="number"
                          inputMode="decimal"
                          step="0.25"
                          min={field.min}
                          max={field.max}
                          style={{
                            ...inputStyle,
                            ...(policyErrors[field.key] ? { borderColor: "#dc2626" } : null),
                          }}
                          value={policyForm[field.key]}
                          aria-invalid={Boolean(policyErrors[field.key])}
                          aria-describedby={policyErrors[field.key] ? `policy-error-${field.key}` : undefined}
                          onChange={(e) => updatePolicyField(field.key, e.target.value)}
                        />
                        <FieldError id={`policy-error-${field.key}`} message={policyErrors[field.key]} />
                      </LeaveField>
                    ))}
                  </FormGrid>
                  {!policyErrors.daily_overtime_after_hours && !policyErrors.break_hours && (
                    <div
                      style={{
                        marginTop: 14,
                        padding: "10px 12px",
                        borderRadius: 10,
                        background: "#eff6ff",
                        color: "#1e3a8a",
                        fontSize: 13,
                        fontWeight: 700,
                      }}
                    >
                      Shift:{" "}
                      {formatHours(
                        Number(policyForm.daily_overtime_after_hours || 0) + Number(policyForm.break_hours || 0),
                      )}{" "}
                      ({formatHours(policyForm.daily_overtime_after_hours || 0)} billable +{" "}
                      {formatHours(policyForm.break_hours || 0)} break). Work beyond that in a day is overtime.
                    </div>
                  )}
                  {Object.keys(validatePolicy(policyForm)).length === 0 && (
                    <>
                      <PolicyExamples form={policyForm} />
                      <PolicyCalculator form={policyForm} />
                    </>
                  )}
                  <p style={{ margin: "12px 0 0", fontSize: 12, color: "#64748b" }}>
                    {OVERTIME_PROOF_NOTE}
                  </p>
                  <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 12, marginTop: 14 }}>
                    <LeaveButton type="submit" icon={Save} disabled={busy}>Save Policy</LeaveButton>
                    <span style={{ flex: "1 1 260px", fontSize: 12, color: "#475569" }}>
                      {saveEffectNote(policyForm, selectedSite.policies)}
                    </span>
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
