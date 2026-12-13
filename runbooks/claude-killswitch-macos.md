# Claude killswitch на macOS — runbook для OpenCode

> **Куда это класть:** этот файл предназначен для AI-агента (OpenCode), запущенного **на другом Mac**. Не выполняй его на исходном Mac.
>
> **Креды:** в репозитории нет ни кред, ни IP, ни имён хостов. Пользователь даёт строку своего прокси отдельным сообщением. В шаблонах стоят заглушки `__PROXY_*__`; замени их только в локальных файлах. Не печатай креды в чат, логи и историю shell.
>
> **Главный принцип:** Claude должен ходить **только** через ваш HTTP CONNECT-прокси с Basic auth. Если прокси, DNS или SNI-прокси упали — Claude должен упасть, а не уйти напрямую. Никаких `DIRECT`-фолбэков для Claude.
>
> **Провайдер не зашит:** подойдёт любой HTTP CONNECT-прокси со статическим выходным IP. Proxy302 — просто пример провайдера; важно только заполнить `configs/env.example.sh` своими значениями.
>
> **Как выполнять:** все команды — в одной persistent shell-сессии. Если твой инструмент запускает новый shell на каждый блок, начинай блок с `source "$HOME/.config/claude-proxy/env.sh"` — там лежат переменные и пути.

---

## 0. Что строим

Две независимые дорожки, обе заканчиваются на одном и том же выходном IP вашего прокси (`EXPECTED_EXIT_IP`):

```text
Claude.app / Chrome / Claude Code
  │
  ├─ системный HTTP(S)-прокси 127.0.0.1:7890
  │     └─ mihomo → PROXY_HOST:PROXY_PORT → EXPECTED_EXIT_IP
  │
  └─ DNS для claude.ai / claude.com / anthropic.com / claudeusercontent.com
        └─ 127.0.0.1:5354 → SNI-прокси 127.0.0.1:443
              └─ HTTP CONNECT → PROXY_HOST:PROXY_PORT → EXPECTED_EXIT_IP
```

Зачем две:

- **Системный прокси** покрывает Chrome, Electron-приложения и всё, что уважает macOS proxy settings.
- **DNS + SNI** покрывает приложения и субпроцессы, которые игнорируют системный прокси и сами резолвят домен. DNS отдаёт `127.0.0.1`, а SNI-прокси забирает TLS ClientHello и уводит его в ваш прокси.

Если один слой сломан, второй может продолжать работать. Но **прямого выхода быть не должно ни в одном слое**.

**Порядок работ:** preflight → mihomo → системный прокси → Node → SNI → локальный DNS → `/etc/resolver` → Chrome DoH → обёртка `claude` → `verify.sh` → fail-closed тесты.

---

## 1. Жёсткие инварианты

Нарушение любого пункта = утечка реального IP или VPN-IP.

1. В группе `CLAUDE` только `proxy-primary` и `proxy-fallback` (ваши прокси). **Никакого `DIRECT`, `VPN`, `REJECT`-фолбэка.**
2. В `rules` все домены Claude идут в `CLAUDE`. Всё остальное — `MATCH,DIRECT`. Нельзя убирать `MATCH,DIRECT`, иначе весь трафик уйдёт в прокси; нельзя добавлять Claude в `DIRECT`.
3. `/etc/resolver/{claude.ai,claude.com,anthropic.com,claudeusercontent.com}` указывает **только** на `127.0.0.1:5354`.
4. Локальный DNS отдаёт для Claude-доменов **только** `127.0.0.1`, без AAAA.
5. SNI-прокси принимает только `127.0.0.1`, `::1` и `100.64.0.0/10` (Tailscale). Не расширяй allowlist.
6. SNI-прокси умеет ходить **только** в `PROXY_FALLBACK_HOST:PROXY_PORT` из env. При ошибке он рвёт клиентское соединение, а не идёт напрямую.
7. Системный прокси — `127.0.0.1:7890`, не внешний IP.
8. `ipv6: false` в mihomo. AAAA для Claude-доменов не выдаём.
9. Нельзя включать Chrome/Firefox DoH: он обойдёт `/etc/resolver`.
10. Креды лежат только в файлах с правами `600`. Не логировать.

---

## 2. Входные данные и env-файл

Пользователь даёт:

- `PROXY_HOST`, `PROXY_PORT` — адрес и порт HTTP CONNECT-прокси из панели провайдера;
- `PROXY_USER`, `PROXY_PASS` — креды этой линии;
- `PROXY_FALLBACK_HOST` — второй хост, если провайдер его даёт; иначе тот же, что `PROXY_HOST`;
- `EXPECTED_EXIT_IP` — статический выходной IP, который должен вернуть прямой тест §3.5.

Создай env-файл из шаблона (из корня репозитория) и заполни заглушки. Все последующие блоки могут его `source`-ить, даже если запускаются в новом shell.

```bash
umask 077
mkdir -p "$HOME/.config/claude-proxy"
cp configs/env.example.sh "$HOME/.config/claude-proxy/env.sh"
chmod 600 "$HOME/.config/claude-proxy/env.sh"
```

Теперь **замени все** `__PROXY_*__` и `__EXPECTED_EXIT_IP__` в файле `~/.config/claude-proxy/env.sh` на реальные значения через редактор агента. Не выводи файл в чат.

Если в пароле есть `$`, `"`, `'` или `\`, используй правильное quoting (например, одинарные кавычки) и проверь, что после `source` значение не изменилось.

```bash
source "$HOME/.config/claude-proxy/env.sh"
case "$PROXY_HOST $PROXY_PORT $PROXY_USER $PROXY_PASS $EXPECTED_EXIT_IP" in
  *__*) echo "FAIL: fill all placeholders in env.sh"; exit 1 ;;
esac
```

`EXPECTED_EXIT_IP` — это IP, который должен быть у **обоих** хостов прокси. Контур рассчитан на статический IP: если провайдер ротирует выход, проверка ниже будет мигать. Если прямой тест вернул другой IP, остановись и уточни у пользователя, какой IP считать эталонным. Не продолжай с «примерно таким» IP.

---

## 3. Preflight — не начинай установку, пока всё не зелёное

### 3.1. Базовая информация

```bash
sw_vers
uname -m
sysctl -n hw.optional.arm64 2>/dev/null || true
whoami
echo "$HOME"
id -u
```

Ожидаемо: macOS 12+, пользователь — тот, кто будет работать с Claude, `$HOME` — его домашняя папка.

Пользователь должен быть залогинен в графическую сессию macOS: LaunchAgents грузятся в `gui/$(id -u)`. Если Mac стоит на экране логина, сначала войди через AnyDesk/физически.

### 3.2. sudo

```bash
sudo -v
```

Если sudo просит пароль и агент не может его ввести — **остановись** и попроси пользователя выполнить `sudo -v` в интерактивном Terminal, из которого запущен OpenCode. Не сохраняй пароль в файлы.

### 3.3. Порты

```bash
for p in 443 7890 5354 9090; do
  if sudo lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "PORT $p IS BUSY"
    sudo lsof -nP -iTCP:"$p" -sTCP:LISTEN
    exit 1
  fi
