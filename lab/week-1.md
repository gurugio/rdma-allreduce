# Week 1

지금까지는 이제 뭘 해볼까 이책을 볼까 저책을 볼까 아니면 뭘 만들어볼까 고민을 하고, 시작했다가 재미없거나 내 의도와 맞지 않아서 중단했던게 많았습니다.
이번에는 조금 다르게 시작해볼까해서 ClaudeCode를 구독했고, 내 이력서를 입력하고 이런 이력을 가진 개발자에게 해볼만한 토이 프로젝트와 공부 방향에 대해 질문을 해봤습니다.
현재 인프라회사에서 일한지 10년이 되었고 RDMA/Infiniband관련 경력과 VM최적화 관련 경력이 있으니 AI 인프라에서 많이 사용되는 환경을 경험할 수 있는 토이 프로젝트 rdma-allreduce를 추천해줬습니다.
아직은 rdma-allreduce라는게 뭘 하려는건지 어디에 사용되는건지도 잘 모릅니다. 단시 Soft-RoCE를 사용해서 RDMA 통신을 시물레이션하고, 그걸 활용한 무언가라는 것만 알고있습니다.

ClaudeCode가 실험을 위해 rdma-allreduce라는 디렉토리와 몇가지 파일을 만들어줬습니다.
실제로 실행해보기 전에 각 파일을 읽어봤습니다.
가장 먼저 PLAN.md 파일은 매 주말에 무엇을 실행해보고 공부해야할지 스케줄이 적혀있습니다.
그리고 lab/README.md 파일은 이 프로젝트에 현재 어떤 파일들이 있고, ./script/lab.sh 파일을 어떻게 실행하면 될지 등의 설명이 있습니다.
script/lab.sh 파일은 Qemu를 이용해서 몇개의 노드(VM)를 생성하고, 각 노드안에 Soft RoCE 드라이버를 실행해서 RDMA 통신이 가능하도록 설정해놓는 파일입니다.
노드 갯수나 IP 주소등 세부 설정은 lab/config.sh에 있습니다.
노드 안에서 실행될 스크립트 파일은 lab/guest/에 있습니다. lab/guest/setup-rxe.sh 파일은 rdma 커널 모듈을 로드하고 rxe0 장치 파일을 생성하는 커널 셋팅 작업을 합니다.
lab/guest/rxe-gid.sh 파일은 각 노드의 RDMA 장치가 가진 GID 값을 찾아서 출력합니다. 이 GID 값으로 RDMA 장치들간에 통신을 하게됩니다.

이제 현재 존재하는 파일들을 대략 알아봤으니 실행해보기로 합니다.
README.md 파일을 읽으면 `./scripts/lab.sh up` 명령을 실행하면 디폴트로 4개의 노드를 실행한다고 합니다. up이라는 옵션을 Ubuntu Cloud 이미지를 받고 Qemu를 이용해서 VM을 만들어주기까지 해주는 옵션입니다.
처음 노드가 생성되므로 패키지를 설치하고 각종 설정을 추가하는데 시간이 좀 걸립니다.

제가 가장 주목한 부분은 rdmacm-utils, ibverbs-utils 등의 패키지에 있는 각종 rdma 셋팅 관련 명령입니다.

## modprobe rdma_rxe: rdma_rxe 모듈을 로드한다.
rdma는 RDMA를 말하는 것인데 rdma_rxe가 Soft-RoCE를 구현한 모듈이다. 이 모듈만 로드하면 다른 필요한 모듈을 자동으로 로드해준다.
rdma_rxe모듈은 아래와 같이 ib_core 등 infiniband 관련 모듈들과 의존성을 가진다. 나중에 각 모듈의 코드를 보기 전에는 각 모듈이 무엇을 하는지는 파악할 수 없지만 일단 이 실험이 Soft RoCE를 사용하므로 rdma_rxe 모듈이 필요하다는 것만 이해했다.
```bash
lab@node1:~$ lsmod | grep rdma_rxe
rdma_rxe              192512  0
ib_uverbs             196608  2 rdma_rxe,rdma_ucm
ip6_udp_tunnel         16384  1 rdma_rxe
udp_tunnel             32768  1 rdma_rxe
ib_core               516096  8 rdma_cm,rdma_rxe,rpcrdma,iw_cm,ib_iser,rdma_ucm,ib_uverbs,ib_cm
```

