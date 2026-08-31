//go:build windows

// Package firewall legt die eine Regel, ohne die Windows den Outpost
// unsichtbar macht: eingehende Verbindungen sind vorgabemäßig geblockt.
package firewall

import (
	"context"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// ruleName steht so in der Windows-Firewall. Wer nachsehen will, findet ihn
// unter diesem Namen — und wer ihn loswerden will, löscht genau diesen.
const ruleName = "Quarry Outpost"

// Status sagt, wie die Lage ist.
type Status struct {
	// Present: die Regel steht bereits.
	Present bool
	// Elevated: dieser Prozess dürfte sie selbst anlegen.
	Elevated bool
	// Command ist der Befehl zum Selbstanlegen — für den Fall, dass die
	// Rechte fehlen. Dann steht er in der Oberfläche zum Kopieren.
	Command string
}

// Check sieht nach, ob die Regel schon steht.
func Check(ctx context.Context, port int) Status {
	status := Status{Elevated: isElevated(), Command: addCommand(port)}
	out, err := run(ctx, "netsh", "advfirewall", "firewall", "show", "rule",
		"name="+ruleName)
	if err != nil {
		return status
	}
	// netsh meldet „No rules match the specified criteria“ und beendet sich
	// dabei je nach Windows-Fassung mit 0 oder 1. Der Text ist verlässlicher
	// als der Rückgabewert — und der Port muss auch stimmen.
	status.Present = strings.Contains(out, ruleName) &&
		strings.Contains(out, strconv.Itoa(port))
	return status
}

// Ensure legt die Regel an, wenn sie fehlt.
//
// Sie erlaubt genau einen Port und genau TCP, und nur in privaten Netzen:
// Ein Outpost gehört ins Heimnetz, nicht ins Hotel-WLAN. Windows stuft
// Netzwerke selbst ein; wer sein Heimnetz als öffentlich markiert hat, muss
// das dort ändern — das ist die richtige Stelle dafür, nicht diese Regel.
func Ensure(ctx context.Context, port int) (Status, error) {
	status := Check(ctx, port)
	if status.Present {
		return status, nil
	}
	if !status.Elevated {
		return status, fmt.Errorf(
			"Windows only lets an administrator open a port. " +
				"Run the command as administrator, then press Refresh.")
	}

	// Eine alte Regel auf einem anderen Port darf nicht stehen bleiben,
	// sonst sammeln sich Löcher an, die niemand mehr zuordnet.
	_, _ = run(ctx, "netsh", "advfirewall", "firewall", "delete", "rule",
		"name="+ruleName)

	if _, err := run(ctx, "netsh", "advfirewall", "firewall", "add", "rule",
		"name="+ruleName,
		"dir=in", "action=allow", "protocol=TCP",
		"localport="+strconv.Itoa(port),
		"profile=private",
		"description=Lets Quarry on your Mac reach this machine's Ollama.",
	); err != nil {
		return status, fmt.Errorf("could not add the firewall rule: %w", err)
	}
	return Check(ctx, port), nil
}

// Remove nimmt die Regel wieder zurück.
func Remove(ctx context.Context) error {
	_, err := run(ctx, "netsh", "advfirewall", "firewall", "delete", "rule",
		"name="+ruleName)
	return err
}

func addCommand(port int) string {
	return fmt.Sprintf(
		`netsh advfirewall firewall add rule name="%s" dir=in action=allow `+
			`protocol=TCP localport=%d profile=private`, ruleName, port)
}

func run(ctx context.Context, name string, args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, name, args...)
	// Ohne das blitzt bei jedem Aufruf ein Konsolenfenster auf.
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.CombinedOutput()
	return string(out), err
}
