[Übersicht](../README.md) · [Ollama](03-ollama.md) · [Open WebUI](04-webui-suche.md)

# 7 · LiteLLM als lokales API-Gateway

**Referenzinstallation vom 20.12.2026.** LiteLLM läuft nativ in CT 613 auf Debian 13 mit PostgreSQL, Python 3.13 und systemd. Der Zugang von Open WebUI über LiteLLM zu Ollama wurde erfolgreich getestet. Die Installation benötigt weder einen laufenden Docker-Dienst noch Zugriff auf GPU-Geräte.

Dieses Kapitel dokumentiert den erfolgreichen Aufbau einschließlich der bei der Pip-Installation notwendigen Reparaturen. Befehle für eine Neuinstallation sind nur für einen neuen, leeren Container gedacht. Für eine bestehende Installation zuerst ein konsistentes Backup erstellen und nur die benötigten Schritte ausführen.

## 7.1 Architektur und Container

| CT | Dienst | Interner Port |
|---|---|---:|
| 604 | Ollama (Inferenz und Modelle, Radeon 890M) | 11434 |
| 605 | Open WebUI | 8080 |
| 606 | SearXNG (optionale Websuche) | 8888 |
| 613 | LiteLLM Proxy und Admin-UI | 4000 |
| 613 | PostgreSQL, nur lokal erreichbar | 5432 |

Der Gateway stellt einen OpenAI-kompatiblen Zugang bereit. Open WebUI kann darüber sowohl die lokalen Modelle als auch später hinzugefügte externe Anbieter verwenden. Der direkte Ollama-Zugang kann für Vergleichstests erhalten bleiben.

Für einen Neuaufbau im Proxmox-Webinterface einen unprivilegierten Debian-13-LXC mit dem Hostnamen `litellm`, Netzwerk an `vmbr0` und reservierter bzw. fester interner IP erstellen. Empfehlung: 2 Kerne, 4 GiB RAM, 512 MiB Swap, 16 GiB Root-Disk, Autostart aktivieren. Bei CT 613 sind 16 GiB per `df` bestätigt; die CPU-, RAM- und Privilegierungseinstellungen wurden im Installationsprotokoll nicht erneut gemessen. Keine GPU-Durchreichung und kein Nesting erforderlich.

Auf dem **Proxmox-Host**:

```bash
pct config 613
pct status 613
pct enter 613
```

Falls 613 gestoppt ist, vorher `pct start 613` ausführen. Die folgenden Installationsbefehle gelten **innerhalb von CT 613 als root**, sofern kein anderer Ort genannt ist. `OLLAMA_IP` und `LITELLM_IP` bezeichnen die jeweiligen internen Adressen; die konkreten privaten Adressen werden in diesem öffentlichen Repository nicht gespeichert.

## 7.2 Python und PostgreSQL installieren

