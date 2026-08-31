//go:build windows

package hardware

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

// memoryStatusEx ist die Struktur, die GlobalMemoryStatusEx füllt. Das
// erste Feld muss vor dem Aufruf die Größe der Struktur tragen — daran
// erkennt Windows, welche Fassung der Aufrufer erwartet.
type memoryStatusEx struct {
	length               uint32
	memoryLoad           uint32
	totalPhys            uint64
	availPhys            uint64
	totalPageFile        uint64
	availPageFile        uint64
	totalVirtual         uint64
	availVirtual         uint64
	availExtendedVirtual uint64
}

func totalMemoryMB() int {
	kernel32 := windows.NewLazySystemDLL("kernel32.dll")
	proc := kernel32.NewProc("GlobalMemoryStatusEx")

	var status memoryStatusEx
	status.length = uint32(unsafe.Sizeof(status))
	ret, _, _ := proc.Call(uintptr(unsafe.Pointer(&status)))
	if ret == 0 {
		return 0
	}
	return int(status.totalPhys / (1024 * 1024))
}
