# CAU 네이티브 게임 구조 설계 (12-06, 초안: 사용자 확인 전)

사용자 (12-06): "처음 구조부터 게임이라 생각하고 탄탄하게 만들어야 해. 진짜 리얼리티, 나중에 실내와 물체 상호작용도 추가해야 하니깐 고려해", "정말 gta6 같은 현실성".
조사 근거: GTA VI 기술 분석 (Digital Foundry 2 차 기사), UE5 World Partition, RAGE MLO 실내, Bethesda 셀 / 세이브, Insomniac 스트리밍, Jolt (Guerrilla), Hillaire 하늘, Nubis 구름, GTAO, 프로브 GI (Far Cry 3 / The Division). 출처 주소는 맨 끝.

## 1. 지금 구조와 한계

| 부분 | 지금 | 실내 / 상호작용 / 현실감에 막히는 점 |
|---|---|---|
| 세계 | 켤 때마다 규칙 생성기 30 여 개 (`Campus`, `Trees`, `CampusGround` ...) 가 한 `MeshBuilder` 에 다 지음 -> 한 덩어리 GPU 버퍼 | 켜는 데 수 초~수십 초, 8 GB M1 에서 최대 4.1 GB. 일부만 싣거나 내릴 수 없음 (실내를 더하면 그대로 늘어남) |
| 물체 | 이름 붙은 `ObjRec` (형상 + 변환 목록). 개별 물체에 정체 (ID) 가 없음 | 문 / 의자 / 집는 물건을 가리킬 방법, 상태를 남길 방법이 없음 |
| 움직임 | 정적 세계 전제 (TLAS / 그림자 / 프로브 모두 한 번 구움) | 열리는 문, 옮기는 물건이 그림자 / 빛 / 충돌에 안 들어감 |
| 충돌 | GPU 광선 질의 몇 개로 땅 높이 / 벽 (`Game.update`) | 물리 (무게, 밀기, 문 경첩), 캐릭터 계단 / 경사 처리 없음 |
| 렌더러 | 경로 추적 (M3+) / 래스터 (M1~) 둘이 같은 재질 함수 공유 (좋음) | 장면 자료가 "한 번 지은 세계" 에 묶임 |
| 빛 | 구운 하늘 가림 프로브 (시간대 무관, 가림만) + 그림자 지도 + GTAO + SSR | 실내 (방마다 빛 / 포털) 와 시간대에 따라 바뀌는 간접광을 못 담음 |
| 게임 틀 | `GameView.tick` 한 함수에 입력 / 이동 / 렌더 / 자동 해상도 | 시스템 (물리, 상호작용, AI, 저장) 을 붙일 자리가 없음 |
| 배포 | 서명 + 공증 dmg, 12-06 자동 업데이트 | 자료가 커지면 판마다 230 MB 를 통째로 받음 (나중에 팩 단위 갱신) |

좋은 점 (지킬 것): 사진 / 실측 기반 규칙 생성기, 경로 추적 = 기준 화질 (래스터는 같은 시점 짝으로 맞춤), 같은 재질 함수 두 렌더러 공유, M1 실측 습관.

## 2. 목표 구조 (권장)

```
 오프라인 (cau cook)                         실행 (게임)
 ┌────────────────────┐                    ┌───────────────────────────────────────────┐
 │ 규칙 생성기 (지금 것 │  셀 팩 + 매니페스트 │ World Streamer: 카메라 둘레 셀 / 실내를 싣고 내림 │
 │ 그대로) -> 셀로 자름 │ ─────────────────▶ │  (MTLIOCommandQueue 비동기, 우선순위)           │
 │ LOD / HLOD / 충돌형상│                    │ GPU Scene: 메시 풀 + 인스턴스 버퍼 + 재질 표     │
 │ 프로브 / 안정 ID     │                    │  ├ 래스터 (가시성 버퍼)  ├ 경로 추적 (BLAS/TLAS) │
 └────────────────────┘                    │ Entities (가벼운 ECS): 상호작용 물체 / NPC / 차  │
                                           │ Physics (Jolt): 셀과 같이 몸체 넣고 뺌           │
                                           │ Interaction: 시선 광선 -> Interactable -> 동작  │
                                           │ Save: 안정 ID 별 바뀐 것만 (+ 판 번호)           │
                                           │ Game loop: 고정 틱 시뮬 + 가변 렌더              │
                                           └───────────────────────────────────────────┘
```

