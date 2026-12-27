#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Scope all quota changes to one transient user service.
set -euo pipefail
umask 077
dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
unit=horizon-tesla-macbook.service
alert() { notify-send -t 7000 MacBook "$1" || true; }
case "${1:-}" in
    small) args=() ;;
    large) args=(--large) ;;
    *) echo "Usage: $0 small|large [--check]" >&2; exit 2 ;;
esac
shift
if (( $# > 1 )) || [[ $# == 1 && ${1:-} != --check ]]; then exit 2; fi
test -r "$dir/watch.py"
test -x "$dir/horizon-tesla.sh"
command -v systemd-run systemctl python3 pgrep notify-send >/dev/null
if ! "$dir/horizon-tesla.sh" "${args[@]}" --check || ! python3 "$dir/watch.py" --check; then
    alert 'Проверь драйвер, лаунчер и датчики температуры.'
    exit 1
fi
if (( $# )); then exit 0; fi
if pgrep -u "$UID" -x 'java|horizon-client' >/dev/null || systemctl --user is-active --quiet "$unit"; then
    alert 'Сначала закрой запущенную игру или Java.'
    exit 1
fi
if ! systemd-run --user --quiet --collect --unit="$unit" -p Type=exec -p Nice=3 \
    -p StandardOutput=null -p StandardError=null -p CPUQuotaPeriodSec=20ms -p CPUQuota=185% \
    --setenv=DISPLAY="${DISPLAY:-:0}" --setenv=XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" \
    --setenv=LANG="${LANG:-ru_RU.UTF-8}" --setenv=LC_ALL="${LANG:-ru_RU.UTF-8}" \
    "$dir/horizon-tesla.sh" "${args[@]}"; then
    alert 'Запуск Horizon не удался. Проверь, закрыто ли предыдущее окно.'
    exit 1
fi
exec python3 "$dir/watch.py"
