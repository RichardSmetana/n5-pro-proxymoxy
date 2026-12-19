[Übersicht](../README.md) · [Proxmox](02-proxmox.md) · Weiter zu [Open WebUI](04-webui-suche.md)

# 3 · Ollama auf der Radeon 890M

## 3.1 Installation erkennen

Der Inferenzdienst läuft in **CT 604** als `ollama.service`. Die Installation aus den Community Scripts verwendete `/usr/local/bin/ollama` als Link auf `/usr/local/lib/ollama/bin/ollama`. Bei `pct exec` fehlte das Programm zeitweise im Suchpfad. Daher verwenden die Beispiele den vollständigen Pfad.

```bash
pct status 604
pct exec 604 -- readlink -f /usr/local/bin/ollama
pct exec 604 -- systemctl show ollama -p FragmentPath -p DropInPaths -p User
pct exec 604 -- systemctl is-active ollama
pct exec 604 -- /usr/local/bin/ollama --version
pct exec 604 -- /usr/local/bin/ollama list
pct exec 604 -- ss -ltn 'sport = :11434'
```

Ein leerer `ollama ps`-Aufruf zeigt, dass gerade kein Modell geladen ist. `ollama list` zeigt die installierten Modelle. Bei `model 'llama3.1' not found` war das angefragte Modell nur auf dem früheren lokalen Dienst von 605 vorhanden. Auf 604 war `gemma4:12b` installiert. Bei einem Neuaufbau erst Speicherplatz und Netzwerkzugriff prüfen, dann bei Bedarf `pct exec 604 -- /usr/local/bin/ollama pull gemma4:12b` ausführen. Die damalige Liste zeigte etwa 8 GB.

## 3.2 Einstellungen vergleichen

Die beiden Spalten stammen aus unterschiedlichen Läufen. Das November-Protokoll zeigt effektive Startwerte. Die Dezember-Spalte stammt aus der damaligen Auswertung des Leistungstests. Welche Werte ausdrücklich in einer Datei gesetzt waren, muss am Dienst geprüft werden.

| Variable | 05.11.2026 | 19.12.2026 |
|---|---:|---:|
| `OLLAMA_IGPU_ENABLE` | 1 | 1 |
| `OLLAMA_VULKAN` | true | true |
| `OLLAMA_FLASH_ATTENTION` | false | true |
| `OLLAMA_CONTEXT_LENGTH` | 0 | 8192 |
| `OLLAMA_MAX_LOADED_MODELS` | 0 | 1 |
| `OLLAMA_NUM_PARALLEL` | 1 | 0 |
| `OLLAMA_KEEP_ALIVE` | 5m | 5m |

**Wichtig für die Auswertung.** Im Log stand `library=ROCm compute=gfx1150`, obwohl Vulkan aktiviert war. Die Geräteerkennung und die tatsächlich geladenen Layer sind aussagekräftiger als ein einzelner Schalter. Der Umgang mit 0 und die Unterstützung einzelner Optionen können von der Ollama-Version abhängen.

Auf dem Host nur die relevanten gesetzten Variablen anzeigen:

```bash
pct exec 604 -- systemctl show ollama -p Environment --value |
  tr ' ' '\n' | grep -E '^OLLAMA_(HOST|IGPU_ENABLE|VULKAN|FLASH_ATTENTION|CONTEXT_LENGTH|MAX_LOADED_MODELS|NUM_PARALLEL|KEEP_ALIVE)='
```

Für eine gezielte Anpassung in **CT 604** mit `systemctl edit ollama` ein Drop-in bearbeiten. Vorhandene Anpassungen vorher sichern. Beispiel für das getestete Kontextfenster und ein geladenes Modell:

```ini
[Service]
Environment="OLLAMA_CONTEXT_LENGTH=8192"
Environment="OLLAMA_MAX_LOADED_MODELS=1"
Environment="OLLAMA_FLASH_ATTENTION=true"
Environment="OLLAMA_KEEP_ALIVE=5m"
```

Falls der Dienst ausschließlich an Loopback gebunden ist, für 605 zusätzlich `Environment="OLLAMA_HOST=OLLAMA_IP:11434"` im selben Abschnitt setzen. `OLLAMA_IP` durch die feste interne IPv4 von 604 ersetzen. Den Port per Firewall auf die benötigten Clients beschränken. Bei Bindung ausschließlich an die Container-IP auch die lokale CLI auf dieselbe Adresse ausrichten, z. B. mit `export OLLAMA_HOST=http://OLLAMA_IP:11434` in der Shell von 604. Die Referenzinstallation war bereits aus 605 erreichbar.

