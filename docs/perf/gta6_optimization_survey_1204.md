# GTA VI (RAGE) 렌더링 / 성능 최적화 기술 조사 — 우리 경로 추적 엔진에 무엇을 가져올까

조사일 2026-12-03. 웹 조사만, 코드 변경 없음. 우리 엔진 수치는 `native/README.md` (11-18 측정 기록) 에서 인용.

## 0. 근거 등급과 먼저 알아둘 것

| 표기 | 뜻 |
|---|---|
| **[확정]** | Rockstar / Take-Two 1차 자료: 공식 발표 (Newswire, 패치 노트), 특허 원문, Rockstar 직원 강연 |
| **[분석]** | Digital Foundry (DF) 등 분석가가 화면을 보고 내린 관찰. 엔진 내부를 본 것은 아님 |
| **[역공학]** | 프레임 캡처 (RenderDoc 등) 로 이전작 (GTA V, RDR2) 을 뜯어 본 글 |
| **[추측]** | 근거가 약하거나 내 (조사자) 추정 |

**핵심 한계 (정직하게)**

1. **GTA VI 렌더러에 대한 Rockstar 의 기술 강연, 논문, 상세 기술 문서는 찾지 못했다** (2026-12 기준). Rockstar 의 마지막 공개 렌더링 강연은 SIGGRAPH 2019 RDR2 대기 / 볼류메트릭 발표다. SIGGRAPH 2025 Advances 강좌 발표자 목록에도 Rockstar 는 없다.
2. GTA VI 에 대해 Rockstar 가 공식으로 밝힌 렌더링 사실은 사실상 **"콘솔 30 fps 목표, PS5 Pro 에서 PSSR + PS5 Pro 전용 광선 추적 그림자"** (2026-11-10 Newswire), **"트레일러 2 는 PS5 실기 캡처, 게임플레이와 컷신 섞음"** 두 가지뿐이다.
3. RTGI / RT 반사 / 해상도 / 업스케일 방식 등은 모두 DF 분석이다. DF 원문 (eurogamer.net / digitalfoundry.net) 은 내 도구로 열리지 않아 **2차 보도 여러 곳이 일치하는 것만** 적었다.
4. GTA VI 출시는 2026-11-19, DF 출시 리뷰는 2026-11-18. **GTA VI 자체도 콘솔에서 60 fps 를 내지 못한다** (모든 콘솔 30 fps, 40 / 60 fps 모드 없음). 따라서 GTA VI 에서 배울 것은 "60 fps 를 낸 비법" 이 아니라 **어디에 광선 예산을 쓰고 어디서 아꼈는가** 이다.

## 1. 1차 자료 정리 (Rockstar / Take-Two)

### 1.1 공식 발표
- **2026-11-10 Rockstar Newswire (사전 다운로드 공지)**: 현 세대 콘솔 30 fps 목표. PS5 Pro 는 PSSR 로 선명도를 높이고, 광선 추적 그림자는 PS5 Pro 에서만 된다고 밝힘. **[확정]** (원문 링크 R1. 페이지 본문을 내 도구로 못 읽어 보도 R2, R3 로 문구 확인)
- **트레일러 2 (2025-05)**: Rockstar 는 PS5 실기 캡처이며 게임플레이와 컷신을 섞었다고 밝힘. **[확정]** (R4)
- **같은 RAGE 의 GTA V Enhanced (PC, 2025-03)**: RTGI, RT AO, RT 그림자, RT 반사를 따로 켜고 끔 (Ultra 까지), DLSS 3 / FSR 1·3 / DLAA. **TU 1.71 (2025-06)**: "RTGI 둘째 튐" 옵션과 "RT 반사를 내부 전체 해상도로" 옵션 추가. **[확정]** (R5, R6). 뒤집어 읽으면 **기본 RTGI 는 1 튐, 기본 RT 반사는 전체 해상도보다 낮은 해상도**라는 뜻이다 (이 해석은 [분석]).

### 1.2 특허 (Take-Two 명의. Rockstar 라는 이름으로 나온 렌더링 특허는 찾지 못함)

