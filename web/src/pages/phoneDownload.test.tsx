import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { Route, Routes } from "react-router";
import { afterEach, expect, test } from "vitest";
import type { Episode } from "../api/types";
import { installFakeNative, type FakeNative } from "../native/fakeNative";
import { renderWithApp } from "../test/render";
import ChannelsPage from "./channels/ChannelsPage";
import EpisodePage from "./channels/EpisodePage";
import SettingsPage from "./SettingsPage";

const ep = (n: number, extra: Partial<Episode> = {}): Episode => ({
  video_id: `episode000${n}`, channel_id: "UC0e5c4U67Vm6sAVK0vxN3Uw", channel_title: "某频道", title: `第${n}集`, published_at: 1_790_000_000 - n * 3600,
  duration_s: 1800, kind: "video", thumbnail: "", description: "介绍",
  audio: { status: "done", progress: 100, bytes: 1, error: "" }, video: null, position_s: 0, played: false, kept: false, ...extra,
});
const GB = 1024 ** 3;

let n: FakeNative | null = null;
afterEach(() => {
  n?.uninstall();
  n = null;
});

function list(native: boolean) {
  if (native) n = installFakeNative("ios");
  renderWithApp(<ChannelsPage />, {
    path: "/channels",
    routes: {
      "GET /api/v1/episodes/latest": () => ({ body: { items: [ep(1), ep(2, { audio: { status: "downloading", progress: 5, bytes: 0, error: "" } })], unplayed: 2 } }),
    },
  });
}

const answer = (items: { id: string; state: "downloading" | "ready" | "failed"; pct: number }[], used = 0) =>
  n!.emit({ type: "offlineEpisodes", items: items.map((i) => ({ ...i, bytes: 1 })), usedBytes: used, capBytes: 2 * GB });

test("no 下载到手机 in a browser, nor in an app that never sends its list", async () => {
  list(false);
  await screen.findByText("第1集");
  expect(screen.queryByRole("button", { name: "下载到手机" })).toBeNull();
});

test("a row offers 下载到手机 for an episode on the server, then shows the ring and the ✓", async () => {
  const user = userEvent.setup();
  list(true);
  const row1 = (await screen.findByText("第1集")).closest("li")!;
  expect(within(row1).queryByRole("button", { name: "下载到手机" })).toBeNull(); // until the app answers
  answer([]);
  await user.click(within(row1).getByRole("button", { name: "下载到手机" }));
  const sent = n!.sent("offlineEpisode")[0];
  expect(sent).toMatchObject({ id: "episode0001", on: true, meta: { title: "第1集", channel_title: "某频道", duration_s: 1800 } });
  expect(sent.meta).not.toHaveProperty("description");
  expect(within(screen.getByText("第2集").closest("li")!).queryByRole("button", { name: "下载到手机" })).toBeNull(); // not on the server yet

  answer([{ id: "episode0001", state: "downloading", pct: 40 }]);
  await user.click(within(row1).getByRole("button", { name: "取消下载到手机" }));
  expect(n!.sent("offlineEpisode")[1]).toEqual({ type: "offlineEpisode", id: "episode0001", on: false });

  answer([{ id: "episode0001", state: "ready", pct: 100 }]);
  expect(within(row1).getByText("已下载到手机")).toBeInTheDocument();
});

test("a refusal says why in the row", async () => {
  list(true);
  const row1 = (await screen.findByText("第1集")).closest("li")!;
  answer([]);
  n!.emit({ type: "offlineEpisodeRefused", id: "episode0001", reason: "full" });
  expect(within(row1).getByRole("alert")).toHaveTextContent("手机上的节目已达上限 2 GB");
});

test("the episode page downloads, then removes from the phone", async () => {
  const user = userEvent.setup();
  n = installFakeNative("ios");
  const e = ep(1);
  renderWithApp(<Routes><Route path="/episodes/:id" element={<EpisodePage />} /></Routes>, {
    path: `/episodes/${e.video_id}`,
    routes: { [`GET /api/v1/episodes/${e.video_id}`]: () => ({ body: e }) },
  });
  await screen.findByRole("heading", { name: "第1集" });
  answer([]);
  await user.click(screen.getByRole("button", { name: "下载到手机" }));
  answer([{ id: "episode0001", state: "downloading", pct: 40 }]);
  expect(screen.getByRole("status")).toHaveTextContent("正在下载到手机… 40%");
  answer([{ id: "episode0001", state: "ready", pct: 100 }]);
  expect(screen.getByText("已下载到手机")).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "从手机删除" }));
  expect(n.sent("offlineEpisode").at(-1)).toEqual({ type: "offlineEpisode", id: "episode0001", on: false });
});

test("settings show the space downloaded episodes use", async () => {
  n = installFakeNative("ios");
  renderWithApp(<SettingsPage />, { path: "/settings" });
  await screen.findByRole("button", { name: "iPhone App 设置" });
  answer([], 300 * 1024 ** 2);
  expect(screen.getByText("手机上的节目：已用 300 MB，上限 2 GB")).toBeInTheDocument();
});

test("Channels opens the app's offline player when episodes are on the phone", async () => {
  const user = userEvent.setup();
  list(true);
  await screen.findByText("第1集");
  answer([{ id: "episode0002", state: "downloading", pct: 10 }]);
  expect(screen.queryByRole("button", { name: /手机上的节目/ })).toBeNull();
  answer([{ id: "episode0001", state: "ready", pct: 100 }]);
  await user.click(screen.getByRole("button", { name: "手机上的节目（1）" }));
  expect(n!.sent("openOfflinePlayer")).toHaveLength(1);
});
