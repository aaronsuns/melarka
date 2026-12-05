import { act, render, screen } from "@testing-library/react";
import { afterEach, expect, it } from "vitest";
import type { Episode } from "../api/types";
import { installFakeNative, type FakeNative } from "./fakeNative";
import { keepOffline, removeOffline, useOfflineEpisodes } from "./offlineEpisodes";

const ep = {
  video_id: "aaaaaaaaaaa", channel_id: "c", channel_title: "某频道", title: "一期节目", description: "很长的介绍",
  published_at: 1, duration_s: 1800, kind: "video", thumbnail: "/t.jpg", audio: null, video: null, position_s: 0, played: false, kept: false,
} as unknown as Episode;

function Show() {
  const o = useOfflineEpisodes();
  return (
    <p data-testid="o">
      {String(o.supported)} {Object.values(o.byId).map((i) => `${i.id}:${i.state}:${i.pct}`).join(",")} {o.usedBytes}/{o.capBytes}{" "}
      {Object.entries(o.refused).map(([id, r]) => `${id}=${r}`).join(",")}
    </p>
  );
}

let n: FakeNative | null = null;
afterEach(() => {
  n?.uninstall();
  n = null;
});

it("on the web there is no native list and nothing is posted", () => {
  render(<Show />);
  expect(screen.getByTestId("o").textContent).toContain("false");
});

it("asks the app for its list, and an app that answers can keep episodes", () => {
  n = installFakeNative();
  render(<Show />);
  expect(n.sent("offlineEpisodes")).toHaveLength(1);
  expect(screen.getByTestId("o").textContent).toMatch(/^false/); // not until the app answers
  n.emit({ type: "offlineEpisodes", items: [{ id: "aaaaaaaaaaa", state: "downloading", pct: 40, bytes: 10 }], usedBytes: 0, capBytes: 2 << 30 });
  expect(screen.getByTestId("o").textContent).toBe(`true aaaaaaaaaaa:downloading:40 0/${2 << 30} `);
  n.emit({ type: "offlineEpisodes", items: [{ id: "aaaaaaaaaaa", state: "ready", pct: 100, bytes: 99 }], usedBytes: 99, capBytes: 2 << 30 });
  expect(screen.getByTestId("o").textContent).toContain("aaaaaaaaaaa:ready:100 99/");
});

it("keep and remove post the messages; the episode goes without its description", () => {
  n = installFakeNative();
  render(<Show />);
  keepOffline(ep);
  removeOffline("aaaaaaaaaaa");
  const sent = n.sent("offlineEpisode");
  expect(sent[0]).toMatchObject({ id: "aaaaaaaaaaa", on: true, meta: { title: "一期节目", channel_title: "某频道", duration_s: 1800 } });
  expect(sent[0].meta).not.toHaveProperty("description");
  expect(sent[1]).toEqual({ type: "offlineEpisode", id: "aaaaaaaaaaa", on: false });
});

it("a refusal is kept until the episode is asked for again", () => {
  n = installFakeNative();
  render(<Show />);
  n.emit({ type: "offlineEpisodeRefused", id: "aaaaaaaaaaa", reason: "full" });
  expect(screen.getByTestId("o").textContent).toContain("aaaaaaaaaaa=full");
  act(() => keepOffline(ep));
  expect(screen.getByTestId("o").textContent).not.toContain("=full");
});