| 특허 | 우선일 / 등록 | 발명자 (Edinburgh = Rockstar North 쪽) | 내용 | GTA VI 사용 |
|---|---|---|---|---|
| **US11534688B2** "Method and apparatus for enhanced graphics rendering in a video game environment" | 2018-04-02 / 2022-12-27 | Hadjadj, Kerr, Reed, Robertson, Shepherd, Alecu, Stirling | 청구항 1 = **동적 지형 자국 (trail map)**: 세계 지도에서 지형 종류 (눈, 진흙, 모래…) 조회 → 카메라에서 멀 때는 자국 기록만 저장 → 가까워지면 trail map 갱신 → 지형별 셰이더 (얕은 진흙 = 시차 매핑, 깊은 눈 = 테셀레이션) | RDR2 시대 기술. RDR2 캡처에서 2048² R16 진흙 지도 + POM 이 실제로 보임 (R13) **[확정 특허 + 역공학 일치]**. GTA VI 사용은 [추측] |
| **US12263404B2** (위의 분할 출원) | 2018-04-02 / 2025-04-01 | 같음 | 청구항 = **"bounce map" 전역 조명**: 해를 위에서 내려다보는 방향으로 장면의 반사광을 RGB 텍스처로 그리고 같은 해상도 깊이 지도로 지형 높이를 앎 → 박스 블러 + mip → 화소마다 법선을 땅 쪽으로 굽혀 (bent normal) 평면과 만나는 점에서 1 탭 / 원뿔 / 4~16 코사인 표본으로 읽음. 설명부에 **ambient mask volume** (칸마다 6 방향 하늘 가시도를 구운 3D 텍스처, 2 m 간격, 가까운 곳 고해상 층 + 먼 곳 저해상 층을 스트리밍) 와 화소 단위 색조 (tint) 도 있음. 수치 성능 주장은 없음 ("광선 추적의 장점 대부분을 그 비용 없이") | RDR2 시대. GTA VI 는 RTGI 라 그대로 쓰지는 않을 가능성 큼 [추측] |
| **US11978162B2** "System and method for improved rendering of computer graphic models" | 2020-12-18 / 2024-05-07 | Brooks, Best, Pepper, Krazanowski, Snyder (어느 스튜디오인지 불명) | **연속 LOD (CLOD)**: 꼭짓점 좌표를 n 비트 정수로 양자화하고 하위 비트를 지우는 마스크로 여러 LOD 를 만들어 (겹친 삼각형 제거) 데이터를 공유, 실행 중 거리 / 화면 크기로 실수 LOD 를 구해 두 마스크 사이를 보간. 수치 벤치마크 없음 | 팬 매체가 "Nanite 비슷한 특허" 로 부른 것이 이것으로 보이나 출처가 2차뿐 **[추측]**. GTA VI 사용 미확인 |
| US10685152B2 성긴 유체 (땀, 눈물, 빗방울) 시뮬레이션 | 2006 / 2020 | Wloka | UV 공간 격자에서 픽셀 셰이더로 유체 흐름, 약 15 Hz (60 Hz 의 4 프레임마다) 로 갱신해도 충분 | Rockstar 특정 기술 아님. 다만 "느린 현상은 낮은 빈도로 갱신" 원칙의 예 |
| US11794114B2 (온라인 세션 이음), US11684855B2 (NPC / 교통 길찾기), US11620781 (애니메이션) | — | — | 렌더링 아님 | 관계 적음 |

### 1.3 Rockstar 강연
- **SIGGRAPH 2019 Advances: "Creating the Atmospheric World of Red Dead Redemption 2: A Complete and Integrated Solution"**, Fabian Bauer (Rockstar North). 구름 / 안개 / 볼류메트릭, 복셀화 + 광선 행진으로 산란 / 투과, 반사 지도, **하늘 조도 프로브 격자** 로 하늘 간접광 근사, 시스템끼리 데이터 공유, 당시 콘솔 최적화. **[확정]** (R7)
- 2020~2026 Rockstar 렌더링 강연: **찾지 못함**. (2025 Advances 의 Epic MegaLights 발표자 Tiago Costa 가 전 Rockstar North 직원이라는 것뿐)

### 1.4 채용 공고 / 유출
- Rockstar 그래픽 프로그래머 공고: "DXR 등 최신 실시간 광선 추적 API 경험" 을 우대 사항으로 (다른 게시판엔 필수로) 적음 (R8). 2026-11 시드니 공고는 Vulkan / Metal / D3D12, 다중 스레드 CPU / GPU 최적화만 언급 (R9). 기술을 드러내지 않음.
- 2024-11 LinkedIn (뒤에 지움): 주임 엔진 프로그래머 프로필에 "광선 추적 전역 조명", "물체 / 환경 절차 생성" — **[미확인 유출]** (R10). 다른 전 직원: 차량 / 소품의 절차적 깨지는 유리 (R11).

## 2. 분석가 관찰 (DF 중심) 과 이전작 역공학

### 2.1 GTA VI — DF
| 시점 | 관찰 | 등급 |
|---|---|---|
| 트레일러 1 (2023-12) | RTGI, RT 반사, 머리카락 품질 칭찬 | [분석] (R12a) |
| 트레일러 2 (2025-05) | 조명 전체가 RTGI 기반 ("RTGI 를 뺄 수 없는 구조"), 강 / 작은 물은 RT 반사, 큰 수면 / 유리 / 플라스틱은 SSR, **그림자는 RDR2 처럼 필터링한 그림자 지도**, 30 fps | [분석] (R12) |
| Extended Look (2026-08) | 불투명 + 투명면 RT 반사 (화면 밖 캐릭터도), **RT 반사는 저해상도라 움직이면 번지고 끌림**, RT 반사와 SSR 섞음, **집 거울은 planar 반사 유지**, 그림자 대부분 정제된 그림자 지도, GI 에 약간 노이즈, **내부 약 1440p, 동적 해상도 없음, 시간 업스케일러 증거 약하고 단순 공간 업스케일로 보임**, 30 fps | [분석] (R14, R15) |
| 출시 리뷰 (2026-11-18) | 4 콘솔 모두 RTGI + RT 반사, **RT 그림자는 PS5 Pro 만** (기본 PS5 의 각진 그림자 가장자리를 없앰). PS5 / Pro / Series X 내부 1440p, Pro = PSSR, PS5 / SX = 공간 업스케일, Series S = 720p → FSR 4 로 약 1080p. 모두 30 fps, 40 fps 모드가 없는 이유는 **CPU** (시뮬레이션). 행인 모두 가닥 머리카락, 교통 / 행인 / 가로등이 지평선까지. 원거리 LOD 전이는 좋으나 **식생은 가끔 pop-in**, 고속 주행 때 시간적 불안정, Pro 의 빽빽한 식생은 기본 PS5 의 부드러운 TAA 보다 노이즈가 보임 | [분석] (R16, R17, R18, R19) |
| 패치 뒤 (2026-11 말) | 사용자들이 화질 저하를 주장했으나 DF 비교로는 그림자 / RTGI / 질감 / 군중 / 성능 동일 (날씨 차이) | [분석] (R20) |

