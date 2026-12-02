#!/bin/sh
set -eu

# Supervisor priority sets launch order, but does not wait for X to be ready.
attempt=0
until xdpyinfo -display "${DISPLAY:-:1}" >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 30 ]; then
        echo "Wireshark: X display ${DISPLAY:-:1} did not become ready" >&2
        exit 1
    fi
    sleep 1
done

exec /usr/bin/wireshark "$@"
