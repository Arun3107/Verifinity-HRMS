import { supabase } from "./supabaseClient";

export const DEFAULT_ASSET_TYPES = [
  "Laptop",
  "Mouse",
  "Keyboard",
  "Monitor",
];

export async function getMyAssets(employeeId) {
  const { data, error } = await supabase
    .from("employee_assets")
    .select(
      "id, asset_type, make, serial_number, issued_date, asset_condition, review_status, supersedes_asset_id, created_at, updated_at",
    )
    .eq("employee_id", employeeId)
    .in("review_status", ["approved", "pending", "changes_requested"])
    .order("issued_date", { ascending: false })
    .order("created_at", { ascending: false });

  if (error) throw error;

  const pendingRows = (data || []).filter((asset) =>
    ["pending", "changes_requested"].includes(asset.review_status),
  );
  const supersededIds = new Set(
    pendingRows.map((asset) => asset.supersedes_asset_id).filter(Boolean),
  );

  return (data || []).filter(
    (asset) =>
      asset.review_status !== "approved" || !supersededIds.has(asset.id),
  );
}

export async function saveMyAsset(payload) {
  const { data, error } = await supabase.rpc("save_own_employee_asset", {
    p_asset_type: payload.assetType,
    p_make: payload.make,
    p_serial_number: payload.serialNumber,
    p_issued_date: payload.issuedDate,
    p_asset_condition: payload.condition,
    p_asset_id: payload.id || null,
  });

  if (error) throw error;

  const asset = Array.isArray(data) ? data[0] : data;

  if (!asset) {
    throw new Error("Asset could not be saved.");
  }

  return asset;
}
