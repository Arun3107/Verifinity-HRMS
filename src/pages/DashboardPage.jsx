import { useEffect, useMemo, useState } from "react";
import { useNavigate } from "react-router-dom";
import {
  AlertTriangle,
  ArrowUpRight,
  BarChart3,
  BriefcaseBusiness,
  CalendarClock,
  CalendarDays,
  CheckCircle2,
  ClipboardList,
  FileCheck,
  Plus,
  ShieldCheck,
  Sparkles,
  UserCheck,
  UserRound,
  Users,
} from "lucide-react";
import { useAuth } from "../hooks/useAuth";
import {
  getAdminDashboardStats,
  getEmployeeDashboardStats,
} from "../services/employeeService";
import {
  getMyLeaveBalance,
  getMyLeaveRequests,
  getPendingLeaveApprovals,
} from "../services/leaveService";

const adminRoles = ["admin", "hr"];

const onboardingStatusStyles = {
  approved: { background: "#dcfce7", color: "#166534" },
  submitted: { background: "#dbeafe", color: "#1d4ed8" },
  changes_requested: { background: "#ffedd5", color: "#9a3412" },
  rejected: { background: "#fee2e2", color: "#991b1b" },
  invited: { background: "#fef3c7", color: "#92400e" },
};

function formatOnboardingStatus(status) {
  if (status === "submitted") return "Submitted for Review";
  if (status === "changes_requested") return "Changes Requested";
  if (status === "approved") return "Approved";
  if (status === "rejected") return "Rejected";
  if (status === "invited") return "Invited";
  return "Profile Setup Pending";
}

function formatDashboardDate() {
  return new Date().toLocaleDateString("en-IN", {
    weekday: "long",
    day: "2-digit",
    month: "long",
    year: "numeric",
  });
}

function getGreeting() {
  const hour = new Date().getHours();
  if (hour < 12) return "Good morning";
  if (hour < 17) return "Good afternoon";
  return "Good evening";
}

function getCompletionMessage(
  profileCompletion,
  uploadedRequiredCount,
  requiredDocumentCount,
  onboardingStatus,
) {
  if (onboardingStatus === "changes_requested") {
    return "HR requested changes. Review the comments on your profile and resubmit.";
  }

  if (
    profileCompletion >= 100 &&
    uploadedRequiredCount >= requiredDocumentCount
  ) {
    return onboardingStatus === "approved"
      ? "Your employee profile and documents are fully approved."
      : "Your profile is complete and ready for HR review.";
  }

  if (
    profileCompletion < 100 &&
    uploadedRequiredCount < requiredDocumentCount
  ) {
    return "Complete your profile and upload the remaining required documents.";
  }

  if (profileCompletion < 100) {
    return "Complete the remaining profile details to finish onboarding.";
  }

  return "Upload the remaining required documents to finish onboarding.";
}

function MetricCard({
  icon: Icon,
  label,
  value,
  description,
  tone,
  background,
  loading,
  onClick,
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      style={{
        width: "100%",
        minWidth: 0,
        padding: 18,
        border: "1px solid #e2e8f0",
        borderRadius: 18,
        background: "#ffffff",
        boxShadow: "0 14px 34px rgba(15, 23, 42, 0.05)",
        textAlign: "left",
        cursor: onClick ? "pointer" : "default",
      }}
    >
      <div
        style={{
          display: "flex",
          alignItems: "flex-start",
          justifyContent: "space-between",
          gap: 12,
        }}
      >
        <div
          style={{
            width: 42,
            height: 42,
            borderRadius: 13,
            background,
            color: tone,
            display: "grid",
            placeItems: "center",
            flexShrink: 0,
          }}
        >
          <Icon size={20} />
        </div>
        {onClick && <ArrowUpRight size={17} color="#94a3b8" />}
      </div>

      <div
        style={{
          marginTop: 16,
          color: "#0f172a",
          fontSize: 27,
          fontWeight: 900,
          letterSpacing: "-0.04em",
          overflowWrap: "anywhere",
        }}
      >
        {loading ? "—" : value}
      </div>
      <div
        style={{
          marginTop: 5,
          color: "#334155",
          fontSize: 13,
          fontWeight: 800,
        }}
      >
        {label}
      </div>
      {description && (
        <div
          style={{
            marginTop: 5,
            color: "#64748b",
            fontSize: 12,
            lineHeight: 1.45,
          }}
        >
          {description}
        </div>
      )}
    </button>
  );
}

