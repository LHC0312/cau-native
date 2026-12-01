// 주차된 차 (data/cars.json, tools/cars_detect.py: S-Map 2025 정사에서 잰 자리 / 방향 / 길이 / 폭 / 지붕 색).
//  차 형상은 자체 생성기: 길이 방향 단면 쓸기. 위 윤곽 (범퍼 -> 보닛 -> 앞유리 -> 지붕 -> 뒷유리 -> 트렁크) + 평면 둥근 모서리 + 위로 좁아지는 옆면 (텀블홈).
//  원형 셋 (세단 4.7 x 1.83 x 1.45, 해치 4.2 x 1.78 x 1.5, SUV 4.7 x 1.88 x 1.72, 한국 흔한 차 치수 어림). 칠 몸 / 유리 / 바퀴 / 등은 따로 물체 (칠만 인스턴스 색)
//  칠 색 = 정사 지붕 색 x 1.6 (정사 밝기 눈금, 어림), 금속 칠 (금속 0.5, 거칠기 0.28), 유리 = 창 재질 (어두운 실내 + 반사)
import Foundation
import simd

enum Cars {
  struct Proto { var L: Float; var W: Float; var H: Float; var hood: Float; var wsB: Float; var wsT: Float; var rfE: Float; var rwB: Float; var trunk: Float }
  static let protos: [Proto] = [
    Proto(L: 4.7, W: 1.83, H: 1.45, hood: 0.86, wsB: -0.95, wsT: -0.25, rfE: 0.85, rwB: 1.45, trunk: 0.98),   // 세단
    Proto(L: 4.2, W: 1.78, H: 1.5, hood: 0.88, wsB: -0.9, wsT: -0.2, rfE: 1.45, rwB: 1.85, trunk: 0.95),      // 해치
    Proto(L: 4.7, W: 1.88, H: 1.72, hood: 1.0, wsB: -1.1, wsT: -0.45, rfE: 1.75, rwB: 2.15, trunk: 1.0),      // SUV
  ]
  // 길이 위치 s (m, 앞 = -L/2) 의 위 높이와 창 띠 아래 높이 (벨트)
  static func top(_ p: Proto, _ s: Float) -> (Float, Float) {
    let f = -p.L / 2, r = p.L / 2
    let belt = p.hood + 0.04
    func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * max(0, min(1, t)) }
    var y: Float
    if s < f + 0.25 { y = lerp(0.62, p.hood - 0.04, (s - f) / 0.25) }
    else if s < p.wsB { y = lerp(p.hood - 0.04, p.hood + 0.04, (s - f - 0.25) / (p.wsB - f - 0.25)) }
    else if s < p.wsT { y = lerp(p.hood + 0.04, p.H, (s - p.wsB) / (p.wsT - p.wsB)) }
    else if s < p.rfE { y = p.H - 0.02 * pow((s - (p.wsT + p.rfE) / 2) / ((p.rfE - p.wsT) / 2), 2) }
    else if s < p.rwB { y = lerp(p.H, p.trunk, (s - p.rfE) / (p.rwB - p.rfE)) }
    else if s < r - 0.2 { y = p.trunk }
    else { y = lerp(p.trunk, 0.66, (s - r + 0.2) / 0.2) }
    return (y, belt)
  }
  static func build(_ p: Proto) -> (body: ([SIMD3<Float>], [SIMD3<Float>], [UInt32]), glass: ([SIMD3<Float>], [SIMD3<Float>], [UInt32]), dark: ([SIMD3<Float>], [SIMD3<Float>], [UInt32]), lights: ([SIMD3<Float>], [SIMD3<Float>], [UInt32], [UInt32])) {
    var BP = [SIMD3<Float>](), BN = [SIMD3<Float>](), BI = [UInt32]()
    var GP = [SIMD3<Float>](), GN = [SIMD3<Float>](), GI = [UInt32]()
    var DP = [SIMD3<Float>](), DN = [SIMD3<Float>](), DI = [UInt32]()
    var LP = [SIMD3<Float>](), LN = [SIMD3<Float>](), LI = [UInt32](), LC = [UInt32]()
    let NS = 72, NR = 40, clear: Float = 0.17   // 11-19: 48 x 20 면 + 면마다 평평한 법선은 90 년대 각진 차로 보였음 -> 더 촘촘히 + 꼭짓점 법선 매끈하게
    // 단면 고리: 각 θ (0 = 아래 가운데, 위로 돌아 반대편) 의 점. 평면 끝 둥긂: 폭 w(s) = W/2 * (1 - (|s|/(L/2))^8)^(1/8)
    func ring(_ s: Float) -> [SIMD3<Float>] {
      let (yt, belt) = top(p, s)
      let e = abs(s) / (p.L / 2), wh = p.W / 2 * pow(max(0, 1 - pow(min(1, e), 6)), 1.0 / 6)
      var out = [SIMD3<Float>]()
      for k in 0...NR {
        let a = Float(k) / Float(NR) * 2 * .pi                     // 0..2pi 돌기 (z 옆, y 위)
        let cz = cos(a), cy = sin(a)
        let ex: Float = 4
        let r = pow(pow(abs(cz), ex) + pow(abs(cy), ex), -1 / ex)
        var z = cz * r * wh, y = (cy * r * 0.5 + 0.5) * (yt - clear) + clear
        if y > belt { let t = (y - belt) / max(0.01, yt - belt); z *= 1 - 0.22 * t }   // 텀블홈
        out.append(SIMD3(s, y, z))
      }
      return out
    }
    var rings = [[SIMD3<Float>]]()
    for i in 0...NS { let s = -p.L / 2 + p.L * Float(i) / Float(NS); rings.append(ring(s)) }
    // 끝 막기 (앞 / 뒤): 고리 가운데 점으로 부채
    // 꼭짓점 법선: 둘레 네 면 법선 평균 (고리 k = 0 과 NR 은 같은 점이라 둘레로 이음)
    var VN = [[SIMD3<Float>]](repeating: [SIMD3<Float>](repeating: .zero, count: NR + 1), count: NS + 1)
    for i in 0..<NS { for k in 0..<NR {
      let a = rings[i][k], b = rings[i + 1][k], d = rings[i][k + 1]
      let f = cross(b - a, d - a)
      for (ii, kk) in [(i, k), (i + 1, k), (i + 1, k + 1), (i, k + 1)] { VN[ii][kk] += f }
    } }
    for i in 0...NS { let w = VN[i][0] + VN[i][NR]; VN[i][0] = w; VN[i][NR] = w; for k in 0...NR { let l = length(VN[i][k]); VN[i][k] = l > 1e-12 ? VN[i][k] / l : SIMD3(0, 1, 0) } }
    for i in 0..<NS { for k in 0..<NR {
      let a = rings[i][k], b = rings[i + 1][k], c = rings[i + 1][k + 1], d = rings[i][k + 1]
      let na = VN[i][k], nb = VN[i + 1][k], nc = VN[i + 1][k + 1], nd = VN[i][k + 1]
      let cen = (a + b + c + d) / 4
      let (yt, belt) = top(p, cen.x)
      let n = normalize(cross(b - a, d - a))
      let isGlass = cen.y > belt + 0.03 && cen.y < yt - 0.035 && cen.x > p.wsB + 0.05 && cen.x < p.rwB - 0.05 && abs(n.y) < 0.985
      let isRoofish = cen.y >= yt - 0.05
      if isGlass && !isRoofish {
        let s = UInt32(GP.count); GP += [a, b, c, d]; GN += [na, nb, nc, nd]; GI += [s, s + 1, s + 2, s, s + 2, s + 3]
      } else {
        let s = UInt32(BP.count); BP += [a, b, c, d]; BN += [na, nb, nc, nd]; BI += [s, s + 1, s + 2, s, s + 2, s + 3]
      }
    } }
    for (ri, sgn) in [(0, Float(-1)), (NS, Float(1))] {
      let rg = rings[ri], cen = rg.reduce(SIMD3<Float>(0, 0, 0), +) / Float(rg.count), n = SIMD3<Float>(sgn, 0, 0)
      for k in 0..<NR { let s = UInt32(BP.count); BP += [cen, rg[k], rg[k + 1]]; BN += [n, n, n]; BI += sgn > 0 ? [s, s + 1, s + 2] : [s, s + 2, s + 1] }
    }
    // 바퀴: 반지름 0.33, 폭 0.22, 앞 / 뒤 축 = 길이 x 0.31
    for (ax, side) in [(-p.L * 0.31, Float(1)), (-p.L * 0.31, -1), (p.L * 0.31, 1), (p.L * 0.31, -1)] {
      let zc = side * (p.W / 2 - 0.13), r: Float = 0.33, hw: Float = 0.11, segs = 18
      for k in 0..<segs {
        let a0 = Float(k) / Float(segs) * 2 * .pi, a1 = Float(k + 1) / Float(segs) * 2 * .pi
        let p0 = SIMD3(ax + cos(a0) * r, r + sin(a0) * r, zc), p1 = SIMD3(ax + cos(a1) * r, r + sin(a1) * r, zc)
        let n = normalize(SIMD3(cos(a0 + 0.17), sin(a0 + 0.17), 0))
        let s = UInt32(DP.count); DP += [p0 - SIMD3(0, 0, hw), p1 - SIMD3(0, 0, hw), p1 + SIMD3(0, 0, hw), p0 + SIMD3(0, 0, hw)]; DN += [n, n, n, n]; DI += [s, s + 1, s + 2, s, s + 2, s + 3]
        let c = SIMD3(ax, r, zc + side * hw), nf = SIMD3<Float>(0, 0, side)
        let s2 = UInt32(DP.count); DP += [c, p0 + SIMD3(0, 0, side * hw), p1 + SIMD3(0, 0, side * hw)]; DN += [nf, nf, nf]; DI += side > 0 ? [s2, s2 + 1, s2 + 2] : [s2, s2 + 2, s2 + 1]
      }
    }
    // 등: 앞 흰 / 뒤 빨강 판 (몸 앞뒤 끝 위 쪽 양옆)
    for (x, col, n) in [(-p.L / 2 - 0.005, SIMD3<Float>(0.75, 0.75, 0.72), SIMD3<Float>(-1, 0, 0)), (p.L / 2 + 0.005, SIMD3<Float>(0.35, 0.02, 0.02), SIMD3<Float>(1, 0, 0))] {
      for side: Float in [-1, 1] {
        let (yt, _) = top(p, x * 0.97); let yc = min(yt - 0.08, p.hood - 0.08)
        let z0 = side * p.W * 0.28, z1 = side * p.W * 0.42, xx = x * 0.985
        let s = UInt32(LP.count); LP += [SIMD3(xx, yc - 0.06, z0), SIMD3(xx, yc - 0.06, z1), SIMD3(xx, yc + 0.06, z1), SIMD3(xx, yc + 0.06, z0)]; LN += [n, n, n, n]
        let cc = packColor(col); LC += [cc, cc, cc, cc]; LI += [s, s + 2, s + 1, s, s + 3, s + 2, s, s + 1, s + 2, s, s + 2, s + 3]
      }
    }
    return ((BP, BN, BI), (GP, GN, GI), (DP, DN, DI), (LP, LN, LI, LC))
  }

  static func add(_ B: MeshBuilder, root: URL, G: GroundInfo) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/cars.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let C = J["cars"] as? [[String: Any]] else { return 0 }
    var geos = [(Int, Int, Int, Int)]()
    for p in protos {
      let g = build(p)
      let b = B.addGeo(positions: g.body.0, normals: g.body.1, indices: g.body.2, groups: [(0, g.body.2.count, 0)])
      let gl = B.addGeo(positions: g.glass.0, normals: g.glass.1, indices: g.glass.2, groups: [(0, g.glass.2.count, 0)])
      let dk = B.addGeo(positions: g.dark.0, normals: g.dark.1, indices: g.dark.2, groups: [(0, g.dark.2.count, 0)])
      let lt = B.addGeo(positions: g.lights.0, normals: g.lights.1, colors: g.lights.3, indices: g.lights.2, groups: [(0, g.lights.2.count, 0)])
      geos.append((b, gl, dk, lt))
    }
    var X = [[simd_float4x4]](repeating: [], count: protos.count), T = [[UInt32]](repeating: [], count: protos.count)
    var rng = SplitMix(s: 4711), n = 0
    for c in C {
      guard let x = c["x"] as? Double, let z = c["z"] as? Double, let yaw = c["yaw"] as? Double, let len = c["len"] as? Double, let wid = c["wid"] as? Double, let col = c["col"] as? [Double] else { continue }
      let k = len < 4.3 ? 1 : (wid > 1.86 || rng.f() < 0.3 ? 2 : 0)
      let p = protos[k]
      let sx = Float(len) / p.L, sz = Float(wid) / p.W
      // 앉히기 (11-19 점검: 비탈 / 연석에 반쯤 걸쳐 묻히거나 뜸): 네 바퀴 자리 땅 높이로 기울기 (앞뒤 / 옆) 를 맞추고,
      //  바퀴 자리 높이 차가 0.35 m 넘거나 잔디 / 숲 / 화단 위면 정사 검출이 틀린 것으로 보고 뺌 (어림)
      let ang = -Float(yaw) + (rng.f() < 0.5 ? 0 : .pi)
      let fwd = SIMD2<Float>(cos(ang), -sin(ang)), side = SIMD2<Float>(sin(ang), cos(ang))
      let hx = Float(len) * 0.31, hz = Float(wid) * 0.36, c0 = SIMD2(Float(x), Float(z))
      let fa: SIMD2<Float> = fwd * hx, sa: SIMD2<Float> = side * hz
      let wp: [SIMD2<Float>] = [c0 - fa - sa, c0 - fa + sa, c0 + fa - sa, c0 + fa + sa]
      let wy = wp.map { Campus.height(G, $0.x, $0.y) }
      if wy.max()! - wy.min()! > 0.35 { continue }
      if let tm = CampusGround.topMat(Float(x), Float(z)), ["lawn", "forest_floor", "shrub_bed", "topiary", "soil"].contains(tm) { continue }
      let y = wy.reduce(0, +) / 4
      let dF: Float = (wy[2] + wy[3] - wy[0] - wy[1]) / 2, dS: Float = (wy[1] + wy[3] - wy[0] - wy[2]) / 2
      let pitch: Float = atan2(dF, 2 * hx), roll: Float = atan2(dS, 2 * hz)
      var M = simd_float4x4(simd_quatf(angle: ang, axis: SIMD3(0, 1, 0)))
      M = M * simd_float4x4(simd_quatf(angle: pitch, axis: SIMD3(0, 0, 1))) * simd_float4x4(simd_quatf(angle: -roll, axis: SIMD3(1, 0, 0)))
      M = M * simd_float4x4(diagonal: SIMD4(sx, (sx + sz) / 2, sz, 1)); M.columns.3 = SIMD4(Float(x), y, Float(z), 1)
      X[k].append(M)
      // 정사 지붕 색 -> 흔한 차 칠 (짝 r32: 정사 색 그대로는 그늘 / 아스팔트가 섞여 모두 흙갈색). 밝기 / 색조로 흰 / 은 / 짙은 회 / 검정, 색조 뚜렷하면 빨강 / 파랑 (어림)
      let o = SIMD3<Float>(Float(col[0]), Float(col[1]), Float(col[2])), lum = 0.2126 * o.x + 0.7152 * o.y + 0.0722 * o.z
      let mx = max(o.x, o.y, o.z), mn = min(o.x, o.y, o.z), sat = (mx - mn) / max(mx, 1e-3)
      var cc: SIMD3<Float>
      if sat > 0.35 && o.x > o.y * 1.4 { cc = SIMD3(0.35, 0.03, 0.03) }
      else if sat > 0.3 && o.z > o.x * 1.3 { cc = SIMD3(0.03, 0.07, 0.2) }
      else if lum > 0.3 { cc = SIMD3(repeating: 0.72) }
      else if lum > 0.17 { cc = SIMD3(0.42, 0.43, 0.44) }
      else if lum > 0.08 { cc = SIMD3(0.11, 0.115, 0.12) }
      else { cc = SIMD3(repeating: 0.022) }
      cc *= rng.r(0.92, 1.06)
      T[k].append(packColor(cc)); n += 1
    }
    var paint = Material(); paint.baseColor = SIMD4(1, 1, 1, 1); paint.metal = 0.5; paint.rough = 0.28
    var glass = Material(); glass.baseColor = SIMD4(0.02, 0.022, 0.025, 1); glass.rough = 0.03; glass.flags = MatFlagX.window
    var dark = Material(); dark.baseColor = SIMD4(0.03, 0.03, 0.03, 1); dark.rough = 0.8
    var light = Material(); light.baseColor = SIMD4(1, 1, 1, 1); light.rough = 0.2; light.flags = MatFlag.vcol | MatFlag.double
    for k in 0..<protos.count where !X[k].isEmpty {
      B.objs.append(ObjRec(geo: geos[k].0, xforms: X[k], tints: T[k], mats: [paint], name: "car body \(k)"))
      B.objs.append(ObjRec(geo: geos[k].1, xforms: X[k], tints: [], mats: [glass], name: "car glass \(k)"))
      B.objs.append(ObjRec(geo: geos[k].2, xforms: X[k], tints: [], mats: [dark], name: "car wheels \(k)"))
      B.objs.append(ObjRec(geo: geos[k].3, xforms: X[k], tints: [], mats: [light], name: "car lights \(k)"))
    }
    return n
  }
}
