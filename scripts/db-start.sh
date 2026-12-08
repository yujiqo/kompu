#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DATA="$ROOT/.pgdata"
# initdb finds its share files next to the real binary, and a nix profile only symlinks bin/
BIN="$(dirname -- "$(readlink -f -- "$(command -v initdb)")")"

if [ ! -d "$DATA" ]; then
    echo "==> Creating a new cluster in $DATA"
    # trust is safe enough here: the server only listens on localhost, and reset.sh connects without a password
    "$BIN/initdb" -D "$DATA" --auth=trust --encoding=UTF8 >/dev/null
fi

if "$BIN/pg_ctl" -D "$DATA" status >/dev/null; then
    echo "Server is already running."
    exit 0
fi

# the socket goes into the data dir because the default /run/postgresql may not exist
"$BIN/pg_ctl" -D "$DATA" -l "$DATA/server.log" -w start \
    -o "-c listen_addresses=localhost -c unix_socket_directories='$DATA'"
