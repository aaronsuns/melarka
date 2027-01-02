import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router";
import { AuthProvider } from "../../auth/AuthProvider";
import { PlayerProvider, usePlayer } from "../../player/PlayerProvider";
import { FakeAudio } from "../../test/setup";
import { renderWithApp } from "../../test/render";
import PendingPage from "./PendingPage";
import AllDownloadsPage from "./AllDownloadsPage";
import TrashPage from "./TrashPage";
import LibrariesPage from "./LibrariesPage";
import SystemPage from "./SystemPage";
import SettingsPage from "../SettingsPage";
import type { DownloadJob, Library, ScanStatus, Track, TrashItem } from "../../api/types";

const track = (id: number, title: string, extra: Partial<Track> = {}): Track => ({
  id,
  title,
  artist: "歌手",
  artist_id: null,
  album: "专辑",
  album_id: null,
  year: null,
  duration_ms: 180_000,
  codec: "mp3",
  bitrate: 320,
  lossless: false,
  status: "pending",
  broken: false,
  broken_reason: "",
  favorite: false,
  disliked: false,
  library_id: 1,
  path: `a/${id}.mp3`,
  added_at: id,
  track_no: null,
  disc_no: null,
  ...extra,
});

const pendingPage = (items: Track[]) => ({ body: { items, next_cursor: "" } });

// ---------- PendingPage ----------

test("全选 then 保留所选 sends a PUT per track and clears the list", async () => {
  const put = vi.fn(() => ({ status: 204 }));
  renderWithApp(<PendingPage />, {
    role: "admin",
    path: "/admin/pending",
    routes: {
      "GET /api/v1/tracks": () => pendingPage([track(1, "歌A"), track(2, "歌B")]),
      "PUT /api/v1/tracks/1/status": put,
      "PUT /api/v1/tracks/2/status": put,
    },
  });
  await screen.findByText("歌A");
  await userEvent.click(screen.getByRole("button", { name: "全选" }));
  await userEvent.click(screen.getByRole("button", { name: "保留所选" }));
  await vi.waitFor(() => expect(put).toHaveBeenCalledTimes(2));
  expect(JSON.parse(((put.mock.calls[0] as unknown[])[0] as RequestInit).body as string)).toEqual({ status: "kept" });
  await vi.waitFor(() => expect(screen.queryByText("歌A")).toBeNull());
  expect(screen.queryByText("歌B")).toBeNull();
});

test("bulk keep stops at the first error and shows it, leaving the rest unprocessed", async () => {
  const put = vi
    .fn()
    .mockReturnValueOnce({ status: 500, body: { error: "保存失败" } })
    .mockReturnValue({ status: 204 });
  renderWithApp(<PendingPage />, {
    role: "admin",
    path: "/admin/pending",
    routes: {
      "GET /api/v1/tracks": () => pendingPage([track(1, "歌A"), track(2, "歌B")]),
      "PUT /api/v1/tracks/1/status": put,
      "PUT /api/v1/tracks/2/status": put,
    },
  });
  await screen.findByText("歌A");
  await userEvent.click(screen.getByRole("button", { name: "全选" }));
  await userEvent.click(screen.getByRole("button", { name: "保留所选" }));
  expect(await screen.findByText("保存失败")).toBeInTheDocument();
  expect(put).toHaveBeenCalledTimes(1);
  expect(screen.getByText("歌A")).toBeInTheDocument();
  expect(screen.getByText("歌B")).toBeInTheDocument();
});

test("删除所选 requires a second tap before trashing the selected tracks", async () => {
  const del = vi.fn(() => ({ status: 204 }));
  renderWithApp(<PendingPage />, {
    role: "admin",
    path: "/admin/pending",
    routes: {
      "GET /api/v1/tracks": () => pendingPage([track(1, "歌A")]),
      "DELETE /api/v1/tracks/1": del,
    },
  });
  await screen.findByText("歌A");
  await userEvent.click(screen.getByLabelText("选择：歌A"));
  await userEvent.click(screen.getByRole("button", { name: "删除所选" }));
  expect(del).not.toHaveBeenCalled();
  expect(screen.getByRole("button", { name: "确认删除所选" })).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "确认删除所选" }));
  await vi.waitFor(() => expect(del).toHaveBeenCalled());
  await vi.waitFor(() => expect(screen.queryByText("歌A")).toBeNull());
});

