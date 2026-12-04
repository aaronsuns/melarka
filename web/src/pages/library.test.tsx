import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { Link, Route, Routes } from "react-router";
import LibraryPage from "./LibraryPage";
import AlbumPage from "./AlbumPage";
import ArtistPage from "./ArtistPage";
import { renderWithApp } from "../test/render";
import { usePlayer, type Player } from "../player/PlayerProvider";
import type { Track } from "../api/types";

const tr = (id: number, extra: Partial<Track> = {}) =>
  ({ id, title: `歌${id}`, artist: "邓丽君", album: "精选", duration_ms: 1000, codec: "mp3", bitrate: 320, lossless: false, ...extra }) as Track;
let player!: Player;
function Grab() { player = usePlayer(); return null; }
const album = { id: 3, name: "精选", artist: "邓丽君", artist_id: 4, year: 1983, track_count: 2, library_id: 1 };

test("songs tab pages through the cursor", async () => {
  const tracks = vi.fn((_i: RequestInit, url: string) =>
    url.includes("cursor=100") ? { body: { items: [tr(3)], next_cursor: "" } } : { body: { items: [tr(1), tr(2)], next_cursor: "100" } });
  renderWithApp(<LibraryPage />, { path: "/library?tab=songs", routes: { "GET /api/v1/tracks": tracks } });
  expect(await screen.findByText("歌1")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", { name: "加载更多" }));
  expect(await screen.findByText("歌3")).toBeInTheDocument();
  expect(tracks.mock.calls[0][1]).toContain("sort=title");
});

// The songs tab's 随机播放 button shuffles the whole library.
test("songs tab shuffle button plays random tracks", async () => {
  const { audio } = renderWithApp(<LibraryPage />, {
    path: "/library?tab=songs",
    routes: { "GET /api/v1/tracks": () => ({ body: { items: [], next_cursor: "" } }), "GET /api/v1/tracks/random": () => ({ body: [tr(4)] }) },
  });
  await userEvent.click(await screen.findByRole("button", { name: /^\s*随机播放$/ }));
  await vi.waitFor(() => expect(audio.src).toContain("/tracks/4/stream"));
});

test("favorites tab has no global shuffle button", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=favorites", routes: { "GET /api/v1/tracks": () => ({ body: { items: [], next_cursor: "" } }) } });
  await screen.findByRole("tablist");
  expect(screen.queryByRole("button", { name: /^\s*随机播放$/ })).toBeNull();
});

test("favorites tab asks for favorite=1", async () => {
  const tracks = vi.fn(() => ({ body: { items: [tr(8, { favorite: true })], next_cursor: "" } }));
  renderWithApp(<LibraryPage />, { path: "/library?tab=favorites", routes: { "GET /api/v1/tracks": tracks } });
  expect(await screen.findByText("歌8")).toBeInTheDocument();
  expect((tracks.mock.calls[0] as unknown[])[1]).toContain("favorite=1");
});

test("Library opens on 收藏", async () => {
  const tracks = vi.fn(() => ({ body: { items: [tr(8, { favorite: true })], next_cursor: "" } }));
  renderWithApp(<LibraryPage />, { path: "/library", routes: { "GET /api/v1/tracks": tracks } });
  expect(await screen.findByText("歌8")).toBeInTheDocument();
  expect(screen.getByRole("tab", { name: "收藏" })).toHaveAttribute("aria-selected", "true");
  expect(screen.getAllByRole("tab")[0]).toHaveTextContent("收藏");
  expect((tracks.mock.calls[0] as unknown[])[1]).toContain("favorite=1");
});

test("albums tab shows album links", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=albums", routes: { "GET /api/v1/albums": () => ({ body: { items: [album], next_cursor: "" } }) } });
  const card = await screen.findByRole("link", { name: /^精选/ });
  expect(card).toHaveAttribute("href", "/albums/3");
  expect(card.querySelector(".cover img")).toHaveAttribute("src", "/api/v1/albums/3/cover?size=300");
});

