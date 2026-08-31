# Quarry Outpost

Der Windows-Begleiter zu [Quarry](../../README.md). Er stellt das Ollama eines
Windows-Rechners für Quarry auf dem Mac bereit — im selben Heimnetz, hinter
einem sechsstelligen Code, ohne dass jemand eine IP-Adresse abtippt.

## Wofür

Ollama läuft auf dem Rechner mit der großen Grafikkarte, Quarry auf dem Mac.
Damit beide zusammenfinden, müsste man normalerweise Ollama ins Netz stellen
(`OLLAMA_HOST=0.0.0.0`), die Firewall öffnen und die wechselnde IP-Adresse
kennen. Und selbst dann stünde Ollama offen: Es kennt keine Anmeldung, wer
im WLAN ist, darf es benutzen.

Outpost dreht das um.

- **Ollama bleibt, wo es ist.** Auf `127.0.0.1`, unerreichbar von außen.
  Erreichbar ist nur Outpost — und der verlangt einen Schlüssel.
- **Ein Port, eine Firewall-Regel.** Outpost legt sie selbst, für private
  Netze. Fehlen die Rechte, steht der fertige Befehl zum Kopieren da.
- **Kein Abtippen.** Outpost meldet sich per mDNS im Netz an; Quarry findet
  ihn unter seinem Namen, auch wenn der Router eine neue Adresse vergibt.
- **Koppeln in einem Schritt.** Outpost zeigt einen Code, Quarry fragt danach,
  danach liegt der lange Schlüssel in der Keychain des Macs.

## Benutzen

1. [Ollama für Windows](https://ollama.com/download) installieren und starten.
2. `QuarryOutpost.exe` doppelklicken. Die Bedienoberfläche geht im Browser auf.
3. Steht dort „Windows is still blocking the port“, auf **Open the port**
   drücken (einmal Administratorrechte).
4. Am Mac: Quarry → Einstellungen → Ollama. Der Rechner steht in der Liste.
   Anklicken, den Code eintippen.
5. Modelle anhaken. Sie stehen danach in Quarrys Modellliste wie jedes andere.

Outpost läuft danach im Hintergrund weiter — das ist der Sinn der Sache.
Beenden geht über **Stop Outpost** in der Oberfläche unter *Settings*.

## Was wo liegt

| | |
| --- | --- |
| Einstellungen und Schlüssel | `%APPDATA%\QuarryOutpost\outpost.json` |
| Protokoll | `%APPDATA%\QuarryOutpost\outpost.log` |
| Bedienoberfläche | `http://localhost:11435/` |
| Für Quarry | Port 11435, nur mit Schlüssel |

## Sicherheit, ehrlich gesagt

Diese Fassung ist fürs **Heimnetz** gedacht und verschlüsselt nicht.

Der Schlüssel schützt gegen *Benutzen*: Ohne ihn kommt niemand an das Modell.
Er schützt nicht gegen *Mitlesen*: Wer im selben WLAN aktiv mitschneidet, sieht
den Verkehr — und damit auch, was Quarry an das Modell schickt. Solange
Outpost das Heimnetz nicht verlässt, ist das vertretbar. Über das Internet
wäre es das nicht; dafür bräuchte es TLS, und das ist bewusst noch nicht drin.

Die Bedienoberfläche ist nur von diesem Rechner aus erreichbar. Aus dem Netz
gibt es sie nicht — dort antwortet der Server auf `/` mit „nicht gefunden“.

## Selbst bauen

Braucht nur Go. Kein Windows nötig, um für Windows zu bauen.

```sh
./build.sh
```

Ergebnis in `dist/`: eine einzelne `.exe` von rund 9 MB, ohne Laufzeitumgebung,
ohne Installer. Die Bedienoberfläche steckt mit im Programm.

Zum Ausprobieren auf dem Entwicklungsrechner:

```sh
go run . -no-open
```

## Wie es aufgebaut ist

```text
main.go               Start, Protokoll, Fehlerdialog
internal/config/      Kennung, Schlüssel, Code, Ablage
internal/ollama/      Der Draht zu Ollama: Liste, Kontextfenster, Download
internal/server/      Der Türsteher: Proxy, Kopplung, Bedienoberfläche
internal/discovery/   Anmeldung im Netz (mDNS)
internal/firewall/    Die eine Windows-Regel
internal/hardware/    RAM und Kerne — Vorarbeit für die Modellberatung
```

## Wege

| Weg | Wer darf | Wofür |
| --- | --- | --- |
| `GET /outpost/hello` | jeder im Netz | Name, Kennung, ob Ollama läuft |
| `POST /outpost/pair` | jeder im Netz, mit Code | tauscht Code gegen Schlüssel |
| `GET /outpost/models` | mit Schlüssel | Modelle samt Kontextfenster |
| `/v1/…`, `/api/…` | mit Schlüssel | unverändert durch zu Ollama |
| `/`, `/ui/…` | nur dieser Rechner | Bedienoberfläche |

Fünf falsche Codes sperren das Koppeln für zwei Minuten.