test("tapping a pending row plays it", async () => {
  const { audio } = renderWithApp(<PendingPage />, {
    role: "admin",
    path: "/admin/pending",
    routes: { "GET /api/v1/tracks": () => pendingPage([track(5, "歌C")]) },
  });
  await screen.findByText("歌C");
  await userEvent.click(screen.getByRole("button", { name: "播放：歌C" }));
  await vi.waitFor(() => expect(audio.src).toContain("/tracks/5/stream"));
});

function QueueProbe() {
  const { queue } = usePlayer();
  return <div data-testid="queue">{queue.tracks.map((t) => t.id).join(",")}</div>;
}

test("deleting a playing pending track in bulk removes it from the player queue too", async () => {
  const del = vi.fn(() => ({ status: 204 }));
  renderWithApp(
    <>
      <PendingPage />
      <QueueProbe />
    </>,
    {
      role: "admin",
      path: "/admin/pending",
      routes: {
        "GET /api/v1/tracks": () => pendingPage([track(1, "歌A"), track(2, "歌B")]),
        "DELETE /api/v1/tracks/1": del,
      },
    },
  );
  await screen.findByText("歌A");
  await userEvent.click(screen.getByRole("button", { name: "播放：歌A" })); // now playing, both tracks queued
  await vi.waitFor(() => expect(screen.getByTestId("queue").textContent).toBe("1,2"));

  await userEvent.click(screen.getByLabelText("选择：歌A"));
  await userEvent.click(screen.getByRole("button", { name: "删除所选" }));
  await userEvent.click(screen.getByRole("button", { name: "确认删除所选" }));
  await vi.waitFor(() => expect(del).toHaveBeenCalled());
  await vi.waitFor(() => expect(screen.getByTestId("queue").textContent).toBe("2"));
});

// ---------- AllDownloadsPage ----------

const job = (id: number, extra: Partial<DownloadJob> = {}): DownloadJob => ({
  id,
  user_id: 1,
  username: "bob",
  url: "https://www.youtube.com/watch?v=abc",
  video_id: "abc",
  title: "歌曲标题",
  channel: "频道A",
  duration_s: 200,
  thumbnail: "https://i.ytimg.com/vi/abc/default.jpg",
  status: "downloading",
  progress: 10,
  error: "",
  track_id: null,
  track_available: false,
  created_at: 1,
  updated_at: 1,
  ...extra,
});

test("admin all-downloads shows every job with its owner's username", async () => {
  renderWithApp(<AllDownloadsPage />, {
    role: "admin",
    path: "/admin/downloads",
    routes: { "GET /api/v1/downloads": () => ({ body: [job(1, { username: "carol" })] }), "GET /api/v1/users": () => ({ body: [] }) },
  });
  await screen.findByText("歌曲标题");
  expect(screen.getByText("频道A · carol")).toBeInTheDocument();
});

// ---------- TrashPage ----------

const trashItem = (trackId: number, path: string, extra: Partial<TrashItem> = {}): TrashItem => ({
  track_id: trackId,
  path,
  trashed_at: Math.floor(Date.now() / 1000),
  purge_at: Math.floor(Date.now() / 1000) + 30 * 86400,
  ...extra,
});

test("restore shows the conflict message on a 409", async () => {
  const restore = vi.fn(() => ({ status: 409, body: { error: "a file already exists at the original path" } }));
  renderWithApp(<TrashPage />, {
    role: "admin",
    path: "/admin/trash",
    routes: {
      "GET /api/v1/trash": () => ({ body: [trashItem(7, "music/old.mp3")] }),
      "POST /api/v1/trash/7/restore": restore,
    },
  });
  await screen.findByText("music/old.mp3");
  await userEvent.click(screen.getByRole("button", { name: "恢复：music/old.mp3" }));
  expect(await screen.findByText("原位置已有同名文件")).toBeInTheDocument();
  expect(screen.getByText("music/old.mp3")).toBeInTheDocument(); // row stays
});

