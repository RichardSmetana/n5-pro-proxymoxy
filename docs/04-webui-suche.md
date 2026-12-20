[Übersicht](../README.md) · [Ollama](03-ollama.md) · [LiteLLM](07-litellm.md)

# 4 · Open WebUI, Websuche und Dokumente

## 4.1 Erst die direkte Verbindung herstellen

Die ursprüngliche Installation von **CT 605** enthielt Open WebUI 0.9.6 und zusätzlich Ollama 0.30.9 mit `llama3.1:latest`. Der getrennte Aufbau verwendet **604** für die Inferenz und **605** für die Oberfläche. So gibt es eine maßgebliche Modellliste und nur 604 benötigt für diese Aufgabe GPU-Zugriff.

1. Auf dem Host den [API-Test aus CT 605](03-ollama.md#test) durchführen. Eine erfolgreiche Abfrage von `/api/version` belegt die Erreichbarkeit. Erst `/api/tags` zeigt die angebotenen Modelle.
2. `http://WEBUI_IP:8080` öffnen. Unter **Administration → Einstellungen → Verbindungen → Ollama** die Basis-URL `http://OLLAMA_IP:11434` von CT 604 eintragen und die Verbindung prüfen. Loopback in 605 verweist auf 605 selbst. Für den nativen Ollama-Zugang entfällt der Zusatz `/v1`.
3. In einem neuen Chat `gemma4:12b` wählen. Während der Antwort auf dem Host `pct exec 604 -- /usr/local/bin/ollama ps` kontrollieren.
4. Bei einer falschen Modellliste die gespeicherten Admin-Einstellungen kontrollieren. `OLLAMA_BASE_URL` und `OLLAMA_BASE_URLS` waren in der ursprünglichen Umgebungsdatei nicht gesetzt. Open WebUI kann Verbindungen in der Datenbank speichern. [Verbindungsarten](https://docs.openwebui.com/getting-started/quick-start/connect-a-provider/) · [Persistente Einstellungen](https://docs.openwebui.com/reference/env-configuration/)

```bash
pct exec 605 -- systemctl is-active open-webui
pct exec 605 -- curl -sS --max-time 5 -o /dev/null -w 'HTTP %{http_code}\n' http://127.0.0.1:8080/
pct exec 605 -- systemctl is-active ollama
pct exec 605 -- ss -ltn 'sport = :11434'
```

Ziel in 605 ist ein aktives WebUI mit HTTP 200 und kein zweiter Ollama-Listener. Die Bereinigung wurde im November gemeldet. Die spätere Hostdiagnose zeigte für 605 keine GPU-Einträge mehr. Falls die lokale Zweitinstallation noch existiert, nach Sicherung und erfolgreichem Remotetest zunächst nur `pct exec 605 -- systemctl disable --now ollama` verwenden. Bei Bedarf mit `pct exec 605 -- systemctl enable --now ollama` zurückkehren. **Den Dienst auf 604 beibehalten.**

## 4.2 WebUI sichern und aktualisieren

Die ermittelte Installation nutzte `uv` unter root. Docker und Podman waren nicht im Pfad. Vor einem Update den Dienstbenutzer und die Ablage prüfen.

| Pfad in CT 605 | Funktion |
|---|---|
| `/root/.local/bin/open-webui` | Programmstart |
| `/root/.local/share/uv/tools/open-webui` | uv-Umgebung |
| `/root/.open-webui/` | Datenverzeichnis mit `webui.db` |
| `/root/.env` | Private Einstellungen, vertraulich sichern |

Vor der Aktualisierung Versionshinweise und Python-Anforderungen prüfen. Im Wartungsfenster den Dienst anhalten und ein konsistentes Backup von Datenverzeichnis, Umgebungsdatei, Dienstdefinition sowie eventuell extern abgelegten Uploads und Vektordaten erstellen. Backup außerhalb des Containers ablegen. Ein zusätzlicher Snapshot erleichtert die Rückkehr bei einer Datenbankmigration.

In **CT 605**, nur für die bestätigte uv-Installation unter root:

```bash
export PATH="/root/.local/bin:/root/.cargo/bin:$PATH"
command -v uv
uv tool list
```

Fehlt `uv` oder der Eintrag für Open WebUI, zuerst die Installation klären. Nach erfolgreicher Sicherung im selben Konto mit `uv tool upgrade open-webui` aktualisieren. Anschließend `systemctl restart open-webui`, `journalctl -u open-webui -n 40 --no-pager` und den HTTP-Test prüfen. Bei einer fehlgeschlagenen Migration Programm und Daten gemeinsam auf den gesicherten Stand zurückbringen. [uv-Werkzeuge](https://docs.astral.sh/uv/guides/tools/) · [Open WebUI](https://docs.openwebui.com/getting-started/quick-start/)

**Speicherplatz.** Bei der Bereinigung fielen 6,5 GB unter `/opt/intel` und etwa 4,2 GB uv-Cache auf. Für Cachepflege zuerst `uv cache dir` und `uv cache prune` prüfen. Ein leeres Paket-Suchergebnis reicht nicht aus, um `/opt/intel` gefahrlos zu löschen. Der rund 887 MB große Hugging-Face-Cache für `sentence-transformers/all-MiniLM-L6-v2` blieb bewusst erhalten.

## 4.3 Optionale Websuche mit c’t Search-Proxy

Der untersuchte Proxy v1.2 in `/opt/search-proxy/search-proxy.js` lauschte auf Port 3004 in 605. Die Konfiguration zeigte `LLAMA_HOST` auf CT 604, `LLAMA_PORT=11434` und `SEARXNG_URL` auf Port 8888 von CT 606. Ein alter Kommentar im Skript nannte noch Port 8080. Maßgeblich sind die effektiven Variablen.

**In CT 605** zuerst den Suchdienst mit einer unkritischen öffentlichen Suchanfrage prüfen. Suchbegriffe können externe Suchmaschinen erreichen. Die SearXNG-Instanz muss das JSON-Format erlauben.

```bash
read -rp 'Interne IPv4 von CT 606: ' SUCHE_IP
curl -fsSG --max-time 15 "http://$SUCHE_IP:8888/search" \
  --data-urlencode 'q=AMD ROCm' --data 'format=json' |
  python3 -c 'import json,sys; print("Treffer", len(json.load(sys.stdin)["results"]))'
curl -fsS --max-time 10 http://127.0.0.1:3004/v1/models
curl -fsS --max-time 180 http://127.0.0.1:3004/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"gemma4:12b","stream":false,"messages":[{"role":"user","content":"Welche Änderungen gibt es?\n/search AMD ROCm Release Notes"}]}'
```

Die Modellliste und der direkte Aufruf über den Proxy antworteten im Test. Die durchgängige Suche über Open WebUI blieb offen. Der Proxy bearbeitet den Suchtrigger auf `POST /v1/chat/completions`. Der damalige Timeout für SearXNG betrug zehn Sekunden. Auch ohne Treffer kann eine Modellantwort entstehen.

**Vorschlag für die Oberfläche.** In den Admin-Verbindungen eine zusätzliche OpenAI-kompatible Verbindung mit `http://127.0.0.1:3004/v1` und Chat Completions anlegen, sofern Proxy und WebUI weiterhin in 605 laufen. Falls verfügbar, Prefix ID `ct` vergeben. So lässt sich `ct.gemma4:12b` vom direkten Modell unterscheiden. Einen neuen Chat mit der Proxy-Variante starten. Den Eingang der Anfrage sowie Treffer im Proxy-Protokoll kontrollieren. `query_knowledge_bases` allein ist kein Nachweis einer Websuche.

## 4.4 Dokumentensuche separat testen

1. Lokal eine kleine Textdatei mit einem erfundenen Prüfwert erstellen, etwa „Für Projekt Kiefer gilt der Prüfwert K-7319“. Keine vertraulichen Dokumente für den ersten Test verwenden.
2. Unter **Arbeitsbereich → Wissen** eine Sammlung anlegen, Datei hinzufügen und die Verarbeitung abwarten. Bei Fehlern das konfigurierte Embedding-Modell und das WebUI-Journal prüfen. Ein Cache-Verzeichnis allein belegt kein aktives Modell.
3. Die Sammlung in einem neuen Chat mit direktem Ollama-Modell auswählen. Ohne den Prüfwert im Prompt zu nennen, nach dem Wert für Projekt Kiefer sowie nach der Quelldatei fragen.
4. Einen neuen Chat ohne Sammlung und ohne Websuche als Gegenprobe verwenden. Ein korrekter Fund mit passender Quelle belegt die Abfrage der Dokumente. Die Modellgewichte bleiben dabei unverändert.

Für Zugriff von Telefon oder weiteren Clients bevorzugt den geschützten WebUI-Zugang im eigenen Netz oder über VPN verwenden. Ollama, Proxy und SearXNG als interne Dienste betreiben.

## 4.5 Open WebUI über LiteLLM

Seit dem 20.12.2026 ist zusätzlich CT 613 als lokaler OpenAI-kompatibler Gateway eingerichtet. Die Verbindung von Open WebUI über LiteLLM zu Ollama wurde erfolgreich bestätigt. Der direkte Ollama-Zugang aus Abschnitt 4.1 bleibt für Vergleichstests möglich.

Die vollständige Anleitung enthält die [Installation von LiteLLM](07-litellm.md), die automatische Registrierung neuer Ollama-Modelle sowie den [Anschluss von Open WebUI](07-litellm.md#79-open-webui-anbinden) über `http://LITELLM_IP:4000/v1` mit einem virtuellen API-Key. Neue lokale Modelle werden vom Timer in CT 613 erfasst; welche davon in Open WebUI verfügbar sind, hängt von den Modellberechtigungen des Schlüssels ab.
