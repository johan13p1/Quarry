//go:build windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

// openBrowser zeigt die Bedienoberfläche. Über rundll32 statt „cmd /c start“,
// damit kein Konsolenfenster aufblitzt.
func openBrowser(url string) {
	cmd := exec.Command("rundll32", "url.dll,FileProtocolHandler", url)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	_ = cmd.Start()
}

// logTarget schreibt das Protokoll neben die Einstellungen.
//
// Outpost wird mit -H windowsgui gebaut und hat deshalb keine Konsole: Es
// soll beim Doppelklick kein schwarzes Fenster aufgehen, das offen bleiben
// muss. Damit hat es aber auch keinen Ort für seine Ausgaben — also bekommt
// es eine Datei. Wer wissen will, wer sich verbunden hat, findet sie dort.
func logTarget() *os.File {
	dir, err := os.UserConfigDir()
	if err != nil {
		return nil
	}
	path := filepath.Join(dir, "QuarryOutpost", "outpost.log")
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil
	}
	// Anhängen, aber nicht endlos: Ist die Datei über ein Megabyte gewachsen,
	// fängt sie neu an. Ein Protokoll, das die Platte füllt, hilft niemandem.
	if info, err := os.Stat(path); err == nil && info.Size() > 1<<20 {
		_ = os.Remove(path)
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return nil
	}
	return file
}

// alert zeigt, was ohne Konsole sonst niemand sähe.
func alert(title, message string) {
	user32 := windows.NewLazySystemDLL("user32.dll")
	proc := user32.NewProc("MessageBoxW")
	const mbIconError = 0x00000010
	titleW, err := windows.UTF16PtrFromString(title)
	if err != nil {
		return
	}
	messageW, err := windows.UTF16PtrFromString(message)
	if err != nil {
		return
	}
	proc.Call(0, uintptr(unsafe.Pointer(messageW)), uintptr(unsafe.Pointer(titleW)), mbIconError)
}
