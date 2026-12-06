# 게임 / 영상 학회 최신 기술 조사와 적용 (12-06, 래스터 길 = M1 기준)

사용자 (12-06): "게임 관련 학회 비디오 관련 학회 논문들 잘 살펴보고, 최신 기술들 적용가능한 건 적용하자".
범위: SIGGRAPH / SIGGRAPH Asia (Advances in Real-Time Rendering 강좌 포함), HPG, EGSR, I3D, Eurographics, JCGT, GDC, CVPR / ICCV / ECCV. 2023~2026 중심, 지금도 실제로 쓰이는 옛 방법은 그 원전을 적음.
브랜치 `paper-survey-1206` (작업 트리 `~/Downloads/CG/native-paper1206`). main 에 안 합침, 푸시 안 함.

## 0. 먼저 잰 것 (판단의 바탕)

| 잰 것 | 값 | 뜻 |
|---|---|---|
| M1 갈래 (302 앞 시점, 2560x1600, 렌더 0.5) | 가시성 16.6~16.9, 셰이딩 17.7, 확대 + 출력 7.7~7.9 ms | 시점에 따라 가시성 / 셰이딩 둘 다 큼 (연못 시점은 가시성 12.5 / 셰이딩 18.7) |
| M4 Pro 같은 시점 | 가시성 6.5, 셰이딩 2.6, 확대 0.9 ms | **M1 / M4 비가 가시성 2.5 배, 셰이딩 6.8 배** |
| 커널 최대 스레드 / 묶음 (`tools/psoinfo`, 셰이더만 컴파일) | rasterShade: M1 **384**, M4 1024. rasterGlass M1 576, skyIrradiance 576, gtao / apLUT 1024 | M1 (정적 레지스터 할당) 에서 셰이딩 커널이 레지스터에 묶여 점유율이 낮음. M3 이상은 Dynamic Caching 이라 안 보임 |
| rasterShade 부분 빼기 (M1, 컴파일만) | 하나씩 빼면 (재질 / 프로브 / 방향 하늘 / SSR / 해 그림자 + 둘레 해 6 점 / 임포스터 / 등 / AO) 모두 384 그대로. 빛 계산 전부 빼면 448~512, 빛 + 재질 + 하늘 다 빼면 832~1024 | 레지스터 부담이 한 곳이 아니라 빛 덩어리 전체 -> 줄이려면 패스 나누기 (아래 C1) |
| 가시성 갈래 물체별 (M4, `CAU_SKIPOBJ`) | 화단 덩이 (shrub bed) 빼면 연못 -23 %, 302 앞 -44 % / 나무 빼면 연못 -39 %, 302 앞 -13 % / 잔디 -5 % | 먼 화단 덩이 (3 만 6 천 개, 마지막 LOD 도 360 삼각형) 가 작은 삼각형 문제의 주범 |

## 1. 순위 (적용 / 나중 / 안 함)

