import { useEffect, useMemo, useRef, useState } from "react";
import {
  AlertCircle,
  Building2,
  Check,
  CheckCircle2,
  Pencil,
  Plus,
  Power,
  RotateCcw,
  Search,
  Users,
  X,
} from "lucide-react";
import SelectField from "../../components/common/SelectField";
import {
  createDepartment,
  deactivateDepartment,
  getAllDepartments,
  reactivateDepartment,
  updateDepartment,
} from "../../services/employeeService";

const inputStyle = {
  width: "100%",
  minWidth: 0,
  padding: "11px 12px",
  border: "1px solid #cbd5e1",
  borderRadius: 10,
  fontSize: 14,
  boxSizing: "border-box",
  background: "#ffffff",
  color: "#0f172a",
  outline: "none",
};

function StatusBadge({ isActive }) {
  return (
    <span
      style={{
        display: "inline-flex",
        alignItems: "center",
        gap: 6,
        padding: "5px 9px",
        borderRadius: 999,
        background: isActive ? "#dcfce7" : "#f1f5f9",
        color: isActive ? "#166534" : "#64748b",
        fontSize: 11,
        fontWeight: 850,
        whiteSpace: "nowrap",
      }}
    >
      <span
        style={{
          width: 6,
          height: 6,
          borderRadius: 999,
          background: isActive ? "#22c55e" : "#94a3b8",
        }}
      />
      {isActive ? "Active" : "Inactive"}
    </span>
  );
}

