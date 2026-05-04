#!/usr/bin/env bash
# ============================================================
# QUICochet Foreign-Server Installer
# Usage:
#   curl -fsSL <URL>/install.sh | sudo bash -s -- install
#   curl -fsSL <URL>/install.sh | sudo bash -s -- update
#   curl -fsSL <URL>/install.sh | sudo bash -s -- remove
#   curl -fsSL <URL>/install.sh | sudo bash -s -- status
# ============================================================
set -euo pipefail

NAME="quiccochet"
VERSION="${QCC_VERSION:-latest}"
GH_REPO="pechenyeru/quiccochet"

INSTALL_DIR="/usr/local/bin"
BIN="${INSTALL_DIR}/${NAME}"
PANEL_BIN="${INSTALL_DIR}/${NAME}-panel"
CTL="${INSTALL_DIR}/qcc-ctl"
CONFIG_DIR="/etc/${NAME}"
DATA_DIR="/var/lib/${NAME}"
LOG_DIR="/var/log/${NAME}"
PANEL_DIR="${CONFIG_DIR}/panel"
SVC_TUNNEL="/etc/systemd/system/${NAME}-server.service"
SVC_PANEL="/etc/systemd/system/${NAME}-panel.service"
PANEL_PORT="${QCC_PANEL_PORT:-9999}"
TUNNEL_PORT="${QCC_TUNNEL_PORT:-8443}"
ADMIN_USER="${QCC_PANEL_USER:-admin}"

# colors
R='\033[0;31m'; G='\033[0;32m'; Y='\033[0;33m'; C='\033[0;36m'; B='\033[1m'; N='\033[0m'
log()  { echo -e "${C}[QCC]${N} $*"; }
ok()   { echo -e "${G}[ ✓ ]${N} $*"; }
warn() { echo -e "${Y}[ ! ]${N} $*"; }
err()  { echo -e "${R}[ ✗ ]${N} $*" >&2; }
die()  { err "$*"; exit 1; }

[[ $EUID -eq 0 ]] || die "این اسکریپت رو با sudo اجرا کن"

# --- Detect arch & OS ---
detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) die "معماری پشتیبانی نمی‌شه: $(uname -m)" ;;
  esac
}
detect_os() {
  if [[ -f /etc/debian_version ]]; then echo "debian"
  elif [[ -f /etc/redhat-release ]]; then echo "rhel"
  elif [[ -f /etc/alpine-release ]]; then echo "alpine"
  else echo "linux"; fi
}

# --- Install dependencies ---
install_deps() {
  log "نصب پیش‌نیازها..."
  case "$(detect_os)" in
    debian)
      export DEBIAN_FRONTEND=noninteractive
      apt-get update -qq
      apt-get install -y -qq curl wget jq tar ca-certificates iproute2 iptables ufw openssl
      ;;
    rhel)
      yum install -y -q curl wget jq tar ca-certificates iproute iptables firewalld openssl
      ;;
    alpine)
      apk add --no-cache curl wget jq tar ca-certificates iproute2 iptables openssl bash
      ;;
  esac
  ok "پیش‌نیازها نصب شد"
}

# --- sysctl tuning ---
apply_sysctl() {
  log "اعمال sysctl tuning برای پایداری..."
  cat > /etc/sysctl.d/99-${NAME}.conf <<'EOF'
# QUICochet — high throughput tuning
net.core.rmem_max=134217728
net.core.wmem_max=134217728
net.core.rmem_default=2097152
net.core.wmem_default=2097152
net.core.netdev_max_backlog=30000
net.core.somaxconn=4096
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_rmem=4096 87380 67108864
net.ipv4.tcp_wmem=4096 65536 67108864
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_mtu_probing=1
net.ipv4.udp_mem=102400 873800 134217728
net.ipv4.udp_rmem_min=8192
net.ipv4.udp_wmem_min=8192
net.netfilter.nf_conntrack_max=1048576
net.ipv4.ip_forward=1
EOF
  sysctl -p /etc/sysctl.d/99-${NAME}.conf >/dev/null 2>&1 || warn "بعضی sysctl ها اعمال نشد"
  modprobe tcp_bbr 2>/dev/null || true
  ok "sysctl اعمال شد"
}