done
echo "ports ok"
```

Если 443 занят (например, локальным веб-сервером), остановись и разберись. Не убивай чужой процесс.

### 3.4. Нет ли уже установленного контура

```bash
launchctl print system/com.local.claude-sni 2>/dev/null && { echo "claude-sni already installed"; exit 1; } || true
launchctl print system/com.local.claude-dns-ts 2>/dev/null && { echo "claude-dns-ts already installed"; exit 1; } || true
launchctl print "gui/$(id -u)/com.local.claude-dns" 2>/dev/null && { echo "claude-dns already installed"; exit 1; } || true
launchctl print "gui/$(id -u)/com.local.mihomo" 2>/dev/null && { echo "mihomo already installed"; exit 1; } || true
[ -e "$HOME/.local/bin/mihomo" ] && { echo "$HOME/.local/bin/mihomo already exists"; exit 1; } || true
[ -e "$HOME/Library/Application Support/ClaudeProxy" ] && { echo "ClaudeProxy dir already exists"; exit 1; } || true
for d in claude.ai claude.com anthropic.com claudeusercontent.com; do
  [ -e "/etc/resolver/$d" ] && { echo "/etc/resolver/$d already exists"; exit 1; } || true
done
echo "clean"
```

Если что-то уже стоит — не перезаписывай. Сначала разберись, что это, и согласуй с пользователем.

### 3.5. Проверка кред прокси напрямую

Это самый важный тест. Если он не проходит, дальше идти нельзя.

```bash
source "$HOME/.config/claude-proxy/env.sh"
unset NO_PROXY no_proxy

curl -sS --max-time 30 \
  --proxy "http://${PROXY_HOST}:${PROXY_PORT}" \
  --proxy-user "${PROXY_USER}:${PROXY_PASS}" \
  https://claude.ai/cdn-cgi/trace | tee /tmp/proxy-primary.txt

grep -qx "ip=${EXPECTED_EXIT_IP}" /tmp/proxy-primary.txt || {
  echo "FAIL: ${PROXY_HOST} did not exit via ${EXPECTED_EXIT_IP}"
  exit 1
}
```

Повтори для fallback-хоста:

```bash
source "$HOME/.config/claude-proxy/env.sh"
unset NO_PROXY no_proxy

curl -sS --max-time 30 \
  --proxy "http://${PROXY_FALLBACK_HOST}:${PROXY_PORT}" \
  --proxy-user "${PROXY_USER}:${PROXY_PASS}" \
  https://claude.ai/cdn-cgi/trace | tee /tmp/proxy-fallback.txt

grep -qx "ip=${EXPECTED_EXIT_IP}" /tmp/proxy-fallback.txt || {
  echo "FAIL: ${PROXY_FALLBACK_HOST} did not exit via ${EXPECTED_EXIT_IP}"
  exit 1
}
```

Если один из хостов не отвечает или отдаёт другой IP — остановись. Не строй контур на «полуживом» прокси.

### 3.6. Прямой интернет

```bash
curl --noproxy '*' -sS --max-time 15 https://ipinfo.io/json
```

Здесь должен быть **не** `EXPECTED_EXIT_IP` (это обычный IP машины). Если интернета нет — дальше нельзя.

---

## 4. Установка mihomo

```bash
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then
  MIHOMO_ARCH="arm64"
else
  MIHOMO_ARCH="amd64"
fi

MIHOMO_VERSION="v1.19.34"
mkdir -p "$HOME/.local/bin"

curl -fL --max-time 180 \
  "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VERSION}/mihomo-darwin-${MIHOMO_ARCH}-${MIHOMO_VERSION}.gz" \
  -o /tmp/mihomo.gz

gunzip -c /tmp/mihomo.gz > "$HOME/.local/bin/mihomo"
chmod +x "$HOME/.local/bin/mihomo"
"$HOME/.local/bin/mihomo" -v
```

Ожидаемо: `Mihomo Meta v1.19.34 darwin ...`. Если `bad CPU type` — архитектура определена неверно, остановись.

Если GitHub недоступен, можно скопировать `mihomo` с исходного Mac подходящей архитектуры. Не тяни arm64-бинарник на Intel.

---

## 5. Конфиг mihomo

```bash
source "$HOME/.config/claude-proxy/env.sh"

umask 077
mkdir -p "$HOME/.config/mihomo"

cat > "$HOME/.config/mihomo/config.yaml" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: false
external-controller: 127.0.0.1:9090
secret: ""

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - "*.lan"
    - "*.local"
  default-nameserver:
    - 1.1.1.1
    - 8.8.8.8
  nameserver:
    - https://1.1.1.1/dns-query
    - https://dns.google/dns-query
  proxy-server-nameserver:
    - https://1.1.1.1/dns-query
    - https://dns.google/dns-query

proxies:
  - name: "proxy-primary"
    type: http
    server: "${PROXY_HOST}"
    port: ${PROXY_PORT}
    username: "${PROXY_USER}"
    password: "${PROXY_PASS}"
    tls: false

  - name: "proxy-fallback"
    type: http
    server: "${PROXY_FALLBACK_HOST}"
    port: ${PROXY_PORT}
    username: "${PROXY_USER}"
    password: "${PROXY_PASS}"
    tls: false

proxy-groups:
  - name: "CLAUDE"
    type: fallback
    proxies:
      - "proxy-primary"
      - "proxy-fallback"
    url: "https://www.gstatic.com/generate_204"
    interval: 60

rules:
  - DOMAIN-SUFFIX,claude.ai,CLAUDE
  - DOMAIN-SUFFIX,claude.com,CLAUDE
  - DOMAIN-SUFFIX,claudeusercontent.com,CLAUDE
  - DOMAIN-SUFFIX,anthropic.com,CLAUDE
  - DOMAIN-KEYWORD,claude,CLAUDE

  # Всё, что не Claude, идёт напрямую. Это НЕ фолбэк для Claude.
  - MATCH,DIRECT
EOF

chmod 600 "$HOME/.config/mihomo/config.yaml"
"$HOME/.local/bin/mihomo" -t -d "$HOME/.config/mihomo"
```

Ожидаемо: конфиг валиден, без ошибок. Если пароль содержит `"`, `$`, `#` или другие спецсимволы YAML — не используй этот heredoc слепо: запиши файл через редактор агента и проверь синтаксис.

