// Package ollama spricht mit dem Ollama auf diesem Rechner.
//
// Nur das, was die Oberfläche braucht: läuft es, was liegt auf der Platte,
// wie viel Kontext hält ein Modell, und das Herunterladen mit Fortschritt.
// Alles Weitere reicht der Proxy unverändert durch — Outpost hat keinen
// Grund, sich in eine Unterhaltung einzumischen.
package ollama

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Client zeigt auf ein Ollama. In der Regel das auf 127.0.0.1.
type Client struct {
	BaseURL string
	HTTP    *http.Client
}

// New baut einen Client mit knappen Fristen: Ein Dienst auf demselben
// Rechner antwortet sofort oder gar nicht.
func New(baseURL string) *Client {
	return &Client{
		BaseURL: strings.TrimRight(baseURL, "/"),
		HTTP:    &http.Client{Timeout: 10 * time.Second},
	}
}

// Model ist ein Modell, das hier bereits liegt.
type Model struct {
	Name          string    `json:"name"`
	SizeBytes     int64     `json:"size"`
	ParameterSize string    `json:"parameterSize,omitempty"`
	Quantization  string    `json:"quantization,omitempty"`
	ModifiedAt    time.Time `json:"modifiedAt,omitzero"`
	// ContextTokens und Capabilities kommen aus /api/show und damit aus
	// einer zweiten Anfrage je Modell. Null heißt ungefragt.
	ContextTokens int      `json:"contextTokens,omitempty"`
	Capabilities  []string `json:"capabilities,omitempty"`
	Loaded        bool     `json:"loaded"`
}

// SupportsTools sagt, ob der Agent-Modus mit diesem Modell etwas anfangen
// kann. Ohne Werkzeuge bleibt es ein Gesprächspartner.
func (m Model) SupportsTools() bool {
	for _, c := range m.Capabilities {
		if c == "tools" {
			return true
		}
	}
	return false
}

// Version fragt, ob überhaupt jemand lauscht.
func (c *Client) Version(ctx context.Context) (string, error) {
	var out struct {
		Version string `json:"version"`
	}
	if err := c.getJSON(ctx, "/api/version", &out); err != nil {
		return "", err
	}
	return out.Version, nil
}

// List liefert, was auf der Platte liegt — zuletzt geholt zuerst.
func (c *Client) List(ctx context.Context) ([]Model, error) {
	var out struct {
		Models []struct {
			Name       string    `json:"name"`
			Model      string    `json:"model"`
			Size       int64     `json:"size"`
			ModifiedAt time.Time `json:"modified_at"`
			Details    struct {
				ParameterSize string `json:"parameter_size"`
				Quantization  string `json:"quantization_level"`
			} `json:"details"`
		} `json:"models"`
	}
	if err := c.getJSON(ctx, "/api/tags", &out); err != nil {
		return nil, err
	}

	models := make([]Model, 0, len(out.Models))
	for _, raw := range out.Models {
		name := raw.Name
		if name == "" {
			name = raw.Model
		}
		if name == "" {
			continue
		}
		models = append(models, Model{
			Name:          name,
			SizeBytes:     raw.Size,
			ParameterSize: raw.Details.ParameterSize,
			Quantization:  raw.Details.Quantization,
			ModifiedAt:    raw.ModifiedAt,
		})
	}
	sort.SliceStable(models, func(i, j int) bool {
		if !models[i].ModifiedAt.Equal(models[j].ModifiedAt) {
			return models[i].ModifiedAt.After(models[j].ModifiedAt)
		}
		return models[i].Name < models[j].Name
	})
	return models, nil
}

// Running nennt, was gerade im Speicher liegt und sofort antwortet.
// Nebensache: Fehlt der Endpunkt, bleibt die Menge eben leer.
func (c *Client) Running(ctx context.Context) map[string]bool {
	var out struct {
		Models []struct {
			Name  string `json:"name"`
			Model string `json:"model"`
		} `json:"models"`
	}
	if err := c.getJSON(ctx, "/api/ps", &out); err != nil {
		return nil
	}
	loaded := make(map[string]bool, len(out.Models))
	for _, raw := range out.Models {
		if raw.Name != "" {
			loaded[raw.Name] = true
		}
		if raw.Model != "" {
			loaded[raw.Model] = true
		}
	}
	return loaded
}