### 2.2 GTA V Enhanced (RAGE, 2025)
- DF: RTGI 가 **화소 단위**로 모든 광원에서 안정된 튐 빛을 줌 (프로브 기반 Witcher 3, 해만 되는 Dying Light 2 와 대비). **GPU 는 그리 무겁지 않으나 CPU 가 무거움** (Ryzen 5 3600 으로 1440p DLSS Quality 60 fps 유지 못 함). DF 는 GTA VI 용으로 만든 것을 거꾸로 옮긴 것으로 추정 — **[분석 / 추측]** (R21, R22). CPU 부담의 원인 (BVH 빌드 등) 은 공개되지 않음.

### 2.3 이전작 프레임 역공학 — GTA VI 에도 이어졌을 가능성이 있는 원칙
- **GTA V (Courrèges 2015, R23)** [역공학]: 컴퓨트 셰이더로 물체별 LOD 선택 / 컬링, **먼 풀 / 꽃은 아예 안 그림**, LOD 전환은 **디더 (확률적) 혼합 + 고정 비용 한 번의 화면 후처리로 매끈하게**, 4 단 CSM 을 1024x4096 한 장에, **완전히 밝은 화소는 1/8 해상도 조기 탈출 버퍼로 블러 생략**, SSAO / 빛줄기는 **반해상도**, 반사용 환경 맵은 128² 로 풍경만, 역 로그 Z.
- **RDR2 (imgeself 2020, R13)** [역공학]: 7 장 G 버퍼, 진흙 trail map (특허와 일치), **실내 구운 큐브맵은 시간대가 바뀔 때만, 한 프레임에 하나씩 다시 조명**, 정적 점광원은 구운 그림자 큐브맵 + 광원 가까이에서만 동적 그림자, 위에서 본 세계 라이트맵, 타일 디퍼드, 비동기 컴퓨트 (설정 파일 옵션), 하늘 / 구름 / 볼류메트릭이 큰 컴퓨트 몫.

**정리한 RAGE 의 성능 철학** [분석]: (1) 화면에서 덜 보이는 것은 해상도를 낮춤 (반해상도 SSAO / 볼류메트릭, 저해상도 RT 반사), (2) 변하지 않는 것은 미리 굽거나 시간 분할로 갱신, (3) LOD 는 확률적 디더로 이어 붙여 pop 을 숨김, (4) 비싼 것 하나 (GTA VI 는 RT 그림자) 를 빼서 기본 기기 예산을 맞춤, (5) 해상도 / 업스케일러는 기기 능력에 맞춤 (공간 업스케일 → PSSR / FSR 4).

## 3. (a) 기술 표

우리 엔진 수치 (README 11-18): 첫 광선 + 해 그림자 1280x720 = 약 4 ms. 간접광 대용 수관 도입 뒤 경로 추적 16.5 → 12.5 ms, **노이즈 제거 포함 26.1 → 22.3 ms → MetalFX 노이즈 제거 + 확대가 약 9.6~9.8 ms**. 나무를 빼면 둘째 광선 비용 15.4 → 9.7 ms (잎이 대부분). 캐시 갱신 2.1 ms. 유리 / 금속 정반사 연장 +0.5~1.7 ms. BLAS 압축을 켜면 M4 Pro 에서 GPU 가 두 배 느려짐 (68 → 34 fps). (지금 값과 다를 수 있음, 다시 재야 함)