Если в сети блокируются DoH-запросы к `1.1.1.1`/`8.8.8.8`, замени `nameserver` и `proxy-server-nameserver` на обычные `1.1.1.1` и `8.8.8.8`. Не оставляй Claude-домены на публичном DNS — это касается только DNS самого mihomo для выхода в ваш прокси.

**Проверка глазами:** в группе `CLAUDE` нет `DIRECT`, а `MATCH,DIRECT` стоит **после** всех правил Claude.

---

## 6. LaunchAgent для mihomo

```bash
PLIST="$HOME/Library/LaunchAgents/com.local.mihomo.plist"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.local.mihomo</string>
    <key>ProgramArguments</key>
    <array>
        <string>${HOME}/.local/bin/mihomo</string>
        <string>-d</string>
        <string>${HOME}/.config/mihomo</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>ProcessType</key>
    <string>Background</string>
    <key>StandardOutPath</key>
    <string>${HOME}/Library/Logs/mihomo.log</string>
    <key>StandardErrorPath</key>
    <string>${HOME}/Library/Logs/mihomo.err.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/com.local.mihomo" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl kickstart -k "gui/$(id -u)/com.local.mihomo"

for i in $(seq 1 30); do
  nc -z 127.0.0.1 7890 && break
  sleep 0.5
done

nc -z 127.0.0.1 7890 || {
  echo "mihomo is not listening"
  tail -50 "$HOME/Library/Logs/mihomo.err.log" 2>/dev/null
  exit 1
}
```

Проверка через mihomo:

```bash
source "$HOME/.config/claude-proxy/env.sh"
unset NO_PROXY no_proxy

for i in $(seq 1 10); do
  curl -sS --max-time 20 -x http://127.0.0.1:7890 \
    https://claude.ai/cdn-cgi/trace | tee /tmp/mihomo-trace.txt
  grep -qx "ip=${EXPECTED_EXIT_IP}" /tmp/mihomo-trace.txt && break
  sleep 1
done

grep -qx "ip=${EXPECTED_EXIT_IP}" /tmp/mihomo-trace.txt || {
  echo "FAIL: mihomo Claude path did not use ${PROXY_HOST}"
  exit 1
}
```

Проверка, что не-Claude идёт напрямую:

```bash
source "$HOME/.config/claude-proxy/env.sh"
unset NO_PROXY no_proxy
curl -sS --max-time 20 -x http://127.0.0.1:7890 https://ipinfo.io/json
```

Ожидаемо: обычный IP машины, **не** `EXPECTED_EXIT_IP`. Если тут прокси-IP — правило `MATCH,DIRECT` сломано, остановись.

---

## 7. Системный прокси

Ставим на все сетевые сервисы, чтобы не было обхода при переключении Wi-Fi/Ethernet.

```bash
networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | while IFS= read -r SVC; do
  [ -z "$SVC" ] && continue
  echo "setting proxy for: $SVC"
  sudo networksetup -setwebproxy "$SVC" 127.0.0.1 7890
  sudo networksetup -setsecurewebproxy "$SVC" 127.0.0.1 7890
  sudo networksetup -setwebproxystate "$SVC" on
  sudo networksetup -setsecurewebproxystate "$SVC" on
  sudo networksetup -setproxybypassdomains "$SVC" localhost 127.0.0.1 "*.local"
done
```

Проверка:

```bash
scutil --proxy
```

Ожидаемо:

```text
HTTPEnable : 1
HTTPPort : 7890
HTTPSEnable : 1
HTTPSPort : 7890
```

Важно: если стоит VPN-клиент, который любит перезаписывать системный прокси, после его перезапуска проверь `scutil --proxy` снова. DNS/SNI-путь от этого не зависит.

---

## 8. Node.js

Если Node уже есть — используем его. Если нет — ставим LTS в `~/.local/node` без Homebrew.

```bash
umask 077
ENV_FILE="$HOME/.config/claude-proxy/env.sh"
NODE_BIN="$(command -v node || true)"

# LaunchDaemon requires an absolute path, not an alias/function.
case "$NODE_BIN" in
  /*) ;;
  *) NODE_BIN="" ;;
esac

# Need Node 18+ for the proxy scripts.
if [ -n "$NODE_BIN" ]; then
  NODE_MAJOR="$("$NODE_BIN" -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  [ "$NODE_MAJOR" -ge 18 ] 2>/dev/null || NODE_BIN=""
fi

if [ -z "$NODE_BIN" ]; then
  NODE_VERSION="v22.23.5"
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ]; then
    NODE_ARCH="arm64"
  else
    NODE_ARCH="x64"
  fi

  mkdir -p "$HOME/.local/node"
  curl -fL --max-time 240 \
    "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-darwin-${NODE_ARCH}.tar.gz" \
    -o /tmp/node.tar.gz

  rm -rf "$HOME/.local/node"
  mkdir -p "$HOME/.local/node"
  tar -xzf /tmp/node.tar.gz -C "$HOME/.local/node" --strip-components=1
  ln -sf "$HOME/.local/node/bin/node" "$HOME/.local/bin/node"
  NODE_BIN="$HOME/.local/node/bin/node"
fi

grep -v '^NODE_BIN=' "$ENV_FILE" > "$ENV_FILE.tmp" || true
printf 'NODE_BIN="%s"\n' "$NODE_BIN" >> "$ENV_FILE.tmp"
mv "$ENV_FILE.tmp" "$ENV_FILE"
chmod 600 "$ENV_FILE"
source "$ENV_FILE"

"$NODE_BIN" -v
```

Ожидаемо: `v22.x` или новее. `NODE_BIN` должен быть абсолютным путём — он попадёт в LaunchDaemon и сохранится в env-файле.

---

## 9. SNI-прокси

Создай папку и файл. Скрипт ниже сам подставит хост, порт и креды из env-файла (`PROXY_FALLBACK_HOST:PROXY_PORT`). Если у провайдера один хост — это тот же `PROXY_HOST`.

