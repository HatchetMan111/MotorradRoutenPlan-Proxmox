#!/usr/bin/env bash
set -euo pipefail
# Hinweis: bewusst CT_HOSTNAME statt HOSTNAME – HOSTNAME ist in jeder
# Shell bereits auf den Proxmox-Hostnamen gesetzt, ein :-Default griffe nie.
CT_HOSTNAME="${CT_HOSTNAME:-motorrad-routenplaner}"
CTID="${CTID:-}"
TEMPLATE="${TEMPLATE:-}"
TEMPLATE_STORE="${TEMPLATE_STORE:-local}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"
CORES="${CORES:-2}"
MEMORY_MB="${MEMORY_MB:-2048}"
DISK_GB="${DISK_GB:-12}"
APP_PORT="${APP_PORT:-8080}"
HTTPS_PORT="${HTTPS_PORT:-443}"
REPO="${REPO:-mzluzifer/motorrad-routenplaner}"
BRANCH="${BRANCH:-}"
# APP_REF gepinnt auf Release-Tag (Stand 2026-12-14 == main-HEAD des App-Repos);
# BRANCH bleibt als Legacy-Override (APP_REF oder BRANCH=<branch/tag> setzen).
APP_REF="${APP_REF:-${BRANCH:-v0.7.0}}"
INSTALL_REPO="${INSTALL_REPO:-HatchetMan111/MotorradRoutenPlan-Proxmox}"
INSTALL_BRANCH="${INSTALL_BRANCH:-main}"
# INSTALL_REF erlaubt Pin auf Commit-SHA fuer reproduzierbare Installationen;
# Default bleibt der Branch, weil ein SHA-Pin hier auf dem Pre-Fix-Snapshot zeigen wuerde.
INSTALL_REF="${INSTALL_REF:-$INSTALL_BRANCH}"
BROUTER_URL="${BROUTER_URL:-https://brouter.de/brouter}"
CONTACT_EMAIL="${CONTACT_EMAIL:-}"
RAW_BASE="https://raw.githubusercontent.com/${INSTALL_REPO}/${INSTALL_REF}/install"
DIAG_ARMED=0
CTID_EXPLICIT=0
TMPFILES=()
log(){ printf '%s %s\n' "[$(date +%H:%M:%S)]" "$*"; }
msg_ok(){ log "✔ $*"; }
msg_err(){ log "✖ $*" >&2; }
# Erfolgs-Box am Schluss: links gerahmt statt rechter Buendchen-Padding –
# so bricht nichts bei Umlauten/schmalem Terminal auseinander und die Box
# bleibt beim Kopieren (URLs/Befehle) sauber. Farben nur auf echtem TTY
# und nur ohne NO_COLOR/TERM=dumb (tee install.log bleibt ANSI-frei).
print_success(){
  local green='' bold='' cyan='' yellow='' reset=''
  if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
    green=$'\033[1;32m'; bold=$'\033[1m'; cyan=$'\033[1;36m'; yellow=$'\033[1;33m'; reset=$'\033[0m'
  fi
  local rule='────────────────────────────────────────────────────────────────────'
  local border="${green}│${reset}"
  printf '\n'
  printf '  %s┌%s%s\n' "$green" "$rule" "$reset"
  printf '  %s  %s✔  Motorrad-Routenplaner läuft!%s\n' "$border" "$green$bold" "$reset"
  printf '  %s     CT %s (%s) · IP %s · App-Ref %s\n' "$border" "$CTID" "$CT_HOSTNAME" "$IP" "$APP_REF"
  printf '  %s\n' "$border"
  printf '  %s  %sZUGRIFF%s\n' "$border" "$bold" "$reset"
  printf '  %s    Desktop   %shttp://%s:%s%s\n' "$border" "$cyan" "$IP" "$APP_PORT" "$reset"
  printf '  %s    Handy     %shttps://%s:%s/%s   (GPS)\n' "$border" "$cyan" "$IP" "$HTTPS_PORT" "$reset"
  printf '  %s              → Zertifikatswarnung bestätigen, dann ist GPS aktiv\n' "$border"
  printf '  %s\n' "$border"
  printf '  %s  %sVERWALTUNG%s\n' "$border" "$bold" "$reset"
  printf '  %s    Update      dieses Script erneut ausführen (idempotent)\n' "$border"
  printf '  %s    Zertifikat  pct exec %s -- cat /etc/caddy/motorrad.crt   (Handy-Import)\n' "$border" "$CTID"
  printf '  %s    Deinstall   pct stop %s && pct destroy %s\n' "$border" "$CTID" "$CTID"
  printf '  %s\n' "$border"
  printf '  %s  %s⚠  Keine Authentifizierung – nur im vertrauten LAN betreiben.%s\n' "$border" "$yellow" "$reset"
  printf '  %s     Direktport %s umgeht HTTPS (dort kein GPS im Browser).\n' "$border" "$APP_PORT"
  printf '  %s└%s%s\n' "$green" "$rule" "$reset"
  printf '\n'
}
die(){ local rc="${2:-$?}" loc=""; [[ $rc -ne 0 ]] || rc=1; loc="$(caller 0 2>/dev/null || true)"; msg_err "$1"; msg_err "Abbruch bei ${loc:-<unbekannt>} (Exit-Code $rc) – Diagnose: bash -x install/motorrad-routenplaner.sh 2>&1 | tee install.log (darin CONTACT_EMAIL anonymisieren, bevor du das Log teilst)"; exit 1; }
dump_diagnostics(){
  [[ -n "${CTID:-}" ]] || return 0
  pct status "$CTID" >/dev/null 2>&1 || return 0
  log "--- Diagnose motorrad-routenplaner (bounded) ---"
  pct exec "$CTID" -- systemctl status motorrad-routenplaner --no-pager 2>&1 | head -n 40 || true
  pct exec "$CTID" -- journalctl -u motorrad-routenplaner -n 50 --no-pager 2>&1 | tail -n 50 || true
  log "--- Diagnose caddy (bounded) ---"
  pct exec "$CTID" -- systemctl status caddy --no-pager 2>&1 | head -n 40 || true
  pct exec "$CTID" -- journalctl -u caddy -n 30 --no-pager 2>&1 | tail -n 30 || true
  log "--- curl app direkt ---"
  pct exec "$CTID" -- bash -c "set -o pipefail; curl -v --max-time 10 http://127.0.0.1:${APP_PORT}/api/health 2>&1 | head -n 30; echo \"curl-app-exit=\$?\"" || true
  log "--- curl via caddy ---"
  pct exec "$CTID" -- bash -c "set -o pipefail; curl -kv --max-time 10 https://127.0.0.1:${HTTPS_PORT}/api/health 2>&1 | head -n 30; echo \"curl-caddy-exit=\$?\"" || true
}
on_err(){
  local code=$?
  [[ $code -eq 0 ]] && return 0
  msg_err "Befehl fehlgeschlagen: $BASH_COMMAND (Zeile $LINENO, Code $code)"
  if [[ "$DIAG_ARMED" -eq 1 ]]; then dump_diagnostics; fi
}
trap on_err ERR
cleanup_tmp(){
  local f=""
  for f in "${TMPFILES[@]+"${TMPFILES[@]}"}"; do rm -f "$f"; done
}
trap cleanup_tmp EXIT
require_root(){ [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Als root auf dem Proxmox-Host ausführen."; }
require_pve(){ if ! command -v pct >/dev/null || ! command -v pveam >/dev/null; then die "pct/pveam nicht gefunden – auf Proxmox-Host ausführen."; fi; }
validate_int_range(){
  local name="$1" value="$2" min="$3" max="$4"
  [[ "$value" =~ ^[0-9]+$ ]] || die "$name='$value' ist keine ganze Zahl (Env-Override pruefen)."
  (( 10#$value >= min && 10#$value <= max )) || die "$name=$value ausserhalb des gueltigen Bereichs $min..$max."
}
validate_inputs(){
  [[ "$CT_HOSTNAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || die "CT_HOSTNAME='$CT_HOSTNAME' ist kein gueltiger Hostname."
  [[ -z "$CTID" ]] || validate_int_range CTID "$CTID" 100 999999
  validate_int_range CORES "$CORES" 1 64
  validate_int_range MEMORY_MB "$MEMORY_MB" 512 262144
  validate_int_range DISK_GB "$DISK_GB" 8 1024
  validate_int_range APP_PORT "$APP_PORT" 1 65535
  validate_int_range HTTPS_PORT "$HTTPS_PORT" 1 65535
  [[ "$APP_PORT" != "$HTTPS_PORT" ]] || die "APP_PORT und HTTPS_PORT duerfen nicht identisch sein (beide '$APP_PORT')."
  [[ "$BRIDGE" =~ ^[A-Za-z0-9_.-]+$ ]] || die "BRIDGE='$BRIDGE' ist kein gueltiger Bridge-Name."
  [[ "$APP_REF" =~ ^[A-Za-z0-9][A-Za-z0-9/_.\-]*$ ]] || die "APP_REF='$APP_REF' ist kein gueltiger Branch-/Tag-/SHA-Name."
  [[ "$INSTALL_REF" =~ ^[A-Za-z0-9][A-Za-z0-9/_.\-]*$ ]] || die "INSTALL_REF='$INSTALL_REF' ist kein gueltiger Branch-/Tag-/SHA-Name."
  ip link show "$BRIDGE" type bridge >/dev/null 2>&1 || die "Bridge '$BRIDGE' existiert auf diesem Host nicht ('ip link show type bridge' pruefen oder BRIDGE=<name> setzen)."
  if [[ -n "$CONTACT_EMAIL" ]]; then
    [[ "$CONTACT_EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || die "CONTACT_EMAIL='$CONTACT_EMAIL' ist keine gueltige E-Mail-Adresse."
    [[ "${CONTACT_EMAIL,,}" != *example.com* ]] || die "CONTACT_EMAIL darf kein example.com enthalten (Nominatim blockt 403)."
  fi
}
find_ctid_by_hostname(){
  local hn="$1" id h
  for id in $(pct list 2>/dev/null | tail -n +2 | awk '{print $1}'); do
    h="$(pct config "$id" 2>/dev/null | awk '/^hostname:/ {print $2}')"
    if [[ "$h" == "$hn" ]]; then echo "$id"; return 0; fi
  done
  return 1
}
resolve_ctid(){
  if [[ -n "$CTID" ]]; then
    CTID_EXPLICIT=1
    log "CTID=$CTID explizit gesetzt (Override gewinnt)"
  else
    local found=""
    found="$(find_ctid_by_hostname "$CT_HOSTNAME" || true)"
    if [[ -n "$found" ]]; then
      CTID="$found"
      log "CT $CTID mit Hostname $CT_HOSTNAME gefunden – Re-Use"
    else
      CTID="$(pvesh get /cluster/nextid)"
      log "Neue CTID=$CTID (kein CT mit Hostname $CT_HOSTNAME gefunden)"
    fi
  fi
}
# Doppellaeufe sperren: zwei Installer parallel (z.B. Terminal + SSH) zerlegen
# sich gegenseitig die node_modules, weil beide npm ci auf denselben Checkout
# loslassen. Lock liegt auf FD 9 und wird mit dem Prozess freigegeben.
if command -v flock >/dev/null 2>&1; then
  exec 9>/var/lock/motorrad-routenplaner.lock 2>/dev/null || exec 9>/tmp/motorrad-routenplaner.lock
  flock -n 9 || die "Installer laeuft bereits (Lock gehalten) – erst den anderen Lauf abwarten oder abbrechen, keine zwei Updates parallel."
fi
require_root; require_pve; validate_inputs
resolve_ctid
log "CTID=$CTID CT_HOSTNAME=$CT_HOSTNAME"
ensure_template(){
  pveam update >/dev/null
  # Host-Architektur hart filtern: der PVE9-Katalog listet amd64 UND arm64;
  # ein Template mit falscher Architektur erzeugt eine CT, deren /sbin/init
  # der Kernel nicht ausfuehren kann (Feldbefund: "Exec format error" beim Spawn).
  local host_arch=""
  case "$(uname -m)" in
    x86_64) host_arch="amd64" ;;
    aarch64|arm64) host_arch="arm64" ;;
    *) host_arch="$(uname -m)" ;;
  esac
  if [[ -n "$TEMPLATE" ]]; then
    case "$TEMPLATE" in
      *_amd64.*) [[ "$host_arch" == "amd64" ]] || die "TEMPLATE='$TEMPLATE' ist amd64, dieser Host ist $host_arch – falsche Architektur (CT wuerde mit 'Exec format error' beim Start sterben).";;
      *_arm64.*) [[ "$host_arch" == "arm64" ]] || die "TEMPLATE='$TEMPLATE' ist arm64, dieser Host ist $host_arch – falsche Architektur (CT wuerde mit 'Exec format error' beim Start sterben).";;
    esac
  fi
  if [[ -n "$TEMPLATE" ]] && pveam list "$TEMPLATE_STORE" 2>/dev/null | grep -qF -- "$TEMPLATE"; then
    msg_ok "Template bereit ($TEMPLATE_STORE:$TEMPLATE)"
    return 0
  fi
  if [[ -z "$TEMPLATE" ]]; then
    # Template-Name folgt der PVE-Version (PVE 9 -> debian-13, PVE 8 -> debian-12);
    # SOURCE: PVE-Admin-Guide, Tabelle "Proxmox VE Version / Debian Version"
    # (https://pve.proxmox.com/pve-docs/pve-admin-guide.html). Explizit gesetztes
    # TEMPLATE wird nie durch einen Fallback ueberschrieben.
    local pve_major="" template_prefix=""
    pve_major="$(pveversion 2>/dev/null | sed -n 's/.*pve-manager\/\([0-9][0-9]*\).*/\1/p' || true)"
    case "$pve_major" in
      9) template_prefix="debian-13-standard" ;;
      8) template_prefix="debian-12-standard" ;;
      *) template_prefix="debian-standard" ;;
    esac
    log "Suche aktuelles $template_prefix Template fuer $host_arch (pveam available --section system)"
    TEMPLATE="$(pveam available --section system 2>/dev/null | grep "$template_prefix" | grep -E "_${host_arch}\." | tail -1 | awk '{print $2}' || true)"
    [[ -n "$TEMPLATE" ]] || die "Kein $template_prefix Template fuer Architektur $host_arch im Katalog gefunden ('pveam available --section system' pruefen oder TEMPLATE=<name> TEMPLATE_STORE=<store> setzen)."
    log "Template gewählt: $TEMPLATE"
  else
    log "Template $TEMPLATE noch nicht lokal vorhanden – versuche Download direkt"
  fi
  storage_supports_content "$TEMPLATE_STORE" vztmpl || die "Storage '$TEMPLATE_STORE' unterstuetzt Content-Typ 'vztmpl' nicht ('pvesh get /storage/$TEMPLATE_STORE' pruefen oder TEMPLATE_STORE=<store> setzen)."
  pveam download "$TEMPLATE_STORE" "$TEMPLATE" || die "Template-Download fehlgeschlagen. Hinweis: TEMPLATE=<name> TEMPLATE_STORE=<store> setzen (z.B. TEMPLATE=$TEMPLATE TEMPLATE_STORE=$TEMPLATE_STORE)"
  msg_ok "Template bereit ($TEMPLATE_STORE:$TEMPLATE)"
}
storage_supports_content(){
  # $1=Storage, $2=Content-Typ (z.B. rootdir, vztmpl). Leerer Content-Wert in
  # 'pvesh get /storage/<id>' bedeutet PVE-Default (enthaelt rootdir+vztmpl) -> unterstuetzt.
  local content=""
  content="$(pvesh get "/storage/$1" 2>/dev/null | awk -F': *' '$1=="content"{print $2; exit}' || true)"
  [[ -z "$content" || ",$content," == *",$2,"* ]]
}
ensure_storage(){
  if pvesm status 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$STORAGE"; then
    storage_supports_content "$STORAGE" rootdir || die "Storage '$STORAGE' existiert, unterstuetzt aber Content-Typ 'rootdir' nicht ('pvesh get /storage/$STORAGE' pruefen oder STORAGE=<store> setzen)."
    msg_ok "Storage bereit ($STORAGE)"
    return 0
  fi
  log "Storage $STORAGE nicht in 'pvesm status' – suche Fallback (erster dir/lvm-Store mit Platz und rootdir-Content)"
  local fallback="" cand=""
  while read -r cand; do
    if storage_supports_content "$cand" rootdir; then fallback="$cand"; break; fi
  done < <(pvesm status 2>/dev/null | awk 'NR>1 && ($2=="dir" || $2=="lvm" || $2=="lvmthin" || $2=="zfspool") && $6>0 {print $1}')
  if [[ -n "$fallback" ]]; then
    log "Fallback-Storage: $fallback (Hinweis: STORAGE=<store> setzt Override, z.B. STORAGE=$STORAGE)"
    STORAGE="$fallback"
    msg_ok "Storage bereit ($STORAGE via Fallback)"
  else
    die "Storage $STORAGE nicht gefunden und kein Fallback mit rootdir-Content verfuegbar. Hinweis: 'pvesm status' pruefen und STORAGE=<store> setzen."
  fi
}
ct_ip(){
  local dev=""
  dev="$(pct exec "$CTID" -- ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' || true)"
  [[ -n "$dev" ]] || dev="eth0"
  pct exec "$CTID" -- ip -4 -o addr show dev "$dev" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1
}
wait_until(){
  # wait_until <Name> <Timeout[s]> <Test-Kommando...>: pollt alle 5s bis Erfolg/Timeout.
  local name="$1" timeout_s="$2"; shift 2
  local waited=0
  while ! "$@" >/dev/null 2>&1; do
    if [[ $waited -ge $timeout_s ]]; then msg_err "$name nicht bereit nach ${timeout_s}s (Timeout)."; return 1; fi
    sleep 5; waited=$((waited+5))
  done
  return 0
}
CT_IP_CANDIDATE=""
_ct_ip_ready(){ CT_IP_CANDIDATE="$(ct_ip || true)"; [[ -n "$CT_IP_CANDIDATE" ]]; }
_services_active(){ pct exec "$CTID" -- systemctl is-active --quiet caddy && pct exec "$CTID" -- systemctl is-active --quiet motorrad-routenplaner; }
wait_for_ip(){
  if wait_until "CT-IP" 60 _ct_ip_ready; then echo "$CT_IP_CANDIDATE"; return 0; fi
  msg_err "Keine CT-IP nach 60s (DHCP?). Ausgabe von 'pct exec $CTID -- ip a':"
  pct exec "$CTID" -- ip a 2>&1 || true
  die "Keine CT-IP gefunden (DHCP?)."
}
# C1: Datei beschaffen – lokaler Checkout gewinnt, sonst Fetch vom RAW_BASE (One-liner-Modus).
fetch_to_tmp(){
  local src="$1" dest="$2"
  if [[ -f "install/$src" ]]; then
    cp "install/$src" "$dest"
    log "Nutze lokale Datei install/$src"
  else
    log "Keine lokale Datei install/$src – lade $RAW_BASE/$src"
    wget -q --timeout=30 --tries=3 -O "$dest" "$RAW_BASE/$src" || { local code=$?; die "Download fehlgeschlagen (Exit $code): $RAW_BASE/$src"; }
  fi
}
ensure_ct_features(){
  # Debian-13/systemd auf PVE9 (v.a. ARM): keyctl noetig, damit die CT ueberhaupt spawnt
  # (Feldbefund ProxSmartHome); nesting noetig, damit systemd DynamicUser-Namespaces
  # (userns_create) nicht von AppArmor denied werden. Vorhandene Features bleiben erhalten.
  local existing="" merged="" kept=""
  existing="$(pct config "$CTID" 2>/dev/null | awk '/^features:/ {print $2}')"
  if [[ ",$existing," == *",nesting=1,"* && ",$existing," == *",keyctl=1,"* ]]; then return 0; fi
  kept="$(printf '%s' "$existing" | sed -E 's/(^|,)(nesting|keyctl)=[^,]+//g; s/,,+/ ,/g; s/^,//; s/,$//; s/ ,/,/g')"
  merged="${kept:+$kept,}nesting=1,keyctl=1"
  pct set "$CTID" --features "$merged" || die "CT-Features '$merged' liessen sich nicht setzen ('pct set $CTID --features $merged' manuell pruefen)."
  log "CT-Features ergaenzt: $merged"
}
create_or_reuse_ct(){
  local existing_hostname="" ct_exists=0 attempts=0
  while :; do
    if pct status "$CTID" >/dev/null 2>&1; then
      existing_hostname="$(pct config "$CTID" 2>/dev/null | awk '/^hostname:/ {print $2}')"
      if [[ "$existing_hostname" == "$CT_HOSTNAME" || "${FORCE_REUSE:-0}" == "1" ]]; then
        msg_ok "CT $CTID existiert – Re-Use (Update-Pfad)"
        ct_exists=1
        break
      fi
      # Belegte ID: bei explizit gesetzter CTID hart abbrechen (Fund-1-Guard),
      # bei automatisch aufgeloester ID einfach eine neue freie ID ziehen (Race zwischen nextid und create).
      if [[ $CTID_EXPLICIT -eq 1 || $attempts -ge 5 ]]; then
        die "CTID $CTID gehoert zu Hostname '${existing_hostname:-<keiner>}' statt '$CT_HOSTNAME' – anderes CTID waehlen oder FORCE_REUSE=1 gezielt setzen."
      fi
      attempts=$((attempts+1))
      log "CTID $CTID inzwischen belegt (Hostname '${existing_hostname:-<keiner>}') – waehle neue freie ID (Versuch $attempts/5)"
      CTID="$(pvesh get /cluster/nextid)"
      log "Neue CTID=$CTID (Re-Resolve)"
      continue
    fi
    break
  done
  if [[ $ct_exists -eq 0 ]]; then
    ensure_template
    pct create "$CTID" "${TEMPLATE_STORE}:vztmpl/${TEMPLATE}" \
      --hostname "$CT_HOSTNAME" --cores "$CORES" --memory "$MEMORY_MB" \
      --rootfs "${STORAGE}:${DISK_GB}" --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp" \
      --features nesting=1,keyctl=1 --unprivileged 1 --onboot 1
    msg_ok "CT $CTID erstellt ($CT_HOSTNAME, ${CORES}vCPU/${MEMORY_MB}MB/${DISK_GB}GB)"
  fi
  ensure_ct_features
  if pct status "$CTID" 2>/dev/null | grep -q "status: running"; then
    log "CT $CTID laeuft bereits"
  else
    local start_rc=0
    pct start "$CTID" || start_rc=$?
    if [[ $start_rc -ne 0 ]]; then
      msg_err "CT $CTID liess sich nicht starten (pct start Exit-Code $start_rc) – Host-Diagnose (bounded, fuer Support/Forum mitposten):"
      log "--- pct config $CTID ---"; pct config "$CTID" 2>&1 | head -n 40 || true
      log "--- pct list (laufen andere CTs?) ---"; pct list 2>&1 | head -n 30 || true
      log "--- journalctl -u pve-guests ---"; journalctl -u pve-guests -n 40 --no-pager 2>/dev/null | tail -n 40 || true
      log "--- dmesg (ungefiltertes Tail + apparmor/lxc/audit/oom/cgroup) ---"
      dmesg 2>/dev/null | grep -iE 'apparmor|lxc|audit|oom|cgroup' | tail -n 20 || true
      dmesg 2>/dev/null | tail -n 25 || true
      log "--- pct start --debug (exakte LXC-Spawn-Fehlerzeile; PVE-Doku 11.9.2) ---"
      pct start "$CTID" --debug 2>&1 | tail -n 80 || true
      log "--- lxc.log der CT (falls vorhanden) ---"
      tail -n 80 "/var/log/lxc/$CTID/lxc.log" 2>/dev/null || echo "(keine /var/log/lxc/$CTID/lxc.log – PVE schreibt sie nur mit --debug)"
      die "CT $CTID liess sich nicht starten (siehe Host-Diagnose oben – haeufig cgroup/AppArmor/keyctl des Host-Kernels, v.a. auf ARM). Re-Run nach Host-Fix uebernimmt dieselbe CT." "$start_rc"
    fi
  fi
  IP="$(wait_for_ip)"
  log "CT-IP=$IP"
}
setup_app_in_ct(){
  if [[ -z "$CONTACT_EMAIL" && -t 0 ]]; then
    if [[ -t 1 ]] && command -v whiptail >/dev/null 2>&1; then
      if ! CONTACT_EMAIL="$(whiptail --title "Motorrad-Routenplaner" --inputbox "CONTACT_EMAIL (echte Mail fuer Nominatim):" 10 70 "" 3>&1 1>&2 2>&3)"; then
        die "Setup abgebrochen (whiptail Cancel/ESC): CONTACT_EMAIL per Env setzen, z.B. CONTACT_EMAIL=du@beispiel.de $0"
      fi
    else
      read -rp "CONTACT_EMAIL (echte Mail für Nominatim): " CONTACT_EMAIL
    fi
  fi
  [[ -n "$CONTACT_EMAIL" ]] || die "CONTACT_EMAIL fehlt. Z.B. CONTACT_EMAIL=du@beispiel.de $0"
  [[ "$CONTACT_EMAIL" != *example.com* ]] || die "CONTACT_EMAIL darf kein example.com enthalten (Nominatim blockt 403)."
  [[ "$CONTACT_EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || die "CONTACT_EMAIL='$CONTACT_EMAIL' ist keine gueltige E-Mail-Adresse."
  pct exec "$CTID" -- bash -es <<EOF
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8
apt-get update && apt-get install -y git curl ca-certificates iproute2
if ! command -v node >/dev/null || ! node -v | grep -q "v22"; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
id -u motorrad >/dev/null 2>&1 || useradd --system --home /opt/motorrad-routenplaner --shell /usr/sbin/nologin motorrad
if [[ -d /opt/motorrad-routenplaner/.git ]]; then
  if [[ -n "$(git -C /opt/motorrad-routenplaner status --porcelain)" ]]; then echo "LOKALE AENDERUNGEN im CT-Checkout (/opt/motorrad-routenplaner) – Update abgebrochen, erst sichern/zuruecksetzen."; git -C /opt/motorrad-routenplaner status --short; exit 1; fi
  # Remote-URL aus REPO setzen: die beim ersten Clone eingetragene URL (Upstream)
  # wuerde einen REPO-Override beim Update sonst ignorieren (Fork/App-Ref nie geholt).
  git -C /opt/motorrad-routenplaner remote set-url origin "https://github.com/$REPO.git"
  git -C /opt/motorrad-routenplaner fetch --depth 1 origin "$APP_REF" && git -C /opt/motorrad-routenplaner checkout FETCH_HEAD
else git clone --depth 1 --branch "$APP_REF" "https://github.com/$REPO.git" /opt/motorrad-routenplaner; fi
# Platte ist knapp (8-GB-CTs liefen voll: npm-Cache + apt-Archive): aufräumen, Stand loggen.
df -h / | tail -n 1
apt-get clean
journalctl --vacuum-size=100M 2>/dev/null || true
cd /opt/motorrad-routenplaner && npm ci && npm run build
# Build-Artefakte hart prüfen – kein stilles Weiterlaufen bei halbem Build (ENOSPC!).
[[ -f backend/dist/index.js && -f frontend/dist/index.html ]] || { echo "BUILD-ARTEFAKTE FEHLEN (backend/dist/index.js, frontend/dist/index.html) – Platte voll? Siehe df oben."; df -h /; exit 1; }
npm cache clean --force 2>/dev/null || true
if grep -q "127.0.0.1" backend/dist/index.js; then sed -i 's/127\.0\.0\.1/0.0.0.0/g' backend/dist/index.js; echo "Bind-Patch 0.0.0.0 angewendet"; fi
grep -q "0\.0\.0\.0" backend/dist/index.js || { echo "BIND-PATCH NICHT ANGEWENDET – Upstream-Listen-Host geaendert? App wuerde nur auf 127.0.0.1 lauschen."; exit 1; }
cat > /opt/motorrad-routenplaner/backend/.env <<ENVEOF
PORT="$APP_PORT"
BROUTER_URL="$BROUTER_URL"
OVERPASS_URL=https://overpass-api.de/api/interpreter
NOMINATIM_URL=https://nominatim.openstreetmap.org
AUTOBAHN_URL=https://verkehr.autobahn.de/o/autobahn
CONTACT_EMAIL="$CONTACT_EMAIL"
ENVEOF
chown motorrad:motorrad /opt/motorrad-routenplaner/backend/.env
chmod 600 /opt/motorrad-routenplaner/backend/.env
EOF
  msg_ok "App gebaut + .env geschrieben"
}
setup_services(){
  DIAG_ARMED=1
  local svc_tmp caddy_tmp caddy_gen fb_tmp
  svc_tmp="$(mktemp)"; caddy_tmp="$(mktemp)"; caddy_gen="$(mktemp)"; fb_tmp="$(mktemp)"
  TMPFILES+=("$svc_tmp" "$caddy_tmp" "$caddy_gen" "$fb_tmp")
  fetch_to_tmp "motorrad-routenplaner.service" "$svc_tmp"
  fetch_to_tmp "Caddyfile" "$caddy_tmp"
  fetch_to_tmp "caddy-fallback.service" "$fb_tmp"
  sed -e "s/:443/:${HTTPS_PORT}/" -e "s/127\.0\.0\.1:8080/127.0.0.1:${APP_PORT}/" "$caddy_tmp" > "$caddy_gen"
  if [[ "$HTTPS_PORT" != "443" ]]; then
    sed -i "s#https://{http.request.host}{uri}#https://{http.request.host}:${HTTPS_PORT}{uri}#" "$caddy_gen"
  fi
  pct push "$CTID" "$svc_tmp" /etc/systemd/system/motorrad-routenplaner.service
  rm -f "$svc_tmp"
  pct push "$CTID" "$fb_tmp" /tmp/caddy-fallback.service
  rm -f "$fb_tmp"
  # Caddy-Installation: Cloudsmith liefert 402 (Heartbleed der Paketquelle ist tot),
  # daher Distro-Paket bevorzugen, GitHub-Release als Fallback.
  pct exec "$CTID" -- env CADDY_VER=2.11.7 bash -es <<'CTYEOF'
export LANG=C.UTF-8 LC_ALL=C.UTF-8
rm -f /etc/apt/sources.list.d/caddy-stable.list /etc/apt/sources.list.d/caddy-testing.list
apt-get update
if apt-cache show caddy 2>/dev/null | grep -q '^Package: caddy'; then
  apt-get install -y caddy
else
  case "$(uname -m)" in
    x86_64) CADDY_ARCH=amd64 ;;
    aarch64|arm64) CADDY_ARCH=arm64 ;;
    *) echo "Nicht unterstuetzte Architektur: $(uname -m)"; exit 1 ;;
  esac
  CADDY_ASSET="caddy_${CADDY_VER}_linux_${CADDY_ARCH}.tar.gz"
  echo "Caddy nicht in Distro-Quellen – Fallback GitHub-Release v${CADDY_VER} (${CADDY_ASSET}, SHA-256-geprueft)"
  cd /tmp || exit 1
  curl -fsSL -o "$CADDY_ASSET" "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VER}/${CADDY_ASSET}"
  curl -fsSL -o caddy_checksums.txt "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VER}/caddy_${CADDY_VER}_checksums.txt"
  grep -F -- "$CADDY_ASSET" caddy_checksums.txt > caddy_verify.txt
  sha256sum -c caddy_verify.txt
  tar -xzf "$CADDY_ASSET" caddy
  install -m 0755 caddy /usr/bin/caddy
  rm -f "$CADDY_ASSET" caddy_checksums.txt caddy_verify.txt caddy
  id -u caddy >/dev/null 2>&1 || useradd --system --home /var/lib/caddy --shell /usr/sbin/nologin caddy
  mkdir -p /etc/caddy /var/lib/caddy
  chown caddy:caddy /etc/caddy /var/lib/caddy
  cp /tmp/caddy-fallback.service /lib/systemd/system/caddy.service