## rdma link add rxe0 type rxe netdev data0
data0은 네트워크 초기 셋팅을 할 때 만들어놓은 이더넷 인터페이스인데 고정 IP 10.10.0.11 ~ 10.10.0.14를 가진다. 이 이더넷 인터페이스 위에 rxe타입 (=Soft RoCE타입)의 장치를 rxe0 이름으로 생성한다.

## rdma link show rxe0/1
rxe0은 장치 이름이고 1은 포트 번호이다. 예전 회사에서 다뤄봤던 Infiniband MLX4 장치는 1/2 두개의 포트를 가졌는데 지금은 Soft RoCE 장치이므로 1개의 포트만 있다.
다음과 같이 상태 정보가 출력된다. LINK_UP이니까 링크 레이어와 연결이 된 것은 확인할 수 있다.
```bash
lab@node1:~$ rdma link show rxe0/1
link rxe0/1 state ACTIVE physical_state LINK_UP netdev data0 
```


## rxe0 장치의 sysfs 파일은 /sys/class/infiniband/rxe0 에 있다.
그중에서 우리는 포트 1을 쓰므로 /sys/class/infiniband/rxe0/ports/1/ 디렉토리에 필요한 정보가 있다.
```
lab@node1:~$ ls /sys/class/infiniband/rxe0/
fw_ver  node_desc  node_guid  node_type  parent  ports  power  subsystem  sys_image_guid  uevent
lab@node1:~$ cat /sys/class/infiniband/rxe0/node_desc 
node1 rxe0
```

## rxe-gid.sh 파일에서 GID 값을 찾는 방법
아래와 같이 gids, gid_attrs/types, gid_attrs/ndevs 디렉토리에는 1024개의 파일들이 있다. 파일의 이름은 0, 1, 2, 3, ..., 1023인데 파일 이름이 의미하는 것은 GID 테이블의 인덱스이다.
IP주소마다 GID를 생성하므로, 시스템에 1024개의 GID를 저장할 수 있는 테이블을 만들어놓은 것이다.
아래와 같이 파일 내용을 확인해보면 GID테이블의 0번 인덱스, 즉 GID[0]의 값이 현재 노드의 IPv6 IP값이고 타입이 RoCE v2라는 것을 알 수 있다.
GID[1]은 IPv4 IP 10.10.0.11 (16진수로 0a0a:000b) 이다.
rxe0장치는 data0 인터페이스를 사용하고, data0인터페이스는 2개의 IP주소 (IPv6 1개, IPv4 1개)를 가지므로 GID테이블에 2개의 GID를 저장한 것이다.
rxe-gid.sh 파일은 "0000:0000:0000:0000:0000:ffff:*" 형태의 GID 값을 찾으므로 GID[1]에 있는 GID값을 찾게된다.
```
lab@node1:~$ ls /sys/class/infiniband/rxe0/ports/1/gids/ | wc
   1024    1024    4010
lab@node1:~$ ls /sys/class/infiniband/rxe0/ports/1/gid_attrs/types/ | wc
   1024    1024    4010
lab@node1:~$ ls /sys/class/infiniband/rxe0/ports/1/gid_attrs/ndevs/ | wc
   1024    1024    4010

lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gid_attrs/types/1
RoCE v2
lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gid_attrs/types/2
cat: /sys/class/infiniband/rxe0/ports/1/gid_attrs/types/2: Invalid argument

lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gids/1
0000:0000:0000:0000:0000:ffff:0a0a:000b
lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gids/2
0000:0000:0000:0000:0000:0000:0000:0000

lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gid_attrs/ndevs/1
data0
lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gid_attrs/ndevs/2
cat: /sys/class/infiniband/rxe0/ports/1/gid_attrs/ndevs/2: Invalid argument

lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gids/0
fe80:0000:0000:0000:5054:00ff:fe10:0001
lab@node1:~$ cat /sys/class/infiniband/rxe0/ports/1/gid_attrs/types/0
RoCE v2

lab@node1:~$ ibv_devinfo -v | grep GID
			GID[  0]:		fe80::5054:ff:fe10:1, RoCE v2
			GID[  1]:		::ffff:10.10.0.11, RoCE v2

```