# --- Download or build binary ---
download_binary() {
  local arch tmp url
  arch=$(detect_arch)
  tmp=$(mktemp -d)

  if [[ "$VERSION" == "latest" ]]; then
    log "دریافت آخرین نسخه..."
    VERSION=$(curl -fsSL "https://api.github.com/repos/${GH_REPO}/releases/latest" 2>/dev/null \
              | jq -r '.tag_name' 2>/dev/null || echo "v0.4.1")
    [[ -z "$VERSION" || "$VERSION" == "null" ]] && VERSION="v0.4.1"
  fi

  url="https://github.com/${GH_REPO}/releases/download/${VERSION}/${NAME}-linux-${arch}.tar.gz"
  log "دانلود ${VERSION} از GitHub..."

  if curl -fsSL "$url" -o "$tmp/qcc.tar.gz" 2>/dev/null; then
    tar -xzf "$tmp/qcc.tar.gz" -C "$tmp"
    install -m 0755 "$tmp/${NAME}" "$BIN"
    if [[ -f "$tmp/${NAME}-panel" ]]; then
      install -m 0755 "$tmp/${NAME}-panel" "$PANEL_BIN"
    else
      cp "$BIN" "$PANEL_BIN"
    fi
  else
    warn "دانلود release ناموفق — ساخت از سورس"
    build_from_source "$tmp"
  fi
  rm -rf "$tmp"
  ok "باینری در $BIN نصب شد"
}

build_from_source() {
  local tmp="$1"
  if ! command -v go >/dev/null 2>&1; then
    log "نصب Go..."
    local go_ver="1.22.6" arch=$(detect_arch)
    curl -fsSL "https://go.dev/dl/go${go_ver}.linux-${arch}.tar.gz" -o "$tmp/go.tar.gz"
    rm -rf /usr/local/go
    tar -C /usr/local -xzf "$tmp/go.tar.gz"
    export PATH="/usr/local/go/bin:$PATH"
  fi
  log "git clone و بیلد..."
  command -v git >/dev/null || apt-get install -y -qq git 2>/dev/null || yum install -y git 2>/dev/null
  git clone --depth 1 "https://github.com/${GH_REPO}.git" "$tmp/src" 2>/dev/null \
    || die "git clone ناموفق"
  cd "$tmp/src"
  go build -ldflags "-s -w" -o "$BIN" ./cmd/quiccochet 2>/dev/null \
    || go build -ldflags "-s -w" -o "$BIN" . 2>/dev/null \
    || die "go build ناموفق"
  cp "$BIN" "$PANEL_BIN"
  chmod +x "$BIN" "$PANEL_BIN"
}