fi
CTYEOF
  pct exec "$CTID" -- bash -ec "cp -n /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak 2>/dev/null || true"
  pct push "$CTID" "$caddy_gen" /etc/caddy/Caddyfile
  rm -f "$caddy_tmp" "$caddy_gen"
  # Eigenes TLS-Zertifikat (deterministisch, inkl. IP-SANs) statt `tls internal`:
  # Caddy stellt ohne konfigurierten Hostnamen kein Zertifikat aus (Handshake
  # Fehler 35), on-demand wäre DHCP-fragil. Regenerieren nur bei IP-Wechsel.
  # Caddy läuft als User caddy (Debian-Unit) – Key/Cert müssen ihm gehören,
  # sonst startet der Service nicht (nur validate läuft als root und passiert).
  pct exec "$CTID" -- env CT_IP="$IP" bash -es <<'CERTEOF'
export LANG=C.UTF-8 LC_ALL=C.UTF-8
apt-get install -y openssl
id -u caddy >/dev/null 2>&1 || useradd --system --home /var/lib/caddy --shell /usr/sbin/nologin caddy
if ! openssl x509 -in /etc/caddy/motorrad.crt -noout -text 2>/dev/null | grep -Eq "IP Address:${CT_IP}([^0-9.]|$)"; then
  # openssl-Punktfolge (.+...+) beim Schluessel-Erzeugen ins Logfile lenken,
  # statt die Erfolgsmeldung zu begraben – Fehlerfall zeigt ihn trotzdem.
  if ! openssl req -x509 -nodes -days 3650 -newkey rsa:2048 -keyout /etc/caddy/motorrad.key -out /etc/caddy/motorrad.crt -subj '/CN=motorrad-routenplaner' -addext "subjectAltName=IP:${CT_IP},IP:127.0.0.1,DNS:motorrad-routenplaner" 2>/tmp/openssl-req.log; then
    cat /tmp/openssl-req.log; exit 1
  fi
  rm -f /tmp/openssl-req.log
  echo "TLS-Zertifikat (10J, SANs ${CT_IP}/127.0.0.1) erzeugt"