| # | 기술 | GTA VI 근거 등급 + 출처 | 바탕 논문 / 자료 (저자, 연도, 발표처) | 보고된 이득 | 우리 경로 추적 엔진에 맞는 정도 + 이유 |
|---|---|---|---|---|---|
| 1 | **화소 단위 RTGI** (모든 광원, 기본 1 튐) | [분석] DF R12, R16 / RAGE 에 있음은 [확정] R5, R6. 방식 (프로브? ReSTIR? 캐시?) 비공개 | DDGI: Majercik, Guertin, Nowrouzezahrai, McGuire, JCGT 2019 (R24). ReSTIR GI: Ouyang et al., HPG / CGF 2021 (R25). GI-1.0: Boissé et al. (AMD) 2023 arXiv (R26) | DDGI: 논문 머리 그림 6 ms/프레임, GDC 2019 슬라이드 확산 GI 1.0 ms (2080 Ti, 1080p). ReSTIR GI: 같은 장면 1 spp 경로 추적 8.0 ms 대비 8.9 ms 로 MSE 15.1 배 개선 (3090, 1080p), 장면별 9.3~166 배. GI-1.0: 1080p 6900 XT 3.5~4.2 ms (직접 + 간접 포함) | **이미 GTA VI 보다 앞선 구조** (경로 추적 1 튐 + 세계 해시 캐시). DDGI 프로브로 바꿀 이유 없음 (해상도 낮고 누설). ReSTIR GI 는 노이즈를 줄여 **광선 수 / 해상도를 낮출 여지**를 주지만 구현 위험 큼 (MetalFX 노이즈 제거기와 겹침). **보류** |
| 2 | **세계 공간 빛 캐시** (SHaRC / NRC) | GTA VI 사용 여부 **비공개** [추측] | SHaRC: NVIDIA RTXGI SDK (R27). NRC: Müller, Rousselle, Novák, Keller, ACM TOG 2021 (R28) | SHaRC: 화면의 약 4 % (5x5 칸에 1 화소) 만 갱신 경로, 2^22 칸 기준 160 MiB, ms 수치는 공개 안 됨. NRC: 1080p 캐시 갱신 + 질의 약 2.6 ms | **이미 있음.** 개선 여지: 갱신 비율 / 칸 크기 (`levelBias`), 짧은 구간은 더 따라가기, 정반사는 원뿔 폭 검사 뒤 캐시 사용 (SHaRC 문서 규칙). 캐시 갱신 2.1 ms 를 시간 분할로 줄이기 (→ 추천 4) |
| 3 | **RT 반사: 저해상도 + SSR 혼합 + 거울은 planar** | [분석] DF R14 / 저해상도 기본값은 TU 1.71 옵션으로 간접 [확정] R6 | 하이브리드: Barré-Brisebois et al., "Hybrid Rendering for Real-Time Ray Tracing", Ray Tracing Gems 2019 (R29). SSR: McGuire & Mara, JCGT 2014 (R30) | 정량 공개 없음 | 우리는 래스터 G 버퍼가 없어 SSR 은 의미 적음. 대신 **유리 추가 광선 / 정반사 연장 광선을 반해상도 또는 체커보드로** 쏘고 MetalFX 가 메우게 하는 것이 같은 생각. Apple 도 "노이즈 제거 확대기로 광선 예산을 줄이라" 고 함 (R31) |
| 4 | **그림자: 기본 = 그림자 지도, RT 그림자는 Pro 만** | **[확정]** R1 (Pro 전용) + [분석] R12, R14, R16 | 적응 RT 그림자: Boksansky, Wimmer, Bittner, Ray Tracing Gems 2019 ch.13 (R32). (참고) UE5 Virtual Shadow Maps | Boksansky: 4 spp 고정 3.6 ms → 적응 0~5 spp 2.7 ms (2080 Ti) | GTA VI 가 기본 기기에서 **가장 먼저 뺀 RT 기능이 그림자**라는 점이 신호: 그림자 광선이 비싸다. 우리는 해 그림자 광선이 잎 5 백만 삼각형을 any-hit 로 통과. 그림자 지도로 바꾸면 잎 그림자 품질이 떨어지므로 **비추천**. 대신 **먼 곳 그림자 광선만 간략 나무 (M_SHADOW 마스크)** 또는 확률 LOD (→ 추천 2) |
| 5 | **해상도 / 업스케일**: 1440p 내부, PS5 = 단순 공간 업스케일, Pro = PSSR, S = FSR 4 | Pro PSSR **[확정]** R1, 해상도 / 방식 [분석] R14, R16 | TAAU: Karis, "High Quality Temporal Supersampling", SIGGRAPH 2014 Advances. MetalFX 노이즈 제거 확대기: Apple WWDC25 #211 (R31), WWDC26 #359 (R33) | GTA VI: 기본 PS5 는 비싼 시간 업스케일 대신 공간 업스케일로 비용을 아낌 [분석] | **가장 큰 기회.** 우리 프레임의 약 37 % (≈9.6 ms) 가 MetalFX 노이즈 제거 + 확대. 비용이 출력 화소 수에 비례하는지 재고, 출력 배율 (지금 1.675x → 2144x1206) 을 낮추고 남은 확대는 이미 쓰는 MetalFX 공간 확대에 맡기는 것을 같은 시점 짝으로 판단 (→ 추천 1) |
| 6 | **30 fps 고정, CPU 한계, 프레임 생성 안 씀** | 30 fps **[확정]** R1, CPU 이유 [분석] R16, R18 | MetalFX 프레임 보간: Apple WWDC25 #211 (R31) | Apple: 보간 전 최소 30 fps 권장, 지연 수치는 미공개 | GTA VI 는 프레임 생성을 쓰지 않음 [분석: 언급 없음]. 우리에겐 **선택지** (38~45 fps → 표시 76~90 fps) 이나 지연 / 가려짐 영역 결함 / UI 합성 문제. 화질은 그대로라 마지막 수단 (→ 추천 5) |
| 7 | **확률적 (디더) LOD 전환, 컴퓨트 LOD 선택, 먼 풀 안 그림** | GTA V [역공학] R23. GTA VI 는 "원거리 LOD 전이 좋음, 식생 pop-in 가끔" [분석] R17. CLOD 특허 [확정 특허, 사용 미확인] | Lloyd & Klehm, "Implementing Stochastic Levels of Detail with Microsoft DirectX Raytracing", NVIDIA 2020 (R34). 특허 US11978162B2 (R35). Nanite: Karis, Stubbe, Wihlidal, SIGGRAPH 2021 Advances | Lloyd: 인스턴스 마스크 8 비트로 8 단계 전환, TLAS 인스턴스 2 배 (빌드 약간 증가), 워프 분기 증가 가능. ms 수치 없음 | **잘 맞음.** Metal 도 인스턴스 마스크가 있고 우리는 이미 M_VIEW / M_INDIRECT / M_SHADOW 를 씀. 먼 나무 (TLAS 15 만 인스턴스 중 6,500 그루) 를 낮은 LOD 잎 원형 / 간략 수관으로 바꾸고 경계는 광선마다 무작위 마스크로 섞어 pop 을 숨김 (GTA V 디더 전환의 광선 추적판) (→ 추천 2) |
| 8 | **식생 대량 배치 / 절차 생성** | 절차 생성 [유출] R10, 식생 pop-in [분석] R17 | 옥타헤드럴 임포스터: Brucks 2018 (R36). RTX Mega Geometry / 클러스터 가속 구조 (NVIDIA 2025), Opacity Micromaps (NVIDIA Ada 2022) | — | 임포스터는 광선 추적에서 교차 함수 (절차 상자 + 깊이 지도 행진) 가 필요해 비쌈 → 원거리 1 차 광선에만 검토. Mega Geometry / OMM 은 **Metal 에 없음 → 해당 없음**. 잎이 우리 비용의 주범이므로 7 번 방식이 현실적 |
| 9 | **Ambient mask volume** (6 방향 하늘 가시도를 구운 3D 텍스처, 층별 스트리밍) | **[확정 특허 설명부]** R37 (RDR2 시대). GTA VI 사용 [추측] | 같은 특허 | 수치 없음 (2 m 간격, 고해상 층만 투영하면 메모리 약 1/3) | 정적 캠퍼스라 하늘 가림을 구워 둘째 광선 일부를 대체할 수는 있으나 **"굽기는 마지막 단계" 규칙**과 경로 추적 정확도 때문에 **낮음** |
| 10 | **Bounce map GI** (해 방향 위에서 본 반사광 지도 + bent normal 표본) | **[확정 특허 청구항]** R37 | 같은 특허 | 수치 없음 ("1 탭은 GPU 자원 적게, 4~16 탭은 더 정확") | 세계 해시 캐시가 더 일반적인 해법. **낮음** |
| 11 | **시간 분할 / 조건부 갱신** (실내 큐브맵은 시간대 바뀔 때 한 프레임에 하나, 정적 광원 그림자는 구움, 유체는 15 Hz) | RDR2 [역공학] R13, 유체 특허 [확정] R38 | — | 수치 없음 | **잘 맞음.** 캐시 갱신 (2.1 ms), 밤 정적 조명 가시성, 대기 LUT 를 매 프레임 다 하지 않고 나눠 하기 (→ 추천 4) |
| 12 | **대기 / 볼류메트릭 + 하늘 조도 프로브 격자** | RDR2 **[확정 강연]** R7 | Bauer 2019. Hillaire, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique", EGSR 2020 | — | 이미 Hillaire LUT 사용. 해당 적음 |
| 13 | **비동기 컴퓨트** | RDR2 [역공학] R13 | — | — | Metal 은 여러 명령 큐 / 동시 컴퓨트로 캐시 resolve, LUT 를 추적과 겹칠 수 있음. Apple GPU 에서 이득은 측정 전엔 모름. **중간 이하** |
| 14 | **하이브리드 (래스터 G 버퍼 + RT)** | RAGE 는 디퍼드 래스터 엔진 [역공학] R13, R23. GTA VI 하이브리드 [분석 / 추측] | Barré-Brisebois et al. 2019 (R29). Visibility buffer: Burns & Hunt, JCGT 2013 | — | 우리 첫 광선 + 해 그림자가 4 ms 뿐이라 래스터로 바꿔도 줄일 몫이 작음. **낮음** |
| 15 | **재질 정렬 / wavefront 경로 추적** | GTA VI 와 무관 | Laine, Karras, Aila, "Megakernels Considered Harmful", HPG 2013 (R39) | 복잡한 재질이 많은 장면에서 메가커널보다 유리 (구체 수치는 논문 표 참조, 여기선 미확인) | 절차 재질을 한 커널에서 평가 → 레지스터 압박 가능. Metal 에 SER 없음. 프로파일러로 점유율이 낮을 때만 검토. **중간 이하, 위험 큼** |
| 16 | **가속 구조 빌드 품질** (GTA VI 와 무관, Apple 권고) | — | Apple WWDC25 #211: Metal 4 에 "빠른 교차 우선" / "메모리 최소" 빌드 플래그, 가속 구조마다 따로 지정 (R31) | ms 수치 없음 | **잘 맞음, 위험 낮음.** 우리 BLAS 압축이 GPU 를 2 배 느리게 했다는 기록은 교차 성능이 가속 구조 배치에 민감하다는 뜻. 정적 BLAS 에 빠른 교차 플래그를 켜 보는 것은 값싼 실험 (→ 추천 3) |
| 17 | 가닥 머리카락, 군중, 깨지는 유리, 물 시뮬레이션, 온라인 이음 | [분석] / [유출] | — | — | 우리 범위 밖 |

