import { useState } from "react";
import { supabase } from "../../services/supabaseClient";

// Local development only: one-click sign-in as the test users from supabase/seed.sql.
// LoginPage renders this only on the Vite dev server (import.meta.env.DEV) with
// VITE_ENABLE_DEV_LOGIN=true, so it never appears in a production build.
const DEV_USERS = ["admin", "hr", "manager", "employee", "payroll"];
const DEV_PASSWORD = "devpassword"; // matches supabase/seed.sql; local database only

export default function DevLogin({ onError }) {
  const [pendingRole, setPendingRole] = useState(null);

  async function signInAs(role) {
    onError("");
    setPendingRole(role);
    const { error } = await supabase.auth.signInWithPassword({
      email: `${role}@dev.test`,
      password: DEV_PASSWORD,
    });
    setPendingRole(null);
    if (error) onError(error.message);
  }

  return (
    <div style={{ marginTop: 16, padding: 12, border: "1px dashed #c0841a", borderRadius: 8 }}>
      <div style={{ fontSize: 12, fontWeight: 600, marginBottom: 8 }}>
        Dev login (local database)
      </div>
      <div style={{ display: "flex", flexWrap: "wrap", gap: 6 }}>
        {DEV_USERS.map((role) => (
          <button
            key={role}
            type="button"
            onClick={() => signInAs(role)}
            disabled={Boolean(pendingRole)}
            style={{ padding: "4px 10px", fontSize: 12, cursor: "pointer" }}
          >
            {pendingRole === role ? "Signing in..." : role}
          </button>
        ))}
      </div>
    </div>
  );
}