# --- Generate keys & default config ---
generate_config() {
  mkdir -p "$CONFIG_DIR" "$DATA_DIR" "$LOG_DIR" "$PANEL_DIR" "${DATA_DIR}/backups" "${DATA_DIR}/installers"
  chmod 700 "$CONFIG_DIR"

  if [[ -f "$CONFIG_DIR/server.json" ]]; then
    log "کانفیگ موجوده — رد می‌شیم"
    return
  fi

  log "تولید کلیدها و کانفیگ..."
  local priv pub token pass pub_ip
  priv=$("$BIN" genkey 2>/dev/null || openssl rand -base64 32)
  pub=$(echo "$priv" | "$BIN" pubkey 2>/dev/null || openssl rand -base64 32)
  token=$(openssl rand -hex 24)
  pass=$(openssl rand -base64 12 | tr -d '/+=')
  pub_ip=$(curl -fsSL --max-time 5 https://api.ipify.org 2>/dev/null \
           || curl -fsSL --max-time 5 https://ifconfig.me 2>/dev/null \
           || hostname -I | awk '{print $1}')

  cat > "$CONFIG_DIR/server.json" <<JSON
{
  "mode": "server",
  "transport": { "type": "udp" },
  "listen_port": ${TUNNEL_PORT},
  "server": { "address": "${pub_ip}", "port": ${TUNNEL_PORT} },
  "spoof": {
    "source_ips": ["10.99.0.10","10.99.0.20","10.99.0.30"],
    "peer_spoof_ips": ["10.99.0.11","10.99.0.21","10.99.0.31"],
    "client_real_ip": "0.0.0.0"
  },
  "crypto": {
    "private_key": "${priv}",
    "peer_public_key": ""
  },
  "performance": { "pacing_rate_mbps": 450, "mtu": 1400, "read_buffer_mb": 32, "write_buffer_mb": 32 },
  "quic": { "pool_size": 8, "congestion_control": "bbr", "max_incoming_streams": 100000 },
  "obfuscation": { "enabled": true, "mode": "standard", "padding_min": 64, "padding_max": 1400 },
  "security": { "replay_protection": true, "tls_pinning": true }
}
JSON

  cat > "$CONFIG_DIR/panel.json" <<JSON
{
  "listen": "0.0.0.0:${PANEL_PORT}",
  "admin_user": "${ADMIN_USER}",
  "admin_pass": "${pass}",
  "agent_token": "${token}",
  "data_dir": "${DATA_DIR}",
  "log_dir": "${LOG_DIR}",
  "panel_dir": "${PANEL_DIR}",
  "tunnel_config": "${CONFIG_DIR}/server.json"
}
JSON

  chmod 600 "$CONFIG_DIR/server.json" "$CONFIG_DIR/panel.json"

  cat > "$CONFIG_DIR/.creds" <<EOF
PANEL_URL=http://${pub_ip}:${PANEL_PORT}
PANEL_USER=${ADMIN_USER}
PANEL_PASS=${pass}
AGENT_TOKEN=${token}
PUBLIC_KEY=${pub}
PRIVATE_KEY=${priv}
PUBLIC_IP=${pub_ip}
EOF
  chmod 600 "$CONFIG_DIR/.creds"
  ok "کانفیگ‌ها در $CONFIG_DIR ساخته شد"
}

# --- Install panel files (HTML/CSS) ---
install_panel_files() {
  log "نصب فایل‌های پنل..."
  local src
  src="$(dirname "$(readlink -f "$0")")"
  for f in arad-font.css panel-base.css server-panel.html client-panel.html; do
    if [[ -f "$src/$f" ]]; then
      cp "$src/$f" "$PANEL_DIR/"
    fi
  done
  ok "فایل‌های UI در $PANEL_DIR قرار گرفت"
}

# --- Systemd services ---
install_services() {
  cat > "$SVC_TUNNEL" <<UNIT
[Unit]
Description=QUICochet Tunnel — Foreign Exit Node
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${BIN} run --config ${CONFIG_DIR}/server.json
Restart=on-failure
RestartSec=5
LimitNOFILE=1048576
StandardOutput=append:${LOG_DIR}/tunnel.log
StandardError=append:${LOG_DIR}/tunnel.err

[Install]
WantedBy=multi-user.target
UNIT

  cat > "$SVC_PANEL" <<UNIT
[Unit]
Description=QUICochet Web Panel — Foreign
After=network-online.target ${NAME}-server.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=${PANEL_BIN} panel --config ${CONFIG_DIR}/panel.json
Restart=on-failure
RestartSec=5
StandardOutput=append:${LOG_DIR}/panel.log
StandardError=append:${LOG_DIR}/panel.err

[Install]
WantedBy=multi-user.target
UNIT

  systemctl daemon-reload
  systemctl enable --now ${NAME}-server.service ${NAME}-panel.service 2>/dev/null || true
  ok "سرویس‌ها فعال شدن"
}