```bash
source "$HOME/.config/claude-proxy/env.sh"
umask 077
mkdir -p "$APP_DIR"

cat > "$APP_DIR/sni-proxy.js" <<'EOF'
// INVARIANT: Claude traffic may only leave through this SNI proxy.
// If the proxy is down, the connection must fail; never fall back to DIRECT.
const net = require('net');

const LISTEN_HOST = process.env.LISTEN_HOST || '127.0.0.1';
const LISTEN_PORT = parseInt(process.env.LISTEN_PORT || '443', 10);

const PROXY_HOST = '__PROXY_HOST__';
const PROXY_PORT = parseInt('__PROXY_PORT__', 10);
const PROXY_USER = '__PROXY_USER__';
const PROXY_PASS = '__PROXY_PASS__';
const TARGET_PORT = 443;
const MAX_HELLO = 65536;

function isAllowedClient(addr) {
  if (!addr) return false;
  const a = addr.replace(/^::ffff:/, '');
  if (a === '127.0.0.1' || a === '::1') return true;
  const p = a.split('.').map(Number);
  return p.length === 4 && p[0] === 100 && p[1] >= 64 && p[1] <= 127;
}

function parseSNI(buf) {
  if (buf.length < 5) return { needMore: true };
  if (buf[0] !== 0x16) return { error: 'not tls' };
  const recordLen = buf.readUInt16BE(3);
  if (buf.length < 5 + recordLen) return { needMore: true };
  if (buf[5] !== 0x01) return { error: 'not client hello' };

  let p = 9;
  p += 2;
  p += 32;
  if (p >= buf.length) return { needMore: true };

  const sessionIdLen = buf[p];
  p += 1 + sessionIdLen;
  if (p + 2 > buf.length) return { needMore: true };

  const cipherLen = buf.readUInt16BE(p);
  p += 2 + cipherLen;
  if (p + 1 > buf.length) return { needMore: true };

  const compLen = buf[p];
  p += 1 + compLen;
  if (p + 2 > buf.length) return { needMore: true };

  const extLen = buf.readUInt16BE(p);
  p += 2;
  const extEnd = Math.min(p + extLen, 5 + recordLen);

  while (p + 4 <= extEnd) {
    const type = buf.readUInt16BE(p);
    const len = buf.readUInt16BE(p + 2);
    const dataStart = p + 4;
    const dataEnd = dataStart + len;
    if (dataEnd > buf.length) return { needMore: true };

    if (type === 0x0000) {
      let q = dataStart;
      if (q + 2 > dataEnd) return { error: 'bad sni list' };
      q += 2;
      if (q + 3 > dataEnd) return { error: 'bad sni entry' };
      const nameType = buf[q];
      q += 1;
      const nameLen = buf.readUInt16BE(q);
      q += 2;
      if (nameType === 0 && q + nameLen <= dataEnd) {
        return { sni: buf.slice(q, q + nameLen).toString('ascii') };
      }
    }
    p = dataEnd;
  }
  return { error: 'no sni' };
}

function connectViaProxy(sni, cb) {
  const upstream = net.connect(PROXY_PORT, PROXY_HOST);
  let response = Buffer.alloc(0);
  let settled = false;

  const fail = (err) => {
    if (settled) return;
    settled = true;
    upstream.destroy();
    cb(err);
  };

  const onData = (chunk) => {
    response = Buffer.concat([response, chunk]);
    const idx = response.indexOf('\r\n\r\n');
    if (idx === -1) return;
    const head = response.slice(0, idx).toString('latin1');
    const status = head.split('\r\n')[0] || '';
    upstream.removeListener('data', onData);
    if (!/^HTTP\/1\.[01] 200/.test(status)) {
      return fail(new Error('proxy status: ' + status));
    }
    settled = true;
    upstream.setTimeout(0);
    cb(null, upstream, response.slice(idx + 4));
  };

  upstream.setTimeout(15000, () => fail(new Error('proxy timeout')));
  upstream.on('connect', () => {
    const auth = Buffer.from(PROXY_USER + ':' + PROXY_PASS).toString('base64');
    upstream.write(
      'CONNECT ' + sni + ':' + TARGET_PORT + ' HTTP/1.1\r\n' +
      'Host: ' + sni + ':' + TARGET_PORT + '\r\n' +
      'Proxy-Authorization: Basic ' + auth + '\r\n' +
      'Proxy-Connection: Keep-Alive\r\n\r\n'
    );
  });
  upstream.on('data', onData);
  upstream.on('error', fail);
}

const server = net.createServer((client) => {
  if (!isAllowedClient(client.remoteAddress)) {
    client.destroy();
    return;
  }
  client.setTimeout(15000);
  let buf = Buffer.alloc(0);
  let started = false;

  const onData = (chunk) => {
    if (started) return;
    buf = Buffer.concat([buf, chunk]);
    if (buf.length > MAX_HELLO) {
      client.destroy();
      return;
    }
    const parsed = parseSNI(buf);
    if (parsed.needMore) return;
    if (parsed.error || !parsed.sni) {
      client.destroy();
      return;
    }

    started = true;
    client.removeListener('data', onData);
    client.pause();
    const sni = parsed.sni;

    connectViaProxy(sni, (err, upstream, extra) => {
      if (err) {
        client.destroy();
        return;
      }
      console.log(new Date().toISOString(), 'CONNECT', sni, '->', PROXY_HOST + ':' + PROXY_PORT);
      if (extra && extra.length) client.write(extra);
      upstream.write(buf);
      client.pipe(upstream);
      upstream.pipe(client);
      client.resume();
    });
  };

  client.on('data', onData);
  client.on('error', () => client.destroy());
});

server.on('error', (err) => {
  console.error(new Date().toISOString(), 'server error:', err.message);
  process.exit(1);
});

server.listen(LISTEN_PORT, LISTEN_HOST, () => {
  console.log(new Date().toISOString(), 'listening on', LISTEN_HOST + ':' + LISTEN_PORT);
});
EOF

"$NODE_BIN" - "$APP_DIR/sni-proxy.js" <<'JS'
const fs = require('fs');
const p = process.argv[2];
for (const k of ['PROXY_FALLBACK_HOST', 'PROXY_PORT', 'PROXY_USER', 'PROXY_PASS']) {
  if (!process.env[k]) { console.error('missing ' + k); process.exit(1); }
}
let s = fs.readFileSync(p, 'utf8');
s = s.replaceAll("'__PROXY_HOST__'", JSON.stringify(process.env.PROXY_FALLBACK_HOST));
s = s.replaceAll("'__PROXY_PORT__'", JSON.stringify(process.env.PROXY_PORT));
s = s.replaceAll("'__PROXY_USER__'", JSON.stringify(process.env.PROXY_USER));
s = s.replaceAll("'__PROXY_PASS__'", JSON.stringify(process.env.PROXY_PASS));
fs.writeFileSync(p, s);
JS

chmod 600 "$APP_DIR/sni-proxy.js"
```

Проверь, что заглушки заменены, но **не выводи файл в чат**:

```bash
if grep -n "__PROXY_" "$APP_DIR/sni-proxy.js"; then
  echo "FAIL: placeholders left in sni-proxy.js"
  exit 1
fi
```

Синтаксис:

```bash
"$NODE_BIN" --check "$APP_DIR/sni-proxy.js"
```

