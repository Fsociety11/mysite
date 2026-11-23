#!/usr/bin/env bash
# Install the official GitHub Actions runner; application services are untouched.
set -euo pipefail
umask 077

usage() {
  cat <<'HELP'
Usage: sudo bash ops/bootstrap-runner.sh --expected-hostname HOST --private-confirmed
Run only on the intended server after making Fsociety11/mysite private.
A short-lived repository runner registration token is requested without echo.
No passwords, firewall rules, application files or databases are changed.
HELP
}
fail() { printf '%s\n' "$*" >&2; exit 1; }
expected_hostname=''
private_confirmed=false
while (($#)); do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --expected-hostname)
      (($# >= 2)) || fail 'Missing hostname.'
      expected_hostname=$2; shift 2 ;;
    --private-confirmed) private_confirmed=true; shift ;;
    *) usage >&2; fail "Unknown argument: $1" ;;
  esac
done
[[ $expected_hostname =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || fail 'Provide --expected-hostname.'
[[ $private_confirmed == true ]] || fail 'Make the repository private first; then pass --private-confirmed.'
[[ $(hostname -s) == "$expected_hostname" ]] || fail 'Wrong server hostname; nothing changed.'
[[ $EUID == 0 ]] || fail 'Run using sudo or root.'
[[ $(uname -m) == x86_64 ]] || fail 'This installer requires Linux x86_64.'
[[ -d /run/systemd/system ]] || fail 'systemd is required.'

runner_user=mysite-runner
runner_home=/var/lib/mysite-runner
runner_dir=$runner_home/runner
[[ ! -e $runner_dir/.runner ]] || fail 'An agent is already configured; it has not been replaced.'
if [[ -d $runner_dir ]] && [[ -n $(find "$runner_dir" -mindepth 1 -maxdepth 1 -print -quit) ]]; then
  fail 'Runner directory is not empty; inspect it before retrying.'
fi
if id "$runner_user" >/dev/null 2>&1; then
  [[ $(id -u "$runner_user") != 0 ]] || fail 'Runner user must not be root.'
  [[ $(getent passwd "$runner_user" | cut -d: -f6) == "$runner_home" ]] || fail 'Unexpected runner home.'
  [[ $(id -gn "$runner_user") == "$runner_user" ]] || fail 'Unexpected runner primary group.'
  for group in $(id -Gn "$runner_user"); do
    case "$group" in sudo|wheel|docker|lxd|disk|root) fail 'Existing runner user has privileged groups; inspect it first.' ;; esac
  done
fi

printf 'Repository Fsociety11/mysite must now be PRIVATE. Type PRIVATE to continue: '
IFS= read -r visibility </dev/tty
[[ $visibility == PRIVATE ]] || fail 'Cancelled; nothing changed.'
printf 'Short-lived GitHub runner registration token (hidden): ' >/dev/tty
IFS= read -r -s registration_token </dev/tty
printf '\n' >/dev/tty
[[ -n $registration_token ]] || fail 'Empty registration token.'
trap 'unset registration_token; [[ -z ${download_dir:-} ]] || rm -rf -- "$download_dir"' EXIT

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl git tar gzip
download_dir=$(mktemp -d /tmp/mysite-runner.XXXXXXXX)
archive=$download_dir/runner.tar.gz
curl --fail --show-error --silent --location --proto '=https' --tlsv1.2 \
  https://github.com/actions/runner/releases/download/v2.338.2/actions-runner-linux-x64-2.338.2.tar.gz \
  --output "$archive"
printf '%s  %s\n' baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40 "$archive" | sha256sum --check -

if ! id "$runner_user" >/dev/null 2>&1; then
  useradd --system --user-group --create-home --home-dir "$runner_home" --shell /bin/bash "$runner_user"
fi
install -d -o "$runner_user" -g "$runner_user" -m 0750 "$runner_dir"
tar -xzf "$archive" -C "$runner_dir" --no-same-owner
chown -R "$runner_user:$runner_user" "$runner_dir"
install -d -o root -g root -m 0755 /etc/mysite-runner
printf '%s\n' "$expected_hostname" > "$download_dir/expected-hostname"
install -o root -g root -m 0644 "$download_dir/expected-hostname" /etc/mysite-runner/expected-hostname

cd "$runner_dir"
# Official runner dependency installer. It may reject unsupported distributions.
bash ./bin/installdependencies.sh
printf '%s\n' "$registration_token" | runuser -u "$runner_user" -- bash -c '
  set -euo pipefail
  IFS= read -r token
  ./config.sh --unattended --url https://github.com/Fsociety11/mysite \
    --token "$token" --name mysite-production --labels mysite-production --work _work
  unset token
'
unset registration_token
./svc.sh install "$runner_user"
./svc.sh start
./svc.sh status
printf '\nRunner installed. Confirm it is Online in GitHub, then run Server status on main.\n'
