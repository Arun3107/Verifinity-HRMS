import { useEffect } from "react";

// In-app confirmation box. Escape or a click outside cancels.
export default function ConfirmDialog({
  title,
  children,
  confirmLabel = "Confirm",
  cancelLabel = "Cancel",
  busy = false,
  onConfirm,
  onCancel,
}) {
  useEffect(() => {
    function handleKey(event) {
      if (event.key === "Escape" && !busy) onCancel();
    }
    window.addEventListener("keydown", handleKey);
    return () => window.removeEventListener("keydown", handleKey);
  }, [busy, onCancel]);

  return (
    <div
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget && !busy) onCancel();
      }}
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 1000,
        display: "grid",
        placeItems: "center",
        padding: 16,
        background: "rgba(15, 23, 42, 0.45)",
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="confirm-dialog-title"
        style={{
          width: "100%",
          maxWidth: 460,
          padding: 22,
          borderRadius: 18,
          background: "#ffffff",
          boxShadow: "0 24px 60px rgba(15, 23, 42, 0.25)",
          boxSizing: "border-box",
        }}
      >
        <div
          id="confirm-dialog-title"
          style={{ fontSize: 17, fontWeight: 900, color: "#0f172a" }}
        >
          {title}
        </div>
        <div style={{ marginTop: 10, fontSize: 13, lineHeight: 1.5, color: "#334155" }}>
          {children}
        </div>
        <div style={{ display: "flex", justifyContent: "flex-end", gap: 10, marginTop: 20 }}>
          <button
            type="button"
            onClick={onCancel}
            disabled={busy}
            style={{
              padding: "9px 16px",
              border: "1px solid #cbd5e1",
              borderRadius: 10,
              background: "#ffffff",
              color: "#334155",
              fontWeight: 800,
              cursor: busy ? "not-allowed" : "pointer",
            }}
          >
            {cancelLabel}
          </button>
          <button
            type="button"
            autoFocus
            onClick={onConfirm}
            disabled={busy}
            style={{
              padding: "9px 16px",
              border: 0,
              borderRadius: 10,
              background: "#2563eb",
              color: "#ffffff",
              fontWeight: 850,
              cursor: busy ? "wait" : "pointer",
              opacity: busy ? 0.65 : 1,
            }}
          >
            {busy ? "Saving..." : confirmLabel}
          </button>
        </div>
      </div>
    </div>
  );
}
