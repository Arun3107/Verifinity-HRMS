import { useId, useRef, useState } from "react";
import { Info } from "lucide-react";

// Small "i" next to a label; shows a short explanation on hover, keyboard focus or tap.
export default function InfoTip({ text }) {
  const [open, setOpenState] = useState(false);
  const [align, setAlign] = useState("center");
  const anchorRef = useRef(null);

  // Open toward the side with room so the tip never runs off the screen.
  function setOpen(value) {
    if (value && anchorRef.current) {
      const { left, right } = anchorRef.current.getBoundingClientRect();
      const half = 130;
      setAlign(left < half ? "left" : window.innerWidth - right < half ? "right" : "center");
    }
    setOpenState(value);
  }
  const id = useId();

  if (!text) return null;

  return (
    <span
      ref={anchorRef}
      style={{ position: "relative", display: "inline-flex", verticalAlign: "middle", marginLeft: 6 }}
      onMouseEnter={() => setOpen(true)}
      onMouseLeave={() => setOpen(false)}
    >
      <button
        type="button"
        aria-label="More information"
        aria-describedby={open ? id : undefined}
        onFocus={() => setOpen(true)}
        onBlur={() => setOpen(false)}
        onClick={(event) => {
          // Inside a checkbox label, a click must not toggle the checkbox.
          event.preventDefault();
          event.stopPropagation();
          setOpen(true);
        }}
        style={{
          display: "inline-grid",
          placeItems: "center",
          width: 16,
          height: 16,
          padding: 0,
          border: 0,
          borderRadius: 999,
          background: "transparent",
          color: open ? "#2563eb" : "#94a3b8",
          cursor: "help",
        }}
      >
        <Info size={14} strokeWidth={2.4} />
      </button>
      {open && (
        <span
          id={id}
          role="tooltip"
          style={{
            position: "absolute",
            zIndex: 50,
            bottom: "calc(100% + 8px)",
            ...(align === "left"
              ? { left: -4 }
              : align === "right"
                ? { right: -4 }
                : { left: "50%", transform: "translateX(-50%)" }),
            width: 240,
            padding: "9px 11px",
            borderRadius: 10,
            background: "#0f172a",
            color: "#f8fafc",
            fontSize: 12,
            fontWeight: 500,
            lineHeight: 1.45,
            letterSpacing: 0,
            textTransform: "none",
            boxShadow: "0 12px 30px rgba(15,23,42,0.25)",
            pointerEvents: "none",
          }}
        >
          {text}
        </span>
      )}
    </span>
  );
}
