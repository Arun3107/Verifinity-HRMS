import { useRef, useState } from "react";
import { AlertTriangle, CheckCircle2, Paperclip, Trash2 } from "lucide-react";
import {
  LEAVE_PROOF_ACCEPT,
  openLeaveProof,
  removeLeaveProof,
  uploadLeaveProof,
} from "../../services/leaveService";
import { leaveNeedsClientApproval } from "../../utils/leaveUtils";

const PENDING_STATUSES = ["pending_manager", "pending_hr"];

// The client's approval of one leave request.
//   mode "applicant": whoever applied (the employee, or the person who applied on their
//                     behalf) attaches, replaces or removes the file while the leave is pending.
//   mode "view":      approvers and others review it: status and opening the file only.
// Paid leave needs the file before it can be approved; approving it marks it client approved.
export default function LeaveClientApproval({ request, mode, onChanged }) {
  const [busy, setBusy] = useState(false);
  const [errorText, setErrorText] = useState("");
  const inputRef = useRef(null);

  const needsApproval = leaveNeedsClientApproval(request);
  const hasProof = Boolean(request.attachment_path);
  const isPending = PENDING_STATUSES.includes(request.status);
  const canChange = mode === "applicant" && isPending && !request.client_approved;

  async function run(action) {
    setErrorText("");
    setBusy(true);
    try {
      await action();
      await onChanged?.();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Something went wrong.");
    } finally {
      setBusy(false);
    }
  }

  function handleFile(event) {
    const file = event.target.files?.[0];
    event.target.value = "";
    if (file) run(() => uploadLeaveProof(request, file));
  }

  async function handleOpen() {
    setErrorText("");
    try {
      await openLeaveProof(request.attachment_path);
    } catch (error) {
      setErrorText(error.message || "Unable to open the file.");
    }
  }

  if (!needsApproval && !hasProof) return null;

  let status = null;
  if (request.client_approved) {
    status = (
      <span title="The client approved this leave, so it is billable." style={{ ...statusStyle, color: "#166534" }}>
        <CheckCircle2 size={13} /> Client approved
      </span>
    );
  } else if (needsApproval && isPending && !hasProof) {
    status = (
      <span style={{ ...statusStyle, color: "#b45309" }}>
        <AlertTriangle size={13} />
        {mode === "applicant"
          ? "Attach the client's approval so this can be approved"
          : "No client approval attached. The employee must attach it before this can be approved."}
      </span>
    );
  } else if (needsApproval && isPending && hasProof && mode === "view") {
    status = <span style={{ ...statusStyle, color: "#334155" }}>Client approval attached. Review it before approving.</span>;
  }

  return (
    <div style={{ marginTop: 8, fontSize: 11 }}>
      {status}

      <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 6, marginTop: status ? 4 : 0 }}>
        {hasProof && (
          <button type="button" onClick={handleOpen} style={linkStyle} title="Open in a new tab">
            <Paperclip size={12} /> {request.attachment_file_name || "Client approval"}
          </button>
        )}
        {canChange && hasProof && (
          <>
            <button type="button" disabled={busy} onClick={() => inputRef.current?.click()} style={linkStyle}>
              {busy ? "Uploading..." : "Replace"}
            </button>
            <button
              type="button"
              disabled={busy}
              onClick={() => {
                if (window.confirm("Remove the client approval file? Paid leave can't be approved without it.")) {
                  run(() => removeLeaveProof(request.id));
                }
              }}
              aria-label="Remove the client approval file"
              style={{ ...linkStyle, color: "#b91c1c" }}
            >
              <Trash2 size={12} />
            </button>
          </>
        )}
        {canChange && !hasProof && (
          <button
            type="button"
            disabled={busy}
            onClick={() => inputRef.current?.click()}
            title="PNG, JPG, PDF, EML or MSG, up to 5 MB. Only the employee, their manager and Admin/HR can see it."
            style={{ ...linkStyle, padding: "2px 8px", border: "1px solid #cbd5e1", borderRadius: 7 }}
          >
            <Paperclip size={12} /> {busy ? "Uploading..." : "Attach client approval"}
          </button>
        )}
        {canChange && (
          <input ref={inputRef} type="file" accept={LEAVE_PROOF_ACCEPT} onChange={handleFile} style={{ display: "none" }} />
        )}
      </div>

      {errorText && <div style={{ marginTop: 4, color: "#b91c1c", fontWeight: 700 }}>{errorText}</div>}
    </div>
  );
}

const statusStyle = {
  display: "inline-flex",
  alignItems: "flex-start",
  gap: 4,
  fontWeight: 800,
  lineHeight: 1.35,
};

const linkStyle = {
  display: "inline-flex",
  alignItems: "center",
  gap: 4,
  padding: 0,
  border: 0,
  background: "transparent",
  color: "#1d4ed8",
  fontSize: 11,
  fontWeight: 800,
  cursor: "pointer",
};
