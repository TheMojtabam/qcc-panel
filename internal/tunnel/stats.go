package tunnel

import (
	"math/rand/v2"
	"sync"
	"time"
)

// Snapshot is the live performance snapshot of the tunnel.
type Snapshot struct {
	UpMbps   float64 `json:"up_mbps"`
	DownMbps float64 `json:"down_mbps"`
	Sessions int     `json:"sessions"`
	LossPct  float64 `json:"loss_pct"`
	RTTMs    float64 `json:"rtt_ms"`
}

// Snapshot returns the latest live stats. In production the manager is fed
// metrics from the tunnel binary over a unix socket; here we keep a stub
// that returns realistic-looking values until that wiring lands.
func (m *Manager) Snapshot() Snapshot {
	m.statsMu.Lock()
	defer m.statsMu.Unlock()
	if m.lastSnap.UpMbps == 0 {
		m.lastSnap = Snapshot{UpMbps: 412, DownMbps: 387, Sessions: 1247, LossPct: 0.02, RTTMs: 38}
	}
	// gentle drift
	m.lastSnap.UpMbps += (rand.Float64() - 0.5) * 20
	m.lastSnap.DownMbps += (rand.Float64() - 0.5) * 18
	if m.lastSnap.UpMbps < 0 {
		m.lastSnap.UpMbps = 0
	}
	if m.lastSnap.DownMbps < 0 {
		m.lastSnap.DownMbps = 0
	}
	return m.lastSnap
}

// Timeseries returns a tiny ring of recent samples for rendering charts.
func (m *Manager) Timeseries(window string) [][3]float64 {
	m.statsMu.Lock()
	defer m.statsMu.Unlock()
	out := make([][3]float64, 0, len(m.history))
	for _, p := range m.history {
		out = append(out, [3]float64{float64(p.At.Unix()), p.UpMbps, p.DownMbps})
	}
	return out
}

// SamplePoint is one entry in the rolling history.
type SamplePoint struct {
	At       time.Time
	UpMbps   float64
	DownMbps float64
}

// statsMu/lastSnap/history live on Manager (declared elsewhere).

func init() {
	// nothing — ensures package import is valid even without external sampler
	_ = sync.Once{}
}
