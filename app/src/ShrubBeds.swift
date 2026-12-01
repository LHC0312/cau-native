// 화단 덮개: 캠퍼스 땅 타일의 shrub_bed / topiary 면 (땅 세션: "초록 지피", 연못 둑 사진 칸 85 % 가 덤불 / 그늘) 을 다듬은 낮은 관목 덩이로 빽빽이 채움.
//  근거 (주 사진 VR pano11764 az150 el-18 확대, 310 동쪽 화단): 화강석 턱 뒤로 잎 작은 관목이 0.5~0.6 m 높이로 끊김 없이 이어진 덩어리,
//    겉에 30~50 cm 크기 불룩 / 패임, 턱 안쪽 0.2~0.3 m 는 덩이 가장자리가 둥글게 말려 흙 / 풀이 조금 보임, 해 받는 윗면은 노란 연두 + 짙은 초록 섞임 (잼: 보임 / 어림: 크기)
//  방식 (게임 식생 assembly, findings/shrubs.md 11-15 조사): 진짜 잎 형상 덩이 원형 몇 개를 인스턴스로 겹쳐 놓아 이어진 덩어리를 만듦.
//    덩이 = 아래가 조금 넓은 초타원 둔덕 (지수 2.6), 속 = 어두운 닫힌 껍질 (안 비치게), 겉 0~5 cm 에 잎 (1.6~3 cm, 겉넓이당 약 3 층)
//    자리 = 0.25 m 칸에 화단 면을 그리고 가장자리까지 거리로 덩이 반지름을 줄임 (길 위로 넘치지 않게)
import Foundation
import simd

enum ShrubBeds {
  static let bedMats: Set<String> = ["shrub_bed", "topiary"]
  static var cov: (Float, Float, Int, Int, Float, [Bool])? = nil
  static var steep = [SIMD3<Float>]()   // 11-22: 비탈 화단 자연형 관목 자리 (Shrubs.add)
  // 화단 덮개가 덮은 칸인지 (캠퍼스 타일 화단 + 310 둘레 층 화단 모두). ShrubBeds.add 뒤에만 뜻 있음
  static func covered(_ x: Float, _ z: Float) -> Bool {
    guard let (x0, z0, nx, nz, d, Y) = cov else { return false }
    let i = Int(floor((x - x0) / d)), j = Int(floor((z - z0) / d)); guard i >= 0, j >= 0, i < nx, j < nz else { return false }
    return Y[j * nx + i]
  }

