// 频道 episodes kept on the phone (the iPhone app's EpisodeCache, through the bridge). One store for the
// whole page: native pushes the full list on every change, so the store just keeps the last one.
import { useSyncExternalStore } from "react";
import type { Episode } from "../api/types";
import { episodeItem } from "./items";
import { hasNative, nativePost, onNative, type OfflineEpisodeInfo, type OfflineRefusal } from "./bridge";

export interface OfflineEpisodes {
  /** The app has sent its list at least once: it can keep episodes. False on the web and in apps without it. */
  supported: boolean;
  byId: Readonly<Record<string, OfflineEpisodeInfo>>;
  /** Bytes of finished episodes, and the cap, as the app reports them. */
  usedBytes: number;
  capBytes: number;
  /** The last refusal per episode (cleared when it is asked for again). */
  refused: Readonly<Record<string, OfflineRefusal>>;
}

const EMPTY: OfflineEpisodes = { supported: false, byId: {}, usedBytes: 0, capBytes: 0, refused: {} };
let snap: OfflineEpisodes = EMPTY;
const listeners = new Set<() => void>();
let stop: (() => void) | null = null;

function set(next: OfflineEpisodes) {
  snap = next;
  for (const l of listeners) l();
}

/** Listens to native once and asks for the list; a no-op outside the app. */
function start() {
  if (stop || !hasNative()) return;
  stop = onNative((m) => {
    if (m.type === "offlineEpisodes") {
      const byId: Record<string, OfflineEpisodeInfo> = {};
      for (const it of m.items) byId[it.id] = it;
      set({ ...snap, supported: true, byId, usedBytes: m.usedBytes, capBytes: m.capBytes });
    } else if (m.type === "offlineEpisodeRefused") {
      set({ ...snap, refused: { ...snap.refused, [m.id]: m.reason } });
    }
  });
  nativePost({ type: "offlineEpisodes" });
}

function subscribe(fn: () => void) {
  start();
  listeners.add(fn);
  return () => listeners.delete(fn);
}

export function useOfflineEpisodes(): OfflineEpisodes {
  return useSyncExternalStore(subscribe, () => snap, () => EMPTY);
}

/** 下载到手机: native downloads the episode's audio. Its own object goes along, minus the description. */
export function keepOffline(ep: Episode) {
  if (snap.refused[ep.video_id]) {
    const { [ep.video_id]: _gone, ...rest } = snap.refused;
    set({ ...snap, refused: rest });
  }
  nativePost({ type: "offlineEpisode", id: ep.video_id, on: true, meta: episodeItem(ep).meta as Omit<Episode, "description"> });
}

/** Removes it from the phone, or stops its download. */
export function removeOffline(id: string) {
  nativePost({ type: "offlineEpisode", id, on: false });
}

/** Tests: forget the list and stop listening. */
export function resetOfflineEpisodesForTests() {
  stop?.();
  stop = null;
  snap = EMPTY;
  listeners.clear();
}
