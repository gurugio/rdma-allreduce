# shellcheck shell=bash
# Lab settings. Override any value from the environment, e.g.:
#   NODES=2 MEM_MB=1536 ./scripts/lab.sh up

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$LAB_DIR")"
STATE_DIR="${STATE_DIR:-$PROJECT_DIR/.vm}"     # images, disks, logs, keys (gitignored)

NODES="${NODES:-4}"                 # number of VMs (4 = power of two, good for recursive doubling)
CPUS="${CPUS:-2}"                   # vCPUs per VM
MEM_MB="${MEM_MB:-1024}"            # RAM per VM
DISK_SIZE="${DISK_SIZE:-10G}"       # virtual disk per VM (thin overlay on the base image)

IMAGE_URL="${IMAGE_URL:-https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img}"
BASE_IMAGE="$STATE_DIR/base.img"

SSH_USER="${SSH_USER:-lab}"
SSH_BASE_PORT="${SSH_BASE_PORT:-2220}"      # node i is reachable at 127.0.0.1:$((SSH_BASE_PORT+i))
SSH_KEY="$STATE_DIR/id_ed25519"

# Data network shared by all VMs: a QEMU multicast "virtual switch" (no root, no bridge).
MCAST_ADDR="${MCAST_ADDR:-230.0.0.1:12340}"
DATA_SUBNET="${DATA_SUBNET:-10.10.0}"       # node i gets $DATA_SUBNET.$((10+i))/24
DATA_MTU="${DATA_MTU:-9000}"                # jumbo frames -> RDMA active_mtu 4096

node_name()  { echo "node$1"; }
node_ip()    { echo "$DATA_SUBNET.$((10 + $1))"; }
node_port()  { echo "$((SSH_BASE_PORT + $1))"; }
node_dir()   { echo "$STATE_DIR/node$1"; }
mac_mgmt()   { printf '52:54:00:00:00:%02x' "$1"; }
mac_data()   { printf '52:54:00:10:00:%02x' "$1"; }

SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
          -o LogLevel=ERROR -o ConnectTimeout=5)

# Run a command on node i:  node_ssh 1 'ibv_devices'
node_ssh() {
    local i="$1"; shift
    ssh "${SSH_OPTS[@]}" -p "$(node_port "$i")" "$SSH_USER@127.0.0.1" "$@"
}

log()  { printf '\033[1;34m[lab]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[lab]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[lab]\033[0m %s\n' "$*" >&2; exit 1; }
