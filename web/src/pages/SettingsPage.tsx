import { useEffect, useId, useRef, useState } from "react";
import { Link } from "react-router";
import { api } from "../api/client";
import type { OnOpen, Quality } from "../api/types";
import { useAuth } from "../auth/AuthProvider";
import { usePlayer } from "../player/PlayerProvider";
import { usePrefs } from "../prefs/PrefsProvider";
import { hasNative, nativePlatform, nativePost } from "../native/bridge";
import { useOfflineEpisodes } from "../native/offlineEpisodes";
import { formatSize } from "../format";
import { OfflineSettings } from "./OfflineSettings";
import { AccountsCard } from "./AccountsCard";
import { useUpdateAvailable } from "../components/useUpdateAvailable";
import { getServerDefault, LANGUAGE_NAMES, LOCALES, useT, type Locale } from "../i18n/i18n";

const isIOSSafari =
  typeof navigator !== "undefined" &&
  /iPhone|iPad/.test(navigator.userAgent) &&
  !("standalone" in navigator && (navigator as { standalone?: boolean }).standalone);

export default function SettingsPage() {
  const { user, logout } = useAuth();
  const updateAvailable = useUpdateAvailable(user?.role === "admin") !== null;
  const p = usePlayer();
  const { prefs, save } = usePrefs();
  const t = useT();
  const loggingOut = useRef(false);
  const carHint = useId();
  const loudnessHint = useId();
  const largeHint = useId();
  const nativeHint = useId();
  // Inside a Lark native app (iPhone or Android): its own settings (cache, server) replace the
  // web's offline cache and the Home Screen tip.
  const [native] = useState(hasNative);
  const platform = nativePlatform();
  const phone = useOfflineEpisodes();
  const nativeLabelKey = platform === "ios" ? "settings.nativeAppIos" : platform === "android" ? "settings.nativeAppAndroid" : "settings.nativeApp";
  // The iPhone app's settings have Shortcuts too; an old iPhone build (no platform) gets the neutral hint.
  const nativeHintKey = platform === "ios" ? "settings.nativeAppHintIos" : "settings.nativeAppHint";
  // The server's version, for the footer; the line is hidden without one.
  const [version, setVersion] = useState<string>();
  useEffect(() => {
    let live = true;
    api.info().then((i) => { if (live) setVersion(i.version); }).catch(() => {});
    return () => { live = false; };
  }, []);

  // Before leaving this account (sign out or switch): stop, and send buffered play events while the
  // session is still valid (they stay stored under this user's key if it takes too long).
  async function beforeLeave() {
    p.pause();
    let timer: ReturnType<typeof setTimeout> | undefined;
    await Promise.race([p.flushEvents(), new Promise((r) => (timer = setTimeout(r, 3000)))]);
    clearTimeout(timer);
  }

  async function handleLogout() {
    if (loggingOut.current) return;
    loggingOut.current = true;
    try {
      await beforeLeave();
      await logout();
    } finally {
      loggingOut.current = false;
    }
  }

  const server = getServerDefault();
  return (
    <>
      <h1 className="page-title">{t("nav.me")}</h1>
      <p className="muted">
        {t("settings.signedInAs", { name: user?.username ?? "" })}
        {user?.role === "admin" ? t("settings.adminSuffix") : ""}
      </p>
      <AccountsCard beforeLeave={beforeLeave} />
      <div className="settings-group">
      <label className="field">
        {t("settings.quality")}
        <select aria-label={t("settings.quality")} value={p.quality} onChange={(e) => p.setQuality(e.target.value as Quality)}>
          <option value="lossless">{t("settings.quality.lossless")}</option>
          <option value="high">{t("settings.quality.high")}</option>
          <option value="saver">{t("settings.quality.saver")}</option>
        </select>
      </label>
      <label className="field">
        {t("settings.language")}
        <select
          aria-label={t("settings.language")}
          value={prefs.language ?? ""}
          onChange={(e) => void save({ ...prefs, language: (e.target.value || null) as Locale | null }).catch(() => {})}
        >
          <option value="">{t("settings.languageServerDefault", { name: LANGUAGE_NAMES[server ?? "en"] })}</option>
          {LOCALES.map((l) => (
            <option key={l} value={l}>
              {LANGUAGE_NAMES[l]}
            </option>
          ))}
        </select>
      </label>
      <label className="field">
        {t("settings.onOpen")}
        <select
          aria-label={t("settings.onOpen")}
          value={prefs.on_open}
          onChange={(e) => void save({ ...prefs, on_open: e.target.value as OnOpen }).catch(() => {})}
        >
          <option value="shuffle_favorites">{t("settings.onOpen.shuffle_favorites")}</option>
          <option value="resume">{t("settings.onOpen.resume")}</option>
          <option value="nothing">{t("settings.onOpen.nothing")}</option>
        </select>
      </label>
      </div>
      <div className="settings-group">
      <div className="field field-check">
        <label className="field-check-row">
          <input
            type="checkbox"
            className="switch"
            aria-describedby={carHint}
            checked={prefs.car_lyrics !== false}
            onChange={(e) => void save({ ...prefs, car_lyrics: e.target.checked }).catch(() => {})}
          />
          {t("settings.carLyrics")}
        </label>
        <span id={carHint} className="small">{t("settings.carLyricsHint")}</span>
      </div>
      <div className="field field-check">
        <label className="field-check-row">
          <input
            type="checkbox"
            className="switch"
            aria-describedby={loudnessHint}
            checked={prefs.normalize_loudness !== false}
            onChange={(e) => void save({ ...prefs, normalize_loudness: e.target.checked }).catch(() => {})}
          />
          {t("settings.loudness")}
        </label>
        <span id={loudnessHint} className="small">{t("settings.loudnessHint")}</span>
      </div>
      <div className="field field-check">
        <label className="field-check-row">
          <input
            type="checkbox"
            className="switch"
            aria-describedby={largeHint}
            checked={prefs.large_mode === true}
            onChange={(e) => void save({ ...prefs, large_mode: e.target.checked }).catch(() => {})}
          />
          {t("settings.largeMode")}
        </label>
        <span id={largeHint} className="small">{t("settings.largeModeHint")}</span>
      </div>
      </div>
      {isIOSSafari && !native && <p className="muted small">{t("settings.iosTip")}</p>}
      {native ? (
        <div className="field">
          <button type="button" className="settings-link" aria-describedby={nativeHint} onClick={() => nativePost({ type: "openSettings" })}>
            {t(nativeLabelKey)}
          </button>
          <span id={nativeHint} className="small">{t(nativeHintKey)}</span>
          {phone.supported && (
            <span className="small">{t("settings.phoneEpisodes", { used: formatSize(phone.usedBytes), cap: formatSize(phone.capBytes) })}</span>
          )}
        </div>
      ) : (
        <OfflineSettings />
      )}
      <nav className="settings-group settings-links">
        {user?.role === "admin" && <Link to="/admin" className="settings-link">{t("settings.admin")}{updateAvailable && <span className="update-pill">{t("settings.adminUpdate")}</span>}</Link>}
        <Link to="/change-password" className="settings-link">{t("settings.changePassword")}</Link>
        <Link to="/downloads" className="settings-link">{t("settings.myDownloads")}</Link>
      </nav>
      <button className="secondary" onClick={() => void handleLogout()}>{t("settings.logout")}</button>
      {/* The source offer (AGPL §13) is always shown; the version only when the server reports one. */}
      <p className="muted small">
        {version && <>{t("settings.version", { v: version })} · </>}
        <a href="https://github.com/aaronsuns/melarka" target="_blank" rel="noreferrer">{t("settings.source")}</a>
        {" · "}
        <a href="https://github.com/aaronsuns/melarka/discussions" target="_blank" rel="noreferrer">{t("settings.feedback")}</a>
      </p>
    </>
  );
}
