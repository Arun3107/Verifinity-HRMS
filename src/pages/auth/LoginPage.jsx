import { useState } from "react";
import { Navigate } from "react-router-dom";
import {
  AlertCircle,
  ArrowRight,
  Clock3,
  ShieldCheck,
  UserRoundCheck,
} from "lucide-react";
import { SkeletonBlock } from "../../components/common/LoadingSkeleton";
import { signInWithGoogle, signOut } from "../../services/authService";
import DevLogin from "./DevLogin";

// Test-account sign-in for the local database and the staging (preview) project.
// Never shown when the app points at the production project, whatever the flag says.
const PRODUCTION_PROJECT_REF = "hmmutoblpnfzpmybncrz";
const SUPABASE_URL = String(import.meta.env.VITE_SUPABASE_URL || "");
const DEV_LOGIN_ENABLED =
  import.meta.env.VITE_ENABLE_DEV_LOGIN === "true" &&
  !SUPABASE_URL.includes(PRODUCTION_PROJECT_REF);
const IS_LOCAL_DATABASE = /\/\/(127\.0\.0\.1|localhost)(:|\/|$)/.test(SUPABASE_URL);
// Staging (hosted test project) has no Google sign-in, so only the test accounts are offered.
const IS_STAGING = DEV_LOGIN_ENABLED && !IS_LOCAL_DATABASE;
import { useAuth } from "../../hooks/useAuth";

function GoogleIcon() {
  return (
    <svg width="19" height="19" viewBox="0 0 24 24" aria-hidden="true">
      <path
        fill="#4285F4"
        d="M21.6 12.23c0-.71-.06-1.4-.18-2.07H12v3.92h5.38a4.6 4.6 0 0 1-2 3.02v2.54h3.24c1.9-1.75 2.98-4.33 2.98-7.41Z"
      />
      <path
        fill="#34A853"
        d="M12 22c2.7 0 4.97-.9 6.62-2.36l-3.24-2.54c-.9.6-2.05.96-3.38.96-2.6 0-4.81-1.76-5.6-4.12H3.05v2.62A10 10 0 0 0 12 22Z"
      />
      <path
        fill="#FBBC05"
        d="M6.4 13.94A6.02 6.02 0 0 1 6.09 12c0-.67.11-1.33.31-1.94V7.44H3.05A10 10 0 0 0 2 12c0 1.61.39 3.14 1.05 4.56l3.35-2.62Z"
      />
      <path
        fill="#EA4335"
        d="M12 5.94c1.47 0 2.79.5 3.82 1.5l2.87-2.87A9.63 9.63 0 0 0 12 2a10 10 0 0 0-8.95 5.44l3.35 2.62c.79-2.36 3-4.12 5.6-4.12Z"
      />
    </svg>
  );
}

function LoginLoadingState() {
  return (
    <div className="login-page">
      <div className="login-shell" aria-label="Loading sign in">
        <div className="login-brand-panel">
          <SkeletonBlock width={220} height={54} borderRadius={14} />
          <div style={{ display: "grid", gap: 14, marginTop: "auto" }}>
            <SkeletonBlock width="78%" height={32} borderRadius={12} />
            <SkeletonBlock width="92%" height={13} />
            <SkeletonBlock width="68%" height={13} />
          </div>
        </div>
        <div className="login-form-panel" style={{ display: "grid", gap: 15 }}>
          <SkeletonBlock width={52} height={52} borderRadius={16} />
          <SkeletonBlock width="52%" height={28} borderRadius={10} />
          <SkeletonBlock width="84%" height={12} />
          <SkeletonBlock width="100%" height={50} borderRadius={13} />
        </div>
      </div>
    </div>
  );
}

export default function LoginPage() {
  const { user, profile, profileChecked, loading: authLoading } = useAuth();
  const [errorText, setErrorText] = useState("");
  const [loading, setLoading] = useState(false);

  // Also wait while a just-signed-in account's employee record is being looked up.
  if (authLoading || (user && !profileChecked)) {
    return <LoginLoadingState />;
  }

  if (user && profile) {
    const destination = ["admin", "hr"].includes(profile.role)
      ? "/admin-dashboard"
      : profile.role === "payroll"
        ? "/employees"
        : "/profile";

    return <Navigate to={destination} replace />;
  }

  // Signed in, and the lookup found no employee record for this email (or couldn't load it).
  const noEmployeeRecord = Boolean(user && profileChecked && !profile);

  async function handleSignOut() {
    setErrorText("");
    const { error } = await signOut();
    if (error) setErrorText(error.message);
  }

  async function handleLogin() {
    setErrorText("");
    setLoading(true);

    const { error } = await signInWithGoogle();

    setLoading(false);

    if (error) {
      setErrorText(error.message);
    }
  }

  return (
    <main className="login-page">
      <section className="login-shell">
        <div className="login-brand-panel">
          <div>
            <img
              src="/verifinity-light.png"
              alt="Verifinity"
              className="login-logo"
            />
          </div>

          <div className="login-brand-copy">
            <div className="login-eyebrow">Verifinity HRMS</div>
            <h1>People operations, organized in one secure workspace.</h1>
            <p>
              Access employee profiles, leave management, timesheets, and HR
              workflows with your authorized Google account.
            </p>
          </div>

          <div className="login-feature-list">
            {[
              [UserRoundCheck, "Employee profiles"],
              [Clock3, "Leave and timesheets"],
              [ShieldCheck, "Role-based access"],
            ].map(([Icon, label]) => (
              <div key={label} className="login-feature">
                <Icon size={16} />
                {label}
              </div>
            ))}
          </div>
        </div>

        <div className="login-form-panel">
          <div className="login-form-icon">
            <ShieldCheck size={25} />
          </div>
          <div className="login-form-copy">
            <div className="login-eyebrow login-eyebrow-light">
              Secure Portal
            </div>
            <h2>Welcome back</h2>
            <p>
              {IS_STAGING
                ? "Test environment: sign in with one of the test accounts below."
                : "Sign in using your authorized Google account."}
            </p>
          </div>

          {errorText && (
            <div className="login-error" role="alert">
              <AlertCircle size={18} />
              <span>{errorText}</span>
            </div>
          )}

          {noEmployeeRecord && (
            <div className="login-error login-no-record" role="alert">
              <AlertCircle size={18} />
              <div>
                <div>
                  You&apos;re signed in as <strong>{user.email}</strong>, but there&apos;s no employee
                  record for this email yet. Ask HR to add you with this email, then sign in again.
                </div>
                <button type="button" className="login-signout-button" onClick={handleSignOut}>
                  Sign out
                </button>
              </div>
            </div>
          )}

          {!IS_STAGING && !noEmployeeRecord && (
            <button
              type="button"
              onClick={handleLogin}
              disabled={loading}
              className="login-google-button"
            >
              <span className="login-google-icon">
                <GoogleIcon />
              </span>
              <span>{loading ? "Redirecting to Google..." : "Continue with Google"}</span>
              <ArrowRight size={18} className="login-button-arrow" />
            </button>
          )}

          {DEV_LOGIN_ENABLED && (
            <DevLogin
              onError={setErrorText}
              label={IS_LOCAL_DATABASE ? "Test login (local database)" : "Test login (staging database)"}
            />
          )}

          <div className="login-security-note">
            <ShieldCheck size={16} />
            <span>
              Access is restricted to approved employees, administrators, and
              external reviewers.
            </span>
          </div>

          <div className="login-footer">
            © {new Date().getFullYear()} Verifinity. Secure workforce portal.
          </div>
        </div>
      </section>
    </main>
  );
}
