// 정원 짜임 (data/gardens.json, 11-20): 사용자 "photo realism 하지 않고, 막 배치한 느낌이 들어".
//  여러 세션이 따로 놓은 나무 / 관목 (도로가 푸아송 간격, 둑 나무, 디자인 배치 덤불) 이 한 정원 안에서 겹쳐 같은 꼴 나무가 흩뿌려진 듯 보였음.
//  정원 다각형 안은 옛 나무 / 관목을 모두 빼고 계획 하나 (정사 수관 + 사진 수종) 로만 세움. 관목 덩이 (masses) 는 겹친 다듬은 관목으로 이어진 둔덕
import Foundation
import simd

enum Gardens {
  struct Garden { var id: String; var poly: [SIMD2<Float>]; var keep: [String]; var trees: [[String: Any]]; var masses: [[String: Any]] }
  static var list: [Garden] = {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/gardens.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let A = J["gardens"] as? [[String: Any]] else { return [] }
    return A.compactMap { g in
      guard let p = g["poly"] as? [[Double]] else { return nil }
      return Garden(id: g["id"] as? String ?? "", poly: p.map { SIMD2(Float($0[0]), Float($0[1])) }, keep: g["keep_shrub_src"] as? [String] ?? [], trees: g["trees"] as? [[String: Any]] ?? [], masses: g["masses"] as? [[String: Any]] ?? [])
    }
  }()
  static func garden(_ x: Float, _ z: Float) -> Garden? { list.first { GroundZones.inside(SIMD2(x, z), $0.poly) } }
  static func groundY(_ x: Float, _ z: Float) -> Float {
    if let y = CampusGround.surface(x, z) { return y }
    if let G = Campus.ground { return Campus.height(G, x, z) }
    return 0
  }
  // 걷는 면 (11-22 연못 걷기 점검 pk00~pk03: 정원 나무 / 덤불 줄기가 북쪽 보도 위에 서서 낮은 수관이 눈높이를 덮었음)
  static let walkKeys = ["paving", "brick", "granite_slab", "deck", "red_pave", "plaza", "stripe", "paver", "pave", "tactile", "asphalt", "stair", "kerb", "flag"]
  static func onWalk(_ x: Float, _ z: Float) -> Bool {
    if PondGarden.blocked(SIMD2(x, z)) { return true }
    if let s = Surround.surfaceLo(x, z), s >= (CampusGround.surface(x, z) ?? -1e9) - 0.05, !Surround.softAt(x, z) { return true }   // 310 둘레 층 보도 / 차도가 위를 덮음 (화단 / 흙 면은 아님)
    if let m = CampusGround.topMat(x, z) { return walkKeys.contains { m.contains($0) } }
    return Roads.onRoad(x, z)
  }
  // 수관 / 덩이 발자국 (가운데 + 둘레 8 점, 반지름 r) 이 걷는 면 / 차도에 안 닿음. 둘레 점이 아무 면 기록도 없는 틈이면 가장 가까운 0.5 m 안 점으로 판단
  static func footClear(_ x: Float, _ z: Float, _ r: Float) -> Bool {
    if onWalk(x, z) { return false }
    for k in 0..<8 { let a = Float(k) * .pi / 4, px = x + cos(a) * r, pz = z + sin(a) * r
      if onWalk(px, pz) || Roads.onRoad(px, pz) { return false }
      if CampusGround.topMat(px, pz) == nil, let s = Surround.surfaceLo(px, pz), !Surround.softAt(px, pz), abs(s - Gardens.groundY(x, z)) < 0.8 { return false }
    }
    return true
  }
  // 걷는 면 위 줄기 -> 3 m 안 가장 가까운 걷지 않는 칸 (0.5 m 격자) 으로, 없으면 nil
  static func offWalk(_ x: Float, _ z: Float, clear: Float = 0.6) -> SIMD2<Float>? {
    func good(_ p: SIMD2<Float>) -> Bool { !onWalk(p.x, p.y) && !onWalk(p.x + clear, p.y) && !onWalk(p.x - clear, p.y) && !onWalk(p.x, p.y + clear) && !onWalk(p.x, p.y - clear) }
    let p0 = SIMD2(x, z); if good(p0) { return p0 }
    var best: SIMD2<Float>? = nil, bd = Float.infinity
    for j in -8...8 { for i in -8...8 { let q = p0 + SIMD2(Float(i), Float(j)) * 0.5, d = length(q - p0); if d <= 4, d < bd, good(q) { bd = d; best = q } } }
    return best
  }
  // 나무 자리 (trees.json 꼴 사전): 땅 높이는 캠퍼스 땅 윗면
  static var movedTrees = 0
  static func trees() -> [[String: Any]] {
    var out = [[String: Any]]()
    for g in list { for t in g.trees {
      guard var x = t["x"] as? Double, var z = t["z"] as? Double, let h = t["h"] as? Double else { continue }
      let crw = Float(t["cr"] as? Double ?? 2.5)
      guard let q = offWalk(Float(x), Float(z), clear: max(0.6, min(2.0, crw * 0.7))) else { log("정원 나무 걷는 면 위라 뺌 \(g.id) (\(x), \(z))"); continue }
      if q != SIMD2(Float(x), Float(z)) { x = Double(q.x); z = Double(q.y); movedTrees += 1 }
      let y0 = Double(groundY(Float(x), Float(z))) - 0.05
      var d: [String: Any] = ["x": x, "z": z, "y0": y0, "top": y0 + h, "cr": t["cr"] as? Double ?? 2.5]
      if let s = t["sp"] { d["sp"] = s }; if let s = t["tint"] { d["tint"] = s }
      out.append(d)
    } }
    return out
  }
  // 관목 덩이 -> 다듬은 관목 자리 (x, y, z, 반지름, 키, 색 배율). 덩이 안 푸아송 (간격 = 덩이 키 x 0.9), 크기 0.6~1.1, 가운데가 높음
  static func massShrubs() -> [(SIMD3<Float>, Float, Float, SIMD3<Float>, Bool)] {
    var out = [(SIMD3<Float>, Float, Float, SIMD3<Float>, Bool)]()
    var rng = SplitMix(s: 4242)
    let tints: [String: SIMD3<Float>] = ["dark": SIMD3(0.62, 0.72, 0.8), "mid": SIMD3(1, 1, 1), "yellow": SIMD3(1.45, 1.3, 0.55), "azalea": SIMD3(0.85, 1.05, 0.8)]
    for g in list { for m in g.masses {
      let h = Float(m["h"] as? Double ?? 1), tint = tints[m["tint"] as? String ?? "mid"] ?? SIMD3(1, 1, 1)
      let natural = (m["form"] as? String) == "natural"   // 11-21: 자연형 (안 다듬은) 관목 원형. 숲 하층 / 둑 덤불 (사진: 둥근 다듬은 둔덕이 아님)
      var pts = [SIMD2<Float>]()
      var dist: (SIMD2<Float>) -> Float   // 덩이 가운데선 / 가운데점까지 거리 (0 = 가운데, 1 = 가장자리)
      if let c = m["c"] as? [Double], let r = m["r"] as? Double {
        let C = SIMD2(Float(c[0]), Float(c[1])), R = Float(r)
        dist = { length($0 - C) / R }
        let s = h * 0.9; var y = C.y - R
        while y <= C.y + R { var x = C.x - R; while x <= C.x + R { pts.append(SIMD2(x + rng.r(-0.3, 0.3) * s, y + rng.r(-0.3, 0.3) * s)); x += s }; y += s * 0.87 }
      } else if let L = m["line"] as? [[Double]], L.count >= 2 {
        let P = L.map { SIMD2(Float($0[0]), Float($0[1])) }, W = Float(m["w"] as? Double ?? 1.5)
        dist = { q in var best = Float.infinity; for k in 0..<(P.count - 1) { let a = P[k], ab = P[k + 1] - a; let t = max(0, min(1, dot(q - a, ab) / dot(ab, ab))); best = min(best, length(q - (a + ab * t))) }; return best / (W / 2) }
        let s = h * 0.9
        for k in 0..<(P.count - 1) {
          let a = P[k], b = P[k + 1], l = length(b - a), dir = (b - a) / l, nrm = SIMD2(-dir.y, dir.x)
          var t: Float = 0
          while t < l { var o = -W / 2; while o <= W / 2 { pts.append(a + dir * (t + rng.r(-0.3, 0.3) * s) + nrm * (o + rng.r(-0.2, 0.2) * s)); o += s * 0.8 }; t += s }
        }
      } else { continue }
      for p in pts {
        let e = dist(p); if e > 1.05 { continue }
        if !GroundZones.inside(p, g.poly) || PondGarden.blocked(p, margin: 0.3) || onWalk(p.x, p.y) { continue }
        if let tm = CampusGround.topMat(p.x, p.y), ["water", "brick_walk", "paving", "asphalt", "stair", "deck", "granite", "kerb", "flag"].contains(where: { tm.contains($0) }) { continue }
        let hh = h * (1.0 - 0.35 * e * e) * rng.r(0.8, 1.1), r = h * rng.r(0.55, 0.8)
        let v = rng.r(0.88, 1.12)
        out.append((SIMD3(p.x, groundY(p.x, p.y), p.y), natural ? r * rng.r(0.75, 1.05) : r, natural ? hh * rng.r(0.8, 1.25) : hh, tint * v, natural))
      }
    } }
    return out
  }
}
