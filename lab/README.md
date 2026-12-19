# 0단계: Soft-RoCE 실습 환경 (QEMU VM + rxe)

호스트에 **root 권한, libvirt, 브리지 설정 없이** QEMU/KVM VM 여러 대를 띄우고,
각 VM에 Soft-RoCE 장치 `rxe0`를 만들어 VM끼리 RDMA 통신을 할 수 있게 하는 스크립트입니다.

## 구성

```
                 호스트 (일반 사용자 권한)
 ┌──────────────────────────────────────────────────────────┐
 │  ssh 127.0.0.1:2221      ssh 127.0.0.1:2222     ...      │
 │        │                        │                        │
 │  ┌─────┴──────┐           ┌─────┴──────┐                 │
 │  │ node1      │           │ node2      │                 │
 │  │ mgmt0 (NAT)│           │ mgmt0 (NAT)│  ← 인터넷, ssh   │
 │  │ data0      │           │ data0      │  ← 10.10.0.0/24 │
 │  │  └ rxe0    │           │  └ rxe0    │     MTU 9000    │
 │  └─────┬──────┘           └─────┬──────┘                 │
 │        └──── QEMU multicast 가상 스위치 (230.0.0.1) ───┘ │
 │  /lab (9p) = 호스트의 rdma-allreduce/ 디렉터리 공유        │
 └──────────────────────────────────────────────────────────┘
```

| 항목 | 값 |
|---|---|
| 게스트 OS | Ubuntu 24.04 cloud image |
| 노드 | `node1`..`nodeN`, 기본 4대, 각 2 vCPU / 1GiB |
| 관리 네트워크 `mgmt0` | QEMU user-mode NAT. 인터넷 접속과 호스트 ssh 포워딩 (`127.0.0.1:222<i>`) |
| 데이터 네트워크 `data0` | `10.10.0.1<i>/24`, MTU 9000. 모든 VM이 같은 L2에 연결됨. RDMA 트래픽은 여기로만 흐름 |
| RDMA 장치 | `data0` 위의 `rxe0` (RoCE v2). 부팅할 때 `rxe.service`가 자동 생성 |
| 공유 폴더 | 호스트의 `rdma-allreduce/`가 모든 VM의 `/lab`에 마운트됨. 호스트에서 코드를 고치고 VM에서 바로 빌드·실행 |
| 사용자 | `lab` (sudo 비밀번호 없음). memlock 무제한, 노드끼리 비밀번호 없이 ssh 가능 |

**데이터 네트워크를 root 없이 만드는 방법**: QEMU의 `-netdev socket,mcast=...` 백엔드는
UDP 멀티캐스트 그룹 하나를 가상 스위치처럼 씁니다. 같은 그룹에 붙은 VM들은 하나의 이더넷
세그먼트를 공유합니다. `localaddr=127.0.0.1`로 묶어 두었기 때문에 패킷이 호스트 밖(와이파이 등)으로 나가지 않습니다.

## 파일

| 파일 | 역할 |
|---|---|
| `lab/config.sh` | 노드 수, 메모리, 포트, IP 대역 같은 설정과 공통 함수. 모든 값은 환경 변수로 덮어쓸 수 있음 |
| `scripts/lab.sh` | 메인 스크립트 (prepare / start / wait / rxe / verify / stop ...) |
| `lab/guest/setup-rxe.sh` | VM 안에서 `rdma_rxe` 모듈을 로드하고 `rxe0`를 만드는 스크립트. 여러 번 실행해도 안전 |
| `lab/guest/rxe-gid.sh` | VM 안에서 IPv4 RoCE v2 GID 인덱스를 찾아 주는 도구 (`rxe-gid` 명령으로 설치됨) |
| `.vm/` | 실행 중 생성되는 파일: base 이미지, 노드 디스크, cloud-init seed, 콘솔 로그, ssh 키 (git에서 제외) |

## 실행 방법

### 처음 한 번

```bash
cd ~/study/rdma-allreduce
./scripts/lab.sh check        # 호스트 도구, /dev/kvm 권한, 여유 메모리 확인
./scripts/lab.sh up           # 준비 + 부팅 + cloud-init 대기 + rxe 설정 + 검증
```

`up`은 아래 단계를 순서대로 실행합니다. 첫 실행은 이미지 다운로드(약 600MB)와 패키지 설치 때문에
5~10분쯤 걸리고, 그다음부터는 1분 안팎입니다.

