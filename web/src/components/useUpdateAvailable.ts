import { useEffect, useState } from "react";
import { api } from "../api/client";

export const UPDATE_DISMISSED_KEY = "lark.updateDismissed";
const DISMISSED_EVENT = "lark:update-dismissed";

export type UpdateInfo = { latest: string; current: string; url: string };

function dismissedVersion(): string {
  try {
    return localStorage.getItem(UPDATE_DISMISSED_KEY) ?? "";
  } catch {
    return ""; // storage unavailable: show it every time
  }
}

// Remembers "I have seen 0.3.0" in this browser and tells every mounted UpdateBanner and tab dot.
export function dismissUpdate(latest: string) {
  try {
    localStorage.setItem(UPDATE_DISMISSED_KEY, latest);
  } catch {
    // remembered only until the page closes
  }
  window.dispatchEvent(new Event(DISMISSED_EVENT));
}

// The newer release an admin has not dismissed yet (internal/updatecheck), else null. Only asks the server
// when `enabled` (admins): the endpoint is admin-only. Silent when the check is off, failed or found nothing newer.
export function useUpdateAvailable(enabled: boolean): UpdateInfo | null {
  const [found, setFound] = useState<UpdateInfo | null>(null);
  const [dismissed, setDismissed] = useState(dismissedVersion);

  useEffect(() => {
    if (!enabled) return;
    let cancelled = false;
    api
      .updateCheck()
      .then((r) => {
        if (!cancelled && r.newer) setFound(r);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [enabled]);

  useEffect(() => {
    const sync = () => setDismissed(dismissedVersion());
    window.addEventListener(DISMISSED_EVENT, sync);
    return () => window.removeEventListener(DISMISSED_EVENT, sync);
  }, []);

  return enabled && found && found.latest !== dismissed ? found : null;
}
