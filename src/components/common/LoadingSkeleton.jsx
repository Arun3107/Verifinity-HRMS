const skeletonStyle = {
  background:
    "linear-gradient(100deg, #e9eef5 20%, #f8fafc 38%, #e9eef5 56%)",
  backgroundSize: "220% 100%",
  animation: "verifinity-skeleton 1.45s ease-in-out infinite",
};

export function SkeletonBlock({
  width = "100%",
  height = 14,
  borderRadius = 8,
  style,
}) {
  return (
    <div
      className="verifinity-skeleton"
      aria-hidden="true"
      style={{
        width,
        height,
        borderRadius,
        ...skeletonStyle,
        ...style,
      }}
    />
  );
}

export function SectionSkeleton({ rows = 5, compact = false }) {
  return (
    <div
      role="status"
      aria-label="Loading content"
      style={{
        display: "grid",
        gap: compact ? 10 : 13,
        padding: compact ? 14 : 20,
      }}
    >
      {Array.from({ length: rows }, (_, index) => (
        <div
          key={index}
          style={{
            display: "grid",
            gridTemplateColumns: "42px minmax(120px, 1.4fr) minmax(80px, 1fr)",
            alignItems: "center",
            gap: 12,
          }}
        >
          <SkeletonBlock width={38} height={38} borderRadius={11} />
          <div style={{ display: "grid", gap: 7 }}>
            <SkeletonBlock width={index % 2 ? "62%" : "78%"} height={11} />
            <SkeletonBlock width={index % 2 ? "82%" : "55%"} height={9} />
          </div>
          <SkeletonBlock width="70%" height={11} style={{ justifySelf: "end" }} />
        </div>
      ))}
    </div>
  );
}

export function TableSkeletonRows({ rows = 5, columns = 6 }) {
  return Array.from({ length: rows }, (_, rowIndex) => (
    <tr key={rowIndex} aria-hidden="true">
      {Array.from({ length: columns }, (_, columnIndex) => (
        <td
          key={columnIndex}
          style={{ padding: "14px 16px", borderTop: "1px solid #f1f5f9" }}
        >
          <SkeletonBlock
            width={columnIndex === 0 ? "82%" : `${58 + ((rowIndex + columnIndex) % 3) * 10}%`}
            height={11}
          />
        </td>
      ))}
    </tr>
  ));
}

export function PageSkeleton({ cards = 4, rows = 5 }) {
  return (
    <div
      role="status"
      aria-label="Loading page"
      style={{ width: "100%", minWidth: 0, paddingBottom: 32 }}
    >
      <div
        style={{
          height: 132,
          padding: 28,
          boxSizing: "border-box",
          borderRadius: 28,
          background: "linear-gradient(135deg, #dbe4ef, #edf2f7)",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
          <SkeletonBlock width={74} height={74} borderRadius={24} />
          <div style={{ width: "min(420px, 65%)", display: "grid", gap: 11 }}>
            <SkeletonBlock width="58%" height={25} borderRadius={10} />
            <SkeletonBlock width="88%" height={12} />
          </div>
        </div>
      </div>

      <div
        style={{
          display: "grid",
          gridTemplateColumns:
            "repeat(auto-fit, minmax(min(100%, 180px), 1fr))",
          gap: 11,
          marginTop: 18,
        }}
      >
        {Array.from({ length: cards }, (_, index) => (
          <div
            key={index}
            style={{
              display: "flex",
              alignItems: "center",
              gap: 11,
              padding: 15,
              border: "1px solid #e2e8f0",
              borderRadius: 16,
              background: "#ffffff",
            }}
          >
            <SkeletonBlock width={40} height={40} borderRadius={11} />
            <div style={{ flex: 1, display: "grid", gap: 7 }}>
              <SkeletonBlock width="45%" height={18} />
              <SkeletonBlock width="72%" height={9} />
            </div>
          </div>
        ))}
      </div>

      <div
        style={{
          marginTop: 16,
          border: "1px solid #e2e8f0",
          borderRadius: 20,
          background: "#ffffff",
          overflow: "hidden",
        }}
      >
        <SectionSkeleton rows={rows} />
      </div>
    </div>
  );
}