// Describe holt Kontextfenster und Fähigkeiten eines Modells.
func (c *Client) Describe(ctx context.Context, name string) (int, []string, error) {
	body, _ := json.Marshal(map[string]string{"model": name})
	req, err := http.NewRequestWithContext(
		ctx, http.MethodPost, c.BaseURL+"/api/show", bytes.NewReader(body))
	if err != nil {
		return 0, nil, err
	}
	req.Header.Set("content-type", "application/json")

	resp, err := c.HTTP.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return 0, nil, fmt.Errorf("ollama answered %s for %s", resp.Status, name)
	}

	var out struct {
		Parameters   string         `json:"parameters"`
		Capabilities []string       `json:"capabilities"`
		ModelInfo    map[string]any `json:"model_info"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return 0, nil, err
	}
	return contextTokens(out.Parameters, out.ModelInfo), out.Capabilities, nil
}

// contextTokens entscheidet zwischen zwei Zahlen, und die Reihenfolge ist
// keine Willkür: Nagelt das Modelfile ein num_ctx fest, lädt Ollama genau
// damit und schneidet alles darüber weg. Fehlt es, gilt, was die Gewichte
// hergeben. Das Feld heißt je Familie anders (qwen3.context_length,
// llama.context_length) — gemeinsam ist die Endung.
func contextTokens(parameters string, info map[string]any) int {
	if n := numCtx(parameters); n > 0 {
		return n
	}
	// Ein Modell mit eingebautem Sehteil führt ein zweites, tieferes Feld
	// (…vision.context_length). Gemeint ist immer das flachste.
	best, bestKey := 0, ""
	for key, value := range info {
		if !strings.HasSuffix(key, ".context_length") {
			continue
		}
		n, ok := asInt(value)
		if !ok {
			continue
		}
		if bestKey == "" || len(key) < len(bestKey) {
			best, bestKey = n, key
		}
	}
	return best
}

// numCtx liest den Textblock, den auch `ollama show` ausgibt: je Zeile ein
// Name, Leerraum, ein Wert.
func numCtx(parameters string) int {
	for _, line := range strings.Split(parameters, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 || fields[0] != "num_ctx" {
			continue
		}
		if n, err := strconv.Atoi(fields[1]); err == nil {
			return n
		}
	}
	return 0
}

func asInt(value any) (int, bool) {
	switch v := value.(type) {
	case float64:
		return int(v), true
	case int:
		return v, true
	case json.Number:
		n, err := v.Int64()
		return int(n), err == nil
	}
	return 0, false
}

// Progress ist eine Zwischenmeldung beim Herunterladen.
type Progress struct {
	Status    string `json:"status"`
	Completed int64  `json:"completed,omitempty"`
	Total     int64  `json:"total,omitempty"`
	Err       string `json:"error,omitempty"`
}

// Pull holt ein Modell und meldet den Fortschritt, solange es läuft.
//
// Ollama streamt dabei eine Zeile JSON je Schritt. Der Aufrufer bekommt sie
// weitergereicht — bricht er ab, bricht auch der Download ab.
func (c *Client) Pull(ctx context.Context, name string, onProgress func(Progress)) error {
	body, _ := json.Marshal(map[string]any{"model": name, "stream": true})
	req, err := http.NewRequestWithContext(
		ctx, http.MethodPost, c.BaseURL+"/api/pull", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("content-type", "application/json")

	// Kein Timeout auf dem Client: ein Download dauert, so lange er dauert.
	// Die Frist ist der Kontext des Aufrufers.
	resp, err := (&http.Client{}).Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("ollama refused the download: %s", strings.TrimSpace(string(msg)))
	}

	scanner := bufio.NewScanner(resp.Body)
	// Eine Fortschrittszeile ist kurz; die Vorgabe von 64 KB reicht dreifach.
	scanner.Buffer(make([]byte, 0, 8192), 256*1024)
	for scanner.Scan() {
		line := bytes.TrimSpace(scanner.Bytes())
		if len(line) == 0 {
			continue
		}
		var step Progress
		if err := json.Unmarshal(line, &step); err != nil {
			continue
		}
		if step.Err != "" {
			return fmt.Errorf("%s", step.Err)
		}
		onProgress(step)
	}
	return scanner.Err()
}

// Delete nimmt ein Modell von der Platte.
func (c *Client) Delete(ctx context.Context, name string) error {
	body, _ := json.Marshal(map[string]string{"model": name})
	req, err := http.NewRequestWithContext(
		ctx, http.MethodDelete, c.BaseURL+"/api/delete", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("content-type", "application/json")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("ollama refused to remove it: %s", strings.TrimSpace(string(msg)))
	}
	return nil
}

func (c *Client) getJSON(ctx context.Context, path string, into any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.BaseURL+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("accept", "application/json")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("ollama answered %s", resp.Status)
	}
	return json.NewDecoder(resp.Body).Decode(into)
}
