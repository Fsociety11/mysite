#!/usr/bin/env bash
# Read-only connection diagnostics. Never print environment variables or DB data.
set -euo pipefail
identity=/etc/mysite-runner/expected-hostname
[[ -r $identity ]] || { printf 'Server identity file is missing.\n' >&2; exit 1; }
IFS= read -r expected_hostname < "$identity"
[[ -n $expected_hostname && $(hostname -s) == "$expected_hostname" ]] || {
  printf 'Server hostname does not match installation identity.\n' >&2; exit 1;
}
printf 'Server identity: OK\nRunner user: %s\n' "$(id -un)"
[[ $EUID != 0 ]] || { printf 'Runner must not run as root.\n' >&2; exit 1; }
uptime -p
df -h / --output=source,size,used,avail,pcent,target 2>/dev/null || df -h /
for service in nginx apache2 mysql mariadb postgresql; do
  state=$(systemctl is-active "$service" 2>/dev/null || true)
  printf '%s: %s\n' "$service" "${state:-unknown}"
done