## 4. (b) 우리 엔진에 추천 5 가지 (이득 / 위험 순)

모두 "화질은 그대로 두고 프레임 시간을 줄이는" 쪽이며, 각 단계는 같은 시점 사진 | 렌더 짝과 `cau bench` 로 판단한다. 이득 추정은 [추측] 이고 재기 전엔 확정 아님.

1. **MetalFX 노이즈 제거 + 확대 비용 줄이기 (지금 ≈9.6 ms, 프레임의 약 37 %)**
   - 먼저 출력 크기별 (예: 2144x1206 / 1920x1080 / 1600x900) MetalFX 시간만 따로 재서 비용이 출력 화소에 비례하는지 확인.
   - 비례하면 노이즈 제거 출력을 조금 낮추고 레티나까지는 지금처럼 MetalFX 공간 확대로. 2144x1206 → 1920x1080 은 화소 −20 % → 약 −2 ms [추측].
   - 근거: GTA VI 도 기본 PS5 에서는 비싼 시간 재구성 대신 공간 업스케일을 씀 [분석]. 위험: 잎 가장자리 선명도 / 깜빡임 → 같은 시점 + `rt_flicker.py` 로 판단.
2. **거리 기반 확률 LOD 를 광선 종류별로 (인스턴스 마스크)**
   - 이미 있는 M_VIEW / M_INDIRECT / M_SHADOW 구조를 넓힘. 먼 나무 (예: 60~100 m 밖, 경계는 시점에서 재서 정함) 는 **해 그림자 광선**과 **유리 / 정반사 광선**에 간략 수관 또는 잎이 적은 LOD 원형을 보이고, **1 차 광선**은 더 먼 곳에서만 낮은 LOD.
   - 전환 띠에서는 광선마다 무작위로 둘 중 하나를 고름 (Lloyd & Klehm 2020 의 마스크 방식 = GTA V 디더 LOD 의 광선 추적판) → pop 대신 노이즈 → MetalFX 가 흡수.
   - 근거: 우리 비용의 주범이 잎 (나무 빼면 15.4 → 9.7 ms). GTA VI 도 식생 pop-in 이 남은 곳 [분석] 이라 경계를 잘 숨기는 게 품질 핵심. 위험: 먼 나무 그림자 모양 차이 → 드론 / pano 시점 짝 비교.
