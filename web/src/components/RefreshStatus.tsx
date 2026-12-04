import { useT } from "../i18n/i18n";
import type { Recommendations } from "../api/types";

/** What a refresh is doing, said in words: it takes minutes, and the list updates by itself. */
export function RefreshStatus({ refreshing, progress }: { refreshing: boolean; progress: Recommendations["progress"] }) {
  const t = useT();
  if (!refreshing) return null; // `refreshing` includes the moment between the tap and the server's answer
  const p = progress;
  return (
    <p className="muted small recs-status" role="status">
      {t("recs.refreshingHint")}
      {p ? ` ${t("recs.refreshingProgress", { done: p.done, total: p.total })}` : ` ${t("recs.refreshingQueued")}`}
    </p>
  );
}
