#!/bin/sh
# Run as the desktop user, not with sudo.
# Requires ~/.config/claude-proxy/env.sh (template: configs/env.example.sh).

ENV_FILE="$HOME/.config/claude-proxy/env.sh"
[ -f "$ENV_FILE" ] || { echo "FAIL: missing $ENV_FILE"; exit 1; }
. "$ENV_FILE"
unset NO_PROXY no_proxy

FAIL=0
ok()  { printf '  OK\n'; }
bad() { printf '  FAIL: %s\n' "$1"; FAIL=1; }

case "$PROXY_HOST $PROXY_PORT $PROXY_USER $PROXY_PASS $EXPECTED_EXIT_IP" in
  *__*) echo "FAIL: fill all placeholders in env.sh"; exit 1 ;;
esac

TS_IP="${TAILSCALE_IP:-}"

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
if [ -n "$TS_IP" ]; then
  check_daemon "dns-ts:" "system/com.local.claude-dns-ts"
fi

echo
echo "== DNS"
printf "claude.ai local -> "
L="$(dscacheutil -q host -a name claude.ai 2>/dev/null | awk '/ip_address/{print $2; exit}')"
echo "${L:-<empty>}"
if [ "$L" = "127.0.0.1" ]; then ok; else bad "expected 127.0.0.1"; fi

if [ -n "$TS_IP" ]; then
  printf "claude.ai ts    -> "
  T="$(dig +short @"$TS_IP" -p 53 claude.ai A 2>/dev/null | head -1)"
  echo "${T:-<empty>}"
  if [ "$T" = "$TS_IP" ]; then ok; else bad "expected $TS_IP"; fi
fi

echo
echo "== exit IP via DNS/SNI"
printf "claude -> "
C1="$(curl --noproxy '*' -sS --max-time 15 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
echo "${C1:-<empty>}"
if [ "$C1" = "$EXPECTED_EXIT_IP" ]; then ok; else bad "expected $EXPECTED_EXIT_IP"; fi

echo "== exit IP via mihomo"
printf "claude -> "
C2="$(curl -sS --max-time 15 -x http://127.0.0.1:7890 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
echo "${C2:-<empty>}"
if [ "$C2" = "$EXPECTED_EXIT_IP" ]; then ok; else bad "expected $EXPECTED_EXIT_IP"; fi

echo
echo "== direct IP (must NOT be proxy IP)"
printf "other  -> "
D="$(curl --noproxy '*' -sS --max-time 15 https://ipinfo.io/ip 2>/dev/null)"
echo "${D:-<empty>}"
if [ -n "$D" ] && [ "$D" != "$EXPECTED_EXIT_IP" ]; then
  ok
else
  bad "direct IP is empty or equals proxy IP"
fi

echo
echo "== IPv6"
V6="$(curl --noproxy '*' -6 -sS --max-time 8 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')"
if [ -z "$V6" ]; then
  echo "IPv6: fail (good)"
elif [ "$V6" = "$EXPECTED_EXIT_IP" ]; then
  echo "IPv6: $V6 (same exit, OK)"
else
  echo "IPv6: $V6"
  bad "IPv6 leaks a different IP"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "RESULT: all checks passed"
else
  echo "RESULT: FAILED"
fi
exit "$FAIL"
