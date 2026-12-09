# Orca, incy и удалённая связка — заметки

## Orca и Claude Code

Orca Chat запускает Claude Code напрямую, не через интерактивный zsh, поэтому
функция `claude()` из `~/.zshrc` в Chat не применяется. Прокси нужно задать
в двух местах:

1. **Settings → Advanced → Network**: `http://127.0.0.1:7890`,
   bypass `localhost,127.0.0.1,::1`.
2. **Settings → Agents → Claude → Переменные окружения**:
   `HTTPS_PROXY`, `HTTP_PROXY`, `NO_PROXY`.
3. Дополнительно — `env` в `~/.claude/settings.json`; он работает независимо
   от способа запуска Claude Code.

Проверка в терминале Orca и в Chat:

```bash
curl --noproxy '*' -sS https://claude.ai/cdn-cgi/trace
# ip=198.65.51.31
```

## incy

incy перехватывает DNS (fake-IP `240.0.1.28`) и очищает системный прокси,
поэтому system-wide DNS/SNI-путь ломается, и Claude может уйти через VPN-IP.

Варианты:

- **domain split-tunnel в incy**: домены Claude → `direct`, DNS для них →
  `127.0.0.1:5354`. Если incy продолжает отдавать fake-IP — не работает.
- **app-level proxy**: отдельный Chrome с `--proxy-server=127.0.0.1:7890`
  и Claude Code с `HTTPS_PROXY`. Это не system-wide, но покрывает браузер и CLI.
- **выключить incy** на время Claude — самый надёжный fail-closed вариант.

## Связка Mac ↔ домашний ПК

- **Remote Orca Server** (beta): оба Orca + Tailscale в одном tailnet; на ПК
  Settings → Remote Orca Servers → New Link → Tailscale IP → Generate Access
  Link; на Mac — Add Server → вставить ссылку.
- **SSH worktrees**: Mac владеет UI, ПК — SSH target; на Mac Settings → SSH →
  Add Target.
- Агенты выполняются на ПК, поэтому на ПК нужен свой выход через Proxy302:
  локальный mihomo/Proxy302 или Mac как шлюз по Tailscale.

## Телефон

Orca Mobile (`Orca IDE`, package `dev.orca.app`) — пульт к desktop/remote
server. Парится отдельно с каждым хостом: на хосте Pair device → код, в
приложении Pair → код. Телефон не требует прокси для Claude; агенты работают
на хосте.