3. **Metal 4 가속 구조 빌드 플래그 ("빠른 교차 우선") 와 BLAS 배치 점검**
   - 정적인 나무 / 건물 BLAS 에 빠른 교차 플래그로 다시 빌드하고 같은 시점 GPU 시간 비교. 메모리가 늘 수 있어 8 GB Mac 에선 따로 판단.
   - 근거: Apple 권고 (R31), 우리 BLAS 압축 2 배 저하 기록. 화질 영향 0, 코드 변경 작음 → 위험 가장 낮음. 이득은 재 봐야 앎.
4. **비싼 2 차 광선과 갱신의 해상도 / 빈도 낮추기 (시간 분할)**
   - 유리 추가 nearest-hit 광선, 정반사 연장 (+0.5~1.7 ms) 을 체커보드 (프레임마다 반 화소씩) 로. 빈 화소는 MetalFX 와 이전 프레임으로.
   - 캐시 갱신 (2.1 ms) 의 갱신 화소 비율을 낮추거나 프레임을 번갈아. SHaRC 기본은 약 4 % 화소.
   - 근거: GTA VI RT 반사가 저해상도 [분석], GTA V 의 "전체 해상도 반사" 가 따로 고르는 옵션 [확정], RDR2 는 한 프레임에 큐브맵 하나, Apple 도 광선 예산을 줄이라고 권고. 위험: 반사 끌림 / 노이즈 → 커튼월 시점 (pano11764) 짝 비교.
5. **MetalFX 프레임 보간 (마지막 선택지, 사용자 결정 필요)**
   - 1~4 로 렌더 40~50 fps 대가 되면 보간으로 표시 80~100 fps. 프레임 하나하나의 화질은 그대로지만 입력 지연, 가려졌다 드러나는 곳 결함, HUD 합성 문제가 있음. Apple 권장은 보간 전 30 fps 이상.
   - GTA VI 는 쓰지 않았다 [분석: 언급 없음]. "상업 게임 부드러움" 이 지연보다 중요하다고 사용자가 정할 때만.

**가져오지 말 것**: 그림자를 그림자 지도로 (잎 그림자 품질 하락), DDGI 프로브 (우리 캐시보다 거침), 래스터 1 차 가시성 (줄일 몫 4 ms 이하), Nanite / Mega Geometry / OMM (Metal 미지원), ambient mask volume / bounce map 굽기 (굽기는 마지막 규칙 + 해시 캐시가 상위 호환).

## 5. (c) 참고 자료

**Rockstar / Take-Two 1차**
- R1. Rockstar Newswire, "Pre-Load Grand Theft Auto VI Now" (2026-11-10): https://www.rockstargames.com/newswire/article/89834o94713o21/pre-load-grand-theft-auto-vi-now
- R5. Rockstar, GTAV Title Update 1.70 Notes (Enhanced PC 기능): https://support.rockstargames.com/articles/2Bg4OssFDYK9cgg0CBChnU/gtav-title-update-1-70-notes-ps5-ps4-xbox-series-x-s-xbox-one-pc
- R7. SIGGRAPH 2019 Advances 강좌 (Bauer, RDR2 대기): https://advances.realtimerendering.com/s2019/index.htm
- R35. US11978162B2 (CLOD): https://patents.google.com/patent/US11978162B2/en
- R37. US12263404B2 (bounce map GI, ambient mask volume): https://patents.google.com/patent/US12263404 / US11534688B2 (trail map): https://patents.google.com/patent/US11534688B2/en / USPTO Gazette: https://patentsgazette.uspto.gov/week13/OG/html/1533-1/US12263404-20250401.html
- R38. US10685152B2 (성긴 유체): https://patents.google.com/patent/US10685152B2/en
- R8. Rockstar 그래픽 프로그래머 공고 (RT API 우대): https://job-boards.greenhouse.io/rockstargames/jobs/6250337003
- R9. Rockstar Senior Graphics Programmer, Sydney (2026-11): https://job-boards.greenhouse.io/rockstargames/jobs/7617658003