test("empty trash needs a second tap and reports the purged count", async () => {
  const purge = vi.fn(() => ({ status: 200, body: { purged: 3 } }));
  renderWithApp(<TrashPage />, {
    role: "admin",
    path: "/admin/trash",
    routes: {
      "GET /api/v1/trash": () => ({ body: [trashItem(1, "a.mp3"), trashItem(2, "b.mp3")] }),
      "DELETE /api/v1/trash": purge,
    },
  });
  await screen.findByText("a.mp3");
  await userEvent.click(screen.getByRole("button", { name: "清空回收站" }));
  expect(purge).not.toHaveBeenCalled();
  await userEvent.click(screen.getByRole("button", { name: "确认清空回收站" }));
  expect(await screen.findByText("已删除 3 首")).toBeInTheDocument();
  await vi.waitFor(() => expect(screen.queryByText("a.mp3")).toBeNull());
});

// ---------- LibrariesPage ----------

const library = (id: number, name: string, extra: Partial<Library> = {}): Library => ({
  id,
  name,
  root: `/music/${name}`,
  download_target: false,
  last_scan_at: 1000,
  ...extra,
});

const scanStatus = (libraryId: number, extra: Partial<ScanStatus> = {}): ScanStatus => ({
  library_id: libraryId,
  running: false,
  last: { added: 0, updated: 0, moved: 0, missing: 0, broken: 0, unchanged: 0 },
  last_error: "",
  finished_at: 1000,
  ...extra,
});

test("重新扫描 triggers the scan and polls status every 2s until it finishes", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true });
  try {
    const trigger = vi.fn(() => ({ status: 202, body: { queued_at: 1 } }));
    const status = vi
      .fn()
      .mockReturnValueOnce({ body: [scanStatus(1)] }) // initial load: idle
      .mockReturnValueOnce({ body: [scanStatus(1, { running: true })] }) // first poll after trigger
      .mockReturnValue({
        body: [scanStatus(1, { running: false, finished_at: 2000, last: { added: 3, updated: 1, moved: 0, missing: 0, broken: 2, unchanged: 5 } })],
      });
    renderWithApp(<LibrariesPage />, {
      role: "admin",
      path: "/admin/libraries",
      routes: {
        "GET /api/v1/admin/libraries": () => ({ body: [library(1, "主库")] }),
        "GET /api/v1/admin/scan/status": status,
        "POST /api/v1/admin/scan": trigger,
        "GET /api/v1/admin/broken-tracks": () => ({ body: { items: [], total: 0 } }),
      },
    });
    await vi.waitFor(() => expect(screen.getByText("主库")).toBeInTheDocument());
    await userEvent.click(screen.getByRole("button", { name: "重新扫描：主库" }));
    await vi.waitFor(() => expect(trigger).toHaveBeenCalledTimes(1));
    expect(((trigger.mock.calls[0] as unknown[])[1] as string)).toContain("library=1");
    await vi.waitFor(() => expect(status).toHaveBeenCalledTimes(2));
    await vi.advanceTimersByTimeAsync(2000);
    await vi.waitFor(() => expect(status).toHaveBeenCalledTimes(3));
    await vi.waitFor(() => expect(screen.getByText("新增 3 · 更新 1 · 移动 0 · 缺失 0 · 损坏 2 · 未变 5")).toBeInTheDocument());
  } finally {
    vi.useRealTimers();
  }
});

test("broken files section shows the path and a reason, or 无法读取 when there's none", async () => {
  renderWithApp(<LibrariesPage />, {
    role: "admin",
    path: "/admin/libraries",
    routes: {
      "GET /api/v1/admin/libraries": () => ({ body: [] }),
      "GET /api/v1/admin/scan/status": () => ({ body: [] }),
      "GET /api/v1/admin/broken-tracks": () => ({
        body: { items: [track(9, "坏歌1", { broken: true, broken_reason: "corrupt", path: "bad1.wma" }), track(10, "坏歌2", { broken: true, path: "bad2.wma" })], total: 2 },
      }),
    },
  });
  expect(await screen.findByText("bad1.wma")).toBeInTheDocument();
  expect(screen.getByText("corrupt")).toBeInTheDocument();
  expect(screen.getByText("bad2.wma")).toBeInTheDocument();
  expect(screen.getByText("无法读取")).toBeInTheDocument();
});

const brokenList = (items: Track[], total = items.length) => ({ body: { items, total } });

