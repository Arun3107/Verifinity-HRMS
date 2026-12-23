import { useEffect, useState } from "react";
import {
  CalendarDays,
  Info,
  ListChecks,
  Pencil,
  Plus,
  Save,
  Trash2,
  X,
} from "lucide-react";
import {
  createHoliday,
  deleteHoliday,
  getHolidayCalendar,
  updateHoliday,
} from "../../services/leaveService";
import { getActiveSites, siteLabel, countryLabel } from "../../services/clientService";
import {
  EmptyTableRow,
  FormGrid,
  LeaveButton,
  LeaveField,
  LeavePage,
  LeaveSection,
  LeaveTable,
  LoadingText,
} from "../../components/leave/LeaveManagementUI";
import {
  inputStyle,
  tableCellStyle,
} from "../../components/leave/leaveStyles";
import { formatLeaveDate } from "../../utils/leaveUtils";
import SelectField from "../../components/common/SelectField";
import PageMessage from "../../components/common/PageMessage";

const initialForm = {
  holiday_date: "",
  name: "",
};

// "" = company-wide calendar; otherwise a client site id.
const COMPANY_WIDE = "";

// Parses lines like "2027-01-26, Republic Day" (comma or tab separated).
function parseBulkHolidays(text) {
  const rows = [];
  const problems = [];
  text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .forEach((line, index) => {
      const match = line.match(/^(\d{4}-\d{2}-\d{2})\s*[,\t]\s*(.+)$/);
      if (match) rows.push({ holiday_date: match[1], name: match[2].trim() });
      else problems.push(`Line ${index + 1}: "${line}"`);
    });
  return { rows, problems };
}

