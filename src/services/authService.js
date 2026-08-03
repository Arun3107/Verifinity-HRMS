import { supabase } from "./supabaseClient";

export async function signInWithGoogle() {
  return await supabase.auth.signInWithOAuth({
    provider: "google",
    options: {
      redirectTo: `${window.location.origin}`,
    },
  });
}

export async function signOut() {
  return await supabase.auth.signOut();
}
