#!/bin/bash
# Soft-RoCE lab: N QEMU/KVM VMs on a shared L2 network, each with an rxe0 RDMA device.
# No root, libvirt or bridge needed on the host. See lab/README.md.
#
#   ./scripts/lab.sh up            # prepare + start + wait + rxe + verify
#   ./scripts/lab.sh ssh 1         # shell on node1
#   ./scripts/lab.sh stop          # power off (disks kept)
#   ./scripts/lab.sh help
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lab/config.sh
source "$SCRIPT_DIR/../lab/config.sh"

need() { command -v "$1" >/dev/null 2>&1 || die "missing '$1' ($2)"; }

# ---------------------------------------------------------------- check
cmd_check() {
    # 실험에 필요한 패키지 설치: qemu
    need qemu-system-x86_64 "sudo apt install qemu-system-x86"
    need qemu-img           "sudo apt install qemu-utils"
    need genisoimage        "sudo apt install genisoimage"
    need ssh                "sudo apt install openssh-client"
    need ssh-keygen         "sudo apt install openssh-client"
    need curl               "sudo apt install curl"

    # kvm 드라이버 동작 확인
    [[ -r /dev/kvm && -w /dev/kvm ]] || die "no access to /dev/kvm (sudo usermod -aG kvm \$USER, then log in again)"

    local need_mb=$((NODES * MEM_MB)) avail_mb
    avail_mb=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
    log "VMs need ${need_mb} MiB RAM, host has ${avail_mb} MiB available"
    (( need_mb < avail_mb )) || warn "not enough free RAM: lower NODES or MEM_MB"

    local i port
    for ((i = 1; i <= NODES; i++)); do
        port=$(node_port "$i")
        if ! is_running "$i" && ss -ltn "sport = :$port" | grep -q LISTEN; then
            die "port $port (ssh of node$i) is already in use: set SSH_BASE_PORT"
        fi
    done
    log "host check OK"
}

# ---------------------------------------------------------------- prepare
b64() { base64 -w0 "$1"; }

