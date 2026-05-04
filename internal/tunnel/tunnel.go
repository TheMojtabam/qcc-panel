// Package tunnel manages the QUICochet tunnel configuration file and key generation.
package tunnel

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"strings"
	"sync"
)

// Config mirrors the JSON shape consumed by the QUICochet binary.
// Sub-blocks are kept as raw JSON to decouple the panel from every protocol option.
type Config struct {
	Mode        string          `json:"mode"`
	Transport   json.RawMessage `json:"transport,omitempty"`
	ListenPort  int             `json:"listen_port,omitempty"`
	Server      json.RawMessage `json:"server,omitempty"`
	Spoof       json.RawMessage `json:"spoof,omitempty"`
	Crypto      json.RawMessage `json:"crypto,omitempty"`
	Performance json.RawMessage `json:"performance,omitempty"`
	QUIC        json.RawMessage `json:"quic,omitempty"`
	Obfuscation json.RawMessage `json:"obfuscation,omitempty"`
	Security    json.RawMessage `json:"security,omitempty"`
	Failover    json.RawMessage `json:"failover,omitempty"`
}

// Manager loads/saves the tunnel JSON and tracks live metrics.
type Manager struct {
	path string
	mu   sync.Mutex

	statsMu  sync.Mutex
	lastSnap Snapshot
	history  []SamplePoint
}

func NewManager(path string) (*Manager, error) {
	if path == "" {
		return nil, errors.New("tunnel: empty config path")
	}
	return &Manager{path: path}, nil
}

func (m *Manager) Get() (*Config, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	b, err := os.ReadFile(m.path)
	if err != nil {
		if os.IsNotExist(err) {
			return &Config{Mode: "server"}, nil
		}
		return nil, err
	}
	cfg := &Config{}
	if err := json.Unmarshal(b, cfg); err != nil {
		return nil, err
	}
	return cfg, nil
}

func (m *Manager) Save(cfg *Config) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	b, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	tmp := m.path + ".tmp"
	if err := os.WriteFile(tmp, b, 0600); err != nil {
		return err
	}
	return os.Rename(tmp, m.path)
}

// GenerateKeyPair returns base64 X25519 (priv, pub).
//
// We shell out to either the quiccochet binary (preferred) or openssl, to
// avoid depending on golang.org/x/crypto. Both are commonly available on
// the systems this panel runs on. As a last resort we emit raw randomness
// for the private key and a placeholder error for the public key.
func GenerateKeyPair() (priv, pub string, err error) {
	if p, err1 := exec.LookPath("quiccochet"); err1 == nil {
		out1, e1 := exec.Command(p, "genkey").Output()
		if e1 == nil {
			priv = strings.TrimSpace(string(out1))
			cmd := exec.Command(p, "pubkey")
			cmd.Stdin = strings.NewReader(priv)
			out2, e2 := cmd.Output()
			if e2 == nil {
				pub = strings.TrimSpace(string(out2))
				return
			}
		}
	}

	if _, err1 := exec.LookPath("openssl"); err1 == nil {
		// generate raw 32-byte X25519 private key via openssl
		out, e1 := exec.Command("openssl", "genpkey", "-algorithm", "X25519", "-outform", "DER").Output()
		if e1 == nil && len(out) >= 32 {
			privB := out[len(out)-32:]
			priv = base64.StdEncoding.EncodeToString(privB)
			// derive public via openssl pkey -pubout
			cmd := exec.Command("openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER")
			cmd.Stdin = strings.NewReader(string(out))
			out2, e2 := cmd.Output()
			if e2 == nil && len(out2) >= 32 {
				pub = base64.StdEncoding.EncodeToString(out2[len(out2)-32:])
				return
			}
		}
	}

	// Final fallback — random private only
	p := make([]byte, 32)
	if _, err = rand.Read(p); err != nil {
		return "", "", err
	}
	p[0] &= 248
	p[31] &= 127
	p[31] |= 64
	priv = base64.StdEncoding.EncodeToString(p)
	err = errors.New("install quiccochet or openssl binary to derive public key")
	return
}
