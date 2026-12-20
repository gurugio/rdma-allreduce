#!/bin/bash
# Runs inside each VM (installed as /usr/local/sbin/setup-rxe.sh, started by rxe.service).
# Creates the Soft-RoCE device rxe0 on top of the data network interface. Safe to re-run.

# set -e: 명령 하나라도 실패하면 즉시 종료한다. rxe0 생성에 실패했는데도 성공한 것처럼
#         넘어가면 rxe.service가 "성공"으로 기록되어 원인을 찾기 어려워진다.
# set -u: 정의되지 않은 변수를 쓰면 에러로 처리한다 (오타로 빈 값이 들어가는 것 방지).
# set -o pipefail: 파이프(a | b) 중간 명령이 실패해도 전체를 실패로 본다.
set -euo pipefail

# lab.sh에서 data0이라는 이름으로 고정 IP를 가진 이더넷 인터페이스를 생성함
# 첫 번째 인자: rxe를 올릴 이더넷 인터페이스. 없으면 data0.
#   Soft-RoCE는 RDMA 패킷을 UDP(포트 4791)에 담아 일반 이더넷으로 보내기 때문에,
#   어떤 NIC 위에서 동작할지 정해 줘야 한다. 노드끼리 연결된 data0을 써야
#   RDMA 트래픽이 관리용 NAT 네트워크(mgmt0)가 아닌 데이터 네트워크로 흐른다.
NETDEV="${1:-data0}"
# 두 번째 인자: 만들 RDMA 장치 이름. 없으면 rxe0.
#   이 이름이 ibv_devices에 보이고, 프로그램에서 ibv_open_device()로 여는 대상이 된다.
RXE="${2:-rxe0}"

# modprobe rdma_rxe: Soft-RoCE 커널 모듈을 로드한다.
#   rdma_rxe는 RDMA NIC(HCA)의 동작을 커널 소프트웨어로 흉내 내는 드라이버다.
#   이 모듈이 있어야 'rdma link add ... type rxe'로 장치를 만들 수 있다.
#   이미 로드되어 있으면 아무 일도 하지 않으므로 여러 번 실행해도 안전하다.
#   2>/dev/null: 모듈이 없을 때 나오는 에러 메시지는 숨기고, 아래에서 직접 처리한다.
if ! modprobe rdma_rxe 2>/dev/null; then
    # Ubuntu cloud 이미지의 기본 커널 패키지(linux-modules)에는 용량을 줄이려고
    # rdma_rxe가 빠져 있는 경우가 있다. 이 모듈은 linux-modules-extra 패키지에 들어 있다.
    # >&2: 안내 메시지를 표준 에러로 보내 journalctl -u rxe 로그에서 보이게 한다.
    echo "rdma_rxe module not found; installing linux-modules-extra-$(uname -r)" >&2
    # uname -r: 지금 실행 중인 커널 버전 (예: 6.8.0-49-generic).
    #   커널 모듈은 커널 버전과 정확히 맞아야 로드되므로, 같은 버전의 extra 패키지를 설치한다.
    apt-get install -y "linux-modules-extra-$(uname -r)"
    # 패키지를 설치한 뒤 다시 로드한다. 여기서도 실패하면 set -e 때문에 스크립트가 멈춘다.
    modprobe rdma_rxe
fi

# rdma link show rxe0/1: rxe0 장치의 1번 포트 상태를 조회한다.
#   ("장치/포트" 형식. rxe 장치는 포트가 1번 하나뿐이다.)
#   장치가 있으면 성공(0), 없으면 실패를 반환하므로 이미 만들어졌는지 확인하는 데 쓴다.
#   rxe.service는 부팅할 때마다 실행되고 lab.sh rxe로 수동 실행도 하기 때문에, 이 확인이
#   없으면 두 번째 실행 때 "이미 존재함" 에러가 나서 서비스가 실패로 표시된다.
if rdma link show "$RXE/1" >/dev/null 2>&1; then
    echo "$RXE already exists"
else
    # rdma link add rxe0 type rxe netdev data0:
    #   data0 이더넷 인터페이스 위에 rxe 타입의 RDMA 장치 rxe0를 새로 만든다.
    #   이때부터 rxe0가 ibv_devices에 나타나고, data0의 IP 주소로부터
    #   RoCE v2 GID(GID 테이블 항목)가 자동으로 생긴다 (rxe-gid로 인덱스 확인 가능).
    #   이것은 iproute2의 'rdma' 도구로, 예전 방식인 'rxe_cfg add data0'을 대체한다.
    rdma link add "$RXE" type rxe netdev "$NETDEV"
    echo "created $RXE on $NETDEV"
fi

# 마지막으로 상태를 출력해 결과를 확인한다.
#   정상이면 "state ACTIVE physical_state LINK_UP netdev data0"처럼 보인다.
#   data0이 내려가 있으면 DOWN으로 표시되므로 문제를 바로 알 수 있다.
#   set -e 때문에 장치가 없으면 여기서 실패로 끝나 서비스 상태에도 반영된다.
rdma link show "$RXE/1"
