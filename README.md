# Quarry

Quarry ist ein nativer KI-Arbeitsbereich für macOS. Die App verbindet unterschiedliche Modellanbieter, lokale Modelle und MCP-Server in einer Oberfläche und kann im Agent-Modus Werkzeuge ausführen oder Teilaufgaben an weitere Modelle delegieren.

## Einblicke

Zum Vergrößern auf ein Bild klicken.

| Arbeitsbereich | Chat und Dateiänderungen | OpenClaw-Anbindung |
| --- | --- | --- |
| [![Quarry-Arbeitsbereich mit Projekten und Chat-Eingabe](docs/screenshots/workspace.png)](docs/screenshots/workspace.png) | [![Abgeschlossene Aufgabe mit kompakter Dateiübersicht](docs/screenshots/chat-and-changes.png)](docs/screenshots/chat-and-changes.png) | [![OpenClaw-Einstellungen mit verbundenem Gateway](docs/screenshots/openclaw.png)](docs/screenshots/openclaw.png) |

## Funktionen

- Anthropic- und OpenAI-kompatible APIs, einschließlich lokaler Endpunkte
- Modellkatalog direkt beim jeweiligen Anbieter abrufen
- Streaming-Chats mit Bildern, PDFs, Text- und Codedateien
- Agent-Schleife mit Datei-, Terminal- und Webwerkzeugen
- Berechtigungsstufen: nur lesen, bei Änderungen fragen oder freigeben
- parallele Delegation an weitere Modelle
- MCP-Server und Werkzeuge anbinden
- OpenClaw-Gateway und ClawHub-Skills integrieren
- Diktat, Sprachausgabe, Kontextanzeige und lokale Nutzungsstatistik
- Projekte und Unterhaltungen lokal verwalten

## Technik

- Swift und SwiftUI für macOS
- URLSession und Server-Sent Events für Modell-Streaming
- macOS Keychain für API-Schlüssel
- eigene Tool- und Permission-Schicht
- JSON-RPC für MCP sowie WebSocket-Anbindung für OpenClaw

API-Schlüssel werden nicht in Projektdateien gespeichert, sondern im Schlüsselbund des Macs.

## Lokal bauen

Voraussetzungen: Xcode 26 und macOS 26.4 oder neuer.

```bash
xcodebuild -project Quarry.xcodeproj -scheme Quarry -configuration Debug build
```

Alternativ `Quarry.xcodeproj` in Xcode öffnen und das Scheme **Quarry** starten. Anschließend kann in den Einstellungen ein Modellanbieter oder ein lokaler OpenAI-kompatibler Endpunkt angelegt werden.

## Aufbau

```text
Quarry/
├── Agent/       Modellclients, Agent Loop, Werkzeuge, MCP und Subagents
├── Core/        Modelle, Persistenz, Keychain, Provider und Nutzung
├── OpenClaw/    Gateway, Sitzungen und Skill-Integration
└── Views/       Chat, Sidebar, Composer, Einstellungen und Freigaben
```

## Sicherheitsmodell

Lesende Werkzeugaufrufe sind von schreibenden und ausführenden Aktionen getrennt. Je nach gewählter Stufe fragt Quarry vor Änderungen oder Befehlen nach einer ausdrücklichen Freigabe.