| 순 | 기술 | 출처 (학회 / 해) | 고치는 것 | M1 비용 (HW RT 없음, 8 GB) | 품 | 판정 |
|---|---|---|---|---|---|---|
| 1 | 먼 식물 덩이를 덩어리 표현으로 (작은 삼각형 문제: 화소당 삼각형 1 개 넘지 않게) — 우리 것은 화단 덩이 팔면체 임포스터 | Nanite Foliage (Epic, UE 5.7 2025, 먼 LOD 를 복셀 벽돌로) [1], BroadLeaf (Tencent, GDC 2023, 잎을 합친 사각형 LOD 숲) [2], 팔면체 임포스터 (Brucks 2018) [3] | 속도 (가시성) + 화질 (LOD 로 키운 잎 카드가 생울타리 밖으로 삐져나오던 것) | 가시성 -36 % (302 앞), 메모리 +0.05 GB | 작음 | **적용 (커밋 c316b62)** |
| 2 | 화면 밖 반사: 화면 추적 -> 캐시 -> 하늘 순 대체 (Lumen 짜임) 중 래스터로 되는 것 = 카메라 둘레 반사 큐브 + 거리 큐브 광선 찾기 | Lumen 반사 (SIGGRAPH 2022 Advances) [4], GTA V 카메라 큐브 (Courrèges 2015 프레임 분석) [5], 거리 임포스터 (Szirmay-Kalos et al., Eurographics / CGF 2005) [6] | 화질: 유리 / 창 / 물이 뒤 건물 / 나무를 비춤 (경로 추적에선 보이는데 래스터는 밋밋한 하늘색이던 차) | 벽시계 같음 (GPU +2.7 ms 가 장 겹침에 묻힘, 유리 많은 시점) | 중 | **적용 (커밋 791d0b7)** |
| 3 | 짝 비교를 지각 오차 숫자로 | ꟻLIP (NVIDIA, HPG 2020) [7]. 다음 단계: CGVQM+D (Intel, HPG 2025, 업스케일 / 프레임 생성 / VRS 결함 점수) [8], ColorVideoVDP (SIGGRAPH 2024, 시간 결함) [9] | 판단 도구 (눈 대신 숫자로 "더 나아짐" 확인) | 0 (오프라인) | 작음 | **적용 (`tools/flip_pair.py`)**. 영상 지표 둘은 torch 가 필요해 나중 |
| 4 | 셰이딩 패스 나누기: 그림자 마스크 / 재질 -> 작은 G 버퍼 / 빛 / 하늘을 따로, 화소 묶음 분류로 필요한 변형만 | Nanite GPU-Driven Materials (Epic, GDC 2024) [10], DOOM: The Dark Ages 가변 속도 컴퓨트 (id / Xbox, GPC 2025, 글 2026-04, 콘솔 1~2 ms 절약) [11], 화면 칸 분류 (Split/Second, SIGGRAPH 2010) [12] | M1 속도: 셰이딩 17.7 ms 가 레지스터 384 스레드에 묶임 | 대역폭 +0.5 ms 어림, 점유율 2 배면 셰이딩 수 ms 절약 기대 (재야 함) | 큼 | **나중 — native-raster 세션 자리 (rasterShade 빛 / 프로브 줄). 잰 값 전달함** |
| 5 | 소프트웨어 가변 셰이딩 (VRS) 을 가시성 버퍼에 | Hable, SIGGRAPH 2024 Advances [13], Drobot (Activision 2020) [14], [11] | M1 셰이딩 | 낮은 대비 칸에서 셰이딩 1/2~1/4 | 중 | 나중: 이미 렌더 0.5 + MetalFX 라 화질 위험 큼. 4 다음에 같은 시점 짝으로 |
| 6 | 화면 공간 해 그림자 (짧은 광선) 를 잎 화소에만 — 수관 속 잎 자체 그림자 | Bend Studio (Days Gone, SIGGRAPH 2023 발표 + 코드 공개) [15] | 화질: 중간~먼 수관이 밝음 (연못 수관 선형 1.35 배) | M1 셰이딩 +0.5 ms, 점유율 그대로 | 작음 | **적용 (2.3 절)** |
| 7 | 수관 깊이로 하는 나무 가림 | Hegeman et al., I3D 2006 [16] | 수관 밝음 | 거의 0 | 작음 | 나중: 지금 프로브 (2 m) 가 이미 수관 가림을 일부 담아 겹쳐 셀 위험. 6 과 같이 선형 영역 비로 확인 필요 |
| 8 | 보이는 정도 비트마스크 (얇은 면 뒤로 빛이 지나감) | SSILVB (Therrien et al., 2023) [17] | GTAO 가 잎 / 난간 같은 얇은 것에서 과하게 가림 | GTAO 와 비슷 | 중 | 나중 (수관은 오히려 더 밝아지는 쪽이라 6 / 7 뒤) |
| 9 | 메시렛 / 클러스터 자르기, Nanite 식 클러스터 LOD, 모바일판 NanoMesh | Nanite (SIGGRAPH 2021), NanoMesh (Tencent, SIGGRAPH 2024 Advances, 모바일) [18] | 가시성 | M1 메시 셰이더는 일반 그리기보다 느리다는 보고 (Apple 포럼, 한 사람씩) [19], 하드웨어 메시 셰이딩은 M3 이상 | 큼 | 안 함 (M1). 가려짐 자르기는 native-raster 가 함 |
| 10 | 뒷면 자르기 (닫힌 불투명 형상) | 일반 기법 | 가시성 | — | 작음 | **안 함 (잼)**: M4 가시성 차이 없음 (잎이 비용), 감김이 틀린 모형 (청룡상) 이 구멍 |
| 11 | 다시 비추는 프로브 / 신경 빛 격자 / 방사 캐스케이드 | Neural Light Grid (Activision, SIGGRAPH 2024 Advances) [20], Frostbite 동적 GI (SIGGRAPH 2024 Advances) [21], Holographic Radiance Cascades (2025) [22] | 시간대에 따라 바뀌는 간접광 | 다양 | 큼 | 나중 (ARCHITECTURE.md P4 ①, native-raster 의 프로브 일과 함께) |
| 12 | 프레임 생성 / 초해상 (영상 학회 쪽: VFI, VSR, 모바일 FGSR) | MetalFX 프레임 보간 (WWDC 2025) [23], Mob-FGSR (SIGGRAPH 2024) [24], GFFE (TOG 2024) | fps | MetalFX 가 M1 에서 이미 됨 | — | 이미 씀 (MetalFX 시간 확대 + 보간). CVPR / ECCV 의 신경망 VSR / VFI 는 M1 에서 장마다 수십 ms 라 실시간 불가 |
| 13 | 신경 질감 압축 | NVIDIA, SIGGRAPH 2023 [25] | 메모리 | 텐서 코어 전제, M1 은 GPU 행렬곱으로 풀어야 해 비용 모름 | 큼 | 안 함 |

