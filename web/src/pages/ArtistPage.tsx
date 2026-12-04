import { useEffect, useState } from "react";
import { useParams } from "react-router";
import { api, ApiError } from "../api/client";
import type { Album, Artist, Track } from "../api/types";
import { AlbumCards } from "../components/Cards";
import { Cover } from "../components/Cover";
import { errorMessage } from "../i18n/errors";
import { useT } from "../i18n/i18n";
import { usePlayer } from "../player/PlayerProvider";

// An artist's songs are read page by page, at most this many (the artist's
// page shows no list, so a huge catalog must not mean an endless loop).
const MAX_ARTIST_TRACKS = 2000;
const FAVORITE_PARALLEL = 4;

async function allArtistTracks(artistId: number): Promise<Track[]> {
  const out: Track[] = [];
  let cursor: string | undefined;
  do {
    const p = await api.tracks({ artist: artistId, sort: "album", limit: 500, cursor });
    out.push(...p.items);
    cursor = p.next_cursor || undefined;
  } while (cursor && out.length < MAX_ARTIST_TRACKS);
  return out;
}

export default function ArtistPage() {
  const t = useT();
  const { id } = useParams();
  const player = usePlayer();
  const [artist, setArtist] = useState<Artist | null>(null);
  const [albums, setAlbums] = useState<Album[]>([]);
  const [error, setError] = useState("");
  const [playError, setPlayError] = useState("");
  const [favBusy, setFavBusy] = useState(false);
  const [favError, setFavError] = useState("");
  // Whether the last look at the artist's songs found them all favorites.
  const [allFavorite, setAllFavorite] = useState(false);

  useEffect(() => {
    let cancelled = false;
    setError("");
    setArtist(null);
    setAlbums([]);
    api.artist(Number(id))
      .then((r) => {
        if (cancelled) return;
        setArtist(r.artist);
        setAlbums(r.albums);
      })
      .catch((e) => {
        if (cancelled) return;
        setError(e instanceof ApiError && e.status === 404 ? t("artist.notFound") : e.message);
      });
    return () => {
      cancelled = true;
    };
  }, [id, t]);

  async function playAll() {
    // The fetch below means playList() runs after an await, outside the
    // tap as far as iOS is concerned — prime the element inside it first.
    player.prime();
    setPlayError("");
    try {
      const p = await api.tracks({ artist: Number(id), sort: "album", limit: 500 });
      const ts = p.items.filter((track) => !track.broken);
      if (ts.length) player.playList(ts, 0);
      else setPlayError(t("artist.noPlayable"));
    } catch (e) {
      setPlayError(errorMessage(e, "artist.playFailed"));
    }
  }

  // The songs are read when the button is tapped, not with the page. Songs that
  // are not favorites yet are added; if there are none, the button turns into
  // "remove all" instead of removing anything on that tap, and the next tap does.
  async function favoriteAll() {
    if (favBusy) return;
    setFavBusy(true);
    setFavError("");
    try {
      const songs = (await allArtistTracks(Number(id))).filter((x) => !x.broken);
      const missing = songs.filter((x) => !x.favorite);
      const on = missing.length > 0;
      if (!on && !allFavorite) {
        setAllFavorite(true);
        return;
      }
      const todo = on ? missing : songs;
      let failed = false;
      let next = 0;
      const worker = async () => {
        while (!failed && next < todo.length) {
          const track = todo[next++];
          try {
            await api.setFavorite(track.id, on);
          } catch (e) {
            if (!failed) setFavError(errorMessage(e, "common.actionFailed"));
            failed = true;
          }
        }
      };
      await Promise.all(Array.from({ length: Math.min(FAVORITE_PARALLEL, todo.length) }, worker));
      setAllFavorite(on && !failed);
    } catch (e) {
      setFavError(errorMessage(e, "common.actionFailed"));
    } finally {
      setFavBusy(false);
    }
  }

  if (error) return <p className="muted">{error}</p>;
  if (!artist) return <p className="muted">{t("common.loading")}</p>;
  return (
    <>
      <header className="hero">
        <Cover seed={artist.name} size={120} round />
        <div className="hero-text">
          <h1 className="hero-title">{artist.name}</h1>
          <span className="muted small">{t("common.songCount", { count: artist.track_count })}</span>
        </div>
      </header>
      <div className="actions">
        <button className="primary" disabled={artist.track_count === 0} onClick={() => void playAll()}>{t("artist.playAll")}</button>
        <button className="secondary" disabled={artist.track_count === 0 || favBusy} onClick={() => void favoriteAll()}>
          {allFavorite ? t("artist.unfavoriteAll") : t("artist.favoriteAll")}
        </button>
      </div>
      {playError && <p className="error">{playError}</p>}
      {favError && <p className="error small">{favError}</p>}
      <h2 className="section-title">{t("artist.albumsHeading")}</h2>
      {albums.length === 0 ? <p className="muted">{t("artist.noAlbums")}</p> : <AlbumCards albums={albums} grid />}
    </>
  );
}
