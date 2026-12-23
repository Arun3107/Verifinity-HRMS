import { useEffect, useState } from "react";
import {
  CalendarPlus,
  Check,
  History,
  Inbox,
  MessageSquare,
  RotateCcw,
  Users,
  X,
} from "lucide-react";
import SelectField from "../../components/common/SelectField";
import {
  approveLeaveRequest,
  createLeaveRequestForEmployee,
  getApprovedLeaveRequestsForManager,
  getLeaveTypes,
  getPendingLeaveApprovals,
  LEAVE_PROOF_ACCEPT,
  rejectLeaveRequest,
  revokeLeaveRequest,
  splitMessage,
  uploadLeaveProof,
} from "../../services/leaveService";
import { getEmployees } from "../../services/employeeService";
import {
  EmptyTableRow,
  FormGrid,
  LeaveButton,
  LeaveCheckbox,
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
import {
  formatLeaveDate,
  formatLeaveDays,
  leaveNeedsClientApproval,
} from "../../utils/leaveUtils";
import { useAuth } from "../../hooks/useAuth";
import LeaveClientApproval from "../../components/leave/LeaveClientApproval";
import LeaveSplitNote from "../../components/leave/LeaveSplitNote";
import LeaveSplitPreview from "../../components/leave/LeaveSplitPreview";
import { useLeavePreview } from "../../hooks/useLeavePreview";
import PageMessage from "../../components/common/PageMessage";

const initialAdminLeaveForm = {
  employee_id: "",
  leave_type_id: "",
  start_date: "",
  end_date: "",
  is_half_day: false,
  reason: "",
};

export default function ManagerLeavePage() {
  const { role, profile } = useAuth();
  const [requests, setRequests] = useState([]);
  const [approvedRequests, setApprovedRequests] = useState([]);
  const [employees, setEmployees] = useState([]);
  const [leaveTypes, setLeaveTypes] = useState([]);
  const [adminLeaveForm, setAdminLeaveForm] = useState(initialAdminLeaveForm);
  const [adminOptionsLoading, setAdminOptionsLoading] = useState(true);
  const [adminSubmitting, setAdminSubmitting] = useState(false);
  const [adminProofFile, setAdminProofFile] = useState(null);
  const [adminProofKey, setAdminProofKey] = useState(0);
  const [comments, setComments] = useState({});
  const [loading, setLoading] = useState(true);
  const [actionId, setActionId] = useState("");
  const [error, setError] = useState("");
  const [success, setSuccess] = useState("");

  async function loadRequests(showLoading = true) {
    if (showLoading) setLoading(true);
    setError("");

    try {
      const [pendingData, approvedData] = await Promise.all([
        getPendingLeaveApprovals(),
        getApprovedLeaveRequestsForManager(),
      ]);
      setRequests(pendingData);
      setApprovedRequests(approvedData);
    } catch (err) {
      setError(err.message || "Unable to load pending leave requests.");
    } finally {
      if (showLoading) setLoading(false);
    }
  }

  useEffect(() => {
    let active = true;

    Promise.all([
      getPendingLeaveApprovals(),
      getApprovedLeaveRequestsForManager(),
    ])
      .then(([pendingData, approvedData]) => {
        if (active) {
          setRequests(pendingData);
          setApprovedRequests(approvedData);
        }
      })
      .catch((err) => {
        if (active) {
          setError(err.message || "Unable to load pending leave requests.");
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, []);

  useEffect(() => {
    if (role !== "admin") return undefined;

    let active = true;

    Promise.all([getEmployees(), getLeaveTypes()])
      .then(([employeeData, leaveTypeData]) => {
        if (!active) return;
        setEmployees(employeeData.filter((employee) => employee.is_active));
        setLeaveTypes(leaveTypeData);
      })
      .catch((err) => {
        if (active) {
          setError(err.message || "Unable to load employee leave options.");
        }
      })
      .finally(() => {
        if (active) setAdminOptionsLoading(false);
      });

    return () => {
      active = false;
    };
  }, [role]);

  const selectedAdminEmployee = employees.find(
    (employee) => employee.id === adminLeaveForm.employee_id,
  );

  const adminLeaveTypeIsPaid = Boolean(
    leaveTypes.find((type) => type.id === adminLeaveForm.leave_type_id)?.is_paid,
  );

  // How the on-behalf request would be booked (paid vs Leave Without Pay), shown before submitting.
  const adminLeavePreview = useLeavePreview({
    enabled:
      role === "admin" &&
      Boolean(adminLeaveForm.employee_id) &&
      Boolean(
        leaveTypes.find((type) => type.id === adminLeaveForm.leave_type_id)
          ?.deducts_balance,
      ),
    employeeId: adminLeaveForm.employee_id,
    leaveTypeId: adminLeaveForm.leave_type_id,
    startDate: adminLeaveForm.start_date,
    endDate: adminLeaveForm.end_date,
    isHalfDay: adminLeaveForm.is_half_day,
    halfDayDate: adminLeaveForm.start_date,
  });

  // Paid leave needs the client's approval, unless every day would be booked as Leave Without Pay.
  const adminProofRequired =
    adminLeaveTypeIsPaid &&
    !(adminLeavePreview?.uses_balance && Number(adminLeavePreview.paid_days) === 0);

  function handleAdminLeaveChange(event) {
    const { name, value, type, checked } = event.target;

    setAdminLeaveForm((current) => {
      const next = {
        ...current,
        [name]: type === "checkbox" ? checked : value,
      };

      if (
        name === "start_date" &&
        current.end_date &&
        current.end_date < value
      ) {
        next.end_date = "";
      }

      return next;
    });
  }

  async function handleAdminLeaveSubmit(event) {
    event.preventDefault();
    setError("");
    setSuccess("");

    if (
      !adminLeaveForm.employee_id ||
      !adminLeaveForm.leave_type_id ||
      !adminLeaveForm.start_date ||
      !adminLeaveForm.end_date ||
      !adminLeaveForm.reason.trim()
    ) {
      setError("Select an employee, leave type, dates, and reason.");
      return;
    }

    if (adminLeaveForm.end_date < adminLeaveForm.start_date) {
      setError("End date cannot be before start date.");
      return;
    }

    if (adminProofRequired && !adminProofFile) {
      setError("Attach the client's approval. Paid leave can't be approved without it.");
      return;
    }

    setAdminSubmitting(true);

    try {
      const created = await createLeaveRequestForEmployee({
        ...adminLeaveForm,
        reason: adminLeaveForm.reason.trim(),
      });
      let proofNote = "";
      if (adminProofFile && created?.id) {
        const paidPart =
          (created.parts || []).find(
            (part) => part.leave_type_id === adminLeaveForm.leave_type_id,
          ) || created;
        try {
          await uploadLeaveProof(paidPart, adminProofFile);
        } catch (uploadError) {
          proofNote = ` The client approval wasn't attached (${uploadError.message}). Attach it from the pending list below; the leave can't be approved without it.`;
        }
      }
      setAdminLeaveForm(initialAdminLeaveForm);
      setAdminProofFile(null);
      setAdminProofKey((key) => key + 1);
      setSuccess(
        `Leave request submitted for the employee and sent for manager approval.${splitMessage(created)}${proofNote}`,
      );
      await loadRequests(false);
    } catch (err) {
      setError(err.message || "Unable to submit leave for the employee.");
    } finally {
      setAdminSubmitting(false);
    }
  }

  function handleCommentChange(id, value) {
    setComments((current) => ({ ...current, [id]: value }));
  }

  function clearComment(id) {
    setComments((current) => {
      const next = { ...current };
      delete next[id];
      return next;
    });
  }

  async function handleApprove(request) {
    const id = request.id;
    setError("");
    setSuccess("");

    const dates =
      request.start_date === request.end_date
        ? formatLeaveDate(request.start_date)
        : `${formatLeaveDate(request.start_date)} to ${formatLeaveDate(request.end_date)}`;
    if (
      !window.confirm(
        `Approve ${request.leave_type?.name || "leave"} for ${request.employee?.full_name || "this employee"}: ` +
          `${dates} (${formatLeaveDays(request.calculated_days)})?`,
      )
    ) {
      return;
    }

    setActionId(id);

    try {
      await approveLeaveRequest(id, comments[id]?.trim() || "");
      setSuccess("Leave request approved successfully.");
      clearComment(id);
      await loadRequests(false);
    } catch (err) {
      setError(err.message || "Unable to approve leave request.");
    } finally {
      setActionId("");
    }
  }

  async function handleReject(id) {
    setError("");
    setSuccess("");

    if (!comments[id]?.trim()) {
      setError("Please add a rejection reason before rejecting the request.");
      return;
    }

    setActionId(id);

    try {
      await rejectLeaveRequest(id, comments[id].trim());
      setSuccess("Leave request rejected successfully.");
      clearComment(id);
      await loadRequests(false);
    } catch (err) {
      setError(err.message || "Unable to reject leave request.");
    } finally {
      setActionId("");
    }
  }

  async function handleRevoke(id) {
    setError("");
    setSuccess("");

    if (!comments[id]?.trim()) {
      setError("Please add a reason before revoking approved leave.");
      return;
    }

    if (!window.confirm("Revoke this approved leave and restore its balance?")) {
      return;
    }

    setActionId(id);

    try {
      await revokeLeaveRequest(id, comments[id].trim());
      setSuccess("Approved leave revoked and balance restored.");
      clearComment(id);
      await loadRequests(false);
    } catch (err) {
      setError(err.message || "Unable to revoke approved leave.");
    } finally {
      setActionId("");
    }
  }

  if (loading) {
    return <LoadingText>Loading pending leave requests...</LoadingText>;
  }

  return (
    <LeavePage
      icon={Users}
      title="Manager Leave Approvals"
      description="Review employee leave requests awaiting manager approval."
      headerContent={
        <div
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(2, minmax(140px, 1fr))",
            gap: 10,
          }}
        >
          {[
            ["PENDING REQUESTS", requests.length],
            ["APPROVED THIS FY", approvedRequests.length],
          ].map(([label, value]) => (
            <div
              key={label}
              style={{
                minWidth: 140,
                padding: 14,
                border: "1px solid rgba(255,255,255,0.14)",
                borderRadius: 16,
                background: "rgba(255,255,255,0.08)",
              }}
            >
              <div style={{ color: "#93c5fd", fontSize: 11, fontWeight: 850 }}>
                {label}
              </div>
              <div style={{ marginTop: 5, fontSize: 22, fontWeight: 900 }}>
                {value}
              </div>
            </div>
          ))}
        </div>
      }
    >
      <PageMessage tone="error" onClose={() => setError("")}>{error}</PageMessage>
      <PageMessage tone="success" onClose={() => setSuccess("")}>{success}</PageMessage>

      {role === "admin" && (
        <LeaveSection
          icon={CalendarPlus}
          title="Apply Leave for Employee"
          description="Submit a leave request on behalf of an employee. The request follows the normal manager approval workflow."
        >
          <form onSubmit={handleAdminLeaveSubmit}>
            <FormGrid minWidth={210}>
              <LeaveField label="Employee" required>
                <SelectField
                  name="employee_id"
                  value={adminLeaveForm.employee_id}
                  onChange={handleAdminLeaveChange}
                  disabled={adminOptionsLoading || adminSubmitting}
                  style={inputStyle}
                >
                  <option value="">
                    {adminOptionsLoading
                      ? "Loading employees..."
                      : "Select employee"}
                  </option>
                  {employees.map((employee) => (
                    <option key={employee.id} value={employee.id}>
                      {employee.full_name}
                      {employee.designation
                        ? ` — ${employee.designation}`
                        : ""}
                    </option>
                  ))}
                </SelectField>
              </LeaveField>

              <LeaveField label="Leave Type" required>
                <SelectField
                  name="leave_type_id"
                  value={adminLeaveForm.leave_type_id}
                  onChange={handleAdminLeaveChange}
                  disabled={adminOptionsLoading || adminSubmitting}
                  style={inputStyle}
                >
                  <option value="">Select leave type</option>
                  {leaveTypes.map((leaveType) => (
                    <option key={leaveType.id} value={leaveType.id}>
                      {leaveType.name}
                    </option>
                  ))}
                </SelectField>
              </LeaveField>

              <LeaveField label="Start Date" required>
                <input
                  type="date"
                  name="start_date"
                  value={adminLeaveForm.start_date}
                  onChange={handleAdminLeaveChange}
                  disabled={adminSubmitting}
                  onClick={(event) => event.currentTarget.showPicker?.()}
                  style={{
                    ...inputStyle,
                    cursor: adminSubmitting ? "not-allowed" : "pointer",
                    colorScheme: "light",
                  }}
                />
              </LeaveField>

              <LeaveField label="End Date" required>
                <input
                  type="date"
                  name="end_date"
                  value={adminLeaveForm.end_date}
                  min={adminLeaveForm.start_date || undefined}
                  onChange={handleAdminLeaveChange}
                  disabled={adminSubmitting}
                  onClick={(event) => event.currentTarget.showPicker?.()}
                  style={{
                    ...inputStyle,
                    cursor: adminSubmitting ? "not-allowed" : "pointer",
                    colorScheme: "light",
                  }}
                />
              </LeaveField>

              <LeaveField label="Leave Duration">
                <LeaveCheckbox
                  name="is_half_day"
                  label="Half-day on start date"
                  checked={adminLeaveForm.is_half_day}
                  onChange={handleAdminLeaveChange}
                  disabled={adminSubmitting}
                />
              </LeaveField>

              <LeaveField label="Reason" required fullWidth>
                <textarea
                  name="reason"
                  rows="3"
                  value={adminLeaveForm.reason}
                  onChange={handleAdminLeaveChange}
                  disabled={adminSubmitting}
                  placeholder="Reason for applying on behalf of the employee"
                  style={{
                    ...inputStyle,
                    minHeight: 82,
                    resize: "vertical",
                  }}
                />
              </LeaveField>
              {adminProofRequired && (
                <LeaveField
                  label="Client approval"
                  required
                  fullWidth
                  hint="The client's approval email or a screenshot (PNG, JPG, PDF, EML, MSG, up to 5 MB). Paid leave can't be approved without it."
                >
                  <input
                    key={adminProofKey}
                    type="file"
                    accept={LEAVE_PROOF_ACCEPT}
                    disabled={adminSubmitting}
                    onChange={(event) => setAdminProofFile(event.target.files?.[0] || null)}
                    style={{ fontSize: 13 }}
                  />
                </LeaveField>
              )}
            </FormGrid>

            <LeaveSplitPreview
              preview={adminLeavePreview}
              subject={
                selectedAdminEmployee?.full_name
                  ? `${selectedAdminEmployee.full_name}'s`
                  : "The employee's"
              }
            />

            <div style={{ marginTop: 16 }}>
              <LeaveButton
                type="submit"
                icon={CalendarPlus}
                disabled={adminSubmitting || adminOptionsLoading}
              >
                {adminSubmitting ? "Submitting..." : "Submit for Approval"}
              </LeaveButton>
            </div>
          </form>
        </LeaveSection>
      )}

      <div style={{ marginTop: role === "admin" ? 18 : 0 }}>
      <LeaveSection
        icon={Inbox}
        title="Pending Requests"
        description={`${requests.length} request${requests.length === 1 ? "" : "s"} awaiting your action.`}
      >
        <LeaveTable
          headers={[
            "Employee / Leave",
            "Dates / Days",
            "Reason",
            "Comments",
            "Action",
          ]}
          columnWidths={["22%", "18%", "21%", "22%", "17%"]}
        >
          {requests.length === 0 ? (
            <EmptyTableRow colSpan={5}>No pending leave requests.</EmptyTableRow>
          ) : (
            requests.map((request) => (
              <tr key={request.id}>
                <td style={tableCellStyle}>
                  <strong style={{ color: "#0f172a" }}>
                    {request.employee?.full_name || "Employee"}
                  </strong>
                  <div style={{ marginTop: 4, color: "#64748b", fontSize: 12 }}>
                    {request.employee?.employee_code || "-"} ·{" "}
                    {request.employee?.designation || "-"}
                  </div>
                  <div
                    style={{
                      marginTop: 6,
                      color: "#2563eb",
                      fontSize: 12,
                      fontWeight: 750,
                    }}
                  >
                    {request.leave_type?.name || "Leave"}
                  </div>
                  <LeaveSplitNote request={request} />
                  {request.submitted_on_behalf && (
                    <div
                      style={{
                        marginTop: 5,
                        color: "#7c3aed",
                        fontSize: 10,
                        fontWeight: 800,
                        textTransform: "uppercase",
                      }}
                    >
                      Applied by admin
                    </div>
                  )}
                </td>
                <td style={tableCellStyle}>
                  {formatLeaveDate(request.start_date)} to{" "}
                  {formatLeaveDate(request.end_date)}
                  <div style={{ marginTop: 5, color: "#64748b", fontSize: 12 }}>
                    {formatLeaveDays(request.calculated_days)}
                  </div>
                </td>
                <td style={tableCellStyle}>
                  {request.reason || "-"}
                  <LeaveClientApproval
                    request={request}
                    mode={
                      request.submitted_by && request.submitted_by === profile?.id
                        ? "applicant"
                        : "view"
                    }
                    onChanged={() => loadRequests(false)}
                  />
                </td>
                <td style={tableCellStyle}>
                  <div style={{ position: "relative" }}>
                    <MessageSquare
                      size={15}
                      color="#94a3b8"
                      style={{ position: "absolute", left: 11, top: 12 }}
                    />
                    <textarea
                      rows="2"
                      value={comments[request.id] || ""}
                      onChange={(event) =>
                        handleCommentChange(request.id, event.target.value)
                      }
                      placeholder="Optional for approval, required for rejection"
                      style={{
                        ...inputStyle,
                        paddingLeft: 34,
                        minHeight: 52,
                        paddingTop: 8,
                        paddingBottom: 8,
                        fontSize: 12,
                        resize: "vertical",
                      }}
                    />
                  </div>
                </td>
                <td style={tableCellStyle}>
                  <div style={{ display: "grid", gap: 8 }}>
                    <LeaveButton
                      type="button"
                      icon={Check}
                      disabled={
                        Boolean(actionId) ||
                        (leaveNeedsClientApproval(request) && !request.attachment_path)
                      }
                      title={
                        leaveNeedsClientApproval(request) && !request.attachment_path
                          ? "The employee must attach the client's approval first."
                          : undefined
                      }
                      onClick={() => handleApprove(request)}
                      style={{ borderRadius: 10, padding: "8px 11px", whiteSpace: "nowrap" }}
                    >
                      {actionId === request.id ? "Saving..." : "Approve"}
                    </LeaveButton>
                    <LeaveButton
                      type="button"
                      variant="danger"
                      icon={X}
                      disabled={Boolean(actionId)}
                      onClick={() => handleReject(request.id)}
                      style={{ borderRadius: 10, padding: "8px 11px", whiteSpace: "nowrap" }}
                    >
                      Reject
                    </LeaveButton>
                  </div>
                </td>
              </tr>
            ))
          )}
        </LeaveTable>
      </LeaveSection>
      </div>

      <div style={{ marginTop: 18 }}>
        <LeaveSection
          icon={History}
          title="Approved Leave"
          description="Revoke an approval only when a correction is required. The deducted balance will be restored."
        >
          <LeaveTable
            headers={[
              "Employee / Leave",
              "Dates / Days",
              "Reason",
              "Revocation Reason",
              "Action",
            ]}
            columnWidths={["22%", "18%", "22%", "23%", "15%"]}
          >
            {approvedRequests.length === 0 ? (
              <EmptyTableRow colSpan={5}>
                No approved leave requests in the current leave year.
              </EmptyTableRow>
            ) : (
              approvedRequests.map((request) => (
                <tr key={request.id}>
                  <td style={tableCellStyle}>
                    <strong style={{ color: "#0f172a" }}>
                      {request.employee?.full_name || "Employee"}
                    </strong>
                    <div style={{ marginTop: 4, color: "#64748b", fontSize: 12 }}>
                      {request.employee?.employee_code || "-"} ·{" "}
                      {request.employee?.designation || "-"}
                    </div>
                    <div
                      style={{
                        marginTop: 6,
                        color: "#2563eb",
                        fontSize: 12,
                        fontWeight: 750,
                      }}
                    >
                      {request.leave_type?.name || "Leave"}
                    </div>
                    <LeaveSplitNote request={request} />
                    {request.submitted_on_behalf && (
                      <div
                        style={{
                          marginTop: 5,
                          color: "#7c3aed",
                          fontSize: 10,
                          fontWeight: 800,
                          textTransform: "uppercase",
                        }}
                      >
                        Applied by admin
                      </div>
                    )}
                  </td>
                  <td style={tableCellStyle}>
                    {formatLeaveDate(request.start_date)} to{" "}
                    {formatLeaveDate(request.end_date)}
                    <div style={{ marginTop: 5, color: "#64748b", fontSize: 12 }}>
                      {formatLeaveDays(request.calculated_days)}
                    </div>
                  </td>
                  <td style={tableCellStyle}>
                    {request.reason || "-"}
                    <LeaveClientApproval
                      request={request}
                      mode={
                      request.submitted_by && request.submitted_by === profile?.id
                        ? "applicant"
                        : "view"
                    }
                      onChanged={() => loadRequests(false)}
                    />
                  </td>
                  <td style={tableCellStyle}>
                    <textarea
                      rows="2"
                      value={comments[request.id] || ""}
                      onChange={(event) =>
                        handleCommentChange(request.id, event.target.value)
                      }
                      placeholder="Required reason"
                      style={{
                        ...inputStyle,
                        minHeight: 52,
                        padding: "8px 9px",
                        fontSize: 12,
                        resize: "vertical",
                      }}
                    />
                  </td>
                  <td style={tableCellStyle}>
                    <LeaveButton
                      type="button"
                      variant="danger"
                      icon={RotateCcw}
                      disabled={Boolean(actionId)}
                      onClick={() => handleRevoke(request.id)}
                      style={{ borderRadius: 10, padding: "8px 11px", whiteSpace: "nowrap" }}
                    >
                      {actionId === request.id ? "Revoking..." : "Revoke"}
                    </LeaveButton>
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