else
  echo "TLS-Zertifikat passt zur IP ${CT_IP}"
fi
chown caddy:caddy /etc/caddy/motorrad.key /etc/caddy/motorrad.crt
chmod 600 /etc/caddy/motorrad.key
chmod 644 /etc/caddy/motorrad.crt
CERTEOF
  pct exec "$CTID" -- env APP_PORT="$APP_PORT" HTTPS_PORT="$HTTPS_PORT" bash -es <<'FWEOF'
if command -v ufw >/dev/null && ! ufw allow "80,${HTTPS_PORT},${APP_PORT}/tcp"; then
  echo "ufw-Regel fehlgeschlagen – Firewall bleibt unveraendert (Warnung, kein Abbruch)."
fi
if ! iptables -C INPUT -p tcp --dport "${APP_PORT}" -j ACCEPT 2>/dev/null; then
  iptables -I INPUT -p tcp --dport "${APP_PORT}" -j ACCEPT 2>/dev/null || echo "iptables-Regel fehlgeschlagen (Warnung, kein Abbruch)."
fi
FWEOF
  # Restart statt Reload: nach Paketwechsel (z.B. 2.11->2.6) spricht das neue
  # caddy-Binary ggf. gegen die Admin-API des alten Prozesses – Restart umgeht
  # das robust, danach Poll auf active statt festem sleep.
  pct exec "$CTID" -- bash -es <<'SVCEOF'
