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
BRANCH="${BRANCH:-main}"
INSTALL_REPO="${INSTALL_REPO:-HatchetMan111/MotorradRoutenPlan-Proxmox}"
INSTALL_BRANCH="${INSTALL_BRANCH:-main}"
BROUTER_URL="${BROUTER_URL:-https://brouter.de/brouter}"
CONTACT_EMAIL="${CONTACT_EMAIL:-}"
RAW_BASE="https://raw.githubusercontent.com/${INSTALL_REPO}/${INSTALL_BRANCH}/install"
DIAG_ARMED=0
log(){ printf '%s %s\n' "[$(date +%H:%M:%S)]" "$*"; }
msg_ok(){ log "✔ $*"; }
msg_err(){ log "✖ $*" >&2; }
die(){ msg_err "$*"; msg_err "Fehler in Zeile ${BASH_LINENO[0]}, Exit-Code $? – bei Bedarf: bash -x install/motorrad-routenplaner.sh 2>&1 | tee install.log"; exit 1; }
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
require_root(){ [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Als root auf dem Proxmox-Host ausführen."; }
require_pve(){ command -v pct >/dev/null && command -v pveam >/dev/null || die "pct/pveam nicht gefunden – auf Proxmox-Host ausführen."; }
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
require_root; require_pve; validate_inputs
resolve_ctid
log "CTID=$CTID CT_HOSTNAME=$CT_HOSTNAME"
ensure_template(){
  pveam update >/dev/null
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
    log "Suche aktuelles $template_prefix Template (pveam available --section system)"
    TEMPLATE="$(pveam available --section system 2>/dev/null | grep "$template_prefix" | tail -1 | awk '{print $2}' || true)"
    [[ -n "$TEMPLATE" ]] || die "Kein $template_prefix Template im 'pveam available'-Katalog gefunden. Hinweis: TEMPLATE=<name> TEMPLATE_STORE=<store> setzen."
    log "Template gewählt: $TEMPLATE"
  else
    log "Template $TEMPLATE noch nicht lokal vorhanden – versuche Download direkt"
  fi
  pveam download "$TEMPLATE_STORE" "$TEMPLATE" || die "Template-Download fehlgeschlagen. Hinweis: TEMPLATE=<name> TEMPLATE_STORE=<store> setzen (z.B. TEMPLATE=$TEMPLATE TEMPLATE_STORE=$TEMPLATE_STORE)"
  msg_ok "Template bereit ($TEMPLATE_STORE:$TEMPLATE)"
}
ensure_storage(){
  if pvesm status 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$STORAGE"; then
    msg_ok "Storage bereit ($STORAGE)"
    return 0
  fi
  log "Storage $STORAGE nicht in 'pvesm status' – suche Fallback (erster aktiver dir/lvm Store mit Platz)"
  local fallback=""
  fallback="$(pvesm status 2>/dev/null | awk 'NR>1 && ($2=="dir" || $2=="lvm" || $2=="lvmthin" || $2=="zfspool") && $6>0 {print $1; exit}')"
  if [[ -n "$fallback" ]]; then
    log "Fallback-Storage: $fallback (Hinweis: STORAGE=<store> setzt Override, z.B. STORAGE=$STORAGE)"
    STORAGE="$fallback"
    msg_ok "Storage bereit ($STORAGE via Fallback)"
  else
    die "Storage $STORAGE nicht gefunden und kein Fallback verfügbar. Hinweis: 'pvesm status' prüfen und STORAGE=<store> setzen."
  fi
}
ct_ip(){ pct exec "$CTID" -- ip -4 -o addr show dev eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1; }
wait_for_ip(){
  local ip=""
  for _ in $(seq 1 12); do
    ip="$(ct_ip || true)"
    if [[ -n "$ip" ]]; then echo "$ip"; return 0; fi
    sleep 5
  done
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
    wget -qO "$dest" "$RAW_BASE/$src" || { local code=$?; die "Download fehlgeschlagen (Exit $code): $RAW_BASE/$src"; }
  fi
}
create_or_reuse_ct(){
  if pct status "$CTID" >/dev/null 2>&1; then
    local existing_hostname=""
    existing_hostname="$(pct config "$CTID" 2>/dev/null | awk '/^hostname:/ {print $2}')"
    if [[ "$existing_hostname" != "$CT_HOSTNAME" && "${FORCE_REUSE:-0}" != "1" ]]; then
      die "CTID $CTID gehoert zu Hostname '${existing_hostname:-<keiner>}' statt '$CT_HOSTNAME' – anderes CTID waehlen oder FORCE_REUSE=1 gezielt setzen."
    fi
    msg_ok "CT $CTID existiert – Re-Use (Update-Pfad)"
  else
    pct create "$CTID" "${TEMPLATE_STORE}:vztmpl/${TEMPLATE}" \
      --hostname "$CT_HOSTNAME" --cores "$CORES" --memory "$MEMORY_MB" \
      --rootfs "${STORAGE}:${DISK_GB}" --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp" \
      --unprivileged 1 --onboot 1 --start 1
    msg_ok "CT $CTID erstellt ($CT_HOSTNAME, ${CORES}vCPU/${MEMORY_MB}MB/${DISK_GB}GB)"
  fi
  pct start "$CTID" 2>/dev/null || true
  IP="$(wait_for_ip)"
  log "CT-IP=$IP"
}
setup_app_in_ct(){
  if [[ -z "$CONTACT_EMAIL" && -t 0 ]]; then read -rp "CONTACT_EMAIL (echte Mail für Nominatim): " CONTACT_EMAIL; fi
  [[ -n "$CONTACT_EMAIL" ]] || die "CONTACT_EMAIL fehlt. Z.B. CONTACT_EMAIL=du@beispiel.de $0"
  [[ "$CONTACT_EMAIL" != *example.com* ]] || die "CONTACT_EMAIL darf kein example.com enthalten (Nominatim blockt 403)."
  pct exec "$CTID" -- bash -es <<EOF
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update && apt-get install -y git curl ca-certificates iproute2
if ! command -v node >/dev/null || ! node -v | grep -q "v22"; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
if [[ -d /opt/motorrad-routenplaner/.git ]]; then git -C /opt/motorrad-routenplaner fetch origin && git -C /opt/motorrad-routenplaner checkout "$BRANCH" && git -C /opt/motorrad-routenplaner pull --ff-only
else git clone -b "$BRANCH" "https://github.com/$REPO.git" /opt/motorrad-routenplaner; fi
# Platte ist knapp (8-GB-CTs liefen voll: npm-Cache + apt-Archive): aufräumen, Stand loggen.
df -h / | tail -n 1
apt-get clean
npm cache clean --force 2>/dev/null || true
journalctl --vacuum-size=100M 2>/dev/null || true
cd /opt/motorrad-routenplaner && npm ci && npm run build
# Build-Artefakte hart prüfen – kein stilles Weiterlaufen bei halbem Build (ENOSPC!).
[[ -f backend/dist/index.js && -f frontend/dist/index.html ]] || { echo "BUILD-ARTEFAKTE FEHLEN (backend/dist/index.js, frontend/dist/index.html) – Platte voll? Siehe df oben."; df -h /; exit 1; }
if grep -q "127.0.0.1" backend/dist/index.js; then sed -i 's/127\.0\.0\.1/0.0.0.0/g' backend/dist/index.js; echo "Bind-Patch 0.0.0.0 angewendet"; fi
cat > /opt/motorrad-routenplaner/backend/.env <<ENVEOF
PORT="$APP_PORT"
BROUTER_URL="$BROUTER_URL"
OVERPASS_URL=https://overpass-api.de/api/interpreter
NOMINATIM_URL=https://nominatim.openstreetmap.org
AUTOBAHN_URL=https://verkehr.autobahn.de/o/autobahn
CONTACT_EMAIL="$CONTACT_EMAIL"
ENVEOF
EOF
  msg_ok "App gebaut + .env geschrieben"
}
setup_services(){
  DIAG_ARMED=1
  local svc_tmp caddy_tmp caddy_gen fb_tmp
  svc_tmp="$(mktemp)"; caddy_tmp="$(mktemp)"; caddy_gen="$(mktemp)"; fb_tmp="$(mktemp)"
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
  pct exec "$CTID" -- bash -ec "rm -f /etc/apt/sources.list.d/caddy-stable.list /etc/apt/sources.list.d/caddy-testing.list; apt-get update; if apt-cache show caddy 2>/dev/null | grep -q '^Package: caddy'; then apt-get install -y caddy; else CADDY_VER='2.11.7'; echo \"Caddy nicht in Distro-Quellen – Fallback GitHub-Release v\$CADDY_VER\"; cd /tmp; curl -fsSL -o caddy.tgz \"https://github.com/caddyserver/caddy/releases/download/v\$CADDY_VER/caddy_\${CADDY_VER}_linux_amd64.tar.gz\"; tar -xzf caddy.tgz caddy; install -m 0755 caddy /usr/bin/caddy; rm -f caddy.tgz; id -u caddy >/dev/null 2>&1 || useradd --system --home /var/lib/caddy --shell /usr/sbin/nologin caddy; mkdir -p /etc/caddy /var/lib/caddy; chown caddy:caddy /etc/caddy /var/lib/caddy; cp /tmp/caddy-fallback.service /lib/systemd/system/caddy.service; fi"
  pct exec "$CTID" -- bash -ec "cp -n /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak 2>/dev/null || true"
  pct push "$CTID" "$caddy_gen" /etc/caddy/Caddyfile
  rm -f "$caddy_tmp" "$caddy_gen"
  # Eigenes TLS-Zertifikat (deterministisch, inkl. IP-SANs) statt `tls internal`:
  # Caddy stellt ohne konfigurierten Hostnamen kein Zertifikat aus (Handshake
  # Fehler 35), on-demand wäre DHCP-fragil. Regenerieren nur bei IP-Wechsel.
  # Caddy läuft als User caddy (Debian-Unit) – Key/Cert müssen ihm gehören,
  # sonst startet der Service nicht (nur validate läuft als root und passiert).
  pct exec "$CTID" -- bash -ec "apt-get install -y openssl; id -u caddy >/dev/null 2>&1 || useradd --system --home /var/lib/caddy --shell /usr/sbin/nologin caddy; if ! openssl x509 -in /etc/caddy/motorrad.crt -noout -text 2>/dev/null | grep -Eq 'IP Address:${IP}([^0-9.]|\$)'; then openssl req -x509 -nodes -days 3650 -newkey rsa:2048 -keyout /etc/caddy/motorrad.key -out /etc/caddy/motorrad.crt -subj '/CN=motorrad-routenplaner' -addext 'subjectAltName=IP:${IP},IP:127.0.0.1,DNS:motorrad-routenplaner' && echo 'TLS-Zertifikat (10J, SANs ${IP}/127.0.0.1) erzeugt'; else echo 'TLS-Zertifikat passt zur IP ${IP}'; fi; chown caddy:caddy /etc/caddy/motorrad.key /etc/caddy/motorrad.crt && chmod 600 /etc/caddy/motorrad.key && chmod 644 /etc/caddy/motorrad.crt"
  pct exec "$CTID" -- bash -ec "(command -v ufw >/dev/null && ufw allow 80,${HTTPS_PORT},${APP_PORT}/tcp || true); (iptables -C INPUT -p tcp --dport ${APP_PORT} -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport ${APP_PORT} -j ACCEPT 2>/dev/null || true)"
  # Restart statt Reload: nach Paketwechsel (z.B. 2.11->2.6) spricht das neue
  # caddy-Binary ggf. gegen die Admin-API des alten Prozesses – Restart umgeht
  # das robust, danach Poll auf active statt festem sleep.
  pct exec "$CTID" -- bash -ec "systemctl daemon-reload && systemctl enable --now motorrad-routenplaner && systemctl enable caddy && caddy validate --config /etc/caddy/Caddyfile && systemctl restart caddy && for _ in \$(seq 1 12); do systemctl is-active --quiet caddy && systemctl is-active --quiet motorrad-routenplaner && break; sleep 5; done && systemctl is-active caddy && systemctl is-active motorrad-routenplaner"
  msg_ok "Services laufen"
}
verify_and_print(){
  DIAG_ARMED=1
  # Backend braucht nach Start einige Sekunden (Profile laden), Caddy ggf.
  # ebenfalls – daher Retry-Loop statt einzelnem Curl (max ~90s).
  local ok_app=0 ok_caddy=0
  for _ in $(seq 1 18); do
    pct exec "$CTID" -- bash -c "curl -fsS --max-time 10 http://127.0.0.1:${APP_PORT}/api/health | grep -q '\"ok\":true'" 2>/dev/null && ok_app=1 || true
    pct exec "$CTID" -- bash -c "curl -fkSs --max-time 10 https://127.0.0.1:${HTTPS_PORT}/api/health | grep -q '\"ok\":true'" 2>/dev/null && ok_caddy=1 || true
    if [[ $ok_app -eq 1 && $ok_caddy -eq 1 ]]; then break; fi
    sleep 5
  done
  if [[ $ok_app -ne 1 || $ok_caddy -ne 1 ]]; then
    msg_err "Verify fehlgeschlagen (app=$ok_app caddy=$ok_caddy)"
    dump_diagnostics
    die "Verify fehlgeschlagen – Diagnose oben."
  fi
  IP="$(ct_ip)"; [[ -n "${IP:-}" ]] || { dump_diagnostics; die "Keine CT-IP gefunden (DHCP?). Logs: pct exec $CTID -- ip a"; }
  msg_ok "Motorrad-Routenplaner läuft in CT $CTID ($IP)"
  echo "  Desktop: http://$IP:${APP_PORT}"
  echo "  Handy (GPS): https://$IP:${HTTPS_PORT}/  (Zertifikatswarnung bestätigen, dann GPS aktiv)"
}
ensure_template
ensure_storage
create_or_reuse_ct
setup_app_in_ct
setup_services
verify_and_print
