// 연못 물가 (청룡 연못, 주 사진 VR pano11838 고친 자세): 물가선을 따라 막돌 + 둑의 풀 포기.
//  사진 (11-18 밤, 짝 r27 bankN / bankW): 북쪽 물가는 물 높이에 회갈색 막돌 (폭 0.3~0.6 m, 물 위 0.2~0.35 m) 이 거의 끊김 없이 줄지음,
//  그 위 둑 0.3~2.5 m 띠는 노란 기운 풀 / 사초 포기 (키 0.4~0.9 m, 잎 끝이 휨), 그 뒤에 둥근 관목과 반송. 서쪽 데크 앞은 돌 없음 (잼: 보임 / 어림: 크기)
//  물가선 = 캠퍼스 땅 타일 'water' 삼각형의 테두리 변 (한 삼각형만 쓰는 변), 물 높이 4.91
import Foundation
import simd

enum PondEdge {
  static var edges = [(SIMD2<Float>, SIMD2<Float>)]()
  static var waterY: Float = 4.91

  static func load() {
    guard edges.isEmpty else { return }
    struct EK: Hashable { var a: SIMD2<Int32>; var b: SIMD2<Int32> }
    var cnt = [EK: (Int, SIMD2<Float>, SIMD2<Float>)]()
    func q(_ p: SIMD3<Float>) -> SIMD2<Int32> { SIMD2(Int32((p.x * 100).rounded()), Int32((p.z * 100).rounded())) }
    for g in CampusGround.groups where g.mat == "water" {
      var k = 0
      while k + 2 < g.I.count {
        let t = [g.P[Int(g.I[k])], g.P[Int(g.I[k + 1])], g.P[Int(g.I[k + 2])]]; k += 3
        waterY = t[0].y
        for e in 0..<3 {
          let a = t[e], b = t[(e + 1) % 3], qa = q(a), qb = q(b)
          let key = (qa.x, qa.y) < (qb.x, qb.y) ? EK(a: qa, b: qb) : EK(a: qb, b: qa)
          if let v = cnt[key] { cnt[key] = (v.0 + 1, v.1, v.2) } else { cnt[key] = (1, SIMD2(a.x, a.z), SIMD2(b.x, b.z)) }
        }
      }
    }
    edges = cnt.values.filter { $0.0 == 1 }.map { ($0.1, $0.2) }.sorted { ($0.0.x, $0.0.y, $0.1.x, $0.1.y) < ($1.0.x, $1.0.y, $1.1.x, $1.1.y) }   // 사전 순서는 실행마다 다름 -> 정렬 (돌 / 풀 / 데크 결과 고정)
  }
  // 물가선까지 거리
  static func dist(_ x: Float, _ z: Float) -> Float {
    var best = Float.infinity
    let p = SIMD2(x, z)
    for (a, b) in edges {
      let ab = b - a, l2 = dot(ab, ab); if l2 < 1e-8 { continue }
      let t = max(0, min(1, dot(p - a, ab) / l2)); best = min(best, length(p - (a + ab * t)))
    }
    return best
  }
  static func inWater(_ x: Float, _ z: Float) -> Bool { CampusGround.topMat(x, z) == "water" }

