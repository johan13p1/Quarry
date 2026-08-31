// Package config hält, was Outpost über einen Neustart hinweg wissen muss:
// wo es lauscht, womit es sich ausweist, und wie es heißt.
package config

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
)

// DefaultPort liegt neben Ollamas 11434 — nah genug, um erkennbar
// zusammenzugehören, und nicht auf einem Port, den sonst jemand belegt.
const DefaultPort = 11435

// OllamaURL ist fest: Outpost steht vor einem Ollama auf demselben Rechner.
// Ollama selbst bleibt dadurch auf Loopback und muss nie ins Netz.
const OllamaURL = "http://127.0.0.1:11434"

// pairingAlphabet lässt weg, was man beim Abtippen verwechselt: 0 und O,
// 1 und I und L. Wer den Code vom Bildschirm abliest, soll ihn treffen.
const pairingAlphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"

// Config ist der gesamte gespeicherte Zustand. Klein mit Absicht.
type Config struct {
	// ID bleibt über Neustarts und Adresswechsel gleich. Daran erkennt
	// Quarry denselben Rechner wieder, auch wenn der Router eine neue
	// Adresse vergeben hat.
	ID string `json:"id"`
	// Name steht in Quarrys Liste. Vorbelegt mit dem Rechnernamen.
	Name string `json:"name"`
	Port int    `json:"port"`
	// Token ist das lange Geheimnis, das Quarry nach dem Koppeln mitschickt.
	Token string `json:"token"`
	// Code ist das kurze, das ein Mensch abtippt. Es gibt genau einmal das
	// Token heraus und lässt sich jederzeit neu würfeln.
	Code string `json:"code"`

	path string
	mu   sync.Mutex
}

// Load liest die Ablage oder legt sie an. Beim ersten Start entstehen
// Kennung, Token und Code.
func Load() (*Config, error) {
	path, err := defaultPath()
	if err != nil {
		return nil, err
	}
	cfg := &Config{path: path}

	data, err := os.ReadFile(path)
	switch {
	case err == nil:
		if err := json.Unmarshal(data, cfg); err != nil {
			return nil, fmt.Errorf("config file is damaged: %w", err)
		}
	case os.IsNotExist(err):
		// Nichts da — der erste Start.
	default:
		return nil, err
	}

	dirty := false
	if cfg.ID == "" {
		cfg.ID, dirty = randomHex(16), true
	}
	if cfg.Token == "" {
		cfg.Token, dirty = randomHex(32), true
	}
	if cfg.Code == "" {
		cfg.Code, dirty = randomCode(6), true
	}
	if cfg.Port == 0 {
		cfg.Port, dirty = DefaultPort, true
	}
	if cfg.Name == "" {
		cfg.Name, dirty = defaultName(), true
	}
	cfg.path = path
	if dirty {
		if err := cfg.save(); err != nil {
			return nil, err
		}
	}
	return cfg, nil
}

// Path sagt, wo die Ablage liegt — die Oberfläche zeigt es an.
func (c *Config) Path() string { return c.path }

// NewCode würfelt den Kopplungscode neu. Das Token bleibt: schon gekoppelte
// Quarrys sollen nicht herausfliegen, nur weil ein Code abgelaufen ist.
func (c *Config) NewCode() (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.Code = randomCode(6)
	return c.Code, c.save()
}

// NewToken würfelt das Token neu — und wirft damit jedes gekoppelte Quarry
// heraus. Der Notausgang, wenn ein Token abhandengekommen ist.
func (c *Config) NewToken() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.Token = randomHex(32)
	c.Code = randomCode(6)
	return c.save()
}

// SetName benennt den Rechner in Quarrys Liste um.
func (c *Config) SetName(name string) error {
	name = strings.TrimSpace(name)
	if name == "" {
		name = defaultName()
	}
	if len([]rune(name)) > 40 {
		name = string([]rune(name)[:40])
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.Name = name
	return c.save()
}

func (c *Config) save() error {
	if err := os.MkdirAll(filepath.Dir(c.path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	// 0600: In der Datei steht das Token. Wer sie lesen darf, darf das
	// Modell benutzen — also niemand außer diesem Benutzerkonto.
	return os.WriteFile(c.path, append(data, '\n'), 0o600)
}

func defaultPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "QuarryOutpost", "outpost.json"), nil
}

func defaultName() string {
	host, err := os.Hostname()
	if err != nil || strings.TrimSpace(host) == "" {
		return "Windows PC"
	}
	// Windows hängt gern ".local" oder eine Domäne an; in einer Liste steht
	// nur der Rechnername gut.
	if cut, _, found := strings.Cut(host, "."); found {
		host = cut
	}
	if runtime.GOOS == "windows" {
		// NetBIOS-Namen stehen in Großbuchstaben da und schreien in einer
		// Liste. Erster Buchstabe groß reicht.
		host = strings.ToUpper(host[:1]) + strings.ToLower(host[1:])
	}
	return host
}

func randomHex(n int) string {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		// crypto/rand schlägt auf keinem der Zielsysteme fehl; wenn doch,
		// darf hier kein ratbarer Ersatz entstehen.
		panic("outpost: no source of randomness: " + err.Error())
	}
	return hex.EncodeToString(buf)
}

func randomCode(n int) string {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		panic("outpost: no source of randomness: " + err.Error())
	}
	out := make([]byte, n)
	for i, b := range buf {
		out[i] = pairingAlphabet[int(b)%len(pairingAlphabet)]
	}
	return string(out)
}
