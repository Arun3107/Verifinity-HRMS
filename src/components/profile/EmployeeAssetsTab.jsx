import { useEffect, useMemo, useState } from "react";
import {
  AlertCircle,
  CheckCircle2,
  Laptop,
  Pencil,
  Plus,
  Save,
  X,
} from "lucide-react";
import SelectField from "../common/SelectField";
import { SectionSkeleton } from "../common/LoadingSkeleton";
import {
  DEFAULT_ASSET_TYPES,
  getMyAssets,
  saveMyAsset,
} from "../../services/assetService";

const CUSTOM_ASSET_TYPE = "__custom__";

const inputStyle = {
  width: "100%",
  minHeight: 44,
  padding: "10px 12px",
  border: "1px solid #d9e0ea",
  borderRadius: 11,
  fontSize: 14,
  boxSizing: "border-box",
  background: "#ffffff",
  color: "#0f172a",
  outline: "none",
  colorScheme: "light",
};

const labelStyle = {
  display: "block",
  marginBottom: 6,
  color: "#475569",
  fontSize: 12,
  fontWeight: 800,
};

function emptyForm() {
  return {
    id: null,
    assetTypeSelection: "Laptop",
    customAssetType: "",
    make: "",
    serialNumber: "",
    issuedDate: "",
    condition: "new",
  };
}

function formatDate(value) {
  if (!value) return "-";

  return new Intl.DateTimeFormat("en-IN", {
    day: "2-digit",
    month: "short",
    year: "numeric",
  }).format(new Date(`${value}T00:00:00`));
}

function Message({ type, children }) {
  const isError = type === "error";
  const Icon = isError ? AlertCircle : CheckCircle2;

  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 9,
        padding: "11px 13px",
        marginBottom: 14,
        border: `1px solid ${isError ? "#fecaca" : "#bbf7d0"}`,
        borderRadius: 11,
        background: isError ? "#fef2f2" : "#ecfdf5",
        color: isError ? "#991b1b" : "#166534",
        fontSize: 13,
        fontWeight: 700,
      }}
    >
      <Icon size={17} />
      {children}
    </div>
  );
}

