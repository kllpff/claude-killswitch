# proxy

Документация и runbook для fail-closed контура Claude на macOS: Claude-трафик
уходит только через ваш HTTP CONNECT-прокси (в примерах — Proxy302), без
DIRECT-фолбэка. Никакая конкретная линия, IP или креды в репозитории не зашиты.

> **Агенту:** начни с [`AGENTS.md`](AGENTS.md) — там порядок чтения, стоп-условия
> и критерии готовности. Дальше — `runbooks/RULES.md` и
> `runbooks/claude-killswitch-macos.md`.

## Клонирование на новую машину

```sh
git clone https://github.com/kllpff/claude-killswitch.git
cd claude-killswitch
```

Без git (если macOS просит Command Line Tools):

```sh
mkdir -p ~/claude-killswitch && cd ~/claude-killswitch
curl -L https://github.com/kllpff/claude-killswitch/archive/refs/heads/main.tar.gz | tar xz --strip-components=1
```

## Что внутри

- `runbooks/claude-killswitch-macos.md` — пошаговый runbook для OpenCode на
  другом Mac: mihomo, системный прокси, SNI-прокси, локальный DNS,
  `/etc/resolver`, Chrome DoH, проверки и откат.
- `runbooks/RULES.md` — инварианты контура.
- `runbooks/verify.sh` — быстрая проверка демонов, DNS и выходного IP.
- `runbooks/cleanup-macos.md` — сценарий полной локальной чистки Claude/Anthropic
  для агента (триггер: «запусти сценарий чистки»).
- `runbooks/clean-claude.sh` — скрипт чистки: dry-run, бэкап, удаление хвостов
  Claude Code/Desktop, Keychain и опционально cookies Chrome.
- `docs/claude-guide.html` — исходник PDF-памятки.
- `docs/Claude-гайд.pdf` — готовая PDF-памятка.
- `docs/orca-incy-notes.md` — заметки по Orca, incy и удалённой связке.
- `configs/env.example.sh` — шаблон env: хост, порт, креды и `EXPECTED_EXIT_IP`.
- `configs/mihomo.example.yaml` — пример конфига mihomo с заглушками.
- `configs/claude-settings.example.json` — пример `~/.claude/settings.json`
  с proxy env.

## Схема

```text
Claude / Chrome / Claude Code
  ├─ system proxy 127.0.0.1:7890 -> mihomo -> PROXY_HOST:PROXY_PORT
  └─ DNS claude.* -> 127.0.0.1:5354 -> SNI :443 -> PROXY_FALLBACK_HOST:PROXY_PORT
```

Оба пути должны заканчиваться на одном статическом `EXPECTED_EXIT_IP`. Если
любой слой упал — Claude должен упасть, а не уйти напрямую.

## Провайдер

Подойдёт любой HTTP CONNECT-прокси с Basic auth и **статическим** выходным IP.
Proxy302 — просто пример. Строку (host, port, user, pass) берёшь в панели
провайдера, выходной IP — из ответа `https://claude.ai/cdn-cgi/trace`.

## Креды

В репозитории нет реальных кред, IP и имён хостов. В шаблонах стоят заглушки
`__PROXY_*__` и `__EXPECTED_EXIT_IP__`. Реальные значения держи только в
локальных файлах с правами `600`; не коммить и не печатать в чат/логи.

## Быстрый старт

1. Прочитай `runbooks/claude-killswitch-macos.md`.
2. Скопируй `configs/env.example.sh` в `~/.config/claude-proxy/env.sh` и заполни
   значения своей линии.
3. Выполни preflight и установку по шагам.
4. Запусти `runbooks/verify.sh`.

## Сценарий очистки

Если нужно снести локальные хвосты Claude/Anthropic — не трогая контур
killswitch — используй отдельный сценарий:

```bash
bash runbooks/clean-claude.sh --dry-run
bash runbooks/clean-claude.sh --yes
```

Полная чистка, включая `~/.claude` и cookies Chrome:

```bash
bash runbooks/clean-claude.sh --yes --full --chrome
```

По умолчанию сохраняются скиллы и настройки Claude Code, а перед удалением
делается бэкап в `~/Downloads/claude-cleanup-backup-*`. Подробности и порядок
действий для агента — в [`runbooks/cleanup-macos.md`](runbooks/cleanup-macos.md).

Это очистка локальных данных, а не способ обойти бан или блокировку аккаунта.

## Ветка

Текущая рабочая ветка: `main`.