export LANG=C.UTF-8 LC_ALL=C.UTF-8
systemctl daemon-reload
systemctl enable --now motorrad-routenplaner
systemctl enable caddy
# validate-Ausgabe (8 INFO/WARN-Zeilen) nur im Fehlerfall zeigen – sonst
# beerdigt sie die eigentliche Erfolgsmeldung am Ende des Laufs.
if ! caddy validate --config /etc/caddy/Caddyfile >/tmp/caddy-validate.log 2>&1; then
  echo "Caddy-Konfiguration ungültig:"; cat /tmp/caddy-validate.log; exit 1
fi
rm -f /tmp/caddy-validate.log
echo "Caddy-Konfiguration gültig"
systemctl restart caddy
SVCEOF
  wait_until "Services caddy+motorrad-routenplaner" 60 _services_active || die "Services nach Start nicht 'active' – Diagnose: pct exec $CTID -- systemctl status caddy motorrad-routenplaner"
  msg_ok "Services laufen"
}
_health_both_ready(){
  pct exec "$CTID" -- bash -c "curl -fsS --max-time 10 http://127.0.0.1:${APP_PORT}/api/health | grep -q '\"ok\":true'" >/dev/null 2>&1 || return 1
  pct exec "$CTID" -- bash -c "curl -fkSs --max-time 10 https://127.0.0.1:${HTTPS_PORT}/api/health | grep -q '\"ok\":true'" >/dev/null 2>&1
}
verify_and_print(){
  DIAG_ARMED=1
  # Backend braucht nach Start einige Sekunden (Profile laden), Caddy ggf.
  # ebenfalls – daher Polling statt einzelnem Curl (Timeout zaehlt Schlafzeit, zzgl. Curl-Laufzeiten).
  if ! wait_until "Health-Checks App+Caddy" 180 _health_both_ready; then
    msg_err "Verify fehlgeschlagen (App- und/oder Caddy-Health nicht ok)"
    dump_diagnostics
    die "Verify fehlgeschlagen – Diagnose oben."
  fi
  IP="$(ct_ip || true)"; [[ -n "${IP:-}" ]] || { dump_diagnostics; die "Keine CT-IP gefunden (DHCP?). Logs: pct exec $CTID -- ip a"; }
  # Externer Bind-Check: App muss ueber die CT-IP (eth0) erreichbar sein, nicht nur via Loopback.
  if ! pct exec "$CTID" -- bash -c "curl -fsS --max-time 10 http://$IP:${APP_PORT}/api/health" >/dev/null 2>&1; then
    dump_diagnostics
    die "App nicht ueber CT-IP $IP:$APP_PORT erreichbar – Bind nicht auf 0.0.0.0? (Upstream-Listen-Host geprueft, siehe Build-Log)"
  fi
  msg_ok "Services laufen, Health-Checks grün"
  print_success
}
ensure_storage
create_or_reuse_ct
setup_app_in_ct
setup_services
verify_and_print
