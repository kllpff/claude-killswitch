# Главное правило: Claude только через ваш прокси

## Инвариант

Домены Claude/Anthropic — `claude.ai`, `claude.com`, `anthropic.com`,
`claudeusercontent.com` и **все их поддомены** — должны резолвиться только в:

- loopback этого Mac (`127.0.0.1`);
- Tailscale-адрес **этого** Mac — на телефоне, и только если включён §17.

Единственный выход для них — локальный SNI-прокси на Mac:

```text
клиент -> loopback:443 [/ Tailscale-адрес Mac:443]
       -> SNI-прокси (sni-proxy.js)
       -> HTTP CONNECT $PROXY_FALLBACK_HOST:$PROXY_PORT
       -> выходной адрес прокси (определяется на месте)
```

`$PROXY_HOST`, `$PROXY_FALLBACK_HOST`, `$PROXY_PORT`, `$PROXY_USER`,
`$PROXY_PASS` берутся из `~/.config/claude-proxy/env.sh` (шаблон —
`configs/env.example.sh`). Подходит любой HTTP CONNECT-прокси с Basic auth;
Proxy302 — просто пример провайдера. SNI ходит через `PROXY_FALLBACK_HOST`;
если у провайдера один хост — продублируй его в оба значения.

Выходной адрес нигде не задаётся и не хранится в репозитории: он берётся
запросом через прокси на месте и только сравнивается между путями.

## Запрещено

- Добавлять Claude-домены в `MATCH,DIRECT` или любой direct/fallback.
- Отключать или менять `com.local.claude-dns`, `com.local.claude-dns-ts`,
  `com.local.claude-sni`.
- Прописывать Claude-домены на публичный DNS (роутер, провайдер, любой внешний резолвер).
- Включать DoH / Private DNS на устройствах, где открывается Claude.
- Использовать для Claude другой прокси, VPN или прямой выход.
- Менять `ANSWER_IP` на что-либо, кроме loopback / Tailscale-адреса этого Mac.

## Kill-switch

Если ломается любой слой — Claude должен **падать**, а не идти напрямую:

- DNS-сервер Claude-доменов недоступен → `ENOTFOUND`, не fallback на публичный DNS;
- SNI-прокси недоступен → `connection refused`, не direct;
- прокси недоступен → SNI-прокси рвёт соединение, не direct;
- Tailscale на телефоне выключен → нет DNS/маршрута до Mac, Claude не открывается.

Проверено: при остановленном локальном DNS уникальный
`zz<timestamp>.claude.ai` даёт `ENOTFOUND`, а не реальный адрес.

## Проверка

```bash
~/Library/Application\ Support/ClaudeProxy/verify.sh
```

Ожидаемо:

- `claude.ai -> 127.0.0.1`
- оба Claude-пути (DNS/SNI и mihomo) дают **один и тот же** внешний адрес;
- обычный трафик выходит через **другой** адрес;
- IPv6 — fail или тот же адрес, но не прямой.

## Если меняется Tailscale-адрес Mac'а

1. `tailscale ip -4`
2. Обновить `LISTEN_ADDR`/`ANSWER_IP` в
   `/Library/LaunchDaemons/com.local.claude-dns-ts.plist`.
3. Обновить nameserver в Tailscale admin → DNS на новый адрес.
4. Перезапустить `com.local.claude-dns-ts`.