---

## 10. LaunchDaemon для SNI

```bash
source "$HOME/.config/claude-proxy/env.sh"

sudo tee "$SNI_PLIST" >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>EnvironmentVariables</key>
  <dict>
    <key>LISTEN_HOST</key>
    <string>0.0.0.0</string>
    <key>LISTEN_PORT</key>
    <string>443</string>
  </dict>
  <key>KeepAlive</key>
  <true/>
  <key>Label</key>
  <string>com.local.claude-sni</string>
  <key>ProgramArguments</key>
  <array>
    <string>${NODE_BIN}</string>
    <string>${APP_DIR}/sni-proxy.js</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/var/log/claude-sni.err.log</string>
  <key>StandardOutPath</key>
  <string>/var/log/claude-sni.log</string>
  <key>ThrottleInterval</key>
  <integer>5</integer>
</dict>
</plist>
EOF

sudo chown root:wheel "$SNI_PLIST"
sudo chmod 644 "$SNI_PLIST"

sudo launchctl bootout system/com.local.claude-sni 2>/dev/null || true
sudo launchctl bootstrap system "$SNI_PLIST"
```

Проверка:

```bash
sudo lsof -nP -iTCP:443 -sTCP:LISTEN
curl --noproxy '*' -sS --max-time 20 --resolve claude.ai:443:127.0.0.1 \
  https://claude.ai/cdn-cgi/trace | tee /tmp/sni-trace.txt

grep -qx "ip=${EXPECTED_EXIT_IP}" /tmp/sni-trace.txt || {
  echo "FAIL: SNI path did not use ${PROXY_HOST}"
  sudo tail -30 /var/log/claude-sni.err.log
  exit 1
}
```

Если не работает — смотри `/var/log/claude-sni.err.log` и `/var/log/claude-sni.log`. Частая причина: неверные креды или 443 занят.

Если macOS Application Firewall спросит про входящие соединения для `node`, нажми **Allow** — иначе телефонный/Tailscale-путь может не работать. Локальный путь Claude (127.0.0.1) работает и без этого.

---

## 11. Локальный DNS

```bash
source "$HOME/.config/claude-proxy/env.sh"

cat > "$APP_DIR/dns.js" <<'EOF'
// INVARIANT: Claude domains resolve ONLY to ANSWER_IP.
// Non-Claude queries are not used by /etc/resolver; they are answered
// with ANSWER_IP too when FORWARD=false, so never point system DNS here.
const dgram = require('dgram');
const net = require('net');

const ADDR = process.env.LISTEN_ADDR || '127.0.0.1';
const PORT = parseInt(process.env.LISTEN_PORT || '5354', 10);
const ANSWER = (process.env.ANSWER_IP || '127.0.0.1').split('.').map(Number);
const FORWARD = (process.env.FORWARD || 'false') === 'true';
const UPSTREAM = process.env.UPSTREAM || '1.1.1.1';
const UPSTREAM_PORT = parseInt(process.env.UPSTREAM_PORT || '53', 10);
const TTL = 1;

const CLAUDE_DOMAINS = ['claude.ai', 'claude.com', 'anthropic.com', 'claudeusercontent.com'];

function isClaude(name) {
  const n = String(name || '').toLowerCase().replace(/\.$/, '');
  return CLAUDE_DOMAINS.some((d) => n === d || n.endsWith('.' + d));
}

function parseQuestion(msg) {
  let off = 12;
  const labels = [];
  while (off < msg.length) {
    const len = msg[off];
    if (len === 0) { off++; break; }
    if ((len & 0xc0) !== 0) { off += 2; break; }
    labels.push(msg.slice(off + 1, off + 1 + len).toString('ascii'));
    off += 1 + len;
  }
  const qtype = msg.readUInt16BE(off);
  const qclass = msg.readUInt16BE(off + 2);
  return { name: labels.join('.'), qtype, qclass, end: off + 4 };
}

function buildAnswer(msg, q) {
  const header = Buffer.alloc(12);
  msg.copy(header, 0, 0, 2);
  header.writeUInt16BE(0x8180, 2);
  header.writeUInt16BE(1, 4);
  const isA = q.qtype === 1;
  header.writeUInt16BE(isA ? 1 : 0, 6);
  header.writeUInt16BE(0, 8);
  header.writeUInt16BE(0, 10);

  const question = msg.slice(12, q.end);
  let answer = Buffer.alloc(0);
  if (isA) {
    answer = Buffer.alloc(16);
    answer.writeUInt16BE(0xc00c, 0);
    answer.writeUInt16BE(1, 2);
    answer.writeUInt16BE(1, 4);
    answer.writeUInt32BE(TTL, 6);
    answer.writeUInt16BE(4, 10);
    answer[12] = ANSWER[0];
    answer[13] = ANSWER[1];
    answer[14] = ANSWER[2];
    answer[15] = ANSWER[3];
  }
  return Buffer.concat([header, question, answer]);
}

function buildServfail(msg, q) {
  const header = Buffer.alloc(12);
  msg.copy(header, 0, 0, 2);
  header.writeUInt16BE(0x8182, 2);
  header.writeUInt16BE(1, 4);
  header.writeUInt16BE(0, 6);
  header.writeUInt16BE(0, 8);
  header.writeUInt16BE(0, 10);
  return Buffer.concat([header, msg.slice(12, q.end)]);
}

function forwardUdp(msg, cb) {
  const sock = dgram.createSocket('udp4');
  let done = false;
  const finish = (err, res) => {
    if (done) return;
    done = true;
    try { sock.close(); } catch (_) {}
    cb(err, res);
  };
  const timer = setTimeout(() => finish(new Error('timeout')), 4000);
  sock.on('message', (res) => { clearTimeout(timer); finish(null, res); });
  sock.on('error', (err) => { clearTimeout(timer); finish(err); });
  sock.send(msg, UPSTREAM_PORT, UPSTREAM);
}

function forwardTcp(msg, cb) {
  const sock = net.connect(UPSTREAM_PORT, UPSTREAM);
  let buf = Buffer.alloc(0);
  let done = false;
  const finish = (err, res) => {
    if (done) return;
    done = true;
    try { sock.destroy(); } catch (_) {}
    cb(err, res);
  };
  const timer = setTimeout(() => finish(new Error('timeout')), 5000);
  sock.on('connect', () => {
    const out = Buffer.alloc(2 + msg.length);
    out.writeUInt16BE(msg.length, 0);
    msg.copy(out, 2);
    sock.write(out);
  });
  sock.on('data', (chunk) => {
    buf = Buffer.concat([buf, chunk]);
    if (buf.length < 2) return;
    const len = buf.readUInt16BE(0);
    if (buf.length < 2 + len) return;
    clearTimeout(timer);
    finish(null, buf.slice(2, 2 + len));
  });
  sock.on('error', (err) => { clearTimeout(timer); finish(err); });
}

process.on('uncaughtException', (err) => {
  console.error(new Date().toISOString(), 'uncaught:', err.message);
});
process.on('unhandledRejection', (err) => {
  console.error(new Date().toISOString(), 'unhandled:', err && err.message ? err.message : err);
});

const udp = dgram.createSocket('udp4');
udp.on('message', (msg, rinfo) => {
  let q;
  try { q = parseQuestion(msg); } catch (_) { return; }
  if (!FORWARD || isClaude(q.name)) {
    udp.send(buildAnswer(msg, q), rinfo.port, rinfo.address);
    return;
  }
  forwardUdp(msg, (err, res) => {
    udp.send(err ? buildServfail(msg, q) : res, rinfo.port, rinfo.address);
  });
});
udp.on('error', (err) => {
  console.error('udp error:', err.message);
});
udp.bind(PORT, ADDR);

const tcp = net.createServer((sock) => {
  sock.on('error', () => {
    try { sock.destroy(); } catch (_) {}
  });
  let buf = Buffer.alloc(0);
  sock.on('data', (chunk) => {
    buf = Buffer.concat([buf, chunk]);
    while (buf.length >= 2) {
      const len = buf.readUInt16BE(0);
      if (buf.length < 2 + len) break;
      const msg = buf.slice(2, 2 + len);
      buf = buf.slice(2 + len);

      let q;
      try { q = parseQuestion(msg); } catch (_) { continue; }

      const respond = (res) => {
        const out = Buffer.alloc(2 + res.length);
        out.writeUInt16BE(res.length, 0);
        res.copy(out, 2);
        sock.write(out);
      };

      if (!FORWARD || isClaude(q.name)) {
        respond(buildAnswer(msg, q));
      } else {
        forwardTcp(msg, (err, res) => respond(err ? buildServfail(msg, q) : res));
      }
    }
  });
});
tcp.on('error', (err) => {
  console.error('tcp error:', err.message);
});
tcp.listen(PORT, ADDR);
EOF

chmod 600 "$APP_DIR/dns.js"
"$NODE_BIN" --check "$APP_DIR/dns.js"
```