## ibv_devices
노드의 GUID를 확인할 수 있는데 MAC 어드레스에서 생성된 값이다.
```
lab@node1:~$ ibv_devices 
    device          	   node GUID
    ------          	----------------
    rxe0            	505400fffe100001
lab@node1:~$ cat /sys/class/infiniband/rxe0/node_guid 
5054:00ff:fe10:0001

```

## ibv_devinfo -d rxe0
포트 1개를 쓰고 있고 포트의 상태, MTU와 이더넷을 링크 레이어로 사용하고 있다는 등의 정보 확인
transport가 Infiniband라고 나옴. 링크레이어는 이더넷이고 transport 레이어는 Infiniband를 사용하는게 바로 Soft RoCE의 역할이다.
```
lab@node1:~$ ibv_devinfo -d rxe0
hca_id:	rxe0
	transport:			InfiniBand (0)
	fw_ver:				0.0.0
	node_guid:			5054:00ff:fe10:0001
	sys_image_guid:			5054:00ff:fe10:0001
	vendor_id:			0xffffff
	vendor_part_id:			0
	hw_ver:				0x0
	phys_port_cnt:			1
		port:	1
			state:			PORT_ACTIVE (4)
			max_mtu:		4096 (5)
			active_mtu:		4096 (5)
			sm_lid:			0
			port_lid:		0
			port_lmc:		0x00
			link_layer:		Ethernet
```

## 노드의 GUID와 GID의 차이
node GUID: 노드의 고유한 장치 번호, 제조사에서 펌웨어에 고정된 값을 저장함, MAC 어드레스와 유사 (Soft RoCE는 제조사가 없으므로 MAC 어드레스를 가지고 생성함)
port GUID: 포트의 고유한 장치 번호, 제조사에서 펌웨어에 고정된 값을 저장함.
GID: (RoCE에서는) 포트의 GID 테이블에 IP 갯수만큼 저장되어있음. IP 주소처럼 네트워크 통신에 사용됨
결국 GUID는 장치를 식별하는 것이고 통신에 사용되는 것은 GID이다.

## ibv_rc_pingpong을 활용한 네트워크 연결 확인
1. 서버 실행: 다음과 같이 실행하면 서버가 실행되고 클라이언트 연결을 기다린다.
```
# -d rxe0: rxe0 장치 사용
# -i 1: 포트 1번 사용
# -g 1: GID 테이블에서 1번 GID[1]에 있는 GID를 사용
lab@node1:~$ ibv_rc_pingpong -d rxe0 -i 1 -g 1
  local address:  LID 0x0000, QPN 0x000018, PSN 0xde4858, GID ::ffff:10.10.0.11
```

2. 클라이언트 실행: 클라이언트가 서버의 IP주소에 연결됨
```
# -d rxe0: rxe0 장치 사용
# -i 1: 포트 1번 사용
# -g 1: GID 테이블에서 1번 GID[1]에 있는 GID를 사용
# 10.10.0.11: 서버의 IP주소
lab@node2:~$ ibv_rc_pingpong -d rxe0 -i 1 -g 1 10.10.0.11
  local address:  LID 0x0000, QPN 0x00001a, PSN 0x1254bb, GID ::ffff:10.10.0.12
  remote address: LID 0x0000, QPN 0x000018, PSN 0xde4858, GID ::ffff:10.10.0.11
8192000 bytes in 0.31 seconds = 213.80 Mbit/sec
1000 iters in 0.31 seconds = 306.53 usec/iter
```