1. **오프라인 쿠커 + 셀 팩** — 지금 생성기를 `cau cook` 으로 옮겨 셀 (실외 64~128 m 격자, 크기는 실측으로) 마다 바이너리 팩: 메시 (LOD 단계 포함), 인스턴스, 재질, Jolt 충돌형상 (직렬화), 프로브. 게임은 매니페스트 + 가까운 셀만 올림. 캠퍼스는 작아 낮은 LOD (HLOD) 는 늘 두고 고해상도 / 소품 / 실내만 스트리밍. 효과: 켜는 시간 수 초, 메모리 상한, 실내를 더해도 상주 메모리는 그대로.
2. **안정 ID** — 놓인 모든 것에 생성 규칙에서 결정되는 ID (예: `건물 310 / 문 3`, 해시). 상호작용 / 저장 / 디버그 / 사진 대조의 기준.
3. **정적 + 동적 섞기** — 건물 / 땅 / 대부분 소품 = 굳힌 팩 자료 (엔티티 아님, 수십만 개). 상호작용 물체 (문, 의자, 자판기, 집는 물건), 사람, 차만 가벼운 ECS 엔티티 (Swift sparse-set, 상태 = 컴포넌트, 동작 = 시스템). 
4. **GPU Scene 하나를 두 렌더러가 공유** — 인스턴스 버퍼는 매 프레임 바뀔 수 있음 (문이 열림 -> 변환 갱신 -> 래스터는 그대로 그림, 경로 추적은 TLAS 갱신). 셀이 들어오고 나가면 메시 / BLAS 도 넣고 뺌.
5. **실내 = RAGE MLO 방식** — 건물마다 실내 자산: 방, 포털 (문 / 창 네 꼭짓점), 방마다 빛 / 프로브 부피, 가구 배치 묶음. 입구 둘레에서 미리 실어 로딩 화면 없이 들어감. 포털로 안팎 서로 가리기, 문 열림 = 포털 열림 (가리기 / 빛 섞기에 연결).
6. **물리 = Jolt (MIT)** — C++ 를 Swift C++ interop 으로. 셀을 실을 때 몸체 묶음을 뒤 스레드에서 준비해 한 번에 넣음 (Guerrilla 가 스트리밍 때문에 바꾼 이유). 캐릭터 컨트롤러 (계단 / 경사), 문 = 키네마틱 경첩.
7. **상호작용** — 화면 가운데 광선 -> "interactable" 층 -> `Interactable` 컴포넌트 (안내 글, 동작). 문 / 불 스위치 / 자판기 / 집기부터.
8. **저장** — 굳힌 세계 대비 바뀐 것만 (Bethesda change form 식): 안정 ID -> 상태, 플레이어 자리, 세이브 판 번호 (자동 업데이트로 세계 판이 바뀌어도 이어지게).
9. **게임 루프** — 고정 틱 (예: 60 Hz) 시뮬 (물리 / 상호작용 / AI) + 가변 렌더 + 보간. 지금 `GameView.tick` 을 시스템들로 나눔.

## 3. 현실감 길 (GTA VI 수준을 목표로, 렌더러별)

GTA VI 가 사실적으로 보이는 순서 (조사, 판단 포함): ① 간접광 / 가림 (처마 밑, 나무 밑, 실내가 맞게 어두움) ② 노출 / 톤 / 블룸 / 렌즈 / 피사계 심도가 한 벌인 "카메라" ③ 소품 / 사람 / 차의 밀도 + LOD 끊김 없음 ④ 하늘 / 대기 / 구름 ⑤ 재질 반응 (젖음, 반사) ⑥ 머리카락. GTA VI 도 GI 는 레이 트레이싱, 직접 그림자는 (기본 PS5) 그림자 지도, 30 fps 의 원인은 CPU (시뮬 / AI / 교통).

| 항목 | M1~ (래스터) | M3+ (경로 추적 / 하이브리드) |
|---|---|---|
| ① 간접광 | 시간대에 다시 비추는 프로브 (radiance transfer, Far Cry 3 / The Division 식) 로 지금 가림 프로브를 바꿈 + 실내 방 프로브 + GTAO | 하드웨어 RT GI (지금 경로 추적) |
| ② 카메라 | 노출 적응 (빠른 밝음 / 느린 어둠), 블룸, 렌즈 (왜곡 / 색수차 약하게), 피사계 심도, 모션 블러, 색 보정 — 사진과 같은 시점으로 맞춤 | 같음 |
| ③ 밀도 / 생활 | 소품 / 데칼 / 때 (깨끗함 기본), 풀 / 덤불 밀도, 사람 / 차는 엔티티 + LOD (CPU 예산 실측) | 같음 |
| ④ 하늘 | 지금 물리 하늘 + 볼류메트릭 구름 (Nubis, PS4 약 2 ms) | 같음 |
| ⑤ 재질 | 비 / 젖음 (Lagarde), 물 (했음) | RT 반사 |
| ⑥ 사람 | 나중 (사람 추가 때) | |