function DashboardSection({ title, description, action, children }) {
  return (
    <section
      style={{
        minWidth: 0,
        background: "#ffffff",
        border: "1px solid #e2e8f0",
        borderRadius: 20,
        padding: 20,
        boxShadow: "0 16px 38px rgba(15, 23, 42, 0.045)",
      }}
    >
      <div
        style={{
          display: "flex",
          alignItems: "flex-start",
          justifyContent: "space-between",
          gap: 14,
          marginBottom: 18,
        }}
      >
        <div>
          <h2
            style={{
              margin: 0,
              color: "#0f172a",
              fontSize: 17,
              fontWeight: 900,
              letterSpacing: "-0.02em",
            }}
          >
            {title}
          </h2>
          {description && (
            <p
              style={{
                margin: "5px 0 0",
                color: "#64748b",
                fontSize: 13,
                lineHeight: 1.45,
              }}
            >
              {description}
            </p>
          )}
        </div>
        {action}
      </div>
      {children}
    </section>
  );
}

function ProgressRow({ label, value, tone = "#2563eb" }) {
  const safeValue = Math.min(Math.max(Number(value || 0), 0), 100);

  return (
    <div>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          gap: 12,
          color: "#475569",
          fontSize: 12,
          fontWeight: 800,
        }}
      >
        <span>{label}</span>
        <span style={{ color: "#0f172a" }}>{Math.round(safeValue)}%</span>
      </div>
      <div
        style={{
          height: 8,
          marginTop: 8,
          borderRadius: 999,
          background: "#e2e8f0",
          overflow: "hidden",
        }}
      >
        <div
          style={{
            width: `${safeValue}%`,
            height: "100%",
            borderRadius: 999,
            background: tone,
            transition: "width 200ms ease",
          }}
        />
      </div>
    </div>
  );
}

function QuickAction({ icon: Icon, title, description, onClick, tone }) {
  return (
    <button
      type="button"
      onClick={onClick}
      style={{
        display: "grid",
        gridTemplateColumns: "38px minmax(0, 1fr) auto",
        alignItems: "center",
        gap: 11,
        width: "100%",
        padding: 12,
        border: "1px solid #e2e8f0",
        borderRadius: 13,
        background: "#ffffff",
        textAlign: "left",
        cursor: "pointer",
      }}
    >
      <div
        style={{
          width: 38,
          height: 38,
          borderRadius: 11,
          display: "grid",
          placeItems: "center",
          color: tone,
          background: `${tone}12`,
        }}
      >
        <Icon size={18} />
      </div>
      <div style={{ minWidth: 0 }}>
        <div style={{ color: "#0f172a", fontSize: 13, fontWeight: 850 }}>
          {title}
        </div>
        <div
          style={{
            marginTop: 3,
            color: "#64748b",
            fontSize: 12,
            lineHeight: 1.35,
          }}
        >
          {description}
        </div>
      </div>
      <ArrowUpRight size={16} color="#94a3b8" />
    </button>
  );
}