test("全部删除 asks with the server's total, then moves every broken file to the trash, sending that total", async () => {
  const del = vi.fn(() => ({ status: 200, body: { trashed: 502 } }));
  let list = brokenList([track(9, "坏歌1", { broken: true, path: "bad1.wma" }), track(10, "坏歌2", { broken: true, path: "bad2.wma" })], 502);
  renderWithApp(<LibrariesPage />, {
    role: "admin",
    path: "/admin/libraries",
    routes: {
      "GET /api/v1/admin/libraries": () => ({ body: [] }),
      "GET /api/v1/admin/scan/status": () => ({ body: [] }),
      "GET /api/v1/admin/broken-tracks": () => list,
      "DELETE /api/v1/admin/broken-tracks": del,
    },
  });
  await screen.findByText("bad1.wma");
  await userEvent.click(screen.getByRole("button", { name: "全部删除" }));
  const dialog = screen.getByRole("alertdialog");
  // The total, not the 2 rows listed.
  expect(dialog).toHaveTextContent("把 502 个损坏文件移到回收站？30 天内可以在回收站恢复。");
  // 取消 sends nothing.
  await userEvent.click(within(dialog).getByRole("button", { name: "取消" }));
  expect(screen.queryByRole("alertdialog")).toBeNull();
  expect(del).not.toHaveBeenCalled();
  await userEvent.click(screen.getByRole("button", { name: "全部删除" }));
  list = brokenList([]);
  await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "移到回收站" }));
  expect(await screen.findByText("已把 502 个文件移到回收站")).toBeInTheDocument();
  expect(del).toHaveBeenCalledTimes(1);
  expect((del.mock.calls[0] as unknown[])[1]).toContain("expect=502");
  expect(screen.queryByText("bad1.wma")).toBeNull();
  expect(screen.getByText("没有损坏文件")).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "全部删除" })).toBeNull();
});

test("全部删除: when the count changed meanwhile nothing moves, it says so and asks again with the new total", async () => {
  let list = brokenList([track(9, "坏歌1", { broken: true, path: "bad1.wma" })]);
  renderWithApp(<LibrariesPage />, {
    role: "admin",
    path: "/admin/libraries",
    routes: {
      "GET /api/v1/admin/libraries": () => ({ body: [] }),
      "GET /api/v1/admin/scan/status": () => ({ body: [] }),
      "GET /api/v1/admin/broken-tracks": () => list,
      "DELETE /api/v1/admin/broken-tracks": () => {
        list = brokenList([track(9, "坏歌1", { broken: true, path: "bad1.wma" }), track(11, "坏歌3", { broken: true, path: "bad3.wma" })]);
        return { status: 409, body: { error: "the number of broken files changed; look at the list again", code: "broken_count_changed" } };
      },
    },
  });
  await screen.findByText("bad1.wma");
  await userEvent.click(screen.getByRole("button", { name: "全部删除" }));
  expect(screen.getByRole("alertdialog")).toHaveTextContent("把 1 个损坏文件");
  await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "移到回收站" }));
  expect(await screen.findByText("损坏文件的数量变了，请看一下列表再试")).toBeInTheDocument();
  expect(await screen.findByText("bad3.wma")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "全部删除" }));
  expect(screen.getByRole("alertdialog")).toHaveTextContent("把 2 个损坏文件");
});

test("全部删除: when some files can't be moved, it says so and shows what is left", async () => {
  let list = brokenList([track(9, "坏歌1", { broken: true, path: "bad1.wma" }), track(10, "坏歌2", { broken: true, path: "bad2.wma" })]);
  renderWithApp(<LibrariesPage />, {
    role: "admin",
    path: "/admin/libraries",
    routes: {
      "GET /api/v1/admin/libraries": () => ({ body: [] }),
      "GET /api/v1/admin/scan/status": () => ({ body: [] }),
      "GET /api/v1/admin/broken-tracks": () => list,
      "DELETE /api/v1/admin/broken-tracks": () => {
        list = brokenList(list.body.items.slice(1));
        return { status: 500, body: { error: "1 of 2 damaged files could not be moved to the trash", code: "broken_trash_incomplete" } };
      },
    },
  });
  await screen.findByText("bad1.wma");
  await userEvent.click(screen.getByRole("button", { name: "全部删除" }));
  await userEvent.click(within(screen.getByRole("alertdialog")).getByRole("button", { name: "移到回收站" }));
  expect(await screen.findByText("有些损坏文件没能移到回收站")).toBeInTheDocument();
  await vi.waitFor(() => expect(screen.queryByText("bad1.wma")).toBeNull());
  expect(screen.getByText("bad2.wma")).toBeInTheDocument();
});