3. 서버에서 클라이언트 연결 받음: 연결한 클라이언트의 주소 ::ffff:10.10.0.12 확인됨
```
lab@node1:~$ ibv_rc_pingpong -d rxe0 -i 1 -g 1
  local address:  LID 0x0000, QPN 0x000018, PSN 0xde4858, GID ::ffff:10.10.0.11
  remote address: LID 0x0000, QPN 0x00001a, PSN 0x1254bb, GID ::ffff:10.10.0.12
8192000 bytes in 0.31 seconds = 213.77 Mbit/sec
1000 iters in 0.31 seconds = 306.57 usec/iter
```

4. node3 => node1
```
lab@node3:~$ ibv_rc_pingpong -d rxe0 -g 1 -n 1000 10.10.0.11
  local address:  LID 0x0000, QPN 0x000011, PSN 0x1619a3, GID ::ffff:10.10.0.13
  remote address: LID 0x0000, QPN 0x00001f, PSN 0x632100, GID ::ffff:10.10.0.11
8192000 bytes in 0.32 seconds = 204.43 Mbit/sec
1000 iters in 0.32 seconds = 320.57 usec/iter
```

5. node4 => node1
```
gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 4 'ibv_rc_pingpong -d rxe0 -g 1 -n 1000 10.10.0.11'
  local address:  LID 0x0000, QPN 0x000011, PSN 0x687480, GID ::ffff:10.10.0.14
  remote address: LID 0x0000, QPN 0x000020, PSN 0x4e534d, GID ::ffff:10.10.0.11
8192000 bytes in 0.32 seconds = 207.95 Mbit/sec
1000 iters in 0.32 seconds = 315.16 usec/iter
```

## scripts/lab.sh verify 분석
1. node2에 ivb_rc_pingpong 서버 실행, node1에서 ibv_rc_pingpong 클라이언트 실행
```
# node2
lab@node2:~$ ibv_rc_pingpong -d rxe0 -g 1 -n 1000
  local address:  LID 0x0000, QPN 0x00001e, PSN 0x6e9dfc, GID ::ffff:10.10.0.12
  remote address: LID 0x0000, QPN 0x00001c, PSN 0x8f6d54, GID ::ffff:10.10.0.11
8192000 bytes in 0.30 seconds = 219.51 Mbit/sec
1000 iters in 0.30 seconds = 298.55 usec/iter
# node1
lab@node1:~$ ibv_rc_pingpong -d rxe0 -g 1 -n 1000 node2
  local address:  LID 0x0000, QPN 0x00001c, PSN 0x8f6d54, GID ::ffff:10.10.0.11
  remote address: LID 0x0000, QPN 0x00001e, PSN 0x6e9dfc, GID ::ffff:10.10.0.12
8192000 bytes in 0.30 seconds = 219.85 Mbit/sec
1000 iters in 0.30 seconds = 298.09 usec/iter
```