#
# Cloud init seed ISO 파일 생성: e.g. .vm/node1/seed.iso
# Ubuntu Cloud 이미지를 사용하므로 VM이 처음 부팅할때 호스트명이나 ssh 키 등의 초기 설정을 VM에 넣어줄 방법이 필요함.
# Qemu가 처음 부팅하는 VM이라면 seed.iso를 읽어서 초기 설정을 가져옴. 
# 설정을 바꿨으면 instance-id를 바꿔야 새로운 설정을 셋팅함.
#
write_seed() {
    local i="$1" dir pub priv hosts_lines="" j
    dir=$(node_dir "$i")
    pub=$(cat "$SSH_KEY.pub")

    # hosts: 모든 VM의 호스트 이름과 IP를 저장해서 서로 통신할 수 있게함 
    for ((j = 1; j <= NODES; j++)); do
        hosts_lines+="$(node_ip "$j") $(node_name "$j")"$'\n'
    done
    printf '%s' "$hosts_lines" > "$dir/hosts"

    # meta-data: mandatory
    # instance-id: 인스턴스를 구분, 새로 생성되는 VM은 같은 호스트이름을 갖더라도 새로운 인스턴스임. 그래서 이름에 초단위로 생성 시간을 붙임
    # cloud-init 이 처음 보는 인스턴스일때 첫 부팅임을 확인해서 필요한 설정을 하게됨 
    # local-hostname: 호스트네임은 사용자가 접속할 때 사용하는 것이므로 항상 같은 이름 사용
    cat > "$dir/meta-data" <<EOF
instance-id: $(node_name "$i")-$(date +%s)
local-hostname: $(node_name "$i")
EOF

    # network-config: optional, network setting
    # Below file creates two ethernet interfaces with fixed config in config.sh
    # mgmt0: 인터넷 접속, ssh 접속용
    # data0: 노드간 접속, 외부 접속이 아니므로 고정 IP를 쓰게 만들어서 설정하기 편하게,
    #        RDMA 통신용 rxe0 인터페이스를 data0 위에 만들게됨
    cat > "$dir/network-config" <<EOF
version: 2
ethernets:
  mgmt0:
    match: {macaddress: "$(mac_mgmt "$i")"}
    set-name: mgmt0
    dhcp4: true
  data0:
    match: {macaddress: "$(mac_data "$i")"}
    set-name: data0
    mtu: $DATA_MTU
    addresses: [$(node_ip "$i")/24]
EOF

    # user-data: 반드시 #cloud-config로 시작하는 yaml 포맷, 첫 부팅때 만들 사용자 계정, 패키지, 설정 파일 등
    # users: 사용자 계정
    # packages: 설치할 패키지
    # write_files: 생성할 파일들
    #   lab/guest/setup-rxe.sh: todo
    #   lab/guest/rxe-gid.sh: todo
    # runcmd: 실행할 명령들
    cat > "$dir/user-data" <<EOF
#cloud-config
hostname: $(node_name "$i")
users:
  - name: $SSH_USER
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    ssh_authorized_keys: ["$pub"]
package_update: true
packages:
  - rdma-core
  - ibverbs-utils
  - ibverbs-providers
  - libibverbs-dev
  - librdmacm-dev
  - rdmacm-utils
  - infiniband-diags
  - perftest
  - build-essential
  - gdb
  - ethtool
  - tcpdump
write_files:
  - path: /usr/local/sbin/setup-rxe.sh
    permissions: "0755"
    encoding: b64
    content: $(b64 "$LAB_DIR/guest/setup-rxe.sh")
  - path: /usr/local/bin/rxe-gid
    permissions: "0755"
    encoding: b64
    content: $(b64 "$LAB_DIR/guest/rxe-gid.sh")
  - path: /etc/systemd/system/rxe.service
    content: |
      [Unit]
      Description=Soft-RoCE device rxe0 on data0
      After=network-online.target
      Wants=network-online.target
      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/usr/local/sbin/setup-rxe.sh data0 rxe0
      [Install]
      WantedBy=multi-user.target
  - path: /etc/security/limits.d/90-rdma.conf
    content: |
      * soft memlock unlimited
      * hard memlock unlimited
  - path: /etc/hosts
    append: true
    encoding: b64
    content: $(b64 "$dir/hosts")
  # same key pair on every node, so nodes can ssh to each other (needed later by mpirun)
  - path: /home/$SSH_USER/.ssh/id_ed25519
    owner: $SSH_USER:$SSH_USER
    permissions: "0600"
    encoding: b64
    content: $(b64 "$SSH_KEY")
    defer: true
  - path: /home/$SSH_USER/.ssh/config
    owner: $SSH_USER:$SSH_USER
    permissions: "0600"
    content: |
      Host node*
        StrictHostKeyChecking no
        UserKnownHostsFile /dev/null
        LogLevel ERROR
    defer: true
mounts:
  - [lab, /lab, 9p, "trans=virtio,version=9p2000.L,msize=262144,nofail", "0", "0"]
runcmd:
  - [mkdir, -p, /lab]
  - [sh, -c, "mount /lab || true"]
  - [systemctl, daemon-reload]
  - [systemctl, enable, --now, rxe.service]
EOF

    # cidata: volume label
    genisoimage -quiet -output "$dir/seed.iso" -volid cidata -joliet -rock \
        "$dir/user-data" "$dir/meta-data" "$dir/network-config"
}

cmd_prepare() {
    cmd_check
    mkdir -p "$STATE_DIR"

    if [[ ! -f "$BASE_IMAGE" ]]; then
        log "downloading base image: $IMAGE_URL"
        curl -fL --progress-bar -o "$BASE_IMAGE.part" "$IMAGE_URL"
        mv "$BASE_IMAGE.part" "$BASE_IMAGE"
    fi

    if [[ ! -f "$SSH_KEY" ]]; then
        log "creating lab ssh key $SSH_KEY"
        ssh-keygen -q -t ed25519 -N '' -C rdma-lab -f "$SSH_KEY"
    fi

    local i dir
    for ((i = 1; i <= NODES; i++)); do
        dir=$(node_dir "$i")
        mkdir -p "$dir"
        if [[ ! -f "$dir/disk.qcow2" ]]; then
            log "node$i: creating disk (overlay on base image, $DISK_SIZE)"
            qemu-img create -q -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$dir/disk.qcow2" "$DISK_SIZE"
            write_seed "$i"
        fi
    done
    log "prepare done ($NODES nodes in $STATE_DIR)"
}

