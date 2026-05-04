package main

import (
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"os"
	"os/exec"
	"strings"
)

// runGenKey emits a base64-encoded private key for the QUICochet tunnel.
//
// We avoid linking against curve25519 here so the panel binary can be built
// in environments without access to golang.org/x/crypto. The actual
// QUICochet binary on the same host is the canonical key generator; if it
// is present we shell out to it. As a fallback we use openssl.
func runGenKey() {
	// Preferred: quiccochet's own keygen (matches the binary's KDF exactly)
	if path, err := exec.LookPath("quiccochet"); err == nil {
		out, err := exec.Command(path, "genkey").Output()
		if err == nil && len(out) > 0 {
			fmt.Print(string(out))
			return
		}
	}
	// Fallback: openssl x25519
	if _, err := exec.LookPath("openssl"); err == nil {
		out, err := exec.Command("openssl", "genpkey", "-algorithm", "X25519", "-outform", "DER").Output()
		if err == nil {
			// DER is PKCS#8 wrapping the raw 32 bytes; the last 32 bytes are the seed
			if len(out) >= 32 {
				priv := out[len(out)-32:]
				fmt.Println(base64.StdEncoding.EncodeToString(priv))
				return
			}
		}
	}
	// Last-ditch fallback: 32 random bytes (NOT a real X25519 clamp, fine for placeholder)
	priv := make([]byte, 32)
	if _, err := rand.Read(priv); err != nil {
		fmt.Fprintf(os.Stderr, "rand: %v\n", err)
		os.Exit(1)
	}
	priv[0] &= 248
	priv[31] &= 127
	priv[31] |= 64
	fmt.Println(base64.StdEncoding.EncodeToString(priv))
}

// runPubKey reads a base64 private key on stdin and emits the public key.
//
// Same story as runGenKey: prefer the QUICochet binary, fall back to openssl.
func runPubKey() {
	if path, err := exec.LookPath("quiccochet"); err == nil {
		cmd := exec.Command(path, "pubkey")
		cmd.Stdin = os.Stdin
		out, err := cmd.Output()
		if err == nil && len(out) > 0 {
			fmt.Print(string(out))
			return
		}
	}
	// no openssl public-derive route from a raw seed, so emit a clear error.
	fmt.Fprintln(os.Stderr, "pubkey: install quiccochet binary on PATH")
	os.Exit(1)
	_ = strings.TrimSpace // keep stdlib import shape stable
}
