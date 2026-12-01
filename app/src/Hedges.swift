// 사진에서 잰 생울타리 / 화단 턱 (data/hedges_extra.json). 사이트 자료에 없는 것만.
//  생울타리: 꺾은선을 따라 단면 초타원 (지수 4, 윗면 평평, 모서리 둥긂) 띠. 속은 어두운 덩어리 (안 비치게), 겉 0~5 cm 안에 잎 (4 x 2.5 cm, 겉넓이당 약 2 층)
//  다듬은 생울타리 원예 자료 (findings/shrubs.md): 깎은 겉에 잎층, 그늘진 속은 잎 없이 줄기 -> 속 덩어리는 짙은 갈녹색
//  화단 턱: 벽돌 몸 + 돌 갓 5 cm
import Foundation
import simd

enum Hedges {
  static func add(_ B: MeshBuilder, root: URL, tex: TextureLib) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/hedges_extra.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return 0 }
    var rng = SplitMix(s: 1118)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [[UInt32]](repeating: [], count: 7)   // 0 잎, 1 속, 2 벽돌, 3 돌 갓, 4 화강 연석, 5 막돌 쌓기, 6 나무 벤치 갓
    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ e: SIMD3<Float>, _ n: SIMD3<Float>, _ g: Int, _ col: UInt32 = 0xFFFFFFFF) {
      let s = UInt32(P.count); P += [a, b, c, e]; N += [n, n, n, n]; C += [col, col, col, col]
      if dot(cross(b - a, c - a), n) >= 0 { I[g] += [s, s + 1, s + 2, s, s + 2, s + 3] } else { I[g] += [s, s + 2, s + 1, s, s + 3, s + 2] }
    }
    // 길이 방향 u, 옆 v, 높이 y 인 상자
    func box(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ w: Float, _ y0: Float, _ y1: Float, _ off: Float, _ g: Int) {
      let u = normalize(p1 - p0), v = SIMD2(-u.y, u.x)
      let q = [p0 + v * (off - w / 2), p1 + v * (off - w / 2), p1 + v * (off + w / 2), p0 + v * (off + w / 2)]
      let c = q.map { SIMD3($0.x, y0, $0.y) } + q.map { SIMD3($0.x, y1, $0.y) }, cen = (c[0] + c[6]) / 2
      for f in [[4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] {
        var n = normalize(cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]])); if dot(n, (c[f[0]] + c[f[2]]) / 2 - cen) < 0 { n = -n }
        quad(c[f[0]], c[f[1]], c[f[2]], c[f[3]], n, g)
      }
    }
    // 11-25: 기운 상자 (끝마다 밑 / 위 높이) — 차도를 따라 기우는 연석 ("follow_road")
    func boxS(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ w: Float, _ ya: (Float, Float), _ yb: (Float, Float), _ g: Int) {
      let u = normalize(p1 - p0), v = SIMD2(-u.y, u.x)
      let q = [p0 - v * (w / 2), p1 - v * (w / 2), p1 + v * (w / 2), p0 + v * (w / 2)], lo = [ya.0, yb.0, yb.0, ya.0], hi = [ya.1, yb.1, yb.1, ya.1]
      let c = (0..<4).map { SIMD3(q[$0].x, lo[$0], q[$0].y) } + (0..<4).map { SIMD3(q[$0].x, hi[$0], q[$0].y) }, cen = c.reduce(SIMD3<Float>(0, 0, 0), +) / 8
      for f in [[4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] {
        var n = normalize(cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]])); if dot(n, (c[f[0]] + c[f[2]]) / 2 - cen) < 0 { n = -n }
        quad(c[f[0]], c[f[1]], c[f[2]], c[f[3]], n, g)
      }
    }
    let roadT = Surround.groups.first { $0.id == "GP.road.xodr" }?.P ?? []
    func roadY(_ x: Float, _ z: Float) -> Float? { Surround.roadY(x, z) }
    var nLeaves = 0
    for h in (J["hedges"] as? [[String: Any]]) ?? [] {
      let pts = (h["pts"] as! [[Double]]).map { SIMD2(Float($0[0]), Float($0[1])) }
      let y0 = Float(h["base"] as! Double), y1 = Float(h["top"] as! Double), W = Float(h["width"] as! Double), push = Float(h["push"] as? Double ?? 0)
      let bedLeaf = (h["leaf"] as? String) == "bed"
      let H = y1 - y0, e: Float = Float(h["e"] as? Double ?? 4)   // 단면 지수 (4 = 윗면 평평한 생울타리, 2 = 둥근 둔덕)
      // 화단 안쪽 = 꺾은선 왼쪽 / 오른쪽 중 데이터의 push 부호로 (양수 = 첫 마디 왼쪽 법선 반대: 카메라 반대쪽 판단은 자료 쪽에서 함)
      for k in 0..<(pts.count - 1) {
        let p0 = pts[k], p1 = pts[k + 1], L = length(p1 - p0), u = (p1 - p0) / L, v = SIMD2(-u.y, u.x)
        // 화단 안쪽: 꺾은선 둘레 중심 (가운데 점들) 쪽이 아니라, 자료에서 잰 턱의 바깥 = 길 쪽 반대. 여기서는 v 의 부호를 꺾은선 전체 굽음 쪽으로
        let side: Float = (h["side"] as? Double).map { Float($0) } ?? 1
        let off = push * side
        if e >= 3.9 { box(p0, p1, W * 0.86, y0, y0 + H * 0.9, off, 1) }   // 속 덩어리 (네모 생울타리)
        // 둥근 둔덕 (e < 3.9): 꺾은선 양 끝을 반지름 W/2 로 둥글게 오므림 (사진: 평면도 알약 꼴, 짝 r36)
        let R = min(W * 0.5, L * 0.5), first = k == 0, last = k == pts.count - 2, ua = SIMD3<Float>(u.x, 0, u.y)
        func taper(_ t: Float) -> (Float, Float) {   // (단면 배율, 끝 쪽 기울기 부호 * 정도)
          if e >= 3.9 { return (1, 0) }
          if first && t < R { let x = (R - t) / R; return (sqrt(max(0, 1 - x * x)), -x) }
          if last && t > L - R { let x = (t - (L - R)) / R; return (sqrt(max(0, 1 - x * x)), x) }
          return (1, 0)
        }
        if e >= 3.9 { box(p0, p1, W * 0.86, y0, y0 + H * 0.9, off, 1) }   // 속 덩어리 (네모 생울타리)
        else {   // 속도 같은 초타원 단면 (0.92 배) 을 길이로 민 것, 끝은 오므림 (짝 r36: 상자 속이 둥근 잎층 밖으로 나와 네모로 보였음)
          let M = 16, S = max(2, Int(L / 0.08))
          var prof = [(SIMD2<Float>, SIMD2<Float>)]()   // (옆, 높이) 단위 자리, 법선
          for i in 0...M {
            let th = Float.pi * Float(i) / Float(M)
            var sx = cos(th), sy = sin(th)
            let r = pow(pow(abs(sx), e) + pow(abs(sy), e), -1 / e); sx *= r; sy *= r
            let gx = pow(abs(sx), e - 1) * (sx < 0 ? -1 : 1), gy = pow(abs(sy), e - 1)
            prof.append((SIMD2(sx * W * 0.46, sy * H * 0.92), normalize(SIMD2(gx / (W * 0.5), gy / H) + SIMD2(0, 1e-4))))
          }
          // 11-22 (짝 r51 obl303): 꺾인 마디에서 단면 민 면 끝이 열려 꺾인 바깥에 속 (빈 껍질) 이 터널처럼 보였음 -> 안쪽 마디는 폭 절반만큼 더 밀어 이웃 마디와 겹침
          let tA: Float = first ? 0 : -W * 0.5, tB: Float = last ? L : L + W * 0.5
          func ring(_ j: Int) -> [(SIMD3<Float>, SIMD3<Float>)] {
            let t = tA + (tB - tA) * Float(j) / Float(S), (sc, du) = taper(t), c = p0 + u * t
            return prof.map { (q, n) in
              let g = c + v * (off + q.x * sc)
              let n3 = normalize(SIMD3<Float>(v.x * n.x, n.y, v.y * n.x) * max(sc, 0.05) + ua * du)
              return (SIMD3<Float>(g.x, y0 + q.y * sc, g.y), n3)
            }
          }
          var r0 = ring(0)
          for j in 1...S {
            let r1 = ring(j)
            for i in 0..<M { quad(r0[i].0, r1[i].0, r1[i + 1].0, r0[i + 1].0, normalize(r0[i].1 + r1[i + 1].1), 1) }
            r0 = r1
          }
          // 11-25 (배치 점검, pano11764 path1): 꺾인 마디 끝 단면이 열려 속이 관처럼 보였음 -> 가운데 마디 끝을 단면 판으로 막음 (밑 가운데에서 부채꼴)
          for (j, sgn) in [(0, Float(-1)), (S, Float(1))] where (j == 0 && !first) || (j == S && !last) {
            let r = ring(j), t = tA + (tB - tA) * Float(j) / Float(S), c2 = p0 + u * t + v * off, cen = SIMD3<Float>(c2.x, y0, c2.y)
            for i in 0..<M { quad(cen, r[i].0, r[i + 1].0, cen, ua * sgn, 1) }
          }
        }
        let ext: Float = (e >= 3.9) ? 0 : W * 0.5, tA2: Float = first ? 0 : -ext, tB2: Float = last ? L : L + ext
        let area = (tB2 - tA2) * (W + 2 * H), n = Int(area * 900)
        for _ in 0..<n {
          let t = rng.r(tA2, tB2)
          // 단면 각 θ: 아래 (θ<0) 는 빼고 옆 + 위
          let th = rng.r(-0.15, Float.pi + 0.15)
          var cy = sin(th), cx = cos(th)
          let r = pow(pow(abs(cx), e) + pow(abs(cy), e), -1 / e); cx *= r; cy *= r
          let (sc, du) = taper(t)
          if sc < 0.02 { continue }
          let depth = (1 - rng.r(0, 0.06)) * sc
          let lp = p0 + u * t + v * (off + cx * W * 0.5 * depth)
          let ly = y0 + max(0, cy) * H * depth
          let nn2 = normalize(SIMD2(pow(abs(cx), e - 1) * (cx < 0 ? -1 : 1), pow(abs(cy), e - 1) * (cy < 0 ? -1 : 1)))
          let nrm = normalize(SIMD3(v.x * nn2.x, nn2.y, v.y * nn2.x) * sc + ua * du)
          // 잎 한 장 (4 x 2.5 cm), 법선 흔들기
          var nl = normalize(nrm + SIMD3(rng.r(-0.6, 0.6), rng.r(-0.6, 0.6), rng.r(-0.6, 0.6)))
          let a = normalize(cross(nl, SIMD3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1)))); nl = normalize(cross(a, cross(nl, a)))
          let w = normalize(cross(nl, a)), c3 = SIMD3<Float>(lp.x, ly, lp.y)
          let col = (bedLeaf ? SIMD3<Float>(0.0736, 0.0851, 0.0046) : SIMD3<Float>(0.0436, 0.0594, 0.0172)) * rng.r(0.7, 1.5) * SIMD3(rng.r(0.9, 1.15), 1, 1)   // 11-22: leaf "bed" = 화단 덮개 잎색 (ShrubBeds base, pano11764 r19 잼) — 한 장소 다듬은 관목은 한 색   // core_color (VR 잰 값, hedge meta) 와 같은 변주
          let Ll: Float = 0.04, Wl: Float = 0.025
          quad(c3 - a * Ll / 2, c3 - w * Wl / 2, c3 + a * Ll / 2, c3 + w * Wl / 2, nl, 0, packColor(col))
          nLeaves += 1
        }
      }
    }
    for wl in (J["walls"] as? [[String: Any]]) ?? [] {
      let pts = (wl["pts"] as! [[Double]]).map { SIMD2(Float($0[0]), Float($0[1])) }
      let y0 = Float(wl["base"] as! Double), y1 = Float(wl["top"] as! Double), t = Float(wl["thick"] as! Double)
      if let fr = wl["follow_road"] as? [Double], fr.count == 2, !roadT.isEmpty {   // 밑 / 위 = 차도 면 + fr (끝마다)
        let hy = pts.map { roadY($0.x, $0.y) ?? y0 }
        for k in 0..<(pts.count - 1) { boxS(pts[k], pts[k + 1], t, (hy[k] + Float(fr[0]), hy[k] + Float(fr[1])), (hy[k + 1] + Float(fr[0]), hy[k + 1] + Float(fr[1])), (wl["mat"] as? String) == "granite" ? 4 : 2) }
        continue
      }
      if (wl["mat"] as? String) == "granite" { for k in 0..<(pts.count - 1) { box(pts[k], pts[k + 1], t, y0, y1, 0, 4) }; continue }   // 화강 연석 (한 덩이)
      if (wl["mat"] as? String) == "rubble" {
        // 11-25: 갓 = 나무 벤치 널 (사진 pano11764: 화분 A az289 = 벽을 가로지르는 널, B az312 = 길이 방향 널). 널 폭 9 cm, 틈 1 cm, 두께 6 cm
        let across = (wl["boards"] as? String) == "across", bw: Float = 0.09, gap: Float = 0.01, cw = t + 0.06
        for k in 0..<(pts.count - 1) {
          box(pts[k], pts[k + 1], t, y0, y1 - 0.06, 0, 5)
          let a = pts[k], b = pts[k + 1], L = length(b - a), u = (b - a) / L
          if across {
            var s0: Float = 0
            while s0 < L - 0.02 { let s1 = min(L, s0 + bw); box(a + u * s0, a + u * s1, cw, y1 - 0.06, y1, 0, 6); s0 = s1 + gap }
          } else {
            let n = max(1, Int((cw + gap) / (bw + gap))), w = (cw - gap * Float(n - 1)) / Float(n)
            for i in 0..<n { let off = -cw / 2 + w / 2 + Float(i) * (w + gap); box(a, b, w, y1 - 0.06, y1, off, 6) }
          }
        }
        continue
      }   // 11-22: 납작 돌 쌓기 + 붉은 갈색 갓 (310 남쪽 화분, pano11764)
      for k in 0..<(pts.count - 1) { box(pts[k], pts[k + 1], t, y0, y1 - 0.05, 0, 2); box(pts[k], pts[k + 1], t + 0.04, y1 - 0.05, y1, 0, 3) }
    }
    var groups = [(start: Int, count: Int, mat: Int)](), flat = [UInt32]()
    for g in 0..<7 where !I[g].isEmpty { groups.append((flat.count, I[g].count, g)); flat += I[g] }
    guard !flat.isEmpty else { return 0 }
    var leaf = Material(); leaf.baseColor = SIMD4(1, 1, 1, 1); leaf.rough = 0.5; leaf.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    var core = Material(); core.baseColor = SIMD4(0.02, 0.025, 0.012, 1); core.rough = 0.95
    var brick = Material(); brick.baseColor = SIMD4(0.15, 0.065, 0.045, 1); brick.rough = 0.85; brick.texBase = tex.index("brick")   // pano11739 r17 짝: 색표 planter_brick (0.18, 0.055, 0.022) 은 주황이 셈 -> 사진 짙은 붉은 갈색 쪽 (어림)
    var cap = Material(); cap.baseColor = SIMD4(0.3, 0.29, 0.27, 1); cap.rough = 0.6; cap.texBase = tex.index("granite")
    var kerb = Material(); kerb.baseColor = SIMD4(0.37, 0.375, 0.37, 1); kerb.rough = 0.65; kerb.texBase = tex.index("granite_fine")   // 12-02 (pano11757 az305): 연석 = 보도 블록보다 조금 짙은 고운 연회색 화강 (사진 보도 대비 약 0.85, 어림). 전 0.3 + 1.5 m 결은 거친 얼룩
    let geo = B.addGeo(positions: P, normals: N, colors: C, indices: flat, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [leaf, core, brick, cap, kerb, { var m = Material(); m.baseColor = SIMD4(0.16, 0.15, 0.13, 1); m.rough = 0.85; m.texBase = tex.index("ledge"); return m }(),   // 11-25: 납작 돌 켜 쌓기 결 (tools/ledge_tex.py, pano11764 az295)
      { var m = Material(); m.baseColor = SIMD4(0.18, 0.075, 0.045, 1); m.rough = 0.65; return m }()], name: "hedges (photo)"))   // 11-25: 화분 갓 = 나무 벤치 널 (사진 pano11764 az295 갈색 널, 어림)
    return nLeaves
  }
}