function SummaryCard({ icon: Icon, label, value, tone, background }) {
  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        gap: 12,
        minWidth: 0,
        padding: 15,
        border: "1px solid #e2e8f0",
        borderRadius: 15,
        background: "#ffffff",
      }}
    >
      <div
        style={{
          width: 40,
          height: 40,
          borderRadius: 12,
          display: "grid",
          placeItems: "center",
          background,
          color: tone,
          flexShrink: 0,
        }}
      >
        <Icon size={19} />
      </div>
      <div style={{ minWidth: 0 }}>
        <div
          style={{
            color: "#0f172a",
            fontSize: 22,
            fontWeight: 900,
            lineHeight: 1,
          }}
        >
          {value}
        </div>
        <div
          style={{
            marginTop: 5,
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

function formatCreatedDate(value) {
  if (!value) return "-";

  return new Date(value).toLocaleDateString("en-IN", {
    day: "2-digit",
    month: "short",
    year: "numeric",
  });
}

export default function DepartmentsPage() {
  const editInputRef = useRef(null);
  const [departments, setDepartments] = useState([]);
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState("");
  const [newDepartmentName, setNewDepartmentName] = useState("");
  const [editingId, setEditingId] = useState(null);
  const [editingName, setEditingName] = useState("");
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState("all");
  const [errorText, setErrorText] = useState("");
  const [successText, setSuccessText] = useState("");

  useEffect(() => {
    let isMounted = true;

    async function loadInitialDepartments() {
      try {
        const data = await getAllDepartments();
        if (isMounted) setDepartments(data);
      } catch (error) {
        console.error(error);
        if (isMounted) setErrorText(error.message);
      } finally {
        if (isMounted) setLoading(false);
      }
    }

    loadInitialDepartments();

    return () => {
      isMounted = false;
    };
  }, []);

  useEffect(() => {
    if (editingId) editInputRef.current?.focus();
  }, [editingId]);

  const activeDepartments = departments.filter(
    (department) => department.is_active,
  ).length;
  const inactiveDepartments = departments.length - activeDepartments;
  const assignedEmployees = departments.reduce(
    (sum, department) => sum + Number(department.employee_count || 0),
    0,
  );
  const filteredDepartments = useMemo(() => {
    const query = search.trim().toLowerCase();

    return departments.filter((department) => {
      const matchesSearch =
        !query || department.name.toLowerCase().includes(query);
      const matchesStatus =
        statusFilter === "all" ||
        (statusFilter === "active" && department.is_active) ||
        (statusFilter === "inactive" && !department.is_active);

      return matchesSearch && matchesStatus;
    });
  }, [departments, search, statusFilter]);

  function hasDuplicateName(name, excludedId = null) {
    const normalizedName = name.trim().toLowerCase();

    return departments.some(
      (department) =>
        department.id !== excludedId &&
        department.name.trim().toLowerCase() === normalizedName,
    );
  }

  function showError(message) {
    setSuccessText("");
    setErrorText(message);
  }

  function showSuccess(message) {
    setErrorText("");
    setSuccessText(message);
  }

  async function handleCreateDepartment(event) {
    event.preventDefault();

    const name = newDepartmentName.trim();
    if (!name) return;

    if (hasDuplicateName(name)) {
      showError("A department with this name already exists.");
      return;
    }

    setSavingId("new");
    setErrorText("");
    setSuccessText("");

    try {
      const createdDepartment = await createDepartment(name);
      setDepartments((current) =>
        [...current, createdDepartment].sort((first, second) =>
          first.name.localeCompare(second.name),
        ),
      );
      setNewDepartmentName("");
      showSuccess(`${createdDepartment.name} was added to Supabase.`);
    } catch (error) {
      console.error(error);
      showError(error.message);
    } finally {
      setSavingId("");
    }
  }

  function startEditing(department) {
    setEditingId(department.id);
    setEditingName(department.name);
    setErrorText("");
    setSuccessText("");
  }

  function cancelEditing() {
    setEditingId(null);
    setEditingName("");
  }

  async function handleUpdateDepartment(department) {
    const name = editingName.trim();
    if (!name) return;

    if (hasDuplicateName(name, department.id)) {
      showError("A department with this name already exists.");
      return;
    }

    setSavingId(department.id);
    setErrorText("");
    setSuccessText("");

    try {
      const updatedDepartment = await updateDepartment(department.id, {
        name,
        isActive: department.is_active,
      });

      setDepartments((current) =>
        current
          .map((item) =>
            item.id === department.id
              ? { ...item, ...updatedDepartment }
              : item,
          )
          .sort((first, second) => first.name.localeCompare(second.name)),
      );
      cancelEditing();
      showSuccess(`${updatedDepartment.name} was updated in Supabase.`);
    } catch (error) {
      console.error(error);
      showError(error.message);
    } finally {
      setSavingId("");
    }
  }

  async function handleStatusChange(department, shouldActivate) {
    if (
      !shouldActivate &&
      Number(department.employee_count || 0) > 0 &&
      !window.confirm(
        `${department.name} has ${department.employee_count} assigned employee(s). Deactivate it anyway?`,
      )
    ) {
      return;
    }

    setSavingId(department.id);
    setErrorText("");
    setSuccessText("");

    try {
      const updatedDepartment = shouldActivate
        ? await reactivateDepartment(department.id)
        : await deactivateDepartment(department.id);

      setDepartments((current) =>
        current.map((item) =>
          item.id === department.id
            ? { ...item, ...updatedDepartment }
            : item,
        ),
      );
      showSuccess(
        `${updatedDepartment.name} was ${
          shouldActivate ? "reactivated" : "deactivated"
        } in Supabase.`,
      );
    } catch (error) {
      console.error(error);
      showError(error.message);
    } finally {
      setSavingId("");
    }
  }

  function handleEditKeyDown(event, department) {
    if (event.key === "Enter") {
      event.preventDefault();
      handleUpdateDepartment(department);
    }

    if (event.key === "Escape") {
      cancelEditing();
    }
  }

  return (
    <div
      style={{
        width: "100%",
        minWidth: 0,
        paddingBottom: 28,
      }}
    >
      <section
        style={{
          position: "relative",
          overflow: "hidden",
          padding: 27,
          marginBottom: 18,
          borderRadius: 26,
          color: "#ffffff",
          background:
            "radial-gradient(circle at 88% 8%, rgba(14, 165, 233, 0.25), transparent 28%), linear-gradient(135deg, #0f172a 0%, #172554 52%, #0f172a 100%)",
          boxShadow: "0 24px 58px rgba(15, 23, 42, 0.18)",
        }}
      >
        <div
          style={{
            position: "relative",
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: 22,
            flexWrap: "wrap",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 16 }}>
            <div
              style={{
                width: 62,
                height: 62,
                borderRadius: 20,
                background: "linear-gradient(135deg, #2563eb, #06b6d4)",
                display: "grid",
                placeItems: "center",
                boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.25)",
                flexShrink: 0,
              }}
            >
              <Building2 size={27} />
            </div>
            <div>
              <div
                style={{
                  color: "#93c5fd",
                  fontSize: 11,
                  fontWeight: 850,
                  letterSpacing: "0.08em",
                  textTransform: "uppercase",
                }}
              >
                Organization Setup
              </div>
              <h1
                style={{
                  margin: "7px 0 0",
                  fontSize: 31,
                  lineHeight: 1.08,
                  fontWeight: 900,
                  letterSpacing: "-0.04em",
                }}
              >
                Departments
              </h1>
              <p
                style={{
                  margin: "8px 0 0",
                  color: "#cbd5e1",
                  fontSize: 14,
                }}
              >
                Add, rename, activate, and organize employee departments.
              </p>
            </div>
          </div>

          <div
            style={{
              display: "grid",
              gridTemplateColumns: "repeat(2, minmax(110px, 1fr))",
              gap: 9,
            }}
          >
            <div
              style={{
                padding: "11px 13px",
                border: "1px solid rgba(255,255,255,0.14)",
                borderRadius: 13,
                background: "rgba(255,255,255,0.08)",
              }}
            >
              <div style={{ color: "#93c5fd", fontSize: 10, fontWeight: 850 }}>
                TOTAL
              </div>
              <div style={{ marginTop: 3, fontSize: 20, fontWeight: 900 }}>
                {loading ? "—" : departments.length}
              </div>
            </div>
            <div
              style={{
                padding: "11px 13px",
                border: "1px solid rgba(255,255,255,0.14)",
                borderRadius: 13,
                background: "rgba(255,255,255,0.08)",
              }}
            >
              <div style={{ color: "#93c5fd", fontSize: 10, fontWeight: 850 }}>
                ACTIVE
              </div>
              <div style={{ marginTop: 3, fontSize: 20, fontWeight: 900 }}>
                {loading ? "—" : activeDepartments}
              </div>
            </div>
          </div>
        </div>
      </section>

      {errorText && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 9,
            padding: 13,
            marginBottom: 14,
            border: "1px solid #fecaca",
            borderRadius: 13,
            background: "#fef2f2",
            color: "#991b1b",
            fontWeight: 750,
          }}
        >
          <AlertCircle size={18} />
          {errorText}
        </div>
      )}

      {successText && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 9,
            padding: 13,
            marginBottom: 14,
            border: "1px solid #bbf7d0",
            borderRadius: 13,
            background: "#ecfdf5",
            color: "#166534",
            fontWeight: 750,
          }}
        >
          <CheckCircle2 size={18} />
          {successText}
        </div>
      )}

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))",
          gap: 11,
          marginBottom: 16,
        }}
      >
        <SummaryCard
          icon={Building2}
          label="Total Departments"
          value={departments.length}
          tone="#2563eb"
          background="#eff6ff"
        />
        <SummaryCard
          icon={CheckCircle2}
          label="Active Departments"
          value={activeDepartments}
          tone="#15803d"
          background="#f0fdf4"
        />
        <SummaryCard
          icon={Power}
          label="Inactive Departments"
          value={inactiveDepartments}
          tone="#64748b"
          background="#f1f5f9"
        />
        <SummaryCard
          icon={Users}
          label="Assigned Employees"
          value={assignedEmployees}
          tone="#7c3aed"
          background="#f5f3ff"
        />
      </div>

      <form
        onSubmit={handleCreateDepartment}
        style={{
          display: "flex",
          flexWrap: "wrap",
          gap: 12,
          alignItems: "end",
          padding: 18,
          marginBottom: 16,
          border: "1px solid #dbeafe",
          borderRadius: 18,
          background: "linear-gradient(135deg, #eff6ff, #f8fafc)",
          boxShadow: "0 14px 32px rgba(37, 99, 235, 0.06)",
        }}
      >
        <div style={{ flex: "1 1 320px", minWidth: 0 }}>
          <label
            style={{
              display: "block",
              marginBottom: 7,
              color: "#334155",
              fontSize: 12,
              fontWeight: 850,
            }}
          >
            QUICK ADD DEPARTMENT
          </label>
          <input
            style={inputStyle}
            value={newDepartmentName}
            onChange={(event) => setNewDepartmentName(event.target.value)}
            placeholder="Example: Customer Success"
            maxLength={80}
          />
        </div>

        <button
          type="submit"
          disabled={Boolean(savingId) || !newDepartmentName.trim()}
          style={{
            display: "inline-flex",
            alignItems: "center",
            justifyContent: "center",
            gap: 8,
            minHeight: 42,
            padding: "10px 15px",
            border: 0,
            borderRadius: 11,
            background: "#2563eb",
            color: "#ffffff",
            cursor:
              savingId || !newDepartmentName.trim()
                ? "not-allowed"
                : "pointer",
            opacity:
              savingId || !newDepartmentName.trim() ? 0.65 : 1,
            fontWeight: 850,
            whiteSpace: "nowrap",
          }}
        >
          <Plus size={17} />
          {savingId === "new" ? "Adding..." : "Add Department"}
        </button>
      </form>

      <section
        style={{
          minWidth: 0,
          border: "1px solid #e2e8f0",
          borderRadius: 20,
          background: "#ffffff",
          overflow: "hidden",
          boxShadow: "0 16px 38px rgba(15, 23, 42, 0.045)",
        }}
      >
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: 14,
            flexWrap: "wrap",
            padding: 18,
            borderBottom: "1px solid #e2e8f0",
          }}
        >
          <div>
            <h2
              style={{
                margin: 0,
                color: "#0f172a",
                fontSize: 17,
                fontWeight: 900,
              }}
            >
              Department Directory
            </h2>
            <p
              style={{
                margin: "5px 0 0",
                color: "#64748b",
                fontSize: 12,
              }}
            >
              Click Edit to rename a department directly in the table.
            </p>
          </div>

          <div
            style={{
              display: "flex",
              gap: 9,
              flex: "1 1 420px",
              justifyContent: "flex-end",
              flexWrap: "wrap",
            }}
          >
            <label
              style={{
                display: "flex",
                alignItems: "center",
                gap: 8,
                flex: "1 1 230px",
                maxWidth: 360,
                padding: "0 11px",
                border: "1px solid #cbd5e1",
                borderRadius: 10,
                color: "#64748b",
              }}
            >
              <Search size={16} />
              <input
                value={search}
                onChange={(event) => setSearch(event.target.value)}
                placeholder="Search departments"
                style={{
                  width: "100%",
                  padding: "10px 0",
                  border: 0,
                  outline: 0,
                  background: "transparent",
                  color: "#0f172a",
                }}
              />
            </label>
            <SelectField
              value={statusFilter}
              onChange={(event) => setStatusFilter(event.target.value)}
              wrapperStyle={{ width: 180, flex: "0 0 auto" }}
              style={{
                padding: "10px 11px",
                border: "1px solid #cbd5e1",
                borderRadius: 10,
                background: "#ffffff",
                color: "#0f172a",
                fontWeight: 700,
              }}
            >
              <option value="all">All statuses</option>
              <option value="active">Active only</option>
              <option value="inactive">Inactive only</option>
            </SelectField>
          </div>
        </div>

        <div style={{ overflowX: "auto" }}>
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
                  background: "#f8fafc",
                  color: "#64748b",
                  textAlign: "left",
                  fontSize: 11,
                  letterSpacing: "0.04em",
                  textTransform: "uppercase",
                }}
              >
                <th style={{ width: "32%", padding: "12px 15px" }}>
                  Department
                </th>
                <th style={{ width: "18%", padding: "12px 15px" }}>
                  Employees
                </th>
                <th style={{ width: "15%", padding: "12px 15px" }}>Status</th>
                <th style={{ width: "17%", padding: "12px 15px" }}>Created</th>
                <th
                  style={{
                    width: "18%",
                    padding: "12px 15px",
                    textAlign: "right",
                  }}
                >
                  Actions
                </th>
              </tr>
            </thead>
            <tbody>
              {loading ? (
                <tr>
                  <td colSpan="5" style={{ padding: 24, color: "#64748b" }}>
                    Loading departments from Supabase...
                  </td>
                </tr>
              ) : filteredDepartments.length === 0 ? (
                <tr>
                  <td
                    colSpan="5"
                    style={{
                      padding: 28,
                      color: "#64748b",
                      textAlign: "center",
                    }}
                  >
                    No departments match the selected filters.
                  </td>
                </tr>
              ) : (
                filteredDepartments.map((department) => {
                  const isEditing = editingId === department.id;
                  const isSaving = savingId === department.id;

                  return (
                    <tr
                      key={department.id}
                      style={{
                        borderTop: "1px solid #e2e8f0",
                        background: isEditing ? "#f8fbff" : "#ffffff",
                      }}
                    >
                      <td style={{ padding: "11px 15px" }}>
                        {isEditing ? (
                          <input
                            ref={editInputRef}
                            style={inputStyle}
                            value={editingName}
                            maxLength={80}
                            onChange={(event) =>
                              setEditingName(event.target.value)
                            }
                            onKeyDown={(event) =>
                              handleEditKeyDown(event, department)
                            }
                          />
                        ) : (
                          <div
                            style={{
                              display: "flex",
                              alignItems: "center",
                              gap: 10,
                              minWidth: 0,
                            }}
                          >
                            <div
                              style={{
                                width: 34,
                                height: 34,
                                borderRadius: 10,
                                background: "#eff6ff",
                                color: "#2563eb",
                                display: "grid",
                                placeItems: "center",
                                flexShrink: 0,
                              }}
                            >
                              <Building2 size={16} />
                            </div>
                            <span
                              style={{
                                color: "#0f172a",
                                fontWeight: 850,
                                overflowWrap: "anywhere",
                              }}
                            >
                              {department.name}
                            </span>
                          </div>
                        )}
                      </td>
                      <td style={{ padding: "11px 15px", color: "#475569" }}>
                        <div style={{ fontWeight: 850, color: "#0f172a" }}>
                          {department.employee_count || 0}
                        </div>
                        <div
                          style={{
                            marginTop: 3,
                            color: "#64748b",
                            fontSize: 11,
                          }}
                        >
                          {department.active_employee_count || 0} active
                        </div>
                      </td>
                      <td style={{ padding: "11px 15px" }}>
                        <StatusBadge isActive={department.is_active} />
                      </td>
                      <td style={{ padding: "11px 15px", color: "#64748b" }}>
                        {formatCreatedDate(department.created_at)}
                      </td>
                      <td
                        style={{
                          padding: "11px 15px",
                          textAlign: "right",
                        }}
                      >
                        <div
                          style={{
                            display: "inline-flex",
                            alignItems: "center",
                            justifyContent: "flex-end",
                            gap: 7,
                          }}
                        >
                          {isEditing ? (
                            <>
                              <button
                                type="button"
                                title="Save department"
                                disabled={isSaving || !editingName.trim()}
                                onClick={() =>
                                  handleUpdateDepartment(department)
                                }
                                style={{
                                  width: 34,
                                  height: 34,
                                  border: 0,
                                  borderRadius: 9,
                                  background: "#16a34a",
                                  color: "#ffffff",
                                  display: "grid",
                                  placeItems: "center",
                                  cursor:
                                    isSaving || !editingName.trim()
                                      ? "not-allowed"
                                      : "pointer",
                                  opacity:
                                    isSaving || !editingName.trim() ? 0.6 : 1,
                                }}
                              >
                                <Check size={16} />
                              </button>
                              <button
                                type="button"
                                title="Cancel editing"
                                disabled={isSaving}
                                onClick={cancelEditing}
                                style={{
                                  width: 34,
                                  height: 34,
                                  border: "1px solid #cbd5e1",
                                  borderRadius: 9,
                                  background: "#ffffff",
                                  color: "#475569",
                                  display: "grid",
                                  placeItems: "center",
                                  cursor: "pointer",
                                }}
                              >
                                <X size={16} />
                              </button>
                            </>
                          ) : (
                            <>
                              <button
                                type="button"
                                title="Edit department"
                                disabled={Boolean(savingId)}
                                onClick={() => startEditing(department)}
                                style={{
                                  width: 34,
                                  height: 34,
                                  border: "1px solid #cbd5e1",
                                  borderRadius: 9,
                                  background: "#ffffff",
                                  color: "#334155",
                                  display: "grid",
                                  placeItems: "center",
                                  cursor: savingId
                                    ? "not-allowed"
                                    : "pointer",
                                }}
                              >
                                <Pencil size={15} />
                              </button>
                              <button
                                type="button"
                                title={
                                  department.is_active
                                    ? "Deactivate department"
                                    : "Reactivate department"
                                }
                                disabled={Boolean(savingId)}
                                onClick={() =>
                                  handleStatusChange(
                                    department,
                                    !department.is_active,
                                  )
                                }
                                style={{
                                  width: 34,
                                  height: 34,
                                  border: `1px solid ${
                                    department.is_active
                                      ? "#fecaca"
                                      : "#bbf7d0"
                                  }`,
                                  borderRadius: 9,
                                  background: department.is_active
                                    ? "#fef2f2"
                                    : "#f0fdf4",
                                  color: department.is_active
                                    ? "#dc2626"
                                    : "#15803d",
                                  display: "grid",
                                  placeItems: "center",
                                  cursor: savingId
                                    ? "not-allowed"
                                    : "pointer",
                                }}
                              >
                                {isSaving ? (
                                  "…"
                                ) : department.is_active ? (
                                  <Power size={15} />
                                ) : (
                                  <RotateCcw size={15} />
                                )}
                              </button>
                            </>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </section>
    </div>
  );
}
