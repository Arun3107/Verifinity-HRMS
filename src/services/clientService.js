import { supabase } from "./supabaseClient";

export const SITE_COUNTRIES = [
  { code: "IN", label: "India", timezone: "Asia/Kolkata" },
  { code: "PH", label: "Philippines", timezone: "Asia/Manila" },
];

export function countryLabel(code) {
  return SITE_COUNTRIES.find((country) => country.code === code)?.label || code;
}

export function siteLabel(site) {
  if (!site) return "";
  const clientName = site.client?.name || "";
  return clientName ? `${clientName} – ${site.name}` : site.name;
}

/**
 * Clients with their sites (and each site's latest policy).
 */
export async function getClientsWithSites() {
  const { data, error } = await supabase
    .from("clients")
    .select(
      `
      id, name, external_client_id, is_active,
      sites:client_sites (
        id, client_id, name, country_code, timezone, is_active,
        policies:client_site_policies (
          id, effective_from, standard_daily_hours, standard_weekly_hours,
          daily_overtime_after_hours, overtime_multiplier, holiday_work_multiplier,
          overtime_requires_client_approval, client_approved_leave_billable_hours, break_hours, notes
        )
      )
    `,
    )
    .order("name");

  if (error) throw error;

  return (data || []).map((client) => ({
    ...client,
    sites: (client.sites || [])
      .map((site) => ({
        ...site,
        policies: [...(site.policies || [])].sort((a, b) =>
          b.effective_from.localeCompare(a.effective_from),
        ),
      }))
      .sort((a, b) => a.name.localeCompare(b.name)),
  }));
}

/**
 * Flat list of active sites, labelled "Client – Site", for pickers.
 */
export async function getActiveSites() {
  const { data, error } = await supabase
    .from("client_sites")
    .select("id, name, country_code, timezone, is_active, client:clients (id, name, is_active)")
    .eq("is_active", true);

  if (error) throw error;

  return (data || [])
    .filter((site) => site.client?.is_active !== false)
    .sort((a, b) => siteLabel(a).localeCompare(siteLabel(b)));
}

// Hours of a regular shift at a site on a date: "overtime after" hours plus the break
// (defaults 8 + 1), the same rule the hours calculation uses.
export async function getSiteShiftHours(siteId, date) {
  const { data, error } = await supabase.rpc("client_site_policy_on", {
    p_client_site_id: siteId,
    p_date: date,
  });
  if (error) throw error;

  const policy = Array.isArray(data) ? data[0] : data;
  return (
    Number(policy?.daily_overtime_after_hours ?? 8) + Number(policy?.break_hours ?? 1)
  );
}

export async function createClient({ name, externalClientId }) {
  const { data, error } = await supabase
    .from("clients")
    .insert({ name: name.trim(), external_client_id: externalClientId?.trim() || null })
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function updateClient(clientId, { name, externalClientId, isActive }) {
  const updates = { updated_at: new Date().toISOString() };
  if (name !== undefined) updates.name = name.trim();
  if (externalClientId !== undefined) updates.external_client_id = externalClientId?.trim() || null;
  if (isActive !== undefined) updates.is_active = isActive;

  const { data, error } = await supabase
    .from("clients")
    .update(updates)
    .eq("id", clientId)
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function createSite({ clientId, name, countryCode, timezone }) {
  const { data, error } = await supabase
    .from("client_sites")
    .insert({ client_id: clientId, name: name.trim(), country_code: countryCode, timezone })
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function updateSite(siteId, { name, isActive }) {
  const updates = { updated_at: new Date().toISOString() };
  if (name !== undefined) updates.name = name.trim();
  if (isActive !== undefined) updates.is_active = isActive;

  const { data, error } = await supabase
    .from("client_sites")
    .update(updates)
    .eq("id", siteId)
    .select()
    .single();

  if (error) throw error;
  return data;
}

/**
 * Saves a policy version. Saving with an existing effective date replaces that version.
 */
export async function saveSitePolicy(siteId, policy) {
  const { data, error } = await supabase
    .from("client_site_policies")
    .upsert(
      {
        client_site_id: siteId,
        effective_from: policy.effective_from,
        standard_daily_hours: Number(policy.standard_daily_hours),
        standard_weekly_hours: Number(policy.standard_weekly_hours),
        daily_overtime_after_hours: Number(policy.daily_overtime_after_hours),
        overtime_multiplier: Number(policy.overtime_multiplier),
        holiday_work_multiplier: Number(policy.holiday_work_multiplier),
        overtime_requires_client_approval: Boolean(policy.overtime_requires_client_approval),
        client_approved_leave_billable_hours: Number(policy.client_approved_leave_billable_hours),
        break_hours: Number(policy.break_hours),
        notes: policy.notes?.trim() || null,
        updated_at: new Date().toISOString(),
      },
      { onConflict: "client_site_id,effective_from" },
    )
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function getAssignments({ siteId = null, employeeId = null } = {}) {
  let query = supabase
    .from("employee_assignments")
    .select(
      `
      id, employee_id, client_site_id, effective_from, effective_to, is_billable, notes,
      employee:profiles!employee_assignments_employee_id_fkey (id, full_name, employee_code, verifinity_email),
      site:client_sites (id, name, country_code, client:clients (id, name))
    `,
    )
    .order("effective_from", { ascending: false });

  if (siteId) query = query.eq("client_site_id", siteId);
  if (employeeId) query = query.eq("employee_id", employeeId);

  const { data, error } = await query;
  if (error) throw error;
  return data || [];
}

export async function createAssignment({ employeeId, siteId, effectiveFrom, effectiveTo, isBillable, notes }) {
  const { data, error } = await supabase
    .from("employee_assignments")
    .insert({
      employee_id: employeeId,
      client_site_id: siteId,
      effective_from: effectiveFrom,
      effective_to: effectiveTo || null,
      is_billable: isBillable,
      notes: notes?.trim() || null,
    })
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function endAssignment(assignmentId, effectiveTo) {
  const { data, error } = await supabase
    .from("employee_assignments")
    .update({ effective_to: effectiveTo })
    .eq("id", assignmentId)
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function getAssignableEmployees() {
  const { data, error } = await supabase
    .from("profiles")
    .select("id, full_name, employee_code")
    .eq("is_active", true)
    .order("full_name");

  if (error) throw error;
  return data || [];
}
