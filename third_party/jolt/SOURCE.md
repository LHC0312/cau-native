# Jolt Physics (받은 소스)
| 무엇 | 출처 | 라이선스 | 받은 날 |
|---|---|---|---|
| Jolt/ (엔진 소스만, 예제 / 시험 / 문서 뺌) + LICENSE | https://github.com/jrouwe/JoltPhysics/archive/refs/tags/v5.7.0.tar.gz (태그 v5.7.0, 커밋 cf16769) | MIT (Copyright 2021 Jorrit Rouwe, LICENSE) | 2026-12-06 |

- 받은 압축 SHA-256: 9a0a405f2375dc4bd9f72486c56e1cbc7794c6a62e42fc48fadea45dfc93dacc
- 고치지 않음. 빌드: app/physics/build_jolt.sh (clang++ -std=c++17 -O2, Compute/DX12 · VK · MTL 뺌, 결과 build/jolt/libcaujolt.a). 앱 실행 파일에 정적 링크
- 앱 번들에는 LICENSE 를 Resources/CG/native/third_party/jolt/ 에, 출처는 ATTRIBUTION.md 에 (tools/make_app.sh)
