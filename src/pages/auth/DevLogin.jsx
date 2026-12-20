import { useState } from "react";
import { supabase } from "../../services/supabaseClient";

// Test environments only: one-click sign-in as the test users from supabase/seed.sql.
// LoginPage renders this only with VITE_ENABLE_DEV_LOGIN=true (set for local and Vercel
// Preview, never Production) and never when the app points at the production project.
// "newhire" and "onboard" have logins only after they are created on a test database
// (see supabase/test-logins/).
const DEV_USERS = ["admin", "hr", "manager", "employee", "payroll", "newhire", "onboard"];
const DEV_PASSWORD = "devpassword"; // matches supabase/seed.sql; test databases only

export default function DevLogin({ onError, label = "Test login" }) {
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
        {label}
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
