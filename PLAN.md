# RDMA All-Reduce 프로젝트 단계별 실습 계획

GPU 없이 노트북이나 집 PC 한 대에서 끝낼 수 있는 계획입니다. 주말 위주로 **2026년 12월 19일(토)부터 2027년 4월 4일(일)까지 약 16주** 동안 진행합니다. 아래 날짜는 모두 토·일 주말 기준입니다.

## 목표와 원칙

- **목표**: libibverbs로 all-reduce 라이브러리를 직접 만들고, 알고리즘별 성능을 nccl-tests와 같은 방식으로 측정해 분석한다.
- **언어**: 핵심은 **C**. rdma-core 예제, perftest, NCCL이 모두 C/C++이라 참고하고 디버깅하기 쉽다. Rust 포팅은 마지막 보너스 단계로 둔다.
- **Soft-RoCE의 한계를 먼저 인정한다.** 성능이 실제 NIC와 다르기 때문에 절대 수치보다 **알고리즘 간 상대 비교와 비용 모델 분석**에 집중한다. 글에서 이 점을 솔직하게 밝히면 오히려 신뢰도가 올라간다.

---

## 0단계: 환경 구축 (2026-12-19(토)~12-20(일))

**할 일**
- QEMU VM 4대(각 2 vCPU, 1~4GB)를 하나의 L2 네트워크로 연결 → `lab/`, `scripts/lab.sh` 참고
- 각 VM에 Soft-RoCE 설정
  ```bash
  sudo apt install rdma-core ibverbs-utils perftest
  sudo modprobe rdma_rxe
  sudo rdma link add rxe0 type rxe netdev <iface>
  ibv_devices; ibv_devinfo -d rxe0
  ```
- 동작 확인: `ibv_rc_pingpong`, `ib_write_bw`, `ib_send_lat`

**자주 걸리는 문제**
- `ulimit -l unlimited` (memlock 제한)
- RoCEv2용 GID 인덱스 선택 (`ibv_devinfo -v`의 GID 테이블)
- 방화벽에서 UDP 4791 허용, 노드 간 MTU 일치

**결과물**: VM 생성과 rxe 설정 자동화 스크립트, 블로그 ① "Soft-RoCE로 집에서 RDMA 실습 환경 만들기"

## 1단계: 맛보기 실험 B, GPU 클라우드 분야가 나에게 맞는지 확인 (2026-12-26(토)~2027-01-03(일), 주말 2회)

**목적**: 본격적으로 시작하기 전에 "여러 노드에 걸친 통신과 클러스터를 다루는 일"이 재미있는지 직접 확인한다.
결과는 이후 단계의 비중을 정하는 데 쓴다. 여기서 만든 코드는 2단계에서 그대로 이어 쓴다.

### 1-A. 최소 RDMA pingpong 직접 작성 (2026-12-26(토)~12-27(일))

- 0단계 VM(node1, node2)에서 C로 작성. 코드는 `src/pingpong/`에 두고 VM의 `/lab`에서 빌드
- 범위를 일부러 좁힌다: RC QP 하나, **SEND/RECV만** (RDMA WRITE는 2단계로 미룸)
  1. 디바이스 열기 → PD → MR 등록 → CQ → QP 생성
  2. QP 상태 전환: RESET → INIT → RTR → RTS
  3. TCP 소켓으로 QPN, GID, PSN을 교환
  4. 메시지를 N번 주고받고 평균 왕복 시간 출력
- `ibv_rc_pingpong`과 결과를 비교해 비슷한 숫자가 나오면 완료

### 1-B. 가짜 GPU 클러스터에서 작업 스케줄링 (2027-01-02(토)~01-03(일))

- 호스트에서 kind(Docker 안의 Kubernetes)로 작은 클러스터를 만들고,
  **KWOK**으로 GPU 8장짜리 가짜 노드 수십 대를 붙인다 (`nvidia.com/gpu: 8`). 실제 GPU도, 큰 메모리도 필요 없다.
- **Kueue**를 설치해서 GPU 클러스터 운영팀이 실제로 고민하는 상황을 재현한다
  - 팀별 GPU 할당량(ClusterQueue / LocalQueue)
  - GPU 여러 장이 필요한 학습 작업은 전부 확보될 때까지 대기 (all-or-nothing admission)
  - 우선순위가 높은 작업이 낮은 작업을 밀어내기 (preemption)
  - (선택) 랙·노드 라벨로 같은 랙에 모아 배치하기 (topology-aware scheduling)
- 작업을 여러 개 넣고 대기 시간과 GPU 사용률을 간단한 스크립트로 집계
- 코드와 매니페스트는 `k8s/`에 둔다

### 회고 기록

실험마다 `docs/taste-test-B.md`에 짧게 적는다.
- 시간이 빨리 간 순간
- 지겹거나 귀찮았던 순간
- 더 해 보고 싶어진 것
- 1-A(저수준 통신)와 1-B(클러스터·스케줄링) 중 어느 쪽이 더 재미있었는지

