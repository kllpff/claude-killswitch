# Claude cleanup на macOS — сценарий для агента

**Триггер:** пользователь пишет «запусти сценарий чистки», «почисти Claude»,
«удали хвосты Claude/Anthropic».

Этот сценарий удаляет **локальные** данные Claude / Anthropic с Mac. Он не
является способом обойти бан, блокировку аккаунта или ограничения сервиса:
аккаунт, телефон, платёж, адрес и устройство этим не меняются.

## Что делает

- Claude Code: `~/.claude.json` (userID/oauthAccount), история, сессии,
  транскрипты, телеметрия, кеши, `~/.local/share/claude`, бинарь `claude`.
- Claude Desktop: `~/Library/Application Support/Claude`, `Claude-3p`,
  `ClaudeProxy`, кеши, Preferences, HTTP/WebKit storage, логи.
- LaunchAgent `com.local.claude-dns` и процессы `ClaudeProxy` / `claude-dns` /
  `sni-proxy`.
- Keychain: `Claude Safe Storage`, `Claude Code-credentials`,
  `Claude Code-write-check`, `Claude Key`.
- По флагу `--chrome`: cookies `claude.ai` / `anthropic.com` в Chrome.

По умолчанию **сохраняются** `~/.claude/skills`, `CLAUDE.md`, `RTK.md`,
`settings.json`, `mcp.json` и плагины. Перед удалением делается бэкап в
`~/Downloads/claude-cleanup-backup-YYYYmmdd-HHMMSS`.

## Что должен сделать агент

1. Проверить, что это macOS:

   ```bash
   uname -s
   ```

   Не `Darwin` — остановиться.

2. Показать пользователю справку и dry-run:

   ```bash
   bash runbooks/clean-claude.sh --help
   bash runbooks/clean-claude.sh --dry-run
   ```

3. Показать вывод dry-run и явно спросить, что удалять:

   - обычная чистка (скиллы/настройки остаются) — `--yes`;
   - всё, включая `~/.claude` — `--yes --full`;
   - ещё cookies Chrome — добавить `--chrome`.

   **Не запускать `--yes` без подтверждения пользователя.** `--full` —
   отдельное подтверждение: он удаляет скиллы и настройки Claude Code (бэкап
   всё равно останется).

4. Запустить выбранный вариант:

   ```bash
   bash runbooks/clean-claude.sh --yes
   # или
   bash runbooks/clean-claude.sh --yes --full --chrome
   ```

5. Проверить результат:

   ```bash
   test ! -e "$HOME/.claude.json" && echo "claude.json: clean"
   test ! -e "$HOME/Library/Application Support/Claude" && echo "Claude.app data: clean"
   test ! -e "$HOME/Library/Application Support/ClaudeProxy" && echo "ClaudeProxy: clean"
   test ! -e "$HOME/Library/LaunchAgents/com.local.claude-dns.plist" && echo "launchagent: clean"
   launchctl list 2>/dev/null | grep -i claude || true
   ps ax -o pid,command | grep -E 'ClaudeProxy|claude-dns|sni-proxy' | grep -v grep || true
   ```

6. Отчитаться: что удалено, где бэкап, что осталось (если `--full` не
   использовался — скиллы/настройки сохранены).

## Ограничения и риски

- `--full` удаляет `~/.claude` целиком, включая кастомные скиллы. По умолчанию
  этого не делать.
- Keychain-записи удаляются по имени сервиса; если macOS попросит доступ —
  пользователь должен разрешить.
- `--chrome` закрывает Chrome без сохранения вкладок; это нужно подтвердить.
  Скрипт бэкапит cookie-базы и удаляет только cookies Claude/Anthropic.
- LocalStorage/IndexedDB сайта `claude.ai` скрипт не трогает. После чистки:
  `chrome://settings/content/all?searchSubpage=claude.ai` → удалить данные сайта.
- Скрипт не удаляет системные настройки прокси, `/etc/resolver`, mihomo и
  LaunchDaemons killswitch. Если нужен полный демонтаж контура — сначала
  `runbooks/claude-killswitch-macos.md`, раздел отката, затем этот сценарий.

## Если нужно откатить

Бэкап лежит в `~/Downloads/claude-cleanup-backup-*`. Восстановление:

```bash
BACKUP="$HOME/Downloads/claude-cleanup-backup-YYYYmmdd-HHMMSS"
cp -R "$BACKUP/.claude" "$HOME/" 2>/dev/null || true
cp "$BACKUP/.claude.json" "$HOME/" 2>/dev/null || true
```

Для Desktop-конфига:

```bash
cp "$BACKUP/Library/Application Support/Claude/claude_desktop_config.json" \
   "$HOME/Library/Application Support/Claude/" 2>/dev/null || true
```

## Definition of done

- `~/.claude.json` отсутствует.
- `~/Library/Application Support/Claude` и `ClaudeProxy` отсутствуют.
- LaunchAgent и процессы прокси не находятся.
- Keychain-записи Claude отсутствуют или явно недоступны.
- Пользователь получил путь к бэкапу и понимает, что скиллы/настройки сохранены
  (если не было `--full`).