test("album page plays all in order", async () => {
  const { audio } = renderWithApp(<Routes><Route path="/albums/:id" element={<AlbumPage />} /></Routes>, {
    path: "/albums/3",
    routes: { "GET /api/v1/albums/3": () => ({ body: { album, tracks: [tr(1), tr(2)] } }) },
  });
  await userEvent.click(await screen.findByRole("button", { name: "播放全部" }));
  expect(audio.src).toContain("/tracks/1/stream");
  expect(document.querySelector(".hero .cover img")).toHaveAttribute("src", "/api/v1/albums/3/cover?size=300");
  expect(screen.getByRole("link", { name: "邓丽君" })).toHaveAttribute("href", "/artists/4");
});

// The album's own button favorites every track that is not one yet (one call each,
// like a heart), then offers to take them all out again.
test("album page favorites every track, then un-favorites them all", async () => {
  const put = vi.fn(() => ({ status: 204, body: undefined }));
  const del = vi.fn(() => ({ status: 204, body: undefined }));
  renderWithApp(<Routes><Route path="/albums/:id" element={<AlbumPage />} /></Routes>, {
    path: "/albums/3",
    routes: {
      "GET /api/v1/albums/3": () => ({ body: { album, tracks: [tr(1, { favorite: true }), tr(2), tr(7, { broken: true })] } }),
      "PUT /api/v1/favorites/2": put,
      "DELETE /api/v1/favorites/1": del,
      "DELETE /api/v1/favorites/2": del,
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "全部加入收藏" }));
  expect(await screen.findByRole("button", { name: "全部取消收藏" })).toBeInTheDocument();
  expect(put).toHaveBeenCalledTimes(1); // track 1 already was one, track 7 is broken
  await userEvent.click(screen.getByRole("button", { name: "全部取消收藏" }));
  expect(await screen.findByRole("button", { name: "全部加入收藏" })).toBeInTheDocument();
  expect(del).toHaveBeenCalledTimes(2);
});

test("album page says so when favoriting fails and keeps what was done", async () => {
  renderWithApp(<Routes><Route path="/albums/:id" element={<AlbumPage />} /></Routes>, {
    path: "/albums/3",
    routes: {
      "GET /api/v1/albums/3": () => ({ body: { album, tracks: [tr(1), tr(2)] } }),
      "PUT /api/v1/favorites/1": () => ({ status: 204, body: undefined }),
      "PUT /api/v1/favorites/2": () => ({ status: 500, body: { error: "boom" } }),
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "全部加入收藏" }));
  expect(await screen.findByText("boom")).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "全部加入收藏" })).toBeEnabled(); // not everything is a favorite yet
});

test("artist page play-all loads that artist's tracks", async () => {
  const { audio } = renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/4",
    routes: {
      "GET /api/v1/artists/4": () => ({ body: { artist: { id: 4, name: "邓丽君", track_count: 2 }, albums: [album] } }),
      "GET /api/v1/tracks": (_i, url) => { expect(url).toContain("artist=4"); return { body: { items: [tr(5), tr(6)], next_cursor: "" } }; },
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "播放全部" }));
  await vi.waitFor(() => expect(audio.src).toContain("/tracks/5/stream"));
});

const artistRoutes = (tracks: () => unknown) => ({
  "GET /api/v1/artists/4": () => ({ body: { artist: { id: 4, name: "邓丽君", track_count: 3 }, albums: [album] } }),
  "GET /api/v1/tracks": tracks as () => { body: unknown },
});

// The artist's songs are read when the button is tapped (all pages); the ones that are
// not favorites yet are favorited, skipping broken files.
test("artist page favorites all the songs on every page", async () => {
  const put = vi.fn(() => ({ status: 204, body: undefined }));
  renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/4",
    routes: {
      ...artistRoutes(() => ({ body: { items: [] } })),
      "GET /api/v1/tracks": (_i: RequestInit, url: string) =>
        url.includes("cursor=c2")
          ? { body: { items: [tr(3), tr(9, { broken: true })], next_cursor: "" } }
          : { body: { items: [tr(1, { favorite: true }), tr(2)], next_cursor: "c2" } },
      "PUT /api/v1/favorites/2": put,
      "PUT /api/v1/favorites/3": put,
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "全部加入收藏" }));
  expect(await screen.findByRole("button", { name: "全部取消收藏" })).toBeInTheDocument();
  expect(put).toHaveBeenCalledTimes(2); // 1 already was one, 9 is broken
});

