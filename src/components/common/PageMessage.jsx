import { useEffect } from "react";
import { AlertCircle, CheckCircle2, X } from "lucide-react";

const SUCCESS_HIDE_MS = 6000;

// A page-level error or success message. It sits at the top of the page but sticks to the
// top of the visible area, so it shows wherever the person has scrolled to when it appears.
// Success messages hide themselves after a few seconds; errors stay until closed.
export default function PageMessage({ tone = "error", children, onClose }) {
  const isError = tone === "error";
  const Icon = isError ? AlertCircle : CheckCircle2;
  const text = typeof children === "string" ? children : "";

  useEffect(() => {
    if (isError || !onClose) return undefined;
    const timer = window.setTimeout(onClose, SUCCESS_HIDE_MS);
    return () => window.clearTimeout(timer);
    // Restart the timer only when the message itself changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isError, text]);

  if (!children) return null;

  return (
    <div
      role={isError ? "alert" : "status"}
      className="page-message"
      style={{
        position: "sticky",
        top: 8,
        zIndex: 900,
        display: "flex",
        alignItems: "center",
        gap: 10,
        margin: "0 0 16px",
        padding: "12px 12px 12px 14px",
        border: `1px solid ${isError ? "#fecaca" : "#bbf7d0"}`,
        borderRadius: 14,
        background: isError ? "#fef2f2" : "#ecfdf5",
        color: isError ? "#991b1b" : "#166534",
        fontSize: 14,
        fontWeight: 700,
        boxShadow: "0 10px 28px rgba(15, 23, 42, 0.14)",
      }}
    >
      <Icon size={18} style={{ flexShrink: 0 }} />
      <div style={{ flex: 1, minWidth: 0, overflowWrap: "anywhere" }}>{children}</div>
      {onClose && (
        <button
          type="button"
          onClick={onClose}
          aria-label="Close message"
          style={{
            display: "inline-flex",
            alignItems: "center",
            justifyContent: "center",
            flexShrink: 0,
            width: 32,
            height: 32,
            border: 0,
            borderRadius: 8,
            background: "transparent",
            color: "inherit",
            cursor: "pointer",
          }}
        >
          <X size={16} />
        </button>
      )}
    </div>
  );
}