  // 막돌 원형: 늘인 정이십면체를 두 번 나누고 낮은 주파수로 흔듦 (반지름 1)
  static func rockProto(seed: UInt64) -> ([SIMD3<Float>], [SIMD3<Float>], [UInt32]) {
    var rng = SplitMix(s: seed)
    let t: Float = (1 + sqrt(5)) / 2
    var V: [SIMD3<Float>] = [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t), (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)].map { normalize(SIMD3<Float>($0.0, $0.1, $0.2)) }
    var F: [UInt32] = [0,11,5, 0,5,1, 0,1,7, 0,7,10, 0,10,11, 1,5,9, 5,11,4, 11,10,2, 10,7,6, 7,1,8, 3,9,4, 3,4,2, 3,2,6, 3,6,8, 3,8,9, 4,9,5, 2,4,11, 6,2,10, 8,6,7, 9,8,1]
    for _ in 0..<2 {
      var mid = [UInt64: UInt32](), NF = [UInt32]()
      func m(_ a: UInt32, _ b: UInt32) -> UInt32 { let k = UInt64(min(a, b)) << 32 | UInt64(max(a, b)); if let v = mid[k] { return v }; V.append(normalize(V[Int(a)] + V[Int(b)])); mid[k] = UInt32(V.count - 1); return mid[k]! }
      var i = 0
      while i < F.count { let a = F[i], b = F[i + 1], c = F[i + 2]; let ab = m(a, b), bc = m(b, c), ca = m(c, a); NF += [a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]; i += 3 }
      F = NF
    }
    var bumps = [(SIMD3<Float>, Float)]()
    for _ in 0..<9 { bumps.append((normalize(SIMD3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1))), rng.r(-0.35, 0.3))) }
    let P = V.map { v -> SIMD3<Float> in
      var s: Float = 1; for (d, a) in bumps { s += a * pow(max(0, dot(v, d)), 2) }   // 모난 막돌 (깬 면)
      var p = v * s; p.y *= 0.6; if p.y < -0.3 { p.y = -0.3 - (p.y + 0.3) * 0.2 }   // 납작하고 밑은 평평 (묻힘)
      return p
    }
    var N = [SIMD3<Float>](repeating: .zero, count: P.count); var i = 0
    while i < F.count { let a = Int(F[i]), b = Int(F[i + 1]), c = Int(F[i + 2]); let n = cross(P[b] - P[a], P[c] - P[a]); N[a] += n; N[b] += n; N[c] += n; i += 3 }
    return (P, N.map { normalize($0) }, F)
  }

  // 풀 / 사초 포기 원형: 밑에서 퍼지는 잎날 140 장, 키 1 (0.4~1.0), 끝이 휨. 잎날 = 3 마디 띠
  static func tuftProto(seed: UInt64) -> ([SIMD3<Float>], [SIMD3<Float>], [UInt32], [UInt32]) {
    var rng = SplitMix(s: seed)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
    for _ in 0..<140 {
      let a = rng.r(0, 2 * .pi), lean = rng.r(0.1, 0.75), h = rng.r(0.4, 1.0)
      let dir = SIMD3<Float>(cos(a), 0, sin(a)), base = SIMD3<Float>(rng.r(-0.08, 0.08), 0, rng.r(-0.08, 0.08))
      let side = SIMD3<Float>(-sin(a), 0, cos(a)), w0: Float = rng.r(0.006, 0.012)
      // 색: 밑은 초록, 끝은 노란 마른 빛 (사진 9 월, 어림)
      let g = rng.r(0.75, 1.25), dry = rng.r(0, 1)
      let cb = SIMD3<Float>(0.055, 0.085, 0.022) * g, ct = mix(SIMD3<Float>(0.09, 0.11, 0.03), SIMD3<Float>(0.22, 0.19, 0.08), t: dry * dry) * g
      var pts = [SIMD3<Float>]()
      for s in 0...3 {
        let t = Float(s) / 3
        let bend = lean * t * t * 1.2
        pts.append(base + dir * (lean * 0.35 * t + bend * 0.5) * h + SIMD3(0, h * (t - bend * 0.25 * t), 0))
      }
      let b0 = UInt32(P.count)
      for s in 0...3 {
        let t = Float(s) / 3, w = w0 * (1 - t * 0.85)
        let tg = normalize(pts[min(3, s + 1)] - pts[max(0, s - 1)]), n = normalize(cross(side, tg))
        let col = packColor(mix(cb, ct, t: t))
        P += [pts[s] - side * w, pts[s] + side * w]; N += [n, n]; C += [col, col]
      }
      for s in 0..<3 { let a0 = b0 + UInt32(s * 2); I += [a0, a0 + 1, a0 + 3, a0, a0 + 3, a0 + 2] }
    }
    return (P, N, I, C)
  }

  // 11-20 맑은 연못 바닥 (짝 r49 pano11838 az90: 맑은 얕은 물 너머 막판석 바닥 + 밝은 줄눈이 또렷이 보임, 렌더는 불투명 녹황 면이었음).
  //  바닥 = 물 칸을 0.1 m 격자로 덮은 면, 깊이 = 물가선에서 0.08 m + 거리 x 0.35, 최대 0.45 m (어림: 사진 가운데까지 판석이 보이고 조각상 받침이 얕음).
  //  물 밖 0.5 m 까지는 물 높이 -0.03 (둑 타일 밑에 숨어 물가 틈을 막음). 무늬는 셰이더 kind 17 (막판석 + 줄눈 + 물때)
  static func addBottom(_ B: MeshBuilder) -> Int {
    guard !edges.isEmpty else { return 0 }
    var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
    for (a, b) in edges { lo = simd_min(lo, simd_min(a, b)); hi = simd_max(hi, simd_max(a, b)) }
    lo -= 0.6; hi += 0.6
    let st: Float = 0.1, nx = Int((hi.x - lo.x) / st) + 1, nz = Int((hi.y - lo.y) / st) + 1
    var sd = [Float](repeating: -9, count: nx * nz)
    // 물가선 거리: 칸 0.5 m 공간 해시로 가까운 변만
    var hash = [SIMD2<Int32>: [Int]]()
    for (k, (a, b)) in edges.enumerated() {
      let l = simd_min(a, b) - 1.2, h = simd_max(a, b) + 1.2
      for gx in Int32(floor(l.x / 0.5))...Int32(floor(h.x / 0.5)) { for gz in Int32(floor(l.y / 0.5))...Int32(floor(h.y / 0.5)) { hash[SIMD2(gx, gz), default: []].append(k) } }
    }
    for j in 0..<nz { for i in 0..<nx {
      let x = lo.x + Float(i) * st, z = lo.y + Float(j) * st
      var d: Float = 1.2
      if let L = hash[SIMD2(Int32(floor(x / 0.5)), Int32(floor(z / 0.5)))] { for k in L { let (a, b) = edges[k]; let ab = b - a, l2 = dot(ab, ab); if l2 < 1e-8 { continue }; let t = max(0, min(1, dot(SIMD2(x, z) - a, ab) / l2)); d = min(d, length(SIMD2(x, z) - (a + ab * t))) } }
      sd[j * nx + i] = inWater(x, z) ? d : -d
    } }
    func y(_ s: Float) -> Float { s <= 0 ? waterY - 0.03 : waterY - min(0.45, 0.08 + s * 0.35) }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32]()
    var idx = [Int32](repeating: -1, count: nx * nz)
    func v(_ i: Int, _ j: Int) -> UInt32 {
      let k = j * nx + i; if idx[k] >= 0 { return UInt32(idx[k]) }
      let s = sd[k], x = lo.x + Float(i) * st, z = lo.y + Float(j) * st
      let sx = sd[j * nx + min(nx - 1, i + 1)] - sd[j * nx + max(0, i - 1)], sz = sd[min(nz - 1, j + 1) * nx + i] - sd[max(0, j - 1) * nx + i]
      let dy: Float = s > 0 && s < 1.06 ? -0.35 : 0
      idx[k] = Int32(P.count); P.append(SIMD3(x, y(s), z)); N.append(normalize(SIMD3(-dy * sx / (2 * st), 1, -dy * sz / (2 * st)))); return UInt32(idx[k])
    }
    for j in 0..<(nz - 1) { for i in 0..<(nx - 1) {
      if max(sd[j * nx + i], sd[j * nx + i + 1], sd[(j + 1) * nx + i], sd[(j + 1) * nx + i + 1]) < -0.5 { continue }
      let a = v(i, j), b = v(i + 1, j), c = v(i + 1, j + 1), d = v(i, j + 1)
      I += [a, c, b, a, d, c]
    } }
    var m = Material(); m.baseColor = SIMD4(0.10, 0.088, 0.06, 1); m.rough = 0.9; m.kind = 17   // 막판석 (화강 / 사암 계열 밝은 황회, 사진 물 너머 색에서 물 색을 뺀 어림)
    let g = B.addGeo(positions: P, normals: N, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "pond bottom"))
    return I.count / 3
  }

  static func add(_ B: MeshBuilder, tex: TextureLib) -> (Int, Int) {
    guard CampusGround.loaded else { return (0, 0) }
    load()
    guard !edges.isEmpty else { return (0, 0) }
    var rng = SplitMix(s: 5150)
    // 1) 막돌: 물가선을 따라 0.42 m 마다, 바깥 (물 밖) 0.05 m. 바깥이 데크 / 계단 / 포장이면 건너뜀
    let NR = 5
    var rgeo = [Int]()
    for k in 0..<NR { let (p, n, f) = rockProto(seed: UInt64(900 + k)); rgeo.append(B.addGeo(positions: p, normals: n, indices: f, groups: [(0, f.count, 0)])) }
    var rx = [[simd_float4x4]](repeating: [], count: NR), rt = [[UInt32]](repeating: [], count: NR)
    var nRock = 0
    for (a, b) in edges {
      let L = length(b - a); if L < 0.01 { continue }
      let u = (b - a) / L; var nrm = SIMD2(-u.y, u.x)
      let mid = (a + b) / 2
      if inWater(mid.x + nrm.x * 0.3, mid.y + nrm.y * 0.3) { nrm = -nrm }   // 바깥 = 물 아님
      var t: Float = rng.r(0, 0.2)
      while t < L {
        let p = a + u * t + nrm * rng.r(-0.02, 0.12)
        let out = p + nrm * 0.4
        let om = CampusGround.topMat(out.x, out.y) ?? ""
        if om.hasPrefix("deck") || om == "stair" || om.contains("paving") || om.contains("brick") || om.contains("granite") { t += 0.42; continue }
        // 데크 둘레 6 m 는 갈대 물가 (사진 bankW, 돌 안 보임): 데크 칸이 4 m 안에 있으면 건너뜀
        var nearDeck = false
        for dx in stride(from: Float(-4), through: 4, by: 1) { for dz in stride(from: Float(-4), through: 4, by: 1) where (CampusGround.topMat(p.x + dx, p.y + dz) ?? "").hasPrefix("deck") { nearDeck = true } }
        if nearDeck || PondGarden.blocked(p, margin: 0.4) { t += 0.42; continue }
        // 11-20 짝 r49 (사용자 "막 배치한 느낌"): 같은 크기 돌이 물 위에 고르게 줄지은 목걸이 꼴이었음. 사진 (pano11838 az0 / az90) 은 물가 돌이 거의 물에 잠기고
        //  풀 / 사초가 덮어 드문드문 윗면만 보임 -> 크고 납작한 돌 (0.18~0.45) 을 물 높이 밑으로 묻고 (윗면 0~6 cm 위), 간격 흔들림 + 빈 자리 30 %
        let sz = rng.r(0.18, 0.45), k = Int(rng.next() % UInt64(NR))
        var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0))) * simd_float4x4(simd_quatf(angle: rng.r(-0.35, 0.35), axis: SIMD3(1, 0, 0)))
        M = M * simd_float4x4(diagonal: SIMD4(sz * rng.r(0.9, 1.4), sz * rng.r(0.8, 1.15), sz, 1))
        M.columns.3 = SIMD4(p.x, waterY - sz * rng.r(0.35, 0.6), p.y, 1)
        rx[k].append(M)
        let gk = rng.r(0.6, 1.25), wm = rng.r(-0.05, 0.12)
        rt[k].append(packColor(SIMD3(gk * (1 + wm), gk, gk * (1 - wm))))
        nRock += 1
        t += sz * rng.r(1.0, 2.4) + (rng.f() < 0.3 ? rng.r(0.4, 1.6) : 0)   // 빈 자리 (풀이 물에 닿음)
      }
    }
    // 막돌 색: 사진 북쪽 물가 해 받은 돌 sRGB 약 175,165,145 -> 선형 알베도 약 0.27 (둘레 풀 밝기 비, 어림), 아래쪽은 물때로 짙음 (안 넣음)
    var rock = Material(); rock.baseColor = SIMD4(0.17, 0.148, 0.108, 1)   // r27 첫 판 0.26 은 흰 조약돌로 보였음: 사진 돌은 풀보다 조금 밝은 회갈색 + 물때; rock.rough = 0.92; rock.texBase = tex.index("granite")
    for k in 0..<NR where !rx[k].isEmpty { B.objs.append(ObjRec(geo: rgeo[k], xforms: rx[k], tints: rt[k], mats: [rock], name: "pond rock \(k)")) }
    // 2) 풀 포기: 물가선 바깥 0.25~2.5 m, 0.32 m 흔든 격자, 윗면이 화단 / 잔디 / 흙
    let NT = 4
    var tgeo = [Int]()
    for k in 0..<NT { let (p, n, f, c) = tuftProto(seed: UInt64(1300 + k)); tgeo.append(B.addGeo(positions: p, normals: n, colors: c, indices: f, groups: [(0, f.count, 0)])) }
    var tx = [[simd_float4x4]](repeating: [], count: NT)
    var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
    for (a, b) in edges { lo = min(lo, min(a, b)); hi = max(hi, max(a, b)) }
    lo -= 3; hi += 3
    let soft: Set<String> = ["shrub_bed", "lawn", "soil", "bare_soil", "forest_floor", "topiary"]
    var nTuft = 0
    var z = lo.y
    while z < hi.y {
      var x = lo.x
      while x < hi.x {
        let px = x + rng.r(-0.13, 0.13), pz = z + rng.r(-0.13, 0.13)
        x += 0.32
        guard let m = CampusGround.topMat(px, pz), soft.contains(m), !PondGarden.blocked(SIMD2(px, pz), margin: 0.2) else { continue }
        let d = dist(px, pz); if d < 0.12 || d > 2.5 { continue }
        if rng.f() < (d - 0.25) / 2.25 * 0.45 { continue }   // 물가에서 멀수록 성김
        let h = rng.r(0.55, 1.0) * (1.05 - 0.25 * d / 2.5)
        var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0)))
        M = M * simd_float4x4(diagonal: SIMD4(h * rng.r(0.8, 1.2), h, h * rng.r(0.8, 1.2), 1))
        M.columns.3 = SIMD4(px, Campus.height(Campus.ground!, px, pz) - 0.02, pz, 1)
        tx[Int(rng.next() % UInt64(NT))].append(M); nTuft += 1
      }
      z += 0.32
    }
    // 물가 끝 사초 (11-20): 물가선 바로 바깥 0.03~0.25 m 에 0.2~0.35 m 마다 포기, 물 쪽으로 0.25~0.6 rad 기울여 물 위로 늘어짐 (사진 az0 / az90: 둑 풀이 물을 덮어 물가선이 안 보임). 데크 / 계단 / 포장 앞은 건너뜀
    for (a, b) in edges {
      let L = length(b - a); if L < 0.01 { continue }
      let u = (b - a) / L; var nrm = SIMD2(-u.y, u.x)
      let mid = (a + b) / 2
      if inWater(mid.x + nrm.x * 0.3, mid.y + nrm.y * 0.3) { nrm = -nrm }
      var t: Float = rng.r(0, 0.2)
      while t < L {
        let p = a + u * t + nrm * rng.r(0.03, 0.25); t += rng.r(0.2, 0.35)
        let om = CampusGround.topMat(p.x + nrm.x * 0.3, p.y + nrm.y * 0.3) ?? ""
        if om.hasPrefix("deck") || om == "stair" || om.contains("paving") || om.contains("brick") || om.contains("granite") || PondGarden.blocked(p, margin: 0.25) { continue }
        let h = rng.r(0.5, 1.0)
        let axis = SIMD3<Float>(u.x, 0, u.y), tilt = rng.r(0.25, 0.6)
        var M = simd_float4x4(simd_quatf(angle: tilt, axis: axis))
        if M.columns.1.x * nrm.x + M.columns.1.z * nrm.y > 0 { M = simd_float4x4(simd_quatf(angle: -tilt, axis: axis)) }   // 물 쪽 (바깥 반대) 으로
        M = M * simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0))) * simd_float4x4(diagonal: SIMD4(h * rng.r(0.9, 1.3), h, h * rng.r(0.9, 1.3), 1))
        M.columns.3 = SIMD4(p.x, max(waterY, Campus.height(Campus.ground!, p.x, p.y)) - 0.02, p.y, 1)
        tx[Int(rng.next() % UInt64(NT))].append(M); nTuft += 1
      }
    }
    var leaf = Material(); leaf.baseColor = SIMD4(1, 1, 1, 1); leaf.rough = 0.6; leaf.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    for k in 0..<NT where !tx[k].isEmpty { B.objs.append(ObjRec(geo: tgeo[k], xforms: tx[k], tints: [], mats: [leaf], name: "pond tuft \(k)")) }
    return (nRock, nTuft)
  }

  // 데크 널 (사진 pano11838 bankW: 회갈색 널 폭 약 0.14 m + 1~1.5 cm 틈, 널은 물가선에 수직, 이음이 엇갈림 — 잼: 보임 / 어림: 크기)
  //  데크 = 캠퍼스 타일 윗면 재질 deck_dark 인 0.5 m 칸, 이어진 덩이마다 틀 하나 (가장 가까운 물가선 방향)
  static func addDeck(_ B: MeshBuilder, tex: TextureLib) -> Int {
    guard CampusGround.loaded else { return 0 }
    load()
    let cs = CampusGround.sd
    var cells = Set<SIMD2<Int32>>()
    for j in 0..<CampusGround.snz { for i in 0..<CampusGround.snx {
      let q = j * CampusGround.snx + i, m = CampusGround.surfMat[q]
      if m >= 0 && CampusGround.matNames[Int(m)] == "deck_dark" { cells.insert(SIMD2(Int32(i), Int32(j))) }
    } }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
    var rng = SplitMix(s: 777), n = 0
    var seen = Set<SIMD2<Int32>>()
    // 11-20: Set 순회 순서는 실행마다 달라 (Swift 해시 씨앗) 덩이 처리 순서 / 난수가 바뀌어 널 수가 6119 ~ 8281 로 흔들렸음 -> 칸 정렬 + 덩이마다 씨앗 고정
    let ordered = cells.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    for c0 in ordered where !seen.contains(c0) {
      rng = SplitMix(s: 777 &+ UInt64(UInt32(bitPattern: c0.x)) &* 1_000_003 &+ UInt64(UInt32(bitPattern: c0.y)))
      var comp = [c0], st = [c0]; seen.insert(c0)
      while let c = st.popLast() { for d in [SIMD2<Int32>(1, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1)] { let nb = c &+ d; if cells.contains(nb) && !seen.contains(nb) { seen.insert(nb); comp.append(nb); st.append(nb) } } }
      if comp.count < 8 { continue }
      func ctr(_ c: SIMD2<Int32>) -> SIMD2<Float> { SIMD2(CampusGround.sx0 + (Float(c.x) + 0.5) * cs, CampusGround.sz0 + (Float(c.y) + 0.5) * cs) }
      let cen = comp.map(ctr).reduce(SIMD2<Float>(0, 0), +) / Float(comp.count)
      if PondGarden.inDeck(cen, margin: 4) || PondGarden.inPath(cen) { continue }   // 11-21: 사진 다각형 데크 (PondGarden) 가 대신함
      // 가장 가까운 물가선 변 방향 = 널과 수직
      var best = Float.infinity, eu = SIMD2<Float>(1, 0)
      for (a, b) in edges { let ab = b - a, l2 = dot(ab, ab); if l2 < 1e-6 { continue }; let t = max(0, min(1, dot(cen - a, ab) / l2)); let d = length(cen - (a + ab * t)); if d < best { best = d; eu = normalize(ab) } }
      var along = SIMD2(-eu.y, eu.x), across = eu   // 널 긴 방향 = 물가선에 수직
      // 11-20 짝 r49 az270 (pano11838): 연못 서쪽 데크 널은 사진에서 화면 가로 (시선 서쪽에 수직) = 남북 방향. 가까운 물가 변 (모서리 데크라 두 변) 으로 고르면 대각선이 됐음
      if length(cen - SIMD2(-116, 130)) < 8 { along = SIMD2(0, 1); across = SIMD2(1, 0) }
      // 덩이를 덮는 틀 범위
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for c in comp { let p = ctr(c) - cen; let q = SIMD2(dot(p, along), dot(p, across)); lo = min(lo, q); hi = max(hi, q) }
      lo -= 0.5; hi += 0.5
      let pw: Float = 0.145, gap: Float = 0.013
      var v = lo.y
      while v < hi.y {
        var u = lo.x - rng.r(0, 1.8)
        while u < hi.x {
          let L = rng.r(1.2, 2.4), u1 = min(u + L, hi.x)
          // 널 조각을 0.25 m 마디로 잘라 데크 칸 안 마디만 (가장자리 따라감)
          var s0 = max(u, lo.x)
          let col = SIMD3<Float>(0.15, 0.13, 0.115) * rng.r(0.75, 1.2) * SIMD3(1, rng.r(0.97, 1.03), rng.r(0.94, 1.06))   // 바랜 회갈색: 11-20 짝 r49 az270 사진 데크 해 받은 곳 선형 r/g 1.18 b/g 0.88 (옛 0.16/0.12/0.09 는 1.32/0.77 로 황갈색)
          while s0 < u1 - 0.02 {
            let s1 = min(s0 + 0.25, u1 - 0.006)
            let mid = cen + along * ((s0 + s1) / 2) + across * (v + pw / 2)
            if CampusGround.topMat(mid.x, mid.y) == "deck_dark", let y = CampusGround.surface(mid.x, mid.y) {
              let a0 = cen + along * s0 + across * v, a1 = cen + along * s1 + across * v
              let b1 = a1 + across * (pw - gap), b0 = a0 + across * (pw - gap)
              let yy = y + 0.004, base = UInt32(P.count), cc = packColor(col)
              P += [SIMD3(a0.x, yy, a0.y), SIMD3(a1.x, yy, a1.y), SIMD3(b1.x, yy, b1.y), SIMD3(b0.x, yy, b0.y)]; N += [SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0)]; C += [cc, cc, cc, cc]
              I += [base, base + 2, base + 1, base, base + 3, base + 2]
            }
            s0 = s1
          }
          n += 1; u = u1 + 0.006
        }
        v += pw
      }
    }
    guard !I.isEmpty else { return 0 }
    var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.8; m.texBase = tex.index("track"); m.flags = MatFlag.vcol | MatFlag.double
    let geo = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "deck planks"))
    return n
  }
}
