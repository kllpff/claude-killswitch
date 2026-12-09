# Главное правило: Claude только через Proxy302

## Инвариант

Домены Claude/Anthropic — `claude.ai`, `claude.com`, `anthropic.com`,
`claudeusercontent.com` и **все их поддомены** — должны резолвиться только в:

- `127.0.0.1` — на этом Mac;
- `100.65.19.113` — на телефоне через Tailscale (Mac's Tailscale IP).

Единственный выход для них — локальный SNI-прокси на Mac:

```
клиент -> 127.0.0.1:443 / 100.65.19.113:443
       -> SNI-прокси (sni-proxy.js)
       -> HTTP CONNECT us.proxy302.com:2222
       -> 198.65.51.31 (US, NTT America AS2914)
```

## Запрещено

- Добавлять Claude-домены в `MATCH,DIRECT` или любой direct/fallback.
- Отключать или менять `com.local.claude-dns`, `com.local.claude-dns-ts`,
  `com.local.claude-sni`.
- Прописывать Claude-домены на публичный DNS (1.1.1.1, 8.8.8.8, роутер).
- Включать DoH / Private DNS на устройствах, где открывается Claude.
- Использовать для Claude другой прокси, VPN или прямой выход.
- Менять `ANSWER_IP` на что-либо, кроме `127.0.0.1` / `100.65.19.113`.

## Kill-switch

Если ломается любой слой — Claude должен **падать**, а не идти напрямую:

- DNS-сервер Claude-доменов недоступен → `ENOTFOUND`, не fallback на публичный DNS;
- SNI-прокси недоступен → `connection refused`, не direct;
- Proxy302 недоступен → SNI-прокси рвёт соединение, не direct;
- Tailscale на телефоне выключен → нет DNS/маршрута до Mac, Claude не открывается.

Проверено: при остановленном локальном DNS уникальный
`zz<timestamp>.claude.ai` даёт `ENOTFOUND`, а не реальный IP.

## Проверка

```bash
~/Library/Application\ Support/ClaudeProxy/verify.sh
```

Ожидаемо:

- `claude.ai -> 127.0.0.1`
- `claude exit -> 198.65.51.31`
- `other exit -> не 198.65.51.31`
- `IPv6 claude -> 198.65.51.31` (через IPv4-mapped loopback) или fail,
  но **не** другой IP.

## Если меняется Tailscale IP Mac'а

1. `tailscale ip -4`
2. Обновить `LISTEN_ADDR`/`ANSWER_IP` в
   `/Library/LaunchDaemons/com.local.claude-dns-ts.plist`.
3. Обновить nameserver в Tailscale admin → DNS на новый IP.
4. Перезапустить `com.local.claude-dns-ts`.
