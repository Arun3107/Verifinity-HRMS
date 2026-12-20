// The editable details of an employee, as the Employee details form holds them.
export function employeeFormValues(employee) {
  return {
    fullName: employee.full_name || "",
    email: employee.verifinity_email || "",
    phone: employee.phone || "",
    employeeCode: employee.employee_code || "",
    departmentId: employee.departments?.id || employee.department_id || "",
    designation: employee.designation || "",
    managerId: employee.manager?.id || employee.manager_id || "",
    dateOfJoining: employee.date_of_joining || "",
    employmentStatus: employee.employment_status || "active",
    role: employee.role || "employee",
    isActive: Boolean(employee.is_active),
  };
}
