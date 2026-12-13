# AGENTS.md — развернуть Claude killswitch на этом Mac

Ты — агент на **целевой машине** (macOS). Этот репозиторий самодостаточен: не ищи
runbook в других местах, работай из корня репозитория.

Если `uname -s` не `Darwin` — остановись: контур только для macOS.

## Если просят «запусти сценарий чистки»

Это отдельный режим, не установка killswitch. Читай
`runbooks/cleanup-macos.md` и действуй так:

1. `bash runbooks/clean-claude.sh --dry-run` — покажи вывод пользователю.
2. Спроси, какой вариант: обычный (`--yes`), полный (`--yes --full`) или с
   cookies Chrome (`--yes --chrome`).
3. Без подтверждения `--yes` не запускай. `--full` подтверждай отдельно: он
   удаляет `~/.claude` вместе со скиллами (бэкап делается).
4. После запуска проверь отсутствие `~/.claude.json`, Desktop-данных,
   LaunchAgent и процессов прокси; покажи путь к бэкапу.

Скрипт не трогает системный прокси, `/etc/resolver`, mihomo и
LaunchDaemons killswitch. Для полного демонтажа контура сначала откат по
`runbooks/claude-killswitch-macos.md`, потом чистка.

## Что читать (в этом порядке)

1. `runbooks/RULES.md` — инварианты. Читай первым: нарушение любого пункта =
   утечка реального IP.
2. `runbooks/claude-killswitch-macos.md` — шаги установки. Читай целиком **до**
   первого действия.
3. `configs/env.example.sh` — шаблон env; сюда попадают строка прокси и
   `EXPECTED_EXIT_IP`. Реальные значения — только в локальной копии.
4. `configs/mihomo.example.yaml`, `configs/claude-settings.example.json` — образцы
   конфигов.
5. `runbooks/new-mac-prompt.md` — короткая обёртка-промпт; этот файл её заменяет.

## Цель

Две независимые дорожки, обе заканчиваются на одном выходном IP вашего прокси
(`EXPECTED_EXIT_IP`):

```text
Claude / Chrome / Claude Code
  ├─ системный прокси 127.0.0.1:7890 → mihomo → CLAUDE → ваш прокси
  └─ DNS claude.* → 127.0.0.1:5354 → SNI-прокси :443 → ваш прокси
```

**Fail-closed:** упал любой слой — Claude падает, а не идёт напрямую. Остальной
трафик идёт `MATCH,DIRECT`.

## Перед стартом

1. Проверь машину: `sw_vers`, `uname -m`, `whoami`, `id -u`. Нужна графическая
   сессия macOS (LaunchAgents грузятся в `gui/$(id -u)`).
2. Попроси у пользователя **строку его прокси отдельным сообщением**: host, port,
   user, pass и ожидаемый статический выходной IP. Подставь их только в локальные
   файлы с правами `600`. Никогда не печатай креды в чат, логи и историю shell.
3. Выполни preflight из runbook §3.

**Стоп-условия** (остановись и спроси, не продолжай):
- любой пункт preflight красный;
- порт `443`, `7890`, `5354` или `9090` занят;
- уже установлены `com.local.*`, `~/.config/mihomo`, `ClaudeProxy` или
  `/etc/resolver/*`;
- `sudo` требует пароль, а ввести его не можешь → попроси пользователя выполнить
  `sudo -v` в терминале, откуда запущен агент;
- прямой тест прокси вернул не тот IP, что в `EXPECTED_EXIT_IP`.

## Порядок работ

Иди по разделам runbook, один шаг = один раздел:

`mihomo` → системный прокси → Node → SNI → локальный DNS → `/etc/resolver` →
Chrome DoH → обёртка `claude` → `verify.sh` → fail-closed тесты.

Не переходи к следующему разделу, пока проверка текущего не зелёная. Все команды —
в одной persistent shell-сессии; если инструмент запускает новый shell на каждый
блок, начинай блок с `source "$HOME/.config/claude-proxy/env.sh"`.

## Жёсткие правила

- В группе `CLAUDE` только `proxy-primary`/`proxy-fallback` (ваши прокси).
  Никакого `DIRECT`, `VPN`, `REJECT`-фолбэка.
- `MATCH,DIRECT` оставь для всего, что не Claude.
- `/etc/resolver` — только четыре Claude-домена, только `127.0.0.1:5354`.
- Allowlist SNI-прокси не расширяй.
- Креды — только в файлах `600`, не в git, не в чат, не в логи.
- Существующие компоненты не перезаписывай: остановись и согласуй.
- Телефон/Tailscale-путь (runbook §17) — только по явной просьбе.

## Опционально: Google AI Studio / Gemini

Если пользователь просит Gemini/AI Studio тоже через его прокси — добавь группу
`AISTUDIO` и правила из `configs/mihomo.example.yaml` (блок «Google AI Studio /
Gemini»). Это отдельная группа; `MATCH,DIRECT` для остального не трогай.

## Готово, когда

`$APP_DIR/verify.sh` показывает `sni`/`dns-local`/`mihomo` = `running`, оба
Claude-пути дают `EXPECTED_EXIT_IP`, прямой IP — другой, в конце
`RESULT: all checks passed`. Затем пройдены fail-closed тесты (§16) и
Definition of done (§20). Покажи **фактический вывод** команд, не пересказ.

## Частые грабли

- **Chrome DoH** обходит `/etc/resolver` → раздел §13, проверь `chrome://policy`.
- **`dns-ts` EADDRNOTAVAIL**: Tailscale IP ещё не поднят на момент старта демона,
  а `dns.js` глотает ошибку bind. Проверяй фактический ответ
  `dig @<TS_IP> claude.ai`, а не `launchctl print`.
- **`proxy status: HTTP/1.1 407`** от SNI — неверные креды в `sni-proxy.js`.
- **443 занят** — `sudo lsof -nP -iTCP:443 -sTCP:LISTEN`; не убивай чужой процесс.
- **`claude` не видит прокси** — открой новый shell, проверь `type claude`.

## Отчёт в конце

1. Что установлено (демоны, plists, resolver, системный прокси).
2. Фактический вывод `verify.sh`.
3. Результаты fail-closed тестов.
4. Что осталось и где нужно решение пользователя.
