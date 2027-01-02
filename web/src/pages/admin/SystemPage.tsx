import { useEffect, useRef, useState } from "react";
import { api, type YtdlpInfo } from "../../api/client";
import { errorMessage } from "../../i18n/errors";
import { t, useT } from "../../i18n/i18n";
import { UpdateBanner } from "../../components/UpdateBanner";
import { VideoSourcesCard } from "./VideoSourcesCard";

const UPDATE_TIMEOUT_MS = 60_000;
// Failures in a row before the page says YouTube is failing: one refused request is noise.
const HEALTH_MIN_STREAK = 3;

function timeout(ms: number): Promise<never> {
  return new Promise((_, reject) => setTimeout(() => reject(new Error(t("admin.system.updateTimeout"))), ms));
}

export default function SystemPage() {
  const t = useT();
  const [info, setInfo] = useState<YtdlpInfo | null>(null);
  const [loadError, setLoadError] = useState("");
  const [busy, setBusy] = useState(false);
  const [updateMsg, setUpdateMsg] = useState("");
  const [updateError, setUpdateError] = useState("");
  const busyRef = useRef(false);

  useEffect(() => {
    let cancelled = false;
    api
      .ytdlpInfo()
      .then((i) => {
        if (!cancelled) setInfo(i);
      })
      .catch((e: unknown) => {
        if (!cancelled) setLoadError(errorMessage(e, "common.loadFailed"));
      });
    return () => {
      cancelled = true;
    };
  }, []);

  async function update() {
    if (busyRef.current) return;
    busyRef.current = true;
    setBusy(true);
    setUpdateMsg("");
    setUpdateError("");
    const real = api.ytdlpUpdate();
    // The button must stay disabled until the real request actually
    // settles, even if the 60s timeout below reports sooner — otherwise a
    // second update could be sent while the first is still running on the
    // server. The .catch here only prevents an unhandled-rejection warning
    // once the race (below) has already moved on to its own error path.
    real.catch(() => {}).finally(() => {
      busyRef.current = false;
      setBusy(false);
    });
    try {
      const i = await Promise.race([real, timeout(UPDATE_TIMEOUT_MS)]);
      setInfo(i);
      setUpdateMsg(t("admin.system.updated", { version: i.version }));
    } catch (e) {
      setUpdateError(errorMessage(e, "admin.system.updateFailed"));
    }
  }

  return (
    <>
      <UpdateBanner />
      {loadError && <p className="error">{loadError}</p>}
      {info && (
        <>
          <p>{t("admin.system.currentVersion", { version: info.version })}</p>
          <p className="muted small">{t("admin.system.path", { path: info.path })}</p>
          <YtdlpAutoUpdate info={info} />
        </>
      )}
      <div className="actions">
        <button className="primary" disabled={busy} onClick={() => void update()}>
          {busy ? t("admin.system.updating") : t("admin.system.update")}
        </button>
      </div>
      {updateMsg && <p className="muted">{updateMsg}</p>}
      {updateError && <p className="error">{updateError}</p>}
      <LastFMProNotice />
      <VideoSourcesCard />
      <UsagePing />
    </>
  );
}

// How yt-dlp keeps itself current and how the last update went: the admin can
// tell a broken yt-dlp from a network problem without reading the logs.
function YtdlpAutoUpdate({ info }: { info: YtdlpInfo }) {
  const t = useT();
  const every = info.auto_update_every_s ?? 0;
  const when = (unix: number) => new Date(unix * 1000).toLocaleString();
  return (
    <>
      <p className="muted small">
        {every > 0 ? t("admin.system.autoOn", { hours: Math.round(every / 3600) }) : t("admin.system.autoOff")}
      </p>
      {info.last_success ? (
        <p className="muted small">{t("admin.system.lastOk", { when: when(info.last_success) })}</p>
      ) : null}
      {info.last_source === "auto" && !info.last_error ? <p className="muted small">{t("admin.system.sourceAuto")}</p> : null}
      {info.health && info.health.streak >= HEALTH_MIN_STREAK ? (
        <p className="error small" role="alert">
          {t(`admin.system.health.${info.health.kind}`, { streak: info.health.streak, when: when(info.health.last) })}
        </p>
      ) : null}
      {info.last_attempt && info.last_error ? (
        <p className="error small" role="alert">
          {t("admin.system.lastFailed", { when: when(info.last_attempt), error: info.last_error })}
        </p>
      ) : null}
    </>
  );
}

// Last.fm wants its key owners to pay since 2026-12-01: without this the tags just stop, silently.
function LastFMProNotice() {
  const t = useT();
  const [pro, setPro] = useState(false);

  useEffect(() => {
    let cancelled = false;
    api
      .lastfm()
      .then((r) => {
        if (!cancelled) setPro(!!r.pro_required);
      })
      .catch(() => {}); // only a notice: the page's own errors say enough
    return () => {
      cancelled = true;
    };
  }, []);

  return pro ? (
    <p className="error small" role="alert">
      {t("admin.system.lastfmPro")}
    </p>
  ) : null;
}

// The anonymous install count (internal/usageping): on by default; LARK_USAGE_PING=off locks it off.
function UsagePing() {
  const t = useT();
  const [on, setOn] = useState<boolean | null>(null);
  const [envOff, setEnvOff] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let cancelled = false;
    api
      .usagePing()
      .then((r) => {
        if (!cancelled) {
          setOn(r.enabled);
          setEnvOff(!!r.env_off);
        }
      })
      .catch((e: unknown) => {
        if (!cancelled) setError(errorMessage(e, "common.loadFailed"));
      });
    return () => {
      cancelled = true;
    };
  }, []);

  async function change(next: boolean) {
    setBusy(true);
    setError("");
    try {
      setOn((await api.setUsagePing(next)).enabled);
    } catch (e) {
      setError(errorMessage(e, "admin.system.pingFailed"));
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="usage-ping">
      <h3>{t("admin.system.pingTitle")}</h3>
      {on !== null && (
        <div className="field field-check">
          <label className="field-check-row">
            <input
              type="checkbox"
              className="switch"
              aria-describedby="usage-ping-hint"
              checked={on}
              disabled={busy || envOff}
              onChange={(e) => void change(e.target.checked)}
            />
            {t("admin.system.pingLabel")}
          </label>
          <span id="usage-ping-hint" className="small">
            {t("admin.system.pingExplain")}
            {envOff && <> {t("admin.system.pingEnvOff")}</>}
          </span>
        </div>
      )}
      {error && <p className="error">{error}</p>}
    </section>
  );
}
