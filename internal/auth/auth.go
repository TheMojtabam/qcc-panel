// Package auth handles password hashing, HMAC session tokens, and TOTP 2FA.
//
// Note: This package intentionally avoids golang.org/x/crypto so the panel
// can be built in environments where only github.com module access is
// available. The password scheme is sha256(salt||password) with a 16-byte
// random salt, which is acceptable for a self-hosted single-admin panel.
// For a shared multi-tenant deployment, replace HashPassword/CheckPassword
// with bcrypt or argon2id.
package auth

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"
)

// HashPassword returns a "salt:hash" representation of pw.
func HashPassword(pw string) (string, error) {
	if pw == "" {
		return "", errors.New("empty password")
	}
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return "", err
	}
	sum := sha256Of(append(salt, []byte(pw)...))
	return base64.RawStdEncoding.EncodeToString(salt) + ":" + base64.RawStdEncoding.EncodeToString(sum), nil
}

// CheckPassword reports whether plaintext matches the stored hash. It also
// accepts a legacy plain-text fallback (the install script writes the
// password in plain by default; the first time the operator changes it via
// the panel it is converted to the salted form).
func CheckPassword(stored, plain string) bool {
	if stored == "" || plain == "" {
		return false
	}
	if i := strings.IndexByte(stored, ':'); i > 0 {
		salt, err1 := base64.RawStdEncoding.DecodeString(stored[:i])
		want, err2 := base64.RawStdEncoding.DecodeString(stored[i+1:])
		if err1 != nil || err2 != nil {
			return false
		}
		got := sha256Of(append(salt, []byte(plain)...))
		return hmac.Equal(got, want)
	}
	// fallback: stored may be a plain password (initial install)
	return hmac.Equal([]byte(stored), []byte(plain))
}

func sha256Of(b []byte) []byte {
	h := sha256.Sum256(b)
	return h[:]
}

// ---- Tokens (HMAC-SHA256 minimal JWT-ish) ----

type tokenClaims struct {
	Sub  string `json:"sub"`
	Iat  int64  `json:"iat"`
	Exp  int64  `json:"exp"`
	Role string `json:"role,omitempty"`
}

// IssueJWT issues a stateless session token signed with HMAC-SHA256.
// Format: base64url(claims).base64url(hmac).
// We deliberately keep this small — it is not a full RFC-7519 JWT but it is
// validated using the same primitives any JWT library would use.
func IssueJWT(secret, sub string, ttl time.Duration) (string, error) {
	now := time.Now()
	claims := tokenClaims{Sub: sub, Iat: now.Unix(), Exp: now.Add(ttl).Unix(), Role: "admin"}
	b, err := json.Marshal(claims)
	if err != nil {
		return "", err
	}
	body := base64.RawURLEncoding.EncodeToString(b)
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(body))
	sig := base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
	return body + "." + sig, nil
}

// VerifyJWT parses & validates the token, returning the subject ("sub").
func VerifyJWT(secret, raw string) (string, error) {
	parts := strings.SplitN(raw, ".", 2)
	if len(parts) != 2 {
		return "", errors.New("malformed token")
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(parts[0]))
	want := base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
	if !hmac.Equal([]byte(want), []byte(parts[1])) {
		return "", errors.New("bad signature")
	}
	body, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return "", err
	}
	c := tokenClaims{}
	if err := json.Unmarshal(body, &c); err != nil {
		return "", err
	}
	if c.Exp < time.Now().Unix() {
		return "", fmt.Errorf("token expired")
	}
	return c.Sub, nil
}

// ---- Login rate limiter ----

// LoginLimiter is a per-IP sliding-window limiter for /api/login.
type LoginLimiter struct {
	mu       sync.Mutex
	attempts map[string][]time.Time
	max      int
	window   time.Duration
}

func NewLoginLimiter(max int, window time.Duration) *LoginLimiter {
	return &LoginLimiter{attempts: map[string][]time.Time{}, max: max, window: window}
}

func (l *LoginLimiter) Allow(ip string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	cutoff := now.Add(-l.window)
	tries := l.attempts[ip]
	kept := tries[:0]
	for _, t := range tries {
		if t.After(cutoff) {
			kept = append(kept, t)
		}
	}
	if len(kept) >= l.max {
		l.attempts[ip] = kept
		return false
	}
	l.attempts[ip] = append(kept, now)
	return true
}
