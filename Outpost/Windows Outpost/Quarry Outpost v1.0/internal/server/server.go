// Package server ist Outpost selbst: ein Türsteher vor Ollama.
//
// Ollama kennt keine Anmeldung. Wer es ins Netz stellt, stellt es allen hin,
// die im selben WLAN sind. Outpost dreht das um: Ollama bleibt auf 127.0.0.1
// und wird nie erreichbar; erreichbar ist nur dieser Server, und der verlangt
// ein Token. Was durchkommt, wird unverändert weitergereicht — Outpost
// mischt sich in keine Unterhaltung ein.
//
// Auf demselben Port liegt die Bedienoberfläche, aber nur für Loopback: Wer
// am Windows-Rechner sitzt, sieht sie; wer im Netz danach fragt, bekommt sie
// nicht. Ein Port, eine Firewall-Regel, zwei sehr verschiedene Türen.
package server

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/johan13p1/quarry-outpost/internal/config"
	"github.com/johan13p1/quarry-outpost/internal/discovery"
	"github.com/johan13p1/quarry-outpost/internal/hardware"
	"github.com/johan13p1/quarry-outpost/internal/ollama"
)

// protocolVersion steht in jeder Antwort und im mDNS-Eintrag. Quarry sieht
// daran, ob es diesen Outpost versteht, bevor es ihn anspricht.
const protocolVersion = 1

// Server bündelt alles, was zur Laufzeit zusammengehört.
type Server struct {
	cfg      *config.Config
	ollama   *ollama.Client
	proxy    *httputil.ReverseProxy
	mdns     *discovery.Responder
	hardware hardware.Info

	// OnReady wird gerufen, sobald der Port wirklich gebunden ist — und
	// nicht vorher. Wer die Adresse vor dem Binden meldet, behauptet einen
	// Erfolg, den es noch nicht gibt, und schiebt bei belegtem Port den
	// Fehlschlag hinterher.
	OnReady func()

	// quit trägt den Wunsch aus der Oberfläche heraus, dass Schluss sein
	// soll. Auf Windows läuft Outpost ohne Konsole und ohne Symbol in der
	// Leiste — ohne diesen Weg bliebe nur der Task-Manager.
	quit chan struct{}

	mu       sync.RWMutex
	models   []ollama.Model
	ollamaUp bool
	version  string
	lastLook time.Time
	lastErr  string

	pairing pairingGuard
}

// New baut den Server. Angemeldet wird noch nichts — das macht Run.
func New(cfg *config.Config) (*Server, error) {
	target, err := url.Parse(config.OllamaURL)
	if err != nil {
		return nil, err
	}

	proxy := httputil.NewSingleHostReverseProxy(target)
	// -1 heißt: jeden Happen sofort durchreichen. Ohne das puffert Go die
	// Antwort, und ein Modell, das Wort für Wort schreibt, käme in Quarry
	// als ein einziger Block an — der ganze Sinn des Streamens wäre weg.
	proxy.FlushInterval = -1
	proxy.ErrorHandler = func(w http.ResponseWriter, r *http.Request, err error) {
		writeJSON(w, http.StatusBadGateway, map[string]any{
			"error": "Ollama is not answering on this machine.",
			"hint":  "Start Ollama, then try again.",
		})
	}

	s := &Server{
		cfg:      cfg,
		ollama:   ollama.New(config.OllamaURL),
		proxy:    proxy,
		hardware: hardware.Read(),
		quit:     make(chan struct{}),
	}
	return s, nil
}

// Run hängt sich ans Netz, meldet sich an und bleibt, bis der Kontext endet.
func (s *Server) Run(ctx context.Context) error {
	s.Refresh(ctx)

	address := fmt.Sprintf("0.0.0.0:%d", s.cfg.Port)
	listener, err := net.Listen("tcp", address)
	if err != nil {
		return fmt.Errorf("could not listen on port %d: %w", s.cfg.Port, err)
	}

	if s.OnReady != nil {
		s.OnReady()
	}

	mdns, err := discovery.Start(s.advertisement())
	if err != nil {
		// Ohne Anmeldung ist Outpost erreichbar, nur nicht auffindbar —
		// die Adresse muss dann von Hand eingetragen werden. Kein Grund,
		// deshalb gar nicht erst zu starten.
		log.Printf("outpost: not announcing on the network: %v", err)
	}
	s.mdns = mdns

	server := &http.Server{
		Handler: s.routes(),
		// Ein Zug kann lange laufen; ein Lesetimeout auf dem Körper würde
		// mitten in eine Antwort schneiden. Die Kopfzeilen bekommen
		// trotzdem eine Frist, damit eine offene Leitung ohne Anfrage
		// nicht hängenbleibt.
		ReadHeaderTimeout: 15 * time.Second,
	}

	go s.watch(ctx)

	done := make(chan error, 1)
	go func() { done <- server.Serve(listener) }()

	select {
	case <-s.quit:
		s.mdns.Stop()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
		return nil
	case <-ctx.Done():
		s.mdns.Stop()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
		return nil
	case err := <-done:
		s.mdns.Stop()
		if err == http.ErrServerClosed {
			return nil
		}
		return err
	}
}