// ---------- SystemPage ----------

test("shows the current yt-dlp version and updates it", async () => {
  const update = vi.fn(() => ({ status: 200, body: { version: "2026.09.01", path: "/data/yt-dlp" } }));
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: {
      "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp" } }),
      "POST /api/v1/admin/ytdlp/update": update,
    },
  });
  expect(await screen.findByText("当前版本：2026.01.01")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "更新 yt-dlp" }));
  expect(await screen.findByText("已更新到 2026.09.01")).toBeInTheDocument();
  expect(screen.getByText("当前版本：2026.09.01")).toBeInTheDocument();
});

test("shows how yt-dlp updates itself and when the last update failed", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: {
      "GET /api/v1/admin/ytdlp": () => ({
        body: {
          version: "2026.01.01",
          path: "/data/yt-dlp",
          auto_update_every_s: 86400,
          last_attempt: 1_800_000_000,
          last_success: 1_799_900_000,
          last_source: "scheduled",
          last_error: "Unable to download",
        },
      }),
    },
  });
  expect(await screen.findByText("每 24 小时自动更新一次。")).toBeInTheDocument();
  expect(screen.getByText(/上次更新成功：/)).toBeInTheDocument();
  expect(screen.getByRole("alert")).toHaveTextContent(/上次更新失败（.*）：Unable to download/);
});

const ytHealth = (streak: number) => ({
  body: { version: "2026.01.01", path: "/data/yt-dlp", health: { kind: "outdated", streak, last: 1_800_000_000 } },
});

test("tells the admin what to do when YouTube keeps failing", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: { "GET /api/v1/admin/ytdlp": () => ytHealth(4) },
  });
  expect(await screen.findByRole("alert")).toHaveTextContent(/连续失败 4 次.*更新 yt-dlp/);
});

test("one YouTube failure is not worth an admin warning", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: { "GET /api/v1/admin/ytdlp": () => ytHealth(1) },
  });
  expect(await screen.findByText(/当前版本/)).toBeInTheDocument();
  expect(screen.queryByRole("alert")).toBeNull();
});

test("says when the last yt-dlp update started by itself after YouTube kept failing", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: {
      "GET /api/v1/admin/ytdlp": () => ({
        body: { version: "2026.09.01", path: "/data/yt-dlp", auto_update_every_s: 86400, last_attempt: 1_800_000_000, last_success: 1_800_000_000, last_source: "auto", last_error: "" },
      }),
    },
  });
  expect(await screen.findByText("上次更新是自动触发的，因为 YouTube 请求一直失败。")).toBeInTheDocument();
});

test("says so when automatic yt-dlp updates are off", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: { "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp", auto_update_every_s: 0 } }) },
  });
  expect(await screen.findByText(/自动更新已关闭/)).toBeInTheDocument();
  expect(screen.queryByRole("alert")).toBeNull();
});

test("the anonymous install count is on by default and the admin can turn it off", async () => {
  const put = vi.fn((init: RequestInit) => ({ status: 200, body: JSON.parse(init.body as string) }));
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: {
      "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp" } }),
      "GET /api/v1/admin/usage-ping": () => ({ body: { enabled: true, env_off: false } }),
      "PUT /api/v1/admin/usage-ping": put,
    },
  });
  const box = await screen.findByRole("checkbox", { name: "每周发送匿名计数" });
  expect(box).toBeChecked();
  expect(screen.getByText(/默认开启/)).toBeInTheDocument();
  await userEvent.click(box);
  await waitFor(() => expect(box).not.toBeChecked());
  expect(put).toHaveBeenCalledTimes(1);
  expect(JSON.parse(put.mock.calls[0][0].body as string)).toEqual({ enabled: false });
});

test("LARK_USAGE_PING=off locks the anonymous count switch off", async () => {
  renderWithApp(<SystemPage />, {
    role: "admin",
    path: "/admin/system",
    routes: {
      "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp" } }),
      "GET /api/v1/admin/usage-ping": () => ({ body: { enabled: false, env_off: true } }),
    },
  });
  const box = await screen.findByRole("checkbox", { name: "每周发送匿名计数" });
  expect(box).not.toBeChecked();
  expect(box).toBeDisabled();
  expect(screen.getByText(/LARK_USAGE_PING=off 关闭/)).toBeInTheDocument();
});

