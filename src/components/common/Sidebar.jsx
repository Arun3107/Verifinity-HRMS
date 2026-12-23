import { NavLink, useNavigate } from "react-router-dom";
import {
  LayoutDashboard,
  Users,
  Clock,
  CalendarDays,
  CalendarRange,
  Building2,
  Briefcase,
  BarChart3,
  ShieldCheck,
  UserRound,
  LogOut,
} from "lucide-react";
import { useAuth } from "../../hooks/useAuth";
import { signOut } from "../../services/authService";

const employeeLinks = [
  {
    label: "My Profile",
    path: "/profile",
    icon: UserRound,
    roles: ["employee", "manager", "admin", "hr"],
  },
  {
    label: "My Timesheets",
    path: "/timesheets",
    icon: Clock,
    roles: ["employee", "manager", "admin", "hr"],
  },
  {
    label: "Team Timesheets",
    path: "/manager-timesheets",
    icon: Clock,
    roles: ["manager"],
  },
  {
    label: "My Leave",
    path: "/leave",
    icon: CalendarDays,
    roles: ["employee", "manager", "admin", "hr"],
  },
  {
    label: "Leave Approvals",
    path: "/manager-leave",
    icon: ShieldCheck,
    roles: ["manager"],
  },
  {
    label: "Leave Calendar",
    path: "/leave-calendar",
    icon: CalendarRange,
    roles: ["manager"],
  },
];

const adminLinks = [
  {
    label: "Dashboard",
    path: "/admin-dashboard",
    icon: LayoutDashboard,
    roles: ["admin", "hr"],
  },
  {
    label: "Employees",
    path: "/employees",
    icon: Users,
    roles: ["admin", "hr", "payroll"],
  },
  {
    label: "Departments",
    path: "/departments",
    icon: Building2,
    roles: ["admin", "hr"],
  },
  {
    label: "Clients & Sites",
    path: "/clients",
    icon: Briefcase,
    roles: ["admin", "hr"],
  },
  {
    label: "Holiday Management",
    path: "/holidays",
    icon: CalendarDays,
    roles: ["admin", "hr"],
  },
  {
    label: "Leave Approvals",
    path: "/manager-leave",
    icon: ShieldCheck,
    roles: ["admin", "hr"],
  },
  {
    label: "Leave Calendar",
    path: "/leave-calendar",
    icon: CalendarRange,
    roles: ["admin", "hr"],
  },
  {
    label: "Timesheet Management",
    path: "/admin-timesheets",
    icon: Clock,
    roles: ["admin", "hr"],
  },
  {
    label: "Reports",
    path: "/reports",
    icon: BarChart3,
    roles: ["admin", "hr"],
  },
];

const adminRoles = ["admin", "hr", "payroll"];

function SidebarLink({ item, onNavigate }) {
  const Icon = item.icon;

  return (
    <NavLink
      to={item.path}
      onClick={onNavigate}
      style={({ isActive }) => ({
        display: "flex",
        alignItems: "center",
        gap: 10,
        padding: "10px 12px",
        borderRadius: 10,
        color: isActive ? "#ffffff" : "#cbd5e1",
        background: isActive ? "#2563eb" : "transparent",
        textDecoration: "none",
        fontSize: 14,
        fontWeight: 600,
      })}
    >
      <Icon size={18} />
      {item.label}
    </NavLink>
  );
}

function SidebarSection({ title, children }) {
  return (
    <div style={{ marginTop: 22 }}>
      <div
        style={{
          fontSize: 12,
          textTransform: "uppercase",
          letterSpacing: 1,
          color: "#64748b",
          marginBottom: 10,
          fontWeight: 800,
        }}
      >
        {title}
      </div>
      {children}
    </div>
  );
}

// Desktop: a fixed column. Mobile (drawer set): slides in from the left over the page.
export default function Sidebar({ drawer = null, onNavigate }) {
  const navigate = useNavigate();
  const { role, profile } = useAuth();
  const canSeeAdminPortal = adminRoles.includes(role);

  async function handleLogout() {
    await signOut();
    navigate("/");
  }

  return (
    <aside
      id="app-navigation"
      aria-label="Main menu"
      inert={drawer && !drawer.open ? true : undefined}
      style={{
        width: drawer ? "min(280px, 86vw)" : 260,
        background: "#0f172a",
        color: "white",
        padding: 20,
        display: "flex",
        flexDirection: "column",
        height: drawer ? "100dvh" : "100vh",
        position: drawer ? "fixed" : "sticky",
        top: 0,
        left: 0,
        zIndex: drawer ? 1100 : undefined,
        transform: drawer && !drawer.open ? "translateX(-100%)" : "none",
        transition: drawer ? "transform 200ms ease" : undefined,
        boxShadow: drawer?.open ? "0 0 40px rgba(15, 23, 42, 0.45)" : undefined,
        alignSelf: "flex-start",
        overflowY: "auto",
        flexShrink: 0,
        boxSizing: "border-box",
      }}
    >
      <div
        style={{
          marginBottom: 12,
          display: "flex",
          flexDirection: "column",
          alignItems: "flex-start",
          gap: 8,
        }}
      >
        <img
          src="/verifinity-light.png"
          alt="Verifinity"
          style={{
            width: 250,
            height: 56,
            display: "block",
            marginLeft: -28,
            objectFit: "cover",
            objectPosition: "center",
          }}
        />
      </div>

      <SidebarSection title="Employee Portal">
        <nav style={{ display: "grid", gap: 6 }}>
          {employeeLinks
            .filter((item) => !item.roles || item.roles.includes(role))
            .map((item) => (
              <SidebarLink key={`${item.label}-${item.path}`} item={item} onNavigate={onNavigate} />
            ))}
        </nav>
      </SidebarSection>

      {canSeeAdminPortal && (
        <div
          style={{
            marginTop: 28,
            paddingTop: 18,
            borderTop: "1px solid rgba(148, 163, 184, 0.2)",
          }}
        >
          <SidebarSection
            title={role === "payroll" ? "Reviewer Portal" : "Admin Portal"}
          >
            <nav style={{ display: "grid", gap: 6 }}>
              {adminLinks
                .filter((item) => !item.roles || item.roles.includes(role))
                .map((item) => (
                  <SidebarLink key={item.path} item={item} onNavigate={onNavigate} />
                ))}
            </nav>
          </SidebarSection>
        </div>
      )}

      <div
        style={{
          marginTop: "auto",
          paddingTop: 18,
          borderTop: "1px solid rgba(148, 163, 184, 0.2)",
        }}
      >
        <div
          style={{
            marginBottom: 10,
            color: "#94a3b8",
            fontSize: 12,
            fontWeight: 700,
            overflow: "hidden",
            textOverflow: "ellipsis",
            whiteSpace: "nowrap",
          }}
          title={profile?.full_name || ""}
        >
          {profile?.full_name || "Signed in"}
        </div>
        <button
          type="button"
          onClick={handleLogout}
          style={{
            width: "100%",
            display: "flex",
            alignItems: "center",
            justifyContent: "center",
            gap: 8,
            padding: "10px 12px",
            border: "1px solid rgba(148, 163, 184, 0.28)",
            borderRadius: 10,
            background: "rgba(255,255,255,0.04)",
            color: "#e2e8f0",
            cursor: "pointer",
            fontSize: 13,
            fontWeight: 750,
          }}
        >
          <LogOut size={16} />
          Sign out
        </button>
      </div>
    </aside>
  );
}