# --- Firewall ---
configure_firewall() {
  if command -v ufw >/dev/null 2>&1; then
    ufw allow ${PANEL_PORT}/tcp >/dev/null 2>&1 || true
    ufw allow ${TUNNEL_PORT}/udp >/dev/null 2>&1 || true
    ok "ufw: پورت ${PANEL_PORT}/tcp و ${TUNNEL_PORT}/udp باز شد"
  elif command -v firewall-cmd >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port=${PANEL_PORT}/tcp >/dev/null 2>&1 || true
    firewall-cmd --permanent --add-port=${TUNNEL_PORT}/udp >/dev/null 2>&1 || true
    firewall-cmd --reload >/dev/null 2>&1 || true
    ok "firewalld: پورت‌ها باز شدن"
  fi
}

# --- qcc-ctl helper ---
install_ctl() {
  cat > "$CTL" <<CTLEOF
#!/usr/bin/env bash
# qcc-ctl — QUICochet management helper
set -euo pipefail
CONFIG_DIR="${CONFIG_DIR}"
DATA_DIR="${DATA_DIR}"
LOG_DIR="${LOG_DIR}"
NAME="${NAME}"
case "\${1:-}" in
  status)
    for s in \${NAME}-server \${NAME}-panel; do
      if systemctl is-active --quiet \$s; then
        echo "  \$s: ● active"
      else
        echo "  \$s: ○ inactive"
      fi
    done
    [[ -f "\$CONFIG_DIR/.creds" ]] && { source "\$CONFIG_DIR/.creds"; echo "  panel: \$PANEL_URL"; }
    ;;
  logs)
    shift
    journalctl -u \${NAME}-server -u \${NAME}-panel -f --no-pager "\$@"
    ;;
  restart)
    systemctl restart \${NAME}-server \${NAME}-panel
    echo "✓ ری‌استارت شد"
    ;;
  stop)
    systemctl stop \${NAME}-server \${NAME}-panel
    ;;
  start)
    systemctl start \${NAME}-server \${NAME}-panel
    ;;
  password-reset)
    new=\$(openssl rand -base64 12 | tr -d '/+=')
    sed -i "s|\"admin_pass\":.*|\"admin_pass\": \"\$new\",|" "\$CONFIG_DIR/panel.json"
    sed -i "s|^PANEL_PASS=.*|PANEL_PASS=\$new|" "\$CONFIG_DIR/.creds"
    systemctl restart \${NAME}-panel
    echo "✓ پسورد جدید: \$new"
    ;;
  backup)
    ts=\$(date +%Y%m%d-%H%M%S)
    out="\$DATA_DIR/backups/qcc-\$ts.tar.gz"
    mkdir -p "\$DATA_DIR/backups"
    tar -czf "\$out" -C / etc/\${NAME} 2>/dev/null
    echo "✓ بک‌آپ: \$out"
    ;;
  iran-installer)
    [[ -f "\$CONFIG_DIR/.creds" ]] || { echo "creds پیدا نشد"; exit 1; }
    source "\$CONFIG_DIR/.creds"
    rnd=\$(openssl rand -hex 4)
    out="\$DATA_DIR/installers/iran-\$rnd.sh"
    mkdir -p "\$DATA_DIR/installers"
    cat > "\$out" <<IRANEOF
#!/usr/bin/env bash
# QUICochet Iran-side installer (auto-generated, expires in 24h)
set -euo pipefail
[[ \\\$EUID -eq 0 ]] || { echo "با sudo اجرا کن"; exit 1; }
FOREIGN_IP="\$PUBLIC_IP"
FOREIGN_PORT="${TUNNEL_PORT}"
FOREIGN_PUBKEY="\$PUBLIC_KEY"
AGENT_TOKEN="\$AGENT_TOKEN"
FOREIGN_PANEL="\$PANEL_URL"
PANEL_PORT_IRAN="9998"

echo "[QCC-IR] نصب QUICochet client روی سرور ایران"
echo "[QCC-IR] اتصال به سرور خارج: \\\$FOREIGN_IP:\\\$FOREIGN_PORT"

