#!/bin/bash
# Полная локальная чистка Claude / Anthropic на macOS.
#
#   bash runbooks/clean-claude.sh --dry-run          показать, что будет удалено
#   bash runbooks/clean-claude.sh --yes              удалить (скиллы/настройки сохранить)
#   bash runbooks/clean-claude.sh --yes --full       удалить всё, включая ~/.claude
#   bash runbooks/clean-claude.sh --yes --chrome     ещё и cookies claude.ai/anthropic.com
#
# Перед удалением делает бэкап в ~/Downloads/claude-cleanup-backup-*.
# Это очистка локальных данных, не способ обойти бан/блокировку аккаунта.

set -u

DRY=0
YES=0
FULL=0
CHROME=0

usage() {
  cat <<'EOF'
Полная локальная чистка Claude / Anthropic на macOS.

  --dry-run   показать, что будет удалено, ничего не удаляя
  --yes, -y   выполнить без интерактивного подтверждения
  --full      удалить всю ~/.claude, включая скиллы и настройки
  --chrome    удалить cookies claude.ai / anthropic.com из Chrome
  -h, --help  эта справка

По умолчанию сохраняются ~/.claude/skills, CLAUDE.md, RTK.md,
settings.json и mcp.json. Перед удалением всё равно делается бэкап.
EOF
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --yes|-y) YES=1 ;;
    --full) FULL=1 ;;
    --chrome) CHROME=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный флаг: $arg"; usage; exit 1 ;;
  esac
done

[ "$(uname -s)" = "Darwin" ] || { echo "Этот сценарий только для macOS."; exit 1; }