## 2. 적용한 것 (같은 시점 짝 + M1)

짝 = `tools/raster_pair.py` (왼쪽 경로 추적 256 spp, 같은 EV 13.7), 세 장 = `tools/tri_pair.py` (경로 추적 | 전 | 뒤 + 잘라 키운 줄), 숫자 = `tools/flip_pair.py` (ꟻLIP 평균, 경로 추적 기준, ppd = 화면 폭 / 가로 시야각). 경로 추적의 남은 알갱이도 오차에 들어가므로 전 / 뒤 비교만 뜻이 있음.
M1 = 사용자 M1 8 GB, `~/cau_dbg/p/CAU.app` (r 판 복제 + 이 브랜치 실행 파일 / 셰이더), `m1_run.sh` 스왑 감시, 한 번에 하나, 끝나면 끔. 한 번은 스왑 파일이 늘어나는 순간 여유가 0 으로 읽혀 감시가 껐고 (그 판은 버림), 같은 측정을 한 번 다시 했음.

### 2.1 먼 화단 덩이 임포스터 (커밋 c316b62)
- 원인: `shrub bed 0~3` 은 인스턴스 3 만 6 천 개, 반지름 1.1 m, 잎 1.7 cm. LOD 마지막 단계도 잎이 아닌 조각 360 삼각형이 남아 50 m 밖에선 화소당 2~8 삼각형. 화면 반지름 1.5 화소까지 그림
- 한 것: 나무 임포스터 (반구 팔면체 8x8, 칸 64²) 를 화단 덩이 원형 4 개에도 (`RasterPrep.impostorable`). 나무와 같은 문턱 (LOD 1 단계 이상 + 화면 반지름 32 화소 밑 = 약 24 m 밖)
- 버린 것: 낮고 넓은 덩이가 땅에 잘리지 않게 판을 카메라 쪽으로 반지름만큼 당기는 것 -> 생울타리 앞으로 밝은 덩어리 관목이 튀어나옴 (`shots/paper1206/tri_f302_np.jpg`). 안 당긴 판이 경로 추적과 가장 가까움
- 화질: `shots/paper1206/tri_f302_bed.jpg`, `tri_pond_bed.jpg`. 302 앞은 전 판에서 LOD 로 키운 잎이 생울타리 밖으로 삐져나왔는데 (경로 추적엔 없음) 뒤 판은 경로 추적과 같음. 연못은 차이 없음. ꟻLIP 302 0.1808 -> 0.1804, 연못 0.1934 -> 0.1933 (같음)
- 속도:
  | | 전 | 뒤 |
  |---|---|---|
  | M4 가시성 연못 / 302 앞 | 5.0 / 6.5 ms | 3.8 / 4.1 ms |
  | M1 갈래 302 앞 (가시성 / 셰이딩 / 확대) | 16.6~16.9 / 17.7 / 7.7~7.9 | **10.5~10.9** / 17.7 / 8.0 |
  | M1 연못 제자리 회전 (이어 그림, 벽시계) | 48.7 ms, 마지막 장 삼각형 17.4 M | 48.4 ms, 12.8 M |
  | M1 최대 메모리 | 4.08 GB | 4.13 GB |
