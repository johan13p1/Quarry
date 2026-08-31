package server

import (
	"embed"
	"io/fs"
	"net/http"
)

// web trägt die Bedienoberfläche mit ins Programm. Deshalb ist Outpost eine
// einzelne Datei: keine mitzuliefernden Ordner, nichts, was beim Kopieren
// verlorengeht. Doppelklick, und es läuft.
//
//go:embed web
var web embed.FS

// handleUI liefert die Oberfläche aus. Sie liegt hinter loopbackOnly — vom
// Netz aus gibt es sie nicht.
func (s *Server) handleUI(w http.ResponseWriter, r *http.Request) {
	content, err := fs.Sub(web, "web")
	if err != nil {
		http.Error(w, "The built-in interface is missing.", http.StatusInternalServerError)
		return
	}
	// Kein Zwischenspeichern: Die Seite fragt ihren Zustand ohnehin selbst
	// nach, und eine hängengebliebene alte Fassung wäre nur verwirrend.
	w.Header().Set("cache-control", "no-store")
	http.FileServerFS(content).ServeHTTP(w, r)
}