LaunchAgent:

```bash
source "$HOME/.config/claude-proxy/env.sh"

cat > "$DNS_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>EnvironmentVariables</key>
  <dict>
    <key>ANSWER_IP</key>
    <string>127.0.0.1</string>
    <key>FORWARD</key>
    <string>false</string>
    <key>LISTEN_ADDR</key>
    <string>127.0.0.1</string>
    <key>LISTEN_PORT</key>
    <string>5354</string>
  </dict>
  <key>KeepAlive</key>
  <true/>
  <key>Label</key>
  <string>com.local.claude-dns</string>
  <key>ProgramArguments</key>
  <array>
    <string>${NODE_BIN}</string>
    <string>${APP_DIR}/dns.js</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>${HOME}/Library/Logs/claude-dns.err.log</string>
  <key>StandardOutPath</key>
  <string>${HOME}/Library/Logs/claude-dns.log</string>
  <key>ThrottleInterval</key>
  <integer>5</integer>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/com.local.claude-dns" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$DNS_PLIST"
```

Проверка:

```bash
dig +short @127.0.0.1 -p 5354 claude.ai A
dig +short @127.0.0.1 -p 5354 api.anthropic.com A
```

Ожидаемо: `127.0.0.1` и `127.0.0.1`.

---

## 12. `/etc/resolver`

```bash
source "$HOME/.config/claude-proxy/env.sh"

sudo mkdir -p /etc/resolver

for d in $CLAUDE_DOMAINS; do
  sudo tee "/etc/resolver/$d" >/dev/null <<'EOF'
nameserver 127.0.0.1
port 5354
EOF
  sudo chown root:wheel "/etc/resolver/$d"
  sudo chmod 644 "/etc/resolver/$d"
done

sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder 2>/dev/null || true
```

Проверка:

```bash
for d in $CLAUDE_DOMAINS; do
  printf "%-24s -> " "$d"
  dscacheutil -q host -a name "$d" 2>/dev/null | awk '/ip_address/{print $2; exit}'
done
```

Ожидаемо: все четыре домена → `127.0.0.1`.

Если добавляешь новый Claude-домен — обнови сразу четыре места: массив `CLAUDE_DOMAINS` в `dns.js`, список `CLAUDE_DOMAINS` в env, файл в `/etc/resolver` и правило в `config.yaml` mihomo.

Проверка поддомена:

```bash
dig +short "zz$(date +%s).claude.ai" A
```

Ожидаемо: `127.0.0.1` или пусто/таймаут. **Не** публичный IP. Если вернулся публичный IP — остановись, resolver не работает.

---

## 13. Отключаем Chrome DoH

Если Chrome использует Secure DNS, он обойдёт `/etc/resolver`.

```bash
sudo mkdir -p "/Library/Managed Preferences"

sudo tee "/Library/Managed Preferences/com.google.Chrome.plist" >/dev/null <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>DnsOverHttpsMode</key>
  <string>off</string>
</dict>
</plist>
EOF

sudo chown root:wheel "/Library/Managed Preferences/com.google.Chrome.plist"
sudo chmod 644 "/Library/Managed Preferences/com.google.Chrome.plist"
```

Если файл политики уже существовал — не перезаписывай его слепо: сохрани бэкап и добавь только `DnsOverHttpsMode=off`.

Если Chrome не видит политику, продублируй тот же plist в `/Library/Managed Preferences/$(whoami)/com.google.Chrome.plist` (тоже `root:wheel`, `644`).

Перезапусти Chrome. Проверь:

- `chrome://policy` → `DnsOverHttpsMode` = `off`.
- `chrome://settings/security` → «Use secure DNS» выключен.

Если пользуешься Firefox: `about:config` → `network.trr.mode` = `5` (off), прокси — системный или manual `127.0.0.1:7890`. Safari отдельной DoH-настройки не имеет.

Если в Chrome стоит proxy-расширение или ручной прокси — выключи: Chrome должен использовать системный прокси `127.0.0.1:7890`.

---

## 14. Обёртка для Claude Code

Добавь в `~/.zshrc` (или `~/.bash_profile`, если shell не zsh). Не дублируй, если уже есть.

