# 바깥 입력 (레포 밖에서 읽는 자료)

네이티브는 아래 자료를 `~/Downloads/CG` 기준 경로로 직접 읽음. 이 레포에는 없음. 옮기거나 지우면 엔진 / 도구가 깨짐 (12-02 정리 때 남김).

| 자료 | 읽는 곳 |
|---|---|
| `sites/310/live` (= slot_b) `site/v2` 정밀 건물, `site/campus` 땅 타일, `site/campus_bldg`, `site/surround_layer`, `site/cams.json`, glb 모델 | `Precise.swift`, `CampusGround.swift`, `GLBModels.swift`, tools (road_surface, placement_block, campus_mats, canopy_fill, pair, survey) |
| `3D-Dev-wt/lite/assets/lite` 땅 높이 (`height_demraw.bin`, `lite.json`, `seg.png`) | `Campus.swift`, tools/survey, canopy_fill |
| `3D-Dev-wt/gfx` (`tools/check/vrtour/vrlib`, `assets/cau/cau.json`, `src/cau_dragon.js` 참고) | tools/pair.py, canopy_fill, `Statue.swift` |
| `recon/road/network/network.json` 도로망 (OpenDRIVE 와 같은 망) | `Roads.swift` |
| `recon/vr_raw/<pano>` VR 파노, `recon/atl/pano_poses`, `recon/atl/b310_surround` 파노 자세 | tools/pair.py, pano_measure, photo_tex |
| `recon/B/img` 드론 B 사진 | tools/pair.py |
| `recon/atl/...` 땅 세션 측정 (예: z12 수관) | tools/canopy_fill.py 등 |
| `recon/refs/dem5000` 서울 30 m DEM 원본 | tools/far_dem.py -> `data/far` |
| `recon/night`, `recon/findings` | 빛 / 청룡상 값 근거 |
| `recon/.venv` 파이썬 | 모든 tools/*.py 실행 |

12-02 휴지통으로 옮긴 것 (`~/.Trash/CG_cleanup_1202`): 웹 내보내기 `data/world/world.bin` + `tools/export_web.mjs` (world.json 이 없어 엔진이 안 읽었음), `bin/cau.new.*`, 11-19 이전 사진 (`shots/polish`, `facade_work`, `campus`, `test`, `measure`, `shot.png`), 웹 사이트 작업판 (`sites/310/wt`, `slot_a`, `lab`), recon 웹 성능 / 비교 기록, `CAU-DigitalTwin`, `3D-Dev-wt/sky`. README 옛 절의 이 경로들은 이제 없음.
