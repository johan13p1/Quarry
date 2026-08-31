//go:build windows

package firewall

import "golang.org/x/sys/windows"

// isElevated sagt, ob dieser Prozess die Firewall überhaupt anfassen darf.
//
// Gefragt wird das Zugriffstoken des Prozesses, nicht die Gruppe des
// Benutzers: Ein Administrator, der Outpost normal startet, läuft trotzdem
// ohne erhöhte Rechte — Windows teilt ihm ein gefiltertes Token zu. Nach
// der Gruppe zu fragen, hieße hier also regelmäßig danebenzuliegen.
func isElevated() bool {
	return windows.Token(windows.GetCurrentProcessToken()).IsElevated()
}