- 연못 회전은 벽시계 차이가 잡음 안 (그 시점은 화단 덩이가 적고 셰이딩이 막음). 화단이 많은 길 / 광장에서 큼

### 2.2 반사 큐브 + 거리 큐브 광선 찾기 (커밋 791d0b7)
- 차이: 310 남쪽 유리 벽 (pano11764 자리, 방위 205) 에서 경로 추적은 카메라 뒤 건물 / 나무 / 하늘이 비치는데 래스터는 SSR 이 화면 밖을 못 봐 하늘 큐브 색만 (`shots/paper1206/pair_g310_base.jpg`)
- 한 것: 카메라 자리 큐브 128² (rgba16f + mip) 와 거리 큐브 (r16f) 를 한 장에 한 면 (HW RT 없는 칩은 두 장에 한 면) 그림. 면은 본 화면과 같은 가시성 + rasterShade (함수 상수로 유리 층 뺀 변형, SSR / GTAO 끔, 대기 원근은 froxel LUT 대신 화소마다). 매끈한 면 (거칠기 < 0.35, SSR 과 같은 문턱) 과 유리 / 물은 반사 광선을 0.35 m 부터 1.6 배씩 14 걸음 걸으며 "큐브 가운데서 그 방향 거리" 와 비교, 이번 걸음 안에서 넘으면 할선 두 번으로 맞은 점 -> 그 방향 색 (시차 맞음). 크게 넘으면 (큐브 가운데에서 보이는 앞 물체 뒤를 지남) 계속, 끝까지 못 맞히고 끝점 방향도 가려졌으면 큐브에 정보가 없으므로 옛 하늘 큐브 / SSR 그대로. SSR 이 맞힌 곳은 SSR 이 이김
- 처음 판은 못 맞힌 광선을 큐브 가운데에서 광선 방향으로 읽어 카메라 뒤 나무가 유리 전체를 덮었음 -> 위 '정보 없음' 처리로 고침
- 화질: `shots/paper1206/tri_g310_refl.jpg`. ꟻLIP 유리 영역 0.293 -> **0.262**, 화면 0.192 -> 0.183. 연못 (물 반사) 0.193 -> **0.180**, 302 앞 0.180 -> 0.180. 남은 차: 128² 라 비친 건물 가장자리가 계단짐 (256² 는 ꟻLIP 0.260 으로 거의 같고 M4 +0.25 ms 라 128²), 큐브 가운데에서 가린 곳은 비지 않음
- 속도:
  | | 끔 (`CAU_REFLN=0`) | 켬 |
  |---|---|---|
  | M4 310 유리 시점 셰이딩 | 2.33 ms | 2.84 ms (면 그리기 0.35 + 찾기 0.2) |
  | M1 310 유리 시점 이어 그림 벽시계 | 34.8 ms (GPU 가운데 39.1) | **34.2 ms** (GPU 가운데 41.8) |
  | M1 연못 회전 벽시계 (한 장에 한 면 판) | 48.7 ms | 48.8 ms |
  | M1 CPU 인코딩 가운데 (310) | 1.8 ms | 5.9 ms (면 자르기 포함, 벽시계보다 한참 작음) |
  | M1 최대 메모리 | 4.08~4.13 GB | 4.13 GB |
