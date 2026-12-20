import { useRef, useState } from "react";
import { CheckCircle2, Paperclip, Trash2 } from "lucide-react";
import {
  LEAVE_PROOF_ACCEPT,
  openLeaveProof,
  removeLeaveProof,
  setLeaveClientApproved,
  uploadLeaveProof,
} from "../../services/leaveService";

const OPEN_STATUSES = ["pending_manager", "pending_hr", "approved"];

// Client approval for one leave request.
//   mode "employee": attach / open / remove the client's approval on your own leave.
//   mode "admin":    the same, plus tick or untick "client approved" (Admin/HR).
//   mode "view":     status, plus opening the file (the employee's reporting manager).
export default function LeaveClientApproval({ request, mode, onChanged }) {
  const [busy, setBusy] = useState(false);
  const [errorText, setErrorText] = useState("");
  const inputRef = useRef(null);

  const canChange = mode !== "view" && OPEN_STATUSES.includes(request.status);
  const hasProof = Boolean(request.attachment_path);
  const isLwp = request.leave_type?.code === "lwp";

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

  if (isLwp && !hasProof && !request.client_approved) return null;

  return (
    <div style={{ marginTop: 8, fontSize: 11 }}>
      {request.client_approved ? (
        <span
          title="The client approved this leave, so it is billable."
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 4,
            color: "#166534",
            fontWeight: 800,
          }}
        >
          <CheckCircle2 size={13} /> Client approved
        </span>
      ) : (
        mode !== "employee" && (
          <span style={{ color: "#64748b", fontWeight: 700 }}>Not client approved</span>
        )
      )}

      {mode === "view" && hasProof && (
        <div style={{ marginTop: 4 }}>
          <button type="button" onClick={handleOpen} style={linkStyle} title="Open in a new tab">
            <Paperclip size={12} /> {request.attachment_file_name || "Client approval"}
          </button>
        </div>
      )}

      {mode !== "view" && (
        <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 6, marginTop: 4 }}>
          {hasProof ? (
            <>
              <button type="button" onClick={handleOpen} style={linkStyle} title="Open in a new tab">
                <Paperclip size={12} /> {request.attachment_file_name || "Client approval"}
              </button>
              {canChange && !request.client_approved && (
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => {
                    if (window.confirm("Remove the client approval file?")) {
                      run(() => removeLeaveProof(request.id));
                    }
                  }}
                  aria-label="Remove the client approval file"
                  style={{ ...linkStyle, color: "#b91c1c" }}
                >
                  <Trash2 size={12} />
                </button>
              )}
            </>
          ) : (
            canChange && (
              <button
                type="button"
                disabled={busy}
                onClick={() => inputRef.current?.click()}
                title="PNG, JPG, PDF, EML or MSG, up to 5 MB. Only the employee, their manager and Admin/HR can see it."
                style={linkStyle}
              >
                <Paperclip size={12} /> {busy ? "Uploading..." : "Attach client approval"}
              </button>
            )
          )}
          {canChange && hasProof && !request.client_approved && (
            <button type="button" disabled={busy} onClick={() => inputRef.current?.click()} style={linkStyle}>
              Replace
            </button>
          )}
          {mode === "admin" && canChange && (
            <button
              type="button"
              disabled={busy || (!hasProof && !request.client_approved)}
              onClick={() => run(() => setLeaveClientApproved(request.id, !request.client_approved))}
              title={
                hasProof || request.client_approved
                  ? "Client-approved leave is billable at the site's leave hours."
                  : "Attach the client's approval first."
              }
              style={{
                ...linkStyle,
                padding: "2px 8px",
                border: "1px solid #cbd5e1",
                borderRadius: 7,
                opacity: busy || (!hasProof && !request.client_approved) ? 0.5 : 1,
              }}
            >
              {request.client_approved ? "Undo client approval" : "Mark client approved"}
            </button>
          )}
          <input
            ref={inputRef}
            type="file"
            accept={LEAVE_PROOF_ACCEPT}
            onChange={handleFile}
            style={{ display: "none" }}
          />
        </div>
      )}

      {errorText && (
        <div style={{ marginTop: 4, color: "#b91c1c", fontWeight: 700 }}>{errorText}</div>
      )}
    </div>
  );
}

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