Anschließend in **604** `systemctl daemon-reload` und `systemctl restart ollama` ausführen. Bei Problemen nur die eigene Änderung zurücknehmen und den Dienst erneut starten. Für den Vergleich Kontext, Modell und Parallelität einzeln verändern. [Ollama-Konfiguration](https://docs.ollama.com/faq) · [GPU-Unterstützung](https://docs.ollama.com/gpu)

<a id="test"></a>
## 3.3 Vom WebUI-Container bis zur GPU testen

Auf dem **Proxmox-Host** in derselben Bash-Sitzung ausführen. Die Zieladresse ist die von CT 604. `curl` läuft in CT 605, die Auswertung mit Python auf dem Host.

```bash
read -rp 'Interne IPv4 von CT 604: ' OLLAMA_IP
base="http://$OLLAMA_IP:11434"
pct exec 605 -- curl -fsS --max-time 5 "$base/api/version"
pct exec 605 -- curl -fsS --max-time 10 "$base/api/tags"
```

Erst wenn `gemma4:12b` in der Modellliste steht, die Inferenz auslösen. Bei einem anderen Modell den Tag im JSON anpassen.

```bash
pct exec 605 -- curl -sS --max-time 180 "$base/api/generate" \
  -H 'Content-Type: application/json' \
  -d '{"model":"gemma4:12b","prompt":"Antworte nur mit der Zahl. Was ist 2+2?","stream":false,"keep_alive":"10m"}' |
python3 -c '
import json,sys
d=json.load(sys.stdin)
if d.get("error"): sys.exit(d["error"])
print("Antwort", d["response"])
print("Gesamtzeit in s", round(d["total_duration"]/1e9, 2))
for k in ("prompt_eval","eval"):
    t=d.get(k+"_duration",0)
    if t: print(k, round(d[k+"_count"]*1e9/t, 2), "Token/s")
'
pct exec 604 -- /usr/local/bin/ollama ps
pct exec 604 -- journalctl -u ollama -b --no-pager |
  grep -Ei 'inference compute|offloaded|gfx1150' | tail -n 12
```

Im November kam die Antwort **4** in **13,0 s**. `ollama ps` zeigte **100% GPU**, Kontext **8192** und Runner `llamacpp`. Die Prozentzahl beschreibt die Verteilung des Modells. Die momentane Rechenauslastung kann nach dem Antworten bereits wieder auf null fallen. Die zehn Minuten gelten für diese Anfrage. [API und Zeitfelder](https://docs.ollama.com/api/generate)

### Vergleichswert für längere Ausgaben

Die Dezember-Auswertung mit Ollama **0.40.21** und ROCm **7.2** ergab 49 von 49 Layern auf der GPU, 6,49 s Ladezeit, 93,63 Eingabetoken/s und **18,19 Ausgabetoken/s** bei 1.912 generierten Token. Der kurze Rechentest eignet sich nur für die Funktion. Für Geschwindigkeitsvergleiche denselben längeren Prompt mehrfach verwenden und den ersten Ladevorgang separat ausweisen.

Die damalige Auswertung nennt 7.024 MiB Gewichte, 768 MiB KV-Cache und 260 MiB Rechenpuffer, zusammen 8.052 MiB für das Hauptmodell. Zusätzliche Modellteile kommen hinzu. Die November-Anzeige von 1,5 GB in `ollama ps` allein eignet sich deshalb nicht zur RAM-Planung. Angaben von 61,7 bis 64 GiB für die iGPU beziehen sich auf gemeinsamen Speicher. [UMA und GTT](01-hardware-bios.md)

## 3.4 Wenn nach einem Update nur die CPU arbeitet

Beim Wechsel von 0.30.9 auf 0.40.14 lief der Dienst weiter, meldete zeitweise jedoch `library=cpu`. Später zeigten zwei Dienststarts wieder `library=ROCm`, `gfx1150` und `rocm_v7_2`. Fehlende ROCm-Bibliotheken waren die Arbeitshypothese.

1. Vor Updates CT 604 sichern, Version und Installationspfad festhalten, Referenztest durchführen. Bei defekter Gerätezuordnung zuerst [Proxmox prüfen](02-proxmox.md#hdmi).
2. In **604** mit `readlink -f /usr/local/bin/ollama` und `find /usr/local/lib/ollama -type d -iname '*rocm*'` das tatsächliche Layout ermitteln. `/dev/kfd` und `/dev/dri/renderD128` sowie Gruppenrechte kontrollieren.
3. Fehlen die Bibliotheken, zum **exakt installierten Release** auf der [Ollama-Release-Seite](https://github.com/ollama/ollama/releases) das Linux-amd64-ROCm-Archiv wählen. Version und Prüfsumme abgleichen. Mit `tar --zstd -tf ollama-linux-amd64-rocm.tar.zst | head` die Verzeichnisstruktur prüfen.
4. Nur für den oben genannten Link und Archive mit Pfaden unter `lib/ollama/` ist das historische Präfix `/usr/local/lib/ollama` passend. In einem Wartungsfenster den Dienst stoppen, das geprüfte Archiv mit `tar --zstd -xf ollama-linux-amd64-rocm.tar.zst -C /usr/local/lib/ollama` einspielen und den Dienst starten. Bei abweichendem Layout die [Linux-Anleitung](https://docs.ollama.com/linux) für die betreffende Installation verwenden.
5. Die Tests aus Abschnitt 3.3 wiederholen. Bleibt die GPU aus, Dienstprotokoll und Berechtigungen prüfen oder den gesicherten Stand wiederherstellen. Keinen Treiberwechsel am Host allein aus einer CPU-Meldung ableiten.
