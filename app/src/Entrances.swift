// 310관 남쪽 돌 현관 둘 (data/b310_entrances.json, 주 사진 VR pano11764 에서 잼).
//  기둥 둘 + 인방 + 천장 판 + 돌판 (줄눈 6 mm, 판 두께 2 cm, 바탕은 어두운 홈) + 스테인리스 문틀 4 짝 + 양옆 고정 유리 + 손잡이.
//  정밀 모형 (render.json) 의 같은 자리 자리표시 상자는 Precise 가 footprint 로 뺌.
import Foundation
import simd

enum Entrances {
  struct Footprint { var a0: Float, a1: Float, d0: Float, d1: Float, y1: Float, t: SIMD2<Float>, n: SIMD2<Float> }
  static var footprints = [Footprint]()

  // 정밀 모형 삼각형 빼기 판단: 꼭짓점 셋이 모두 현관 상자 안 (유리면 5 cm 앞부터; 면 방향 0.9 m 여유 = 정밀 모형 자리표시 상자 A 가 잰 폭보다 넓음)
  static func covers(_ c: SIMD3<Float>) -> Bool {
    for f in footprints {
      let p = SIMD2(c.x, c.z), a = dot(p, f.t), d = dot(p, f.n)
      if a > f.a0 - 0.9 && a < f.a1 + 0.9 && d > f.d0 - 0.05 && d < f.d1 + 0.3 && c.y < f.y1 + 0.5 { return true }
    }
    return false
  }

  // 삼각형: 꼭짓점 셋이 모두 상자 안이고, 중심이 유리면보다 5 cm 넘게 앞 (유리면 위 삼각형은 남김)
  static func coversTri(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>) -> Bool {
    // 두 현관을 합친 범위 (자리표시 상자 사이를 잇는 유리 조각도 있음, 11-18 r18)
    func inUnion(_ p: SIMD3<Float>) -> Bool {
      guard let f = footprints.first else { return false }
      let lo = footprints.map { $0.a0 }.min()! - 0.9, hi = footprints.map { $0.a1 }.max()! + 0.9
      let q = SIMD2(p.x, p.z), a = dot(q, f.t), d = dot(q, f.n)
      return a > lo && a < hi && d > f.d0 - 0.05 && d < f.d1 + 0.3 && p.y < f.y1 + 0.5
    }
    guard inUnion(p0) && inUnion(p1) && inUnion(p2) else { return false }
    let c = (p0 + p1 + p2) / 3
    return footprints.contains { dot(SIMD2(c.x, c.z), $0.n) > $0.d0 + 0.05 }
  }

  // 310 남쪽 커튼월 핀: 모형 핀 삼각형을 모아 (면 좌표 a 가운데, 위 끝) 기록하고 모형 핀은 그리지 않음 -> add 가 날개 쌍으로 다시 지음
  static var curtainCfg: [String: Any]? = nil
  static var finSpans = [Int: (a: Float, top: Float)]()   // 0.3 m 칸 -> (a 합 평균용 대신 가운데, 위)
  static func curtainFin(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>) -> Bool {
    guard let C = curtainCfg, let f = footprints.first, let db = C["d_band"] as? [Double], let ar = C["a_range"] as? [Double] else { return false }
    let c = (p0 + p1 + p2) / 3, q = SIMD2(c.x, c.z), a = dot(q, f.t), d = dot(q, f.n)
    guard d > Float(db[0]) && d < Float(db[1]) && a > Float(ar[0]) && a < Float(ar[1]) else { return false }
    let key = Int((a / 0.6).rounded()), top = max(p0.y, p1.y, p2.y)
    if let e = finSpans[key] { finSpans[key] = (e.a, max(e.top, top)) } else { finSpans[key] = (Float(key) * 0.6, top) }
    return true
  }

  // 310 남쪽 면 앞으로 튀어나온 모형 유리판 (사진 pano11764 에 없음, 비스듬히 보면 하늘을 비춰 흰 줄): 꼭짓점이 모두 유리면 0.3 ~ 3 m 앞, 면 범위 안
  static func strayGlass(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>) -> Bool {
    guard let C = curtainCfg, let f = footprints.first, let ar = C["a_range"] as? [Double] else { return false }
    for p in [p0, p1, p2] {
      let q = SIMD2(p.x, p.z), a = dot(q, f.t), d = dot(q, f.n)
      if !(d > f.d0 + 0.3 && d < f.d0 + 3 && a > Float(ar[0]) && a < Float(ar[1])) { return false }
    }
    return true
  }

