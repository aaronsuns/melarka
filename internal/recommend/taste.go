package recommend

import (
	"context"
	"sort"
	"time"
)

const (
	// A channel the user has dismissed from before is suggested less: each dismissal in the last
	// dismissWindow adds dismissPenalty to the divisor (1 → ×0.67, 2 → ×0.5, 4 → ×0.33).
	dismissWindow  = 180 * 24 * time.Hour
	dismissPenalty = 0.5
	// A channel the user has downloaded from is suggested more: +keptBonus per finished download, up to keptMax of them.
	keptBonus = 0.15
	keptMax   = 4
	// Diversity: at most maxPerChannel picks from one channel (unless the user has downloaded from it), and no seed song takes more than
	// maxPerSeed of the list (more when there are very few seeds, so the list still fills).
	maxPerChannel = 3
	maxPerSeed    = 4
	// A list shorter than this is topped up with skipped candidates rather than left thin.
	minDiverse = 12
)

// channelFactors scales each channel's candidates by what this user has done with it: finished downloads
// raise it, dismissals lower it. A channel with neither is absent (factor 1).
func (s *Service) channelFactors(ctx context.Context, userID int64) (map[string]float64, error) {
	dismissed := map[string]int{}
	rows, err := s.DB.QueryContext(ctx, `SELECT channel, COUNT(*) FROM recommendation_dismissals
		WHERE user_id=? AND channel!='' AND created_at>=? GROUP BY channel`, userID, s.now().Add(-dismissWindow).Unix())
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var ch string
		var n int
		if err := rows.Scan(&ch, &n); err != nil {
			rows.Close()
			return nil, err
		}
		dismissed[ch] = n
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	kept := map[string]int{}
	rows, err = s.DB.QueryContext(ctx, `SELECT d.channel, COUNT(DISTINCT d.id) FROM download_requests r JOIN downloads d ON d.id=r.download_id
		WHERE r.user_id=? AND d.status='done' AND d.channel!='' GROUP BY d.channel`, userID)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var ch string
		var n int
		if err := rows.Scan(&ch, &n); err != nil {
			rows.Close()
			return nil, err
		}
		kept[ch] = n
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out := map[string]float64{}
	for ch := range dismissed {
		out[ch] = 1
	}
	for ch := range kept {
		out[ch] = 1
	}
	for ch := range out {
		out[ch] = (1 + keptBonus*float64(min(kept[ch], keptMax))) / (1 + dismissPenalty*float64(dismissed[ch]))
	}
	return out, nil
}

// applyChannelFactors scales the candidates' scores by their channel's factor and re-sorts (stable, so ties keep their order).
func applyChannelFactors(rs []ranked, f map[string]float64) []ranked {
	if len(f) == 0 {
		return rs
	}
	out := append([]ranked(nil), rs...)
	for i := range out {
		if x, ok := f[out[i].video.Channel]; ok {
			out[i].score *= x
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].score > out[j].score })
	return out
}

// diversify walks the ranked candidates best first and skips one whose channel already has maxPerChannel
// picks or whose seed song already has its share, so a single seed or a single re-upload channel cannot
// fill the list. A list that ends up thinner than minDiverse is topped up from the skipped ones in rank order.
func diversify(rs []ranked, limit int, liked map[string]float64) []ranked {
	reasons := map[int]bool{}
	for _, r := range rs[:min(len(rs), 3*limit)] {
		reasons[r.reason] = true
	}
	perSeed := maxPerSeed
	if n := len(reasons); n > 0 {
		perSeed = max(maxPerSeed, (limit+n-1)/n)
	}
	var out, skipped []ranked
	byChannel, bySeed := map[string]int{}, map[int]int{}
	for _, r := range rs {
		if len(out) >= limit {
			break
		}
		// A channel the user downloads from (factor above 1) is theirs: a fan's favorite artist may fill several rows.
		if (byChannel[r.video.Channel] >= maxPerChannel && liked[r.video.Channel] <= 1) || bySeed[r.reason] >= perSeed {
			skipped = append(skipped, r)
			continue
		}
		byChannel[r.video.Channel]++
		bySeed[r.reason]++
		out = append(out, r)
	}
	for _, r := range skipped {
		if len(out) >= min(limit, minDiverse) {
			break
		}
		out = append(out, r)
	}
	return out
}
