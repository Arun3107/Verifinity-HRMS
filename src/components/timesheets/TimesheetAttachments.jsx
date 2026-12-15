import { useCallback, useEffect, useRef, useState } from "react";
import { FileText, Image, Mail, Paperclip, Trash2, X } from "lucide-react";
import {
  ATTACHMENT_ACCEPT,
  ATTACHMENT_MAX_PER_DAY,
  createAttachmentSignedUrl,
  formatFileSize,
  formatTimesheetDate,
  getEntryAttachments,
  removeEntryAttachment,
  uploadEntryAttachment,
} from "../../services/timesheetService";

function fileIcon(mimeType) {
  if (mimeType.startsWith("image/")) return Image;
  if (mimeType === "application/pdf") return FileText;
  return Mail;
}

// List of a day's attachments, with attach and remove when the day can be changed.
// Files are saved as soon as they are attached, separately from the hours.
export default function TimesheetAttachments({ entry, canChange, onChanged }) {
  const [attachments, setAttachments] = useState([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [errorText, setErrorText] = useState("");
  const inputRef = useRef(null);

  const load = useCallback(async () => {
    try {
      setAttachments(await getEntryAttachments(entry.id));
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to load attachments.");
    }
  }, [entry.id]);

  useEffect(() => {
    let active = true;
    getEntryAttachments(entry.id)
      .then((rows) => {
        if (active) setAttachments(rows);
      })
      .catch((error) => {
        console.error(error);
        if (active) setErrorText(error.message || "Unable to load attachments.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [entry.id]);

  async function handleFiles(event) {
    const files = Array.from(event.target.files || []);
    event.target.value = "";
    if (!files.length) return;

    setErrorText("");
    if (attachments.length + files.length > ATTACHMENT_MAX_PER_DAY) {
      setErrorText(
        `A day can have at most ${ATTACHMENT_MAX_PER_DAY} attachments. Remove one first.`,
      );
      return;
    }

    setBusy(true);
    const failures = [];
    for (const file of files) {
      try {
        await uploadEntryAttachment(entry, file);
      } catch (error) {
        console.error(error);
        failures.push(`${file.name}: ${error.message || "upload failed"}`);
      }
    }
    if (failures.length) setErrorText(failures.join(" · "));
    await load();
    setBusy(false);
    onChanged?.();
  }

  async function handleOpen(attachment) {
    setErrorText("");
    // Open the tab first so pop-up blockers allow it, then point it at the signed link.
    const tab = window.open("", "_blank");
    if (!tab) {
      setErrorText("Your browser blocked the new tab. Allow pop-ups for this site and try again.");
      return;
    }
    try {
      const url = await createAttachmentSignedUrl(attachment.storage_path);
      tab.opener = null;
      tab.location.href = url;
    } catch (error) {
      tab?.close();
      console.error(error);
      setErrorText(error.message || "Unable to open the file.");
    }
  }

  async function handleRemove(attachment) {
    if (!window.confirm(`Remove ${attachment.file_name}?`)) return;

    setErrorText("");
    setBusy(true);
    try {
      await removeEntryAttachment(attachment.id);
      await load();
      onChanged?.();
    } catch (error) {
      console.error(error);
      setErrorText(error.message || "Unable to remove the file.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div style={{ marginTop: 14 }}>
      <div
        style={{
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 10,
        }}
      >
        <div style={{ fontSize: 12, fontWeight: 800, color: "#475569" }}>
          Attachments{loading ? "" : ` (${attachments.length}/${ATTACHMENT_MAX_PER_DAY})`}
        </div>
        {canChange && (
          <>
            <button
              type="button"
              onClick={() => inputRef.current?.click()}
              disabled={busy || attachments.length >= ATTACHMENT_MAX_PER_DAY}
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: 6,
                padding: "6px 10px",
                border: "1px solid #cbd5e1",
                borderRadius: 9,
                background: "#ffffff",
                color: "#1d4ed8",
                fontSize: 12,
                fontWeight: 800,
                cursor: busy ? "wait" : "pointer",
                opacity:
                  busy || attachments.length >= ATTACHMENT_MAX_PER_DAY ? 0.55 : 1,
              }}
            >
              <Paperclip size={14} />
              {busy ? "Saving..." : "Attach file"}
            </button>
            <input
              ref={inputRef}
              type="file"
              accept={ATTACHMENT_ACCEPT}
              multiple
              onChange={handleFiles}
              style={{ display: "none" }}
            />
          </>
        )}
      </div>

      {canChange && (
        <div style={{ marginTop: 4, fontSize: 11, color: "#64748b" }}>
          Screenshots, PDFs or saved emails (PNG, JPG, PDF, EML, MSG), up to 5 MB
          each. Files are saved as soon as you attach them. Only the employee and Admin/HR
          can see them.
        </div>
      )}

      <div style={{ display: "grid", gap: 6, marginTop: 8 }}>
        {loading ? (
          <div style={{ fontSize: 12, color: "#64748b" }}>Loading...</div>
        ) : attachments.length === 0 ? (
          <div style={{ fontSize: 12, color: "#94a3b8" }}>No files attached.</div>
        ) : (
          attachments.map((attachment) => {
            const Icon = fileIcon(attachment.mime_type);
            return (
              <div
                key={attachment.id}
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 8,
                  padding: "7px 10px",
                  border: "1px solid #e2e8f0",
                  borderRadius: 10,
                  background: "#f8fafc",
                }}
              >
                <Icon size={15} color="#64748b" style={{ flexShrink: 0 }} />
                <button
                  type="button"
                  onClick={() => handleOpen(attachment)}
                  title="Open in a new tab"
                  style={{
                    flex: 1,
                    minWidth: 0,
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                    border: 0,
                    padding: 0,
                    background: "transparent",
                    color: "#1d4ed8",
                    fontSize: 12,
                    fontWeight: 750,
                    textAlign: "left",
                    cursor: "pointer",
                  }}
                >
                  {attachment.file_name}
                </button>
                <span style={{ fontSize: 11, color: "#64748b", flexShrink: 0 }}>
                  {formatFileSize(attachment.size_bytes)}
                </span>
                {canChange && (
                  <button
                    type="button"
                    onClick={() => handleRemove(attachment)}
                    disabled={busy}
                    title="Remove"
                    aria-label={`Remove ${attachment.file_name}`}
                    style={{
                      display: "inline-flex",
                      border: 0,
                      padding: 2,
                      background: "transparent",
                      color: "#b91c1c",
                      cursor: busy ? "wait" : "pointer",
                    }}
                  >
                    <Trash2 size={14} />
                  </button>
                )}
              </div>
            );
          })
        )}
      </div>

      {errorText && (
        <div
          style={{
            marginTop: 8,
            padding: 9,
            borderRadius: 10,
            background: "#fef2f2",
            color: "#b91c1c",
            fontSize: 12,
            fontWeight: 750,
          }}
        >
          {errorText}
        </div>
      )}
    </div>
  );
}

// Paperclip with the day's count; opens the attachments for viewing (and changing, if allowed).
export function AttachmentBadge({ count, onClick }) {
  if (!count) return null;

  return (
    <button
      type="button"
      onClick={onClick}
      title={`${count} attachment${count === 1 ? "" : "s"}`}
      aria-label={`View ${count} attachment${count === 1 ? "" : "s"}`}
      style={{
        display: "inline-flex",
        alignItems: "center",
        gap: 3,
        padding: "2px 7px",
        border: "1px solid #bfdbfe",
        borderRadius: 999,
        background: "#eff6ff",
        color: "#1d4ed8",
        fontSize: 11,
        fontWeight: 800,
        cursor: "pointer",
      }}
    >
      <Paperclip size={12} />
      {count}
    </button>
  );
}

export function TimesheetAttachmentsModal({ entry, canChange, onClose, onChanged }) {
  return (
    <div
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 100,
        display: "grid",
        placeItems: "center",
        padding: 20,
        background: "rgba(15, 23, 42, 0.58)",
      }}
    >
      <div
        style={{
          width: "min(520px, 100%)",
          padding: 22,
          borderRadius: 20,
          background: "#ffffff",
          boxShadow: "0 24px 60px rgba(15,23,42,0.3)",
        }}
      >
        <div
          style={{
            display: "flex",
            alignItems: "flex-start",
            justifyContent: "space-between",
            gap: 16,
          }}
        >
          <div>
            <div style={{ fontSize: 18, fontWeight: 900, color: "#0f172a" }}>
              Attachments
            </div>
            <div style={{ marginTop: 4, fontSize: 12, color: "#64748b" }}>
              {formatTimesheetDate(entry.work_date)}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close"
            style={{
              border: 0,
              background: "transparent",
              color: "#64748b",
              cursor: "pointer",
            }}
          >
            <X size={20} />
          </button>
        </div>
        <TimesheetAttachments entry={entry} canChange={canChange} onChanged={onChanged} />
      </div>
    </div>
  );
}