```bash
RC="$HOME/.zshrc"
case "$SHELL" in
  *bash) RC="$HOME/.bash_profile" ;;
esac

grep -q "Claude Code -> local mihomo" "$RC" 2>/dev/null || cat >> "$RC" <<'EOF'

# Claude Code -> local mihomo proxy (fail-closed). Remove to disable.
claude() {
  HTTP_PROXY=http://127.0.0.1:7890 \
  HTTPS_PROXY=http://127.0.0.1:7890 \
  NO_PROXY=localhost,127.0.0.1 \
  command claude "$@"
}
EOF

case "$SHELL" in
  *zsh)  zsh  -ic 'type claude' 2>/dev/null || true ;;
  *bash) bash -ic 'type claude' 2>/dev/null || true ;;
esac
```

Если `claude` ещё не установлен — функция просто не сработает до установки. Это нормально.

---

## 15. `verify.sh`

Скрипт лежит в репозитории — копируй его, не переписывай вручную:

```bash
source "$HOME/.config/claude-proxy/env.sh"
cp runbooks/verify.sh "$APP_DIR/verify.sh"
chmod +x "$APP_DIR/verify.sh"
"$APP_DIR/verify.sh"
```

Скрипт сам читает `~/.config/claude-proxy/env.sh`, сравнивает оба Claude-пути с
`EXPECTED_EXIT_IP` и проверяет, что прямой IP другой. `dns-ts` проверяется
только если включён Tailscale-путь (§17).

Ожидаемо:

- `sni`, `dns-local`, `mihomo` — `running`; `dns-ts` — если включён.
- `claude.ai local -> 127.0.0.1`.
- Оба `claude ->` — `EXPECTED_EXIT_IP`.
- `other ->` — **не** `EXPECTED_EXIT_IP`.
- IPv6 — fail или тот же прокси-IP, но **не** прямой IPv6.
- В конце — `RESULT: all checks passed`.

---

## 16. Проверки fail-closed

Выполняй по одному тесту, после каждого возвращай демон обратно. Перед тестами убери proxy-переменные из shell:

```bash
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NO_PROXY no_proxy
```

### 16.1. mihomo упал

```bash
launchctl bootout "gui/$(id -u)/com.local.mihomo" 2>/dev/null || true

if curl -sS --max-time 8 -x http://127.0.0.1:7890 https://claude.ai/cdn-cgi/trace; then
  echo "FAIL: mihomo path still works while mihomo is down"
else
  echo "OK: mihomo path fails closed"
fi

launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.local.mihomo.plist"
sleep 2
```

Ожидаемо: `connection refused` / ошибка. Не должен сработать прямой выход.

### 16.2. SNI упал

```bash
sudo launchctl bootout system/com.local.claude-sni 2>/dev/null || true

if curl --noproxy '*' -sS --max-time 8 https://claude.ai/cdn-cgi/trace; then
  echo "FAIL: DNS/SNI path still works while SNI is down"
else
  echo "OK: DNS/SNI path fails closed"
fi

sudo launchctl bootstrap system /Library/LaunchDaemons/com.local.claude-sni.plist
sleep 1
```

Ожидаемо: ошибка соединения. Если `curl` вернул публичный IP — утечка, остановись.

### 16.3. DNS упал

```bash
launchctl bootout "gui/$(id -u)/com.local.claude-dns" 2>/dev/null || true

OUT="$(dig +short "zz$(date +%s).claude.ai" A 2>/dev/null)"
echo "DNS answer: ${OUT:-<empty>}"

case "$OUT" in
  ""|"127.0.0.1") echo "OK: no public fallback" ;;
  *) echo "FAIL: public DNS answer, resolver is leaking"; exit 1 ;;
esac

launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.local.claude-dns.plist"
sleep 1
```

Ожидаемо: пусто или `127.0.0.1`, но не публичный IP.

### 16.4. IPv6

```bash
curl --noproxy '*' -6 -sS --max-time 8 https://claude.ai/cdn-cgi/trace || echo "IPv6 fails (good)"
```

Если вернулся прямой IPv6 — остановись и разберись с IPv6 (mihomo `ipv6: false`, DNS не должен отдавать AAAA).

### 16.5. Финальная проверка

```bash
source "$HOME/.config/claude-proxy/env.sh"
"$APP_DIR/verify.sh"
```

Все демоны снова `running`, оба Claude-пути дают `EXPECTED_EXIT_IP`, прямой IP — другой.

---

## 17. Опционально: телефон через Tailscale

Делай только если пользователь явно хочет, чтобы телефон ходил в Claude через этот Mac. Если не просили — пропусти.

```bash
source "$HOME/.config/claude-proxy/env.sh"
TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
if [ ! -x "$TS_BIN" ]; then
  echo "Tailscale not installed; skip"
else
  TS_IP="$("$TS_BIN" ip -4 2>/dev/null | head -1)"
  echo "TS_IP=$TS_IP"
fi
```

Если `TS_IP` пустой — Tailscale не поднят, пропусти.

LaunchDaemon `com.local.claude-dns-ts`:

```bash
source "$HOME/.config/claude-proxy/env.sh"
TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
TS_IP="$("$TS_BIN" ip -4 2>/dev/null | head -1)"
[ -n "$TS_IP" ] || { echo "TS_IP is empty; skip Tailscale section"; exit 1; }

# Сохрани IP в env, чтобы verify.sh проверял телефонный путь.
ENV_FILE="$HOME/.config/claude-proxy/env.sh"
grep -v '^TAILSCALE_IP=' "$ENV_FILE" > "$ENV_FILE.tmp"
printf 'TAILSCALE_IP="%s"\n' "$TS_IP" >> "$ENV_FILE.tmp"
mv "$ENV_FILE.tmp" "$ENV_FILE"
chmod 600 "$ENV_FILE"
source "$ENV_FILE"

sudo tee /Library/LaunchDaemons/com.local.claude-dns-ts.plist >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>EnvironmentVariables</key>
  <dict>
    <key>ANSWER_IP</key>
    <string>${TS_IP}</string>
    <key>FORWARD</key>
    <string>true</string>
    <key>LISTEN_ADDR</key>
    <string>${TS_IP}</string>
    <key>LISTEN_PORT</key>
    <string>53</string>
    <key>UPSTREAM</key>
    <string>1.1.1.1</string>
  </dict>
  <key>KeepAlive</key>
  <true/>
  <key>Label</key>
  <string>com.local.claude-dns-ts</string>
  <key>ProgramArguments</key>
  <array>
    <string>${NODE_BIN}</string>
    <string>${APP_DIR}/dns.js</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardErrorPath</key>
  <string>/var/log/claude-dns-ts.err.log</string>
  <key>StandardOutPath</key>
  <string>/var/log/claude-dns-ts.log</string>
  <key>ThrottleInterval</key>
  <integer>5</integer>
</dict>
</plist>
EOF

sudo chown root:wheel /Library/LaunchDaemons/com.local.claude-dns-ts.plist
sudo chmod 644 /Library/LaunchDaemons/com.local.claude-dns-ts.plist
sudo launchctl bootout system/com.local.claude-dns-ts 2>/dev/null || true
sudo launchctl bootstrap system /Library/LaunchDaemons/com.local.claude-dns-ts.plist
```