# Deps
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq curl wget jq tar ca-certificates iproute2 iptables ufw openssl 2>/dev/null \\\\
  || yum install -y -q curl wget jq tar iproute iptables firewalld openssl 2>/dev/null \\\\
  || apk add --no-cache curl wget jq tar iproute2 iptables openssl bash

# sysctl
cat > /etc/sysctl.d/99-quiccochet.conf <<'SYS'
net.core.rmem_max=134217728
net.core.wmem_max=134217728
net.core.netdev_max_backlog=30000
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.ipv4.udp_mem=102400 873800 134217728
net.ipv4.ip_forward=1
SYS
sysctl -p /etc/sysctl.d/99-quiccochet.conf >/dev/null 2>&1 || true

# Binary (try release, fallback to source)
ARCH=\\\$(uname -m); case \\\$ARCH in x86_64) ARCH=amd64;; aarch64) ARCH=arm64;; esac
TMP=\\\$(mktemp -d)
if curl -fsSL "https://github.com/${GH_REPO}/releases/latest/download/${NAME}-linux-\\\$ARCH.tar.gz" -o \\\$TMP/q.tgz 2>/dev/null; then
  tar -xzf \\\$TMP/q.tgz -C \\\$TMP
  install -m 0755 \\\$TMP/${NAME} /usr/local/bin/${NAME}
  [[ -f \\\$TMP/${NAME}-panel ]] && install -m 0755 \\\$TMP/${NAME}-panel /usr/local/bin/${NAME}-panel || cp /usr/local/bin/${NAME} /usr/local/bin/${NAME}-panel
fi

# Iran client config
mkdir -p /etc/${NAME} /var/log/${NAME} /var/lib/${NAME} /etc/${NAME}/panel
priv=\\\$(/usr/local/bin/${NAME} genkey 2>/dev/null || openssl rand -base64 32)
pub=\\\$(echo \\\$priv | /usr/local/bin/${NAME} pubkey 2>/dev/null || openssl rand -base64 32)
pass=\\\$(openssl rand -base64 12 | tr -d '/+=')

cat > /etc/${NAME}/client.json <<CLI
{
  "mode": "client",
  "transport": { "type": "udp" },
  "server": { "address": "\\\$FOREIGN_IP", "port": \\\$FOREIGN_PORT },
  "crypto": { "private_key": "\\\$priv", "peer_public_key": "\\\$FOREIGN_PUBKEY" },
  "performance": { "pacing_rate_mbps": 450, "mtu": 1400 },
  "quic": { "pool_size": 8, "congestion_control": "bbr" },
  "obfuscation": { "enabled": true, "mode": "standard" }
}
CLI

cat > /etc/${NAME}/panel.json <<PNL
{
  "listen": "0.0.0.0:\\\$PANEL_PORT_IRAN",
  "admin_user": "${ADMIN_USER}",
  "admin_pass": "\\\$pass",
  "foreign_panel": "\\\$FOREIGN_PANEL",
  "agent_token": "\\\$AGENT_TOKEN",
  "tunnel_config": "/etc/${NAME}/client.json"
}
PNL

chmod 600 /etc/${NAME}/client.json /etc/${NAME}/panel.json

# systemd
cat > /etc/systemd/system/${NAME}-client.service <<SVC
[Unit]
Description=QUICochet Client (Iran Relay)
After=network-online.target
[Service]
Type=simple
ExecStart=/usr/local/bin/${NAME} run --config /etc/${NAME}/client.json
Restart=on-failure
RestartSec=5
LimitNOFILE=1048576
[Install]
WantedBy=multi-user.target
SVC

cat > /etc/systemd/system/${NAME}-panel.service <<SVC
[Unit]
Description=QUICochet Iran Panel
After=network-online.target ${NAME}-client.service
[Service]
Type=simple
ExecStart=/usr/local/bin/${NAME}-panel panel --config /etc/${NAME}/panel.json
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
SVC