1. `prepare`: base 이미지 다운로드, 실습용 ssh 키 생성, 노드별 디스크(base 이미지 위의 qcow2 overlay)와 cloud-init seed ISO 생성
2. `start`: VM을 백그라운드로 부팅
3. `wait`: ssh가 열리고 cloud-init(패키지 설치 등)이 끝날 때까지 대기
4. `rxe`: 각 노드에 `rxe0` 생성 (부팅 때 이미 만들어지지만 확인 차원에서 다시 실행)
5. `verify`: 장치 상태 확인, 데이터 네트워크 ping, `ibv_rc_pingpong`, `ib_send_lat`, `ib_write_bw`

### 메모리가 부족하면

기본값은 4대 × 1GiB입니다. 호스트 메모리가 빠듯하면 노드 수를 줄여서 시작하세요.

```bash
NODES=2 ./scripts/lab.sh up
```

**주의**: `NODES`는 모든 명령에서 같은 값을 써야 합니다. 매번 앞에 붙이기 번거로우면
`export NODES=2`를 하거나 `lab/config.sh`의 기본값을 바꾸세요.
노드 수를 바꿀 때는 `/etc/hosts`가 다시 만들어지도록 `destroy` 후 `up` 하세요.

### 평소 사용

```bash
./scripts/lab.sh status           # 상태 확인
./scripts/lab.sh ssh 1            # node1 셸 접속
./scripts/lab.sh ssh 2 'ibv_devinfo -d rxe0'   # 명령 한 줄 실행
./scripts/lab.sh stop             # 종료 (디스크 유지)
./scripts/lab.sh start && ./scripts/lab.sh wait   # 다시 켜기
./scripts/lab.sh destroy          # 노드 디스크 삭제 (base 이미지는 유지, 다음 up이 빠름)
```

### VM 안에서 직접 RDMA 테스트하기

```bash
# node2 (서버)
ibv_rc_pingpong -d rxe0 -g $(rxe-gid)
# node1 (클라이언트)
ibv_rc_pingpong -d rxe0 -g $(rxe-gid) node2

# 대역폭 / 지연 (perftest). 서버는 인자 없이, 클라이언트는 서버 이름을 붙임
ib_write_bw -d rxe0 -x $(rxe-gid) -F --report_gbits          # node2
ib_write_bw -d rxe0 -x $(rxe-gid) -F --report_gbits node2    # node1
```

`-g` / `-x`는 GID 인덱스입니다. rxe는 IPv6 link-local GID와 IPv4 GID를 함께 만드는데,
IPv4 주소로 통신하려면 IPv4-mapped RoCE v2 GID를 골라야 합니다. `rxe-gid`가 이 인덱스를 찾아 줍니다.

### 코드 작업 흐름 (1단계부터)

호스트의 `~/study/rdma-allreduce`가 VM의 `/lab`이므로 에디터는 호스트에서 쓰고,
빌드와 실행은 VM에서 합니다.

```bash
./scripts/lab.sh ssh 1
cd /lab/src && make && ./pingpong ...
```

## 문제 해결

| 증상 | 확인할 것 |
|---|---|
| `wait`에서 ssh가 안 열림 | `.vm/node<i>/console.log`에서 부팅 로그 확인 |
| cloud-init 오류 | `./scripts/lab.sh ssh 1 'sudo cat /var/log/cloud-init-output.log'` |
| `rxe0`가 없음 | `./scripts/lab.sh ssh 1 'sudo systemctl status rxe; sudo journalctl -u rxe'` |
| 노드끼리 ping이 안 됨 | 모든 VM이 같은 `MCAST_ADDR`인지, 호스트 방화벽이 멀티캐스트 UDP를 막는지 확인 |
| perftest가 `Couldn't allocate MR` | memlock 제한. 새로 ssh 접속해서 `ulimit -l`이 `unlimited`인지 확인 |
| 포트 충돌 | `SSH_BASE_PORT=2300 ./scripts/lab.sh ...` |

## Soft-RoCE 성능에 대해

rxe는 RDMA 프로토콜을 커널 소프트웨어로 처리하기 때문에 CPU를 많이 쓰고, 실제 RDMA NIC보다
지연이 크고 대역폭이 낮습니다. 여기에 VM 사이 패킷이 호스트의 UDP 소켓을 거치는 비용도 더해집니다.
따라서 이 환경에서 나오는 숫자는 **절대값이 아니라 알고리즘 간 상대 비교용**으로만 씁니다.
6단계에서는 `tc`로 대역폭과 지연을 일정하게 제한해서 더 해석하기 쉬운 조건을 만듭니다.