- 위험 추적: 처음엔 반사 텍스처를 추적 모드로 둬서 다음 장 셰이딩이 앞 장의 면 쓰기 (장 끝) 를 기다려 장 사이 겹침이 깨짐 -> M1 벽시계 32.2 -> 38.9 ms (+6.7, GPU 는 +1.3). untracked + 펜스 (한 장 안 차례만 지킴) 로 바꿔 벽시계 차가 없어짐. 앞 장과 겹쳐 읽으면 한 면이 한 장 어긋날 뿐
- 시험 깃발: `CAU_REFLN` (0 = 끔), `CAU_REFLEVERY`, `CAU_REFLTRACE=0` (면만 그림), `CAU_REFLTRACK=1` (옛 추적)
- **계단 줄이기 (12-06 밤, 사용자 "반사가 좀 아쉬운데 수식적으로 보간 못해?" / "둘 다 해")**:
  - 거리 큐브를 가장 가까운 텍셀 대신 가장자리 인식 쌍선형 (네 텍셀 gather: 차가 크면 앞 / 뒤 경계라 가까운 쪽, 아니면 쌍선형), 색 조회를 화소 / 장마다 텍셀 안에서 흔듦 (MetalFX 가 장 사이로 모음)
  - 조사 중 찾은 진짜 원인 하나 더: 할선 두 번으로는 맞은 거리가 걸음 칸 (최대 0.6 t) 안에서 덜 수렴해 유리판마다 비친 높이가 어긋났음 (시차 없는 조회로 갈라 봄) -> Illinois 할선 12 번
  - 큐브 128² -> 256²
  - 유리 영역 ꟻLIP: 옛 0.2635 -> 쌍선형 0.2622 -> + 흔들기 0.2626 -> + 할선 6 번 0.2588 -> 12 번 0.2499 -> 256² **0.2476** (화면 0.1831 -> 0.1787). 연못 0.1762 -> 0.1752, 302 앞 0.1797 -> 0.1798. 짝 `shots/paper1206/tri_g310_r3.jpg`
  - M1 (310 유리 시점, 이어 그림, 같은 때 세 판): 옛 42.6 / 새 128² 42.2 / 새 256² 42.3 ms, 메모리 4.08~4.13 GB (이번엔 M1 이 더 바빴던 때라 앞 34 ms 와 직접 비교 안 함). M4 셰이딩 +0.2 ms
  - 깃발: `CAU_REFLBILIN=0`, `CAU_REFLJIT=0`, `CAU_REFLITER=2` (옛)
- **평면 반사 (안 함, 잼)**: 남은 차는 큐브 해상도 (비친 건물이 경로 추적보다 흐림). 평면 반사는 거울 카메라로 한 화면을 더 그리는 것이라 M1 에서 1/4 해상도 (640x400) 한 판 = 가시성 5.3 + 셰이딩 5.9 = **약 11 ms**, 두 장에 한 번이어도 +5.6 ms (프레임의 13~16 %). 가벼움 조건에 안 맞아 뺌. 더 하려면 셰이딩 패스 나누기 (점유율) 뒤 다시 잼

### 2.3 잎 화면 공간 해 그림자 (Bend 2023 단순판)
- 원인: 중간~먼 수관은 그림자 지도 텍셀 (캐스케이드 1 = 5.5 cm, 2 = 21 cm) 이 잎보다 굵어 수관 속 잎이 해를 너무 받음. 선형 영역 비 (래스터 / 경로 추적, `tools/lin_regions.py`): 연못 오른쪽 수관 1.35, 302 앞 먼 수관 1.14, 가까운 수관 0.99 (가까운 것은 캐스케이드 0 이 맡아 맞음)
- 한 것: 잎 화소 (그림자 지도로 해를 받는 것만) 에서 해 쪽으로 2 m 를 8 걸음 (화소마다 시작점 흔듦), 깊이 버퍼에 앞에 있는 면이 두께 0.5 m 안이면 그림자. 4 m (걸음 2 배) 는 더 나빴음 (연못 1.26, 302 먼 수관 1.07)
- 화질 (`shots/paper1206/tri_pond_sss.jpg`, `tri_f302_sss.jpg`): 선형 비 연못 수관 1.35 -> **1.23**, 왼쪽 나무 1.05 -> 0.99, 302 먼 수관 1.14 -> **1.02**, 가까운 수관 0.99 -> 0.97, 벽 그대로. ꟻLIP 연못 0.180 -> 0.176 (수관 0.407 -> 0.387), 302 0.1799 -> 0.1797, 310 유리 0.1827 -> 0.1831
- 자글거림 (멈춘 8 장, 2560x1600): 수관 깜빡임 0.874 -> 0.887, 알갱이 29.0 -> 28.5, 화면 전체 깜빡임 0.620 -> 0.626 (같음 — 흔든 시작점을 MetalFX 가 평균)
- 속도: M4 셰이딩 3.36 -> 3.42 ms, M1 (연못, 한 판에 끔 / 켬 번갈아) 셰이딩 19.4 -> 19.9 ms (+0.5), 가시성 / 확대는 잡음 안, rasterShade M1 최대 스레드 384 그대로, 메모리 그대로. 시험 깃발 `CAU_PERF=1024` = 끔
- 남은 것: 연못 수관 1.23 (잎 투과 / 하늘빛 몫), 소나무 / 침엽수는 따로 안 봄

