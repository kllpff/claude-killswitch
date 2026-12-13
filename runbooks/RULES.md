# Главное правило: Claude только через ваш прокси

## Инвариант

Домены Claude/Anthropic — `claude.ai`, `claude.com`, `anthropic.com`,
`claudeusercontent.com` и **все их поддомены** — должны резолвиться только в:

- `127.0.0.1` — на этом Mac;
- `<TAILSCALE_IP>` — на телефоне через Tailscale (только если включён §17;
  это Tailscale-IP **этого** Mac, а не чужой).

Единственный выход для них — локальный SNI-прокси на Mac:

```text
клиент -> 127.0.0.1:443 [/ <TAILSCALE_IP>:443]
       -> SNI-прокси (sni-proxy.js)
       -> HTTP CONNECT $PROXY_FALLBACK_HOST:$PROXY_PORT
       -> $EXPECTED_EXIT_IP
```

`$PROXY_HOST`, `$PROXY_FALLBACK_HOST`, `$PROXY_PORT`, `$PROXY_USER`,
`$PROXY_PASS`, `$EXPECTED_EXIT_IP` берутся из
`~/.config/claude-proxy/env.sh` (шаблон — `configs/env.example.sh`). Подходит
любой HTTP CONNECT-прокси с Basic auth и **статическим** выходным IP; Proxy302 —
просто пример провайдера. SNI ходит через `PROXY_FALLBACK_HOST`; если у
провайдера один хост — продублируй его в оба значения.

## Запрещено

- Добавлять Claude-домены в `MATCH,DIRECT` или любой direct/fallback.
- Отключать или менять `com.local.claude-dns`, `com.local.claude-dns-ts`,
  `com.local.claude-sni`.
- Прописывать Claude-домены на публичный DNS (1.1.1.1, 8.8.8.8, роутер).
- Включать DoH / Private DNS на устройствах, где открывается Claude.
- Использовать для Claude другой прокси, VPN или прямой выход.
- Менять `ANSWER_IP` на что-либо, кроме `127.0.0.1` / Tailscale IP этого Mac.

## Kill-switch

Если ломается любой слой — Claude должен **падать**, а не идти напрямую:

- DNS-сервер Claude-доменов недоступен → `ENOTFOUND`, не fallback на публичный DNS;
- SNI-прокси недоступен → `connection refused`, не direct;
- прокси недоступен → SNI-прокси рвёт соединение, не direct;
- Tailscale на телефоне выключен → нет DNS/маршрута до Mac, Claude не открывается.

Проверено: при остановленном локальном DNS уникальный
`zz<timestamp>.claude.ai` даёт `ENOTFOUND`, а не реальный IP.

## Проверка

```bash
~/Library/Application\ Support/ClaudeProxy/verify.sh
```

Ожидаемо:

- `claude.ai -> 127.0.0.1`
- `claude exit -> $EXPECTED_EXIT_IP` (оба пути: DNS/SNI и mihomo)
- `other exit -> не $EXPECTED_EXIT_IP`
- `IPv6 claude -> $EXPECTED_EXIT_IP` (через IPv4-mapped loopback) или fail,
  но **не** другой IP.

## Если меняется Tailscale IP Mac'а

1. `tailscale ip -4`
2. Обновить `LISTEN_ADDR`/`ANSWER_IP` в
   `/Library/LaunchDaemons/com.local.claude-dns-ts.plist`.
3. Обновить nameserver в Tailscale admin → DNS на новый IP.
4. Перезапустить `com.local.claude-dns-ts`.
