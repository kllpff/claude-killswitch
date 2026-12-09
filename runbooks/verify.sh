#!/bin/sh

echo "== daemons"
launchctl print system/com.local.claude-sni >/dev/null 2>&1 && echo "sni:      running" || echo "sni:      DOWN"
launchctl print system/com.local.claude-dns-ts >/dev/null 2>&1 && echo "dns-ts:   running" || echo "dns-ts:   DOWN"
launchctl print gui/$(id -u)/com.local.claude-dns >/dev/null 2>&1 && echo "dns-local: running" || echo "dns-local: DOWN"

echo
echo "== DNS"
printf "claude.ai local -> "
dscacheutil -q host -a name claude.ai 2>/dev/null | awk '/ip_address/{print $2; exit}'
printf "claude.ai ts    -> "
dig +short @100.65.19.113 -p 53 claude.ai A 2>/dev/null | head -1

echo
echo "== exit IP"
printf "claude -> "
curl -sS --max-time 15 https://claude.ai/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p'
printf "other  -> "
curl -sS --max-time 15 https://ipinfo.io/json 2>/dev/null | grep -o '"ip": "[^"]*"' | cut -d'"' -f4

echo
echo "== IPv6"
curl -6 -sS --max-time 8 https://claude.ai/cdn-cgi/trace 2>/dev/null | grep -E '^ip=|^loc=' || echo "IPv6: fail (good)"