Проверка:

```bash
dig +short @"$TS_IP" -p 53 claude.ai A
```

Ожидаемо: `$TS_IP`.

В Tailscale admin → DNS добавь nameserver `$TS_IP` для устройств, которым нужен телефонный путь. Если Tailscale IP изменился — обнови plist и admin DNS.

**Важно:** если на Mac стоит другой VPN (например, Sota), проверь, что маршрут до `$TS_IP` идёт в Tailscale-интерфейс, а не в чужой `utun`:

```bash
route -n get "$TS_IP"
```

Если интерфейс не Tailscale — сначала почини маршрутизацию, иначе телефонный путь будет ломаться.

---

## 18. Удаление / откат

```bash
source "$HOME/.config/claude-proxy/env.sh"

sudo launchctl bootout system/com.local.claude-sni 2>/dev/null || true
sudo launchctl bootout system/com.local.claude-dns-ts 2>/dev/null || true
launchctl bootout "gui/$(id -u)/com.local.claude-dns" 2>/dev/null || true
launchctl bootout "gui/$(id -u)/com.local.mihomo" 2>/dev/null || true

sudo rm -f "$SNI_PLIST"
sudo rm -f /Library/LaunchDaemons/com.local.claude-dns-ts.plist
rm -f "$DNS_PLIST"
rm -f "$MIHOMO_PLIST"

sudo rm -f /etc/resolver/claude.ai /etc/resolver/claude.com \
  /etc/resolver/anthropic.com /etc/resolver/claudeusercontent.com

sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder 2>/dev/null || true
```

Системный прокси выключить:

```bash
networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | while IFS= read -r SVC; do
  [ -z "$SVC" ] && continue
  sudo networksetup -setwebproxystate "$SVC" off
  sudo networksetup -setsecurewebproxystate "$SVC" off
done
```

Chrome policy: удаляй только если файл создан этим runbook и не содержит других политик. Если он существовал раньше — восстанови бэкап.

Файлы:

```bash
source "$HOME/.config/claude-proxy/env.sh"
rm -rf "$APP_DIR"
rm -rf "$HOME/.config/mihomo"
rm -f "$HOME/.local/bin/mihomo"
rm -rf "$HOME/.config/claude-proxy"
```

Node удаляй только если он был поставлен этим runbook и больше не нужен. Функцию `claude` из `~/.zshrc` (или `~/.bash_profile`) удали вручную.

---

## 19. Безопасность и ограничения

- Креды лежат в `~/.config/claude-proxy/env.sh`, `config.yaml` и `sni-proxy.js` с правами `600`. Не коммить, не выводить, не отправлять в чат.
- Root LaunchDaemon запускает Node и JS из домашней папки пользователя. Для личного Mac это допустимо, но если хочешь строже — скопируй Node и скрипты в `/usr/local/lib/claude-proxy`, owner `root:wheel`, и обнови пути в plist.
- Не меняй `isAllowedClient` на «пускать всех». SNI-прокси не должен быть открыт в LAN.
- Не добавляй `DIRECT` в группу `CLAUDE`. Не меняй `/etc/resolver` на публичный DNS.
- Не отключай демоны «на время»: без них Claude может уйти напрямую.
- Проверь, что тариф вашего прокси-провайдера разрешает второе одновременное подключение. Если нет — второй Mac будет конфликтовать с первым.
- Это не гарантия от бана Anthropic. Контур защищает только от утечки реального IP; решение о бане принимает Anthropic.

---

## 20. Definition of done

- [ ] `mihomo` запущен, порт `7890` слушает.
- [ ] `CLAUDE` содержит только `proxy-primary`/`proxy-fallback`, без `DIRECT`.
- [ ] `curl -x http://127.0.0.1:7890 https://claude.ai/cdn-cgi/trace` → `EXPECTED_EXIT_IP`.
- [ ] `curl https://claude.ai/cdn-cgi/trace` (без proxy) → `EXPECTED_EXIT_IP` через DNS/SNI.
- [ ] `curl https://ipinfo.io/json` → не `EXPECTED_EXIT_IP`.
- [ ] `dig +short claude.ai` → `127.0.0.1`.
- [ ] SNI слушает `443`, DNS слушает `5354`.
- [ ] `/etc/resolver` содержит только четыре Claude-домена.
- [ ] Chrome DoH выключен.
- [ ] `claude` — функция с `HTTPS_PROXY`.
- [ ] Fail-closed тесты пройдены: mihomo/SNI/DNS down → Claude не идёт напрямую.
- [ ] IPv6 не даёт прямого выхода.
- [ ] Креды в файлах `600`, в чат/логи не попали.

---

## 21. Быстрый troubleshooting

- **mihomo не слушает 7890.** Проверь `~/.local/bin/mihomo -t -d ~/.config/mihomo`, затем `~/Library/Logs/mihomo.err.log`.
- **443 занят.** `sudo lsof -nP -iTCP:443 -sTCP:LISTEN`; освободи порт или останови конфликтующий сервис.
- **`claude.ai` резолвится в публичный IP.** Проверь `/etc/resolver/claude.ai`, `dig +short @127.0.0.1 -p 5354 claude.ai`, затем `sudo dscacheutil -flushcache && sudo killall -HUP mDNSResponder`.
- **Chrome игнорирует resolver.** Проверь `chrome://policy` → `DnsOverHttpsMode=off`; перезапусти Chrome; убедись, что нет proxy-расширения.
- **SNI пишет `proxy status: HTTP/1.1 407`.** Неверные креды в `sni-proxy.js`; проверь env и файл, не выводя пароль.
- **SNI/mihomo получает `HTTP/1.1 500` с `socks connect ... reset`.** Это ошибка на стороне провайдера: его edge не доходит до выходного IP. Проверь линию в панели и напиши в поддержку; конфиг тут ни при чём.
- **Провайдер ротирует выходной IP.** Контур fail-closed рассчитан на статический IP. Закрепи статический выход или возьми другую линию, иначе `EXPECTED_EXIT_IP` будет мигать.
- **Tailscale DNS падает с `EADDRNOTAVAIL`.** IP не назначен интерфейсу или другой VPN (Sota) увёл маршрут; проверь `ifconfig` и `route -n get <TS_IP>`.
- **`claude` не видит прокси.** Открой новый shell; проверь `type claude`; функция должна быть в `~/.zshrc` или `~/.bash_profile`.