// Everything is already a favorite: the first tap only says so; it must not take them out.
test("artist page does not remove favorites on the tap that finds them all favorited", async () => {
  const del = vi.fn(() => ({ status: 204, body: undefined }));
  renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/4",
    routes: {
      ...artistRoutes(() => ({ body: { items: [tr(1, { favorite: true }), tr(2, { favorite: true })], next_cursor: "" } })),
      "DELETE /api/v1/favorites/1": del,
      "DELETE /api/v1/favorites/2": del,
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "全部加入收藏" }));
  const remove = await screen.findByRole("button", { name: "全部取消收藏" });
  expect(del).not.toHaveBeenCalled();
  await userEvent.click(remove);
  expect(await screen.findByRole("button", { name: "全部加入收藏" })).toBeInTheDocument();
  expect(del).toHaveBeenCalledTimes(2);
});

test("artist page says so when favoriting fails", async () => {
  renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/4",
    routes: {
      ...artistRoutes(() => ({ body: { items: [tr(1)], next_cursor: "" } })),
      "PUT /api/v1/favorites/1": () => ({ status: 500, body: { error: "boom" } }),
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "全部加入收藏" }));
  expect(await screen.findByText("boom")).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "全部加入收藏" })).toBeEnabled();
});

// A failed play-all fetch is shown, not swallowed.
test("artist page play-all shows an error when the tracks fail to load", async () => {
  renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/4",
    routes: {
      "GET /api/v1/artists/4": () => ({ body: { artist: { id: 4, name: "邓丽君", track_count: 2 }, albums: [album] } }),
      "GET /api/v1/tracks": () => ({ status: 500, body: { error: "服务器出错" } }),
    },
  });
  await userEvent.click(await screen.findByRole("button", { name: "播放全部" }));
  expect(await screen.findByText("服务器出错")).toBeInTheDocument();
});

test("unknown album shows not found", async () => {
  renderWithApp(<Routes><Route path="/albums/:id" element={<AlbumPage />} /></Routes>, {
    path: "/albums/99",
    routes: { "GET /api/v1/albums/99": () => ({ status: 404, body: { error: "not found" } }) },
  });
  expect(await screen.findByText("专辑不存在")).toBeInTheDocument();
});

test("navigating from a 404 album to a valid one recovers", async () => {
  renderWithApp(
    <Routes>
      <Route
        path="/albums/:id"
        element={
          <>
            <Link to="/albums/3">go</Link>
            <AlbumPage />
          </>
        }
      />
    </Routes>,
    {
      path: "/albums/99",
      routes: {
        "GET /api/v1/albums/99": () => ({ status: 404, body: { error: "not found" } }),
        "GET /api/v1/albums/3": () => ({ body: { album, tracks: [tr(1), tr(2)] } }),
      },
    },
  );
  expect(await screen.findByText("专辑不存在")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("link", { name: "go" }));
  expect(await screen.findByRole("heading", { name: "精选" })).toBeInTheDocument();
});

test("navigating from a 404 artist to a valid one recovers", async () => {
  renderWithApp(
    <Routes>
      <Route
        path="/artists/:id"
        element={
          <>
            <Link to="/artists/4">go</Link>
            <ArtistPage />
          </>
        }
      />
    </Routes>,
    {
      path: "/artists/99",
      routes: {
        "GET /api/v1/artists/99": () => ({ status: 404, body: { error: "not found" } }),
        "GET /api/v1/artists/4": () => ({ body: { artist: { id: 4, name: "邓丽君", track_count: 2 }, albums: [album] } }),
      },
    },
  );
  expect(await screen.findByText("歌手不存在")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("link", { name: "go" }));
  expect(await screen.findByRole("heading", { name: "邓丽君" })).toBeInTheDocument();
});

test("albums tab shows empty state message", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=albums", routes: { "GET /api/v1/albums": () => ({ body: { items: [], next_cursor: "" } }) } });
  expect(await screen.findByText("还没有专辑")).toBeInTheDocument();
});

test("artists tab shows empty state message", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=artists", routes: { "GET /api/v1/artists": () => ({ body: { items: [], next_cursor: "" } }) } });
  expect(await screen.findByText("还没有歌手")).toBeInTheDocument();
});

