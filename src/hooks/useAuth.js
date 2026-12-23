import { useEffect, useState } from "react";
import { supabase } from "../services/supabaseClient";

// The signed-in user's employee record: linked already, or linked now by email. Null if none.
async function findProfile(authUser) {
  const authUserId = authUser?.id;
  const userEmail = authUser?.email?.toLowerCase();

  if (!authUserId || !userEmail) {
    return null;
  }

  const { data: linkedProfile, error: linkedProfileError } = await supabase
    .from("profiles")
    .select(
      `
      id,
      auth_user_id,
      full_name,
      verifinity_email,
      role,
      onboarding_status,
      is_active
    `,
    )
    .eq("auth_user_id", authUserId)
    .maybeSingle();

  if (linkedProfileError) {
    console.error("Profile load error:", linkedProfileError.message);
    return null;
  }

  if (linkedProfile) {
    return linkedProfile;
  }

  const { data: linkedByEmailProfile, error: linkByEmailError } =
    await supabase.rpc("link_profile_by_email").maybeSingle();

  if (linkByEmailError) {
    console.error("Profile linking RPC error:", linkByEmailError.message);
    return null;
  }

  if (!linkedByEmailProfile) {
    console.error("No authorized profile found for:", userEmail);
    return null;
  }

  return linkedByEmailProfile;
}

export function useAuth() {
  const [session, setSession] = useState(null);
  const [user, setUser] = useState(null);
  const [profile, setProfile] = useState(null);
  const [loading, setLoading] = useState(true);
  // The auth user whose employee record has been looked up (found or not). Until it matches
  // the signed-in user, "no profile" only means "not loaded yet".
  const [profileCheckedFor, setProfileCheckedFor] = useState(null);

  async function loadProfile(authUser) {
    try {
      setProfile(await findProfile(authUser));
    } finally {
      setProfileCheckedFor(authUser?.id ?? null);
    }
  }

  useEffect(() => {
    async function initAuth() {
      setLoading(true);

      const { data } = await supabase.auth.getSession();

      setSession(data.session);
      setUser(data.session?.user ?? null);

      if (data.session?.user) {
        await loadProfile(data.session.user);
      }

      setLoading(false);
    }

    initAuth();

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange(async (_event, newSession) => {
      setSession(newSession);
      setUser(newSession?.user ?? null);

      if (newSession?.user) {
        await loadProfile(newSession.user);
      } else {
        setProfile(null);
      }

      setLoading(false);
    });

    return () => subscription.unsubscribe();
  }, []);

  return {
    session,
    user,
    profile,
    loading,
    isLoggedIn: Boolean(session),
    profileChecked: Boolean(user) && profileCheckedFor === user.id,
    role: profile?.role ?? null,
  };
}