2. ib_send_lat는 두 노드간 RDMA Send latency를 측정한다.
```
# node2
lab@node2:~$ timeout 60 ib_send_lat -d rxe0 -x 1 -F

************************************
* Waiting for client to connect... *
************************************
---------------------------------------------------------------------------------------
                    Send Latency Test
 Dual-port       : OFF		Device         : rxe0
 Number of qps   : 1		Transport type : IB
 Connection type : RC		Using SRQ      : OFF
 PCIe relax order: ON
 ibv_wr* API     : OFF
 RX depth        : 512
 Mtu             : 4096[B]
 Link type       : Ethernet
 GID index       : 1
 Max inline data : 0[B]
 rdma_cm QPs	 : OFF
 Data ex. method : Ethernet
---------------------------------------------------------------------------------------
 local address: LID 0000 QPN 0x001f PSN 0xed510b
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:12
 remote address: LID 0000 QPN 0x001d PSN 0x3bd6ce
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:11
---------------------------------------------------------------------------------------
 #bytes #iterations    t_min[usec]    t_max[usec]  t_typical[usec]    t_avg[usec]    t_stdev[usec]   99% percentile[usec]   99.9% percentile[usec] 
 2       1000          76.00          226.43       93.06    	       96.22       	12.52  		158.14  		226.43 
---------------------------------------------------------------------------------------
# node1
lab@node1:~$ ib_send_lat -d rxe0 -x 1 -F node2
---------------------------------------------------------------------------------------
                    Send Latency Test
 Dual-port       : OFF		Device         : rxe0
 Number of qps   : 1		Transport type : IB
 Connection type : RC		Using SRQ      : OFF
 PCIe relax order: ON
 ibv_wr* API     : OFF
 TX depth        : 1
 Mtu             : 4096[B]
 Link type       : Ethernet
 GID index       : 1
 Max inline data : 0[B]
 rdma_cm QPs	 : OFF
 Data ex. method : Ethernet
---------------------------------------------------------------------------------------
 local address: LID 0000 QPN 0x001d PSN 0x3bd6ce
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:11
 remote address: LID 0000 QPN 0x001f PSN 0xed510b
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:12
---------------------------------------------------------------------------------------
 #bytes #iterations    t_min[usec]    t_max[usec]  t_typical[usec]    t_avg[usec]    t_stdev[usec]   99% percentile[usec]   99.9% percentile[usec] 
 2       1000          76.47          210.56       93.03    	       96.31       	12.63  		158.43  		210.56 
---------------------------------------------------------------------------------------
```

3. ib_write_bw는 RDMA Write bandwidth 측정한다.
특이한점: BW peak는 1.52인데 BW average는 0.54이다. 최대 값이 평균의 3배이므로 전송이 고르게 실행되지 못하고 끊기는 경우가 있다는 결론이다.

```
# node2
lab@node2:~$ timeout 60 ib_write_bw -d rxe0 -x 1 -F --report_gbits

************************************
* Waiting for client to connect... *
************************************
---------------------------------------------------------------------------------------
                    RDMA_Write BW Test
 Dual-port       : OFF		Device         : rxe0
 Number of qps   : 1		Transport type : IB
 Connection type : RC		Using SRQ      : OFF
 PCIe relax order: ON
 ibv_wr* API     : OFF
 CQ Moderation   : 1
 Mtu             : 4096[B]
 Link type       : Ethernet
 GID index       : 1
 Max inline data : 0[B]
 rdma_cm QPs	 : OFF
 Data ex. method : Ethernet
---------------------------------------------------------------------------------------
 local address: LID 0000 QPN 0x0020 PSN 0x82046e RKey 0x001155 VAddr 0x007f6116d29000
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:12
 remote address: LID 0000 QPN 0x001e PSN 0x7babee RKey 0x000f6b VAddr 0x00756251b88000
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:11
---------------------------------------------------------------------------------------
 #bytes     #iterations    BW peak[Gb/sec]    BW average[Gb/sec]   MsgRate[Mpps]
 65536      5000             1.52               0.54   		   0.001025
---------------------------------------------------------------------------------------
# node1
lab@node1:~$ ib_write_bw -d rxe0 -x 1 -F --report_gbits node2
---------------------------------------------------------------------------------------
                    RDMA_Write BW Test
 Dual-port       : OFF		Device         : rxe0
 Number of qps   : 1		Transport type : IB
 Connection type : RC		Using SRQ      : OFF
 PCIe relax order: ON
 ibv_wr* API     : OFF
 TX depth        : 128
 CQ Moderation   : 1
 Mtu             : 4096[B]
 Link type       : Ethernet
 GID index       : 1
 Max inline data : 0[B]
 rdma_cm QPs	 : OFF
 Data ex. method : Ethernet
---------------------------------------------------------------------------------------
 local address: LID 0000 QPN 0x001e PSN 0x7babee RKey 0x000f6b VAddr 0x00756251b88000
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:11
 remote address: LID 0000 QPN 0x0020 PSN 0x82046e RKey 0x001155 VAddr 0x007f6116d29000
 GID: 00:00:00:00:00:00:00:00:00:00:255:255:10:10:00:12
---------------------------------------------------------------------------------------
 #bytes     #iterations    BW peak[Gb/sec]    BW average[Gb/sec]   MsgRate[Mpps]
 65536      5000             1.52               0.54   		   0.001025
---------------------------------------------------------------------------------------
```