**분석 / 보도 (DF 원문은 열지 못해 2차 보도)**
- R2. GTA Intel, PS5 Pro PSSR + RT 그림자: https://gtaintel.com/news/gta-6-ps5-pro-pssr-ray-traced-shadows
- R3. TweakTown, Rockstar 30 fps + PSSR + RT 그림자: https://www.tweaktown.com/news/114598/rockstar-confirms-gta-6-targets-30-fps-on-ps5-pro-with-pssr-and-ray-traced-shadows/index.html
- R4. heise, 트레일러 2 는 게임플레이 + 컷신: https://heise.de/-10375856
- R6. TweakTown, GTA V TU 1.71 RT 옵션: https://www.tweaktown.com/news/105876/rockstars-latest-gta-5-update-upgrades-the-games-ray-tracing-effects-on-pc/index.html / RockstarINTEL: https://rockstarintel.com/extra-ray-tracing-settings-added-to-gta-v-in-new-update/
- R10. HotHardware, LinkedIn 유출: https://hothardware.com/news/gta-6-graphics-details-linkedin / GamesRadar: https://www.gamesradar.com/games/grand-theft-auto/gta-6-dev-teases-integration-of-cutting-edge-technologies-and-procedural-generation-for-objects-and-environments-in-rockstars-upcoming-open-world
- R11. GamingBolt, 깨지는 유리: https://gamingbolt.com/grand-theft-auto-6-apparently-has-next-gen-procedural-breakable-glass-per-former-programmer
- R12a. Pure Xbox, DF 트레일러 1: https://purexbox.com/news/2023/12/digital-foundry-breaks-down-grand-theft-auto-6-trailer-1
- R12. DF 트레일러 2 요약 (libertycity / KitGuru / PureXbox): https://libertycity.net/news/gta-6/8997-digital-foundry-analyzes-gta-6s-second.html , https://www.kitguru.net/gaming/matthew-wilson/gta-6-includes-advanced-ray-tracing-even-on-base-consoles/ , https://www.purexbox.com/news/2025/05/gta-6-tech-is-seriously-impressive-but-its-looking-like-a-30fps-game-on-console
- R14. Sixthstar, DF Extended Look + 출시 리뷰 정리: https://sixthstar.net/guides/gta-6-graphics/
- R15. vgtimes, DF Extended Look: https://vgtimes.com/gaming-news/166313-digital-foundry-says-gta-6-looks-far-beyond-gta-5-but-ps5-has-trade-offs.html / ConsolePulse: https://consolepulse.com/multiplatform/gta/news/gta-6-ps5-graphics-digital-foundry-analysis
- R16. GTA BOOM, DF 콘솔 비교 (2026-11-19): https://www.gtaboom.com/digital-foundry-finds-that-gta-6-indeed-runs-best-on-ps5-pro-b72f
- R17. NeoGAF, DF 4 콘솔 비교 스레드 (식생 pop-in, 노이즈): https://www.neogaf.com/threads/digital-foundry-grand-theft-auto-6-the-big-console-comparison-ps5-ps5-pro-xbox-series-x-s.1703635/page-3
- R18. TweakTown, DF: 40 fps 모드가 어려운 이유 CPU: https://www.tweaktown.com/news/114744/digital-foundry-says-gta-vis-cpu-demands-make-a-40-fps-mode-on-ps5-pro-too-difficult/index.html
- R19. Consolyte, PS5 vs Pro: https://consolyte.gg/articles/gta-6-graphics-comparison-ps5-vs-ps5-pro
- R20. GTA BOOM, 패치 비교: https://www.gtaboom.com/digital-foundry-says-the-gta-6-patch-downgrade-was-just-the-weather-7ddb
- R21. Wccftech, DF GTA V Enhanced RTGI (2025-03-15): https://wccftech.com/grand-theft-auto-v-enhanced-edition-preview-grand-theft-auto-vi/
- R22. GameGPU, 같은 내용: https://en.gamegpu.com/news/igry/grand-theft-auto-v-enhanced-edition-namekaet-na-tekhnologii-v-gta-vi-polnotsennyj-rtgi
- 특허 모음 보도 (GTA VI 연결은 미확인): https://en.gamegpu.com/news/igry/gta-6-mozhet-poluchit-realistichnuyu-animatsiyu-ii-povedenie-npc-i-mgnovennye-zagruzki-najdeno-bolee-7-patentov-ot-take-two , https://mein-mmo.de/en/the-characters-in-gta-6-will-really-sweat-11-patents-with-which-rockstar-wants-to-stay-ahead-of-the-competition,1334011/2/ , https://press-start.com.au/news/2023/10/30/gta-6-looks-to-be-getting-super-realistic-animation-tech-in-a-newly-discovered-rockstar-patent/

**역공학**
- R23. Adrian Courrèges, "GTA V – Graphics Study" (2015): https://www.adriancourreges.com/blog/2015/11/02/gta-v-graphics-study/
- R13. imgeself, "Graphics Study: Red Dead Redemption 2" (2020): https://imgeself.github.io/posts/2020-06-19-graphics-study-rdr2