  // 덩이 원형 하나 (밑 가운데 = 원점, 반지름 R, 키 H 실제 크기 m)
  static func proto(seed: UInt64, R: Float, H: Float) -> (P: [SIMD3<Float>], N: [SIMD3<Float>], C: [UInt32], I: [[UInt32]]) {
    var rng = SplitMix(s: seed)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [[UInt32]](repeating: [], count: 2)
    let e: Float = 5.0   // 깎은 꼴: 윗면 평평, 옆면 곧음 (사진 az115 / az150). 11-22 짝 r53 (pano11764 az100 / az160): 3.4 는 둥근 쿠션 덩이로 보였음 (사진 = 위가 평평한 다듬은 카펫) -> 5
    // 겉 불룩: 낮은 주파수 구면 무늬 (원형마다 다름)
    var bumps = [(SIMD3<Float>, Float)]()
    for _ in 0..<10 { let d = normalize(SIMD3(rng.r(-1, 1), rng.r(0.1, 1), rng.r(-1, 1))); bumps.append((d, rng.r(-0.07, 0.07))) }   // 11-22: ±0.14 -> ±0.07 (불룩한 덩이 티)
    func radial(_ d: SIMD3<Float>) -> Float {   // d = 단위 방향 (위 반구), 겉까지 배율
      var s: Float = 1
      for (b, a) in bumps { s += a * pow(max(0, dot(d, b)), 4) }
      return s
    }
    // 초타원 둔덕: (r/R)^e + (y/H)^e = 1, 아래 1/3 에서 가장 넓고 밑은 조금 말려 들어감
    func shell(_ th: Float, _ ph: Float, _ shrink: Float) -> (SIMD3<Float>, SIMD3<Float>) {
      // ph: 0 (밑) ~ pi/2 (꼭대기)
      let c = cos(ph), s = sin(ph)
      let rr = pow(pow(abs(c), e) + pow(abs(s), e), -1 / e)
      let d3 = normalize(SIMD3(cos(th) * c, s, sin(th) * c))
      let k = radial(d3) * shrink
      var r = R * c * rr * k, y = H * s * rr * k
      // 밑 말림: 밑 10 % 높이는 반지름이 줄어듦
      let foot = min(1, (y / H) / 0.12); r *= 0.86 + 0.14 * foot
      y = max(y, 0)
      // 법선: 초타원 기울기 (근사)
      let nr = pow(abs(c), e - 1) / R, ny = pow(abs(s), e - 1) / H
      let n = normalize(SIMD3(cos(th) * nr, ny, sin(th) * nr))
      return (SIMD3(cos(th) * r, y, sin(th) * r), n)
    }
    // 속 껍질 (닫힘, 짙은 갈녹)
    let nt = 20, np = 8, sh: Float = 0.8
    let cb = UInt32(P.count)
    for j in 0...np { for i in 0..<nt {
      let (p, n) = shell(Float(i) / Float(nt) * 2 * .pi, Float(j) / Float(np) * (.pi / 2) * 0.999, sh)
      P.append(p); N.append(n); C.append(packColor(SIMD3(0.02, 0.022, 0.012)))
    } }
    for j in 0..<np { for i in 0..<nt {
      let a = cb + UInt32(j * nt + i), b = cb + UInt32(j * nt + (i + 1) % nt), c = a + UInt32(nt), d = b + UInt32(nt)
      I[1] += [a, c, b, b, c, d]
    } }
    // 잎: 새순 다발 (깎인 가지 끝마다 잎 뭉치) 을 겉에 뿌림. 다발 가운데 깊이를 0~7 cm 흔들어 다발 사이에 그늘진 틈이 생기게
    //  (사진 결: 밝은 새순 뭉치 사이로 짙은 틈, 어림). 다발 밀도 겉 m² 당 650, 다발마다 잎 40 장 (깊은 다발 22, 반지름 3.5 cm)
    // 겉넓이 요소 (수치 미분) 로 거부 표본 -> 윗면 / 옆면에 고르게
    func dA(_ th: Float, _ ph: Float) -> Float {
      let e1: Float = 1e-3, p0 = shell(th, ph, 1).0
      return length(cross(shell(th + e1, ph, 1).0 - p0, shell(th, min(ph + e1, .pi / 2), 1).0 - p0)) / (e1 * e1)
    }
    var area: Float = 0, dmax: Float = 0
    for j in 0..<64 { for i in 0..<32 { let v = dA(Float(i) / 32 * 2 * .pi, (Float(j) + 0.5) / 64 * (.pi / 2) * 0.998); area += v; dmax = max(dmax, v) } }
    area *= (2 * .pi / 32) * (.pi / 2 / 64)
    let nTuft = Int(area * 650)
    let base = SIMD3<Float>(0.064, 0.074, 0.004) * 1.15   // r19 짝 (az120 / az150): 사진 잎 R/G 0.83~0.87, B/G 0.09~0.15, 잎 / 포장 밝기 0.17~0.21 에 맞춤 (첫 판 0.044, 0.084, 0.016 은 0.62 / 0.27 / 0.47). x 1.15 = 덩이 색 곱 평균 되돌림
    var made = 0
    while made < nTuft {
      let th = rng.r(0, 2 * .pi), ph = rng.r(0, .pi / 2 * 0.998)
      if rng.f() * dmax * 1.05 > dA(th, ph) { continue }
      made += 1
      let (p0, n0) = shell(th, ph, 1)
      let depth = pow(rng.f(), 0.8) * 0.13
      let tc = p0 - n0 * depth
      let up = max(0, tc.y / H)
      // 다발 색: 위 (해 받는 새순) 는 노란 연두 쪽, 깊은 다발은 짙음 (잼: 사진 결 / 어림: 값)
      let yel: SIMD3<Float> = rng.f() < 0.2 + 0.45 * up ? SIMD3(1.3, 1.12, 0.75) : SIMD3(1, 1, 1)
      let tk: Float = rng.r(0.75, 1.25) * (0.5 + 0.6 * up) * (1 - depth * 5.5)
      let tcol: SIMD3<Float> = base * yel * tk
      let nl = depth > 0.08 ? 22 : 40
      for _ in 0..<nl {
        let o = SIMD3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1)) * 0.035
        let p = tc + o - n0 * (0.02 * rng.f())
        // 잎 방향: 겉 법선 + 위쪽 치우침 + 흔들기
        var n = normalize(n0 + SIMD3(0, 0.5, 0) + SIMD3(rng.r(-0.8, 0.8), rng.r(-0.5, 0.8), rng.r(-0.8, 0.8)))
        let a = normalize(cross(n, SIMD3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1))))
        n = normalize(cross(a, cross(n, a)))
        let w = normalize(cross(n, a)), L = rng.r(0.012, 0.022), W = L * rng.r(0.35, 0.5)   // 잔 잎 (사진 결이 가늘고 촘촘함)
        let jr = rng.r(0.92, 1.1), jb = rng.r(0.85, 1.1), jk = rng.r(0.8, 1.2)
        let col: SIMD3<Float> = tcol * SIMD3<Float>(jr * jk, jk, jb * jk)
        let b = UInt32(P.count), cc = packColor(col)
        P += [p - a * (L * 0.5), p - w * (W * 0.5), p + a * (L * 0.5), p + w * (W * 0.5)]; N += [n, n, n, n]; C += [cc, cc, cc, cc]
        I[0] += [b, b + 1, b + 2, b, b + 2, b + 3]
      }
    }
    return (P, N, C, I)
  }

  static func add(_ B: MeshBuilder, tex: TextureLib) -> Int {
    guard CampusGround.loaded else { return 0 }
    let t0 = Date()
    PondEdge.load()
    // 1) 화단 면을 0.25 m 칸에 그림 (높이)
    let d: Float = 0.25
    var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
    var G = CampusGround.groups.filter { bedMats.contains($0.mat) }
    // 둘레 층 흙 판도 화단으로 (data/surround_skip.json "beds": id 앞머리). 사진에 관목이 빽빽한데 흙 판만 있던 곳
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let A = SJ["beds"] as? [[String: Any]] {
      let ids = A.compactMap { $0["id"] as? String }
      for g in Surround.groups where ids.contains(where: { g.id.hasPrefix($0) }) {
        G.append(CampusGround.Grp(mat: "shrub_bed", cls: "planting", P: g.P, I: (0..<UInt32(g.P.count)).map { $0 }))
      }
    }
    for g in G { for p in g.P { lo = min(lo, SIMD2(p.x, p.z)); hi = max(hi, SIMD2(p.x, p.z)) } }
    // data/surround_skip.json "tile_beds": 다른 재질 타일 (예: forest_floor) 도 다각형 안이면 화단으로 (사진에 다듬은 관목이 빽빽한 곳)
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let TB = SJ["tile_beds"] as? [[String: Any]] {
      for tb in TB {
        guard let poly = (tb["poly"] as? [[Double]])?.map({ SIMD2(Float($0[0]), Float($0[1])) }) else { continue }
        if let y = tb["y"] as? Double {   // 타일이 없는 곳: 다각형 평판 (부채꼴) 을 화단 면으로
          let P3 = poly.map { SIMD3<Float>($0.x, Float(y), $0.y) }; var I3 = [UInt32]()
          for k in 1..<(poly.count - 1) { I3 += [0, UInt32(k), UInt32(k + 1)] }
          G.append(CampusGround.Grp(mat: "shrub_bed", cls: "planting", P: P3, I: I3)); continue
        }
        guard let ms = tb["mats"] as? [String] else { continue }
        for g in CampusGround.groups where ms.contains(g.mat) {
          var I2 = [UInt32](); var k = 0
          while k + 2 < g.I.count {
            let c = (g.P[Int(g.I[k])] + g.P[Int(g.I[k + 1])] + g.P[Int(g.I[k + 2])]) / 3
            if GroundZones.inside(SIMD2(c.x, c.z), poly) { I2 += [g.I[k], g.I[k + 1], g.I[k + 2]] }
            k += 3
          }
          if !I2.isEmpty { G.append(CampusGround.Grp(mat: "shrub_bed", cls: "planting", P: g.P, I: I2)) }
        }
      }
    }
    // data/surround_skip.json "no_beds": 사진에 화단이 없는 자리 (다각형) 의 화단 삼각형은 뺌
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let NB = SJ["no_beds"] as? [[String: Any]] {
      let polys = NB.compactMap { ($0["poly"] as? [[Double]])?.map { SIMD2(Float($0[0]), Float($0[1])) } }
      for gi in G.indices {
        var keep = [UInt32](); var k = 0
        while k + 2 < G[gi].I.count {
          let c = (G[gi].P[Int(G[gi].I[k])] + G[gi].P[Int(G[gi].I[k + 1])] + G[gi].P[Int(G[gi].I[k + 2])]) / 3
          if !polys.contains(where: { GroundZones.inside(SIMD2(c.x, c.z), $0) }) { keep += [G[gi].I[k], G[gi].I[k + 1], G[gi].I[k + 2]] }
          k += 3
        }
        G[gi].I = keep
      }
    }
    guard lo.x < hi.x else { return 0 }
    let x0 = lo.x - 1, z0 = lo.y - 1, nx = Int((hi.x - x0) / d) + 3, nz = Int((hi.y - z0) / d) + 3
    var Y = [Float](repeating: .nan, count: nx * nz)
    for g in G {
      var k = 0
      while k + 2 < g.I.count {
        let a = g.P[Int(g.I[k])], b = g.P[Int(g.I[k + 1])], c = g.P[Int(g.I[k + 2])]; k += 3
        let n = cross(b - a, c - a), ln = length(n)
        guard ln > 1e-9, abs(n.y) / ln > 0.35 else { continue }
        let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
        let i0 = max(0, Int(floor((min(a.x, b.x, c.x) - x0) / d))), i1 = min(nx - 1, Int(floor((max(a.x, b.x, c.x) - x0) / d)))
        let j0 = max(0, Int(floor((min(a.z, b.z, c.z) - z0) / d))), j1 = min(nz - 1, Int(floor((max(a.z, b.z, c.z) - z0) / d)))
        if i0 > i1 || j0 > j1 { continue }
        for j in j0...j1 { for i in i0...i1 {
          let px = x0 + (Float(i) + 0.5) * d, pz = z0 + (Float(j) + 0.5) * d
          let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det, w2 = 1 - w0 - w1
          if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 { continue }
          let y = w0 * a.y + w1 * b.y + w2 * c.y, q = j * nx + i
          if Y[q].isNaN || y > Y[q] { Y[q] = y }
        } }
      }
    }
    // 다른 면이 위를 덮은 칸은 뺌 (윗면 재질이 화단이 아님)
    for j in 0..<nz { for i in 0..<nx where !Y[j * nx + i].isNaN {
      let px = x0 + (Float(i) + 0.5) * d, pz = z0 + (Float(j) + 0.5) * d
      if let m = CampusGround.topMat(px, pz), !bedMats.contains(m), let s = CampusGround.surface(px, pz) {
        // 위 면이 단단한 포장이면 같은 높이여도 뺌 (11-24: 화단 타일 위에 같은 높이로 깐 광장 판 plaza_p11764_bed 위로 덩이가 놓여 포장 위 둥근 얼룩, 턱도 안 섰음). 무른 면 (잔디 / 흙) 은 전처럼 5 cm 넘게 높을 때만
        let hardTop = !["lawn", "forest_floor", "bare_soil", "soil", "water", "rock", "planter_brick", "planter_stone"].contains(m)
        if s > Y[j * nx + i] + 0.05 || (hardTop && s > Y[j * nx + i] - 0.05) { Y[j * nx + i] = .nan }
      }
      if PondGarden.blocked(SIMD2(px, pz), margin: 0.15) { Y[j * nx + i] = .nan }   // 연못 정원 길 / 데크 (11-21)
      // 11-24: 310 둘레 층 / 정밀 판 (광장 포장) 이 위를 덮은 칸도 뺌. 화단 타일이 광장 판 밑까지 이어져 덩이가 판을 뚫고 둥근 얼룩으로 솟았음 (pano11764 az118 위에서 본 그림)
      if !Y[j * nx + i].isNaN, let s = Surround.surface(px, pz) ?? Surround.surfaceLo(px, pz), s > Y[j * nx + i] + 0.05, s < Y[j * nx + i] + 1.5 { Y[j * nx + i] = .nan }
    } }
    cov = (x0, z0, nx, nz, d, Y.map { !$0.isNaN })   // 11-22: 덮은 칸 (관목 자리 판단용, covered)
    // 2) 가장자리까지 거리 (모따기 두 번 훑기, m)
    var D = [Float](repeating: 0, count: nx * nz)
    for q in 0..<(nx * nz) { D[q] = Y[q].isNaN ? 0 : 1e9 }
    let dd = d * 1.4142
    for j in 0..<nz { for i in 0..<nx { let q = j * nx + i; if D[q] == 0 { continue }
      var v = D[q]
      if i > 0 { v = min(v, D[q - 1] + d) } else { v = min(v, d) }
      if j > 0 { v = min(v, D[q - nx] + d); if i > 0 { v = min(v, D[q - nx - 1] + dd) }; if i < nx - 1 { v = min(v, D[q - nx + 1] + dd) } } else { v = min(v, d) }
      D[q] = v } }
    for j in stride(from: nz - 1, through: 0, by: -1) { for i in stride(from: nx - 1, through: 0, by: -1) { let q = j * nx + i; if D[q] == 0 { continue }
      var v = D[q]
      if i < nx - 1 { v = min(v, D[q + 1] + d) } else { v = min(v, d) }
      if j < nz - 1 { v = min(v, D[q + nx] + d); if i < nx - 1 { v = min(v, D[q + nx + 1] + dd) }; if i > 0 { v = min(v, D[q + nx - 1] + dd) } } else { v = min(v, d) }
      D[q] = v } }
    func at(_ x: Float, _ z: Float) -> (Float, Float)? {
      let i = Int(floor((x - x0) / d)), j = Int(floor((z - z0) / d))
      guard i >= 0 && j >= 0 && i < nx && j < nz, !Y[j * nx + i].isNaN else { return nil }
      return (Y[j * nx + i], D[j * nx + i] - d * 0.5)
    }
    // 3) 원형 (반지름 0.7, 키 0.55 기준, 넷)
    let NP = 4
    var protos = [(P: [SIMD3<Float>], N: [SIMD3<Float>], C: [UInt32], I: [[UInt32]])](repeating: ([], [], [], [[], []]), count: NP)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: NP) { k in let p = proto(seed: UInt64(7100 + k), R: 0.7, H: 0.55); lock.lock(); protos[k] = p; lock.unlock() }
    var geos = [Int](), tris = 0
    for p in protos {
      var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)]()
      for g in 0..<2 where !p.I[g].isEmpty { gr.append((flat.count, p.I[g].count, g)); flat += p.I[g] }
      geos.append(B.addGeo(positions: p.P, normals: p.N, colors: p.C, indices: flat, groups: gr)); tris += flat.count / 3
    }
    // 4) 자리: 흔든 0.5 m 격자. 덩이 반지름 = min(0.55~0.8, 가장자리 거리 + 0.15) -> 이웃과 크게 겹쳐 한 덩어리, 가장자리 0.1 m 안은 안 둠
    //    빈 틈: 낮은 주파수 값 소음으로 약 8 % 칸을 비움 (사진 둑 85~90 % 덮임)
    var rng = SplitMix(s: 4242)
    func vnoise(_ x: Float, _ z: Float) -> Float {
      func h(_ i: Int, _ j: Int) -> Float { var s = SplitMix(s: UInt64(bitPattern: Int64(i &* 73856093 ^ j &* 19349663))); return s.f() }
      let fx = x / 2.3, fz = z / 2.3, i = Int(floor(fx)), j = Int(floor(fz)), u = fx - floor(fx), v = fz - floor(fz)
      let su = u * u * (3 - 2 * u), sv = v * v * (3 - 2 * v)
      return (h(i, j) * (1 - su) + h(i + 1, j) * su) * (1 - sv) + (h(i, j + 1) * (1 - su) + h(i + 1, j + 1) * su) * sv
    }
    var per = [[simd_float4x4]](repeating: [], count: NP), tints = [[UInt32]](repeating: [], count: NP)
    let sp: Float = 0.5
    var n = 0
    var z = z0; while z < z0 + Float(nz) * d {
      var x = x0; while x < x0 + Float(nx) * d {
        defer { x += sp }
        // 11-24: 칸마다 자리로 씨앗 (전역 난수 하나였을 때 한 곳 화단 칸이 빠지면 뒤 순서가 밀려 캠퍼스 전체 덩이 / 자연형 관목이 뒤섞였음)
        rng = SplitMix(s: UInt64(bitPattern: Int64(Int32((x * 2).rounded()))) &* 73856093 ^ UInt64(bitPattern: Int64(Int32((z * 2).rounded()))) &* 19349663 ^ 4242)
        let px = x + rng.r(-0.17, 0.17), pz = z + rng.r(-0.17, 0.17)
        guard let (y, de) = at(px, pz), de > 0.45 else { continue }
        // 11-22 (연못 기준 판 a/b, 사용자 "조화가 될때까지 함께"): 사진의 비탈 화단 (연못 계단 양옆 / 의자 뒤 / 서쪽 둑) 은 모두 자연형 관목, 평평한 화단 (310 남쪽, 303 앞) 만 다듬은 카펫.
        //  다듬은 덩이를 비탈에 놓으면 계단식 둥근 단이 됨 -> 기울기 > 0.36 (약 20 도) 칸은 덩이 대신 자연형 관목 자리 (Shrubs.add 가 세움, 1 m 안팎 간격)
        if let ya = at(px + 0.5, pz)?.0, let yb = at(px - 0.5, pz)?.0, let yc = at(px, pz + 0.5)?.0, let yd = at(px, pz - 0.5)?.0 {
          let g = length(SIMD2((ya - yb) / 1.0, (yc - yd) / 1.0))
          if g > 0.36 { if rng.f() < 0.3 { steep.append(SIMD3(px, y, pz)) }; continue }
        }
        if PondEdge.dist(px, pz) < 2.6 { continue }   // 연못 물가 띠는 PondEdge (막돌 + 풀 포기)
        if vnoise(px, pz) < 0.12 && rng.f() < 0.8 { continue }
        let r = min(rng.r(0.55, 0.8), de - 0.2)   // 깎은 옆면이 화단 가장자리 (턱 안쪽) 에서 약 0.2 m 안 (사진 az115)
        let hk = rng.r(0.93, 1.07)   // 11-22: 0.82~1.18 은 덩이마다 높낮이가 달라 울퉁불퉁한 쿠션 (사진: 한 높이로 깎은 윗면)
        let k = Int(rng.next() % UInt64(NP))
        var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0)))
        M = M * simd_float4x4(diagonal: SIMD4(r / 0.7, hk, r / 0.7 * rng.r(0.85, 1.15), 1)); M.columns.3 = SIMD4(px, y - 0.06, pz, 1)
        per[k].append(M)
        // 덩이마다 색 흔들기 (노란 쪽 / 짙은 쪽), 곱 (tintMode 1)
        let g = rng.r(0.72, 1.0), yl = rng.r(-0.12, 0.18)
        var tc = SIMD3<Float>(1 + yl, 1, 1 - yl * 1.5); tc = tc / max(1, tc.max()) * g
        tints[k].append(packColor(tc))
        n += 1
      }
      z += sp
    }
    var leaf = Material(); leaf.baseColor = SIMD4(1, 1, 1, 1); leaf.rough = 0.75; leaf.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    var core = Material(); core.baseColor = SIMD4(1, 1, 1, 1); core.rough = 0.95; core.flags = MatFlag.vcol
    for k in 0..<NP where !per[k].isEmpty { B.objs.append(ObjRec(geo: geos[k], xforms: per[k], tints: tints[k], mats: [leaf, core], name: "shrub bed \(k)")) }
    // 5) 화강석 턱: 화단 테두리 변 (삼각형 하나만 쓰는 변) 가운데 바깥 0.25 m 가 포장 면 (높이 차 0.25 m 안) 인 것만.
    //    사진 az115 / az150: 폭 약 0.12 m, 포장 위 약 0.08 m, 밝은 회색 화강석 (잼: 보임 / 어림: 크기)
    var KP = [SIMD3<Float>](), KN = [SIMD3<Float>](), KI = [UInt32]()
    func kq(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x * 50).rounded()), Int32((p.y * 50).rounded()), Int32((p.z * 50).rounded())) }
    let soft: Set<String> = ["lawn", "forest_floor", "bare_soil", "soil", "water", "rock", "planter_brick", "planter_stone"]
    var nk = 0
    // 11-24 (사용자 "화단 옆에는 테두리로 마감"): 턱을 타일 삼각형 변이 아니라 덮개 칸의 실제 경계 (윤곽선) 를 따라 세움.
    //  화단 타일이 포장 밑까지 이어진 곳 (위 면이 덮어 칸을 뺀 곳) 은 보이는 화단 끝이 삼각형 변이 아니라 덮인 경계라 턱이 안 섰음 (pano11764 az118, 위에서 본 그림).
    //  덩이 반지름도 같은 칸 경계까지 거리 (D) 로 줄이므로 턱 / 덩이 가장자리가 한 선. 방법: 덮개 칸 0/1 을 3x3 평균 -> 0.5 등고선 (마칭 스퀘어)
    func outer(_ x: Float, _ z: Float) -> Float? {   // 바깥 단단한 면 높이: 캠퍼스 타일 (화단 / 무른 면 아님), 없으면 둘레 층 / 정밀 판
      if at(x, z) != nil { return nil }
      if let m = CampusGround.topMat(x, z), let s = CampusGround.surface(x, z) {
        if !bedMats.contains(m) && !soft.contains(m) { return s }
      }
      if let s = Surround.surface(x, z) ?? Surround.surfaceLo(x, z) { return s }
      if let m = CampusGround.topMat(x, z), bedMats.contains(m) { return nil }
      return nil
    }
    var Sm = [Float](repeating: 0, count: nx * nz)
    for j in 0..<nz { for i in 0..<nx {
      var s: Float = 0
      for dj in -1...1 { for di in -1...1 { let a = min(max(i + di, 0), nx - 1), b = min(max(j + dj, 0), nz - 1); s += Y[b * nx + a].isNaN ? 0 : 1 } }
      Sm[j * nx + i] = s / 9
    } }
    func sAt(_ x: Float, _ z: Float) -> Float {
      let fx = (x - x0) / d - 0.5, fz = (z - z0) / d - 0.5
      let i = min(max(Int(floor(fx)), 0), nx - 2), j = min(max(Int(floor(fz)), 0), nz - 2), u = min(max(fx - Float(i), 0), 1), v = min(max(fz - Float(j), 0), 1)
      return (Sm[j * nx + i] * (1 - u) + Sm[j * nx + i + 1] * u) * (1 - v) + (Sm[(j + 1) * nx + i] * (1 - u) + Sm[(j + 1) * nx + i + 1] * u) * v
    }
    func bedY(_ x: Float, _ z: Float) -> Float? {   // 가까운 덮개 칸 높이 (0.5 m 안)
      if let v = at(x, z) { return v.0 }
      for r in [0.25, 0.5] as [Float] { for k in 0..<8 { let a = Float(k) * .pi / 4; if let v = at(x + cos(a) * r, z + sin(a) * r) { return v.0 } } }
      return nil
    }
    func kerbBox(_ a2: SIMD2<Float>, _ b2: SIMD2<Float>, _ nin: SIMD2<Float>, _ ya: Float, _ yb: Float, _ oa: Float, _ ob: Float) {
      let t2 = normalize(b2 - a2)
      let topA = max(ya, abs(oa - ya) < 0.3 ? oa : ya) + 0.07, topB = max(yb, abs(ob - yb) < 0.3 ? ob : yb) + 0.07
      let botA = min(ya, oa) - 0.12, botB = min(yb, ob) - 0.12
      let n3 = SIMD3(nin.x, 0, nin.y), t3 = SIMD3(t2.x, 0, t2.y)
      let p0 = SIMD3(a2.x, 0, a2.y) - t3 * 0.03, p1 = SIMD3(b2.x, 0, b2.y) + t3 * 0.03
      let q = [p0, p1, p1 + n3 * 0.12, p0 + n3 * 0.12]
      let endA = [true, false, false, true]
      let C8 = (0..<4).map { SIMD3(q[$0].x, endA[$0] ? botA : botB, q[$0].z) } + (0..<4).map { SIMD3(q[$0].x, endA[$0] ? topA : topB, q[$0].z) }
      let faces: [([Int], SIMD3<Float>)] = [([4, 5, 6, 7], SIMD3(0, 1, 0)), ([0, 1, 5, 4], -n3), ([2, 3, 7, 6], n3), ([1, 2, 6, 5], t3), ([3, 0, 4, 7], -t3)]
      for (f, n) in faces {
        let s0 = UInt32(KP.count); for i in f { KP.append(C8[i]); KN.append(n) }
        if dot(cross(C8[f[1]] - C8[f[0]], C8[f[2]] - C8[f[0]]), n) >= 0 { KI += [s0, s0 + 1, s0 + 2, s0, s0 + 2, s0 + 3] } else { KI += [s0, s0 + 2, s0 + 1, s0, s0 + 3, s0 + 2] }
      }
      nk += 1
    }
    var endCache = [SIMD2<Int32>: (Float, Float)]()
    // 마칭 스퀘어 (꼭짓점 = 칸 가운데)
    for j in 0..<(nz - 1) { for i in 0..<(nx - 1) {
      let v = [Sm[j * nx + i], Sm[j * nx + i + 1], Sm[(j + 1) * nx + i + 1], Sm[(j + 1) * nx + i]]
      let inside = v.map { $0 >= 0.5 }
      if inside.allSatisfy({ $0 }) || !inside.contains(true) { continue }
      let cx = x0 + (Float(i) + 0.5) * d, cz = z0 + (Float(j) + 0.5) * d
      let P4 = [SIMD2(cx, cz), SIMD2(cx + d, cz), SIMD2(cx + d, cz + d), SIMD2(cx, cz + d)]
      var pts = [SIMD2<Float>]()
      for e in 0..<4 { let a = e, b = (e + 1) % 4; if inside[a] != inside[b] { let t = (0.5 - v[a]) / (v[b] - v[a]); pts.append(P4[a] + (P4[b] - P4[a]) * t) } }
      var segs = [(SIMD2<Float>, SIMD2<Float>)]()
      if pts.count == 2 { segs = [(pts[0], pts[1])] } else if pts.count == 4 { segs = [(pts[0], pts[1]), (pts[2], pts[3])] }
      for (a2, b2) in segs {
        let L = length(b2 - a2); if L < 0.02 { continue }
        let t2 = (b2 - a2) / L, m2 = (a2 + b2) / 2
        var nin = SIMD2(-t2.y, t2.x); if sAt(m2.x + nin.x * 0.12, m2.y + nin.y * 0.12) < sAt(m2.x - nin.x * 0.12, m2.y - nin.y * 0.12) { nin = -nin }
        if PondGarden.blocked(m2, margin: 0.3) { continue }
        guard let yb = bedY(m2.x + nin.x * 0.2, m2.y + nin.y * 0.2) else { continue }
        guard let oy = outer(m2.x - nin.x * 0.3, m2.y - nin.y * 0.3), abs(oy - yb) < 0.25 else { continue }
        // 11-25 (z05_walk pm13c): 비탈 화단 (기울기 > 0.3, 자연형 관목 자리) 가장자리는 턱 없음 (사진의 비탈 화단은 흙 / 관목이 길로 바로 이어짐, 턱을 세우면 기운 돌 조각이 톱니로 보였음)
        if let p0 = bedY(m2.x + nin.x * 0.6 + t2.x * 0.5, m2.y + nin.y * 0.6 + t2.y * 0.5), let p1 = bedY(m2.x + nin.x * 0.6 - t2.x * 0.5, m2.y + nin.y * 0.6 - t2.y * 0.5),
           let q1 = bedY(m2.x + nin.x * 1.1, m2.y + nin.y * 1.1), abs(p0 - p1) > 0.3 || abs(q1 - yb) > 0.3 { continue }
        if let r0 = at(m2.x + nin.x * 0.2, m2.y + nin.y * 0.2)?.0, let r1 = at(m2.x + nin.x * 0.6, m2.y + nin.y * 0.6)?.0, abs(r1 - r0) > 0.15 { continue }   // 화단 안쪽으로 가파름 (좁은 쐐기 화단)
        // 11-25 (z05_walk pm13c / pm16b 톱니 턱): 끝 높이를 끝점마다 한 번만 정해 이웃 조각이 같은 값을 씀 (전엔 조각마다 따로 재어 비탈에서 이빨처럼 엇갈렸음).
        //  높이 = 끝점 둘레 (0.6 m 안 6 점) 의 바깥 / 화단 높이 평균 (0.5 m 칸 계단을 고름)
        func endH(_ q: SIMD2<Float>) -> (Float, Float) {
          let key = SIMD2<Int32>(Int32((q.x * 50).rounded()), Int32((q.y * 50).rounded()))
          if let v = endCache[key] { return v }
          var so: Float = 0, no: Float = 0, sb: Float = 0, nb: Float = 0
          for (dx, dz) in [(Float(0), Float(0)), (0.3, 0), (-0.3, 0), (0, 0.3), (0, -0.3), (0.21, 0.21), (-0.21, -0.21)] {
            if let o = outer(q.x - nin.x * 0.3 + dx, q.y - nin.y * 0.3 + dz), abs(o - oy) < 0.4 { so += o; no += 1 }
            if let b = bedY(q.x + nin.x * 0.2 + dx, q.y + nin.y * 0.2 + dz), abs(b - yb) < 0.4 { sb += b; nb += 1 }
          }
          let v = (no > 0 ? so / no : oy, nb > 0 ? sb / nb : yb); endCache[key] = v; return v
        }
        let (oa, ya) = endH(a2), (ob, ybb) = endH(b2)
        kerbBox(a2, b2, nin, ya, ybb, oa, ob)
      }
    } }
    _ = G
    if !KI.isEmpty {
      var km = Material(); km.baseColor = SIMD4(0.30, 0.295, 0.28, 1); km.rough = 0.7; km.texBase = tex.index("granite")   // 밝은 화강석 (어림, granite_slab_light 쪽)
      let kg = B.addGeo(positions: KP, normals: KN, indices: KI, groups: [(0, KI.count, 0)])
      B.objs.append(ObjRec(geo: kg, xforms: [matrix_identity_float4x4], tints: [], mats: [km], name: "bed kerb"))
    }
    log(String(format: "화단 턱 %d 변, 화단 덮개: 칸 %dx%d, 원형 %d (삼각형 %d), 덩이 %d, %.1f s", nk, nx, nz, NP, tris, n, Date().timeIntervalSince(t0)))
    return n
  }
}
