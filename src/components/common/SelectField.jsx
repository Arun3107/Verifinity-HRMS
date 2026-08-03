import { ChevronDown } from "lucide-react";

export default function SelectField({
  children,
  wrapperStyle,
  arrowStyle,
  style,
  disabled,
  ...props
}) {
  return (
    <span
      style={{
        position: "relative",
        display: "block",
        width: "100%",
        minWidth: 0,
        ...wrapperStyle,
      }}
    >
      <select
        {...props}
        disabled={disabled}
        style={{
          width: "100%",
          boxSizing: "border-box",
          appearance: "none",
          WebkitAppearance: "none",
          cursor: disabled ? "not-allowed" : "pointer",
          ...style,
          paddingRight: 42,
        }}
      >
        {children}
      </select>
      <span
        aria-hidden="true"
        style={{
          position: "absolute",
          top: "50%",
          right: 8,
          width: 26,
          height: 26,
          display: "grid",
          placeItems: "center",
          borderRadius: 8,
          background: disabled ? "#f1f5f9" : "#eff6ff",
          color: disabled ? "#94a3b8" : "#2563eb",
          transform: "translateY(-50%)",
          pointerEvents: "none",
          ...arrowStyle,
        }}
      >
        <ChevronDown size={15} strokeWidth={2.4} />
      </span>
    </span>
  );
}