## 3. 잰 뒤 안 한 것

- **뒷면 자르기**: 앞면 감김 (반시계 바깥) 기준으로 맞는 방향은 `.front`. 그래도 청룡상 몸 (GLB) 이 사라짐 (감김이 섞인 모형). M4 가시성 연못 4.9 / 4.8 -> 5.0 / 5.2, 302 6.6 / 6.5 -> 6.8 / 6.7 ms (차이 없음). 가시성 비용은 양면 잎이라 이득이 없음
- **반사 찾기 걸음 줄이기** (14 x 1.6 배 -> 9 x 2 배): M4 시간 같음, ꟻLIP 0.262 -> 0.268 (나빠짐)
- **M1 셰이딩 점유율**: 부분 하나 빼기로는 안 늘어남 (0 절 표) -> 패스 나누기가 필요, native-raster 자리라 전달만 함

## 4. 다음 차례 (권장)

1. (native-raster 와 맞춰) 셰이딩 나누기 4: 해 그림자 마스크 (sh + 둘레 해 6 점 -> rg16, visHit + 삼각형 법선만) -> 재질 -> 빛. 단계마다 `tools/psoinfo` 로 M1 최대 스레드, M1 갈래 시간
2. 수관 남은 밝음 (연못 1.23): 잎 투과 / 하늘빛 몫을 경로 추적 성분 나누기 (`CAU_PERF` 65536 / 131072 / 262144) 로 다시 재고, Hegeman 2006 식 수관 깊이 가림 (7) 을 시험
3. 반사 큐브를 시간대 / 걷기에 맞춰: 카메라가 빨리 움직일 때 면 갱신 차례를 보는 방향 쪽 먼저
4. 영상 지표 (CGVQM / ColorVideoVDP) 로 움직일 때 자글거림 / 보간 결함 점수 (지금 `rt_flicker.py` 의 화소 차를 대신)

## 출처

