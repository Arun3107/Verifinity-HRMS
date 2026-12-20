import { useEffect, useState } from "react";
import { Outlet, useLocation } from "react-router-dom";
import { Menu, X } from "lucide-react";
import Sidebar from "../components/common/Sidebar";
import { useIsMobile } from "../hooks/useIsMobile";

export default function AppLayout() {
  const isMobile = useIsMobile();
  const location = useLocation();
  const [menuOpen, setMenuOpen] = useState(false);
  const [menuPath, setMenuPath] = useState(location.pathname);

  // Close the menu whenever the page changes (a link was followed).
  if (menuPath !== location.pathname) {
    setMenuPath(location.pathname);
    setMenuOpen(false);
  }

  useEffect(() => {
    if (!menuOpen) return undefined;
    function handleKey(event) {
      if (event.key === "Escape") setMenuOpen(false);
    }
    window.addEventListener("keydown", handleKey);
    return () => window.removeEventListener("keydown", handleKey);
  }, [menuOpen]);

  const menuShown = isMobile && menuOpen;

  return (
    <div
      style={{
        display: "flex",
        flexDirection: isMobile ? "column" : "row",
        height: isMobile ? "100dvh" : "100vh",
        width: "100%",
        background: "#ffffff",
        overflow: "hidden",
      }}
    >
      {isMobile ? (
        <>
          <header
            style={{
              flexShrink: 0,
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
              gap: 12,
              height: 56,
              padding: "0 8px 0 4px",
              background: "#0f172a",
              color: "#ffffff",
            }}
          >
            <img
              src="/verifinity-light.png"
              alt="Verifinity"
              style={{ width: 190, height: 44, objectFit: "cover", objectPosition: "center" }}
            />
            <button
              type="button"
              onClick={() => setMenuOpen((open) => !open)}
              aria-label={menuOpen ? "Close menu" : "Open menu"}
              aria-expanded={menuOpen}
              aria-controls="app-navigation"
              style={{
                display: "inline-flex",
                alignItems: "center",
                justifyContent: "center",
                width: 44,
                height: 44,
                border: "1px solid rgba(148, 163, 184, 0.28)",
                borderRadius: 10,
                background: "rgba(255,255,255,0.06)",
                color: "#e2e8f0",
                cursor: "pointer",
              }}
            >
              {menuOpen ? <X size={20} /> : <Menu size={20} />}
            </button>
          </header>

          {menuShown && (
            <div
              role="presentation"
              onClick={() => setMenuOpen(false)}
              style={{
                position: "fixed",
                inset: 0,
                zIndex: 1090,
                background: "rgba(15, 23, 42, 0.45)",
              }}
            />
          )}
          <Sidebar drawer={{ open: menuOpen }} onNavigate={() => setMenuOpen(false)} />
        </>
      ) : (
        <Sidebar />
      )}

      <div
        style={{
          flex: 1,
          display: "flex",
          flexDirection: "column",
          minWidth: 0,
          minHeight: 0,
          overflow: "hidden",
        }}
      >
        <main
          style={{
            flex: 1,
            padding: isMobile ? "14px 12px 24px" : "24px",
            width: "100%",
            minWidth: 0,
            boxSizing: "border-box",
            overflowY: "auto",
            overflowX: "hidden",
            minHeight: 0,
          }}
        >
          <Outlet />
        </main>
      </div>
    </div>
  );
}