**판단**
- 둘 다 재미있었다 → 계획대로 2단계부터 진행
- 1-A가 더 재미있었다 → 2~7단계(통신 라이브러리)에 집중
- 1-B가 더 재미있었다 → 통신 라이브러리는 5단계까지 줄이고, 클러스터 스케줄링·플랫폼 쪽 프로젝트를 추가
- 둘 다 별로였다 → 이 계획을 멈추고 방향을 다시 생각한다. 그것도 중요한 결과다.

**결과물**: `src/pingpong/`, `k8s/`, `docs/taste-test-B.md`

## 2단계: Verbs 심화 (2027-01-09(토)~01-10(일), 01-16(토)~01-17(일))

1단계의 pingpong을 확장한다. `rc_pingpong.c`와 비교하며 빠진 부분을 채운다.
1. TCP 교환 정보에 rkey와 버퍼 주소 추가
2. 순서대로 구현: RDMA WRITE → **RDMA WRITE with IMM** (이후 all-reduce에서 "청크 도착" 신호로 사용) → (선택) RDMA READ
3. 메시지 크기별 지연시간과 대역폭을 측정해 perftest(`ib_send_lat`, `ib_write_bw`) 결과와 비교

**참고**: rdma-core `libibverbs/examples`, RDMAmojo 블로그(Dotan Barak)

**결과물**: `rdma-pingpong` 코드, 블로그 ② "QP 상태 머신과 RDMA WRITE with IMM 이해하기"

## 3단계: Communicator 추상화 (2027-01-23(토)~01-24(일))

- rank 0을 rendezvous 서버로 두고 각 rank가 TCP로 접속해 연결 정보를 교환(bootstrap)
- ring 이웃(좌·우) 및 필요한 peer와 QP 연결
- API 설계 (NCCL/MPI 스타일)
  ```c
  comm_t *comm_init(int rank, int size, const char *root_addr);
  int comm_allreduce(comm_t *c, void *buf, size_t count,
                     dtype_t dtype, op_t op);
  void comm_destroy(comm_t *c);
  ```
- 통신용 버퍼는 미리 등록한 pre-registered buffer pool로 관리 (MR 등록 비용이 크기 때문)

## 4단계: 기준(baseline) 알고리즘 (2027-01-30(토)~01-31(일))

- **Naive**: root로 reduce한 뒤 broadcast
- **Recursive doubling**: log₂p 단계, 작은 메시지에 유리
- **정확성 테스트**: 랜덤 데이터를 넣고 단순 합산 결과와 비교. float는 합산 순서에 따라 오차가 생기므로 허용 오차를 둔다.

## 5단계: Ring all-reduce (2027-02-06(토)~02-07(일), 02-13(토)~02-14(일)), 핵심 단계

- **Reduce-scatter**(p−1 단계)와 **All-gather**(p−1 단계) 구현
- 데이터를 p개 청크로 나누고 단계마다 오른쪽 이웃에게 RDMA WRITE with IMM으로 전송
- **Credit 기반 흐름 제어**: 받는 쪽 버퍼가 비었을 때만 전송
- 이론 정리: 각 rank의 전송량은 `2(p−1)/p × N`이라 노드 수가 늘어도 거의 일정하다. 이것이 대역폭 최적인 이유다.

**참고**
- Baidu, "Bringing HPC Techniques to Deep Learning" (2017)
- Patarasuk & Yuan, *Bandwidth Optimal All-reduce Algorithms for Clusters of Workstations* (2009)
- Thakur, Rabenseifner, Gropp, *Optimization of Collective Communication Operations in MPICH* (2005)

**결과물**: 블로그 ③ "RDMA로 ring all-reduce 직접 구현하기"

## 6단계: 최적화 (2027-02-20(토)~02-21(일), 02-27(토)~02-28(일))

| 최적화 | 내용 |
|---|---|
| Pipelining | 청크를 더 작은 slice로 나눠 전송과 reduction을 겹치기 |
| Double buffering | 받는 버퍼를 2개 이상 두고 번갈아 사용 |
| 다중 outstanding WR | 송신 큐에 여러 요청을 동시에 넣기 |
| Selective signaling | N번째 WR마다만 completion 요청해 CQ 부하 줄이기 |
| Inline send | 작은 메시지는 MR 없이 WQE에 바로 담기 |
| Polling 방식 | busy polling과 event(completion channel) 비교 (RNBD polling 모드 경험과 연결) |
| SIMD reduction | AVX2/AVX-512로 float 합산 |
| (선택) Tree 알고리즘 | NCCL의 double binary tree 개념 구현 |

**분석 도구**: `perf`, eBPF(bpftrace)로 rxe 커널 경로와 CPU 사용량 추적

## 7단계: 벤치마크와 비용 모델 분석 (2027-03-06(토)~03-07(일), 03-13(토)~03-14(일))

