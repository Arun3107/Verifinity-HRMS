import { useSyncExternalStore } from "react";

// Phones and small tablets in portrait: the layout switches to a top bar, a slide-in menu
// and card lists below this width.
export const MOBILE_QUERY = "(max-width: 860px)";

function subscribe(callback) {
  const media = window.matchMedia(MOBILE_QUERY);
  media.addEventListener("change", callback);
  return () => media.removeEventListener("change", callback);
}

export function useIsMobile() {
  return useSyncExternalStore(
    subscribe,
    () => window.matchMedia(MOBILE_QUERY).matches,
    () => false,
  );
}
