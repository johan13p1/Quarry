// Package discovery meldet Outpost im Heimnetz an.
//
// Ohne das müsste jemand die IP-Adresse des Windows-Rechners abtippen — und
// beim nächsten Neustart wieder, weil der Router sie neu vergibt. Mit mDNS
// findet Quarry den Rechner von selbst, unter einem Namen statt einer Zahl.
// Es ist derselbe Mechanismus, mit dem sich Drucker im Netz zeigen.
package discovery

import (
	"context"
	"fmt"
	"strconv"

	"github.com/brutella/dnssd"
)

// ServiceType ist der Name, unter dem Quarry sucht. Beide Seiten müssen
// exakt dieselbe Zeichenkette benutzen.
const ServiceType = "_quarry-outpost._tcp"

// Advertisement beschreibt, was im Netz sichtbar wird. Nichts Geheimes:
// Name, Kennung, Port und ob überhaupt ein Ollama dahintersteht. Das Token
// bleibt hier draußen — angemeldet ist nur, dass es diesen Rechner gibt.
type Advertisement struct {
	Name       string
	ID         string
	Port       int
	OllamaUp   bool
	ModelCount int
}

// Responder hält die Anmeldung am Leben.
type Responder struct {
	responder dnssd.Responder
	handle    dnssd.ServiceHandle
	cancel    context.CancelFunc
	done      chan struct{}
}

// Start meldet den Dienst an und hält ihn, bis Stop gerufen wird.
func Start(ad Advertisement) (*Responder, error) {
	responder, err := dnssd.NewResponder()
	if err != nil {
		return nil, fmt.Errorf("could not open the network responder: %w", err)
	}

	service, err := dnssd.NewService(dnssd.Config{
		Name: ad.Name,
		Type: ServiceType,
		Port: ad.Port,
		Text: text(ad),
	})
	if err != nil {
		return nil, fmt.Errorf("could not describe the service: %w", err)
	}

	handle, err := responder.Add(service)
	if err != nil {
		return nil, fmt.Errorf("could not announce the service: %w", err)
	}

	ctx, cancel := context.WithCancel(context.Background())
	r := &Responder{responder: responder, handle: handle, cancel: cancel, done: make(chan struct{})}
	go func() {
		defer close(r.done)
		// Respond läuft, bis der Kontext endet. Ein Fehler hier ist kein
		// Grund, das Programm zu beenden: Ohne Anmeldung muss die Adresse
		// von Hand eingetragen werden, alles Übrige arbeitet weiter.
		_ = responder.Respond(ctx)
	}()
	return r, nil
}

// Update schreibt geänderte Angaben in die Anmeldung — etwa, wenn ein
// Modell dazugekommen ist oder Ollama beendet wurde.
func (r *Responder) Update(ad Advertisement) {
	if r == nil || r.handle == nil {
		return
	}
	r.handle.UpdateText(text(ad), r.responder)
}

// Stop nimmt die Anmeldung zurück.
func (r *Responder) Stop() {
	if r == nil {
		return
	}
	r.cancel()
	<-r.done
}

func text(ad Advertisement) map[string]string {
	return map[string]string{
		// Protokollfassung. Quarry sieht daran, ob es diesen Outpost
		// überhaupt versteht, bevor es ihn anspricht.
		"v":      "1",
		"id":     ad.ID,
		"name":   ad.Name,
		"port":   strconv.Itoa(ad.Port),
		"ollama": boolText(ad.OllamaUp),
		"models": strconv.Itoa(ad.ModelCount),
	}
}

func boolText(value bool) string {
	if value {
		return "1"
	}
	return "0"
}