- nccl-tests와 같은 형식으로 출력: 메시지 크기 8B~256MB, **algbw**와 **busbw** (`busbw = algbw × 2(n−1)/n`)
- **`tc`로 네트워크 조건 조절**: 대역폭 제한과 지연 추가로 실제 클러스터와 비슷한 환경을 흉내 냄
- **α-β 비용 모델 피팅**
  - Ring: `T ≈ 2(p−1)α + 2(p−1)/p · N·β`
  - Recursive doubling: `T ≈ log₂p · (α + N·β)`
- **알고리즘 교차점(crossover) 찾기**: 어느 메시지 크기부터 ring이 유리한지 확인 (NCCL이 알고리즘을 고르는 원리와 같음)
- **비교 대상**: PyTorch `torch.distributed`의 gloo 백엔드, 가능하면 Open MPI `MPI_Allreduce`

**결과물**: 블로그 ④ "α-β 모델로 본 all-reduce 알고리즘 선택: 직접 구현과 gloo, MPI 비교" (포트폴리오의 핵심 글)

## 8단계: PyTorch 연동 (선택, 2027-03-20(토)~03-21(일), 03-27(토)~03-28(일))

- ctypes나 C 확장으로 PyTorch 텐서를 직접 만든 all-reduce에 넘기기
- CPU에서 작은 모델(MNIST MLP)을 **수동 DDP**로 학습: 매 스텝 gradient를 내 all-reduce로 평균
- gloo로 학습했을 때와 loss 곡선이 같은지 검증
- 고급 옵션: C++ `ProcessGroup` 백엔드로 정식 등록

## 9단계: 보너스 (선택, 2027-04-03(토)~04-04(일))

- **장애 처리**: 타임아웃, QP 에러 상태 감지, 노드 장애 시 동작
- **Observability**: 단계별 지연과 대역폭을 Prometheus 메트릭으로 내보내기
- **Rust 포팅**: `ibverbs` 크레이트 등으로 핵심 부분을 다시 작성해 C 버전과 비교

---

## 저장소 구조 (목표)

```
rdma-allreduce/
├── PLAN.md         # 이 문서
├── lab/            # VM 설정, cloud-init
├── scripts/        # VM 실행, rxe 설정, 검증, tc 시나리오
├── k8s/            # 1-B: kind + KWOK + Kueue 매니페스트, 집계 스크립트
├── src/
│   ├── pingpong/   # 1-A, 2단계: verbs pingpong
│   ├── verbs.c     # QP/MR/CQ 래퍼
│   ├── bootstrap.c # TCP rendezvous
│   ├── algo_naive.c / algo_rd.c / algo_ring.c
│   └── reduce_simd.c
├── tests/          # 정확성 테스트
├── bench/          # nccl-tests 스타일 벤치마크, 그래프 스크립트
├── python/         # PyTorch 연동
└── docs/           # 설계 문서, 결과 분석
```

## 일정 요약

| 주차 | 날짜 (주말) | 단계 | 블로그 |
|---|---|---|---|
| 1 | 2026-12-19 ~ 12-20 | 0. 환경 구축 | ① Soft-RoCE 환경 |
| 2 | 2026-12-26 ~ 12-27 | 1-A. RDMA pingpong | (회고를 글로 써도 좋음) |
| 3 | 2027-01-02 ~ 01-03 | 1-B. GPU 스케줄링 + 회고 | |
| 4~5 | 2027-01-09 ~ 01-17 | 2. Verbs 심화 | ② QP와 RDMA WRITE |
| 6 | 2027-01-23 ~ 01-24 | 3. Communicator | — |
| 7 | 2027-01-30 ~ 01-31 | 4. Baseline 알고리즘 | — |
| 8~9 | 2027-02-06 ~ 02-14 | 5. Ring all-reduce | ③ Ring 구현 |
| 10~11 | 2027-02-20 ~ 02-28 | 6. 최적화 | (③에 포함하거나 별도 글) |
| 12~13 | 2027-03-06 ~ 03-14 | 7. 벤치마크·모델 분석 | ④ α-β 분석 |
| 14~15 | 2027-03-20 ~ 03-28 | 8. PyTorch 연동 | ⑤ 분산 학습 연동 |
| 16 | 2027-04-03 ~ 04-04 | 9. 보너스 | |

1단계가 끝나면 회고 결과에 따라 2단계 이후의 비중을 조정한다.
시간이 부족하면 **0~5단계와 7단계만 해도** 충분히 포트폴리오가 된다.

## 완료 후 이력서 문구 예시

> **RDMA-based All-Reduce Library (C, libibverbs)**
> - Implemented ring and recursive-doubling all-reduce over RDMA verbs (RoCEv2), with pipelining, credit-based flow control and AVX2 reduction
> - Built an nccl-tests-style benchmark; fitted an α-β cost model to find the algorithm crossover point and compared against Gloo and Open MPI
> - Integrated with PyTorch for data-parallel training and verified convergence against the Gloo backend
