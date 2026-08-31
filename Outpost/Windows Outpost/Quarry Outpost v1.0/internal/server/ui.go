package server

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"sort"
	"strings"

	"github.com/johan13p1/quarry-outpost/internal/firewall"
	"github.com/johan13p1/quarry-outpost/internal/ollama"
)

// uiRoutes sind die Wege der Bedienoberfläche. Sie hängen alle hinter
// loopbackOnly — von hier aus wird der Kopplungscode gezeigt und das Token
// neu gewürfelt, und beides geht niemanden im Netz etwas an.
func (s *Server) uiRoutes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /ui/state", s.uiState)
	mux.HandleFunc("POST /ui/refresh", s.uiRefresh)
	mux.HandleFunc("POST /ui/name", s.uiName)
	mux.HandleFunc("POST /ui/code", s.uiNewCode)
	mux.HandleFunc("POST /ui/token", s.uiNewToken)
	mux.HandleFunc("POST /ui/firewall", s.uiFirewall)
	mux.HandleFunc("GET /ui/pull", s.uiPull)
	mux.HandleFunc("POST /ui/delete", s.uiDelete)
	mux.HandleFunc("POST /ui/quit", s.uiQuit)
	return mux
}

func (s *Server) uiState(w http.ResponseWriter, r *http.Request) {
	up, version, models := s.snapshot()
	wall := firewall.Check(r.Context(), s.cfg.Port)

	writeJSON(w, http.StatusOK, map[string]any{
		"v":             protocolVersion,
		"id":            s.cfg.ID,
		"name":          s.cfg.Name,
		"port":          s.cfg.Port,
		"code":          s.cfg.Code,
		"configPath":    s.cfg.Path(),
		"ollama":        up,
		"ollamaVersion": version,
		"models":        models,
		"hardware":      s.hardware,
		"addresses":     localAddresses(s.cfg.Port),
		"firewall": map[string]any{
			"present":  wall.Present,
			"elevated": wall.Elevated,
			"command":  wall.Command,
		},
	})
}

func (s *Server) uiRefresh(w http.ResponseWriter, r *http.Request) {
	s.Refresh(r.Context())
	s.mdns.Update(s.advertisement())
	s.uiState(w, r)
}

func (s *Server) uiName(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "Malformed request."})
		return
	}
	if err := s.cfg.SetName(body.Name); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
		return
	}
	// Der Name steht im mDNS-Eintrag; ohne diesen Anstoß hieße der Rechner
	// in Quarry weiter, wie er vorhin hieß.
	s.mdns.Update(s.advertisement())
	s.uiState(w, r)
}

func (s *Server) uiNewCode(w http.ResponseWriter, r *http.Request) {
	if _, err := s.cfg.NewCode(); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
		return
	}
	s.uiState(w, r)
}

func (s *Server) uiNewToken(w http.ResponseWriter, r *http.Request) {
	if err := s.cfg.NewToken(); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
		return
	}
	s.uiState(w, r)
}

func (s *Server) uiFirewall(w http.ResponseWriter, r *http.Request) {
	status, err := firewall.Ensure(r.Context(), s.cfg.Port)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{
			"error":    err.Error(),
			"present":  status.Present,
			"elevated": status.Elevated,
			"command":  status.Command,
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"present":  status.Present,
		"elevated": status.Elevated,
		"command":  status.Command,
	})
}

// uiPull holt ein Modell und meldet den Fortschritt als Server-Sent Events.
// Ein Download dauert Minuten; ohne laufende Rückmeldung säße man vor einem
// Fenster, das nichts sagt.
func (s *Server) uiPull(w http.ResponseWriter, r *http.Request) {
	model := strings.TrimSpace(r.URL.Query().Get("model"))
	if model == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "No model named."})
		return
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		writeJSON(w, http.StatusInternalServerError,
			map[string]any{"error": "This connection cannot stream."})
		return
	}

	w.Header().Set("content-type", "text/event-stream")
	w.Header().Set("cache-control", "no-cache")
	w.Header().Set("connection", "keep-alive")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	send := func(event string, payload any) {
		data, err := json.Marshal(payload)
		if err != nil {
			return
		}
		fmt.Fprintf(w, "event: %s\ndata: %s\n\n", event, data)
		flusher.Flush()
	}

	err := s.ollama.Pull(r.Context(), model, func(step ollama.Progress) {
		send("progress", map[string]any{
			"status":    step.Status,
			"completed": step.Completed,
			"total":     step.Total,
		})
	})

	if err != nil {
		// Ein abgebrochener Download ist kein Fehler, den man anzeigt —
		// der Nutzer hat das Fenster zugemacht oder abgebrochen.
		if r.Context().Err() == nil {
			send("failed", map[string]any{"error": err.Error()})
		}
		return
	}

	s.Refresh(context.WithoutCancel(r.Context()))
	s.mdns.Update(s.advertisement())
	send("done", map[string]any{"model": model})
}

func (s *Server) uiDelete(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Model string `json:"model"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "Malformed request."})
		return
	}
	if err := s.ollama.Delete(r.Context(), body.Model); err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"error": err.Error()})
		return
	}
	s.Refresh(r.Context())
	s.mdns.Update(s.advertisement())
	s.uiState(w, r)
}

// uiQuit beendet Outpost.
func (s *Server) uiQuit(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"stopping": true})
	// Erst antworten, dann gehen: Sonst bekäme die Oberfläche einen
	// Verbindungsabbruch statt einer Bestätigung und meldete einen Fehler.
	go func() {
		if flusher, ok := w.(http.Flusher); ok {
			flusher.Flush()
		}
		close(s.quit)
	}()
}

// localAddresses sammelt die Adressen, unter denen dieser Rechner im
// Heimnetz zu erreichen ist.
//
// Sie stehen in der Oberfläche als Rückfallweg: Findet Quarry den Outpost
// nicht von selbst — manche Router lassen mDNS nicht durch —, tippt man
// eine davon von Hand ein.
func localAddresses(port int) []string {
	interfaces, err := net.Interfaces()
	if err != nil {
		return nil
	}

	var found []string
	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addresses, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, address := range addresses {
			ipNet, ok := address.(*net.IPNet)
			if !ok {
				continue
			}
			ip := ipNet.IP.To4()
			// Nur IPv4 aus den privaten Bereichen: Was hier stehen soll,
			// ist die Adresse im Heimnetz, nicht eine Fritzbox-IPv6, die
			// niemand abtippt, und keine öffentliche.
			if ip == nil || !ip.IsPrivate() {
				continue
			}
			found = append(found, fmt.Sprintf("http://%s:%d", ip, port))
		}
	}
	sort.Strings(found)
	return found
}
