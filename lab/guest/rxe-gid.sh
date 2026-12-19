#!/bin/bash
# Runs inside each VM (installed as /usr/local/bin/rxe-gid).
# Prints the GID index of the IPv4 RoCE v2 GID of an RDMA device, for
# `ibv_rc_pingpong -g <idx>` and perftest `-x <idx>`.
set -euo pipefail

DEV="${1:-rxe0}"
PORT_DIR="/sys/class/infiniband/$DEV/ports/1"

for gid_file in "$PORT_DIR"/gids/*; do
    idx="${gid_file##*/}"
    gid="$(cat "$gid_file" 2>/dev/null)" || continue
    type="$(cat "$PORT_DIR/gid_attrs/types/$idx" 2>/dev/null)" || continue
    # IPv4-mapped GIDs look like 0000:0000:0000:0000:0000:ffff:0a0a:000b
    if [[ "$gid" == 0000:0000:0000:0000:0000:ffff:* && "$type" == "RoCE v2" ]]; then
        echo "$idx"
        exit 0
    fi
done
echo "no IPv4 RoCE v2 GID on $DEV" >&2
exit 1