// watch sieht regelmäßig nach, ob Ollama noch läuft und was dazugekommen
// ist — damit der mDNS-Eintrag nicht behauptet, es lägen vier Modelle da,
// während Ollama längst beendet ist.
func (s *Server) watch(ctx context.Context) {
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			s.Refresh(ctx)
			s.mdns.Update(s.advertisement())
		}
	}
}

// Refresh fragt Ollama nach Fassung, Modellen und Geladenem.
func (s *Server) Refresh(ctx context.Context) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()

	version, err := s.ollama.Version(ctx)
	if err != nil {
		s.mu.Lock()
		s.ollamaUp, s.models, s.version = false, nil, ""
		s.lastErr, s.lastLook = "", time.Now()
		s.mu.Unlock()
		return
	}

	models, err := s.ollama.List(ctx)
	if err != nil {
		s.mu.Lock()
		s.ollamaUp, s.version = true, version
		s.models, s.lastErr, s.lastLook = nil, err.Error(), time.Now()
		s.mu.Unlock()
		return
	}

	loaded := s.ollama.Running(ctx)
	// Kontext und Fähigkeiten kosten je Modell eine eigene Anfrage. Die
	// laufen nebeneinander, sonst summiert sich das bei vielen Modellen
	// zu einer spürbaren Wartezeit.
	var wg sync.WaitGroup
	for i := range models {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			tokens, capabilities, err := s.ollama.Describe(ctx, models[i].Name)
			if err != nil {
				return
			}
			models[i].ContextTokens = tokens
			models[i].Capabilities = capabilities
		}(i)
	}
	wg.Wait()

	for i := range models {
		models[i].Loaded = loaded[models[i].Name]
	}

	s.mu.Lock()
	s.ollamaUp, s.version, s.models = true, version, models
	s.lastErr, s.lastLook = "", time.Now()
	s.mu.Unlock()
}

func (s *Server) snapshot() (up bool, version string, models []ollama.Model) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]ollama.Model, len(s.models))
	copy(out, s.models)
	return s.ollamaUp, s.version, out
}

func (s *Server) advertisement() discovery.Advertisement {
	up, _, models := s.snapshot()
	return discovery.Advertisement{
		Name:       s.cfg.Name,
		ID:         s.cfg.ID,
		Port:       s.cfg.Port,
		OllamaUp:   up,
		ModelCount: len(models),
	}
}

// MARK: - Wege

func (s *Server) routes() http.Handler {
	mux := http.NewServeMux()

	// Offen im Netz: nur die Vorstellung. Sie verrät, dass es diesen
	// Rechner gibt und wie er heißt — das steht ohnehin schon im
	// mDNS-Eintrag —, aber kein Modell und keine Unterhaltung.
	mux.HandleFunc("GET /outpost/hello", s.handleHello)
	mux.HandleFunc("POST /outpost/pair", s.handlePair)

	// Nur mit Token: alles, was Ollama betrifft.
	mux.Handle("/v1/", s.authed(http.HandlerFunc(s.handleProxy)))
	mux.Handle("/api/", s.authed(http.HandlerFunc(s.handleProxy)))
	mux.Handle("GET /outpost/models", s.authed(http.HandlerFunc(s.handleModels)))

	// Nur von diesem Rechner: die Bedienoberfläche.
	mux.Handle("/", s.loopbackOnly(http.HandlerFunc(s.handleUI)))
	mux.Handle("/ui/", s.loopbackOnly(s.uiRoutes()))

	return logRequests(mux)
}

func (s *Server) handleHello(w http.ResponseWriter, r *http.Request) {
	up, version, models := s.snapshot()
	writeJSON(w, http.StatusOK, map[string]any{
		"v":             protocolVersion,
		"id":            s.cfg.ID,
		"name":          s.cfg.Name,
		"ollama":        up,
		"ollamaVersion": version,
		"models":        len(models),
		"hardware":      s.hardware,
	})
}