test("artist page shows empty albums state and disables play-all with no tracks", async () => {
  renderWithApp(<Routes><Route path="/artists/:id" element={<ArtistPage />} /></Routes>, {
    path: "/artists/5",
    routes: { "GET /api/v1/artists/5": () => ({ body: { artist: { id: 5, name: "无专辑歌手", track_count: 0 }, albums: [] } }) },
  });
  expect(await screen.findByText("没有专辑")).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "播放全部" })).toBeDisabled();
});

// 收藏: a search box narrows the favorites (on the server, pinyin too); tapping a song plays it,
// then the queue goes on as 随机播放收藏 (topped up with random favorites).
test("favorites: search, tap a song, and the queue continues as shuffled favorites", async () => {
  const urls: string[] = [];
  const { audio } = renderWithApp(<><LibraryPage /><Grab /></>, {
    path: "/library?tab=favorites",
    routes: {
      "GET /api/v1/tracks": (_i, url) => {
        urls.push(url);
        return { body: { items: url.includes("q=") ? [tr(7, { title: "月亮代表我的心" })] : [tr(1), tr(2), tr(7, { title: "月亮代表我的心" })], next_cursor: "" } };
      },
      "GET /api/v1/tracks/random": () => ({ body: { tracks: [tr(1), tr(2)], source: "favorites" } }),
    },
  });
  expect(await screen.findByText("歌1")).toBeInTheDocument();
  await userEvent.type(screen.getByRole("searchbox", { name: "搜索收藏" }), "yldb");
  await vi.waitFor(() => expect(urls.some((u) => u.includes("q=yldb") && u.includes("favorite=1"))).toBe(true));
  // The list reloads for the query: wait for its answer, not just for the old rows to go.
  await vi.waitFor(() => {
    expect(screen.queryByText("歌1")).toBeNull();
    expect(screen.getByText("月亮代表我的心")).toBeInTheDocument();
  });
  await userEvent.click(screen.getByText("月亮代表我的心"));
  expect(audio.src).toContain("/tracks/7/stream");
  expect(player.queue.tracks[0].id).toBe(7);
  expect(player.queue.source).toBe("favorites");
});

// 大图模式 (account setting large_mode): only 收藏 becomes a cover grid.
const largeModePrefs = (on: boolean | undefined) => ({ "GET /api/v1/me/preferences": () => ({ body: on === undefined ? { language: null, on_open: "resume" } : { language: null, on_open: "resume", large_mode: on } }) });
const someTracks = { "GET /api/v1/tracks": () => ({ body: { items: [tr(1), tr(2)], next_cursor: "" } }) };

test("large mode: 收藏 is a cover grid", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=favorites", routes: { ...someTracks, ...largeModePrefs(true) } });
  await screen.findByText("歌1");
  await vi.waitFor(() => expect(document.querySelector("ul.tracks")).toHaveClass("tracks-grid"));
});

test("large mode: the 歌曲 tab keeps its rows", async () => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=songs", routes: { ...someTracks, ...largeModePrefs(true) } });
  await screen.findByText("歌1");
  await new Promise((r) => setTimeout(r, 50)); // let the preferences answer land
  expect(document.querySelector("ul.tracks")).not.toHaveClass("tracks-grid");
});

test.each([false, undefined])("large_mode %s: 收藏 keeps its rows", async (on) => {
  renderWithApp(<LibraryPage />, { path: "/library?tab=favorites", routes: { ...someTracks, ...largeModePrefs(on) } });
  await screen.findByText("歌1");
  await new Promise((r) => setTimeout(r, 50));
  expect(document.querySelector("ul.tracks")).not.toHaveClass("tracks-grid");
});

test("large mode: an empty 收藏 still says so and keeps the search box", async () => {
  renderWithApp(<LibraryPage />, {
    path: "/library?tab=favorites",
    routes: { "GET /api/v1/tracks": () => ({ body: { items: [], next_cursor: "" } }), ...largeModePrefs(true) },
  });
  expect(await screen.findByText("还没有收藏的歌", { exact: false })).toBeInTheDocument();
  expect(screen.getByRole("searchbox", { name: "搜索收藏" })).toBeInTheDocument();
});
