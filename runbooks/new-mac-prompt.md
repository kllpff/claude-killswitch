# Промпт для разворачивания контура на новом Mac

Скопируй текст ниже в OpenCode/Claude на новом Mac. Runbook должен лежать рядом
(скопируй папку `proxy` на новую машину) либо вставь содержимое
`runbooks/claude-killswitch-macos.md` отдельным сообщением.

```text
Ты — OpenCode, запущенный на новом Mac (macOS). Задача: развернуть fail-closed
контур Claude через HTTP CONNECT-прокси пользователя по нашему runbook. Работай
по шагам, без импровизации.

Входные данные:
- Runbook: runbooks/claude-killswitch-macos.md — прочитай целиком до начала.
- Инварианты: runbooks/RULES.md. Нарушение любого пункта = утечка реального адреса.
- Шаблон env: configs/env.example.sh.
- Примеры: configs/mihomo.example.yaml, configs/claude-settings.example.json.
- Строку прокси (host, port, user, pass) я дам отдельным сообщением. Выходной
  адрес не задаём — он определяется на месте. Подставь креды только в локальные
  файлы с правами 600. Никогда не печатай креды в чат, логи и историю shell.
  Провайдер не зашит: Proxy302 — только пример.

Правила выполнения:
1. Сначала прочитай runbook и RULES.md, затем выполни preflight (раздел 3).
   Если хоть один пункт красный — остановись и спроси меня.
2. Выполняй всё в одной persistent shell-сессии. Если инструмент запускает
   новый shell на каждый блок — начинай блок с
   source "$HOME/.config/claude-proxy/env.sh".
3. Если нужен sudo и пароль ввести не можешь — остановись и попроси меня
   выполнить `sudo -v` в терминале, откуда запущен OpenCode.
4. Не перезаписывай уже установленные компоненты (mihomo, plists,
   /etc/resolver, ClaudeProxy). Если что-то уже есть — остановись и согласуй.
5. Никаких DIRECT-фолбэков для Claude. MATCH,DIRECT для остального трафика
   не убирай. Allowlist SNI-прокси не расширяй.
6. В конце обязательно: verify.sh (раздел 15), fail-closed тесты (раздел 16)
   и Definition of done (раздел 20). Покажи фактический вывод, не пересказ.
7. Телефон/Tailscale-путь (раздел 17) не делай, если я явно не попрошу.
8. Если нужен Google AI Studio — добавь группу AISTUDIO и правила из
   configs/mihomo.example.yaml.

Отчёт: что установлено, фактический вывод verify.sh, результаты fail-closed
тестов, что осталось и где нужно моё решение.
```

## Если это не macOS

Runbook написан под macOS (LaunchAgents/LaunchDaemons, `networksetup`,
`/etc/resolver`). Для Windows/Linux контур нужно переписывать — скажи, и
соберём отдельный вариант.
