# Minisforum N5 Pro · proxymoxy

Betriebsanleitung für einen N5 Pro mit Proxmox VE, ZFS und lokaler KI auf der Radeon 890M. **Stand der Messungen – 20. Dezember 2026.** Die Befehle laufen auf dem Proxmox-Host als root, sofern kein anderer Ort angegeben ist.

| Aufgabe | Kapitel |
|---|---|
| Hardware identifizieren, Firmware abgleichen, UMA und Energieprofil prüfen | [1 · Hardware und BIOS](docs/01-hardware-bios.md) |
| Boot, ZFS, Netzwerk und Container konfigurieren, HDMI-Startfehler beheben | [2 · Proxmox VE](docs/02-proxmox.md) |
| Ollama einstellen, ROCm nach Updates prüfen und Geschwindigkeit messen | [3 · Ollama und Radeon 890M](docs/03-ollama.md) |
| Open WebUI anbinden, Websuche und Dokumentensuche getrennt testen | [4 · Open WebUI und SearXNG](docs/04-webui-suche.md) |
| Nach dem VFIO-Test die Radeon an den Host zurückgeben und CT 604 prüfen | [5 · GPU-Rückbau](docs/05-gpu-rueckbau.md) |
| PVE-mods installieren, Hardwaredaten im Webinterface anzeigen und Updates prüfen | [6 · PVE-mods](docs/06-pve-mods.md) |
| LiteLLM installieren, Admin-UI reparieren und Ollama-Modelle automatisch registrieren | [7 · LiteLLM API-Gateway](docs/07-litellm.md) |
| Bootzustand ohne Konfigurationsänderung erfassen | [Diagnoseskript](scripts/n5-check.sh) |

## Aufbau

```mermaid
flowchart LR
  B[Browser] -->|8080| UI[CT 605 · Open WebUI]
  UI -->|4000 · OpenAI API| L[CT 613 · LiteLLM]
  L -->|11434 · Inferenz und Sync| O[CT 604 · Ollama]
  L --> DB[(PostgreSQL lokal)]
  UI -->|11434 · direkt optional| O
  UI -.->|3004 · optional| P[Search-Proxy in CT 605]
  P -->|11434| O
  P -->|8888 · Suche| S[CT 606 · SearXNG]
  O -->|ROCm| G[Radeon 890M]
```

**Der erste Prüfpunkt bei einem Startfehler ist das GPU-Gerät.** Mit angeschlossenem HDMI-VGA-Adapter belegte `simpledrm` beim Boot die Nummer 0. Die Radeon bekam `card1`. CT 604 verlangte fest `card0` und startete deshalb nicht. [Messwerte, Test und Rückweg](docs/02-proxmox.md#hdmi) stehen im Proxmox-Kapitel.

## Nach einem Neustart

1. Im ausgecheckten Repository auf dem Host `bash scripts/n5-check.sh` ausführen. Die Ausgabe vor dem Weitergeben auf lokale Angaben prüfen.
2. Zeigt das Skript für 604 einen fehlenden Gerätepfad, zuerst die Zuordnung prüfen. Bei gestoppten Containern entfallen die Diensttests.
3. Sobald 604 läuft, [eine Anfrage aus 605 senden](docs/03-ollama.md#test). Bei der Referenzmessung lieferte `gemma4:12b` die Antwort `4` und `ollama ps` meldete `100% GPU`.
4. [LiteLLM und den Modell-Synchronisationstimer](docs/07-litellm.md#710-wartung-und-diagnose) in 613 prüfen und einen Chat über die LiteLLM-Verbindung in Open WebUI starten. Den direkten Ollama-Chat bei Bedarf als Vergleich verwenden. Websuche und Dokumentensuche jeweils einzeln zuschalten.

## Wie die Angaben zu lesen sind

- **Gemessen** bezeichnet Ausgaben des Hosts, der Container oder der API. Der erfolgreiche GPU-Test lag vor dem späteren Startfehler.
- **Auswertung** bezeichnet Werte aus der damaligen Analyse eines Anhangs. Sie sind als Vergleichswerte gekennzeichnet.
- **Vorschlag** bezeichnet einen noch zu prüfenden Schritt. Für den Betrieb ohne `dev1` und die vollständige Websuche über die Oberfläche fehlt ein abschließender Test.

Die Dokumentation enthält ausgewählte Konfigurationswerte. Private Adressen werden durch `PVE_IP`, `OLLAMA_IP`, `WEBUI_IP`, `SUCHE_IP` und `LITELLM_IP` ersetzt. Die IP des Hosts und die IPs der Container unterscheiden sich. Für Änderungen zuerst ein wiederherstellbares Backup erstellen. Ein Snapshot auf demselben Pool reicht bei einem Ausfall des Pools nicht aus.
