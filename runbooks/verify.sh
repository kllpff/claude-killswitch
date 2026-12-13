#!/bin/sh
# Run as the desktop user, not with sudo.
# Requires ~/.config/claude-proxy/env.sh (template: configs/env.example.sh).
#
# Никакой ожидаемый адрес не задаётся. Скрипт:
#   1) берёт выходной адрес напрямую через прокси (эталон на этот момент);
#   2) сравнивает с ним оба Claude-пути;
#   3) проверяет, что обычный трафик выходит не через прокси.

ENV_FILE="$HOME/.config/claude-proxy/env.sh"
[ -f "$ENV_FILE" ] || { echo "FAIL: missing $ENV_FILE"; exit 1; }
. "$ENV_FILE"
unset NO_PROXY no_proxy

FAIL=0
ok()  { printf '  OK\n'; }
bad() { printf '  FAIL: %s\n' "$1"; FAIL=1; }

case "$PROXY_HOST $PROXY_PORT $PROXY_USER $PROXY_PASS $PROXY_FALLBACK_HOST" in
  *__*) echo "FAIL: fill all placeholders in env.sh"; exit 1 ;;
esac

TS_BIN="${TS_BIN:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}"
DNS_TS_PLIST="${DNS_TS_PLIST:-/Library/LaunchDaemons/com.local.claude-dns-ts.plist}"
TS_IP=""
if [ -f "$DNS_TS_PLIST" ] && [ -x "$TS_BIN" ]; then
  TS_IP="$("$TS_BIN" ip -4 2>/dev/null | head -1)"
fi

echo "== daemons"
check_daemon() { # label launchctl-domain
  if launchctl print "$2" >/dev/null 2>&1; then
    printf '%-11s running\n' "$1"
  else
    printf '%-11s DOWN\n' "$1"
    FAIL=1
  fi
}
check_daemon "sni:" "system/com.local.claude-sni"
check_daemon "mihomo:" "gui/$(id -u)/com.local.mihomo"
check_daemon "dns-local:" "gui/$(id -u)/com.local.claude-dns"
if [ -f "$DNS_TS_PLIST" ]; then
  check_daemon "dns-ts:" "system/com.local.claude-dns-ts"
fi

echo
echo "== DNS"
printf "claude.ai local -> "
L="$(dscacheutil -q host -a name claude.ai 2>/dev/null | awk '/ip_address/{print $2; exit}')"
echo "${L:-<empty>}"
if [ "$L" = "127.0.0.1" ]; then ok; else bad "local DNS is not 127.0.0.1"; fi

if [ -f "$DNS_TS_PLIST" ]; then
  if [ -z "$TS_IP" ]; then
    bad "Tailscale is not running, phone path is configured"
  else
    printf "claude.ai ts    -> "
    T="$(dig +short @"$TS_IP" -p 53 claude.ai A 2>/dev/null | head -1)"
    echo "${T:-<empty>}"
    if [ "$T" = "$TS_IP" ]; then ok; else bad "ts DNS does not answer with $TS_IP"; fi
  fi
fi

echo
echo "== proxy exit (derived now, not stored)"
printf "proxy -> "
P="$(curl -sS --max-time 30 \
  --proxy "http://${PROXY_HOST}:${PROXY_PORT}" \
  --proxy-user "${PROXY_USER}:${PROXY_PASS}" \
  https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
echo "${P:-<empty>}"
if [ -n "$P" ]; then ok; else bad "proxy did not return ip="; fi

echo "== exit address via DNS/SNI"
printf "claude -> "
C1="$(curl --noproxy '*' -sS --max-time 15 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
echo "${C1:-<empty>}"
if [ -n "$P" ] && [ "$C1" = "$P" ]; then ok; else bad "DNS/SNI path is not on the proxy exit"; fi

echo "== exit address via mihomo"
printf "claude -> "
C2="$(curl -sS --max-time 15 -x http://127.0.0.1:7890 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
echo "${C2:-<empty>}"
if [ -n "$P" ] && [ "$C2" = "$P" ]; then ok; else bad "mihomo path is not on the proxy exit"; fi

echo
echo "== direct address (must NOT be proxy address)"
printf "other  -> "
D="$(curl --noproxy '*' -sS --max-time 15 https://ipinfo.io/ip 2>/dev/null)"
echo "${D:-<empty>}"
if [ -n "$D" ] && [ -n "$P" ] && [ "$D" != "$P" ]; then
  ok
else
  bad "direct address is empty or equals proxy address"
fi

echo
echo "== IPv6"
V6="$(curl --noproxy '*' -6 -sS --max-time 8 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
if [ -z "$V6" ]; then
  echo "IPv6: fail (good)"
elif [ -n "$P" ] && [ "$V6" = "$P" ]; then
  echo "IPv6: same as proxy exit (OK)"
else
  echo "IPv6: different exit"
  bad "IPv6 leaks a different address"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "RESULT: all checks passed"
else
  echo "RESULT: FAILED"
fi
exit "$FAIL"
