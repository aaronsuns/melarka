// The bridge to the Lark native apps (iPhone: lark-ios; Android: lark-android). Inside the app the page runs
// in a WKWebView (iPhone) or an Android WebView that injects
// `window.larkNative = { version, platform, post }` (platform is "ios" or
// "android"; older iPhone builds leave it out); the web posts the messages
// below, and native answers with `lark-native` CustomEvents on window. The
// field names are the wire protocol of ios/Sources/Bridge/WebMessage.swift and
// NativeEvent.swift and of android lark/bridge: change them only together.
//
// Shuffle and repeat (music only): the web posts `setModes {shuffle, repeat}`
// and native's `state` carries `shuffle` and `repeat` (an episode's state:
// false and "off"). An app older than that sends neither: the web then hides
// the buttons.
//
// The sleep timer runs in native (so it keeps time with the phone locked):
// the web posts `sleepTimer {minutes}`, `{endOfTrack: true}` or
// `{cancel: true}`, and every `state` (both kinds) carries `sleepRemainingMs`,
// a number or null. An app without the timer sends no such key: the web then
// hides the timer. `setPrefs.loudness` turns the per-track loudness gain on or
// off (an older app ignores it).
//
// Downloaded 频道 episodes (the iPhone app; native/offlineEpisodes.ts): the web
// posts `offlineEpisode {id, on, meta?}` (keep on the phone / remove) and
// `offlineEpisodes` (send the list now). Native sends `offlineEpisodes {items,
// usedBytes, capBytes}` on hello, on request and at every change, and
// `offlineEpisodeRefused {id, reason}` when it did not start one. An app that
// never sends the list cannot keep episodes: the web shows no button.
// `openOfflinePlayer` opens the app's native offline player (下载的节目 and the
// offline favorites), from Channels' 手机上的节目 button.
import type { Episode, OnOpen, Quality, Track } from "../api/types";
import type { RepeatMode } from "../player/modes";
import type { QueueState } from "../player/queue";

export type ItemKind = "track" | "episode";

// One queue entry. `meta` is the web's own Track or Episode object: native
// stores it and echoes it back in `queue` events, so the web renders its
// existing components from it.
export interface NativeItem {
  kind: ItemKind;
  id: string;
  title: string;
  artist: string;
  album: string;
  durationMs: number;
  meta: Track | Episode;
}

export type QueueSource = QueueState["source"];

export type ToNative =
  | { type: "hello"; onOpen: OnOpen }
  | { type: "setQueue"; kind: ItemKind; items: NativeItem[]; index: number; positionMs?: number; play: boolean; source: QueueSource }
  | { type: "play" | "next" | "prev"; kind: ItemKind }
  | { type: "pause"; kind?: ItemKind }
  | { type: "seek" | "skip"; kind: ItemKind; ms: number }
  | { type: "setRate"; rate: number }
  | { type: "stop"; kind: ItemKind }
  | { type: "setPrefs"; quality: Quality; carLyrics: boolean; loudness: boolean }
  | { type: "auth"; signedIn: boolean; userId?: number }
  | { type: "pauseForWeb" }
  | { type: "favoriteChanged"; trackId: number; on: boolean }
  | { type: "lyricsChanged"; trackId: number }
  | { type: "flushEvents"; id: string }
  | { type: "openSettings" }
  | { type: "setModes"; shuffle: boolean; repeat: RepeatMode }
  | { type: "sleepTimer"; minutes: number }
  | { type: "sleepTimer"; endOfTrack: true }
  | { type: "sleepTimer"; cancel: true }
  | { type: "offlineEpisode"; id: string; on: boolean; meta?: Omit<Episode, "description"> }
  | { type: "offlineEpisodes" }
  | { type: "openOfflinePlayer" };

export interface NativeState {
  type: "state";
  kind: ItemKind;
  itemId: string | null;
  index: number;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  buffering: boolean;
  error: string | null;
  rate: number;
  shuffle?: boolean; // absent from an app older than this web: modes unavailable
  repeat?: RepeatMode;
  // The sleep timer's time left in ms (null: none); absent from an app without it.
  sleepRemainingMs?: number | null;
}

/** One downloaded (or downloading, or failed) episode, as native reports it. */
export interface OfflineEpisodeInfo {
  id: string;
  state: "downloading" | "ready" | "failed";
  pct: number; // 0–100
  bytes: number;
}

/** Why native did not start a download. */
export type OfflineRefusal = "full" | "noSpace" | "signedOut" | "badID" | "failed";

export type FromNative =
  | NativeState
  | { type: "queue"; kind: ItemKind; items: NativeItem[]; index: number; source: QueueSource }
  | { type: "flushed"; id: string }
  | { type: "authRequired" }
  | { type: "notice"; text: string }
  | { type: "offlineEpisodes"; items: OfflineEpisodeInfo[]; usedBytes: number; capBytes: number }
  | { type: "offlineEpisodeRefused"; id: string; reason: OfflineRefusal };

interface LarkNative {
  version: number;
  /** Which app this is; absent in an iPhone app older than the Android app. */
  platform?: "ios" | "android";
  post(msg: unknown): void;
}

declare global {
  interface Window {
    larkNative?: LarkNative;
  }
}

/** Which native app the page runs in (undefined: the web, or an older iPhone app that does not say). */
export function nativePlatform(): "ios" | "android" | undefined {
  return typeof window === "undefined" ? undefined : window.larkNative?.platform;
}

export const NATIVE_EVENT = "lark-native";

/** True inside a Lark native app (iPhone or Android). */
export function hasNative(): boolean {
  return typeof window !== "undefined" && !!window.larkNative;
}

/** Posts a message to native; a no-op without the app. */
export function nativePost(m: ToNative): void {
  if (!hasNative()) return;
  // Plain JSON only: an `undefined` member (an absent positionMs or userId,
  // or anywhere inside a Track/Episode `meta`) must be a missing key on the
  // wire, never something WebKit serializes and native's decoder rejects.
  try {
    window.larkNative!.post(JSON.parse(JSON.stringify(m)));
  } catch {
    /* the web view is going away */
  }
}

/** Listens to native's events; returns the unsubscribe. */
export function onNative(fn: (m: FromNative) => void): () => void {
  if (typeof window === "undefined") return () => {};
  const h = (e: Event) => {
    const d = (e as CustomEvent<unknown>).detail;
    if (d && typeof d === "object" && typeof (d as { type?: unknown }).type === "string") fn(d as FromNative);
  };
  window.addEventListener(NATIVE_EVENT, h);
  return () => window.removeEventListener(NATIVE_EVENT, h);
}
