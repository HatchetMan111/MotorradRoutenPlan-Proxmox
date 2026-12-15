# 🏍️ Motorrad-Routenplaner

**🇩🇪 Deutsch** · [🇬🇧 English](README.en.md) · [🇪🇸 Español](README.es.md)

Open-Source Web-App zum Planen von Motorradtouren: Route von A nach B (optional als
Rundtour), beliebig viele Zwischenziele – per **Eingabefeld** (Adresse/Ort tippen)
oder Karten-Klick gesetzt, Start optional per **aktuellem Standort**. Profil
**Schnell / Kurvig / Autobahn** wahlweise global **oder pro Abschnitt** zwischen zwei
Wegpunkten (Kurvig meidet Städte & Dörfer, Autobahn ist am schnellsten); **Distanz und
Fahrzeit je Teilstrecke** werden direkt am Wegpunkt angezeigt. Vermeidung aktueller
**Baustellen** (einklappbares Menü, einzeln übersteuerbar), Auswahl von
**Restaurants/Imbissen und Tankstellen** entlang der Strecke (Info per **Maus-Hover**,
Klick fügt sie an der **geografisch passenden Stelle** ein) und **GPX-Export** für
Navi/Handy (OsmAnd, Calimoto, Garmin …). Dazu **Wetter entlang der Strecke** (heute
oder zu einem Datum), **Maut & Fähren** und ein **Höhenprofil** in der **Statusleiste
unter der Karte** (mit Gesamt-Distanz, Fahrzeit und Export). Große, zoombare Karte mit
**in der Breite ziehbarer Seitenleiste**.

Alles basiert auf Open-Source-Bausteinen und offenen Daten (OpenStreetMap, BRouter,
MapLibre, OpenFreeMap, Overpass, Nominatim, Autobahn-GmbH-API).

## Screenshot

![Die App: Wegpunkt-Eingabefelder mit Abschnitts-Profilen, Karte mit Route und Statusleiste](docs/screenshot.jpg)

*Rundtour Ulm (A) ↔ Blaubeuren (B): links die Wegpunkte als Eingabefelder mit
⚡/🌀-Umschalter je Teilstrecke, Profil-Vorgabe und Baustellen-Optionen; rechts die
kurvige Route auf der Karte; unten die dauerhafte Statusleiste mit Distanz, Fahrzeit
und GPX-Export.*

## Architektur

```
Browser (React + MapLibre)
   │  REST  (/api/*)
   ▼
Backend (Node/Fastify)  ──►  BRouter (Routing-Engine)
   ├─ /api/route       Profil(e) hochladen + nogo-Sperrzonen + Routing (pro Abschnitt)
   ├─ /api/geocode     Adresssuche (Nominatim)
   ├─ /api/reverse     Standort -> Adresse (Nominatim, „aktueller Standort")
   ├─ /api/roadworks   Baustellen (Autobahn-GmbH-API + OSM/Overpass)
   ├─ /api/pois        Restaurants/Imbisse + Tankstellen im Puffer (Overpass)
   ├─ /api/weather     Tageswetter an Stützpunkten der Route (Open-Meteo)
   └─ /api/gpx         Track + Wegpunkte -> GPX-Datei

Routing liefert zusätzlich Distanz/Zeit je Abschnitt, das Höhenprofil sowie
Maut-/Fährabschnitte (aus den BRouter-WayTags).
```

## Einfachster Start: fertige Windows-EXE 🪟

Eine einzige Datei, kein Node/Docker/Terminal nötig:

```bash
npm install
npm run package:win
```

Das erzeugt **`desktop/Routenplaner.exe`**. Doppelklick startet die App und öffnet
automatisch den Browser (`http://localhost:8080`). Die EXE enthält Backend, Frontend
und die Profile; fürs Routing wird standardmäßig die öffentliche BRouter-Instanz
genutzt (kein Setup von Routing-Daten nötig).

