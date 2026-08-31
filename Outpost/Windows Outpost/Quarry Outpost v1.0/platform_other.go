//go:build !windows

package main

import (
	"os"
	"os/exec"
)

func openBrowser(url string) {
	// Nur fürs Ausprobieren auf dem Entwicklungsrechner — im Ernstfall
	// läuft Outpost auf Windows.
	_ = exec.Command("open", url).Start()
}

// logTarget ist außerhalb von Windows nichts: Dort läuft Outpost aus einem
// Terminal, und da gehört die Ausgabe hin.
func logTarget() *os.File { return nil }

// alert gibt es nur auf Windows. Anderswo steht der Fehler im Terminal.
func alert(title, message string) {}