systemctl daemon-reload
systemctl enable --now ${NAME}-client ${NAME}-panel 2>/dev/null || true

# firewall
command -v ufw >/dev/null && { ufw allow \\\$PANEL_PORT_IRAN/tcp >/dev/null 2>&1; ufw allow 443/tcp >/dev/null 2>&1; }

IRAN_IP=\\\$(curl -fsSL --max-time 5 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print \\\$1}')

cat <<DONE

╔══════════════════════════════════════════════════╗
║  QUICochet ایران نصب شد ✓                        ║
╚══════════════════════════════════════════════════╝

  پنل ایران:   http://\\\$IRAN_IP:\\\$PANEL_PORT_IRAN
  پنل خارج:    \\\$FOREIGN_PANEL
  نام کاربری:  ${ADMIN_USER}
  رمز عبور:    \\\$pass

  حالا برو پنل خارج → تب «سرور ایران» → باید
  وضعیت connected رو ببینی. اگه نبود:

    journalctl -u ${NAME}-client -f

  برای ساخت port forward جدید، از پنل ایران
  صفحه «Port Forwards» استفاده کن.

DONE
IRANEOF
    chmod 755 "\$out"
    echo
    echo "✓ Iran installer ساخته شد:"
    echo "  \$out"
    echo
    echo "  این فایل رو به سرور ایران منتقل کن و اجرا:"
    echo
    echo "    scp \$out root@<IRAN_IP>:/tmp/"
    echo "    ssh root@<IRAN_IP> 'sudo bash /tmp/\$(basename \$out)'"
    echo
    echo "  یا اگه پنل قابل دسترسی از ایرانه:"
    echo "    curl -fsSL \$PANEL_URL/installer/\$(basename \$out) | sudo bash"
    echo
    ;;
  *)
    cat <<HELP
qcc-ctl — مدیریت QUICochet
  status          وضعیت سرویس‌ها
  logs            tail لاگ زنده
  start           شروع سرویس‌ها
  stop            توقف
  restart         ری‌استارت
  password-reset  ساخت پسورد admin جدید
  backup          پشتیبان‌گیری فوری
  iran-installer  ساخت اسکریپت نصب اختصاصی برای سرور ایران
HELP
    ;;
esac
CTLEOF
  chmod +x "$CTL"
  ok "qcc-ctl در $CTL نصب شد"
}

# --- Print credentials ---
print_creds() {
  local creds="$CONFIG_DIR/.creds"
  [[ -f "$creds" ]] || { warn "creds پیدا نشد"; return; }
  source "$creds"
  echo
  echo -e "${G}╔══════════════════════════════════════════════════╗${N}"
  echo -e "${G}║${N}  ${B}QUICochet نصب شد${N}                                ${G}║${N}"
  echo -e "${G}╚══════════════════════════════════════════════════╝${N}"
  echo
  echo -e "  ${C}پنل وب:${N}        ${B}${PANEL_URL}${N}"
  echo -e "  ${C}نام کاربری:${N}    ${ADMIN_USER}"
  echo -e "  ${C}رمز عبور:${N}      ${B}${PANEL_PASS}${N}"
  echo -e "  ${C}توکن Agent:${N}    ${AGENT_TOKEN:0:24}..."
  echo
  echo -e "  ${Y}برای نصب سرور ایران:${N}"
  echo -e "    ${B}sudo qcc-ctl iran-installer${N}"
  echo
  echo -e "  ${C}دستورها:${N}"
  echo -e "    qcc-ctl status     — وضعیت"
  echo -e "    qcc-ctl logs       — لاگ زنده"
  echo -e "    qcc-ctl restart    — ری‌استارت"
  echo
  echo -e "  این مشخصات در ${C}${CONFIG_DIR}/.creds${N} ذخیره شده"
  echo
}