// handlePair tauscht den kurzen Code gegen das lange Token.
func (s *Server) handlePair(w http.ResponseWriter, r *http.Request) {
	if wait, locked := s.pairing.locked(); locked {
		w.Header().Set("Retry-After", fmt.Sprintf("%d", int(wait.Seconds())))
		writeJSON(w, http.StatusTooManyRequests, map[string]any{
			"error": fmt.Sprintf(
				"Too many wrong codes. Try again in %d seconds.", int(wait.Seconds())),
		})
		return
	}

	var body struct {
		Code string `json:"code"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "Malformed request."})
		return
	}

	// Groß- und Kleinschreibung egal: Der Code steht in Versalien auf dem
	// Bildschirm, aber niemand soll daran scheitern, ihn klein zu tippen.
	given := strings.ToUpper(strings.TrimSpace(body.Code))
	given = strings.ReplaceAll(given, "-", "")
	// Zeitgleicher Vergleich: Ein Vergleich, der beim ersten falschen
	// Zeichen abbricht, verrät über die Dauer, wie viel schon stimmte.
	if subtle.ConstantTimeCompare([]byte(given), []byte(s.cfg.Code)) != 1 {
		s.pairing.fail()
		writeJSON(w, http.StatusForbidden, map[string]any{
			"error": "That code does not match the one on this machine.",
		})
		return
	}

	s.pairing.succeed()
	writeJSON(w, http.StatusOK, map[string]any{
		"v":     protocolVersion,
		"id":    s.cfg.ID,
		"name":  s.cfg.Name,
		"token": s.cfg.Token,
	})
}

// handleModels ist die Liste, die Quarry nach dem Koppeln zeigt — dieselbe
// wie in der Oberfläche, nur mit Token statt Loopback.
func (s *Server) handleModels(w http.ResponseWriter, r *http.Request) {
	up, version, models := s.snapshot()
	writeJSON(w, http.StatusOK, map[string]any{
		"v":             protocolVersion,
		"id":            s.cfg.ID,
		"name":          s.cfg.Name,
		"ollama":        up,
		"ollamaVersion": version,
		"models":        models,
		"hardware":      s.hardware,
	})
}

// handleProxy reicht durch. Unverändert, bis auf eine Kopfzeile.
func (s *Server) handleProxy(w http.ResponseWriter, r *http.Request) {
	// Unser Token hat hinter dieser Tür nichts mehr zu suchen: Ollama will
	// keins, und ein Geheimnis weiterzureichen, das der Empfänger nicht
	// braucht, ist immer ein Fehler zu viel.
	r.Header.Del("Authorization")
	s.proxy.ServeHTTP(w, r)
}

// MARK: - Türen

// authed lässt nur durch, wer das Token mitbringt.
func (s *Server) authed(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		given, ok := bearer(r)
		if !ok || subtle.ConstantTimeCompare([]byte(given), []byte(s.cfg.Token)) != 1 {
			w.Header().Set("WWW-Authenticate", `Bearer realm="Quarry Outpost"`)
			writeJSON(w, http.StatusUnauthorized, map[string]any{
				"error": "This outpost needs the token from pairing.",
			})
			return
		}
		next.ServeHTTP(w, r)
	})
}

// loopbackOnly hält die Bedienoberfläche auf diesem Rechner. Sie zeigt den
// Kopplungscode — im Netz hätte er dann keinen Wert mehr.
func (s *Server) loopbackOnly(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, _, err := net.SplitHostPort(r.RemoteAddr)
		if err != nil {
			host = r.RemoteAddr
		}
		if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() {
			// Nicht 403: Wer von außen fragt, soll gar nicht erst erfahren,
			// dass es hier eine Oberfläche gibt.
			http.NotFound(w, r)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func bearer(r *http.Request) (string, bool) {
	header := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if len(header) <= len(prefix) || !strings.EqualFold(header[:len(prefix)], prefix) {
		return "", false
	}
	return strings.TrimSpace(header[len(prefix):]), true
}

// MARK: - Bremse fürs Koppeln

// pairingGuard macht das Erraten eines sechsstelligen Codes aussichtslos.
type pairingGuard struct {
	mu       sync.Mutex
	failures int
	until    time.Time
}

const (
	pairingAttempts = 5
	pairingLockout  = 2 * time.Minute
)

func (g *pairingGuard) locked() (time.Duration, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if wait := time.Until(g.until); wait > 0 {
		return wait.Round(time.Second), true
	}
	return 0, false
}

func (g *pairingGuard) fail() {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.failures++
	if g.failures >= pairingAttempts {
		g.failures = 0
		g.until = time.Now().Add(pairingLockout)
	}
}

func (g *pairingGuard) succeed() {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.failures, g.until = 0, time.Time{}
}

// MARK: - Kleinkram

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("content-type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

// logRequests schreibt eine Zeile je Anfrage aus dem Netz. Was von diesem
// Rechner kommt, bleibt draußen — das ist die eigene Oberfläche, und die
// fragt im Sekundentakt.
func logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() {
			log.Printf("%s %s %s", host, r.Method, r.URL.Path)
		}
		next.ServeHTTP(w, r)
	})
}
