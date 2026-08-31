//go:build !windows

package hardware

import (
	"os/exec"
	"strconv"
	"strings"
)

// totalMemoryMB ist außerhalb von Windows nur fürs Ausprobieren da —
// Outpost läuft dort nicht im Ernstfall. Deshalb der einfache Weg über
// sysctl statt eines eigenen Systemaufrufs je Betriebssystem.
func totalMemoryMB() int {
	out, err := exec.Command("sysctl", "-n", "hw.memsize").Output()
	if err != nil {
		return 0
	}
	bytes, err := strconv.ParseInt(strings.TrimSpace(string(out)), 10, 64)
	if err != nil {
		return 0
	}
	return int(bytes / (1024 * 1024))
}
