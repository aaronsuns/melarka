import { useT } from "../i18n/i18n";
import { dismissUpdate, useUpdateAvailable } from "./useUpdateAvailable";

// "A newer Melarka is out" (internal/updatecheck): shown to admins on Home and Admin → System, dismissed per version in this browser.
// Silent when the check is off, failed or found nothing newer. The same answer puts a dot on the 我的 tab (see App.tsx).
export function UpdateBanner() {
  const t = useT();
  const upd = useUpdateAvailable(true);
  if (!upd) return null;
  return (
    <div className="notice-strip update-banner" role="status">
      <div>
        <p>
          {t("admin.system.updateAvailable", { latest: upd.latest, current: upd.current })}{" "}
          <a href={upd.url} target="_blank" rel="noreferrer">{t("admin.system.updateNotes")}</a>
        </p>
        <p className="muted small">{t("admin.system.updateHow")}</p>
      </div>
      <button className="secondary" onClick={() => dismissUpdate(upd.latest)}>{t("admin.system.updateDismiss")}</button>
    </div>
  );
}
