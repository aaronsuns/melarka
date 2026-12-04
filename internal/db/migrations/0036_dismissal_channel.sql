-- 不感兴趣 now remembers the video's channel, so a user who keeps dismissing one channel's re-uploads
-- sees fewer of that channel (internal/recommend/taste.go). Older rows keep an empty channel.
ALTER TABLE recommendation_dismissals ADD COLUMN channel TEXT NOT NULL DEFAULT '';