Die Referenz verwendet LiteLLM **1.114.1** ([Release Notes](https://docs.litellm.ai/release_notes/v1.114.1/v1-114-1)). Beim Neuaufbau zu einem späteren Zeitpunkt die Versionshinweise, Paketverfügbarkeit und Abhängigkeiten prüfen. Die folgenden Reparaturen und der Test beziehen sich auf diese Version.

```bash
apt update
apt upgrade -y
apt install -y python3 python3-venv python3-pip postgresql \
  curl jq openssl ca-certificates

useradd --system --create-home --home-dir /opt/litellm \
  --shell /usr/sbin/nologin litellm
cd /opt/litellm
runuser -u litellm -- python3 -m venv /opt/litellm/venv
runuser -u litellm -- /opt/litellm/venv/bin/pip install --upgrade pip
runuser -u litellm -- /opt/litellm/venv/bin/pip install \
  'litellm[proxy,extra_proxy]==1.114.1'

/opt/litellm/venv/bin/pip check
```

Der Zusatz `extra_proxy` ist wichtig: Nur `proxy` reichte für die Initialisierung von PostgreSQL nicht aus. Nach Installation wurden folgende Pakete gemessen:

| Paket | Version |
|---|---|
| litellm | 1.114.1 |
| litellm-proxy | 1.114.1 |
| litellm-proxy-extras | 0.4.126.post2 |
| litellm-enterprise (mitinstallierte Abhängigkeit) | 0.1.94.post1 |
| prisma | 0.15.0 |

Die Tabelle beschreibt den aufgelösten Paketstand, keine separate Versionsbindung aller transitiven Abhängigkeiten.

### Datenbank und private Zugangsdaten

Die folgenden Befehle genau einmal auf einem leeren System ausführen. Sie erstellen die Datenbank und generieren für jede Installation eigene Geheimnisse. Die Umgebungsdatei enthält Zugangsdaten und gehört nie in Git.

```bash
(
set -e
test ! -e /etc/litellm/litellm.env
systemctl enable --now postgresql
pg_isready
DB_PASSWORD=$(openssl rand -hex 32)
runuser -u postgres -- psql -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE litellm LOGIN PASSWORD '$DB_PASSWORD';
CREATE DATABASE litellm OWNER litellm;
SQL

install -d -o root -g litellm -m 750 /etc/litellm
umask 077
cat > /etc/litellm/litellm.env <<EOF
LITELLM_MASTER_KEY=sk-$(openssl rand -hex 32)
LITELLM_SALT_KEY=sk-$(openssl rand -hex 32)
DATABASE_URL=postgresql://litellm:$DB_PASSWORD@127.0.0.1:5432/litellm
STORE_MODEL_IN_DB=True
UI_USERNAME=admin
EOF
chmod 600 /etc/litellm/litellm.env
)
```

Bei einer vorhandenen Rolle oder Datenbank zuerst deren Zustand prüfen, die Befehle nicht blind erneut ausführen. PostgreSQL auf den lokalen Zugriff beschränken.

### Konfiguration

```bash
cat > /etc/litellm/config.yaml <<'EOF'
model_list: []

general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  store_model_in_db: true

litellm_settings:
  drop_params: true
EOF
chown root:litellm /etc/litellm/config.yaml
chmod 640 /etc/litellm/config.yaml
```

Die Modellliste ist zu Beginn leer. Neue Modelle werden über die Verwaltungs-API in PostgreSQL gespeichert.

## 7.3 Prisma-Client generieren

Der ursprüngliche Start scheiterte zuerst wegen fehlender Prisma-Abhängigkeiten und anschließend mit `Unable to find Prisma binaries. Please run 'prisma generate' first.`. Daher den Client explizit erzeugen. Das Arbeitsverzeichnis ist wesentlich, da `runuser` den aktuellen Pfad beibehalten kann. Unter `/root` entstand ein `PermissionError` bei `pyproject.toml`. Rechte von `/root` nicht ändern.

```bash
(
set -e
cd /opt/litellm
SCHEMA=/opt/litellm/venv/lib/python3.13/site-packages/litellm/proxy/schema.prisma
if [ ! -f "$SCHEMA" ]; then
    SCHEMA=/opt/litellm/venv/lib/python3.13/site-packages/litellm_proxy_extras/schema.prisma
fi
test -r "$SCHEMA"
runuser -u litellm -- env \
  HOME=/opt/litellm \
  PATH=/opt/litellm/venv/bin:/usr/local/bin:/usr/bin:/bin \
  /opt/litellm/venv/bin/prisma generate --schema "$SCHEMA"
)
```

Der erste Lauf kann Prisma-Werkzeuge herunterladen. Bei einem anderen Python- oder LiteLLM-Release den tatsächlichen Schemapfad kontrollieren. Die Hinweise im [Upstream-Issue zur Client-Generierung](https://github.com/BerriAI/litellm/issues/26097) betreffen ältere Versionen mit einem vergleichbaren Fehler.

## 7.4 Systemd-Dienst

```bash
cat > /etc/systemd/system/litellm.service <<'EOF'
[Unit]
Description=LiteLLM API Gateway
After=network-online.target postgresql.service
Wants=network-online.target
Requires=postgresql.service

[Service]
Type=simple
User=litellm
Group=litellm
WorkingDirectory=/opt/litellm
EnvironmentFile=/etc/litellm/litellm.env
Environment=HOME=/opt/litellm
Environment=PATH=/opt/litellm/venv/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=/opt/litellm/venv/bin/litellm --config /etc/litellm/config.yaml
Restart=on-failure
RestartSec=10
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now litellm
```

Nach der Initialisierung prüfen:

```bash
systemctl status litellm --no-pager
pg_isready
curl -fsS http://127.0.0.1:4000/health/liveliness
curl -fsS http://127.0.0.1:4000/health/readiness
journalctl -u litellm -n 50 --no-pager
```

Bei anhaltendem Absturz den Dienst mit `systemctl stop litellm` stoppen, Ursache aus dem Journal ermitteln und nach der Korrektur neu starten. PostgreSQLs übergeordneter systemd-Dienst kann `active (exited)` sein; `pg_isready` prüft den tatsächlichen Listener.

## 7.5 Fehlende Admin-UI aus dem offiziellen Image nachinstallieren

In der Pip-Installation von 1.114.1 fehlte das gesamte Verzeichnis `/opt/litellm/venv/lib/python3.13/site-packages/litellm/proxy/_experimental/out`. Das Backend war bereit (beide Health-Endpunkte HTTP 200), `/ui` und `/ui/login` lieferten HTTP 404. Das Log meldete `Packaged UI ... is invalid or incomplete`.

Die getestete Lösung extrahiert die bereits gebaute Admin-UI aus dem **offiziellen Image derselben Version**. Skopeo und Umoci dienen nur zum Herunterladen und Entpacken; Docker und ein privilegierter Container sind dafür nicht notwendig.

```bash
apt update
apt install -y skopeo umoci
mkdir -p /opt/litellm/ui-install
cd /opt/litellm/ui-install

skopeo copy \
  docker://ghcr.io/berriai/litellm:v1.114.1 \
  oci:litellm-image:1.114.1
umoci unpack --rootless \
  --image litellm-image:1.114.1 \
  litellm-bundle

find litellm-bundle/rootfs -type d \
  \( -name '_next' -o -path '*/_experimental/out' -o -path '*/litellm/ui' \)
```

Im Image dieser Version befand sich die fertig aufbereitete Oberfläche unter `var/lib/litellm/ui`. Das Login-HTML und Next.js-Dateien vor dem Kopieren prüfen. Die rootless-Hinweise über Ersatz regulärer Dateien für Gerätedateien und einzelne ignorierte xattrs verhinderten die Extraktion im Referenzlauf nicht.

```bash
(
set -e
cd /opt/litellm/ui-install
test -f litellm-bundle/rootfs/var/lib/litellm/ui/login/index.html
test -d litellm-bundle/rootfs/var/lib/litellm/ui/_next
mkdir -p /var/lib/litellm/ui
cp -a litellm-bundle/rootfs/var/lib/litellm/ui/. /var/lib/litellm/ui/
chown -R litellm:litellm /var/lib/litellm/ui
chmod -R u+rwX,go+rX /var/lib/litellm/ui

sed -i '/^LITELLM_UI_PATH=/d' /etc/litellm/litellm.env
echo 'LITELLM_UI_PATH=/var/lib/litellm/ui' >> /etc/litellm/litellm.env
chmod 600 /etc/litellm/litellm.env
systemctl restart litellm
)
```

Nach erfolgreichem Start:

```bash
for path in / /ui /ui/ /ui/login /health/readiness; do
    printf '%-25s ' "$path"
    curl -sSL -o /dev/null -w '%{http_code}\n' \
      "http://127.0.0.1:4000$path"
done
```

**Gemessen: alle fünf HTTP 200**, der Login im Browser war möglich. Bei anderen Versionen das Image-Layout erneut ermitteln. Die Einstellung ist in den [LiteLLM Production Best Practices](https://docs.litellm.ai/docs/proxy/prod) dokumentiert.

### Temporäre Dateien löschen

Erst wenn der Dienst und die kopierte Oberfläche funktionieren, die temporären Daten entfernen:

```bash
(
set -e
cd /opt/litellm
test -f /var/lib/litellm/ui/login/index.html
test -d /var/lib/litellm/ui/_next
systemctl is-active --quiet litellm
curl -fsSL http://127.0.0.1:4000/ui/login -o /dev/null
rm -rf -- /opt/litellm/ui-install
apt clean
runuser -u litellm -- /opt/litellm/venv/bin/pip cache purge
)
df -h /
du -sh /opt/litellm /var/lib/litellm/ui /var/lib/postgresql
curl -fsSL -o /dev/null -w 'Web-UI: HTTP %{http_code}\n' \
  http://127.0.0.1:4000/ui/login
```

| Messung | Vorher | Nachher |
|---|---:|---:|
| Root-Disk belegt (gerundet) | 3,7 GiB | 1,6 GiB |
| Root-Disk Auslastung | 23 % | 10 % |
| Temporäres Image | 800 MiB | entfernt |
| Entpacktes Image | 984 MiB | entfernt |
| Pip-Cache | 259,2 MB entfernt | bereinigt |
| `/opt/litellm` | — | 878 MiB |
| `/var/lib/litellm/ui` | 15 MiB | 15 MiB |
| `/var/lib/postgresql` | — | 16 MiB |

Rund 2,1 GiB wurden freigegeben. Der Dienst blieb aktiv und die UI lieferte HTTP 200. Skopeo und Umoci sind für künftige UI-Reparaturen installiert geblieben.

## 7.6 Anmeldung und Zugangsschutz

Im Browser `http://LITELLM_IP:4000/ui/` öffnen. Der anfängliche Benutzer heißt `admin`. Solange `UI_PASSWORD` nicht gesetzt ist, akzeptiert die Oberfläche den Master-Key als Passwort. Nur lokal als root anzeigen, niemals mit einem Log oder Screenshot veröffentlichen:

```bash
grep '^LITELLM_MASTER_KEY=' /etc/litellm/litellm.env | cut -d= -f2-
```

Empfohlene Absicherung nach dem ersten Login:

1. Über **Internal Users → Invite User** ein persönliches Konto mit Rolle `proxy_admin` anlegen. Eine lokale Beispieladresse wie `admin@example.com` kann als Anmeldekennung dienen. Den generierten Einladungslink direkt im Browser öffnen; ein SMTP-Server ist dafür nicht erforderlich.
2. Eigenes Passwort festlegen und die Anmeldung in einem separaten Browserfenster prüfen.
3. Erst danach in `config.yaml` unter dem bereits vorhandenen Abschnitt `general_settings` die Einstellung `disable_env_credential_login: true` ergänzen und den Dienst neu starten. Die übrigen Einstellungen beibehalten. So bleibt der persönliche Login nutzbar.

Alternativ können `UI_USERNAME` und ein eigenes `UI_PASSWORD` in der Umgebungsdatei gesetzt werden; die Warnung über gemeinsam genutzte Umgebungs-Zugangsdaten bleibt dann bestehen. Die Umstellung auf ein persönliches Konto wurde im Referenzlauf nicht abschließend bestätigt. [Offizielle Admin-UI-Anleitung](https://docs.litellm.ai/docs/proxy/ui)

Wenn ein Master-Key offengelegt wurde, bei korrekt gesetztem, unverändertem `LITELLM_SALT_KEY` einen neuen Master-Key generieren und den Dienst neu starten. Clients mit dem alten Master-Key müssen umgestellt werden. Virtuelle Schlüssel für Anwendungen bevorzugen. Den Salt-Key für die Verschlüsselung gespeicherter Zugangsdaten erhalten und separat vertraulich sichern. [Master-Key-Rotation](https://docs.litellm.ai/docs/proxy/master_key_rotations)

Port 4000 nur für benötigte interne Clients bzw. über VPN oder einen abgesicherten HTTPS-Reverse-Proxy freigeben. PostgreSQL bleibt lokal, Ollama-Port 11434 auf notwendige Clients beschränken. Insbesondere HTTP-Logins und API-Schlüssel nicht ungeschützt über fremde Netze übertragen.

## 7.7 Automatische Modellregistrierung

Der Dienst in CT 613 fragt `/api/tags` auf Ollama ab und registriert fehlende Modelle über `/model/new` in LiteLLM. Bestehende Modelle bleiben unverändert. Die API-Verbindung wird mit dem lokalen Master-Key authentifiziert. Die Modellzuordnung verwendet `ollama_chat/<Modelltag>`.

Auf dem **Proxmox-Host** zunächst Ollama prüfen. Falls CT 604 gestoppt ist, mit `pct start 604` starten.

```bash
pct exec 604 -- hostname -I
pct exec 604 -- /usr/local/bin/ollama list
pct exec 604 -- ss -ltn 'sport = :11434'
```

In **CT 613** die interne IPv4 von 604 eingeben und die Verbindung prüfen:

```bash
read -rp 'Interne IPv4 von CT 604: ' OLLAMA_IP
curl -fsS --max-time 10 "http://$OLLAMA_IP:11434/api/tags" | jq -r '.models[].name'
```

Das im Repository enthaltene [Synchronisationsskript](../scripts/litellm-ollama-sync.py) übernimmt die im Referenzlauf getestete Logik. Die neue Repo-Fassung bezieht die Ollama-Adresse aus `OLLAMA_BASE_URL`, damit keine private IP fest im Quellcode eingetragen werden muss. Diese Anpassung ist separat vom ursprünglichen Live-Test zu betrachten.

In CT 613 aus einer lokalen Kopie des ausgecheckten Repositorys oder aus einer zuvor geprüften GitHub-Datei das Skript installieren. Falls das Repository in CT 613 noch nicht vorliegt, kann es in ein neues temporäres Verzeichnis geklont werden:

```bash
apt install -y git
repo_dir=$(mktemp -d)
git clone --depth 1 https://github.com/RichardSmetana/n5-pro-proxymoxy.git "$repo_dir"
# Das Skript bei Bedarf vor der Installation überprüfen.
install -o root -g root -m 755 "$repo_dir/scripts/litellm-ollama-sync.py" \
  /usr/local/sbin/litellm-ollama-sync.py
```

Die Adresse aus der vorherigen Abfrage in derselben Shell übernehmen (bei einer neuen Shell erneut eingeben):

```bash
read -rp 'Interne IPv4 von CT 604: ' OLLAMA_IP
sed -i '/^OLLAMA_BASE_URL=/d' /etc/litellm/litellm.env
printf 'OLLAMA_BASE_URL=http://%s:11434\n' "$OLLAMA_IP" \
  >> /etc/litellm/litellm.env
chmod 600 /etc/litellm/litellm.env
```

Falls das ursprüngliche, bereits funktionierende Skript mit fest eingetragener Adresse weiterverwendet wird, ist diese zusätzliche Variable nicht erforderlich.

### Testlauf ohne Änderungen

```bash
(
set -a
source /etc/litellm/litellm.env
set +a
cd /opt/litellm
runuser -u litellm --preserve-environment -- \
  /usr/local/sbin/litellm-ollama-sync.py --dry-run
)
```

Der vorherige Test mit `systemd-run --wait --pipe` über `pct enter` scheiterte mit `208/STDIN`, noch bevor Python lief. Der obige Test in der LXC-Shell funktionierte. Es wurden fünf Modelle und keine bereits vorhandenen LiteLLM-Modelle erkannt.

### Systemd-Service und Timer

```bash
cat > /etc/systemd/system/litellm-ollama-sync.service <<'EOF'
[Unit]
Description=Synchronize Ollama models with LiteLLM
After=network-online.target litellm.service
Wants=network-online.target

[Service]
Type=oneshot
User=litellm
Group=litellm
WorkingDirectory=/opt/litellm
EnvironmentFile=/etc/litellm/litellm.env
ExecStart=/usr/local/sbin/litellm-ollama-sync.py
TimeoutStartSec=300
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
PrivateDevices=true
StandardInput=null
StandardOutput=journal
StandardError=journal
EOF

cat > /etc/systemd/system/litellm-ollama-sync.timer <<'EOF'
[Unit]
Description=Synchronize Ollama models every 5 minutes

[Timer]
OnBootSec=90s
OnUnitActiveSec=5min
AccuracySec=10s
Unit=litellm-ollama-sync.service

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl start litellm-ollama-sync.service
journalctl -u litellm-ollama-sync.service -n 20 --no-pager -o cat
```

Ein zweiter Lauf muss die vorhandenen Modelle erkennen, bevor die Automatik aktiviert wird:

```bash
systemctl start litellm-ollama-sync.service
journalctl -u litellm-ollama-sync.service -n 20 --no-pager -o cat
systemctl enable --now litellm-ollama-sync.timer
systemctl list-timers --all | grep litellm
systemctl status litellm-ollama-sync.timer --no-pager
```

| Referenztest | Neu | Vorhanden | Fehler |
|---|---:|---:|---:|
| Erstregistrierung | 5 | 0 | 0 |
| Zweiter Lauf | 0 | 5 | 0 |

Der Timer war danach `active (waiting)`; der nächste Lauf lag fünf Minuten später. Ein erfolgreich abgeschlossener One-shot-Service darf zwischen den Läufen inaktiv sein.

| Registrierter Modellname | Ollama-Modelltag |
|---|---|
| `qwen3.5:0.8b` | `qwen3.5:0.8b` |
| `gemma4:e4b` | `gemma4:e4b` |
| `gemma4:12b` | `gemma4:12b` |
| `mistral-nemo:12b` | `mistral-nemo:12b` |
| `josiefied-qwen3:8b` | `hf.co/mradermacher/Josiefied-Qwen3-8B-abliterated-v1-GGUF:latest` |

**Grenzen der Automatik.** Die Registrierung ist additiv. Bei einem Ausfall oder leeren Modellbestand werden keine bestehenden Einträge gelöscht. Bereits erfolgreiche Registrierungen bleiben bei einem Fehler während eines Laufs erhalten. Namens- und Backend-Kollisionen werden übersprungen; zusätzliche Cloud-Modelle bleiben unverändert. Das Skript ist für einen Ollama-Server mit Chatmodellen ausgelegt. Embedding-Modelle brauchen eine gesonderte Zuordnung (vor der Installation solcher Modelle den Timer stoppen bzw. das Skript um eine Modelltypprüfung erweitern). Entfernte oder umbenannte Modelle müssen bei Bedarf manuell aus LiteLLM entfernt werden. [Ollama-Provider](https://docs.litellm.ai/docs/providers/ollama) · [LiteLLM Model Management](https://docs.litellm.ai/docs/proxy/ui_store_model_db_setting)

## 7.8 Ende-zu-Ende-Test der API

Innerhalb von CT 613 mit dem kleinsten installierten Chatmodell testen:

```bash
(
source /etc/litellm/litellm.env
time curl -fsS --max-time 300 \
  http://127.0.0.1:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "qwen3.5:0.8b",
    "messages": [{"role":"user","content":"Was ist die Hauptstadt von Österreich? Antworte kurz auf Deutsch."}],
    "stream": false,
    "temperature": 0.2
  }' | jq '{model,antwort:.choices[0].message.content,usage}'
)
```

Im Referenzlauf lautete die Antwort „Die Hauptstadt von Österreich ist Wien.“ und die gesamte Anfrage dauerte real 7,670 s. Es wurden 23 Eingabetoken und 451 Ausgabetoken (474 insgesamt) gemeldet; der Großteil war `reasoning_content`. Die Laufzeit ist ein Funktionstest inklusive aller Wartezeiten, kein isolierter GPU-Benchmark. GPU-Nutzung bei Bedarf separat mit [Ollama-Befehlen](03-ollama.md#test) prüfen.

## 7.9 Open WebUI anbinden

1. Im LiteLLM-Dashboard einen virtuellen API-Key für `open-webui` erzeugen. Nur die benötigten Modelle freigeben. Eine feste Auswahl der fünf Modelle erlaubt neu synchronisierte Modelle erst nach Anpassung des Schlüssels. Bei späteren Cloud-Modellen Zugriffs- und Budgetregeln separat festlegen.
2. Im Open WebUI von CT 605 unter dem Adminbereich **Einstellungen → Verbindungen → OpenAI API** eine Verbindung mit der Basis `http://LITELLM_IP:4000/v1` und dem virtuellen Schlüssel anlegen. Modell-IDs können leer bleiben, damit Open WebUI die Liste abfragt. Optional das Präfix `litellm` vergeben, um parallele direkte Ollama-Verbindungen zu unterscheiden.
3. Verbindung speichern und einen neuen Chat mit dem Modell `qwen3.5:0.8b` (bzw. `litellm.qwen3.5:0.8b` bei gesetztem Präfix) starten.
4. In CT 613 parallel `journalctl -u litellm -f -o cat` und bei Bedarf auf dem Proxmox-Host `pct exec 604 -- /usr/local/bin/ollama ps` beobachten. Den Journal- bzw. GPU-Test getrennt vom erfolgreichen Chat betrachten.

Der Benutzer bestätigte am 20.12.2026 einen funktionierenden Chat über die Oberfläche. Die tatsächlich gewählte Schlüsselkonfiguration und das Präfix wurden nicht als Terminalausgabe dokumentiert.

## 7.10 Wartung und Diagnose

| Aufgabe | Befehl in CT 613 |
|---|---|
| Dienstzustand | `systemctl status litellm --no-pager` |
| Live-Log | `journalctl -u litellm -f` |
| Datenbankstatus | `pg_isready` |
| UI-Test | `curl -fsSL -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4000/ui/login` |
| Nächster Sync | `systemctl list-timers --all` |
| Sofort synchronisieren | `systemctl start litellm-ollama-sync.service` |
| Sync-Log | `journalctl -u litellm-ollama-sync.service -n 50 --no-pager` |
| Automatik pausieren | `systemctl disable --now litellm-ollama-sync.timer` |
| Automatik fortsetzen | `systemctl enable --now litellm-ollama-sync.timer` |

| Symptom aus dem Installationsverlauf | Befund bzw. Maßnahme |
|---|---|
| `status=1/FAILURE`, Prisma CLI fehlt | `extra_proxy` ergänzen; Abschnitt 7.2 |
| Keine Prisma-Binaries | Client generieren; Abschnitt 7.3 |
| `PermissionError: pyproject.toml` | Als Dienstbenutzer aus `/opt/litellm` arbeiten |
| Backend HTTP 200, UI HTTP 404 | Fertige UI derselben Version extrahieren und UI-Pfad setzen; Abschnitt 7.5 |
| `208/STDIN` bei `systemd-run --pipe` | Test ohne Pipe bzw. mit `runuser` durchführen |
| Timer-Service inaktiv nach erfolgreichem Lauf | Normal für `Type=oneshot`; Timerstatus und nächstes Triggerdatum prüfen |
| `Destructive migration ... is waiting` | Im Startlog beobachtet; Health-Checks waren erfolgreich. Migrationsstatus später erneut prüfen, keine Migration erzwingen. |

Vor Updates einen wiederherstellbaren Container- bzw. PostgreSQL-Backupstand herstellen. Bei einer manuellen Sicherung gehören dazu ein vertraulicher `pg_dump` (mit `umask 077`), `/etc/litellm` mit dem unveränderten Salt-Key, beide Dienstdefinitionen, Timer, Sync-Skript und die UI. Backup außerhalb des Containers ablegen. Programmversion und Datenbank nach Schemaänderungen gemeinsam auf einen kompatiblen Stand zurücksetzen.

Für ein späteres Update Versionshinweise lesen, Python-Pakete und Prisma-Schema passend zur neuen Version halten, die UI aus dem **passenden** Image übernehmen und dann Health-, Login-, Modellregistrierungs- und Chat-Tests wiederholen. Ein automatisches Update-Verfahren wurde hier noch nicht live getestet.