1. Nanite Foliage, Epic Games, UE 5.7 (2025): https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-foliage
2. Y. Hu, "BroadLeaf: Real-Time Cinematic Rendering of Large-Scale Forests", GDC 2023: https://gdcvault.com/play/1028728/BroadLeaf-Real-Time-Cinematic-Rendering
3. R. Brucks, "Octahedral Impostors" (2018): https://shaderbits.com/blog/octahedral-impostors
4. D. Wright et al., "Lumen: Real-time Global Illumination in Unreal Engine 5", SIGGRAPH 2022 Advances: https://advances.realtimerendering.com/s2022/SIGGRAPH2022-Advances-Lumen-Wright%20et%20al.pdf
5. A. Courrèges, "GTA V – Graphics Study" (2015): https://www.adriancourreges.com/blog/2015/11/02/gta-v-graphics-study/
6. L. Szirmay-Kalos, B. Aszódi, I. Lazányi, M. Premecz, "Approximate Ray-Tracing on the GPU with Distance Impostors", Computer Graphics Forum 24(3), Eurographics 2005: https://diglib.eg.org/items/ca4aeaad-1547-49b5-beaa-05288ccfaddf
7. P. Andersson et al., "ꟻLIP: A Difference Evaluator for Alternating Images", HPG 2020: https://research.nvidia.com/publication/flip (코드 https://github.com/NVlabs/flip, pip flip-evaluator, BSD-3)
8. A. Jindal et al., "CGVQM+D: Computer Graphics Video Quality Metric and Dataset", HPG 2025: https://arxiv.org/abs/2506.11546
9. R. Mantiuk et al., "ColorVideoVDP", SIGGRAPH 2024 (TOG 43): https://www.cl.cam.ac.uk/~rkm38/pdfs/mantiuk2024_ColorVideoVDP.pdf
10. G. Wihlidal, "Nanite GPU-Driven Materials", GDC 2024: https://www.unrealengine.com/blog/take-a-deep-dive-into-nanite-gpu-driven-materials
11. P. Hammer, M. Fuller, "How Variable Rate Compute Shaders Improved GPU Performance in DOOM: The Dark Ages" (2026-04): https://developer.microsoft.com/games/articles/2026/04/variable-rate-compute-shaders-doom-the-dark-ages/
12. Hutchinson et al., "Screen space classification for efficient deferred shading" (SIGGRAPH 2010, Split/Second): https://history.siggraph.org/?p=140951
13. J. Hable, "Variable Rate Shading with Visibility Buffer Rendering", SIGGRAPH 2024 Advances: https://advances.realtimerendering.com/s2024/index.html
14. M. Drobot, "Software-based Variable Rate Shading in Call of Duty: Modern Warfare" (2020): https://research.activision.com/publications/2020-09/software-based-variable-rate-shading-in-call-of-duty--modern-war
15. Bend Studio, "Inside Bend: Screen Space Shadows" (SIGGRAPH 2023, 코드 공개): https://www.bendstudio.com/blog/inside-bend-screen-space-shadows/
16. K. Hegeman, S. Premože, M. Ashikhmin, G. Drettakis, "Approximate Ambient Occlusion for Trees", I3D 2006: https://hal.archives-ouvertes.fr/inria-00606775
17. O. Therrien, Y. Levesque, G. Gilet, "Screen Space Indirect Lighting with Visibility Bitmask" (2023): https://arxiv.org/abs/2301.11376
18. S. Cao, "Seamless Rendering on Mobile: The Magic of Adaptive LOD Pipeline (NanoMesh)", SIGGRAPH 2024 Advances: https://advances.realtimerendering.com/s2024/content/Cao-NanoMesh/AdavanceRealtimeRendering_NanoMesh0810.pdf
19. Apple 개발자 포럼 (M1 메시 셰이더 성능 보고, 한 사람 보고): https://developer.apple.com/forums/thread/722047
20. M. Iwanicki, "Neural Light Grid", SIGGRAPH 2024 Advances: https://advances.realtimerendering.com/s2024/content/Iwanicki/Advances_SIGGRAPH_2024_Neural_LightGrid.pdf
21. D. Apers, "Shipping Dynamic Global Illumination in Frostbite", SIGGRAPH 2024 Advances: https://advances.realtimerendering.com/s2024/content/EA-GIBS2/Apers_Advances-s2024_Shipping-Dynamic-GI.pdf
22. Freeman, Sannikov, Margel, "Holographic Radiance Cascades" (2025): https://arxiv.org/abs/2505.02041
23. Apple, WWDC 2025 211 (MetalFX 프레임 보간): https://developer.apple.com/videos/play/wwdc2025/211/
24. Yang et al., "Mob-FGSR", SIGGRAPH 2024: https://mob-fgsr.github.io
25. K. Vaidyanathan et al., "Random-Access Neural Compression of Material Textures", SIGGRAPH 2023: https://arxiv.org/abs/2305.17105

조사 범위 밖 (찾지 못함): 2023 이후 나무 수관 자체 그림자 전용 실시간 논문, 레이 트레이싱 없는 유리 / 창 반사 전용 발표, M1 메시 셰이더 측정치. 없다는 뜻이 아니라 찾지 못했다는 뜻.
