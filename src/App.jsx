import { BrowserRouter, Navigate, Routes, Route } from "react-router-dom";

import AppLayout from "./layouts/AppLayout";
import ProtectedRoute from "./components/common/ProtectedRoute";

import LoginPage from "./pages/auth/LoginPage";
import DashboardPage from "./pages/DashboardPage";
import EmployeeListPage from "./pages/EmployeeListPage";
import EmployeeCreatePage from "./pages/employees/EmployeeCreatePage";
import EmployeeDetailsPage from "./pages/employees/EmployeeDetailsPage";

import MyProfilePage from "./pages/MyProfilePage";
import MyLeavePage from "./pages/leave/MyLeavePage";
import ManagerLeavePage from "./pages/leave/ManagerLeavePage";
import LeaveCalendarPage from "./pages/leave/LeaveCalendarPage";
import DepartmentsPage from "./pages/admin/DepartmentsPage";
import HolidayManagementPage from "./pages/admin/HolidayManagementPage";
import ClientsPage from "./pages/admin/ClientsPage";
import ReportsPage from "./pages/reports/ReportsPage";
import MyTimesheetPage from "./pages/timesheets/MyTimesheetPage";
import TimesheetReviewPage from "./pages/timesheets/TimesheetReviewPage";

function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/" element={<LoginPage />} />

        <Route
          element={
            <ProtectedRoute>
              <AppLayout />
            </ProtectedRoute>
          }
        >
          <Route path="/dashboard" element={<Navigate to="/profile" replace />} />
          <Route
            path="/admin-dashboard"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <DashboardPage dashboardType="admin" />
              </ProtectedRoute>
            }
          />
          <Route
            path="/employees"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr", "payroll"]}>
                <EmployeeListPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/employees/new"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <EmployeeCreatePage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/employees/:id"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr", "payroll"]}>
                <EmployeeDetailsPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/departments"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <DepartmentsPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/clients"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <ClientsPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/holidays"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <HolidayManagementPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/profile"
            element={
              <ProtectedRoute allowedRoles={["employee", "manager", "admin", "hr"]}>
                <MyProfilePage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/timesheets"
            element={
              <ProtectedRoute allowedRoles={["employee", "manager", "admin", "hr"]}>
                <MyTimesheetPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/leave"
            element={
              <ProtectedRoute allowedRoles={["employee", "manager", "admin", "hr"]}>
                <MyLeavePage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/manager-timesheets"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr", "manager"]}>
                <TimesheetReviewPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/admin-timesheets"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <TimesheetReviewPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/manager-leave"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr", "manager"]}>
                <ManagerLeavePage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/leave-calendar"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr", "manager"]}>
                <LeaveCalendarPage />
              </ProtectedRoute>
            }
          />
          <Route
            path="/reports"
            element={
              <ProtectedRoute allowedRoles={["admin", "hr"]}>
                <ReportsPage />
              </ProtectedRoute>
            }
          />
        </Route>
      </Routes>
    </BrowserRouter>
  );
}

export default App;