## 3.5 세계 나무 (12-06 들어감)

`app/src/WorldGraph.swift`: 뿌리 -> 단계 (ground, map, surface, structure, network, place, vegetation, landmark, props, light) -> 마디. 마디 = id 경로 + 입력 자료 + 앞선 마디 + 끄는 인자. 공유 상태는 단계 끝에 한 번 내보냄 (ground/publish). 물체는 만든 마디를, 자리는 장소 하나 (건물 -> 땅 구역 -> 캠퍼스 -> 밖) 를 가짐. 짓는 차례가 바뀌어도 세계 / 화면이 같음 (지문 / 화소 확인). 셀 팩 / 실내 (P3) 는 이 나무의 마디로 붙음

## 4. 단계 (권장 순서)

- **P0 (했음)**: 자동 업데이트, 래스터 속도 / 화질 맞추기.
- **P1 토대**: 쿠커 + 셀 팩 + 안정 ID + GPU Scene (동적 인스턴스) + 스트리머 + 게임 루프 나누기. 다 하면 지금 화면 그대로, 켜는 시간 / 메모리만 좋아짐 (같은 시점 짝으로 확인).
- **P2 시뮬**: Jolt + 캐릭터 컨트롤러 (지금 GPU 광선 충돌 교체) + 엔티티 + 상호작용 (문부터) + 저장.
- **P3 실내**: 실내 자산 형식 (방 / 포털 / 방 빛) + 포털 가리기 + 첫 시범 건물 (사진 / VR 근거가 있는 곳).
- **P4 현실감** (P1 뒤부터 나란히): ② 카메라 -> ① 다시 비추는 프로브 -> ④ 구름 -> ③ 밀도 -> ⑤ 비.
- 매 단계: M1 실측 (fps / 메모리), 경로 추적 | 래스터 같은 시점 짝, 문서 / 커밋.

## 5. 정할 것 (사용자)

1. 순서: 토대 (P1~P2) 먼저, 현실감은 그 위에 (권장) / 현실감 먼저
2. 물리: Jolt (MIT, 권장) / 직접 / 다른 것
3. 실내: 로딩 없는 연속 (MLO 식, 권장) / 문에서 로딩 화면 (Bethesda 식, 쉬움)
4. 첫 시범 실내 건물

## 출처

- GTA VI DF 분석 (2 차): https://vgtimes.com/gaming-news/175004-ray-tracing-realistic-physics-and-30-fps-digital-foundry-takes-a-technical-deep-dive-into-gta-6.html , https://sixthstar.net/guides/gta-6-graphics/ , https://pushsquare.com/news/2026/11/gta-6-base-ps5-performance-suffers-minor-and-sustained-frame-rate-drops-but-its-unwavering-on-ps5-pro
- GTA V 프레임 분석: https://www.adriancourreges.com/blog/2015/11/02/gta-v-graphics-study/
- UE5 World Partition: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine
- RAGE MLO (모드 문서): https://docs.sollumz.org/tutorials/creating-interiors/create-ytyp
- Bethesda 셀 / 세이브: https://ck.uesp.net/wiki/UGridsToLoad , https://en.uesp.net/wiki/Skyrim_Mod:Save_File_Format
- Insomniac 스트리밍: https://gdcvault.com/play/1026496
- Jolt: https://github.com/jrouwe/JoltPhysics , https://www.guerrilla-games.com/read/architecting-jolt-physics-for-horizon-forbidden-west
- Overwatch ECS: https://gdcvault.com/play/1024001
- Metal 빠른 로딩: https://developer.apple.com/videos/play/wwdc2022/10104/
- Hillaire 하늘: https://diglib7.eg.org/bitstream/handle/10.1111/cgf14050/v39i4pp013-022.pdf
- Nubis 구름: https://advances.realtimerendering.com/s2022/SIGGRAPH2022-Advances-NubisEvolved-NoVideos.pdf
- 프로브 GI: https://gdcvault.com/play/1015957/Deferred-Radiance-Transfer-Volumes-Global
- GTAO: https://www.activision.com/cdn/research/Practical_Real_Time_Strategies_for_Accurate_Indirect_Occlusion_NEW%20VERSION_COLOR.pdf