> Hinweise:
> - Beim ersten Start meldet sich evtl. der Windows-SmartScreen („Unbekannter
>   Herausgeber"), weil die EXE nicht signiert ist → *Weitere Informationen → Trotzdem
>   ausführen*.
> - Zum Beenden einfach das Konsolenfenster schließen.
> - Eigene Einstellungen (z. B. selbst gehosteten BRouter) per Umgebungsvariablen,
>   etwa `set BROUTER_URL=http://localhost:17777/brouter` vor dem Start.

Fertige EXEs gibt es als Download unter
[Releases](https://github.com/mzluzifer/motorrad-routenplaner/releases). Ein
GitHub-Actions-Workflow ([`.github/workflows/build-exe.yml`](.github/workflows/build-exe.yml))
baut die EXE bei jedem neuen Versions-Tag (`v*`) automatisch und hängt sie ans Release.

## Schnellstart (ohne Docker, zum Ausprobieren)

Nutzt die **öffentliche** BRouter-Instanz – kein Setup von Routing-Daten nötig.

```bash
npm install

# Backend: öffentliche BRouter-Instanz verwenden
cd backend
# .env anlegen (siehe .env.example) ODER Variablen direkt setzen:
#   BROUTER_URL=https://brouter.de/brouter
#   CONTACT_EMAIL=deine@echte-mail.de   (NICHT example.com – das blockt Nominatim!)
npm run dev

# In einem zweiten Terminal: Frontend
cd frontend
npm run dev      # http://localhost:5173
```

Oder beides zusammen vom Projekt-Root: `npm run dev`
(setze vorher `BROUTER_URL`/`CONTACT_EMAIL` in `backend/.env`).

## Voller Betrieb (selbst gehostetes Routing per Docker)

Für volle Kontrolle über die Profile und unabhängig von öffentlichen Limits.

1. **Routing-Daten herunterladen** – die rd5-Kacheln für dein Fahrgebiet von
   <https://brouter.de/brouter/segments4/> nach `./brouter-data/segments4/` legen
   (z. B. `E5_45.rd5`, `E10_45.rd5` für Süddeutschland).

2. **Starten:**
   ```bash
   docker compose up --build
   ```
   - BRouter läuft auf `:17777`, Backend auf `:8080`.
   - Frontend separat: `npm run dev:frontend` (Vite proxyt `/api` ans Backend).

   Das Backend ist im Compose bereits auf `BROUTER_URL=http://brouter:17777/brouter`
   gesetzt. Trage in der `backend`-Umgebung deine echte `CONTACT_EMAIL` ein.

## Routenprofile

Die Profile liegen als BRouter-Dateien in `backend/brouter-profiles/`:

- **`moto-fast.brf`** – bevorzugt schnelle, durchgängige Straßen, bestraft Zickzack.
- **`moto-curvy.brf`** – bevorzugt kurvige Land-/Nebenstraßen, niedrige Abbiegekosten,
  und **meidet Ortschaften** über hohe Kosten für `residential` / `living_street` /
  `service`. So führt die Route nicht durch Dörfer, nur weil es dort kurvig aussieht.
- **`moto-autobahn.brf`** – Autobahn/Schnellstraße klar bevorzugt, kleinere Straßen nur
  als Zubringer. Für die schnellstmögliche Verbindung.

Die Zahlenwerte sind bewusst einfach gehalten und können in den `.brf`-Dateien
nachjustiert werden. Das Backend lädt das jeweilige Profil automatisch zum
BRouter-Server hoch und referenziert es beim Routing.

**Profil pro Abschnitt:** In der App lässt sich das Profil nicht nur global (als
Vorgabe für alle Teilstrecken) setzen, sondern zwischen je zwei Wegpunkten einzeln
auf ⚡ Schnell, 🌀 Kurvig oder 🛣️ Autobahn stellen. Das Backend routet jeden Abschnitt
einzeln über BRouter, fügt die Teilstücke zu einem durchgehenden Track zusammen und
liefert dabei **Distanz und Fahrzeit je Teilstrecke** (auch der Rückweg bei Rundtour
ist eigen einstellbar). Die Werte erscheinen direkt am jeweiligen Wegpunkt.

## Baustellen

`/api/roadworks` aggregiert für den Routenbereich:

- **Autobahn-GmbH-API** – zuverlässige Echtzeit-Baustellen auf Autobahnen (gecacht).
- **OSM/Overpass** (`highway=construction`) – auch Land-/Nebenstraßen, Datenlage
  jedoch lückenhaft und nicht immer top-aktuell (per Schalter abschaltbar).

In der App: ein **einklappbares Baustellen-Menü** mit globalem Schalter
**„Baustellen meiden"** plus pro Baustelle ein Häkchen, um einzelne Baustellen doch zu
befahren. Aktive Baustellen werden als BRouter-`nogo` übergeben, sodass die Route außen
herum führt.

## Einkehr (Restaurants/Imbisse) & Tankstellen

Nach der Routenberechnung „Entlang der Strecke suchen" – findet `restaurant`,
`fast_food` und `cafe` im 500-m-Puffer um die Route (Overpass). Auf der Karte zeigt ein
**Maus-Hover** über einem Marker die Details; ein **Klick** fügt den Ort als Zwischenziel
ein – und zwar an der **geografisch passenden Stelle** (zwischen den beiden Wegpunkten,
deren Teilstrecke am nächsten liegt), nicht einfach am Ende. Die Route wird neu berechnet.
Analog gibt es eine **Tankstellen-Suche** (`amenity=fuel`): reale, benannte Tankstellen
aus OpenStreetMap mit Marke und Distanz zur Route.

Die Overpass-Abfragen laufen über eine **Fallback-Kette** mehrerer Server (siehe unten).

**Qualität/„Sterne":** Echte Nutzer-/Google-Bewertungen gibt es in offenen Daten
nicht. Statt einer (kostenpflichtigen, proprietären) Google-Places-Anbindung wird die
**Vollständigkeit der OSM-Tags** (Öffnungszeiten, Website, Küche, Adresse …) als
0–5-„Qualität" dargestellt. Gut gepflegte Einträge gelten als „verifiziert"; ein
Schieberegler filtert auf eine Mindest-Qualität (Vorgabe 4,5). Das ist transparent
**keine** echte Bewertung, sondern ein Datenqualitäts-Indikator.

## Wetter entlang der Strecke

Über **Open-Meteo** (frei, kein API-Key) wird das **Tageswetter** an mehreren
Stützpunkten entlang der Route abgefragt – für **heute** oder ein **gewähltes Datum**
(Vergangenheit per Archiv-API, Prognose bis ~16 Tage). Angezeigt werden Wetterlage
(Symbol), Temperatur-Spanne, Niederschlag und Wind – in der Seitenleiste und als Marker
auf der Karte (Details per Hover).

## Maut & Fähren

Aus den **BRouter-WayTags** (`processUnusedTags`) erkennt das Backend `toll=yes`- und
`route=ferry`-Abschnitte und meldet Position und Länge. In der App erscheinen sie als
eigene Liste (Maut 💶 / Fähre ⛴️) und als Karten-Marker.

## Höhenprofil & Routeninformation (Statusleiste)

Distanz, Fahrzeit (geschätzt) und der **GPX-Export** liegen dauerhaft in einer
Statusleiste **unter der Karte**. Mittig – dynamisch über die volle Breite – zeigt sie
das **Höhenprofil** der Route inklusive der **Wegpunkt-Markierungen** (A, B, C …). Die
Höhendaten stammen aus der BRouter-Antwort.

## Unterwegs navigieren (GPX-Import in eine Navi-App)

Die App selbst **navigiert nicht live**: Der Button **📍 Aktueller Standort als Start**
holt einmalig die GPS-Position als Startpunkt (`getCurrentPosition`) — es gibt kein
Live-Tracking, keinen Folgemodus/Pfeil und keine Turn-by-Turn-Ansage während der Fahrt
(und dafür braucht es ohnehin die HTTPS-Handyadresse, s. u. bei
[Proxmox-LXC](#proxmox-lxc-einzeiler)).

Zum Fahren die geplante Route als **GPX exportieren** (Button in der Statusleiste bzw.
am Ende der Seitenleiste; die Datei enthält Track und Wegpunkte), aufs Handy übertragen
und in einer Navi-App entlangfahren:

- **OsmAnd (Android/iOS) – Empfehlung, gratis testbar:** GPX-Datei z. B. über den
  Dateimanager mit „Öffnen mit OsmAnd" importieren (oder in der App unter *Meine
  Orte → Tracks*), Track öffnen und über *Menü → Navigation → Track folgen
  (Follow track)* der Linie mit Sprachführung folgen. Offline-Karten inklusive; die
  Gratisversion hat ein Limit für Karten-Downloads (für die eigene Region i. d. R.
  genug, sonst OsmAnd+).
- **Kurviger (Android/iOS) – für kurvige Motorradtouren, bezahlt:** GPX in App/Web
  importieren und der Route per Turn-by-Turn-Sprachführung folgen; Navigation und
  Offline-Karten stecken im Tourer-Abo (Kurviger Premium).
- **Organic Maps (Android/iOS) – kostenlos und schlicht:** GPX/KML-Tracks importieren
  und anzeigen, komplett offline. Wer strikt einer vorgegebenen GPX-Linie folgen
  will, ist mit OsmAnd oder Kurviger besser bedient.
- **Garmin & Co.:** GPX wie gewohnt per USB/Garmin Express aufs Gerät übertragen.

Google Maps scheidet aus: Eine GPX-Datei lässt sich dort nicht als Navigationsroute
mit Abbiegehinweisen übernehmen.

## Seitenleiste in der Breite ziehen

Zwischen Seitenleiste und Karte liegt ein **Ziehbalken**: die Breite der Seitenleiste
lässt sich frei anpassen (wird im Browser gemerkt).

## Konfiguration (Backend, `.env`)

| Variable        | Bedeutung                                   | Default |
|-----------------|---------------------------------------------|---------|
| `PORT`          | Backend-Port                                | `8080` |
| `BROUTER_URL`   | BRouter-Endpunkt                            | `http://localhost:17777/brouter` |
| `OVERPASS_URL`  | Overpass-API (kommt in der Fallback-Kette zuerst) | `https://overpass-api.de/api/interpreter` |
| `NOMINATIM_URL` | Geocoding                                   | `https://nominatim.openstreetmap.org` |
| `AUTOBAHN_URL`  | Autobahn-GmbH-API                           | `https://verkehr.autobahn.de/o/autobahn` |
| `CONTACT_EMAIL` | Kontakt im User-Agent (Fair-Use)            | – |

> **Wichtig:** Nominatim blockt User-Agents mit `example.com`. Trage eine echte
> Kontakt-Adresse ein, sonst schlägt die Adresssuche mit `403` fehl.

> **Fair-Use:** Die öffentlichen Overpass-/Nominatim-Instanzen haben Nutzungslimits.
> Für regelmäßige/intensive Nutzung später eigene Instanzen hosten und die URLs
> in der `.env` anpassen.

> **Overpass-Ausfallsicherheit:** Die POI-/Tankstellen- und OSM-Baustellen-Abfragen
> laufen über eine **Fallback-Kette** mehrerer öffentlicher Overpass-Server. Ist einer
> nicht erreichbar oder überlastet, wird automatisch der nächste versucht; der zuletzt
> erfolgreiche wird bevorzugt. Sind ausnahmsweise alle überlastet, kommt eine klare
> Meldung statt eines kryptischen „fetch failed".

## Tech-Stack

React · TypeScript · Vite · MapLibre GL · OpenFreeMap · Fastify · Turf.js · BRouter ·
OpenStreetMap (Overpass, Nominatim) · Autobahn-GmbH-API · Open-Meteo (Wetter).

## Proxmox-LXC (Einzeiler)

Auf dem Proxmox-Host als root:

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/MotorradRoutenPlan-Proxmox/main/install/motorrad-routenplaner.sh)"
```

Mit Optionen: `CTID=150 CONTACT_EMAIL=du@echte-mail.de bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/MotorradRoutenPlan-Proxmox/main/install/motorrad-routenplaner.sh)"`.
Erstellt LXC `motorrad-routenplaner` (nächste freie ID, Debian 12, 2vCPU/2GB/12GB, onboot=1, DHCP), baut die App, startet systemd + Caddy. Weitere Variablen: `CT_HOSTNAME` (Default `motorrad-routenplaner`), `DISK_GB` (Default 12), `HTTPS_PORT` (Default 443), `APP_PORT` (Default 8080), `STORAGE`/`TEMPLATE_STORE` (mit Auto-Detect + Override-Hinweis).

- Desktop: `http://[LXC-IP]:8080`
- Handy im gleichen WLAN (mit GPS): `https://[LXC-IP]/` — beim ersten Mal Zertifikatswarnung bestätigen (selbst-signiert, danach ist `navigator.geolocation` freigegeben). Notlösung: `chrome://flags#unsafely-treat-insecure-origins-as-secure`. GPS setzt hier nur einmalig den Startpunkt — keine Live-Navigation während der Fahrt; dafür die Route als GPX in eine Navi-App übernehmen, s. [Unterwegs navigieren](#unterwegs-navigieren-gpx-import-in-eine-navi-app).
  - Zertifikat: liegt im CT unter `/etc/caddy/motorrad.crt` (10 Jahre gültig, SANs für CT-IP + 127.0.0.1), kann am Handy als vertrauenswürdig importiert werden (`pct exec <CTID> -- cat /etc/caddy/motorrad.crt`) — danach keine Warnung mehr. Bei IP-Wechsel Script erneut laufen lassen (regeneriert automatisch).
  - Hinweis-Flag: der Einzeiler sichert eine vorhandene `/etc/caddy/Caddyfile` vorher per `cp -n` nach `Caddyfile.bak`.
  - Echte Domain/Let's Encrypt: Caddy-Site auf `tls meinedomain.de` umstellen (statt `tls internal`), Ports 80/443 öffentlich erreichbar machen und DNS auf den Host zeigen lassen — dann stellt Caddy automatisch ein gültiges Zertifikat aus.
  - Mobil (<800 px) schaltet die App per Tab-Leiste unten zwischen **Eingabe** und **Karte** um — die Karte hat dann die volle Höhe; sobald eine Route berechnet ist, springt sie automatisch auf die Karte (komplette Route eingepasst). Antippen der Karte setzt Wegpunkte, Wischen verschiebt nur die Karte (kein versehentlicher Punkt).
- Update: Script erneut laufen lassen (idempotent: git pull + rebuild, kein neuer CT).
- Deinstall: `pct stop <CTID> && pct destroy <CTID>`.
- Am Ende zeigt das Script eine gerahmte Erfolgs-Box mit Desktop-/Handy-URL und allen Befehlen (Update, Zertifikat, Deinstall) auf einen Blick — farbig nur im Terminal, im gepipten `install.log` bleibt sie ANSI-frei und kopierbar.
- Debug: bei Fehlern die komplette Ausgabe posten. Ablauf mit Trace: `wget -qO /tmp/mrp.sh https://raw.githubusercontent.com/HatchetMan111/MotorradRoutenPlan-Proxmox/main/install/motorrad-routenplaner.sh && bash -x /tmp/mrp.sh 2>&1 | tee install.log`, im CT `journalctl -u motorrad-routenplaner -n 50`, `journalctl -u caddy -n 30`.
