import { useState } from "react";
import { useT } from "../i18n/i18n";

const FIRST_SEEN_KEY = "lark.firstSeen";
const DISMISSED_KEY = "lark.starDismissed";
const AFTER_MS = 7 * 24 * 3600 * 1000;
export const REPO_URL = "https://github.com/aaronsuns/melarka";

// A one-time, dismissible "if Melarka is useful, star it on GitHub" card for the admin on Home. It appears
// 7 days after this browser first showed it (so only people who really use Melarka see it), never blocks
// anything, and stays gone once dismissed or followed. Storage unavailable: it never shows.
function shouldShow(now: number): boolean {
  try {
    if (localStorage.getItem(DISMISSED_KEY)) return false;
    const first = Number(localStorage.getItem(FIRST_SEEN_KEY));
    if (!first) {
      localStorage.setItem(FIRST_SEEN_KEY, String(now));
      return false;
    }
    return now - first >= AFTER_MS;
  } catch {
    return false;
  }
}

export function StarNotice() {
  const t = useT();
  const [show, setShow] = useState(() => shouldShow(Date.now()));
  if (!show) return null;
  function dismiss() {
    try {
      localStorage.setItem(DISMISSED_KEY, "1");
    } catch {
      // remembered only until the page closes
    }
    setShow(false);
  }
  return (
    <div className="notice-strip" role="status">
      <p>
        {t("star.text")}{" "}
        <a href={REPO_URL} target="_blank" rel="noreferrer" onClick={dismiss}>{t("star.link")}</a>
      </p>
      <button className="secondary" onClick={dismiss}>{t("star.dismiss")}</button>
    </div>
  );
}