export default function EmployeeAssetsTab({ employeeId, readOnly = false }) {
  const [assets, setAssets] = useState([]);
  const [form, setForm] = useState(emptyForm);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [errorText, setErrorText] = useState("");
  const [successText, setSuccessText] = useState("");

  const today = useMemo(() => new Date().toISOString().slice(0, 10), []);

  useEffect(() => {
    let isMounted = true;

    async function loadAssets() {
      if (!employeeId) return;

      try {
        const data = await getMyAssets(employeeId);
        if (isMounted) setAssets(data);
      } catch (error) {
        console.error(error);
        if (isMounted) setErrorText(error.message);
      } finally {
        if (isMounted) setLoading(false);
      }
    }

    loadAssets();

    return () => {
      isMounted = false;
    };
  }, [employeeId]);

  function updateField(field, value) {
    setForm((current) => ({ ...current, [field]: value }));
  }

  function resetForm() {
    setForm(emptyForm());
    setErrorText("");
  }

  function editAsset(asset) {
    const isDefaultType = DEFAULT_ASSET_TYPES.includes(asset.asset_type);

    setForm({
      id: asset.id,
      assetTypeSelection: isDefaultType
        ? asset.asset_type
        : CUSTOM_ASSET_TYPE,
      customAssetType: isDefaultType ? "" : asset.asset_type,
      make: asset.make,
      serialNumber: asset.serial_number,
      issuedDate: asset.issued_date,
      condition: asset.asset_condition,
    });
    setErrorText("");
    setSuccessText("");
  }

  async function handleSave() {
    if (readOnly) return;

    const assetType =
      form.assetTypeSelection === CUSTOM_ASSET_TYPE
        ? form.customAssetType.trim()
        : form.assetTypeSelection;

    setErrorText("");
    setSuccessText("");

    if (
      !assetType ||
      !form.make.trim() ||
      !form.serialNumber.trim() ||
      !form.issuedDate ||
      !form.condition
    ) {
      setErrorText("Complete all asset details before saving.");
      return;
    }

    setSaving(true);

    try {
      const savedAsset = await saveMyAsset({
        id: form.id,
        assetType,
        make: form.make.trim(),
        serialNumber: form.serialNumber.trim(),
        issuedDate: form.issuedDate,
        condition: form.condition,
      });

      setAssets((current) => {
        const withoutSaved = current.filter(
          (asset) => asset.id !== savedAsset.id,
        );

        return [savedAsset, ...withoutSaved].sort((first, second) =>
          second.issued_date.localeCompare(first.issued_date),
        );
      });
      setForm(emptyForm());
      setSuccessText(
        form.id
          ? "Asset changes saved. Submit them for HR review."
          : "Asset added. Submit it for HR review.",
      );
    } catch (error) {
      console.error(error);
      setErrorText(error.message);
    } finally {
      setSaving(false);
    }
  }

  return (
    <div>
      {errorText && <Message type="error">{errorText}</Message>}
      {successText && <Message type="success">{successText}</Message>}

      {!readOnly && (
        <div
          style={{
            padding: 16,
            marginBottom: 18,
            border: "1px solid #dbeafe",
            borderRadius: 16,
            background: "linear-gradient(135deg, #f8fafc, #eff6ff)",
          }}
        >
        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: 12,
            marginBottom: 15,
          }}
        >
          <div>
            <div style={{ color: "#0f172a", fontWeight: 850 }}>
              {form.id ? "Edit asset" : "Add an issued asset"}
            </div>
            <div style={{ marginTop: 3, color: "#64748b", fontSize: 12 }}>
              Add company equipment currently issued to you.
            </div>
          </div>

          {form.id && (
            <button
              type="button"
              onClick={resetForm}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 6,
                padding: "8px 10px",
                border: "1px solid #cbd5e1",
                borderRadius: 9,
                background: "#ffffff",
                color: "#475569",
                cursor: "pointer",
                fontSize: 12,
                fontWeight: 750,
              }}
            >
              <X size={14} />
              Cancel edit
            </button>
          )}
        </div>

        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))",
            gap: 13,
          }}
        >
          <div>
            <label style={labelStyle}>Asset *</label>
            <SelectField
              value={form.assetTypeSelection}
              onChange={(event) =>
                updateField("assetTypeSelection", event.target.value)
              }
              style={inputStyle}
            >
              {DEFAULT_ASSET_TYPES.map((assetType) => (
                <option key={assetType} value={assetType}>
                  {assetType}
                </option>
              ))}
              <option value={CUSTOM_ASSET_TYPE}>Add new asset type</option>
            </SelectField>
          </div>

          {form.assetTypeSelection === CUSTOM_ASSET_TYPE && (
            <div>
              <label style={labelStyle}>New asset type *</label>
              <input
                value={form.customAssetType}
                onChange={(event) =>
                  updateField("customAssetType", event.target.value)
                }
                placeholder="For example, Headset"
                maxLength={80}
                style={inputStyle}
              />
            </div>
          )}

          <div>
            <label style={labelStyle}>Make *</label>
            <input
              value={form.make}
              onChange={(event) => updateField("make", event.target.value)}
              placeholder="For example, Dell"
              maxLength={120}
              style={inputStyle}
            />
          </div>

          <div>
            <label style={labelStyle}>Serial number *</label>
            <input
              value={form.serialNumber}
              onChange={(event) =>
                updateField("serialNumber", event.target.value)
              }
              maxLength={120}
              style={inputStyle}
            />
          </div>

          <div>
            <label style={labelStyle}>Date issued *</label>
            <input
              type="date"
              value={form.issuedDate}
              max={today}
              onChange={(event) =>
                updateField("issuedDate", event.target.value)
              }
              onClick={(event) => event.currentTarget.showPicker?.()}
              style={{ ...inputStyle, cursor: "pointer" }}
            />
          </div>

          <div>
            <label style={labelStyle}>Condition *</label>
            <SelectField
              value={form.condition}
              onChange={(event) =>
                updateField("condition", event.target.value)
              }
              style={inputStyle}
            >
              <option value="new">New</option>
              <option value="used">Used</option>
            </SelectField>
          </div>
        </div>

        <div
          style={{
            display: "flex",
            justifyContent: "flex-end",
            marginTop: 15,
          }}
        >
          <button
            type="button"
            disabled={saving}
            onClick={handleSave}
            style={{
              display: "inline-flex",
              alignItems: "center",
              justifyContent: "center",
              gap: 8,
              minWidth: 132,
              padding: "10px 15px",
              border: 0,
              borderRadius: 10,
              background: "#2563eb",
              color: "#ffffff",
              cursor: saving ? "not-allowed" : "pointer",
              opacity: saving ? 0.7 : 1,
              fontWeight: 800,
            }}
          >
            {form.id ? <Save size={16} /> : <Plus size={16} />}
            {saving ? "Saving..." : form.id ? "Save changes" : "Add asset"}
          </button>
        </div>
        </div>
      )}

      <div
        style={{
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
          marginBottom: 10,
        }}
      >
        <div style={{ color: "#0f172a", fontSize: 15, fontWeight: 850 }}>
          {readOnly ? "Employee assets" : "My issued assets"}
        </div>
        <div style={{ color: "#64748b", fontSize: 12, fontWeight: 700 }}>
          {assets.length} {assets.length === 1 ? "asset" : "assets"}
        </div>
      </div>

      {loading ? (
        <SectionSkeleton rows={3} compact />
      ) : assets.length === 0 ? (
        <div
          style={{
            display: "grid",
            placeItems: "center",
            gap: 9,
            padding: 30,
            border: "1px dashed #cbd5e1",
            borderRadius: 14,
            background: "#f8fafc",
            color: "#64748b",
            textAlign: "center",
          }}
        >
          <Laptop size={28} color="#94a3b8" />
          <div style={{ fontSize: 13, fontWeight: 700 }}>
            No assets added yet.
          </div>
        </div>
      ) : (
        <div style={{ overflowX: "auto", borderRadius: 13 }}>
          <table
            style={{
              width: "100%",
              minWidth: 760,
              borderCollapse: "collapse",
              tableLayout: "fixed",
              fontSize: 13,
            }}
          >
            <thead>
              <tr style={{ background: "#f1f5f9", color: "#475569" }}>
                {[
                  ["Asset", "18%"],
                  ["Make", "18%"],
                  ["Serial Number", "25%"],
                  ["Date Issued", "17%"],
                  ["Condition", "12%"],
                  ["Review", "12%"],
                  ...(readOnly ? [] : [["", "10%"]]),
                ].map(([label, width]) => (
                  <th
                    key={label || "actions"}
                    style={{
                      width,
                      padding: "11px 12px",
                      borderBottom: "1px solid #dbe3ee",
                      textAlign: label ? "left" : "right",
                      fontSize: 11,
                      letterSpacing: "0.04em",
                      textTransform: "uppercase",
                    }}
                  >
                    {label}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {assets.map((asset) => (
                <tr key={asset.id} style={{ color: "#334155" }}>
                  <td style={cellStyle}>{asset.asset_type}</td>
                  <td style={cellStyle}>{asset.make}</td>
                  <td title={asset.serial_number} style={cellStyle}>
                    <div
                      style={{
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                    >
                      {asset.serial_number}
                    </div>
                  </td>
                  <td style={cellStyle}>{formatDate(asset.issued_date)}</td>
                  <td style={cellStyle}>
                    <span
                      style={{
                        display: "inline-flex",
                        padding: "4px 8px",
                        borderRadius: 999,
                        background:
                          asset.asset_condition === "new"
                            ? "#ecfdf5"
                            : "#f1f5f9",
                        color:
                          asset.asset_condition === "new"
                            ? "#166534"
                            : "#475569",
                        fontSize: 11,
                        fontWeight: 800,
                        textTransform: "capitalize",
                      }}
                    >
                      {asset.asset_condition}
                    </span>
                  </td>
                  <td style={cellStyle}>
                    <span
                      style={{
                        display: "inline-flex",
                        padding: "4px 8px",
                        borderRadius: 999,
                        background:
                          asset.review_status === "approved"
                            ? "#ecfdf5"
                            : asset.review_status === "changes_requested"
                              ? "#fff7ed"
                              : "#eff6ff",
                        color:
                          asset.review_status === "approved"
                            ? "#166534"
                            : asset.review_status === "changes_requested"
                              ? "#9a3412"
                              : "#1d4ed8",
                        fontSize: 11,
                        fontWeight: 800,
                        textTransform: "capitalize",
                      }}
                    >
                      {(asset.review_status || "approved").replaceAll(
                        "_",
                        " ",
                      )}
                    </span>
                  </td>
                  {!readOnly && (
                    <td style={{ ...cellStyle, textAlign: "right" }}>
                      <button
                        type="button"
                        onClick={() => editAsset(asset)}
                        style={{
                          display: "inline-flex",
                          alignItems: "center",
                          gap: 5,
                          padding: "7px 9px",
                          border: "1px solid #bfdbfe",
                          borderRadius: 8,
                          background: "#eff6ff",
                          color: "#1d4ed8",
                          cursor: "pointer",
                          fontSize: 11,
                          fontWeight: 800,
                        }}
                      >
                        <Pencil size={13} />
                        Edit
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}

const cellStyle = {
  padding: "12px",
  borderBottom: "1px solid #e2e8f0",
  verticalAlign: "middle",
};