function AttentionRow({ icon: Icon, label, value, tone, onClick }) {
  return (
    <button
      type="button"
      onClick={onClick}
      style={{
        display: "grid",
        gridTemplateColumns: "40px minmax(0, 1fr) auto",
        alignItems: "center",
        gap: 12,
        width: "100%",
        padding: "13px 0",
        border: 0,
        borderBottom: "1px solid #f1f5f9",
        background: "transparent",
        textAlign: "left",
        cursor: "pointer",
      }}
    >
      <div
        style={{
          width: 40,
          height: 40,
          borderRadius: 12,
          background: `${tone}12`,
          color: tone,
          display: "grid",
          placeItems: "center",
        }}
      >
        <Icon size={18} />
      </div>
      <div>
        <div style={{ color: "#334155", fontSize: 13, fontWeight: 800 }}>
          {label}
        </div>
        <div style={{ marginTop: 3, color: "#64748b", fontSize: 12 }}>
          {value > 0 ? "Action recommended" : "Nothing pending"}
        </div>
      </div>
      <div
        style={{
          minWidth: 34,
          height: 30,
          padding: "0 9px",
          borderRadius: 999,
          background: value > 0 ? `${tone}14` : "#f1f5f9",
          color: value > 0 ? tone : "#64748b",
          display: "grid",
          placeItems: "center",
          fontSize: 13,
          fontWeight: 900,
        }}
      >
        {value}
      </div>
    </button>
  );
}

