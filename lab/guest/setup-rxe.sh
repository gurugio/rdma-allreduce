#!/bin/bash
# Runs inside each VM (installed as /usr/local/sbin/setup-rxe.sh, started by rxe.service).
# Creates the Soft-RoCE device rxe0 on top of the data network interface. Safe to re-run.
set -euo pipefail

NETDEV="${1:-data0}"
RXE="${2:-rxe0}"

if ! modprobe rdma_rxe 2>/dev/null; then
    echo "rdma_rxe module not found; installing linux-modules-extra-$(uname -r)" >&2
    apt-get install -y "linux-modules-extra-$(uname -r)"
    modprobe rdma_rxe
fi

if rdma link show "$RXE/1" >/dev/null 2>&1; then
    echo "$RXE already exists"
else
    rdma link add "$RXE" type rxe netdev "$NETDEV"
    echo "created $RXE on $NETDEV"
fi
rdma link show "$RXE/1"
