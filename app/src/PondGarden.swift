// 연못 서 / 남쪽 정원 짜임 (data/pond_garden.json, 11-21). 주 사진 VR pano11838 (짝 r49 / r50).
//  - 데크: 사진에서 잰 다각형 하나 (곧은 변), 널은 다각형에 딱 맞게 잘라 (옛 0.5 m 칸 계단 가장자리 없앰) + 옆 막이 널 (물까지) + 널 틈 밑 그늘 판
//  - 길 / 마당: 다각형 판석 (셰이더 kind 18 마른 막판석 + 이끼 줄눈). 그 칸의 타일 윗면 재질 이름을 flag_path 로 바꿔 화단 덮개 / 풀 포기 / 잔디 잎 / 정원 관목이 비켜감
//  - 의자 / 휴지통: 옛 앱 (sites/310) 블렌더 모델 glb (models/props) 를 그대로 세움
import Foundation
import simd

enum PondGarden {
  struct Deck { var id: String; var poly: [SIMD2<Float>]; var y: Float; var along: SIMD2<Float> }
  struct Path { var id: String; var poly: [SIMD2<Float>]; var kind: UInt32 }
  static var decks = [Deck](), paths = [Path](), props = [[String: Any]]()
  static var loaded = false
  static func load() {
    if loaded { return }; loaded = true
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/pond_garden.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
    func poly(_ v: Any?) -> [SIMD2<Float>] { ((v as? [[Double]]) ?? []).map { SIMD2(Float($0[0]), Float($0[1])) } }
    for k in J["decks"] as? [[String: Any]] ?? [] {
      let a = k["along"] as? [Double] ?? [0, 1]
      decks.append(Deck(id: k["id"] as? String ?? "", poly: poly(k["poly"]), y: Float(k["y"] as? Double ?? 0), along: normalize(SIMD2(Float(a[0]), Float(a[1])))))
    }
    for p in J["paths"] as? [[String: Any]] ?? [] { paths.append(Path(id: p["id"] as? String ?? "", poly: poly(p["poly"]), kind: UInt32(p["kind"] as? Int ?? 18))) }
    props = J["props"] as? [[String: Any]] ?? []
    if let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/place_props.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any] { props += PJ["props"] as? [[String: Any]] ?? [] }   // 11-22: 다른 장소 소품도 같은 길로
    for w in J["boardwalks"] as? [[String: Any]] ?? [] { if let L = w["line"] as? [[Double]], L.count >= 2 { for k in 0..<(L.count - 1) { walks.append((SIMD2(Float(L[k][0]), Float(L[k][1])), SIMD2(Float(L[k + 1][0]), Float(L[k + 1][1])), Float(w["w"] as? Double ?? 0.6))) } } }
  }
  static func segDist(_ p: SIMD2<Float>, _ P: [SIMD2<Float>]) -> Float {
    var best = Float.infinity
    for k in 0..<P.count { let a = P[k], b = P[(k + 1) % P.count], ab = b - a; let t = max(0, min(1, dot(p - a, ab) / max(dot(ab, ab), 1e-9))); best = min(best, length(p - (a + ab * t))) }
    return best
  }
  static func inDeck(_ p: SIMD2<Float>, margin: Float = 0) -> Bool { load(); return decks.contains { GroundZones.inside(p, $0.poly) || (margin > 0 && segDist(p, $0.poly) < margin) } }
  static func inPath(_ p: SIMD2<Float>, margin: Float = 0) -> Bool { load(); return paths.contains { GroundZones.inside(p, $0.poly) || (margin > 0 && segDist(p, $0.poly) < margin) } }
  // 물가 돌 / 풀 / 관목이 들어가면 안 되는 곳
  static var walks = [(SIMD2<Float>, SIMD2<Float>, Float)]()
  static func onWalk(_ p: SIMD2<Float>, margin: Float) -> Bool { walks.contains { w in let ab = w.1 - w.0; let t = max(0, min(1, dot(p - w.0, ab) / dot(ab, ab))); return length(p - (w.0 + ab * t)) < w.2 / 2 + margin } }
  static func blocked(_ p: SIMD2<Float>, margin: Float = 0) -> Bool { inDeck(p, margin: margin) || inPath(p, margin: margin) || onWalk(p, margin: margin) }

  // 타일 윗면 재질 칸 (CampusGround.surfMat) 다시 이름 짓기: 길 안 = flag_path, 데크 안 (물 아님) = deck_dark. buildSurface 뒤에 부름
  static let soft: Set<String> = ["shrub_bed", "topiary", "lawn", "forest_floor", "soil", "bare_soil", "paving", "deck_dark", "moss_conc", "paver_grey", "granite_slab_light", "paving_beige"]
  static func retagSurface() {
    load(); guard !CampusGround.surfMat.isEmpty, !(paths.isEmpty && decks.isEmpty) else { return }
    func id(_ n: String) -> Int16 { if let i = CampusGround.matNames.firstIndex(of: n) { return Int16(i) }; CampusGround.matNames.append(n); return Int16(CampusGround.matNames.count - 1) }
    let fp = id("flag_path"), dk = id("deck_dark")
    var n = 0
    for j in 0..<CampusGround.snz { for i in 0..<CampusGround.snx {
      let q = j * CampusGround.snx + i, m = CampusGround.surfMat[q]; if m < 0 { continue }
      let nm = CampusGround.matNames[Int(m)]; guard soft.contains(nm) else { continue }
      let p = SIMD2(CampusGround.sx0 + (Float(i) + 0.5) * CampusGround.sd, CampusGround.sz0 + (Float(j) + 0.5) * CampusGround.sd)
      if inDeck(p) { CampusGround.surfMat[q] = dk; n += 1 } else if inPath(p) { CampusGround.surfMat[q] = fp; n += 1 }
    } }
    log("연못 정원 칸 재질 바꿈 \(n)")
  }

  // 땅 높이 (0.5 m 칸 윗면을 겹선형으로): 길 판이 칸 계단을 따르지 않게
  static func smoothY(_ x: Float, _ z: Float) -> Float? {
    let sd = CampusGround.sd, fx = (x - CampusGround.sx0) / sd - 0.5, fz = (z - CampusGround.sz0) / sd - 0.5
    let i = Int(floor(fx)), j = Int(floor(fz)), tx = fx - Float(i), tz = fz - Float(j)
    var acc: Float = 0, w: Float = 0
    for (di, dj, ww) in [(0, 0, (1 - tx) * (1 - tz)), (1, 0, tx * (1 - tz)), (0, 1, (1 - tx) * tz), (1, 1, tx * tz)] {
      let ii = i + di, jj = j + dj
      guard ii >= 0, jj >= 0, ii < CampusGround.snx, jj < CampusGround.snz else { continue }
      let v = CampusGround.surf[jj * CampusGround.snx + ii]; if v.isNaN { continue }
      acc += v * ww; w += ww
    }
    return w > 1e-4 ? acc / w : nil
  }

  // 볼록 칸 (네모) 으로 다각형 자르기 (Sutherland-Hodgman, 자르는 쪽이 볼록이라 오목 다각형도 됨)
  static func clip(_ poly: [SIMD2<Float>], _ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float) -> [SIMD2<Float>] {
    var out = poly
    let planes: [(SIMD2<Float>) -> Float] = [{ $0.x - x0 }, { x1 - $0.x }, { $0.y - z0 }, { z1 - $0.y }]
    for f in planes {
      let inp = out; out = []; if inp.isEmpty { break }
      for k in 0..<inp.count {
        let a = inp[k], b = inp[(k + 1) % inp.count], fa = f(a), fb = f(b)
        if fa >= 0 { out.append(a) }
        if (fa >= 0) != (fb >= 0) { out.append(a + (b - a) * (fa / (fa - fb))) }
      }
    }
    return out
  }

  // 길 / 마당 판석 면: 0.4 m 칸마다 다각형을 잘라 부채꼴 삼각형, 높이 = 겹선형 땅 + 3 cm
  static func addPaths(_ B: MeshBuilder, tex: TextureLib) -> Int {
    load(); guard CampusGround.loaded, !paths.isEmpty else { return 0 }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32]()
    let c: Float = 0.4
    for pa in paths {
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for p in pa.poly { lo = min(lo, p); hi = max(hi, p) }
      var z = floor(lo.y / c) * c
      while z < hi.y {
        var x = floor(lo.x / c) * c
        while x < hi.x {
          let cp = clip(pa.poly, x, z, x + c, z + c); x += c
          if cp.count < 3 { continue }
          let cc = cp.reduce(SIMD2<Float>(0, 0), +) / Float(cp.count)
          if CampusGround.topMat(cc.x, cc.y) == "stair" { continue }   // 계단 위는 덮지 않음 (11-21: 벽 칸도 건너뛰었더니 그 칸이 구멍이라 밑 옛 땅이 밝은 줄로 보였음)
          let base = UInt32(P.count)
          for q in cp {
            var y = (smoothY(q.x, q.y) ?? Gardens.groundY(q.x, q.y)) + 0.03
            // 데크 둘레: 사진 (az180 / az270) 은 데크 끝과 판석이 거의 같은 높이 -> 데크 윗면에서 1:6 (약 9 도) 으로 내려가며 땅과 만남 (어림). 옛날엔 데크 남쪽에 0.3 m 단 + 막이 널이 검은 틈으로 보였음
            for dk in decks { let dd = GroundZones.inside(q, dk.poly) ? 0 : segDist(q, dk.poly); y = max(y, dk.y + 0.02 - dd / 6) }
            P.append(SIMD3(q.x, y, q.y)); N.append(SIMD3(0, 1, 0))
          }
          for k in 1..<(cp.count - 1) { I += [base, base + UInt32(k + 1), base + UInt32(k)] }
        }
        z += c
      }
    }
    // 가장자리 둑 (11-21 짝 r50 obl_east): 길 판이 옆 잔디보다 높은 곳 (B10 깎은 길 5.47, 데크 둘레 1:6) 은 옆면이 없어 밑이 검은 틈으로 보였음
    //  -> 변을 0.3 m 마디로, 바깥 0.45 m 땅까지 내려가는 흙 비탈 (판석 가장자리 0.02 아래에서 시작). 높이 차 3 cm 안이면 안 만듦
    var KP = [SIMD3<Float>](), KN = [SIMD3<Float>](), KI = [UInt32]()
    func pathY(_ q: SIMD2<Float>) -> Float {
      var y = (smoothY(q.x, q.y) ?? Gardens.groundY(q.x, q.y)) + 0.03
      for dk in decks { let dd = GroundZones.inside(q, dk.poly) ? 0 : segDist(q, dk.poly); y = max(y, dk.y + 0.02 - dd / 6) }
      return y
    }
    for pa in paths {
      for k in 0..<pa.poly.count {
        let a = pa.poly[k], b = pa.poly[(k + 1) % pa.poly.count], L = length(b - a); if L < 0.05 { continue }
        let u = (b - a) / L; var n = SIMD2(u.y, -u.x)
        if GroundZones.inside((a + b) / 2 + n * 0.05, pa.poly) { n = -n }
        var t: Float = 0
        while t < L {
          let t1 = min(L, t + 0.3), p0 = a + u * t, p1 = a + u * t1; t = t1
          if inPath((p0 + p1) / 2 + n * 0.1) || inDeck((p0 + p1) / 2 + n * 0.1) { continue }   // 다른 길 / 데크와 맞닿은 변
          let y0 = pathY(p0) - 0.02, y1 = pathY(p1) - 0.02, q0 = p0 + n * 0.45, q1 = p1 + n * 0.45
          let g0 = (smoothY(q0.x, q0.y) ?? y0) - 0.02, g1 = (smoothY(q1.x, q1.y) ?? y1) - 0.02
          if y0 - g0 < 0.03 && y1 - g1 < 0.03 { continue }
          let base = UInt32(KP.count), nn = normalize(SIMD3(n.x, 0.6, n.y))
          KP += [SIMD3(p0.x, y0, p0.y), SIMD3(p1.x, y1, p1.y), SIMD3(q1.x, min(g1, y1), q1.y), SIMD3(q0.x, min(g0, y0), q0.y)]; KN += [nn, nn, nn, nn]
          KI += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
      }
    }
    if !KI.isEmpty {
      var km = Material(); km.baseColor = SIMD4(0.06, 0.066, 0.036, 1); km.rough = 0.95; km.texBase = tex.index("soil"); km.flags = MatFlag.double   // 이끼 낀 흙 (어림, 짝 r50 obl_east3: 짙은 흙빛은 검은 줄로 보였음)
      let kg = B.addGeo(positions: KP, normals: KN, indices: KI, groups: [(0, KI.count, 0)])
      B.objs.append(ObjRec(geo: kg, xforms: [matrix_identity_float4x4], tints: [], mats: [km], name: "pond path bank"))
    }
    guard !I.isEmpty else { return 0 }
    // 마른 막판석: 사진 pano11838 az270 해 받은 판석 선형 밝기 = 데크 널의 1.45 배, r/g 1.15 b/g 0.82 (잼, 짝 r49 w270 화소) -> 데크 널 알베도 밝기 0.133 x 1.45
    var m = Material(); m.baseColor = SIMD4(0.215, 0.187, 0.153, 1); m.rough = 0.85; m.kind = 18; m.flags = MatFlag.double; m.texBase = tex.index("granite")
    let g = B.addGeo(positions: P, normals: N, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "pond garden flagstone"))
    return I.count / 3
  }

  // 데크: 널 (폭 0.145 + 틈 0.013) 을 다각형에 딱 맞게 자름 (널 양쪽 긴 변마다 다각형과 만나는 구간) + 옆 막이 널 + 틈 밑 그늘 판
  static func lineSpans(_ poly: [SIMD2<Float>], _ o: SIMD2<Float>, _ u: SIMD2<Float>) -> [(Float, Float)] {
    var ts = [Float]()
    for k in 0..<poly.count {
      let a = poly[k], b = poly[(k + 1) % poly.count], e = b - a
      let den = u.x * e.y - u.y * e.x; if abs(den) < 1e-9 { continue }
      let w = a - o, t = (w.x * e.y - w.y * e.x) / den, s = (w.x * u.y - w.y * u.x) / den
      if s >= 0 && s < 1 { ts.append(t) }
    }
    ts.sort(); var out = [(Float, Float)]()
    var k = 0; while k + 1 < ts.count { out.append((ts[k], ts[k + 1])); k += 2 }
    return out
  }
  static func addDecks(_ B: MeshBuilder, tex: TextureLib) -> Int {
    load(); guard !decks.isEmpty else { return 0 }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
    var n = 0
    let waterY = PondEdge.waterY
    for dk in decks {
      var rng = SplitMix(s: 1121)
      let al = dk.along, ac = SIMD2(al.y, -al.x)   // 널 긴 방향 / 가로 방향
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for p in dk.poly { let q = SIMD2(dot(p, al), dot(p, ac)); lo = min(lo, q); hi = max(hi, q) }
      let pw: Float = 0.145, gap: Float = 0.013, yt = dk.y + 0.035
      func quad(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c2: SIMD2<Float>, _ d: SIMD2<Float>, _ y: Float, _ col: SIMD3<Float>) {
        let base = UInt32(P.count), cc = packColor(col)
        for q in [a, b, c2, d] { P.append(SIMD3(q.x, y, q.y)); N.append(SIMD3(0, 1, 0)); C.append(cc) }
        I += [base, base + 2, base + 1, base, base + 3, base + 2]
      }
      var v = lo.y + 0.004
      while v < hi.y {
        // 널 두 긴 변 (v, v + pw - gap) 의 다각형 구간을 겹쳐 널 조각 범위로: 끝은 각 변에서 따로 잘라 비스듬한 변에 딱 맞음
        let o0 = ac * v, o1 = ac * (v + pw - gap)
        let s0 = lineSpans(dk.poly, o0, al), s1 = lineSpans(dk.poly, o1, al)
        for (a0, a1) in s0 {
          guard let (b0, b1) = s1.first(where: { $0.0 < a1 && $0.1 > a0 }) else { continue }
          let u0 = min(a0, b0), u1 = max(a1, b1)
          var u = u0 - rng.r(0, 1.8)
          while u < u1 {
            let L = rng.r(1.2, 2.4), e = u + L
            // 이 널 조각 [u, e] 을 두 변 구간에 맞춰 자름
            let p0 = max(u, a0), p1 = min(e, a1), q0 = max(u, b0), q1 = min(e, b1)
            if p1 - p0 > 0.03 && q1 - q0 > 0.03 {
              let col = SIMD3<Float>(0.15, 0.13, 0.115) * rng.r(0.75, 1.2) * SIMD3(1, rng.r(0.97, 1.03), rng.r(0.94, 1.06))
              quad(o0 + al * p0, o0 + al * (p1 - 0.004), o1 + al * (q1 - 0.004), o1 + al * q0, yt, col); n += 1
            }
            u = e + 0.006
          }
        }
        v += pw
      }
      // 널 틈 밑 그늘 판 (타일 / 물이 틈으로 밝게 보이지 않게): 다각형 부채꼴, 널보다 2 cm 아래
      do {
        let base = UInt32(P.count), cc = packColor(SIMD3(0.02, 0.018, 0.016))
        let cen = dk.poly.reduce(SIMD2<Float>(0, 0), +) / Float(dk.poly.count)
        P.append(SIMD3(cen.x, yt - 0.02, cen.y)); N.append(SIMD3(0, 1, 0)); C.append(cc)
        for q in dk.poly { P.append(SIMD3(q.x, yt - 0.02, q.y)); N.append(SIMD3(0, 1, 0)); C.append(cc) }
        for k in 0..<dk.poly.count { I += [base, base + 1 + UInt32((k + 1) % dk.poly.count), base + 1 + UInt32(k)] }
      }
      // 옆 막이 널: 변마다 널 위에서 물 / 땅 밑까지 세운 면 (짙은 바랜 나무)
      for k in 0..<dk.poly.count {
        let a = dk.poly[k], b = dk.poly[(k + 1) % dk.poly.count]
        let ya = min(waterY, Gardens.groundY(a.x, a.y)) - 0.05, yb = min(waterY, Gardens.groundY(b.x, b.y)) - 0.05
        let e = normalize(b - a), nn = SIMD3(e.y, 0, -e.x), cc = packColor(SIMD3(0.09, 0.08, 0.07))
        let base = UInt32(P.count)
        P += [SIMD3(a.x, yt, a.y), SIMD3(b.x, yt, b.y), SIMD3(b.x, min(yb, yt - 0.15), b.y), SIMD3(a.x, min(ya, yt - 0.15), a.y)]
        N += [nn, nn, nn, nn]; C += [cc, cc, cc, cc]
        I += [base, base + 1, base + 2, base, base + 2, base + 3]
      }
    }
    guard !I.isEmpty else { return 0 }
    var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.8; m.texBase = tex.index("track"); m.flags = MatFlag.vcol | MatFlag.double
    let geo = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "pond deck planks"))
    return n
  }

  // 상자 하나 (가운데 c, 축 ex / ey / ez 반길이 곱 포함) -> 꼭짓점 24 개 (면마다 법선), 색 하나
  static func box(_ P: inout [SIMD3<Float>], _ N: inout [SIMD3<Float>], _ C: inout [UInt32], _ I: inout [UInt32], c: SIMD3<Float>, ex: SIMD3<Float>, ey: SIMD3<Float>, ez: SIMD3<Float>, col: SIMD3<Float>) {
    let cc = packColor(col)
    let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [(ey, ex, ez), (-ey, ez, ex), (ex, ez, ey), (-ex, ey, ez), (ez, ey, ex), (-ez, ex, ey)]
    for (n, u, v) in faces {
      let base = UInt32(P.count), o: SIMD3<Float> = c + n, nn: SIMD3<Float> = normalize(n)
      let q0: SIMD3<Float> = o - u - v, q1: SIMD3<Float> = o + u - v, q2: SIMD3<Float> = o + u + v, q3: SIMD3<Float> = o - u + v
      for q in [q0, q1, q2, q3] { P.append(q); N.append(nn); C.append(cc) }
      if dot(cross(u, v), n) > 0 { I += [base, base + 1, base + 2, base, base + 2, base + 3] } else { I += [base, base + 2, base + 1, base, base + 3, base + 2] }
    }
  }
  // 갈대 사이 좁은 널길 (data/pond_garden.json boardwalks): 가로 널 (폭 0.12, 틈 1.5 cm, 두께 3 cm) 두 장선 위, 땅 + h. 바랜 회색 나무 (널마다 밝기 흔들림)
  //  + 안내판 / 팻말 (signs): 기둥 (각재 7 cm) + 판
  static func addWalksSigns(_ B: MeshBuilder, tex: TextureLib) -> (Int, Int) {
    load()
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/pond_garden.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (0, 0) }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
    var rng = SplitMix(s: 2211), nb = 0, ns = 0
    for w in J["boardwalks"] as? [[String: Any]] ?? [] {
      guard let L = w["line"] as? [[Double]], L.count >= 2 else { continue }
      let W = Float(w["w"] as? Double ?? 0.6), H = Float(w["h"] as? Double ?? 0.1)
      for k in 0..<(L.count - 1) {
        let a = SIMD2(Float(L[k][0]), Float(L[k][1])), b = SIMD2(Float(L[k + 1][0]), Float(L[k + 1][1]))
        let len = length(b - a), u = (b - a) / len, n2 = SIMD2(-u.y, u.x)
        let U3 = SIMD3(u.x, 0, u.y), N3 = SIMD3(n2.x, 0, n2.y)
        // 널길 높이 = 두 끝 땅 높이를 곧게 잇기 (사진: 한 줄로 곧은 회색 띠. 널마다 땅을 따르면 갈대 둔덕에서 디딤돌처럼 끊겼음)
        var yA = Gardens.groundY(a.x, a.y), yB = Gardens.groundY(b.x, b.y)
        for f in stride(from: Float(0.1), through: 0.9, by: 0.1) { let q = a + (b - a) * f; let gy = Gardens.groundY(q.x, q.y); let ly = yA + (yB - yA) * f; if gy > ly { yA += gy - ly; yB += gy - ly } }
        // 장선 둘 (5 x 8 cm), 땅에 묻힘
        for side: Float in [-1, 1] {
          var t: Float = 0
          while t < len { let t1 = min(len, t + 1.0), m = a + u * ((t + t1) / 2) + n2 * (side * W * 0.32); let y = Gardens.groundY(m.x, m.y)
            let _ = y; let yl = yA + (yB - yA) * ((t + t1) / 2 / len); box(&P, &N, &C, &I, c: SIMD3(m.x, yl + H - 0.07, m.y), ex: U3 * ((t1 - t) / 2), ey: SIMD3(0, 0.04, 0), ez: N3 * 0.025, col: SIMD3(0.05, 0.045, 0.04)); t = t1 }
        }
        var t: Float = 0.03
        while t + 0.12 < len {
          let m = a + u * (t + 0.06), y = yA + (yB - yA) * ((t + 0.06) / len), g = rng.r(0.8, 1.2)
          let jit = rng.r(-0.02, 0.02)
          box(&P, &N, &C, &I, c: SIMD3(m.x + n2.x * jit, y + H - 0.015, m.y + n2.y * jit), ex: U3 * 0.06, ey: SIMD3(0, 0.015, 0), ez: N3 * (W / 2), col: SIMD3(0.13, 0.125, 0.115) * g)
          t += 0.12 + 0.015; nb += 1
        }
      }
    }
    for sg in J["signs"] as? [[String: Any]] ?? [] {
      guard let po = sg["posts"] as? [[Double]], let bd = sg["board"] as? [Double], !po.isEmpty else { continue }
      let pts = po.map { SIMD2(Float($0[0]), Float($0[1])) }, top = Float(sg["top"] as? Double ?? 0.8), white = sg["white"] as? Bool ?? false
      let cen = pts.reduce(SIMD2<Float>(0, 0), +) / Float(pts.count), y0 = Gardens.groundY(cen.x, cen.y)
      let ax = pts.count > 1 ? normalize(pts[1] - pts[0]) : SIMD2<Float>(1, 0), fn = SIMD2(-ax.y, ax.x)
      let wood = SIMD3<Float>(0.06, 0.04, 0.028)
      for p in pts { let y = Gardens.groundY(p.x, p.y); box(&P, &N, &C, &I, c: SIMD3(p.x, (y + y0 + top - 0.05) / 2 - 0.1, p.y), ex: SIMD3(0.035, 0, 0), ey: SIMD3(0, (y0 + top - 0.05 - y + 0.2) / 2, 0), ez: SIMD3(0, 0, 0.035), col: white ? SIMD3(0.5, 0.5, 0.48) : wood) }
      let tl = Float(sg["tilt"] as? Double ?? 0) * .pi / 180
      let ey = SIMD3<Float>(0, cos(tl), 0) + SIMD3(fn.x, 0, fn.y) * sin(tl), ez = SIMD3(fn.x, 0, fn.y) * cos(tl) - SIMD3(0, sin(tl), 0)
      let bh = Float(bd[1])
      box(&P, &N, &C, &I, c: SIMD3(cen.x, y0 + top - bh / 2, cen.y) + ez * 0.04, ex: SIMD3(ax.x, 0, ax.y) * Float(bd[0] / 2), ey: ey * (bh / 2), ez: ez * Float(bd[2] / 2), col: white ? SIMD3(0.62, 0.62, 0.6) : wood * 1.3)
      ns += 1
    }
    guard !I.isEmpty else { return (0, 0) }
    var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.8; m.texBase = tex.index("track"); m.flags = MatFlag.vcol | MatFlag.double
    let g = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "pond walk + signs"))
    return (nb, ns)
  }

  // 장소 자연석 바위 (data/place_props.json rocks, 11-22 pano11757): PondEdge 막돌 원형 셋을 사진에서 잰 폭 / 키 / 깊이로 늘림. 밑 약 1/4 묻힘
  static func addRocks(_ B: MeshBuilder, tex: TextureLib) -> Int {
    guard let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/place_props.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let R = PJ["rocks"] as? [[String: Any]], !R.isEmpty else { return 0 }
    // 11-22 판 b: 연못 막돌 원형 (2 번 쪼갠 이십면체 + 부드러운 혹) 은 매끈한 공으로 보였음 (사진 = 깬 면이 큰 모난 조경석).
    //  -> 안 쪼갠 이십면체 꼭짓점을 0.55~1.3 으로 크게 흔들고, 한 면 한 법선 (평평한 깬 면), 윗면은 조금 눌러 평평하게
    // 11-25 (옥상 주차장 판 az180 / az225, 사용자 "실사 무조건 실사"): 이십면체 20 면은 피라미드 / 세모로 보였음. 사진 조경석 = 세워 놓은 모난 덩이,
    //  넓고 평평한 깬 면 몇 + 둥글게 닳은 모서리. -> 둥근 상자 (초타원체 지수 5, 면마다 8x8 칸) 를 무작위 평면 5~6 장으로 깎아 (평면 밖 꼭짓점을 평면에 붙임) 평평한 깬 면,
    //  꼭짓점 법선은 같은 자리 꼭짓점끼리 평균 (모서리 둥긂), 깬 면 안은 평평
    func angular(_ seed: UInt64) -> ([SIMD3<Float>], [SIMD3<Float>], [UInt32]) {
      var rng = SplitMix(s: seed); let G = 8, ex: Float = 5
      func f(_ t: Float) -> Float { (t < 0 ? -1 : 1) * pow(abs(t), 2 / ex) }
      var cuts = [(SIMD3<Float>, Float)]()
      for k in 0..<6 {
        let th = rng.r(0, 2 * .pi), up = k < 2 ? rng.r(0.5, 0.95) : rng.r(-0.1, 0.45)
        cuts.append((normalize(SIMD3(cos(th) * (1 - up * up).squareRoot(), up, sin(th) * (1 - up * up).squareRoot())), rng.r(0.6, 0.85)))
      }
      var P = [SIMD3<Float>](), I = [UInt32]()
      let axes: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [(SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)), (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)), (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)), (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)), (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0))]
      for (n0, a, b) in axes {
        let base = UInt32(P.count)
        for j in 0...G { for i in 0...G {
          let u = Float(i) / Float(G) * 2 - 1, v = Float(j) / Float(G) * 2 - 1
          var q = normalize(n0 + a * u + b * v); q = SIMD3(f(q.x), f(q.y), f(q.z))
          for (cn, cd) in cuts { let e = dot(q, cn) - cd; if e > 0 { q -= cn * e } }
          q *= rng.r(0.985, 1.015)
          P.append(SIMD3(q.x, -0.35 + (q.y + 1) * 0.6, q.z))
        } }
        for j in 0..<G { for i in 0..<G {
          let a0 = base + UInt32(j * (G + 1) + i), a1 = a0 + 1, b0 = a0 + UInt32(G + 1), b1 = b0 + 1
          I += [a0, a1, b1, a0, b1, b0]
        } }
      }
      // 바깥 향하게 감기 맞춤 + 같은 자리 꼭짓점 법선 평균
      var N = [SIMD3<Float>](repeating: .zero, count: P.count); let cen = SIMD3<Float>(0, 0.25, 0)
      var t = 0
      while t + 2 < I.count {
        var n = cross(P[Int(I[t + 1])] - P[Int(I[t])], P[Int(I[t + 2])] - P[Int(I[t])])
        if dot(n, (P[Int(I[t])] + P[Int(I[t + 1])] + P[Int(I[t + 2])]) / 3 - cen) < 0 { I.swapAt(t + 1, t + 2); n = -n }
        for q in t..<(t + 3) { N[Int(I[q])] += n }
        t += 3
      }
      var acc = [SIMD3<Int32>: SIMD3<Float>]()
      func key(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x * 500).rounded()), Int32((p.y * 500).rounded()), Int32((p.z * 500).rounded())) }
      for (k, p) in P.enumerated() { acc[key(p), default: .zero] += N[k] }
      for k in P.indices { N[k] = normalize(acc[key(P[k])]! + SIMD3(0, 1e-6, 0)) }
      return (P, N, I)
    }
    let NP = 6   // 12-02: 원형 3 -> 6 (바위 정원 8 개 넘게 놓으니 같은 꼴이 눈에 띔)
    var geos = [Int](); for k in 0..<NP { let (p, n, f) = angular(UInt64(3100 + k)); geos.append(B.addGeo(positions: p, normals: n, indices: f, groups: [(0, f.count, 0)])) }
    var xf = [[simd_float4x4]](repeating: [], count: NP), tn = [[UInt32]](repeating: [], count: NP)
    for (i, r) in R.enumerated() {
      guard let x = r["x"] as? Double, let z = r["z"] as? Double else { continue }
      let w = Float(r["w"] as? Double ?? 1), h = Float(r["h"] as? Double ?? 0.8), d = Float(r["d"] as? Double ?? 1), X = Float(x), Z = Float(z)
      let sy = h / 0.8
      var M = simd_float4x4(simd_quatf(angle: Float(r["yaw"] as? Double ?? 0) * .pi / 180, axis: SIMD3(0, 1, 0))) * simd_float4x4(diagonal: SIMD4(w / 2, sy, d / 2, 1))
      M.columns.3 = SIMD4(X, Gardens.groundY(X, Z) + h - 0.85 * sy, Z, 1)   // 12-02: 땅 위 보이는 키 = h (원형 위 끝 0.85 x sy). 전엔 + 0.12 sy 라 1.21 h 로 솟아 바위가 이빨처럼 곧추섬 (pano11757 az115 / az240, 사진 = 반쯤 묻힌 낮은 바위)
      xf[i % NP].append(M); let g: Float = [0.95, 1.05, 0.9, 1.1][i % 4]; tn[i % NP].append(packColor(SIMD3(g, g * 0.98, g * 0.94)))
    }
    var m = Material(); m.baseColor = SIMD4(0.14, 0.148, 0.145, 1); m.rough = 0.8; m.texBase = tex.index("rockphoto")   /* 12-02 pano11757 az180: 해 받은 바위 윗면 / 아스팔트 선형 0.96, 색 비 아스팔트보다 덜 붉음 (r 0.90) -> 렌더 아스팔트 0.159 기준 찬 회색 (전 0.17 0.155 0.145 = 붉은 회갈) */   // 11-25: 사진에서 자른 조경석 결 (pano11757 az225, tools/photo_tex.py) — 짙은 회갈 + 분홍 / 흰 맥
    var n = 0
    for k in 0..<NP where !xf[k].isEmpty { B.objs.append(ObjRec(geo: geos[k], xforms: xf[k], tints: tn[k], mats: [m], name: "place rocks \(k)")); n += xf[k].count }
    return n
  }

  // 의자 / 휴지통: sites/310 models/props/<model>_l0.glb. tone = dark (짙은 칠 나무, 사진 az180 가운데 / az270 의자) / wood (밝은 갈색 나무, az180 왼쪽 의자)
  static func addProps(_ B: MeshBuilder, tex: TextureLib) -> Int {
    load(); var cache = [String: GLBModels.Model](), n = 0
    let S = CG_ROOT + "/sites/310/live/site/models/props/"
    for p in props {
      guard let k = p["model"] as? String, let x = p["x"] as? Double, let z = p["z"] as? Double else { continue }
      if cache[k] == nil { cache[k] = GLBModels.load(URL(fileURLWithPath: S + k + "_l0.glb")) }
      guard let m = cache[k] else { log("연못 정원 소품 모델 없음 \(k)"); continue }
      let id = p["id"] as? String ?? k, X = Float(x), Z = Float(z)
      switch p["tone"] as? String {
      case "dark": GLBModels.matFix[id] = ["bench_wood": [0.035, 0.032, 0.03]]
      case "wood": GLBModels.matFix[id] = ["bench_wood": [0.16, 0.085, 0.045]]
      default: break
      }
      if let mf = p["mat_fix"] as? [String: [Double]] { var f = GLBModels.matFix[id] ?? [:]; for (k2, v) in mf { f[k2] = v }; GLBModels.matFix[id] = f }   // 12-02: 재질 이름별 색 (사진, 예: 볼록 거울 붉은 기둥 / 주황 뒤판)
      let y = inPath(SIMD2(X, Z)) ? (smoothY(X, Z) ?? Gardens.groundY(X, Z)) + 0.03 : Gardens.groundY(X, Z)
      var M = simd_float4x4(simd_quatf(angle: Float(p["yaw"] as? Double ?? 0) * .pi / 180, axis: SIMD3(0, 1, 0)))
      let sc = Float(p["scale"] as? Double ?? 1); M = M * simd_float4x4(diagonal: SIMD4(sc, sc, sc, 1))
      M.columns.3 = SIMD4(X, y, Z, 1)
      GLBModels.place(B, m, M, name: "pond prop|\(id)", tex: tex); n += 1
    }
    return n
  }
}
