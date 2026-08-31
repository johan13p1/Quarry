//go:build !windows

package firewall

import (
	"context"
	"fmt"
)

// Status hat auf anderen Systemen dieselbe Form, damit der Rest des
// Programms nicht danach fragen muss, wo er läuft.
type Status struct {
	Present  bool
	Elevated bool
	Command  string
}

// Check meldet außerhalb von Windows „steht schon“ — macOS und Linux
// blocken eingehende Verbindungen nicht von sich aus. Zum Entwickeln und
// Ausprobieren ist Outpost damit sofort erreichbar.
func Check(ctx context.Context, port int) Status {
	return Status{Present: true, Elevated: true}
}

func Ensure(ctx context.Context, port int) (Status, error) {
	return Check(ctx, port), nil
}

func Remove(ctx context.Context) error {
	return fmt.Errorf("there is no firewall rule to remove on this system")
}