test("yt-dlp update shows a timeout message after 60s with no response", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true });
  try {
    // mockFetch's handlers run synchronously (it destructures {status,
    // body} straight off the return value), so a hung request has to be
    // stubbed by hand, as in youtube.test.tsx's slow-search test.
    const fn = vi.fn((input: RequestInfo | URL, init?: RequestInit) => {
      const url = typeof input === "string" ? input : input.toString();
      if (url.includes("/me")) return Promise.resolve(new Response(JSON.stringify({ id: 1, username: "u", role: "admin" }), { status: 200 }));
      if (url.includes("/queue")) {
        return Promise.resolve(
          new Response(JSON.stringify({ queue: { track_ids: [], current_index: 0, position_ms: 0, version: 0, updated_by: "", updated_at: 0 }, tracks: [] }), { status: 200 }),
        );
      }
      if (url.includes("/radio/next")) return Promise.resolve(new Response(JSON.stringify([]), { status: 200 }));
      if (url.includes("/admin/ytdlp/update") && init?.method === "POST") return new Promise<Response>(() => {});
      if (url.includes("/admin/ytdlp")) return Promise.resolve(new Response(JSON.stringify({ version: "2026.01.01", path: "/data/yt-dlp" }), { status: 200 }));
      return Promise.resolve(new Response(JSON.stringify({ error: "no mock" }), { status: 599 }));
    });
    vi.stubGlobal("fetch", fn);

    render(
      <MemoryRouter initialEntries={["/admin/system"]}>
        <AuthProvider>
          <PlayerProvider audio={new FakeAudio() as unknown as HTMLAudioElement} userId={1}>
            <SystemPage />
          </PlayerProvider>
        </AuthProvider>
      </MemoryRouter>,
    );
    await screen.findByText("当前版本：2026.01.01");
    await userEvent.click(screen.getByRole("button", { name: "更新 yt-dlp" }));
    await vi.advanceTimersByTimeAsync(60_000);
    expect(await screen.findByText("更新超时（60 秒）")).toBeInTheDocument();
  } finally {
    vi.useRealTimers();
  }
});

test("更新 stays disabled past the timeout message until the real request actually settles", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true });
  try {
    let resolveUpdate!: (r: Response) => void;
    const fn = vi.fn((input: RequestInfo | URL, init?: RequestInit) => {
      const url = typeof input === "string" ? input : input.toString();
      if (url.includes("/me")) return Promise.resolve(new Response(JSON.stringify({ id: 1, username: "u", role: "admin" }), { status: 200 }));
      if (url.includes("/queue")) {
        return Promise.resolve(
          new Response(JSON.stringify({ queue: { track_ids: [], current_index: 0, position_ms: 0, version: 0, updated_by: "", updated_at: 0 }, tracks: [] }), { status: 200 }),
        );
      }
      if (url.includes("/radio/next")) return Promise.resolve(new Response(JSON.stringify([]), { status: 200 }));
      if (url.includes("/admin/ytdlp/update") && init?.method === "POST") {
        return new Promise<Response>((res) => {
          resolveUpdate = res;
        });
      }
      if (url.includes("/admin/ytdlp")) return Promise.resolve(new Response(JSON.stringify({ version: "2026.01.01", path: "/data/yt-dlp" }), { status: 200 }));
      return Promise.resolve(new Response(JSON.stringify({ error: "no mock" }), { status: 599 }));
    });
    vi.stubGlobal("fetch", fn);

    render(
      <MemoryRouter initialEntries={["/admin/system"]}>
        <AuthProvider>
          <PlayerProvider audio={new FakeAudio() as unknown as HTMLAudioElement} userId={1}>
            <SystemPage />
          </PlayerProvider>
        </AuthProvider>
      </MemoryRouter>,
    );
    await screen.findByText("当前版本：2026.01.01");
    await userEvent.click(screen.getByRole("button", { name: "更新 yt-dlp" }));
    await vi.advanceTimersByTimeAsync(60_000);
    await screen.findByText("更新超时（60 秒）");
    expect(screen.getByRole("button", { name: "更新中…" })).toBeDisabled();

    // The real request finally settles, well after the client gave up.
    resolveUpdate(new Response(JSON.stringify({ version: "2026.09.01", path: "/data/yt-dlp" }), { status: 200 }));
    await vi.waitFor(() => expect(screen.getByRole("button", { name: "更新 yt-dlp" })).not.toBeDisabled());
  } finally {
    vi.useRealTimers();
  }
});