  static func load(_ root: URL) -> [String: Any]? {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/b310_entrances.json")) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
  }

  // 정밀 모형보다 먼저 불러 footprint 를 채움
  static func prepare(_ root: URL) {
    guard let J = load(root), let fr = J["frame"] as? [String: Double], let ps = J["portals"] as? [[String: Any]] else { return }
    let A = Float(fr["normal_az"]! * .pi / 180), n = SIMD2(sin(A), -cos(A)), t = SIMD2(cos(A), sin(A))
    let D0 = Float(fr["glass_d"]!), gy = Float(fr["ground_y"]!)
    let depth = Float((J["depth"] as! [String: Any])["v"] as! Double), H = Float((J["height"] as! [String: Any])["v"] as! Double)
    curtainCfg = J["curtain"] as? [String: Any]
    footprints = ps.map { p in let a = p["a"] as! [Double]; return Footprint(a0: Float(a[0]), a1: Float(a[1]), d0: D0, d1: D0 + depth, y1: gy + H, t: t, n: n) }
  }

  static func add(_ B: MeshBuilder, root: URL, tex: TextureLib) -> Int {
    guard let J = load(root), let fr = J["frame"] as? [String: Double], let ps = J["portals"] as? [[String: Any]] else { return 0 }
    func v(_ k: String) -> Float { Float((J[k] as! [String: Any])["v"] as! Double) }
    let A = Float(fr["normal_az"]! * .pi / 180), n = SIMD2(sin(A), -cos(A)), t = SIMD2(cos(A), sin(A))
    let D0 = Float(fr["glass_d"]!), gy0 = Float(fr["ground_y"]!)
    var gy = gy0
    let depth = v("depth"), H = v("height"), pw = v("pier_w"), lh = v("lintel_h"), inset = v("door_inset"), dh = v("door_h"), row = v("panel_row")
    let nLeaves = Int(v("leaves"))
    // 그룹: 0 화강석 판, 1 줄눈 바탕 (어두운 홈), 2 스테인리스, 3 문 유리
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]](repeating: [], count: 4)   // 난간 그룹 4 는 아래에서 덧붙임
    func W(_ a: Float, _ d: Float, _ y: Float) -> SIMD3<Float> { let q = t * a + n * d; return SIMD3(q.x, gy + y, q.y) }
    func WN(_ na: Float, _ nd: Float, _ ny: Float) -> SIMD3<Float> { let q = t * na + n * nd; return normalize(SIMD3(q.x, ny, q.y)) }
    // 지역 상자 (a, d, y 범위) 여섯 면
    func box(_ a0: Float, _ a1: Float, _ d0: Float, _ d1: Float, _ y0: Float, _ y1: Float, _ g: Int, skipBottom: Bool = true) {
      let c = [W(a0, d0, y0), W(a1, d0, y0), W(a1, d1, y0), W(a0, d1, y0), W(a0, d0, y1), W(a1, d0, y1), W(a1, d1, y1), W(a0, d1, y1)]
      var faces: [([Int], SIMD3<Float>)] = [([4, 5, 6, 7], WN(0, 0, 1)), ([0, 1, 5, 4], WN(0, -1, 0)), ([3, 7, 6, 2], WN(0, 1, 0)), ([0, 4, 7, 3], WN(-1, 0, 0)), ([1, 2, 6, 5], WN(1, 0, 0))]
      if !skipBottom { faces.append(([0, 3, 2, 1], WN(0, 0, -1))) }
      for (f, nn) in faces {
        let b = UInt32(P.count)
        for k in f { P.append(c[k]); N.append(nn) }
        // 감김: 법선과 맞게
        let e = cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]])
        if dot(e, nn) >= 0 { I[g] += [b, b + 1, b + 2, b, b + 2, b + 3] } else { I[g] += [b, b + 2, b + 1, b, b + 3, b + 2] }
      }
    }
    // 면 하나를 돌판으로 덮기: 면 (축 u, v 범위), 바깥 방향 축 w 와 위치 w0 (바깥으로 2 cm)
    let gap: Float = 0.006, th: Float = 0.02
    func tile(face: Character, u0: Float, u1: Float, v0: Float, v1: Float, w0: Float, out: Float, colW: Float, rowH: Float) {
      let nu = max(1, Int(((u1 - u0) / colW).rounded())), nv = max(1, Int(((v1 - v0) / rowH).rounded()))
      let du = (u1 - u0) / Float(nu), dv = (v1 - v0) / Float(nv)
      let wA = out > 0 ? w0 : w0 - th, wB = out > 0 ? w0 + th : w0
      for i in 0..<nu { for j in 0..<nv {
        let ua = u0 + Float(i) * du + gap / 2, ub = u0 + Float(i + 1) * du - gap / 2
        let va = v0 + Float(j) * dv + gap / 2, vb = v0 + Float(j + 1) * dv - gap / 2
        switch face {
        case "d": box(ua, ub, wA, wB, va, vb, 0, skipBottom: false)   // u = a, v = y
        case "a": box(wA, wB, ua, ub, va, vb, 0, skipBottom: false)   // u = d, v = y
        default: box(ua, ub, va, vb, wA, wB, 0, skipBottom: false)    // "y": u = a, v = d
        }
      } }
    }
    let Df = D0 + depth, Dd = Df - inset
    for p in ps {
      let ar = p["a"] as! [Double]; let aL = Float(ar[0]), aR = Float(ar[1])
      // 밑 높이 = 그 자리 땅 (캠퍼스 타일 윗면, 앞면 가운데 1 m 앞). 사진에서 잰 높이 2.95 m 는 그 땅 위로
      if let G = Campus.ground { let q = t * ((aL + aR) / 2) + n * (D0 + depth + 1); gy = Campus.height(G, q.x, q.y) - 0.02 }
      // 바탕 (줄눈 홈 색): 돌판 두께만큼 안쪽
      box(aL + th, aL + pw - th, D0, Df - th, 0, H - th, 1)
      box(aR - pw + th, aR - th, D0, Df - th, 0, H - th, 1)
      box(aL + pw - th, aR - pw + th, D0, Df - th, H - lh + th, H - th, 1, skipBottom: false)
      // 기둥 앞면, 바깥 옆면, 안쪽 옆면
      for (x0, x1, outSide, inSide) in [(aL, aL + pw, aL, aL + pw), (aR - pw, aR, aR, aR - pw)] {
        tile(face: "d", u0: x0, u1: x1, v0: 0, v1: H - lh, w0: Df - th, out: 1, colW: pw, rowH: row)
        let so: Float = outSide < inSide ? -1 : 1
        tile(face: "a", u0: D0, u1: Df - th, v0: 0, v1: H - th, w0: outSide + (so > 0 ? -th : th), out: so, colW: 0.92, rowH: row)
        tile(face: "a", u0: Dd, u1: Df - th, v0: 0, v1: H - lh, w0: inSide + (so > 0 ? th : -th), out: -so, colW: 0.7, rowH: row)
      }
      // 인방 앞면 (기둥 앞면 위로 한 줄), 천장 판, 윗면
      tile(face: "d", u0: aL, u1: aR, v0: H - lh, v1: H, w0: Df - th, out: 1, colW: 1.2, rowH: lh)
      tile(face: "y", u0: aL + pw, u1: aR - pw, v0: Dd, v1: Df - th, w0: H - lh + th, out: -1, colW: 0.8, rowH: 0.6)
      tile(face: "y", u0: aL, u1: aR, v0: D0, v1: Df, w0: H - th, out: 1, colW: 1.2, rowH: 0.7)
      // 문 (11-18 밤 다시 짬, 사진 pano11764 az200 확대): [짝][짝] + 가운데 좁은 고정 유리 (약 0.31 m) + [짝][짝]. 짝마다 둘레 틀 (세로 7.5 cm, 윗막이 10, 밑막이 12 cm, 황동빛 스테인리스),
      // 맞닿는 세로 틀 옆 둥근 손잡이 판 (0.95 / 2.0 m), 문 위 유리 띠 (가로 틀 하나). 전에는 양끝 고정 유리 + 가는 선 틀이었음
      let o0 = aL + pw, o1 = aR - pw, fixW: Float = 0.45   // 사진 확대: 개구부 745 px 중 고정 유리 85 px (11 %), 세로 틀 22 px (0.11 m)
      let leafW = (o1 - o0 - fixW) / Float(nLeaves)
      let half = nLeaves / 2
      var leaves: [(Float, Float)] = []
      for k in 0..<nLeaves { let x0 = o0 + Float(k) * leafW + (k >= half ? fixW : 0); leaves.append((x0, x0 + leafW)) }
      let sd: Float = 0.05, stl: Float = 0.11
      box(o0, o1, Dd - 0.01, Dd + 0.01, 0, H - lh, 3)   // 유리 (한 장, 위 띠까지)
      for (x0, x1) in leaves {
        box(x0, x0 + stl, Dd - sd / 2, Dd + sd / 2, 0, dh, 2); box(x1 - stl, x1, Dd - sd / 2, Dd + sd / 2, 0, dh, 2)   // 세로 틀
        box(x0, x1, Dd - sd / 2, Dd + sd / 2, dh - 0.10, dh, 2); box(x0, x1, Dd - sd / 2, Dd + sd / 2, 0, 0.12, 2)      // 윗막이 / 밑막이
      }
      let m0 = o0 + Float(half) * leafW, m1 = m0 + fixW   // 가운데 고정 유리 틀
      box(m0, m0 + 0.05, Dd - sd / 2, Dd + sd / 2, 0, H - lh, 2); box(m1 - 0.05, m1, Dd - sd / 2, Dd + sd / 2, 0, H - lh, 2)
      box(o0, o1, Dd - sd / 2, Dd + sd / 2, dh, dh + 0.06, 2)                                         // 문 위 가로 틀
      box(o0 - 0.02, o1 + 0.02, Dd - sd / 2, Dd + sd / 2, H - lh - 0.06, H - lh, 2)                   // 맨 위 틀
      // 손잡이 판: 짝 쌍이 맞닿는 세로 틀 양옆, 문 앞뒤
      for pr in 0..<(nLeaves / 2) {
        let x = leaves[pr * 2].1
        for sgn: Float in [-1, 1] { for f: Float in [-1, 1] { for hy: Float in [0.95, 2.0] {
          let hx = x + sgn * 0.11
          box(hx - 0.035, hx + 0.035, Dd + f * 0.045 - 0.012, Dd + f * 0.045 + 0.012, hy - 0.035, hy + 0.035, 2)
        } } }
      }
    }
    // 난간 (rails): 면 틀 (a, d) 꺾은선, 밑 화강석 턱 + 세로 납작살 + 기둥 + 위 / 아래 띠. 그룹 4 = 도장 강철
    I.append([])
    if let RL = J["rails"] as? [String: Any], let lines = RL["lines"] as? [[[Double]]] {
      let rh = Float(RL["h"] as! Double), gapB = Float(RL["bar_gap"] as! Double), gapP = Float(RL["post_gap"] as! Double), cb = RL["curb"] as! [Double]
      // 기울어진 상자: 면 틀 두 점 사이, 폭 w, 높이 y0..y1
      func obox(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ w: Float, _ y0: Float, _ y1: Float, _ g: Int) {
        let u = normalize(p1 - p0), v = SIMD2(-u.y, u.x) * (w / 2)
        let q = [p0 - v, p1 - v, p1 + v, p0 + v]
        let c = q.map { W($0.x, $0.y, y0) } + q.map { W($0.x, $0.y, y1) }
        let cen = (c[0] + c[6]) / 2
        for f in [[4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] {
          var nn = normalize(cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]]))
          let fc = (c[f[0]] + c[f[2]]) / 2; if dot(nn, fc - cen) < 0 { nn = -nn }
          let b = UInt32(P.count); for k in f { P.append(c[k]); N.append(nn) }
          let e = cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]])
          if dot(e, nn) >= 0 { I[g] += [b, b + 1, b + 2, b, b + 2, b + 3] } else { I[g] += [b, b + 2, b + 1, b, b + 3, b + 2] }
        }
      }
      let cw = Float(cb[0]), ch = Float(cb[1])
      for ln in lines {
        let pts = ln.map { SIMD2(Float($0[0]), Float($0[1])) }
        // 밑 높이 = 꺾은선 전체에 하나 (꼭짓점 / 가운데 땅의 가장 낮은 값): 11-24 사용자 "울타리는 연결되어야" — 토막마다 땅 높이를 따로 써서 꺾인 곳에서 턱 / 위 띠가 어긋나 끊겨 보였음. 사진 (pano11764 az160) 은 평평한 화강석 턱 위 한 높이 난간
        // 한 줄 난간은 한 높이 (사진: 연석 수평). 판석이 비탈이면 가장 높은 땅에 맞추고 턱 밑은 가장 낮은 땅까지 채움 (11-24 동쪽 구간 24.2→24.5)
        var gl = Float.infinity, gh = -Float.infinity
        for k in 0..<pts.count { for f: Float in (k + 1 < pts.count ? [0, 0.25, 0.5, 0.75] : [0]) {
          let q2 = k + 1 < pts.count ? pts[k] + (pts[k + 1] - pts[k]) * f : pts[k]; let wq = t * q2.x + n * q2.y
          let hq = Campus.ground.map { Campus.height($0, wq.x, wq.y) } ?? gy0; gl = min(gl, hq); gh = max(gh, hq) } }
        let gb = gl - gy - 0.12; gl = gh
        for k in 0..<(pts.count - 1) {
          let p0 = pts[k], p1 = pts[k + 1], L = length(p1 - p0), u = (p1 - p0) / L
          let g0 = gl - gy - 0.02
          obox(p0, p1, cw, gb, g0 + ch, 0)   // 턱 (화강석 판)
          let yb = g0 + ch
          obox(p0, p1, 0.06, yb + rh - ch - 0.05, yb + rh - ch, 4)   // 위 띠
          obox(p0, p1, 0.04, yb + 0.08, yb + 0.12, 4)               // 아래 띠
          let nb = Int(L / gapB)
          for i in 0...nb { let a = p0 + u * (Float(i) * L / Float(max(nb, 1))); obox(a - u * 0.006, a + u * 0.006, 0.05, yb, yb + rh - ch - 0.05, 4) }
          let np = max(1, Int((L / gapP).rounded()))
          for i in 0...np { let a = p0 + u * (Float(i) * L / Float(np)); obox(a - u * 0.03, a + u * 0.03, 0.06, yb, yb + rh - ch, 4) }
        }
        // 꼭짓점 / 끝 기둥 (굵게, 위 띠보다 조금 높게): 꺾인 곳과 끝이 한 기둥으로 이어짐
        for q in pts { let yb = gl - gy - 0.02 + ch; obox(q - SIMD2(0.05, 0), q + SIMD2(0.05, 0), 0.1, yb - 0.02, yb + rh - ch + 0.03, 4) }
      }
    }
    // 동쪽 끝 모서리 기둥 (corner): 화강석 판 덮은 덩어리
    if let CR = J["corner"] as? [String: Any], let ca = CR["a"] as? [Double] {
      let a0 = Float(ca[0]), a1 = Float(ca[1]), db = Float(CR["d_back"] as! Double), df = Float(CR["d_front"] as! Double), top = Float(CR["top"] as! Double)
      let q = t * ((a0 + a1) / 2) + n * (D0 + 1.5); let g = (Campus.ground.map { Campus.height($0, q.x, q.y) } ?? gy0) - gy - 0.1
      box(a0 + th, a1 - th, D0 - db, D0 + df - th, g, top - gy - th, 1, skipBottom: false)
      tile(face: "d", u0: a0, u1: a1, v0: g, v1: top - gy, w0: D0 + df - th, out: 1, colW: 1.0, rowH: 0.8)
      tile(face: "a", u0: D0 - db, u1: D0 + df - th, v0: g, v1: top - gy, w0: a1 - th, out: 1, colW: 1.0, rowH: 0.8)
      tile(face: "y", u0: a0, u1: a1, v0: D0 - db, v1: D0 + df, w0: top - gy - th, out: 1, colW: 1.0, rowH: 1.0)
    }
    // 커튼월: 모형 핀 자리마다 날개 두 장 (땅 + transom_h 부터 핀 위 끝까지, 유리면 밖으로 blade_d), 그 밑 1 층 띠는 어두운 세로살, 가로살 한 줄. 그룹 5 날개, 6 어두운 틀
    I.append([]); I.append([])
    if let CC = curtainCfg, !finSpans.isEmpty {
      let bg = Float(CC["blade_gap"] as! Double), bt = Float(CC["blade_t"] as! Double), bd = Float(CC["blade_d"] as! Double), th0 = Float(CC["transom_h"] as! Double), tt0 = Float(CC["transom_t"] as! Double)
      let G0 = Campus.ground
      func groundAt(_ a: Float) -> Float { let q = t * a + n * (D0 + 1); return (G0.map { Campus.height($0, q.x, q.y) } ?? gy0) - gy }
      // 모형 핀은 0.6 m 칸에 나뉘어 들어오므로, 이웃 칸을 합쳐 가운데를 다시 잡음 (핀 폭 0.24)
      var keys = finSpans.keys.sorted(); var merged = [(a: Float, top: Float)]()
      var i0 = 0
      while i0 < keys.count { var j = i0; var top = finSpans[keys[i0]]!.top; while j + 1 < keys.count && keys[j + 1] == keys[j] + 1 { j += 1; top = max(top, finSpans[keys[j]]!.top) }
        merged.append(((Float(keys[i0]) + Float(keys[j])) * 0.3, top)); i0 = j + 1 }
      keys.removeAll()
      let inPortal: (Float) -> Bool = { a in ps.contains { p in let ar = p["a"] as! [Double]; return a > Float(ar[0]) - 0.1 && a < Float(ar[1]) + 0.1 } }
      for f in merged {
        let g = groundAt(f.a), ytop = f.top - gy
        for s in [Float(-1), 1] { let ac = f.a + s * bg / 2; box(ac - bt / 2, ac + bt / 2, D0, D0 + bd, g + th0, ytop, 5) }
        // 날개 사이 어두운 멀리언 (사진: 흰 두 줄 사이 짙은 띠). 땅부터 위 끝까지: 모형 핀이 막던 유리판 사이 0.24 m 틈을 막음 (안 막으면 해 든 건물 속이 보이고 땅에 빛줄기, 11-18 r18)
        box(f.a - bg / 2 + bt / 2, f.a + bg / 2 - bt / 2, D0 - 0.1, D0 + 0.05, g - 0.05, ytop, 6)
      }
      if let a0 = merged.first?.a, let a1 = merged.last?.a {
        // 가로살: 현관 구간은 빼고
        var cuts = ps.map { p -> (Float, Float) in let ar = p["a"] as! [Double]; return (Float(ar[0]), Float(ar[1])) }.sorted { $0.0 < $1.0 }
        var s0 = a0 - 0.9; let gmid = groundAt((a0 + a1) / 2)
        cuts.append((a1 + 0.9, a1 + 0.9))
        for (c0, c1) in cuts { if c0 > s0 { box(s0, min(c0, a1 + 0.9), D0, D0 + 0.15, gmid + th0 - tt0, gmid + th0, 6) }; s0 = max(s0, c1) }
      }
    }
    var groups = [(start: Int, count: Int, mat: Int)](), flat = [UInt32]()
    for g in 0..<7 where !I[g].isEmpty { groups.append((flat.count, I[g].count, g)); flat += I[g] }
    let ga = (J["granite"] as! [String: Any])["albedo"] as! [Double], sa = J["steel"] as! [String: Any], sal = sa["albedo"] as! [Double]
    var gr = Material(); gr.baseColor = SIMD4(Float(ga[0]), Float(ga[1]), Float(ga[2]), 1); gr.rough = 0.55; gr.texBase = tex.index("concrete_slab")   /* 화강석 스캔 결은 흰 / 검은 점이 사진 (고운 회색) 보다 셈 */
    var gj = gr; gj.baseColor = SIMD4(gr.baseColor.x * 0.35, gr.baseColor.y * 0.35, gr.baseColor.z * 0.35, 1); gj.rough = 0.9
    var stl = Material(); stl.baseColor = SIMD4(Float(sal[0]), Float(sal[1]), Float(sal[2]), 1); stl.metal = 1; stl.rough = Float(sa["rough"] as! Double); stl.texBase = tex.index("metal")
    var gl = Material(); gl.baseColor = SIMD4(0.025, 0.028, 0.03, 1); gl.rough = 0.02; gl.flags = MatFlagX.window
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: groups)
    let CCm = curtainCfg ?? [:]; let br = (CCm["blade_rgb"] as? [Double]) ?? [0.8, 0.8, 0.8], fr2 = (CCm["frame_rgb"] as? [Double]) ?? [0.05, 0.055, 0.06]
    var blade = Material(); blade.baseColor = SIMD4(Float(br[0]), Float(br[1]), Float(br[2]), 1); blade.metal = 1; blade.rough = 0.3; blade.texBase = tex.index("metal")   // 은빛 알루미늄 날개 (어림)
    var frm = Material(); frm.baseColor = SIMD4(Float(fr2[0]), Float(fr2[1]), Float(fr2[2]), 1); frm.metal = 0.3; frm.rough = 0.4   // 어두운 틀 (어림)
    var rc = Material(); let rcl = ((J["rails"] as? [String: Any])?["color"] as? [Double]) ?? [0.035, 0.04, 0.04]
    rc.baseColor = SIMD4(Float(rcl[0]), Float(rcl[1]), Float(rcl[2]), 1); rc.rough = 0.45; rc.flags = MatFlag.double   // 도장 강철 (어림)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [gr, gj, stl, gl, rc, blade, frm], name: "b310 entrances"))
    return ps.count
  }
}