## RDMA에서 Send와 Write의 차이
(아래는 ClaudeCode가 써준 것임. 아직 제대로 이해했다고 생각하지 않음. 앞으로 실험하면서 이해하려함.)

한 줄 요약: **SEND는 받는 쪽이 데이터를 둘 곳을 정하는 양방향(two-sided) 통신**이고,
**RDMA WRITE는 보내는 쪽이 상대 메모리 주소를 직접 지정해서 써 넣는 단방향(one-sided) 통신**이다.

### SEND / RECV: 우편함에 편지 넣기
```
 node1 (보내는 쪽)                        node2 (받는 쪽)
                                          ① ibv_post_recv(버퍼 B)   ← 미리 우편함을 준비
 ② ibv_post_send(SEND, 내 버퍼 A) ──────▶ ③ 데이터가 B에 들어감
 ④ 내 CQ에 완료 (보냈음)                   ④ 내 CQ에 완료 (받았음, 몇 바이트)
```
- 받는 쪽이 **먼저 RECV WR을 올려 둬야** 한다 (받을 버퍼를 receive queue에 넣어 두기).
- RECV가 준비되지 않았는데 SEND가 도착하면 **RNR(Receiver Not Ready)** 이 나고, 보내는 쪽이 재전송한다 (`rnr_retry`).
- 보내는 쪽은 상대 메모리의 주소나 키를 몰라도 된다. 데이터가 어디에 들어갈지는 받는 쪽이 정한다.
- 받는 쪽 CQ에도 완료가 생기므로 "데이터가 도착했다"는 것을 바로 알 수 있다.

### RDMA WRITE: 열쇠를 받아서 남의 창고에 직접 넣기
```
 node1 (쓰는 쪽)                           node2 (쓰이는 쪽)
                                           ⓪ MR 등록 (IBV_ACCESS_REMOTE_WRITE)
 ⓪ TCP 등으로 node2의 주소와 rkey를 받아 둠  ◀── 주소 + rkey 전달
 ① ibv_post_send(RDMA_WRITE, 내 버퍼 A,
        remote_addr, rkey) ──────────────▶ ② NIC가 그 주소에 바로 기록
 ③ 내 CQ에 완료                              (아무 일도 모름: RECV 소모 없음, CQ 완료 없음)
```
- 받는 쪽은 MR을 원격 쓰기 권한으로 등록하고, **가상 주소와 rkey(원격 접근 허가 키)를 미리 상대에게 알려 줘야** 한다.
- 그 뒤로 받는 쪽 애플리케이션은 **아무것도 하지 않는다.** 매번 RECV를 올릴 필요도 없다.
- 받는 쪽에는 **완료 알림이 없다.** 데이터가 다 왔는지 알려면 다른 방법이 필요하다.
  - 버퍼의 마지막 바이트를 계속 확인(polling)하기 (`ib_write_lat`가 이 방식)
  - WRITE 뒤에 SEND를 하나 더 보내 "다 썼다"고 알리기
  - RDMA WRITE with IMM 쓰기 (아래)

