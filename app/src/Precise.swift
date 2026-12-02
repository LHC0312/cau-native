// 정밀 건물 (310 / 204 / 208 / 기숙사): sites/310 v2/render_bin.txt (base64 float32, 맵 틀 삼각형 목록) + render.json groups 를 직접 읽음.
// 재질 값: native/data/precise/mats.json (spec/params.json 의 잰 알베도, tools/precise_mats.py). 없는 이름은 아래 기본값 (가정).
import Foundation
import simd

enum Precise {
  // 정밀 모형이 덮는 땅 칸 (2 m, 맵 틀): 캠퍼스 밖 OSM 건물이 같은 자리에 겹쳐 서지 않게 (11-18 밤: 기숙사 308 자리에 OSM 'villa 흑석로 84' 벽돌 상자가 겹쳐 섰음, 드론 B12_000612 짝 r30)
  static var occ = Set<SIMD2<Int32>>()
  static func covers(_ x: Float, _ z: Float) -> Bool { occ.contains(SIMD2(Int32(floor(x / 2)), Int32(floor(z / 2)))) }
  static func add(_ B: MeshBuilder, root: URL, tex: TextureLib) throws -> Int {
    let S = CG_ROOT + "/sites/310/live/site/v2"
    let b64 = try String(contentsOfFile: S + "/render_bin.txt", encoding: .ascii).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw = Data(base64Encoded: b64) else { throw NSError(domain: "precise", code: 1) }
    let R = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: S + "/render.json"))) as! [String: Any]
    let groups = R["groups"] as! [[String: Any]]
    let MJ = (try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("data/precise/mats.json")))) as? [String: Any]
    let M = MJ?["mats"] as? [String: [String: Any]] ?? [:]
    let n = raw.count / 12
    var P = [SIMD3<Float>](); P.reserveCapacity(n)
    raw.withUnsafeBytes { p in let f = p.bindMemory(to: Float.self); for i in 0..<n { P.append(SIMD3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])) } }
    // 310 덱 북쪽 주차장 높이 (11-18 밤): 모형 덱은 평평한 47.9 인데 점군 땅 (lite height_pc, x -186) 은 길 47.37, 덱 끝 z 408 47.41, z 405 47.53, z 398 47.68 -> 길 쪽 끝에서 0.5 m 높아 턱이 섰음 (사진은 횡단보도에서 주차장으로 거의 평평). 덱 높이 (47.85~48.1) 꼭짓점을 점군 경사로 내림 (잼)
    do {
      let zs: [Float] = [389, 398, 405, 408, 413], ys: [Float] = [47.80, 47.68, 47.53, 47.41, 47.37]
      func target(_ z: Float) -> Float { if z <= zs[0] { return ys[0] }; for i in 1..<zs.count where z <= zs[i] { let t = (z - zs[i - 1]) / (zs[i] - zs[i - 1]); return ys[i - 1] + t * (ys[i] - ys[i - 1]) }; return ys.last! }
      for i in P.indices { let q = P[i]; if q.x > -200.5 && q.x < -141.5 && q.z > 386.5 && q.z < 413.0 && q.y > 47.85 && q.y < 48.1 { P[i].y = q.y - (47.9 - target(q.z)) } }
    }
    // 310 덱 남쪽 끝 (11-25, 땅 세션 지적: pano11757 땅 정사 25 px/m): 주차장 / 잔디블록 끝 낮은 턱이 z 404.5 (x -200..-150), 모형 덱 끝은 407.7 -> 3.2 m 넘침.
    // 404.5~407.7 띠는 사진에서 잔디 섬 / 주차장 들목 길 / 낮은 화강 화단 벽 (땅 세션이 지음). 덱 높이 꼭짓점 (y 49.7 아래) 을 z 404.5 로 당김 (x -193.5 동쪽: 그 서쪽은 310 낮은 덩어리 벽 -193.7)
    let deckCut: Float = 404.5
    // 삼각형 단위 (꼭짓점이 삼각형마다 따로): 낮은 덩어리 동쪽 벽 (x -193.98, z 407.8~411.9) 삼각형은 그대로. 덱 옆면은 y 35.8 까지 내려가서 y 20 까지 당김
    for t in stride(from: 0, to: P.count - 2, by: 3) {
      if max(P[t].x, P[t + 1].x, P[t + 2].x) < -193.9 { continue }
      for i in t..<(t + 3) { let q = P[i]; if q.x > -194.1 && q.x < -141.5 && q.z > deckCut && q.z < 408.4 && q.y > 20 && q.y < 49.7 { P[i].z = deckCut } }
    }
    // 310 낮은 덩이 아랫벽 남동 모퉁이 (12-02, pano11757 짝 r64 a305 / a315 / edge, 사용자 "이건 왜 지적 안 하고, 넘어가?"):
    //  모형은 아랫벽 (y 48.05~56.93 짙은 화강) 과 그 위 탑 (56.93~102.35) 모퉁이가 같은 (-194.86, 411.44) 라 모퉁이가 섬 화단 앞 보도 한가운데 박힘.
    //  사진: 모퉁이 세로 모서리가 높이 2~36 도 내내 방위 297.0 (모형 294.5, 같은 차 = 파노 기울기 아님, 같은 사진 북동 윤곽은 0~0.4 도로 맞음 = 방위 맞음),
    //  모퉁이 밑은 화단 앞 연석 (잰 410.4) 의 생울타리에 가림, 문 밑 교차 x -196.4 (주차장 47.5), 드론 B30_001811 모퉁이 약 1.3 m 서쪽 (자세 오차 1.5 m 안),
    //  11-05 findings b310 '이 파노에서 아랫덩이 위 끝이 모형보다 약 100 px 낮게 (멀게) 보임', 사진 남서쪽 처마 밑 짙은 세모 -> 아랫벽이 탑 밑으로 물러남.
    //  아랫벽 삼각형 (세 꼭짓점 y <= 56.95) 의 모퉁이 꼭짓점만 (-196.3, 410.17) 로 (방위 297 위, 화단 앞 연석 0.2 m 뒤). 탑 / 북동 모서리 (-194.84, 396.98) 는 그대로 (동쪽 아랫벽은 6 도 돌아감, 사진 줄눈 기울기 차 0.3~0.7 도와 맞음)
    let lowCornerOld = SIMD2<Float>(-194.86, 411.44), lowCornerNew = SIMD2<Float>(-196.3, 410.17), lowLedgeOld = SIMD2<Float>(-193.98, 411.91)
    var soffit = [SIMD3<Float>]()
    for t in stride(from: 0, to: P.count - 2, by: 3) {
      let tri = [P[t], P[t + 1], P[t + 2]]
      guard tri.allSatisfy({ $0.y <= 56.95 && $0.x > -239 && $0.x < -193.5 && $0.z > 388 && $0.z < 412.2 }) else { continue }
      if tri.allSatisfy({ abs($0.y - 48.05) < 0.01 && $0.x > -196.5 && $0.z > 389 }) && tri.contains(where: { $0.z > 405 }) { P[t + 1] = P[t]; P[t + 2] = P[t]; continue }   // 동쪽 면 앞 48.05 받침 띠 (x -194.86~-193.94) 중 z 405 넘게 가는 두 장: 물러난 벽 앞 섬 화단 (47.85) 위로 판처럼 솟음 -> 뺌 (납작 삼각형). 404.5 북쪽 몫 (문 앞 밝은 띠, 사진 az305 u 1010~) 은 둠
      for i in t..<(t + 3) {
        let q = SIMD2(P[i].x, P[i].z)
        if length(q - lowCornerOld) < 0.05 || length(q - lowLedgeOld) < 0.05 { P[i].x = lowCornerNew.x; P[i].z = lowCornerNew.y }
      }
    }
    do {   // 물러난 몫의 처마 밑면 (y 56.93): 탑 밑 모서리 (-194.66, 411.55)-(-194.86, 411.44)-(-238.11, 388.52) 와 새 아랫벽 윗모서리 사이
      let y: Float = 56.93, C = SIMD3<Float>(lowCornerNew.x, y, lowCornerNew.y)
      for (a, b) in [(SIMD3<Float>(-194.66, y, 411.55), SIMD3<Float>(-194.86, y, 411.44)), (SIMD3<Float>(-194.86, y, 411.44), SIMD3<Float>(-238.11, y, 388.52))] {
        if cross(b - a, C - a).y > 0 { soffit += [a, C, b] } else { soffit += [a, b, C] }   // 아래를 봄
      }
    }
    // 308 기숙사 경사로 서쪽 면 (12-02, pano11757 az195 짝 r64): 사진 = 유리 커튼월이 경사로 벽 선 x -187.9 위 (그 앞 화강 모퉁이 왼끝 방위 190.7 -> z 425.68 면에서 x -187.9, 잼),
    //  모형은 x -187.0 (0.9 m 동쪽). 유리면 (bdormglazed / bdormrib) 꼭짓점 x -187.0 (z 425.5~446, y < 60.3) 을 -187.9 로. 살 (bdormrib 세로 돌 살) 은 사진에 없음 (가는 은색 가로살) -> 아래에서 뺌
    for i in P.indices { let q = P[i]; if abs(q.x + 187.0) < 0.15 && q.z > 425.4 && q.z < 446.0 && q.y < 60.3 && q.y > 39.9 { P[i].x = -187.9 } }
    var I = [UInt32](); var G = [(start: Int, count: Int, mat: Int)](); var mats = [Material]()
    var railQ = [SIMD3<Float>]()
    var dormStone = [UInt32]()
    let deckDbg = ProcessInfo.processInfo.environment["CAU_DECKDBG"] != nil
    var southN = [String: Int]()   // 당긴 덱 남쪽 옆면 원래 재질 (확인용)
    var bandFins = [SIMD3<Float>](), bandFinN = [SIMD3<Float>](), finSeen = Set<SIMD2<Int32>>()   // 310 위 유리 띠 돌 지느러미 (아래)
    for g in groups {
      let name = g["mat"] as! String
      if name == "leaf" || name == "bark" { continue }   // 화분 나무는 나무 생성기가 맡음
      let off = (g["off"] as! Int) / 3, cnt = (g["n"] as! Int) / 3 * 3
      if deckDbg && off % 3 != 0 { print("DECK 묶음 시작이 3 배수 아님", name, off) }
      let s = I.count
      var fins = [UInt32]()
      var lot = [UInt32]()
      var low = [UInt32]()
      var south = [UInt32]()
      var k = 0
      while k + 2 < cnt {   // 현관 자리 (Entrances) 의 자리표시 상자는 뺌
        let a = P[off + k], b = P[off + k + 1], c = P[off + k + 2]
        do {   // 땅 칸 표시 (삼각형 상자 30 m 아래만)
          let lo = simd_min(simd_min(a, b), c), hi = simd_max(simd_max(a, b), c)
          if hi.x - lo.x < 30 && hi.z - lo.z < 30 { var i = Int32(floor(lo.x / 2)); while Float(i) * 2 <= hi.x { var j = Int32(floor(lo.z / 2)); while Float(j) * 2 <= hi.z { occ.insert(SIMD2(i, j)); j += 1 }; i += 1 } }
        }
        // 310 지붕 덱 북쪽 주차장 (11-18 밤, 땅 세션 지적 + 드론 B10_000548 2025 확인): 'metal' + 'railfill' (난간 채움판, 창 유리 재질이라 검은 판) 1.1 m (z 407.7, x -193.8..-153.8) 은 사진 / 드론에 없음 (열린 잔디블록 주차장 + 전기차 충전기) -> 뺌. 'deck' 수평 면 (884 m2, mats.json 값 없음 -> 기본 갈색) 은 잔디블록 -> 따로 묶음. 'stone' 띠 (87 m2) 는 사진의 주차장 안 콘크리트 통로라 그대로
        let lotBox = { (q: SIMD3<Float>) -> Bool in q.x > -200.5 && q.x < -141.5 && q.z > 388.5 && q.z < 412.5 && q.y > 47 && q.y < 49.6 }
        // 12-02 (pano11757 az175, 짝 r64 a175v): 308 현관 면 (z 444.05) 돌 띠 자리 (y 52~54.8) 의 커튼월 판 + 살 (bdormcw / bdormrib) 은 사진에 없음 (사진 = 유리문 49.83~52.35 위 밝은 돌 띠 + '308') -> 뺌, 띠는 셰이더 kind 13
        if name == "bdormpath" {   // 12-02: 경사로 서쪽 벽 (facade_overlay, 현관까지 이음) 위로 삐져나온 조각 (사진 = 벽 + 유리만)
          func inP(_ q: SIMD3<Float>) -> Bool { q.x > -189.6 && q.z > 425.5 && q.z < 428.1 }
          if inP(a) && inP(b) && inP(c) { k += 3; continue }
        }
        if name == "bdormrib" {   // 12-02: 경사로 서쪽 유리면 세로 돌 살 (옮긴 x -187.9 둘레) 뺌
          func onW(_ q: SIMD3<Float>) -> Bool { let okX = abs(q.x + 187.9) < 0.2, okZ = q.z > 425.4 && q.z < 446.0; return okX && okZ && q.y < 60.3 }
          if onW(a) && onW(b) && onW(c) { k += 3; continue }
        }
        if name == "bdormframe" {   // 12-02: 북쪽 끝 면 (z 425.72, x -189.03~-186.95) 아래 60.2 = 사진 밝은 화강 모퉁이 벽 (짙은 금속 틀 아님)
          func onN(_ q: SIMD3<Float>) -> Bool { let okZ = abs(q.z - 425.72) < 0.05, okX = q.x > -189.1 && q.x < -186.9; return okZ && okX }
          if onN(a) && onN(b) && onN(c) { dormStone += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)]; k += 3; continue }
        }
        if name == "bdormcw" || name == "bdormrib" {
          func inBand(_ q: SIMD3<Float>) -> Bool { let okZ = abs(q.z - 444.05) < 0.4, okX = q.x > -186.5 && q.x < -183.5, okY = q.y > 51.9 && q.y < 54.9; return okZ && okX && okY }
          if inBand(a) && inBand(b) && inBand(c) { k += 3; continue }
        }
        if (name == "metal" || name == "railfill") && lotBox(a) && lotBox(b) && lotBox(c) && [a, b, c].allSatisfy({ abs($0.z - 407.7) < 0.6 || abs($0.z - deckCut) < 0.01 }) { k += 3; continue }
        // 310 북쪽 낮은 덩어리 벽 (11-18 밤, 땅 세션 지적 + 사진 pano11757 을 벽면 x -193.7 에 편 정사 2 cm): 높이 55.2 아래는 짙은 회색 돌판 (같은 사진 위 화강의 0.31 배, 둘 다 해 받음 — 문 차양 그림자로 확인) -> 따로 묶음 (셰이더 kind 10 이 높이로 나눔)
        let inLow = { (q: SIMD3<Float>) -> Bool in
          let okX: Bool = q.x > -238.5 && q.x < -193.0
          let okZ: Bool = q.z > 386.5 && q.z < 412.5
          return okX && okZ && q.y < 66.5
        }
        let nrm: SIMD3<Float> = cross(b - a, c - a)
        let isVert: Bool = abs(nrm.y) < 0.2 * length(nrm)
        if deckDbg && isVert {
          let lo3: SIMD3<Float> = simd_min(simd_min(a, b), c), hi3: SIMD3<Float> = simd_max(simd_max(a, b), c)
          if lo3.x > -200 && hi3.x < -141 && lo3.z > 400 && hi3.z < 412 && hi3.y < 50 { print("DECK", name, lo3.x, hi3.x, lo3.z, hi3.z, lo3.y, hi3.y) }
        }
        // 당긴 덱 남쪽 옆면 (사진: 주홍 면 없음, 화강 턱) -> 화강 묶음
        if isVert && name != "railfill" && name != "metal" && [a, b, c].allSatisfy({ abs($0.z - deckCut) < 0.01 && $0.x > -194.2 && $0.x < -141.4 }) { south += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)]; southN[name, default: 0] += 1; k += 3; continue }
        if name == "stone" && inLow(a) && inLow(b) && inLow(c) && isVert { low += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)]; k += 3; continue }
        // 난간 채움판 (railfill): 사진 (pano11765 위 단, pano11757) 은 촘촘한 세로살 난간이라 뒤가 비침 -> 따로 얇은 유리 물체로 떼어 셰이더 kind 11 (살 사이 통과) 로
        if name == "railfill" { railQ += [a, b, c]; k += 3; continue }
        // 310 위 유리 띠 (y 75.18~82.82) 돌 지느러미: 드론 B16_000814 / B10_000548 = 밝은 회색 지느러미가 약 2.84 m 마다 밖으로 튀어나옴 (비스듬히 옆면이 10 px 쯤 보임). 형상 'frame' 간격 2.84 (findings b310 11-12). 깊이 0.5 / 폭 0.3 은 어림
        if name == "glass" && min(a.y, b.y, c.y) > 74.5 {
          let nrm3 = cross(b - a, c - a)
          if abs(nrm3.y) < 0.2 * length(nrm3) {
            var nh = normalize(SIMD2<Float>(nrm3.x, nrm3.z)); let mid = (a + b + c) / 3
            if dot(nh, SIMD2(mid.x, mid.z) - SIMD2<Float>(-185, 330)) < 0 { nh = -nh }   // 바깥쪽
            let th = SIMD2<Float>(-nh.y, nh.x)
            let al = [a, b, c].map { dot(SIMD2($0.x, $0.z), th) }
            let lo = al.min()!, hi = al.max()!, sp: Float = 2.84
            var kk = (lo / sp).rounded(.up)
            while kk * sp <= hi {
              let q = SIMD2(a.x, a.z) + th * (kk * sp - al[0])
              let key = SIMD2(Int32((q.x * 4).rounded()), Int32((q.y * 4).rounded()))
              if !finSeen.contains(key) {
                finSeen.insert(key)
                let w: Float = 0.15, d: Float = 0.5, y0: Float = 75.18, y1: Float = 82.82
                let c0 = q - th * w, c1 = q + th * w, c2 = c1 + nh * d, c3 = c0 + nh * d
                let ring = [c0, c1, c2, c3]
                for i in 0..<4 {   // 옆 / 앞면
                  let p0 = ring[i], p1 = ring[(i + 1) % 4]
                  let A = SIMD3(p0.x, y0, p0.y), Bv = SIMD3(p1.x, y0, p1.y), Cv = SIMD3(p1.x, y1, p1.y), Dv = SIMD3(p0.x, y1, p0.y)
                  bandFins += [A, Bv, Cv, A, Cv, Dv]
                }
                let T0 = SIMD3(c0.x, y1, c0.y), T1 = SIMD3(c1.x, y1, c1.y), T2 = SIMD3(c2.x, y1, c2.y), T3 = SIMD3(c3.x, y1, c3.y)
                bandFins += [T0, T1, T2, T0, T2, T3]
              }
              kk += 1
            }
          }
        }
        if name == "deck" && lotBox(a) && lotBox(b) && lotBox(c) && abs(cross(b - a, c - a).y) > 0.9 * length(cross(b - a, c - a)) { lot += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)]; k += 3; continue }
        if !Entrances.coversTri(a, b, c) && !(name == "glass" && Entrances.strayGlass(a, b, c)) {
          // 310 'paving' 묶음에 섞인 커튼월 세로 핀: 세로 면, 수평 폭 0.8 m 아래, 높이 3 m 넘음 -> 금속 멀리언 (pano11764 은빛 회색 옆면 + 어두운 앞면)
          let nr = cross(b - a, c - a), lo = simd_min(simd_min(a, b), c), hi = simd_max(simd_max(a, b), c)
          let isFin = name == "paving" && abs(nr.y) < 0.2 * length(nr) && length(SIMD2(hi.x - lo.x, hi.z - lo.z)) < 0.8 && hi.y - lo.y > 1   /* 11-18: 1~3 m 로 잘린 핀 조각도 (흰 줄이 땅까지 남았음) */
          if isFin && Entrances.curtainFin(a, b, c) { } else if isFin { fins += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)] } else { I += [UInt32(off + k), UInt32(off + k + 1), UInt32(off + k + 2)] }
        }
        k += 3
      }
      G.append((s, I.count - s, mats.count)); if ProcessInfo.processInfo.environment["CAU_INSTLIST"] == "1" { print("GEOMAT \(mats.count) \(name)") }
      do { var mm = material(name, M[name], tex); if name == "stone" { mm.kind = 10 }; mats.append(mm) }   // stone: 높이 55.2 아래 세로 면은 짙은 판석 (셰이더 kind 10)
      if !low.isEmpty { let s4 = I.count; I += low; G.append((s4, low.count, mats.count)); var m = material(name, M[name], tex); m.kind = 10; mats.append(m) }
      if !south.isEmpty { let s5 = I.count; I += south; G.append((s5, south.count, mats.count)); mats.append(material("stone", M["stone"], tex)) }
      if !lot.isEmpty {   // 잔디블록: 드론 B10_000548 선형 가운데 (0.107, 0.125, 0.109), 옆 포장의 약 0.3 배 -> 알베도 (0.09, 0.105, 0.092) (어림), 셰이더 kind 9 가 콘크리트 격자 + 풀을 그림
        let s3 = I.count; I += lot; G.append((s3, lot.count, mats.count))
        var m = Material(); m.baseColor = SIMD4(0.09, 0.105, 0.092, 1); m.rough = 0.9; m.kind = 9; mats.append(m)
      }
      if !fins.isEmpty {
        let s2 = I.count; I += fins; G.append((s2, fins.count, mats.count))
        var m = Material(); m.baseColor = SIMD4(0.42, 0.42, 0.43, 1); m.metal = 1; m.rough = 0.32; m.texBase = tex.index("metal")   // 알루미늄 (어림, pano11764 옆면 밝은 은회색)
        mats.append(m)
      }
    }
    if !dormStone.isEmpty { let s6 = I.count; I += dormStone; G.append((s6, dormStone.count, mats.count)); var m = material("bdormwall", M["bdormwall"], tex); m.baseColor = SIMD4(0.50, 0.48, 0.44, 1); m.texBase = tex.index("granite_fine"); mats.append(m) }   // 사진 화강 (현관 돌 띠와 같은 밝기 어림)
    if ProcessInfo.processInfo.environment["CAU_INSTLIST"] == "1" { for (k, g) in G.enumerated() { print("GEO precise \(k) mat \(g.mat) n \(g.count / 3)") } }   // 측정용 (CAU_DBG=7 묶음 번호)
    let geo = B.addGeo(positions: P, normals: nil, indices: I, groups: G)
    if !bandFins.isEmpty {
      let fg = B.addGeo(positions: bandFins, normals: nil, indices: (0..<UInt32(bandFins.count)).map { $0 }, groups: [(0, bandFins.count, 0)])
      var fm = Material(); fm.baseColor = SIMD4(0.45, 0.45, 0.43, 1); fm.rough = 0.6; fm.flags = MatFlag.double; fm.texBase = tex.index("granite")
      B.objs.append(ObjRec(geo: fg, xforms: [matrix_identity_float4x4], tints: [], mats: [fm], name: "precise 310 band fins"))
    }
    if !railQ.isEmpty {   // 세로살 난간 (kind 11): 살 0.11 m 간격, 폭 1.6 cm, 짙은 회색 도장 강철 (사진 눈대중, 어림)
      let rg = B.addGeo(positions: railQ, normals: nil, indices: (0..<UInt32(railQ.count)).map { $0 }, groups: [(0, railQ.count, 0)])
      var rm = Material(); rm.baseColor = SIMD4(0.08, 0.085, 0.09, 1); rm.rough = 0.4; rm.metal = 0.6; rm.flags = MatFlag.glass | MatFlag.double; rm.kind = 11
      B.objs.append(ObjRec(geo: rg, xforms: [matrix_identity_float4x4], tints: [], mats: [rm], name: "precise railings"))
    }
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "precise|310,204,208,dorm"))
    if !soffit.isEmpty {
      let sg = B.addGeo(positions: soffit, normals: nil, indices: (0..<UInt32(soffit.count)).map { $0 }, groups: [(0, soffit.count, 0)])
      var sm = material("stone", M["stone"], tex); sm.flags = MatFlag.double
      B.objs.append(ObjRec(geo: sg, xforms: [matrix_identity_float4x4], tints: [], mats: [sm], name: "precise 310 low wall soffit"))
    }
    _ = Sculpture.add(B, root: root, tex: tex)
    Portico302.add(B, tex: tex)
    Pilotis305.add(B, tex: tex)   // 305 1 층 필로티 통로 (lite_skip fix 와 짝)   // 302 정문 (박공 + 돌기둥 + 유리 칸 창살)   // 잔디 위 강철 관 조형물 (data/sculpture_*.json)
    print("310 덱 남쪽 옆면 -> 화강: \(southN)")
    if deckDbg, let gg = Campus.ground { for x: Float in [-190, -183, -175, -165, -155, -145] { print("DECKG x \(x) 땅 z405 \(Campus.height(gg, x, 405)) z406.5 \(Campus.height(gg, x, 406.5)) z403.5 \(Campus.height(gg, x, 403.5))") } }
    return groups.count
  }

  static func material(_ name: String, _ v: [String: Any]?, _ tex: TextureLib) -> Material {
    var m = Material(); m.rough = 0.8
    var alb: SIMD3<Float>? = nil
    if let a = v?["albedo"] as? [Double] { alb = SIMD3(Float(a[0]), Float(a[1]), Float(a[2])) }
    let n = name.lowercased()
    let isGlass = n.contains("glass") || n.contains("winplate") || n.hasSuffix("win") || n == "dark" || n.hasSuffix("eye") || n.hasSuffix("slot") || n == "railfill" || n.hasSuffix("glazed")
    if n == "b204glass" {   // 204 도서관 외장: 유리 위 촘촘한 세로 핀 (셰이더 kind 8 이 핀 / 틈을 그림). 11-18 밤: 드론 B22_001184 에서 같은 사진 계단탑 (b204stair 0.9 / 0.86 / 0.69) 기준 핀 면 겉보기 알베도 평균 (0.37, 0.43, 0.43) (잼); 옛 유리 창 재질 (실내 0.03~0.05) 은 검게 나왔음
      m.baseColor = SIMD4(0.012, 0.016, 0.018, 1); m.rough = 0.15; m.kind = 8; return m   // 여기 값 = 핀 사이 유리 (핀 그늘 속 깊은 틈, 사진 p10 0.013 쪽으로 어둡게)
    }
    if isGlass {
      // 창: 매끈한 유전체 반사 + 어두운 실내. 잰 겉보기 알베도에는 반사가 섞여 있어 실내 몫은 그 절반 (어림)
      m.baseColor = SIMD4((alb ?? SIMD3(0.05, 0.06, 0.07)) * 0.5, 1); m.rough = 0.02; m.flags = MatFlagX.window
      if ["cglass", "lowglass", "greenglass", "bdormglazed"].contains(n) { m.kind = 12 }
      if n == "wglass" { m.kind = 12; m.baseColor = SIMD4(0.04, 0.065, 0.065, 1) }   // 310 서쪽 끝 홈 유리 (y 56.9~74): 드론 B15_000760 = 어두운 청록 유리 커튼월 + 층마다 가로 띠 (지느러미 아님, 11-19 kind 15 는 틀려서 되돌림)
      if n == "bdormglazed" { m.baseColor = SIMD4(0.05, 0.06, 0.065, 1); m.kind = 13 }   // kind 13 = kind 12 창틀 + 북쪽 끝면 (경사로 끝) 은 유리문 위 돌 띠   // 기숙사 유리층: 사진 pano11757 az166 = 투명 유리 커튼월 (세로살 + 층마다 가로살), 안은 어두운 회색. 자료 값 (0.2, 0.33, 0.27) 은 사이트 셰이더용 청록이라 렌더에서 불투명한 청록 상자로 보였음   // 창틀 격자 (셰이더 kind 12)
      if n == "b204tglass" { m.baseColor = SIMD4(0.14, 0.18, 0.20, 1); m.kind = 16 }   // 11-19: 드론 B24_001299 / B22_001192 = 연한 청록 유리 + 층마다 흰 가로 띠 + 세로살 (셰이더 kind 16)   // 204 유리탑: 드론 B22_001184 겉보기 알베도 평균 (0.19, 0.24, 0.26) (계단탑 기준, 잼) 에서 반사 몫을 뺀 실내 (어림). 옛 값 (자료 x 0.5) 은 검게 나왔음
      if n == "glass" { m.kind = 14 }   // 310 위 유리 띠 (y > 74.5) 세로살 / 층 띠 (셰이더 kind 14)
      if n == "glass" { let k = Float(ProcessInfo.processInfo.environment["CAU_GLASSK"] ?? "3") ?? 3; m.emissive = SIMD4(SIMD3(0.80, 1.0, 0.85) * k, 0) }   // 11-18 밤 2 차: 유리 화소 색이 두 파노 모두 렌더가 파람 (사진 R/G 0.78~0.83 B/G 0.82~0.86, 렌더 0.57~0.73 / 1.25) -> R x1.25, B x0.68 (잼, 아래 거울 비 색조는 하늘 연무 몫에 치우친 값이라 바꿈)   // 310 반사 코팅 유리: F0 = 0.04 x 색조 x k. k 5 (G 0.20): 같은 파노 거울 방향 하늘 비 (sRGB 선형 0.42~0.49, 구름 섞임) + 옆 그늘 벽 대비 유리 비 (사진 0.73 / 1.30 / 1.10 vs k 1 렌더 0.60 / 0.51 / 0.46) 에서 어림. 색조 = 유리에 비친 하늘 / 거울 방향 바로 본 하늘 채널 비 (pano11764 az215 0.76 : 1 : 1.10, az165 0.74 : 1 : 1.14, 잼). 옛 색조 (0.73, 1, 0.90) 는 비친 장면 색 차가 섞인 값   // 310 유리 반사 색조: pano11764 r17 짝 (마당으로 흰 균형 맞춘 뒤 사진 / 렌더 비 0.51 : 0.71 : 0.64, G 로 나눔) — 코팅 유리 청록 (어림)
      return m
    }
    if n == "metal" || n.hasSuffix("frame") || n == "lowframe" {
      m.baseColor = SIMD4(alb ?? SIMD3(0.55, 0.56, 0.57), 1); m.metal = 1; m.rough = 0.35; m.texBase = tex.index("metal"); return m
    }
    if n == "solar" || n.hasSuffix("solar") { m.baseColor = SIMD4(alb ?? SIMD3(0.03, 0.04, 0.07), 1); m.rough = 0.12; return m }
    let def: SIMD3<Float>
    switch n {
    case "column": def = SIMD3(0.42, 0.41, 0.39)
    case "redstone": def = SIMD3(0.33, 0.13, 0.09)
    case "deck": def = SIMD3(0.16, 0.08, 0.055)
    case "wtile": def = SIMD3(0.5, 0.49, 0.47)
    default: def = SIMD3(0.45, 0.44, 0.42)
    }
    m.baseColor = SIMD4(alb ?? def, 1)
    if let r = v?["rough"] as? Double { m.rough = Float(r) }
    if n == "stone" || n == "redstone" || n.contains("base") { m.texBase = tex.index("granite"); m.rough = 0.6 }
    else if n.contains("paving") || n.contains("path") || n.contains("terr") || n.contains("floor") || n.contains("yard") { m.texBase = tex.index("pavers") }
    else if n.contains("deck") || n.contains("wood") { m.texBase = tex.index("track"); m.rough = 0.7 }
    else if n.contains("roof") { m.texBase = tex.index("concrete") }
    else { m.texBase = tex.index("concrete_slab") }
    return m
  }
}
