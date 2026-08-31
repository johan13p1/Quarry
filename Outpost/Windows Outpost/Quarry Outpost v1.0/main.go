// Quarry Outpost stellt das Ollama dieses Rechners für Quarry bereit —
// im eigenen WLAN, hinter einem Code, ohne dass jemand eine Adresse abtippt.
//
// Ollama selbst bleibt dabei unangetastet auf 127.0.0.1. Erreichbar ist nur
// dieser Außenposten, und der verlangt ein Token.
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"github.com/johan13p1/quarry-outpost/internal/config"
	"github.com/johan13p1/quarry-outpost/internal/server"
)

func main() {
	log.SetFlags(log.Ldate | log.Ltime)
	log.SetPrefix("outpost  ")
	// Ohne Konsole (Windows) geht die Ausgabe in eine Datei; mit Konsole
	// bleibt sie, wo sie ist.
	if file := logTarget(); file != nil {
		defer file.Close()
		log.SetOutput(file)
	}

	var (
		port    = flag.Int("port", 0, "port to listen on (default: from settings)")
		noOpen  = flag.Bool("no-open", false, "do not open the control panel in a browser")
		showAll = flag.Bool("print-token", false, "print the pairing token and exit")
	)
	flag.Parse()

	cfg, err := config.Load()
	if err != nil {
		fatal("Could not read the settings: %v", err)
	}
	if *port > 0 {
		cfg.Port = *port
	}
	if *showAll {
		fmt.Printf("name  %s\nid    %s\nport  %d\ncode  %s\ntoken %s\nfile  %s\n",
			cfg.Name, cfg.ID, cfg.Port, cfg.Code, cfg.Token, cfg.Path())
		return
	}

	outpost, err := server.New(cfg)
	if err != nil {
		fatal("Could not start: %v", err)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	panel := fmt.Sprintf("http://localhost:%d/", cfg.Port)
	outpost.OnReady = func() {
		log.Printf("%s is up — control panel at %s", cfg.Name, panel)
		log.Printf("pairing code: %s", cfg.Code)
		if !*noOpen {
			openBrowser(panel)
		}
	}

	if err := outpost.Run(ctx); err != nil {
		fatal("%v", err)
	}
	log.Print("stopped")
}

// fatal sagt, was schiefging — und zwar dort, wo es jemand sieht.
//
// Outpost läuft auf Windows ohne Konsole. Eine Zeile ins Protokoll wäre dort
// dasselbe wie Schweigen: Das Programm ginge wortlos wieder zu, und niemand
// wüsste, warum. Also zusätzlich ein Fenster.
func fatal(format string, args ...any) {
	message := fmt.Sprintf(format, args...)
	log.Print(message)
	alert("Quarry Outpost", message)
	os.Exit(1)
}