### 비교
| | SEND / RECV | RDMA WRITE |
|---|---|---|
| 방식 | two-sided | one-sided |
| 받는 쪽 준비 | 매번 RECV WR 필요 | MR 등록 + 주소/rkey 공유 (한 번) |
| 데이터 위치 결정 | 받는 쪽 (RECV 버퍼) | 보내는 쪽 (`remote_addr`) |
| 받는 쪽 완료 알림 | 있음 | **없음** |
| 실패 위험 | RECV 부족 → RNR | 잘못된 주소/rkey → 접근 오류, QP 에러 |
| verbs 코드 | `opcode = IBV_WR_SEND` | `opcode = IBV_WR_RDMA_WRITE`, `wr.rdma.remote_addr`, `wr.rdma.rkey` |

### 그 사이: RDMA WRITE with IMM
- `IBV_WR_RDMA_WRITE_WITH_IMM`: 데이터는 WRITE처럼 상대 메모리의 지정한 주소에 바로 들어가고,
  32비트 즉시값(immediate)이 함께 가서 받는 쪽 RECV 하나를 소모하고 **받는 쪽 CQ에 완료가 생긴다.**
- PLAN.md 2단계와 5단계에서 이것을 "청크 도착 신호"로 쓴다. 데이터는 WRITE로 효율적으로 보내고,
  받는 쪽은 "청크 k가 도착했다"는 것을 CQ로 알 수 있다.

### 이 프로젝트와의 연결
- **1-A** (SEND/RECV만): 주소와 rkey를 교환하지 않아도 돼서 가장 단순한 시작점이다.
- **2단계**: TCP로 교환하는 정보에 rkey와 버퍼 주소를 추가한다. WRITE를 하려면 이것이 필요하다.
- **5단계** (credit 기반 흐름 제어): WRITE는 받는 쪽의 허락 없이 메모리를 덮어쓴다.
  받는 쪽이 아직 reduce하지 않은 버퍼에 다음 청크를 써 버리면 데이터가 깨지므로,
  "이 버퍼는 비었으니 써도 된다"는 credit을 따로 돌려줘야 한다. SEND에서는 RECV를 올리는 것 자체가 그 허락 역할을 한다.

### perftest 도구 이름
- perftest에는 모든 조합이 있다: `ib_send_lat`/`ib_send_bw`, `ib_write_lat`/`ib_write_bw`, `ib_read_lat`/`ib_read_bw`.
- `lab.sh verify`가 "SEND 지연"과 "WRITE 대역폭"을 고른 것은 동작 확인용으로 하나씩 고른 것일 뿐이다.
- 비교하려면 같은 메시지 크기로 `ib_send_bw` vs `ib_write_bw`, `ib_send_lat` vs `ib_write_lat`을 나란히 돌려 본다. (실험할 것)

### Soft-RoCE에서 주의할 점
- 실제 NIC에서 WRITE가 좋은 이유는 **받는 쪽 CPU가 전혀 개입하지 않는다**는 점이다. NIC가 DMA로 메모리에 바로 쓴다.
- rxe는 NIC를 소프트웨어로 흉내 내므로 **WRITE든 SEND든 받는 쪽 커널(CPU)이 패킷을 처리해서 메모리에 복사한다.**
- 그래서 rxe에서는 SEND와 WRITE의 성능 차이가 실제 NIC보다 작거나 다르게 나올 수 있다. 측정해서 확인해 볼 것.

## 자주 걸리는 문제 확인
```
gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 1 'ulimit -l'
unlimited
gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 2 'ulimit -l'
unlimited

gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 1 'ip link show data0'
3: data0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc fq_codel state UP mode DEFAULT group default qlen 1000
    link/ether 52:54:00:10:00:01 brd ff:ff:ff:ff:ff:ff
gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 2 'ip link show data0'
3: data0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9000 qdisc fq_codel state UP mode DEFAULT group default qlen 1000
    link/ether 52:54:00:10:00:02 brd ff:ff:ff:ff:ff:ff

gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 1 'sudo ufw status'
Status: inactive
gkim@gkim-laptop:~/study/rdma-allreduce$ ./scripts/lab.sh ssh 2 'sudo ufw status'
Status: inactive
```
