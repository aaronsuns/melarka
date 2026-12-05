import type { Episode } from "../api/types";
import { formatSize } from "../format";
import { useT } from "../i18n/i18n";
import { keepOffline, removeOffline, useOfflineEpisodes, type OfflineEpisodes } from "../native/offlineEpisodes";
import { PhoneIcon, ProgressRing } from "./icons";

/** Why the app did not start this episode's download, in words ("" when it did). */
export function phoneRefusalText(o: OfflineEpisodes, id: string, t: ReturnType<typeof useT>): string {
  const r = o.refused[id];
  if (!r) return "";
  if (r === "full") return t("phone.refused.full", { cap: formatSize(o.capBytes) });
  if (r === "noSpace") return t("phone.refused.noSpace");
  if (r === "signedOut") return t("phone.refused.signedOut");
  return t("phone.refused.failed");
}

/**
 * 下载到手机: keeps a downloaded episode's audio on the iPhone for listening with no network
 * (the app's EpisodeCache; native/offlineEpisodes.ts). Only in an app that keeps episodes,
 * and only for an episode whose audio is on the server.
 * `compact` (a row): a round icon — 📱⬇, a progress ring (a tap cancels), 📱✓ once on the phone;
 * the refusal is the row's to show (phoneRefusalText). Otherwise (the episode page) buttons with
 * words, 从手机删除 included, and the refusal under them.
 */
export function PhoneDownloadButton({ ep, compact = false }: { ep: Episode; compact?: boolean }) {
  const t = useT();
  const o = useOfflineEpisodes();
  if (!o.supported || ep.audio?.status !== "done") return null;
  const info = o.byId[ep.video_id];
  const refusal = phoneRefusalText(o, ep.video_id, t);
  const keep = () => keepOffline(ep);
  const remove = () => removeOffline(ep.video_id);

  if (compact) {
    if (info?.state === "downloading") {
      const label = t("phone.downloading", { pct: info.pct });
      return (
        <button className="icon-btn ring-btn" aria-label={t("phone.cancel")} title={label} onClick={remove}>
          <ProgressRing pct={info.pct > 0 ? info.pct : null} />
          {info.pct > 0 && <span className="ring-pct" aria-hidden="true">{info.pct}</span>}
        </button>
      );
    }
    if (info?.state === "ready") {
      return (
        <span className="icon-btn state" title={t("phone.ready")}>
          <PhoneIcon done />
          <span className="sr-only">{t("phone.ready")}</span>
        </span>
      );
    }
    const label = info?.state === "failed" ? t("phone.failed") : t("phone.download");
    return (
      <button className="icon-btn plain phone-dl" aria-label={label} title={label} onClick={keep}>
        <PhoneIcon />
        {(info?.state === "failed" || refusal) && <span className="icon-badge" aria-hidden="true">!</span>}
      </button>
    );
  }

  return (
    <div className="episode-actions phone-actions">
      {info?.state === "downloading" ? (
        <>
          <span className="phone-status" role="status">
            <ProgressRing pct={info.pct > 0 ? info.pct : null} />
            {t("phone.downloading", { pct: info.pct })}
          </span>
          <button className="secondary" onClick={remove}>{t("phone.cancel")}</button>
        </>
      ) : info?.state === "ready" ? (
        <>
          <span className="phone-status"><PhoneIcon done /> {t("phone.ready")}</span>
          <button className="secondary" onClick={remove}>{t("phone.remove")}</button>
        </>
      ) : (
        <button className="secondary" onClick={keep}>
          <PhoneIcon /> {info?.state === "failed" ? t("phone.failed") : t("phone.download")}
        </button>
      )}
      {refusal && <p className="error small" role="alert">{refusal}</p>}
    </div>
  );
}