export default function HolidayManagementPage() {
  const [holidays, setHolidays] = useState([]);
  const [sites, setSites] = useState([]);
  const [siteId, setSiteId] = useState(COMPANY_WIDE);
  const [form, setForm] = useState(initialForm);
  const [bulkText, setBulkText] = useState("");
  const [editingId, setEditingId] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [actionId, setActionId] = useState("");
  const [error, setError] = useState("");
  const [success, setSuccess] = useState("");

  const calendarFilter = siteId === COMPANY_WIDE ? null : siteId;
  const selectedSite = sites.find((site) => site.id === siteId);
  const calendarName = selectedSite ? siteLabel(selectedSite) : "Company-wide";

  async function loadHolidays(showLoading = true) {
    if (showLoading) setLoading(true);
    setError("");

    try {
      setHolidays(await getHolidayCalendar({ siteId: calendarFilter }));
    } catch (err) {
      setError(err.message || "Unable to load holidays.");
    } finally {
      if (showLoading) setLoading(false);
    }
  }

  useEffect(() => {
    let active = true;
    getActiveSites()
      .then((data) => active && setSites(data))
      .catch((err) => active && setError(err.message || "Unable to load client sites."));
    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    let active = true;

    getHolidayCalendar({ siteId: siteId === COMPANY_WIDE ? null : siteId })
      .then((data) => {
        if (active) setHolidays(data);
      })
      .catch((err) => {
        if (active) setError(err.message || "Unable to load holidays.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [siteId]);

  function handleSiteChange(event) {
    setSiteId(event.target.value);
    setEditingId("");
    setForm(initialForm);
    setError("");
    setSuccess("");
  }

  async function handleBulkAdd() {
    setError("");
    setSuccess("");
    const { rows, problems } = parseBulkHolidays(bulkText);

    if (problems.length) {
      setError(`Use one "YYYY-MM-DD, Holiday name" per line. Could not read: ${problems.slice(0, 3).join("; ")}`);
      return;
    }
    if (!rows.length) {
      setError("Paste at least one holiday.");
      return;
    }

    setSaving(true);
    try {
      for (const row of rows) {
        await createHoliday({ ...row, client_site_id: calendarFilter });
      }
      setBulkText("");
      setSuccess(`${rows.length} holiday(s) saved to the ${calendarName} calendar.`);
      await loadHolidays(false);
    } catch (err) {
      setError(err.message || "Unable to save holidays.");
    } finally {
      setSaving(false);
    }
  }

  function handleChange(event) {
    const { name, value } = event.target;
    setForm((current) => ({ ...current, [name]: value }));
  }

  function handleEdit(holiday) {
    setEditingId(holiday.id);
    setForm({
      holiday_date: holiday.holiday_date || "",
      name: holiday.name || "",
    });
    setError("");
    setSuccess("");
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function handleCancelEdit() {
    setEditingId("");
    setForm(initialForm);
    setError("");
    setSuccess("");
  }

  async function handleSubmit(event) {
    event.preventDefault();
    setError("");
    setSuccess("");

    if (!form.holiday_date || !form.name.trim()) {
      setError("Please enter holiday date and name.");
      return;
    }

    const duplicateHoliday = holidays.find(
      (holiday) =>
        holiday.holiday_date === form.holiday_date && holiday.id !== editingId,
    );

    if (duplicateHoliday) {
      setError(`${duplicateHoliday.name} already exists on the selected date.`);
      return;
    }

    setSaving(true);

    try {
      const values = {
        holiday_date: form.holiday_date,
        name: form.name.trim(),
        client_site_id: calendarFilter,
      };

      if (editingId) {
        await updateHoliday(editingId, values);
        setSuccess("Holiday updated successfully.");
      } else {
        await createHoliday(values);
        setSuccess("Holiday added successfully.");
      }

      setEditingId("");
      setForm(initialForm);
      await loadHolidays(false);
    } catch (err) {
      setError(err.message || "Unable to save holiday.");
    } finally {
      setSaving(false);
    }
  }

  async function handleDelete(holiday) {
    const confirmed = window.confirm(
      `Remove ${holiday.name} from the active holiday calendar?`,
    );
    if (!confirmed) return;

    setError("");
    setSuccess("");
    setActionId(holiday.id);

    try {
      await deleteHoliday(holiday.id);
      if (editingId === holiday.id) handleCancelEdit();
      setSuccess("Holiday removed successfully.");
      await loadHolidays(false);
    } catch (err) {
      setError(err.message || "Unable to remove holiday.");
    } finally {
      setActionId("");
    }
  }

  if (loading) return <LoadingText>Loading holidays...</LoadingText>;

  return (
    <LeavePage
      icon={CalendarDays}
      title="Holiday Management"
      description="Holiday calendars per client site, used for leave and timesheets."
      headerContent={
        <div
          style={{
            minWidth: 170,
            padding: 14,
            border: "1px solid rgba(255,255,255,0.14)",
            borderRadius: 16,
            background: "rgba(255,255,255,0.08)",
          }}
        >
          <div style={{ color: "#93c5fd", fontSize: 11, fontWeight: 850 }}>
            ACTIVE HOLIDAYS
          </div>
          <div style={{ marginTop: 5, fontSize: 22, fontWeight: 900 }}>
            {holidays.length}
          </div>
        </div>
      }
    >
      <PageMessage tone="error" onClose={() => setError("")}>{error}</PageMessage>
      <PageMessage tone="success" onClose={() => setSuccess("")}>{success}</PageMessage>

      <div style={{ marginBottom: 18 }}>
        <LeaveSection
          icon={CalendarDays}
          title="Calendar"
          description="Each client site has its own holidays. Employees follow their site's calendar; the company-wide calendar applies only to staff with no client assignment."
        >
          <SelectField
            value={siteId}
            onChange={handleSiteChange}
            style={inputStyle}
            wrapperStyle={{ maxWidth: 420 }}
            aria-label="Holiday calendar"
          >
            <option value={COMPANY_WIDE}>Company-wide (internal staff)</option>
            {sites.map((site) => (
              <option key={site.id} value={site.id}>
                {siteLabel(site)} ({countryLabel(site.country_code)})
              </option>
            ))}
          </SelectField>
        </LeaveSection>
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 340px), 1fr))",
          gap: 18,
          alignItems: "start",
        }}
      >
        <LeaveSection
          icon={editingId ? Pencil : Plus}
          title={editingId ? "Edit Holiday" : "Add Holiday"}
          description={`Adds to the ${calendarName} calendar. A date can appear once per calendar.`}
        >
          <form onSubmit={handleSubmit}>
            <FormGrid minWidth={210}>
              <LeaveField label="Holiday Date" required>
                <input
                  type="date"
                  name="holiday_date"
                  value={form.holiday_date}
                  onChange={handleChange}
                  onClick={(event) => event.currentTarget.showPicker?.()}
                  style={{ ...inputStyle, colorScheme: "light", cursor: "pointer" }}
                />
              </LeaveField>
              <LeaveField label="Holiday Name" required>
                <input
                  type="text"
                  name="name"
                  value={form.name}
                  onChange={handleChange}
                  placeholder="Example: Independence Day"
                  style={inputStyle}
                />
              </LeaveField>
            </FormGrid>
            <div style={{ display: "flex", gap: 10, marginTop: 18, flexWrap: "wrap" }}>
              <LeaveButton type="submit" icon={Save} disabled={saving}>
                {saving ? "Saving..." : editingId ? "Update Holiday" : "Add Holiday"}
              </LeaveButton>
              {editingId && (
                <LeaveButton
                  type="button"
                  variant="secondary"
                  icon={X}
                  onClick={handleCancelEdit}
                  disabled={saving}
                >
                  Cancel
                </LeaveButton>
              )}
            </div>
          </form>
        </LeaveSection>

        <LeaveSection
          icon={ListChecks}
          title="Bulk Add"
          description={`Paste a year's list into the ${calendarName} calendar: one "YYYY-MM-DD, Holiday name" per line.`}
        >
          <textarea
            value={bulkText}
            onChange={(event) => setBulkText(event.target.value)}
            rows={6}
            placeholder={"2027-01-26, Republic Day\n2027-08-15, Independence Day"}
            style={{ ...inputStyle, fontFamily: "monospace", resize: "vertical" }}
          />
          <div style={{ marginTop: 12 }}>
            <LeaveButton type="button" icon={Save} onClick={handleBulkAdd} disabled={saving || !bulkText.trim()}>
              {saving ? "Saving..." : "Add All"}
            </LeaveButton>
          </div>
        </LeaveSection>

        <LeaveSection
          icon={Info}
          title="Holiday Rules"
          description="How holidays affect leave and timesheets."
        >
          <div style={{ display: "grid", gap: 12 }}>
            {[
              {
                title: "Leave",
                text: "Holidays in an employee's calendar are not counted as leave days.",
              },
              {
                title: "Timesheets",
                text: "A holiday is paid at standard hours. Hours worked on a holiday are recorded as holiday work (paid at the site's holiday multiplier, 2× by default).",
              },
            ].map((rule) => (
              <div
                key={rule.title}
                style={{
                  padding: 14,
                  border: "1px solid #e2e8f0",
                  borderRadius: 14,
                  background: "#f8fafc",
                }}
              >
                <strong style={{ color: "#0f172a", fontSize: 14 }}>{rule.title}</strong>
                <p
                  style={{
                    margin: "5px 0 0",
                    color: "#64748b",
                    fontSize: 13,
                    lineHeight: 1.5,
                  }}
                >
                  {rule.text}
                </p>
              </div>
            ))}
          </div>
        </LeaveSection>
      </div>

      <div style={{ marginTop: 18 }}>
        <LeaveSection
          icon={ListChecks}
          title={`${calendarName} Holidays`}
          description={`${holidays.length} active holiday${holidays.length === 1 ? "" : "s"}.`}
        >
          <LeaveTable headers={["Date", "Holiday", "Action"]} minWidth={620}>
            {holidays.length === 0 ? (
              <EmptyTableRow colSpan={3}>No holidays configured.</EmptyTableRow>
            ) : (
              holidays.map((holiday) => (
                <tr key={holiday.id}>
                  <td style={{ ...tableCellStyle, whiteSpace: "nowrap" }}>
                    {formatLeaveDate(holiday.holiday_date)}
                  </td>
                  <td style={{ ...tableCellStyle, color: "#0f172a", fontWeight: 750 }}>
                    {holiday.name}
                  </td>
                  <td style={tableCellStyle}>
                    <div style={{ display: "flex", gap: 8 }}>
                      <LeaveButton
                        type="button"
                        variant="secondary"
                        icon={Pencil}
                        onClick={() => handleEdit(holiday)}
                        disabled={Boolean(actionId) || saving}
                        style={{ borderRadius: 10, padding: "8px 11px" }}
                      >
                        Edit
                      </LeaveButton>
                      <LeaveButton
                        type="button"
                        variant="danger"
                        icon={Trash2}
                        onClick={() => handleDelete(holiday)}
                        disabled={Boolean(actionId) || saving}
                        style={{ borderRadius: 10, padding: "8px 11px" }}
                      >
                        {actionId === holiday.id ? "Removing..." : "Remove"}
                      </LeaveButton>
                    </div>
                  </td>
                </tr>
              ))
            )}
          </LeaveTable>
        </LeaveSection>
      </div>
    </LeavePage>
  );
}