**논문 / 업계 자료**
- R24. Majercik et al., "Dynamic Diffuse Global Illumination with Ray-Traced Irradiance Fields", JCGT 2019: https://research.nvidia.com/publication/2019-05_dynamic-diffuse-global-illumination-ray-traced-irradiance-fields / GDC 2019 슬라이드: https://developer.download.nvidia.com/video/gputechconf/gtc/2019/presentation/s9900-irradiance-fields-rtx-diffuse-global-illumination-for-local-and-cloud-graphics.pdf
- R25. Ouyang et al., "ReSTIR GI: Path Resampling for Real-Time Path Tracing", HPG 2021 / CGF 40(8): https://research.nvidia.com/publication/2021-06_restir-gi-path-resampling-real-time-path-tracing , https://diglib.eg.org/handle/10.1111/cgf14378
- R26. Boissé et al., "GI-1.0: A Fast Scalable Two-Level Radiance Caching Scheme for Real-Time Global Illumination", AMD 2023: https://ar5iv.labs.arxiv.org/html/2310.19855 , https://gpuopen.com/download/GPUOpen2022_GI1_0.pdf
- R27. NVIDIA SHaRC: https://github.com/NVIDIA-RTX/SHARC , 통합 안내: https://github.com/NVIDIA-RTX/SHARC/blob/main/docs/Integration.md
- R28. Müller, Rousselle, Novák, Keller, "Real-time Neural Radiance Caching for Path Tracing", ACM TOG 2021: https://research.nvidia.com/publication/2021-06_real-time-neural-radiance-caching-path-tracing
- R29. Barré-Brisebois et al., "Hybrid Rendering for Real-Time Ray Tracing", Ray Tracing Gems 2019 (ch.25) — 책: https://www.realtimerendering.com/raytracinggems/
- R30. McGuire & Mara, "Efficient GPU Screen-Space Ray Tracing", JCGT 2014: https://jcgt.org/published/0003/04/04/
- R31. Apple WWDC25 #211 "Go further with Metal 4 games" (프레임 보간, 노이즈 제거 확대기, 교차 함수 버퍼, 가속 구조 플래그): https://developer.apple.com/videos/play/wwdc2025/211/
- R33. Apple WWDC26 #359 "Build real-time neural rendering pipelines with Metal" (MetalFX Denoising 모범 사례): https://developer.apple.com/videos/play/wwdc2026/359/
- R32. Boksansky, Wimmer, Bittner, "Ray Traced Shadows: Maintaining Real-Time Frame Rates", Ray Tracing Gems 2019 ch.13: https://boksajak.github.io/files/RTG1_RayTracedShadows.pdf
- R34. Lloyd & Klehm, "Implementing Stochastic Levels of Detail with Microsoft DirectX Raytracing", NVIDIA 2020: https://developer.nvidia.com/blog/implementing-stochastic-lod-with-microsoft-dxr
- R36. Ryan Brucks, "Octahedral Impostors" (2018): https://shaderbits.com/blog/octahedral-impostors
- R39. Laine, Karras, Aila, "Megakernels Considered Harmful: Wavefront Path Tracing on GPUs", HPG 2013: https://research.nvidia.com/publication/2013-07_megakernels-considered-harmful-wavefront-path-tracing-gpus
- Epic, Lumen 성능 안내 (콘솔 30 / 60 fps = 1080p 에서 GI + 반사 8 / 4 ms): https://dev.epicgames.com/documentation/en-us/unreal-engine/lumen-performance-guide-for-unreal-engine
- Epic, 하드웨어 광선 추적 성능 안내 (TLAS, 거리 / 입체각 컬링): https://dev.epicgames.com/documentation/en-us/unreal-engine/ray-tracing-performance-guide-in-unreal-engine
- Epic, Fortnite Lumen (60 fps 위해 소프트웨어 RT, GI 강한 다운샘플): https://www.unrealengine.com/en-US/tech-blog/lumen-brings-real-time-global-illumination-to-fortnite-battle-royale-chapter-4
- SIGGRAPH 2025 Advances 강좌 (AC Shadows RT, idTech8 GI, MegaLights; Rockstar 없음): https://advances.realtimerendering.com/s2025/index.html , AC Shadows 슬라이드: https://www.realtimerendering.com/advances/s2025/content/Advances%202025%20-%20Raytracing%20the%20world%20of%20Assassin's%20Creed%20Shadows.pdf
- Karis, Stubbe, Wihlidal, "A Deep Dive into Nanite Virtualized Geometry", SIGGRAPH 2021 Advances: https://advances.realtimerendering.com/s2021/index.html

## 6. 검증하지 못한 것
- DF 원문 영상 / 기사 직접 확인 (도구 접근 차단). 수치 (1440p, 23~24 fps 저점 등) 는 2차 보도끼리 일치하는 것만 적었고 저점 수치는 매체마다 조금 다름.
- "Nanite 비슷한 Rockstar 특허" 가 정확히 어느 특허인지 (US11978162B2 로 추정, [추측]).
- Laine 2013 의 구체 가속 배수, AC Shadows 슬라이드의 콘솔 ms (PDF 10 MB 초과로 못 읽음).
- GTA VI RTGI 의 실제 방식 (프로브 / 화소 / 캐시 / ReSTIR) — 공개 자료 없음.
