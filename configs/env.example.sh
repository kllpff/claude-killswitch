# Шаблон env для fail-closed контура Claude (macOS).
#
# Куда:  cp configs/env.example.sh ~/.config/claude-proxy/env.sh
#        chmod 600 ~/.config/claude-proxy/env.sh
#
# Сюда попадают только строка прокси и креды. Никаких адресов в репозитории и в
# шаблоне нет: выходной адрес определяется на месте запросом через прокси.
#
# Подходит любой HTTP CONNECT-прокси с Basic auth.
# Proxy302 — только пример провайдера.
#
# После заполнения в файле не должно остаться ни одной строки с __...__.
# Реальные креды не коммить и не печатать в чат/логи.

# HTTP CONNECT-прокси (host:port из панели провайдера).
PROXY_HOST="__PROXY_HOST__"
# Второй хост того же провайдера, если есть. Иначе укажи тот же, что PROXY_HOST.
PROXY_FALLBACK_HOST="__PROXY_FALLBACK_HOST__"
PROXY_PORT="__PROXY_PORT__"
PROXY_USER="__PROXY_USER__"
PROXY_PASS="__PROXY_PASS__"

# Домены, которые обслуживает локальный DNS + SNI-прокси.
CLAUDE_DOMAINS="claude.ai claude.com anthropic.com claudeusercontent.com"

APP_DIR="$HOME/Library/Application Support/ClaudeProxy"
SNI_PLIST="/Library/LaunchDaemons/com.local.claude-sni.plist"
DNS_PLIST="$HOME/Library/LaunchAgents/com.local.claude-dns.plist"
MIHOMO_PLIST="$HOME/Library/LaunchAgents/com.local.mihomo.plist"
