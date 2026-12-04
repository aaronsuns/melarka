-- "别再根据这首歌推荐": a song the user no longer wants recommendations built from, set on a
-- recommendation row. Independent of favorites and dislikes: the song stays in the library and in
-- shuffle, and stays muted after it leaves the favorites.
CREATE TABLE recommendation_muted_seeds (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  track_id INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, track_id)
);