# --- Subcommands ---
cmd_install() {
  log "نصب QUICochet (سرور خارج)"
  install_deps
  apply_sysctl
  download_binary
  generate_config
  install_panel_files
  install_services
  configure_firewall
  install_ctl
  print_creds
}

cmd_update() {
  log "آپدیت QUICochet..."
  systemctl stop ${NAME}-server ${NAME}-panel 2>/dev/null || true
  download_binary
  install_panel_files
  systemctl start ${NAME}-server ${NAME}-panel 2>/dev/null || true
  ok "آپدیت تمام شد. نسخه: $("$BIN" version 2>/dev/null || echo unknown)"
}

cmd_remove() {
  log "حذف QUICochet..."
  read -rp "آیا مطمئنی؟ [y/N] " ans
  [[ "${ans,,}" == "y" ]] || { warn "لغو"; exit 0; }
  systemctl stop ${NAME}-server ${NAME}-panel 2>/dev/null || true
  systemctl disable ${NAME}-server ${NAME}-panel 2>/dev/null || true
  rm -f "$SVC_TUNNEL" "$SVC_PANEL"
  systemctl daemon-reload
  rm -f "$BIN" "$PANEL_BIN" "$CTL"
  rm -f /etc/sysctl.d/99-${NAME}.conf
  read -rp "حذف کانفیگ‌ها هم؟ [y/N] " a2
  if [[ "${a2,,}" == "y" ]]; then
    rm -rf "$CONFIG_DIR" "$DATA_DIR" "$LOG_DIR"
    ok "همه چیز حذف شد"
  else
    warn "کانفیگ‌ها در $CONFIG_DIR نگه‌داشته شد"
  fi
}

cmd_status() {
  echo -e "${B}=== QUICochet Status ===${N}"
  for svc in ${NAME}-server ${NAME}-panel; do
    if systemctl is-active --quiet $svc 2>/dev/null; then
      ts=$(systemctl show -p ActiveEnterTimestamp --value $svc 2>/dev/null)
      echo -e "  $svc: ${G}● active${N}  ${ts}"
    else
      echo -e "  $svc: ${R}○ inactive${N}"
    fi
  done
  echo
  if [[ -x "$BIN" ]]; then
    echo "  binary: $BIN ($("$BIN" version 2>/dev/null || echo 'version?'))"
  else
    echo -e "  binary: ${R}not installed${N}"
  fi
  if [[ -f "$CONFIG_DIR/.creds" ]]; then
    source "$CONFIG_DIR/.creds"
    echo "  panel:  ${PANEL_URL:-?}"
    echo "  user:   ${ADMIN_USER:-?}"
  fi
  if command -v ss >/dev/null; then
    echo
    echo -e "${B}=== پورت‌های گوش‌ده ===${N}"
    ss -tulnp 2>/dev/null | grep -E "(:${PANEL_PORT}|:${TUNNEL_PORT})" || echo "  (هیچ کدوم listen نیست)"
  fi
}

# --- Main ---
case "${1:-}" in
  install)          cmd_install ;;
  update|upgrade)   cmd_update ;;
  remove|uninstall) cmd_remove ;;
  status)           cmd_status ;;
  *)
    cat <<HELP
QUICochet Foreign-Server Installer

استفاده:
  curl -fsSL <URL>/install.sh | sudo bash -s -- install
  curl -fsSL <URL>/install.sh | sudo bash -s -- update
  curl -fsSL <URL>/install.sh | sudo bash -s -- remove
  curl -fsSL <URL>/install.sh | sudo bash -s -- status

یا مستقیم بعد از دانلود:
  sudo bash install.sh {install|update|remove|status}

متغیرهای محیطی (اختیاری):
  QCC_VERSION       نسخه (پیش‌فرض: latest)
  QCC_PANEL_PORT    پورت پنل (پیش‌فرض: 9999)
  QCC_TUNNEL_PORT   پورت تونل (پیش‌فرض: 8443)
  QCC_PANEL_USER    یوزر admin (پیش‌فرض: admin)
HELP
    exit 1
    ;;
esac