export default function DashboardPage({ dashboardType = "employee" }) {
  const navigate = useNavigate();
  const { role, profile } = useAuth();
  const [stats, setStats] = useState(null);
  const [loading, setLoading] = useState(true);
  const [errorText, setErrorText] = useState("");
  const [leaveStats, setLeaveStats] = useState({
    leaveBalance: 0,
    pendingLeaveRequests: 0,
    approvedLeaveRequests: 0,
    pendingLeaveApprovals: 0,
  });

  const canAccessAdminDashboard = adminRoles.includes(role);
  const isAdminDashboard = dashboardType === "admin" && canAccessAdminDashboard;

  useEffect(() => {
    let isMounted = true;

    async function loadDashboardStats() {
      if (!profile?.id) return;

      try {
        setLoading(true);
        setErrorText("");

        const data = isAdminDashboard
          ? await getAdminDashboardStats()
          : await getEmployeeDashboardStats(profile.id);

        if (!isMounted) return;
        setStats(data);

        if (isAdminDashboard) {
          const pendingApprovals = await getPendingLeaveApprovals();
          if (!isMounted) return;
          setLeaveStats((current) => ({
            ...current,
            pendingLeaveApprovals: pendingApprovals.length,
          }));
        } else {
          const [leaveBalances, leaveRequests] = await Promise.all([
            getMyLeaveBalance(),
            getMyLeaveRequests(),
          ]);

          if (!isMounted) return;

          const paidLeaveBalance = leaveBalances.find(
            (balance) => balance.leave_type?.code === "paid_leave",
          );

          setLeaveStats({
            leaveBalance: Number(paidLeaveBalance?.available_balance || 0),
            pendingLeaveRequests: leaveRequests.filter((request) =>
              ["pending_manager", "pending_hr"].includes(request.status),
            ).length,
            approvedLeaveRequests: leaveRequests.filter(
              (request) => request.status === "approved",
            ).length,
            pendingLeaveApprovals: 0,
          });
        }
      } catch (error) {
        console.error(error);
        if (isMounted) {
          setErrorText(error.message || "Unable to load dashboard.");
        }
      } finally {
        if (isMounted) setLoading(false);
      }
    }

    loadDashboardStats();

    return () => {
      isMounted = false;
    };
  }, [isAdminDashboard, profile?.id]);

  const firstName = (profile?.full_name || "there").split(" ")[0];
  const onboardingStatus = stats?.onboardingStatus || "invited";
  const onboardingStyle =
    onboardingStatusStyles[onboardingStatus] ||
    onboardingStatusStyles.invited;
  const activeEmployeeRate = useMemo(() => {
    if (!stats?.totalEmployees) return 0;
    return (Number(stats.activeEmployees || 0) / stats.totalEmployees) * 100;
  }, [stats]);
  const documentCompletionRate = useMemo(() => {
    if (!stats?.activeEmployees) return 0;
    const completeEmployees = Math.max(
      stats.activeEmployees - Number(stats.employeesWithMissingDocuments || 0),
      0,
    );
    return (completeEmployees / stats.activeEmployees) * 100;
  }, [stats]);
  const employeeDocumentRate =
    ((stats?.uploadedRequiredCount || 0) /
      Math.max(stats?.requiredDocumentCount || 0, 1)) *
    100;

  const adminMetrics = [
    {
      label: "Total Employees",
      value: stats?.totalEmployees ?? 0,
      description: "All employee records",
      icon: Users,
      tone: "#2563eb",
      background: "#eff6ff",
      path: "/employees",
    },
    {
      label: "Active Employees",
      value: stats?.activeEmployees ?? 0,
      description: `${Math.round(activeEmployeeRate)}% of workforce`,
      icon: UserCheck,
      tone: "#15803d",
      background: "#f0fdf4",
      path: "/employees",
    },
    {
      label: "Onboarding Reviews",
      value: stats?.pendingOnboarding ?? 0,
      description: "Submitted profiles pending",
      icon: ClipboardList,
      tone: "#b45309",
      background: "#fffbeb",
      path: "/employees?view=pending",
    },
    {
      label: "Leave Approvals",
      value: leaveStats.pendingLeaveApprovals,
      description: "Requests awaiting action",
      icon: CalendarClock,
      tone: "#7c3aed",
      background: "#f5f3ff",
      path: "/manager-leave",
    },
  ];

  const employeeMetrics = [
    {
      label: "Available Leave",
      value: leaveStats.leaveBalance,
      description: "Paid leave balance",
      icon: CalendarDays,
      tone: "#2563eb",
      background: "#eff6ff",
      path: "/leave",
    },
    {
      label: "Pending Requests",
      value: leaveStats.pendingLeaveRequests,
      description: "Waiting for manager action",
      icon: CalendarClock,
      tone: "#b45309",
      background: "#fffbeb",
      path: "/leave",
    },
    {
      label: "Approved Leave",
      value: leaveStats.approvedLeaveRequests,
      description: "Approved this leave year",
      icon: CheckCircle2,
      tone: "#15803d",
      background: "#f0fdf4",
      path: "/leave",
    },
    {
      label: "Required Documents",
      value: `${stats?.uploadedRequiredCount ?? 0}/${stats?.requiredDocumentCount ?? 3}`,
      description: "Current documents uploaded",
      icon: FileCheck,
      tone: "#7c3aed",
      background: "#f5f3ff",
      path: "/profile",
    },
  ];

  const metrics = isAdminDashboard ? adminMetrics : employeeMetrics;

  return (
    <div
      style={{
        width: "100%",
        maxWidth: 1320,
        minWidth: 0,
        paddingBottom: 28,
      }}
    >
      <section
        style={{
          position: "relative",
          overflow: "hidden",
          padding: 26,
          marginBottom: 18,
          borderRadius: 24,
          color: "#ffffff",
          background:
            "radial-gradient(circle at 88% 10%, rgba(14, 165, 233, 0.25), transparent 28%), linear-gradient(135deg, #0f172a 0%, #172554 52%, #0f172a 100%)",
          boxShadow: "0 24px 58px rgba(15, 23, 42, 0.18)",
        }}
      >
        <div
          style={{
            position: "relative",
            display: "flex",
            alignItems: "flex-end",
            justifyContent: "space-between",
            gap: 22,
            flexWrap: "wrap",
          }}
        >
          <div>
            <div
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 7,
                padding: "6px 10px",
                border: "1px solid rgba(255,255,255,0.14)",
                borderRadius: 999,
                background: "rgba(255,255,255,0.08)",
                color: "#bfdbfe",
                fontSize: 11,
                fontWeight: 850,
                letterSpacing: "0.06em",
                textTransform: "uppercase",
              }}
            >
              <Sparkles size={13} />
              {isAdminDashboard ? "Admin Command Center" : "Employee Workspace"}
            </div>
            <h1
              style={{
                margin: "15px 0 0",
                fontSize: 31,
                lineHeight: 1.08,
                fontWeight: 900,
                letterSpacing: "-0.04em",
              }}
            >
              {getGreeting()}, {firstName}
            </h1>
            <p
              style={{
                margin: "9px 0 0",
                color: "#cbd5e1",
                fontSize: 14,
              }}
            >
              {isAdminDashboard
                ? "Review workforce activity and take action from one place."
                : "Here is your onboarding and leave overview."}
            </p>
          </div>

          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 10,
              flexWrap: "wrap",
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
                TODAY
              </div>
              <div style={{ marginTop: 4, fontSize: 12, fontWeight: 750 }}>
                {formatDashboardDate()}
              </div>
            </div>
            <div
              style={{
                padding: "11px 13px",
                border: "1px solid rgba(255,255,255,0.14)",
                borderRadius: 13,
                background: "rgba(255,255,255,0.08)",
                minWidth: 108,
              }}
            >
              <div style={{ color: "#93c5fd", fontSize: 10, fontWeight: 850 }}>
                ACCESS
              </div>
              <div
                style={{
                  marginTop: 4,
                  fontSize: 12,
                  fontWeight: 800,
                  textTransform: "capitalize",
                }}
              >
                {role || "employee"}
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
            marginBottom: 16,
            border: "1px solid #fecaca",
            borderRadius: 13,
            background: "#fef2f2",
            color: "#991b1b",
            fontWeight: 750,
          }}
        >
          <AlertTriangle size={18} />
          {errorText}
        </div>
      )}

      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(auto-fit, minmax(205px, 1fr))",
          gap: 13,
        }}
      >
        {metrics.map((metric) => (
          <MetricCard
            key={metric.label}
            {...metric}
            loading={loading}
            onClick={() => navigate(metric.path)}
          />
        ))}
      </div>

      {isAdminDashboard ? (
        <div
          style={{
            display: "grid",
            gridTemplateColumns:
              "repeat(auto-fit, minmax(min(100%, 360px), 1fr))",
            gap: 16,
            marginTop: 16,
          }}
        >
          <DashboardSection
            title="Requires Attention"
            description="Items waiting for an Admin or HR action."
          >
            <AttentionRow
              icon={ClipboardList}
              label="Onboarding profiles pending review"
              value={stats?.pendingOnboarding ?? 0}
              tone="#b45309"
              onClick={() => navigate("/employees?view=pending")}
            />
            <AttentionRow
              icon={AlertTriangle}
              label="Employees with missing documents"
              value={stats?.employeesWithMissingDocuments ?? 0}
              tone="#dc2626"
              onClick={() => navigate("/employees")}
            />
            <AttentionRow
              icon={ShieldCheck}
              label="Leave requests awaiting approval"
              value={leaveStats.pendingLeaveApprovals}
              tone="#7c3aed"
              onClick={() => navigate("/manager-leave")}
            />
          </DashboardSection>

          <DashboardSection
            title="Workforce Health"
            description="High-level completion and activity indicators."
          >
            <div style={{ display: "grid", gap: 20 }}>
              <ProgressRow
                label="Active workforce"
                value={activeEmployeeRate}
                tone="#16a34a"
              />
              <ProgressRow
                label="Required documents complete"
                value={documentCompletionRate}
                tone="#2563eb"
              />
              <div
                style={{
                  display: "grid",
                  gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
                  gap: 10,
                  paddingTop: 2,
                }}
              >
                <div
                  style={{
                    padding: 13,
                    borderRadius: 13,
                    background: "#f8fafc",
                    border: "1px solid #e2e8f0",
                  }}
                >
                  <div
                    style={{ color: "#64748b", fontSize: 11, fontWeight: 800 }}
                  >
                    ACTIVE
                  </div>
                  <div
                    style={{
                      marginTop: 5,
                      color: "#0f172a",
                      fontSize: 21,
                      fontWeight: 900,
                    }}
                  >
                    {loading ? "—" : stats?.activeEmployees ?? 0}
                  </div>
                </div>
                <div
                  style={{
                    padding: 13,
                    borderRadius: 13,
                    background: "#f8fafc",
                    border: "1px solid #e2e8f0",
                  }}
                >
                  <div
                    style={{ color: "#64748b", fontSize: 11, fontWeight: 800 }}
                  >
                    INACTIVE
                  </div>
                  <div
                    style={{
                      marginTop: 5,
                      color: "#0f172a",
                      fontSize: 21,
                      fontWeight: 900,
                    }}
                  >
                    {loading
                      ? "—"
                      : Math.max(
                          Number(stats?.totalEmployees || 0) -
                            Number(stats?.activeEmployees || 0),
                          0,
                        )}
                  </div>
                </div>
              </div>
            </div>
          </DashboardSection>

          <div style={{ gridColumn: "1 / -1" }}>
            <DashboardSection
              title="Quick Actions"
              description="Open the most-used admin workflows."
            >
              <div
                style={{
                  display: "grid",
                  gridTemplateColumns:
                    "repeat(auto-fit, minmax(min(100%, 230px), 1fr))",
                  gap: 10,
                }}
              >
                <QuickAction
                  icon={Plus}
                  title="Add Employee"
                  description="Create a new active employee profile."
                  tone="#2563eb"
                  onClick={() => navigate("/employees/new")}
                />
                <QuickAction
                  icon={ClipboardList}
                  title="Review Onboarding"
                  description="Open submitted employee profiles."
                  tone="#b45309"
                  onClick={() => navigate("/employees?view=pending")}
                />
                <QuickAction
                  icon={ShieldCheck}
                  title="Leave Approvals"
                  description="Approve or reject leave requests."
                  tone="#7c3aed"
                  onClick={() => navigate("/manager-leave")}
                />
                <QuickAction
                  icon={BarChart3}
                  title="Monthly Reports"
                  description="Review leave and LOP summaries."
                  tone="#0f766e"
                  onClick={() => navigate("/reports")}
                />
              </div>
            </DashboardSection>
          </div>
        </div>
      ) : (
        <div
          style={{
            display: "grid",
            gridTemplateColumns:
              "repeat(auto-fit, minmax(min(100%, 360px), 1fr))",
            gap: 16,
            marginTop: 16,
          }}
        >
          <DashboardSection
            title="Onboarding Progress"
            description="Your profile, document, and approval status."
            action={
              <span
                style={{
                  ...onboardingStyle,
                  display: "inline-flex",
                  padding: "6px 9px",
                  borderRadius: 999,
                  fontSize: 11,
                  fontWeight: 850,
                  whiteSpace: "nowrap",
                }}
              >
                {formatOnboardingStatus(onboardingStatus)}
              </span>
            }
          >
            <div style={{ display: "grid", gap: 18 }}>
              <ProgressRow
                label="Profile completion"
                value={stats?.profileCompletion ?? 0}
                tone="#2563eb"
              />
              <ProgressRow
                label="Required documents"
                value={employeeDocumentRate}
                tone="#7c3aed"
              />
              <div
                style={{
                  display: "flex",
                  gap: 11,
                  padding: 14,
                  border: "1px solid #dbeafe",
                  borderRadius: 14,
                  background: "#eff6ff",
                  color: "#1e40af",
                }}
              >
                <Sparkles size={18} style={{ flexShrink: 0, marginTop: 1 }} />
                <div style={{ fontSize: 13, lineHeight: 1.5, fontWeight: 650 }}>
                  {getCompletionMessage(
                    stats?.profileCompletion ?? 0,
                    stats?.uploadedRequiredCount ?? 0,
                    stats?.requiredDocumentCount ?? 3,
                    onboardingStatus,
                  )}
                </div>
              </div>
              <button
                type="button"
                onClick={() => navigate("/profile")}
                style={{
                  justifySelf: "start",
                  display: "inline-flex",
                  alignItems: "center",
                  gap: 7,
                  padding: "9px 12px",
                  border: 0,
                  borderRadius: 10,
                  background: "#2563eb",
                  color: "#ffffff",
                  fontWeight: 800,
                  cursor: "pointer",
                }}
              >
                <UserRound size={16} />
                Open My Profile
              </button>
            </div>
          </DashboardSection>

          <DashboardSection
            title="Employee Details"
            description="Employment information from your profile."
          >
            <div style={{ display: "grid", gap: 10 }}>
              {[
                {
                  label: "Designation",
                  value: stats?.designation || "Not assigned",
                  icon: BriefcaseBusiness,
                },
                {
                  label: "Date of Joining",
                  value: stats?.dateOfJoining
                    ? new Date(
                        `${stats.dateOfJoining}T00:00:00`,
                      ).toLocaleDateString("en-IN", {
                        day: "2-digit",
                        month: "short",
                        year: "numeric",
                      })
                    : "Not available",
                  icon: CalendarDays,
                },
                {
                  label: "Reporting Manager",
                  value:
                    stats?.managerName ||
                    (stats?.managerId ? "Assigned" : "Not assigned"),
                  icon: UserCheck,
                },
              ].map((item) => {
                const Icon = item.icon;

                return (
                  <div
                    key={item.label}
                    style={{
                      display: "grid",
                      gridTemplateColumns: "36px minmax(0, 1fr)",
                      alignItems: "center",
                      gap: 10,
                      padding: 11,
                      border: "1px solid #e2e8f0",
                      borderRadius: 12,
                      background: "#f8fafc",
                    }}
                  >
                    <div
                      style={{
                        width: 36,
                        height: 36,
                        borderRadius: 10,
                        background: "#ffffff",
                        color: "#2563eb",
                        display: "grid",
                        placeItems: "center",
                      }}
                    >
                      <Icon size={16} />
                    </div>
                    <div style={{ minWidth: 0 }}>
                      <div
                        style={{
                          color: "#64748b",
                          fontSize: 10,
                          fontWeight: 850,
                          textTransform: "uppercase",
                        }}
                      >
                        {item.label}
                      </div>
                      <div
                        style={{
                          marginTop: 3,
                          color: "#0f172a",
                          fontSize: 13,
                          fontWeight: 800,
                          overflowWrap: "anywhere",
                        }}
                      >
                        {item.value}
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>
          </DashboardSection>

          <div style={{ gridColumn: "1 / -1" }}>
            <DashboardSection
              title="Quick Actions"
              description="Jump directly to common employee tasks."
            >
              <div
                style={{
                  display: "grid",
                  gridTemplateColumns:
                    "repeat(auto-fit, minmax(min(100%, 220px), 1fr))",
                  gap: 10,
                }}
              >
                <QuickAction
                  icon={UserRound}
                  title="Update Profile"
                  description="Review personal and payroll information."
                  tone="#2563eb"
                  onClick={() => navigate("/profile")}
                />
                <QuickAction
                  icon={CalendarDays}
                  title="Apply for Leave"
                  description="Submit or review your leave requests."
                  tone="#0f766e"
                  onClick={() => navigate("/leave")}
                />
                {role === "manager" && (
                  <QuickAction
                    icon={ShieldCheck}
                    title="Manager Approvals"
                    description="Review leave from direct reports."
                    tone="#7c3aed"
                    onClick={() => navigate("/manager-leave")}
                  />
                )}
                <QuickAction
                  icon={BriefcaseBusiness}
                  title="Employment Profile"
                  description="View role and reporting information."
                  tone="#b45309"
                  onClick={() => navigate("/profile")}
                />
              </div>
            </DashboardSection>
          </div>
        </div>
      )}
    </div>
  );
}