# ---------------------------------------------------------------- start / stop
is_running() {
    local pidfile
    pidfile="$(node_dir "$1")/qemu.pid"
    [[ -f "$pidfile" ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null
}

cmd_start() {
    local i dir
    for ((i = 1; i <= NODES; i++)); do
        dir=$(node_dir "$i")
        [[ -f "$dir/disk.qcow2" ]] || die "node$i not prepared: run '$0 prepare'"
        if is_running "$i"; then log "node$i already running"; continue; fi
        log "node$i: starting (ssh 127.0.0.1:$(node_port "$i"), data $(node_ip "$i"))"
        qemu-system-x86_64 \
            -name "$(node_name "$i")" \
            -machine q35,accel=kvm -cpu host -smp "$CPUS" -m "$MEM_MB" \
            -drive "file=$dir/disk.qcow2,if=virtio,format=qcow2" \
            -drive "file=$dir/seed.iso,if=virtio,format=raw,readonly=on" \
            -netdev "user,id=mgmt,hostfwd=tcp:127.0.0.1:$(node_port "$i")-:22" \
            -device "virtio-net-pci,netdev=mgmt,mac=$(mac_mgmt "$i")" \
            -netdev "socket,id=data,mcast=$MCAST_ADDR,localaddr=127.0.0.1" \
            -device "virtio-net-pci,netdev=data,mac=$(mac_data "$i")" \
            -virtfs "local,path=$PROJECT_DIR,mount_tag=lab,security_model=none,id=lab" \
            -display none \
            -serial "file:$dir/console.log" \
            -monitor "unix:$dir/monitor.sock,server,nowait" \
            -pidfile "$dir/qemu.pid" \
            -daemonize
    done
}

cmd_stop() {
    local i dir pid t
    for ((i = 1; i <= NODES; i++)); do
        dir=$(node_dir "$i")
        is_running "$i" || continue
        pid=$(cat "$dir/qemu.pid")
        log "node$i: shutting down"
        node_ssh "$i" 'sudo systemctl poweroff' >/dev/null 2>&1 || true
        for ((t = 0; t < 30; t++)); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
        if kill -0 "$pid" 2>/dev/null; then warn "node$i: did not power off, killing"; kill "$pid"; fi
        rm -f "$dir/qemu.pid"
    done
}

# ---------------------------------------------------------------- wait
cmd_wait() {
    local i t timeout="${WAIT_TIMEOUT:-900}"
    for ((i = 1; i <= NODES; i++)); do
        is_running "$i" || die "node$i is not running"
        log "node$i: waiting for ssh"
        for ((t = 0; t < timeout; t += 5)); do
            node_ssh "$i" true >/dev/null 2>&1 && break
            sleep 5
        done
        node_ssh "$i" true >/dev/null 2>&1 || die "node$i: no ssh after ${timeout}s (see $(node_dir "$i")/console.log)"
        log "node$i: waiting for cloud-init (first boot installs packages, takes a few minutes)"
        if ! node_ssh "$i" 'cloud-init status --wait >/dev/null; cloud-init status' ; then
            warn "node$i: cloud-init reported an error; see: $0 ssh $i 'sudo cat /var/log/cloud-init-output.log'"
        fi
    done
}

# ---------------------------------------------------------------- rxe
cmd_rxe() {
    local i
    for ((i = 1; i <= NODES; i++)); do
        log "node$i: setting up rxe0"
        node_ssh "$i" 'sudo /usr/local/sbin/setup-rxe.sh data0 rxe0'
    done
}

# ---------------------------------------------------------------- verify
cmd_verify() {
    (( NODES >= 2 )) || die "need at least 2 nodes"
    local i gid srv="node2"
    log "== devices =="
    for ((i = 1; i <= NODES; i++)); do
        node_ssh "$i" 'printf "%s: " $(hostname);
            ibv_devinfo -d rxe0 | awk "/state:|active_mtu:/ {printf \"%s %s  \", \$1, \$2}";
            echo " gid_index=$(rxe-gid rxe0)  memlock=$(ulimit -l)"'
    done

    log "== data network: ping all nodes from node1 =="
    for ((i = 2; i <= NODES; i++)); do
        node_ssh 1 "ping -c 1 -W 2 $(node_name "$i") >/dev/null && echo 'node1 -> $(node_name "$i") OK'" \
            || die "node1 cannot reach $(node_name "$i") on the data network"
    done

    gid=$(node_ssh 2 'rxe-gid rxe0')

    log "== ibv_rc_pingpong node1 -> $srv =="
    node_ssh 2 "timeout 30 ibv_rc_pingpong -d rxe0 -g $gid -n 1000" >/dev/null &
    sleep 2
    node_ssh 1 "ibv_rc_pingpong -d rxe0 -g $gid -n 1000 $srv" | tail -2
    wait

    log "== ib_send_lat node1 -> $srv =="
    node_ssh 2 "timeout 60 ib_send_lat -d rxe0 -x $gid -F" >/dev/null &
    sleep 2
    node_ssh 1 "ib_send_lat -d rxe0 -x $gid -F $srv" | grep -E '#bytes|^ *[0-9]'
    wait

    log "== ib_write_bw node1 -> $srv =="
    node_ssh 2 "timeout 60 ib_write_bw -d rxe0 -x $gid -F --report_gbits" >/dev/null &
    sleep 2
    node_ssh 1 "ib_write_bw -d rxe0 -x $gid -F --report_gbits $srv" | grep -E '#bytes|^ *[0-9]'
    wait

    log "verify OK: Soft-RoCE works between nodes"
}

# ---------------------------------------------------------------- misc
cmd_status() {
    local i state
    for ((i = 1; i <= NODES; i++)); do
        if is_running "$i"; then state="running (pid $(cat "$(node_dir "$i")/qemu.pid"))"
        elif [[ -f "$(node_dir "$i")/disk.qcow2" ]]; then state="stopped"
        else state="not prepared"; fi
        printf 'node%-2d %-24s ssh -p %s  data %s\n' "$i" "$state" "$(node_port "$i")" "$(node_ip "$i")"
    done
}

cmd_ssh() {
    local i="${1:?usage: lab.sh ssh <node-number> [command...]}"; shift
    if (( $# )); then node_ssh "$i" "$@"
    else ssh -t "${SSH_OPTS[@]}" -p "$(node_port "$i")" "$SSH_USER@127.0.0.1"; fi
}

cmd_destroy() {
    cmd_stop
    local i
    for ((i = 1; i <= NODES; i++)); do rm -rf "$(node_dir "$i")"; done
    log "node disks removed (base image and ssh key kept in $STATE_DIR)"
}

cmd_up() {
    cmd_prepare
    cmd_start
    cmd_wait
    cmd_rxe
    cmd_verify
}

usage() {
    cat <<EOF
usage: $0 <command>

  check      check host tools, /dev/kvm, free RAM, ports
  prepare    download base image, create ssh key, disks and cloud-init seeds
  start      boot the VMs in the background
  wait       wait until ssh works and cloud-init has finished
  rxe        create the rxe0 device on every node (also done at boot)
  verify     rxe status, ping, ibv_rc_pingpong, ib_send_lat, ib_write_bw
  up         prepare + start + wait + rxe + verify
  status     show the VMs
  ssh N [cmd]  shell (or command) on node N
  stop       power off all VMs (disks kept)
  destroy    stop and delete node disks (base image kept)

settings (environment): NODES=$NODES CPUS=$CPUS MEM_MB=$MEM_MB SSH_BASE_PORT=$SSH_BASE_PORT DATA_MTU=$DATA_MTU
EOF
}

main() {
    local cmd="${1:-help}"; shift || true
    case "$cmd" in
        check|prepare|start|stop|wait|rxe|verify|status|ssh|destroy|up) "cmd_$cmd" "$@" ;;
        help|-h|--help) usage ;;
        *) usage; exit 1 ;;
    esac
}

main "$@"
