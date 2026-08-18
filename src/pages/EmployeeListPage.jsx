import { useEffect, useState } from "react";
import { useNavigate, useSearchParams } from "react-router-dom";
import {
  Search,
  Plus,
  Eye,
  Users,
  UserCheck,
  Clock,
  CheckCircle2,
} from "lucide-react";
import SelectField from "../components/common/SelectField";
import { TableSkeletonRows } from "../components/common/LoadingSkeleton";
import { LeavePage } from "../components/leave/LeaveManagementUI";
import { getEmployees } from "../services/employeeService";
import { useAuth } from "../hooks/useAuth";

export default function EmployeeListPage() {
  const navigate = useNavigate();
  const { role } = useAuth();
  const [searchParams] = useSearchParams();
  const [employees, setEmployees] = useState([]);
  const [search, setSearch] = useState("");
  const [loading, setLoading] = useState(true);
  const [onboardingFilter, setOnboardingFilter] = useState("all");
  const [viewMode, setViewMode] = useState(
    searchParams.get("view") === "pending" ? "pending" : "all",
  );

  useEffect(() => {
    async function loadEmployees() {
      try {
        const data = await getEmployees();
        setEmployees(data);
      } catch (err) {
        console.error(err);
      } finally {
        setLoading(false);
      }
    }

    loadEmployees();
  }, []);

  function getOnboardingLabel(status) {
    if (status === "submitted") return "Submitted";
    if (status === "approved") return "Approved";
    if (status === "changes_requested") return "Changes Requested";
    if (status === "rejected") return "Rejected";
    return "Invited";
  }

  function getOnboardingBadgeStyle(status) {
    const base = {
      display: "inline-flex",
      alignItems: "center",
      borderRadius: 999,
      padding: "4px 10px",
      fontSize: 12,
      fontWeight: 700,
    };

    if (status === "submitted") {
      return { ...base, background: "#dbeafe", color: "#1d4ed8" };
    }

    if (status === "approved") {
      return { ...base, background: "#dcfce7", color: "#166534" };
    }

    if (status === "changes_requested") {
      return { ...base, background: "#ffedd5", color: "#9a3412" };
    }

    if (status === "rejected") {
      return { ...base, background: "#fee2e2", color: "#991b1b" };
    }

    return { ...base, background: "#fef3c7", color: "#92400e" };
  }

  const filtered = employees
    .filter((employee) => {
      const matchesSearch =
        `${employee.employee_code || ""} ${employee.full_name} ${employee.verifinity_email}`
          .toLowerCase()
          .includes(search.toLowerCase());

      const matchesOnboarding =
        onboardingFilter === "all" ||
        (employee.onboarding_status || "invited") === onboardingFilter;

      const matchesView =
        viewMode === "all" || employee.onboarding_status === "submitted";

      return matchesSearch && matchesOnboarding && matchesView;
    })
    .sort((firstEmployee, secondEmployee) => {
      const firstEmployeeCode = firstEmployee.employee_code?.trim();
      const secondEmployeeCode = secondEmployee.employee_code?.trim();

      if (!firstEmployeeCode) return secondEmployeeCode ? 1 : 0;
      if (!secondEmployeeCode) return -1;

      return firstEmployeeCode.localeCompare(secondEmployeeCode, undefined, {
        numeric: true,
        sensitivity: "base",
      });
    });

  const totalEmployees = employees.length;
  const activeEmployees = employees.filter(
    (employee) => employee.is_active,
  ).length;
  const submittedEmployees = employees.filter(
    (employee) => employee.onboarding_status === "submitted",
  ).length;
  const approvedEmployees = employees.filter(
    (employee) => employee.onboarding_status === "approved",
  ).length;

  const statCards = [
    {
      label: "Total employees",
      value: totalEmployees,
      icon: Users,
      tone: "#2563eb",
      bg: "#eff6ff",
    },
    {
      label: "Active employees",
      value: activeEmployees,
      icon: UserCheck,
      tone: "#16a34a",
      bg: "#f0fdf4",
    },
    {
      label: "Submitted profiles",
      value: submittedEmployees,
      icon: Clock,
      tone: "#d97706",
      bg: "#fffbeb",
    },
    {
      label: "Approved profiles",
      value: approvedEmployees,
      icon: CheckCircle2,
      tone: "#0f766e",
      bg: "#ecfdf5",
    },
  ];

  return (
    <LeavePage
      icon={Users}
      title="Employees"
      description="Manage employee records, onboarding status, and profile reviews."
      headerContent={["admin", "hr"].includes(role) ? (
        <button
          type="button"
          onClick={() => navigate("/employees/new")}
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 8,
            background: "#ffffff",
            color: "#1d4ed8",
            border: "1px solid rgba(255,255,255,0.28)",
            borderRadius: 12,
            padding: "11px 16px",
            cursor: "pointer",
            fontWeight: 850,
            boxShadow: "0 12px 28px rgba(15,23,42,0.16)",
          }}
        >
          <Plus size={18} />
          Add Employee
        </button>
      ) : null}
    >

      <div
        style={{
          display: "inline-flex",
          alignSelf: "flex-start",
          gap: 6,
          padding: 6,
          borderRadius: 14,
          border: "1px solid #e2e8f0",
          background: "#ffffff",
          marginBottom: 16,
          boxShadow: "0 8px 24px rgba(15,23,42,0.05)",
        }}
      >
        {[
          { id: "all", label: `All Employees (${totalEmployees})` },
          {
            id: "pending",
            label: `Pending Approval (${submittedEmployees})`,
          },
        ].map((tab) => {
          const isActive = viewMode === tab.id;

          return (
            <button
              key={tab.id}
              type="button"
              onClick={() => {
                setViewMode(tab.id);
                setOnboardingFilter("all");
              }}
              style={{
                border: isActive
                  ? "1px solid #bfdbfe"
                  : "1px solid transparent",
                borderRadius: 10,
                padding: "10px 14px",
                background: isActive ? "#eff6ff" : "transparent",
                color: isActive ? "#1d4ed8" : "#475569",
                fontWeight: 800,
                cursor: "pointer",
              }}
            >
              {tab.label}
            </button>
          );
        })}
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns:
            "repeat(auto-fit, minmax(min(100%, 190px), 1fr))",
          gap: 11,
          marginBottom: 16,
        }}
      >
        {statCards.map((card) => {
          const Icon = card.icon;

          return (
            <div
              key={card.label}
              style={{
                background: "white",
                border: "1px solid #e2e8f0",
                borderRadius: 16,
                padding: 15,
                boxShadow: "0 8px 24px rgba(15,23,42,0.045)",
              }}
            >
              <div
                style={{
                  display: "flex",
                  justifyContent: "space-between",
                  alignItems: "center",
                  gap: 12,
                }}
              >
                <div>
                  <p
                    style={{
                      margin: 0,
                      color: "#64748b",
                      fontSize: 11,
                      fontWeight: 700,
                    }}
                  >
                    {card.label}
                  </p>
                  <p
                    style={{
                      margin: "8px 0 0",
                      color: "#0f172a",
                      fontSize: 23,
                      fontWeight: 900,
                      letterSpacing: "-0.03em",
                    }}
                  >
                    {card.value}
                  </p>
                </div>

                <div
                  style={{
                    width: 40,
                    height: 40,
                    borderRadius: 11,
                    background: card.bg,
                    color: card.tone,
                    display: "grid",
                    placeItems: "center",
                  }}
                >
                  <Icon size={21} />
                </div>
              </div>
            </div>
          );
        })}
      </div>

      <div
        style={{
          background: "white",
          padding: 18,
          borderRadius: 20,
          border: "1px solid #e2e8f0",
          boxShadow: "0 12px 32px rgba(15,23,42,0.06)",
          marginBottom: 16,
        }}
      >
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 11,
            marginBottom: 14,
          }}
        >
          <div
            style={{
              width: 38,
              height: 38,
              display: "grid",
              placeItems: "center",
              borderRadius: 11,
              background: "#eff6ff",
              color: "#2563eb",
            }}
          >
            <Search size={18} />
          </div>
          <div>
            <div style={{ color: "#0f172a", fontSize: 14, fontWeight: 900 }}>
              Employee Filters
            </div>
            <div style={{ marginTop: 3, color: "#64748b", fontSize: 11 }}>
              Search the directory or filter by onboarding status.
            </div>
          </div>
        </div>
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 12,
          }}
        >
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 10,
              flex: 1,
              minHeight: 44,
              padding: "0 14px",
              border: "1px solid #e5e7eb",
              borderRadius: 12,
              color: "#94a3b8",
              background: "#f8fafc",
            }}
          >
            <Search size={18} />
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search employees..."
              style={{
                border: "none",
                outline: "none",
                width: "100%",
                background: "transparent",
                color: "#0f172a",
                fontSize: 14,
              }}
            />
          </div>

          <SelectField
            value={onboardingFilter}
            onChange={(e) => setOnboardingFilter(e.target.value)}
            wrapperStyle={{ width: 220, flex: "0 0 auto" }}
            style={{
              border: "1px solid #e5e7eb",
              borderRadius: 12,
              padding: "11px 12px",
              background: "white",
              color: "#111827",
              minHeight: 44,
              fontWeight: 600,
            }}
          >
            <option value="all">All onboarding</option>
            <option value="invited">Invited</option>
            <option value="submitted">Submitted</option>
            <option value="changes_requested">Changes Requested</option>
            <option value="approved">Approved</option>
            <option value="rejected">Rejected</option>
          </SelectField>
        </div>
      </div>

      <div
        style={{
          background: "white",
          borderRadius: 20,
          overflow: "hidden",
          border: "1px solid #e2e8f0",
          boxShadow: "0 12px 32px rgba(15,23,42,0.06)",
        }}
      >
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: 12,
            padding: "17px 18px",
            borderBottom: "1px solid #e2e8f0",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 11 }}>
            <div
              style={{
                width: 38,
                height: 38,
                display: "grid",
                placeItems: "center",
                borderRadius: 11,
                background: "#eff6ff",
                color: "#2563eb",
              }}
            >
              <Users size={18} />
            </div>
            <div>
              <div style={{ color: "#0f172a", fontSize: 14, fontWeight: 900 }}>
                Employee Directory
              </div>
              <div style={{ marginTop: 3, color: "#64748b", fontSize: 11 }}>
                Open an employee record to view or update details.
              </div>
            </div>
          </div>
          <span
            style={{
              padding: "5px 9px",
              borderRadius: 999,
              background: "#eff6ff",
              color: "#1d4ed8",
              fontSize: 11,
              fontWeight: 850,
            }}
          >
            {filtered.length} record{filtered.length === 1 ? "" : "s"}
          </span>
        </div>
        <div style={{ overflowX: "auto" }}>
          <table
            style={{
              width: "100%",
              minWidth: 980,
              borderCollapse: "collapse",
              fontSize: 13,
            }}
          >
          <thead>
            <tr
              style={{
                background: "#f8fafc",
                textAlign: "left",
                color: "#64748b",
                fontSize: 12,
                letterSpacing: "0.04em",
                textTransform: "uppercase",
              }}
            >
              <th style={{ padding: "14px 16px" }}>Emp ID</th>
              <th style={{ padding: "14px 16px" }}>Name</th>
              <th style={{ padding: "14px 16px" }}>Email</th>
              <th style={{ padding: "14px 16px" }}>Designation</th>
              <th style={{ padding: "14px 16px" }}>Employment</th>
              <th style={{ padding: "14px 16px" }}>Onboarding</th>
              <th style={{ padding: "14px 16px" }}>Action</th>
            </tr>
          </thead>

          <tbody>
            {loading ? (
              <TableSkeletonRows rows={6} columns={7} />
            ) : filtered.length === 0 ? (
              <tr>
                <td
                  colSpan="7"
                  style={{ padding: 28, color: "#64748b", textAlign: "center" }}
                >
                  No employees found for the selected filter.
                </td>
              </tr>
            ) : (
              filtered.map((employee) => (
                <tr
                  key={employee.id}
                  onClick={() => navigate(`/employees/${employee.id}`)}
                  style={{
                    borderTop: "1px solid #f1f5f9",
                    cursor: "pointer",
                    color: "#334155",
                    background:
                      employee.onboarding_status === "submitted"
                        ? "#f8fbff"
                        : "#ffffff",
                  }}
                >
                  <td style={{ padding: "16px", fontWeight: 750 }}>
                    {employee.employee_code || "-"}
                  </td>
                  <td
                    style={{
                      padding: "16px",
                      fontWeight: 700,
                      color: "#0f172a",
                    }}
                  >
                    {employee.full_name}
                  </td>
                  <td style={{ padding: "16px", color: "#64748b" }}>
                    {employee.verifinity_email}
                  </td>
                  <td style={{ padding: "16px" }}>
                    {employee.designation || "-"}
                  </td>
                  <td style={{ padding: "16px" }}>
                    <span
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        borderRadius: 999,
                        padding: "4px 10px",
                        fontSize: 12,
                        fontWeight: 700,
                        background: employee.is_active ? "#dcfce7" : "#f1f5f9",
                        color: employee.is_active ? "#166534" : "#64748b",
                      }}
                    >
                      {employee.is_active ? "Active" : "Inactive"}
                    </span>
                  </td>
                  <td style={{ padding: "16px" }}>
                    <span
                      style={getOnboardingBadgeStyle(
                        employee.onboarding_status || "invited",
                      )}
                    >
                      {getOnboardingLabel(employee.onboarding_status)}
                    </span>
                  </td>
                  <td style={{ padding: "16px" }}>
                    <button
                      type="button"
                      onClick={(event) => {
                        event.stopPropagation();
                        navigate(`/employees/${employee.id}`);
                      }}
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        gap: 6,
                        border: "1px solid #e5e7eb",
                        borderRadius: 10,
                        background: "white",
                        padding: "8px 11px",
                        cursor: "pointer",
                        color: "#111827",
                        fontWeight: 700,
                      }}
                    >
                      <Eye size={14} />
                      {employee.onboarding_status === "submitted"
                        ? "Review"
                        : "View"}
                    </button>
                  </td>
                </tr>
              ))
            )}
          </tbody>
          </table>
        </div>
      </div>
    </LeavePage>
  );
}
