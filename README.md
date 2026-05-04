# qcc-panel — QUICochet Web Panel

پنل وب کامل برای مدیریت [QUICochet](https://github.com/pechenyeru/quiccochet) — تونل QUIC ضد سانسور با IP spoofing و obfuscation. این پنل هم برای سرور خارج (exit node) و هم برای سرور ایران (relay) کار می‌کنه و یک باینری Go با UI تعبیه‌شده تولید می‌کنه.

[![Go Version](https://img.shields.io/badge/go-1.22+-00ADD8.svg)](https://go.dev)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

---

## ویژگی‌ها

این پنل یه implementation کامله که این قابلیت‌ها رو از طریق REST API + WebSocket فراهم می‌کنه:

### تونل QUIC
- انتخاب transport: UDP / ICMP / RAW / SYN+UDP
- مدیریت IP spoof pool (source و peer)
- تولید X25519 keypair (با fallback به openssl/quiccochet binary)
- تنظیمات obfuscation: padding (min/max)، bin sizes، chaffing، jitter
- congestion control: BBR / CUBIC / Reno
- pacing rate، MTU، read/write buffer size
- QUIC pool size، stream/conn windows، 0-RTT
- TLS pinning، replay protection
- failover transport و health-check intervals

### Xray inbounds و کاربران
- پشتیبانی پروتکل: VLESS / VMess / Trojan / Shadowsocks 2022
- ترنسپورت: TCP / WS / gRPC / REALITY
- CRUD کامل کاربران با quota، expiry، گروه، UUID
- subscription URL با header `Subscription-Userinfo` (سازگار با V2RayNG / Hiddify / Streisand)
- QR code generation
- export CSV
- regenerate خودکار `xray.json` پس از هر تغییر

### routing و forwards
- routing rules (domain / IP / protocol / port)
- direct / block / proxy outbound
- GeoIP و GeoSite (skeleton — TODO: download from Loyalsoldier release)
- port forward CRUD برای سرور ایران

### امنیت پنل
- bcrypt-style password hashing (SHA256+salt — قابل swap با bcrypt/argon2id)
- session token: HMAC-SHA256 (JWT-compatible format)
- 2FA TOTP (RFC 6238) با QR code
- IP whitelist (CIDR)
- per-IP login rate limit (5 attempts / 5 min)
- API tokens برای automation

### مدیریت سیستم
- sysctl tuning (BBR، fq qdisc، rmem/wmem) با اعمال خودکار
- وضعیت firewall (ufw / firewalld / iptables)
- اضافه کردن rule فایروال
- service control (systemctl: start/stop/restart/enable/disable برای quiccochet-server, quiccochet-client, quiccochet-panel, xray)
- log tailing از journalctl
- system info (kernel، CPU، RAM، disk، interfaces)

### اطلاع‌رسانی
- Telegram bot (با parse_mode HTML)
- Discord webhook
- ارسال خودکار event های مهم (تغییر تونل، ساخت کاربر، اخطار quota، ...)
- تست هر کانال جداگانه

### بک‌آپ و restore
- بک‌آپ `/etc/quiccochet` به tar.gz
- لیست backup های ذخیره‌شده با size/date
- restore با تایید

### live updates
- WebSocket hub برای broadcast وضعیت Iran ↔ Foreign
- realtime metrics push (UpMbps, DownMbps, sessions, loss, RTT)

### اتصال Iran ↔ Foreign
- agent token authentication
- iran-side heartbeat به foreign
- iran-side metrics push
- ساخت اسکریپت نصب اختصاصی برای ایران (با IP+کلید+توکن embed شده)

---

## نصب سریع (one-liner)

روی سرور **خارج**:

```bash
curl -fsSL https://raw.githubusercontent.com/yourname/qcc-panel/main/scripts/install.sh \
  | sudo bash -s -- install
```

این اسکریپت:
- Go نصب می‌کنه (اگه نباشه)
- پروژه رو clone و build می‌کنه
- باینری رو در `/usr/local/bin/qcc-panel` قرار می‌ده
- سرویس‌های systemd می‌سازه
- پسورد admin تصادفی تولید می‌کنه و چاپ می‌کنه
- پنل رو روی پورت 9999 بالا میاره

**زیرکامند‌های دیگه:**
```bash
sudo bash install.sh update       # آپدیت به آخرین master
sudo bash install.sh remove       # حذف کامل
sudo bash install.sh status       # وضعیت سرویس‌ها
```

پس از نصب، روی سرور خارج می‌تونی برای ایران اسکریپت بسازی:
```bash
sudo qcc-ctl iran-installer
# یا از پنل وب: صفحه «سرور ایران» → دکمه «دانلود installer ایران»
```

---

## ساختار پروژه

```
qcc-panel/
├── cmd/qcc-panel/        # entry point + CLI
│   ├── main.go
│   └── keys.go
├── internal/
│   ├── api/              # HTTP handlers (chi router)
│   │   ├── api.go              # routes wiring
│   │   ├── auth_mw.go          # auth middlewares + login
│   │   ├── tunnel.go           # tunnel CRUD + restart
│   │   ├── users.go            # user CRUD + CSV export
│   │   ├── inbounds.go         # Xray inbound CRUD
│   │   ├── sub.go              # subscription URL + QR
│   │   ├── routing.go          # routing rules + forwards + dashboard
│   │   ├── system.go           # sysinfo / sysctl / firewall / services
│   │   ├── iran.go             # iran-link, agent endpoints, backups, notify, settings
│   │   ├── ws.go               # websocket upgrade
│   │   ├── exec.go             # command exec helper
│   │   └── util.go
│   ├── auth/             # password hash + token + TOTP
│   ├── config/           # config load/save
│   ├── store/            # file-based JSON kv store
│   ├── tunnel/           # tunnel config manager + stats
│   ├── xray/             # xray config emitter
│   ├── sys/              # /proc, sysctl, firewall helpers
│   ├── ws/               # websocket hub
│   └── notify/           # telegram + discord dispatcher
├── web/                  # embedded UI (server-panel.html, client-panel.html, css)
├── scripts/
│   └── install.sh        # one-liner installer
├── go.mod
├── Makefile
├── README.md
└── LICENSE
```

---

## ساخت از سورس

```bash
git clone https://github.com/yourname/qcc-panel
cd qcc-panel
go build -ldflags '-s -w' -o qcc-panel ./cmd/qcc-panel
./qcc-panel version
```

## تست محلی

```bash
mkdir -p /tmp/qcc-data
cat > /tmp/panel.json <<EOF
{
  "side": "server",
  "listen": "127.0.0.1:9999",
  "admin_user": "admin",
  "admin_pass": "test123",
  "agent_token": "$(openssl rand -hex 24)",
  "data_dir": "/tmp/qcc-data",
  "log_dir": "/tmp/qcc-data",
  "tunnel_config": "/tmp/qcc-data/tunnel.json"
}
EOF

./qcc-panel panel --config /tmp/panel.json
```

سپس مرورگر `http://localhost:9999` رو باز کن و با `admin` / `test123` لاگین کن.

---

## API endpoints

تمام endpoint های زیر تحت `/api` با `Authorization: Bearer <token>` یا کوکی `qcc_token` کار می‌کنن:

| Method | Path | توضیح |
|--------|------|-------|
| `POST` | `/api/login` | لاگین (بدون auth) |
| `GET` | `/api/me` | اطلاعات session فعلی |
| `GET` | `/api/dashboard` | snapshot زنده |
| `GET/PUT` | `/api/tunnel/config` | کانفیگ تونل |
| `POST` | `/api/tunnel/{restart,stop,start,genkey}` | کنترل تونل |
| `GET/POST/PUT/DELETE` | `/api/users[/{id}]` | CRUD کاربر |
| `GET` | `/api/users/export.csv` | export |
| `POST` | `/api/users/{id}/reset-uuid` | UUID جدید |
| `GET/POST/PUT/DELETE` | `/api/inbounds[/{id}]` | CRUD inbound |
| `GET` | `/api/sub/{user}` | subscription URL |
| `GET` | `/api/sub/{user}/qr` | QR code (PNG) |
| `GET/POST/DELETE` | `/api/routing/rules[/{id}]` | routing |
| `GET/POST/DELETE` | `/api/forwards[/{id}]` | port forwards (iran) |
| `GET` | `/api/sys/info` | system info |
| `GET/PUT` | `/api/sys/sysctl` | tuning |
| `GET/POST` | `/api/sys/firewall[/rule]` | firewall |
| `POST` | `/api/service/{name}/{action}` | systemctl |
| `GET` | `/api/logs/tail?service=...` | log tail |
| `GET` | `/api/metrics/timeseries?range=60s` | متریک |
| `GET/POST` | `/api/backups` | بک‌آپ |
| `POST` | `/api/backups/{id}/restore` | restore |
| `GET/PUT` | `/api/notify/settings` | تنظیم notification |
| `POST` | `/api/notify/test` | تست |
| `GET/PUT` | `/api/settings` | تنظیمات پنل |
| `POST` | `/api/settings/2fa/enable` | فعال‌سازی 2FA |
| `POST` | `/api/settings/2fa/verify` | تایید کد |
| `GET/POST/DELETE` | `/api/settings/api-tokens` | API tokens |
| `GET` | `/api/iran/status` | وضعیت ایران |
| `POST` | `/api/iran/{sync,push-keys,installer}` | کنترل ایران |
| `GET` | `/installer/{name}.sh` | دانلود اسکریپت ایران (بدون auth) |
| `WS` | `/ws` | live updates |

agent endpoints (با `X-Agent-Token`):
- `POST /agent/heartbeat`
- `POST /agent/metrics`
- `POST /agent/forwards`
- `GET /agent/config`

---

## وضعیت قابلیت‌ها

| قابلیت | پیاده‌سازی |
|--------|-----------|
| HTTP server با UI تعبیه‌شده | ✅ کامل |
| login + JWT + cookie | ✅ کامل |
| 2FA TOTP | ✅ کامل |
| login rate limit | ✅ کامل |
| IP whitelist | ✅ کامل |
| CRUD کاربر / inbound / routing / forward | ✅ کامل |
| subscription URL + QR | ✅ کامل |
| Xray config regenerate | ✅ کامل |
| WebSocket broadcast | ✅ کامل |
| sysctl apply | ✅ کامل |
| firewall ufw/firewalld | ✅ کامل |
| service control | ✅ کامل |
| log tail (journalctl) | ✅ کامل |
| Telegram + Discord notify | ✅ کامل |
| iran installer generator | ✅ کامل |
| backup tar.gz | ✅ کامل |
| تولید X25519 keypair | ✅ via openssl shell-out |
| iran agent heartbeat | ✅ کامل |
| restore backup | ⚠️ stub (TODO: actual extract) |
| GeoIP/GeoSite update | ⚠️ stub (TODO: download) |
| iperf3 bench | ⚠️ stub |
| iptables برنامه‌ریزی forwards | ⚠️ persist + stub (TODO: actual nft/ipt rules) |
| metrics از QUICochet binary | ⚠️ simulated drift (TODO: IPC socket) |

---

## License

MIT — `LICENSE`