say(){ printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

rmrf(){
  local p="$1"
  [ -e "$p" ] || return 0
  if [ "$DRY" = 1 ]; then
    printf '[dry] rm -rf %s\n' "$p"
  else
    rm -rf -- "$p" && printf 'removed  %s\n' "$p"
  fi
}

rmf(){
  local p="$1"
  [ -e "$p" ] || return 0
  if [ "$DRY" = 1 ]; then
    printf '[dry] rm %s\n' "$p"
  else
    rm -f -- "$p" && printf 'removed  %s\n' "$p"
  fi
}

killmatch(){
  local pat="$1"
  if [ "$DRY" = 1 ]; then
    echo "[dry] pkill -f $pat"
  else
    pkill -f "$pat" 2>/dev/null && echo "killed  $pat" || true
  fi
}

if [ "$DRY" = 0 ] && [ "$YES" = 0 ]; then
  echo "Будут удалены локальные данные Claude/Anthropic."
  if [ "$FULL" = 1 ]; then
    echo "РЕЖИМ --full: будет удалена вся папка ~/.claude, включая скиллы и настройки."
  else
    echo "Скиллы и настройки Claude Code будут сохранены и забэкаплены."
  fi
  echo "Бэкап: ~/Downloads/claude-cleanup-backup-*"
  printf 'Напиши DELETE для продолжения: '
  read -r answer
  [ "$answer" = "DELETE" ] || { echo "Отменено."; exit 0; }
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/Downloads/claude-cleanup-backup-$STAMP"

if [ "$DRY" = 0 ]; then
  say "0. Бэкап"
  mkdir -p "$BACKUP"
  backup_path(){
    local src="$1"
    [ -e "$src" ] || return 0
    local rel="${src#$HOME/}"
    mkdir -p "$BACKUP/$(dirname "$rel")"
    cp -R "$src" "$BACKUP/$rel" 2>/dev/null && echo "backup   $rel" || echo "backup FAILED: $rel"
  }
  if [ "$FULL" = 1 ]; then
    backup_path "$HOME/.claude"
  else
    for p in \
      "$HOME/.claude/skills" \
      "$HOME/.claude/CLAUDE.md" \
      "$HOME/.claude/RTK.md" \
      "$HOME/.claude/settings.json" \
      "$HOME/.claude/settings.local.json" \
      "$HOME/.claude/mcp.json" \
      "$HOME/.claude/mcp.json.bak" \
      "$HOME/.claude/plugins" \
      "$HOME/.claude/agents" \
      "$HOME/.claude/commands" \
      "$HOME/.claude/hooks" \
      "$HOME/.claude/keybindings.json" \
      "$HOME/.claude/statusline.sh"; do
      backup_path "$p"
    done
  fi
  backup_path "$HOME/.claude.json"
  backup_path "$HOME/Library/Application Support/Claude/claude_desktop_config.json"
  echo "Бэкап: $BACKUP"
fi

say "1. Останавливаю Claude / прокси"
if [ "$DRY" = 0 ]; then
  osascript -e 'tell application "Claude" to quit' >/dev/null 2>&1 || true
  pkill -x "Claude" 2>/dev/null || true
  launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.local.claude-dns.plist" >/dev/null 2>&1 || true
fi
killmatch "ClaudeProxy"
killmatch "claude-dns"
killmatch "sni-proxy"

say "2. Claude Code: identity, история, телеметрия"
rmf "$HOME/.claude.json"
for d in telemetry sessions transcripts projects shell-snapshots paste-cache \
         file-history state backups cache jobs session-env plans ide statsig; do
  rmrf "$HOME/.claude/$d"
done
for f in history.jsonl history.jsonl.before-merge .last-cleanup \
         .last-update-result.json daemon-auth-cooldown daemon-auth-status.json \
         mcp-needs-auth-cache.json .credentials.json credentials.json auth.json; do
  rmf "$HOME/.claude/$f"
done
rmrf "$HOME/.local/share/claude"
if [ -L "$HOME/.local/bin/claude" ] || [ -f "$HOME/.local/bin/claude" ]; then
  rmf "$HOME/.local/bin/claude"
fi

if [ "$FULL" = 1 ]; then
  say "2b. --full: удаляю всю ~/.claude (после бэкапа)"
  rmrf "$HOME/.claude"
fi

say "3. Claude Desktop: Application Support / Caches / Preferences"
rmrf "$HOME/Library/Application Support/Claude"
rmrf "$HOME/Library/Application Support/Claude-3p"
rmrf "$HOME/Library/Application Support/ClaudeProxy"
rmrf "$HOME/Library/Caches/claude-cli-nodejs"
rmrf "$HOME/Library/Caches/com.anthropic.claudefordesktop"
rmrf "$HOME/Library/Caches/com.anthropic.claudefordesktop.ShipIt"
rmrf "$HOME/Library/Preferences/com.anthropic.claudefordesktop.plist"
rmrf "$HOME/Library/HTTPStorages/com.anthropic.claudefordesktop"
rmrf "$HOME/Library/WebKit/com.anthropic.claudefordesktop"
rmrf "$HOME/Library/Saved Application State/com.anthropic.claudefordesktop.savedState"

say "4. Логи и LaunchAgent"
rmrf "$HOME/Library/Logs/Claude"
for f in "$HOME/Library/Logs"/claude-*; do
  [ -e "$f" ] && rmf "$f"
done
rmf "$HOME/Library/LaunchAgents/com.local.claude-dns.plist"

say "5. Keychain"
for s in "Claude Safe Storage" "Claude Code-credentials" "Claude Code-write-check" "Claude Key"; do
  if [ "$DRY" = 1 ]; then
    echo "[dry] security delete-generic-password -s $s"
  else
    if security delete-generic-password -s "$s" >/dev/null 2>&1; then
      echo "removed  keychain: $s"
    else
      echo "skip     keychain: $s (нет или нет доступа)"
    fi
  fi
done

if [ "$CHROME" = 1 ]; then
  say "6. Chrome: cookies claude.ai / anthropic.com"
  CHROME_DIR="$HOME/Library/Application Support/Google/Chrome"
  if [ ! -d "$CHROME_DIR" ]; then
    echo "Chrome не найден, пропускаю."
  elif ! command -v sqlite3 >/dev/null 2>&1; then
    echo "sqlite3 не найден, пропускаю."
  else
    if [ "$DRY" = 1 ]; then
      echo "[dry] quit Chrome; удалить cookies claude.ai/anthropic.com в профилях"
    else
      osascript -e 'tell application "Google Chrome" to quit' >/dev/null 2>&1 || true
      sleep 2
      for prof in "$CHROME_DIR/Default" "$CHROME_DIR"/Profile*; do
        [ -d "$prof" ] || continue
        for db in "$prof/Cookies" "$prof/Network/Cookies"; do
          [ -f "$db" ] || continue
          rel="${db#$HOME/}"
          mkdir -p "$BACKUP/$(dirname "$rel")"
          cp "$db" "$BACKUP/$rel" 2>/dev/null || true
          sqlite3 "$db" "delete from cookies where host_key like '%claude.ai%' or host_key like '%anthropic.com%';" 2>/dev/null \
            && echo "cookies cleaned: $prof" \
            || echo "cookies FAILED: $prof"
        done
      done
      echo "Chrome закрыт. Открой заново, когда нужно."
      echo "LocalStorage/IndexedDB сайта claude.ai чистится вручную: chrome://settings/content/all?searchSubpage=claude.ai"
    fi
  fi
fi

say "Готово"
if [ "$DRY" = 1 ]; then
  echo "Это был dry-run. Для удаления: bash runbooks/clean-claude.sh --yes"
  [ "$CHROME" = 1 ] && echo "С Chrome:  bash runbooks/clean-claude.sh --yes --chrome"
else
  echo "Локальные данные Claude/Anthropic удалены."
  echo "Бэкап: $BACKUP"
  echo "Напоминание: бан/аккаунт/платежи/устройство этим не меняются."
fi