const lastfmRoutes = (pro_required: boolean) => ({
  "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp" } }),
  "GET /api/v1/admin/lastfm": () => ({ body: { configured: true, pro_required } }),
});

test("says when Last.fm refuses the key because it needs Pro", async () => {
  renderWithApp(<SystemPage />, { role: "admin", path: "/admin/system", routes: lastfmRoutes(true) });
  expect(await screen.findByRole("alert")).toHaveTextContent(/Last\.fm.*Pro/);
});

test("says nothing about Last.fm while it works", async () => {
  renderWithApp(<SystemPage />, { role: "admin", path: "/admin/system", routes: lastfmRoutes(false) });
  expect(await screen.findByText(/当前版本/)).toBeInTheDocument();
  expect(screen.queryByText(/Last\.fm/)).not.toBeInTheDocument();
});

const newerRoutes = (newer: boolean) => ({
  "GET /api/v1/admin/ytdlp": () => ({ body: { version: "2026.01.01", path: "/data/yt-dlp" } }),
  "GET /api/v1/admin/update-check": () => ({
    body: newer
      ? { enabled: true, current: "0.2.23", latest: "0.3.0", url: "https://github.com/aaronsuns/melarka/releases/tag/v0.3.0", newer: true, checked_at: 1 }
      : { enabled: false, current: "0.2.23", latest: "", url: "https://github.com/aaronsuns/melarka/releases", newer: false, checked_at: 0 },
  }),
});

test("tells the admin a newer Melarka exists and remembers the dismissal per version", async () => {
  localStorage.removeItem("lark.updateDismissed");
  renderWithApp(<SystemPage />, { role: "admin", path: "/admin/system", routes: newerRoutes(true) });
  expect(await screen.findByText(/Melarka 0\.3\.0 已发布（当前 0\.2\.23）/)).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "更新说明" })).toHaveAttribute("href", "https://github.com/aaronsuns/melarka/releases/tag/v0.3.0");
  expect(screen.getByText(/docker compose pull/)).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "忽略" }));
  expect(screen.queryByText(/已发布/)).not.toBeInTheDocument();
  expect(localStorage.getItem("lark.updateDismissed")).toBe("0.3.0");
});

test("a dismissed version stays hidden on the next visit", async () => {
  localStorage.setItem("lark.updateDismissed", "0.3.0");
  renderWithApp(<SystemPage />, { role: "admin", path: "/admin/system", routes: newerRoutes(true) });
  expect(await screen.findByText("当前版本：2026.01.01")).toBeInTheDocument();
  expect(screen.queryByText(/已发布/)).not.toBeInTheDocument();
  localStorage.removeItem("lark.updateDismissed");
});

test("no update banner when nothing is newer or the check is off", async () => {
  localStorage.removeItem("lark.updateDismissed");
  renderWithApp(<SystemPage />, { role: "admin", path: "/admin/system", routes: newerRoutes(false) });
  expect(await screen.findByText("当前版本：2026.01.01")).toBeInTheDocument();
  expect(screen.queryByRole("link", { name: "更新说明" })).not.toBeInTheDocument();
});

test("an admin behind the latest release sees a 有新版 pill on 管理 in Settings until the version is dismissed", async () => {
  localStorage.removeItem("lark.updateDismissed");
  renderWithApp(<SettingsPage />, { role: "admin", path: "/settings", routes: newerRoutes(true) });
  expect(await screen.findByText("有新版")).toBeInTheDocument();
  localStorage.setItem("lark.updateDismissed", "0.3.0");
  window.dispatchEvent(new Event("lark:update-dismissed"));
  await waitFor(() => expect(screen.queryByText("有新版")).not.toBeInTheDocument());
  localStorage.removeItem("lark.updateDismissed");
});

test("no 有新版 pill when nothing is newer", async () => {
  localStorage.removeItem("lark.updateDismissed");
  renderWithApp(<SettingsPage />, { role: "admin", path: "/settings", routes: newerRoutes(false) });
  expect(await screen.findByRole("link", { name: "管理" })).toBeInTheDocument();
  expect(screen.queryByText("有新版")).not.toBeInTheDocument();
});
