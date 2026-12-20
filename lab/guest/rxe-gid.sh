#!/bin/bash
# Runs inside each VM (installed as /usr/local/bin/rxe-gid).
# Prints the GID index of the IPv4 RoCE v2 GID of an RDMA device, for
# `ibv_rc_pingpong -g <idx>` and perftest `-x <idx>`.
#
# 왜 필요한가:
#   RoCE에서는 IP 주소 역할을 GID(Global IDentifier, 128비트)가 한다. 장치마다 GID 테이블이
#   있고, QP를 연결할 때(RTR 전환 시 ah_attr.grh.sgid_index) "몇 번 GID를 출발지로 쓸지"를
#   인덱스로 지정해야 한다. 장치 하나에도 GID가 여러 개 생긴다.
#   rxe는 RoCE v2만 지원하므로 이 실습 VM(node1)에서는 보통 이렇게 보인다:
#     0: fe80::...         (IPv6 link-local, RoCE v2)
#     1: ::ffff:10.10.0.11 (IPv4, RoCE v2)   <- 우리가 원하는 것
#   실제 NIC(예: mlx5)는 같은 주소마다 RoCE v1, v2 항목이 따로 생겨 번호가 더 밀린다.
#   인덱스 번호는 환경마다 달라질 수 있어서 하드코딩하면 안 되고, 이 스크립트로 찾는다.
#   잘못된 인덱스를 쓰면 QP가 RTR로 넘어가지 못하거나 패킷이 조용히 버려진다.

# set -e: 명령이 실패하면 즉시 종료. set -u: 정의되지 않은 변수 사용을 에러로 처리.
# set -o pipefail: 파이프 중간 명령의 실패도 전체 실패로 본다.
# (아래의 '... || continue'처럼 ||로 이어진 명령은 set -e의 적용을 받지 않는다.)
set -euo pipefail

# 첫 번째 인자: GID를 조회할 RDMA 장치 이름. 없으면 rxe0.
DEV="${1:-rxe0}"
# 커널은 RDMA 장치의 정보를 sysfs의 /sys/class/infiniband/<장치>/ 아래에 파일로 보여 준다.
# 이름이 infiniband인 것은 역사적인 이유이고, RoCE 장치(rxe)도 여기에 나타난다.
# ports/1: rxe 장치의 포트는 1번 하나뿐이다 (RDMA 포트 번호는 0이 아니라 1부터 시작).
PORT_DIR="/sys/class/infiniband/$DEV/ports/1"

# ports/1/gids/ 디렉터리에는 GID 테이블의 항목마다 파일이 하나씩 있다.
# 파일 이름이 인덱스(0, 1, 2, ...)이고, 내용이 그 인덱스의 GID 값이다.
# 'ibv_devinfo -v'의 GID 테이블 출력도 같은 정보를 보여 준다.
for gid_file in "$PORT_DIR"/gids/*; do
    # ${변수##*/}: 마지막 '/'까지를 지우는 bash 문법. 즉 경로에서 파일 이름만 남긴다.
    #   예: /sys/.../gids/3 -> 3  (이 값이 GID 인덱스)
    idx="${gid_file##*/}"
    # 해당 인덱스의 GID 값을 읽는다. 예: 0000:0000:0000:0000:0000:ffff:0a0a:000b
    # 읽기에 실패하면 에러를 숨기고(2>/dev/null) 다음 항목으로 넘어간다.
    gid="$(cat "$gid_file" 2>/dev/null)" || continue
    # gid_attrs/types/<인덱스>: 그 GID가 "IB/RoCE v1"인지 "RoCE v2"인지 알려 준다.
    #   비어 있는(사용하지 않는) 항목은 읽으면 에러가 나므로 건너뛴다.
    #   RoCE v1은 이더넷 프레임에 바로 실려 라우터를 넘지 못하고(L2 전용),
    #   RoCE v2는 UDP/IP(포트 4791)에 실려 라우팅이 가능하다. 요즘 데이터센터는 v2를 쓴다.
    type="$(cat "$PORT_DIR/gid_attrs/types/$idx" 2>/dev/null)" || continue
    # IPv4-mapped GIDs look like 0000:0000:0000:0000:0000:ffff:0a0a:000b
    # IPv4 주소는 IPv6의 "IPv4-mapped" 형식(::ffff:a.b.c.d)으로 GID가 된다.
    #   위 예에서 0a0a:000b = 0a.0a.00.0b = 10.10.0.11 (node1의 data0 주소).
    # 조건: 앞 80비트가 0이고 그다음이 ffff인(=IPv4에서 만들어진) GID이면서 타입이 RoCE v2.
    #   [[ ... == 패턴* ]]: 오른쪽이 따옴표 없는 패턴이면 bash 글롭 매칭을 한다.
    #   이렇게 하면 IPv6 link-local(fe80...) GID와 RoCE v1 GID가 걸러진다.
    if [[ "$gid" == 0000:0000:0000:0000:0000:ffff:* && "$type" == "RoCE v2" ]]; then
        # 찾은 인덱스만 출력한다. 다른 명령에서 $(rxe-gid)처럼 바로 쓸 수 있게
        # 숫자 외에는 아무것도 출력하지 않는다. 예: ib_write_bw -d rxe0 -x $(rxe-gid)
        echo "$idx"
        # 종료 코드 0(성공): 첫 번째로 찾은 항목에서 바로 끝낸다.
        exit 0
    fi
done
# 반복이 끝날 때까지 못 찾은 경우: data0에 IPv4 주소가 없거나, rxe0가 다른 NIC에 붙어 있거나,
# 장치 이름이 틀린 경우다. 메시지는 표준 에러로 보내 $(rxe-gid)의 결과에 섞이지 않게 하고,
# 종료 코드 1로 실패를 알려 호출한 쪽(스크립트)이 알아챌 수 있게 한다.
echo "no IPv4 RoCE v2 GID on $DEV" >&2
exit 1
