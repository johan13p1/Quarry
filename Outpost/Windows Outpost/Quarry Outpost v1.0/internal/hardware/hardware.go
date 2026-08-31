// Package hardware sammelt, was dieser Rechner an Modellen tragen kann.
//
// In dieser Fassung wird es nur angezeigt und mit angemeldet. Gemeint ist
// es als Vorarbeit: Sobald Quarry raten soll, welches Modell auf diesen PC
// passt, liegen die Zahlen bereits vor und niemand muss Outpost dafür neu
// installieren.
package hardware

import "runtime"

// Info ist die knappe Auskunft über den Rechner.
type Info struct {
	OS       string `json:"os"`
	Arch     string `json:"arch"`
	CPUs     int    `json:"cpus"`
	MemoryMB int    `json:"memoryMB"`
}

// Read liest, was ohne Zusatzrechte zu bekommen ist.
func Read() Info {
	return Info{
		OS:       runtime.GOOS,
		Arch:     runtime.GOARCH,
		CPUs:     runtime.NumCPU(),
		MemoryMB: totalMemoryMB(),
	}
}
