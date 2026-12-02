// 사진에서 잰 외장 덧붙임 (data/facade_overlay.json): lite 건물 각기둥 벽 앞 몇 cm 에 판 / 띠 / 둥근 창 / 덧상자를 얹음.
//  lite 건물은 동마다 벽 재질 하나라, 한 면 안에서 다른 재질 (104 서쪽 끝 베이지 세로골 판, 둥근 창 계단탑, 흰 층 띠) 을 이렇게 더함.
//  항목 종류:
//   panel: seg [[x,z],[x,z]] 면, t0..t1 (seg 안 비율), y0..y1, off (벽 밖 m), albedo, rough, ribs {pitch, depth, width} (세로골), joints {pitch, albedo} (가로 이음)
//   bands: seg, ys [...], h (띠 높이), off, depth (내밈), albedo
//   discs: seg, at [[t, y], ...], r, albedo, rough (둥근 창: 어두운 유리 + 틀)
//   box: poly [[x,z]...], y0, y1, albedo, tex
//  out: [x, z] = 면 바깥 (보는 쪽) 점 하나
import Foundation
import simd

enum FacadeOverlay {
  static func add(_ B: MeshBuilder, root: URL, tex: TextureLib) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/facade_overlay.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let items = J["items"] as? [[String: Any]] else { return 0 }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]]()
    var mats = [Material]()
    func mat(_ a: [Double], rough: Float, texName: String? = nil, window: Bool = false) -> Int {
      var m = Material(); m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = rough
      if let t = texName { m.texBase = tex.index(t) }
      if window { m.flags = MatFlagX.window }
      mats.append(m); I.append([]); return mats.count - 1
    }
    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ e: SIMD3<Float>, _ n: SIMD3<Float>, _ g: Int) {
      let s = UInt32(P.count); P += [a, b, c, e]; N += [n, n, n, n]
      if dot(cross(b - a, c - a), n) >= 0 { I[g] += [s, s + 1, s + 2, s, s + 2, s + 3] } else { I[g] += [s, s + 2, s + 1, s, s + 3, s + 2] }
    }
    func frame(_ it: [String: Any]) -> (SIMD2<Float>, SIMD2<Float>, Float, SIMD2<Float>) {
      let sg = it["seg"] as! [[Double]], a = SIMD2(Float(sg[0][0]), Float(sg[0][1])), b = SIMD2(Float(sg[1][0]), Float(sg[1][1]))
      let L = length(b - a), u = (b - a) / L
      var n = SIMD2(-u.y, u.x)
      if let o = it["out"] as? [Double], dot(SIMD2(Float(o[0]), Float(o[1])) - a, n) < 0 { n = -n }
      return (a, u, L, n)
    }
    var cnt = 0
    var GP = [SIMD3<Float>]()   // 12-02 유리 난간판 (따로 인스턴스: 유리 재질이 섞이면 인스턴스 전체가 유리 마스크)
    for it in items {
      let kind = it["type"] as? String ?? ""
      if kind == "glassrail" {   // 유리 난간: pts [[x,z],[x,z]], 밑 b [ya, yb], 위 t [ya, yb] — 유리판 + 위 스테인리스 손잡이 (지름 5 cm) + 기둥 (간격 post, 어림)
        let pt = it["pts"] as! [[Double]], a = SIMD2(Float(pt[0][0]), Float(pt[0][1])), b = SIMD2(Float(pt[1][0]), Float(pt[1][1]))
        let bb = (it["b"] as! [Double]).map { Float($0) }, tt = (it["t"] as! [Double]).map { Float($0) }
        func Q(_ q: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { SIMD3(q.x, y, q.y) }
        GP += [Q(a, bb[0]), Q(b, bb[1]), Q(b, tt[1] - 0.06), Q(a, bb[0]), Q(b, tt[1] - 0.06), Q(a, tt[0] - 0.06)]
        let g = mat([0.62, 0.63, 0.64], rough: 0.2); mats[g].metal = 1
        let u = normalize(b - a), v = SIMD2<Float>(-u.y, u.x), r: Float = 0.025
        func bar(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ y0a: Float, _ y0b: Float, _ y1a: Float, _ y1b: Float, _ w: Float) {
          let d = normalize(p1 - p0), n = SIMD2<Float>(-d.y, d.x) * w
          quad(Q(p0 - n, y1a), Q(p1 - n, y1b), Q(p1 + n, y1b), Q(p0 + n, y1a), SIMD3(0, 1, 0), g)
          quad(Q(p0 - n, y0a), Q(p1 - n, y0b), Q(p1 - n, y1b), Q(p0 - n, y1a), SIMD3(-n.x, 0, -n.y) / w, g)
          quad(Q(p0 + n, y0a), Q(p1 + n, y0b), Q(p1 + n, y1b), Q(p0 + n, y1a), SIMD3(n.x, 0, n.y) / w, g)
        }
        bar(a, b, tt[0] - 2 * r, tt[1] - 2 * r, tt[0], tt[1], r)   // 손잡이
        let L = length(b - a), post = Float(it["post"] as? Double ?? 1.5), np = max(1, Int((L / post).rounded()))
        for k in 0...np { let t = Float(k) / Float(np), c = a + (b - a) * t, y0 = bb[0] + (bb[1] - bb[0]) * t, y1 = tt[0] + (tt[1] - tt[0]) * t
          bar(c - u * 0.02, c + u * 0.02, y0, y0, y1, y1, 0.02) }
        _ = v
        cnt += 1; continue
      }
      let alb = it["albedo"] as? [Double] ?? [0.5, 0.5, 0.5], rough = Float(it["rough"] as? Double ?? 0.8)
      switch kind {
      case "panel":
        let (a, u, L, n) = frame(it), off = Float(it["off"] as? Double ?? 0.03)
        let t0 = Float(it["t0"] as? Double ?? 0) * L, t1 = Float(it["t1"] as? Double ?? 1) * L
        let y0 = Float(it["y0"] as! Double), y1 = Float(it["y1"] as! Double)
        let n3 = SIMD3(n.x, 0, n.y), u3 = SIMD3(u.x, 0, u.y)
        func p(_ t: Float, _ y: Float, _ o: Float) -> SIMD3<Float> { let q = a + u * t + n * o; return SIMD3(q.x, y, q.y) }
        let g = mat(alb, rough: rough, texName: it["tex"] as? String)
        quad(p(t0, y0, off), p(t1, y0, off), p(t1, y1, off), p(t0, y1, off), n3, g)
        if let rb = it["ribs"] as? [String: Any] {   // 세로골: 판 앞 작은 각진 골 (폭 w, 깊이 dp, 간격 pitch)
          let pitch = Float(rb["pitch"] as? Double ?? 0.2), dp = Float(rb["depth"] as? Double ?? 0.03), w = Float(rb["width"] as? Double ?? 0.06)
          var t = t0 + pitch * 0.5
          while t < t1 - w {
            quad(p(t, y0, off + dp), p(t + w, y0, off + dp), p(t + w, y1, off + dp), p(t, y1, off + dp), n3, g)
            quad(p(t, y0, off), p(t, y0, off + dp), p(t, y1, off + dp), p(t, y1, off), -u3, g)
            quad(p(t + w, y0, off), p(t + w, y1, off), p(t + w, y1, off + dp), p(t + w, y0, off + dp), u3, g)
            t += pitch
          }
        }
        if let jt = it["joints"] as? [String: Any] {   // 가로 이음 (어두운 가는 줄)
          let pitch = Float(jt["pitch"] as? Double ?? 3.5), ja = jt["albedo"] as? [Double] ?? [0.08, 0.08, 0.08]
          let gj = mat(ja, rough: 0.9)
          var y = y0 + pitch
          let dp = Float((it["ribs"] as? [String: Any])?["depth"] as? Double ?? 0) + 0.005
          while y < y1 - 0.1 { quad(p(t0, y - 0.025, off + dp), p(t1, y - 0.025, off + dp), p(t1, y + 0.025, off + dp), p(t0, y + 0.025, off + dp), n3, gj); y += pitch }
        }
        cnt += 1
      case "bands":
        let (a, u, L, n) = frame(it), off = Float(it["off"] as? Double ?? 0.0), dp = Float(it["depth"] as? Double ?? 0.04), h = Float(it["h"] as? Double ?? 0.15)
        let n3 = SIMD3(n.x, 0, n.y)
        func p(_ t: Float, _ y: Float, _ o: Float) -> SIMD3<Float> { let q = a + u * t + n * o; return SIMD3(q.x, y, q.y) }
        let g = mat(alb, rough: rough, texName: it["tex"] as? String)
        for yv in (it["ys"] as? [Double]) ?? [] {
          let y = Float(yv)
          let ya: Float = y - h / 2, yb: Float = y + h / 2, od: Float = off + dp
          quad(p(0, ya, od), p(L, ya, od), p(L, yb, od), p(0, yb, od), n3, g)
          quad(p(0, yb, off), p(L, yb, off), p(L, yb, od), p(0, yb, od), SIMD3<Float>(0, 1, 0), g)
          quad(p(0, ya, off), p(0, ya, od), p(L, ya, od), p(L, ya, off), SIMD3<Float>(0, -1, 0), g)
          cnt += 1
        }
      case "discs":
        let (a, u, L, n) = frame(it), off = Float(it["off"] as? Double ?? 0.02), r = Float(it["r"] as? Double ?? 0.5)
        let n3 = SIMD3(n.x, 0, n.y), u3 = SIMD3(u.x, 0, u.y), up = SIMD3<Float>(0, 1, 0)
        let gg = mat(alb, rough: rough, window: !(it["solid"] as? Bool ?? false)), gf = mat(it["frame"] as? [Double] ?? [0.5, 0.5, 0.5], rough: 0.5)   // solid = 창 재질 대신 불투명 (아치 문)
        for at in (it["at"] as? [[Double]]) ?? [] {
          let q = a + u * (Float(at[0]) * L) + n * off, c = SIMD3(q.x, Float(at[1]), q.y)
          let segs = 24
          for k in 0..<segs {   // 유리 원판 (조금 들어감) + 틀 고리
            let a0 = Float(k) / Float(segs) * 2 * .pi, a1 = Float(k + 1) / Float(segs) * 2 * .pi
            let d0 = u3 * cos(a0) + up * sin(a0), d1 = u3 * cos(a1) + up * sin(a1)
            let cb: SIMD3<Float> = c - n3 * 0.04
            let r0: SIMD3<Float> = d0 * r, r1: SIMD3<Float> = d1 * r, ro0: SIMD3<Float> = d0 * (r + 0.06), ro1: SIMD3<Float> = d1 * (r + 0.06)
            let s = UInt32(P.count); P += [cb, cb + r0, cb + r1]; N += [n3, n3, n3]
            let ccw: Bool = dot(cross(d0, d1), n3) >= 0
            I[gg] += ccw ? [s, s + 1, s + 2] : [s, s + 2, s + 1]
            quad(c + r0, c + r1, c + ro1, c + ro0, n3, gf)
            let inn: SIMD3<Float> = -(d0 + d1) * 0.5
            quad(cb + r0, cb + r1, c + r1, c + r0, inn, gf)
          }
          cnt += 1
        }
      case "wall":   // 기운 담 (경사로 난간벽): pts [[x,z],[x,z]], 끝마다 밑 / 위 y (b [y0a, y0b], t [y1a, y1b]), 두께 thick, 갓 cap {over, h, albedo}
        let pt = it["pts"] as! [[Double]], a = SIMD2(Float(pt[0][0]), Float(pt[0][1])), b = SIMD2(Float(pt[1][0]), Float(pt[1][1]))
        let bb = it["b"] as! [Double], tt = it["t"] as! [Double], th = Float(it["thick"] as? Double ?? 0.3)
        let u = normalize(b - a), v = SIMD2<Float>(-u.y, u.x)
        let g = mat(alb, rough: rough, texName: it["tex"] as? String)
        func slab(_ w: Float, _ yb0: Float, _ yb1: Float, _ yt0: Float, _ yt1: Float, _ ext: Float, _ gi: Int) {
          let a2 = a - u * ext, b2 = b + u * ext
          let L0 = a2 - v * (w / 2), L1 = b2 - v * (w / 2), R0 = a2 + v * (w / 2), R1 = b2 + v * (w / 2)
          func P(_ q: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { SIMD3(q.x, y, q.y) }
          let v3 = SIMD3<Float>(v.x, 0, v.y), u3 = SIMD3<Float>(u.x, 0, u.y)
          quad(P(L0, yb0), P(L1, yb1), P(L1, yt1), P(L0, yt0), -v3, gi)
          quad(P(R0, yb0), P(R1, yb1), P(R1, yt1), P(R0, yt0), v3, gi)
          quad(P(L0, yt0), P(L1, yt1), P(R1, yt1), P(R0, yt0), SIMD3<Float>(0, 1, 0), gi)
          quad(P(L0, yb0), P(R0, yb0), P(R0, yt0), P(L0, yt0), -u3, gi)
          quad(P(L1, yb1), P(R1, yb1), P(R1, yt1), P(L1, yt1), u3, gi)
        }
        let y0a = Float(bb[0]), y0b = Float(bb[1]), y1a = Float(tt[0]), y1b = Float(tt[1])
        if let cp = it["cap"] as? [String: Any] {
          let ch = Float(cp["h"] as? Double ?? 0.08), ov = Float(cp["over"] as? Double ?? 0.03)
          let gc = mat(cp["albedo"] as? [Double] ?? alb, rough: 0.55, texName: it["tex"] as? String)
          slab(th, y0a, y0b, y1a - ch, y1b - ch, 0, g)
          slab(th + 2 * ov, y1a - ch, y1b - ch, y1a, y1b, ov, gc)
        } else { slab(th, y0a, y0b, y1a, y1b, 0, g) }
        cnt += 1
      case "windows":   // 창 격자: seg 위 t0..t1 (m) 를 pitch 마다 폭 w 창, rows [[y0, y1], ...] 층마다. 어두운 실내 유리 (창 재질) + 밝은 틀
        let (a, u, L, n) = frame(it), off = Float(it["off"] as? Double ?? 0.03)
        let t0 = Float(it["t0"] as? Double ?? 0), t1 = min(L, Float(it["t1"] as? Double ?? Double(L))), pitch = Float(it["pitch"] as? Double ?? 3), w = Float(it["w"] as? Double ?? 1.5)
        let n3 = SIMD3(n.x, 0, n.y)
        func p(_ t: Float, _ y: Float, _ o: Float) -> SIMD3<Float> { let q = a + u * t + n * o; return SIMD3(q.x, y, q.y) }
        let gg = mat(alb, rough: 0.03, window: true), gf = mat(it["frame"] as? [Double] ?? [0.45, 0.45, 0.43], rough: 0.5)
        for r in (it["rows"] as? [[Double]]) ?? [] {
          let y0 = Float(r[0]), y1 = Float(r[1])
          var t = t0
          while t + w <= t1 {
            quad(p(t, y0, off), p(t + w, y0, off), p(t + w, y1, off), p(t, y1, off), n3, gg)
            let fw: Float = 0.06, of2: Float = off + 0.02
            quad(p(t - fw, y0 - fw, of2), p(t + w + fw, y0 - fw, of2), p(t + w + fw, y0, of2), p(t - fw, y0, of2), n3, gf)
            quad(p(t - fw, y1, of2), p(t + w + fw, y1, of2), p(t + w + fw, y1 + fw, of2), p(t - fw, y1 + fw, of2), n3, gf)
            quad(p(t - fw, y0, of2), p(t, y0, of2), p(t, y1, of2), p(t - fw, y1, of2), n3, gf)
            quad(p(t + w, y0, of2), p(t + w + fw, y0, of2), p(t + w + fw, y1, of2), p(t + w, y1, of2), n3, gf)
            quad(p(t + w * 0.5 - 0.025, y0, of2), p(t + w * 0.5 + 0.025, y0, of2), p(t + w * 0.5 + 0.025, y1, of2), p(t + w * 0.5 - 0.025, y1, of2), n3, gf)   // 가운데 세로살
            cnt += 1; t += pitch
          }
        }
      case "crown":   // 위로 벌어지는 네 판 왕관 (밑 줄기 네모 stem -> 위 네모 top_u x top_v, 높이 h) + 판마다 시계 고리 + 위 모서리 / 변 가운데 흰 공
        let c = it["c"] as! [Double], ax = it["u"] as! [Double]
        let y0 = Float(it["y0"] as! Double), h = Float(it["h"] as! Double)
        let stem = Float(it["stem"] as? Double ?? 2.2), tu = Float(it["top_u"] as! Double), tv = Float(it["top_v"] as! Double)
        let cen = SIMD2<Float>(Float(c[0]), Float(c[1]))
        let uu: SIMD2<Float> = normalize(SIMD2<Float>(Float(ax[0]), Float(ax[1])))
        let vv = SIMD2<Float>(-uu.y, uu.x)
        func P3(_ q: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { SIMD3<Float>(q.x, y, q.y) }
        func corner(_ su: Float, _ sv: Float, _ hu: Float, _ hv: Float) -> SIMD2<Float> { let a: SIMD2<Float> = uu * (su * hu); let b: SIMD2<Float> = vv * (sv * hv); return cen + a + b }
        let sg: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        let lo: [SIMD2<Float>] = sg.map { corner($0.0, $0.1, stem / 2, stem / 2) }
        let hi: [SIMD2<Float>] = sg.map { corner($0.0, $0.1, tu / 2, tv / 2) }
        let gw = mat(alb, rough: rough), gd = mat(it["dial"] as? [Double] ?? [0.05, 0.055, 0.06], rough: 0.4)
        let yt: Float = y0 + h
        // 아래 치마: 탑 윗면 네모 (base_u x base_v) 에서 허리 (stem, 높이 waist) 로 좁아짐 (드론 B24_001335: 모래시계 꼴, 어림)
        let bu = Float(it["base_u"] as? Double ?? 0), bv = Float(it["base_v"] as? Double ?? 0), yw = y0 + Float(it["waist"] as? Double ?? 0)
        if bu > 0 {
          let bs: [SIMD2<Float>] = sg.map { corner($0.0, $0.1, bu / 2, bv / 2) }
          for i in 0..<4 { let j = (i + 1) % 4; let mo: SIMD2<Float> = (bs[i] + bs[j]) * 0.5 - cen; quad(P3(bs[i], y0), P3(bs[j], y0), P3(lo[j], yw), P3(lo[i], yw), normalize(SIMD3<Float>(mo.x, 0.3, mo.y)), gw) }
        }
        for i in 0..<4 {
          let j = (i + 1) % 4
          let mo: SIMD2<Float> = (hi[i] + hi[j]) * 0.5 - cen
          let outN: SIMD3<Float> = normalize(SIMD3<Float>(mo.x, 0, mo.y))
          quad(P3(lo[i], yw), P3(lo[j], yw), P3(hi[j], yt), P3(hi[i], yt), outN, gw)
          let t: Float = 0.62
          let a0: SIMD2<Float> = lo[i] + (hi[i] - lo[i]) * t   // 판 위 비율 (허리 ~ 위)
          let a1: SIMD2<Float> = lo[j] + (hi[j] - lo[j]) * t
          let mid: SIMD2<Float> = (a0 + a1) * 0.5
          let wdt: Float = simd_length(a1 - a0)
          let e2: SIMD2<Float> = simd_normalize(a1 - a0)
          let e1 = SIMD3<Float>(e2.x, 0, e2.y)
          let up0 = SIMD3<Float>(0, 1, 0)
          let up: SIMD3<Float> = simd_normalize(up0 - outN * simd_dot(up0, outN))
          let r: Float = wdt * 0.3
          let off2: SIMD2<Float> = simd_normalize(mo) * 0.25
          let cc: SIMD3<Float> = P3(mid + off2, yw + (yt - yw) * t)
          for k in 0..<20 {
            let q0 = Float(k) / 20 * 2 * Float.pi, q1 = Float(k + 1) / 20 * 2 * Float.pi
            let d0: SIMD3<Float> = e1 * cos(q0) + up * sin(q0)
            let d1: SIMD3<Float> = e1 * cos(q1) + up * sin(q1)
            quad(cc + d0 * r, cc + d1 * r, cc + d1 * (r + 0.12), cc + d0 * (r + 0.12), outN, gd)
          }
          let hand0: SIMD3<Float> = cc + up * 0.02, hand1: SIMD3<Float> = cc + up * (r * 0.8), side: SIMD3<Float> = e1 * 0.06
          quad(hand0, hand1, hand1 + side, hand0 + side, outN, gd)
        }
        let ballR: Float = 0.4
        for i in 0..<4 { for tt in [Float(0), 0.5] {
          let q: SIMD2<Float> = hi[i] + (hi[(i + 1) % 4] - hi[i]) * tt
          let c3: SIMD3<Float> = P3(q, yt + ballR)
          func sp(_ a: Int, _ b: Int) -> SIMD3<Float> { let th = Float(a) / 10 * 2 * Float.pi, ph = Float(b) / 6 * Float.pi; return SIMD3<Float>(sin(ph) * cos(th), cos(ph), sin(ph) * sin(th)) }
          for k in 0..<10 { for l in 0..<6 {
            let n0 = sp(k, l), n1 = sp(k + 1, l), n2 = sp(k + 1, l + 1), n3 = sp(k, l + 1)
            quad(c3 + n0 * ballR, c3 + n1 * ballR, c3 + n2 * ballR, c3 + n3 * ballR, simd_normalize(n0 + n2), gw)
          } }
        } }
        cnt += 1
      case "box":
        let poly = (it["poly"] as! [[Double]]).map { SIMD2(Float($0[0]), Float($0[1])) }
        let y0 = Float(it["y0"] as! Double), y1 = Float(it["y1"] as! Double)
        let g = mat(alb, rough: rough, texName: it["tex"] as? String)
        let c = poly.reduce(SIMD2<Float>(0, 0), +) / Float(poly.count)
        for k in 0..<poly.count {
          let a = poly[k], b = poly[(k + 1) % poly.count], t = normalize(b - a)
          var n = SIMD2(-t.y, t.x); if dot(n, (a + b) / 2 - c) < 0 { n = -n }
          quad(SIMD3(a.x, y0, a.y), SIMD3(b.x, y0, b.y), SIMD3(b.x, y1, b.y), SIMD3(a.x, y1, a.y), SIMD3(n.x, 0, n.y), g)
        }
        for k in 1..<(poly.count - 1) { let s = UInt32(P.count); P += [SIMD3(poly[0].x, y1, poly[0].y), SIMD3(poly[k].x, y1, poly[k].y), SIMD3(poly[k + 1].x, y1, poly[k + 1].y)]; N += [SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0)]; I[g] += [s, s + 2, s + 1] }
        if it["bottom"] as? Bool ?? false {   // 12-02: 밑면 (차양처럼 올려다보는 상자)
          for k in 1..<(poly.count - 1) { let s = UInt32(P.count); P += [SIMD3(poly[0].x, y0, poly[0].y), SIMD3(poly[k + 1].x, y0, poly[k + 1].y), SIMD3(poly[k].x, y0, poly[k].y)]; N += [SIMD3(0, -1, 0), SIMD3(0, -1, 0), SIMD3(0, -1, 0)]; I[g] += [s, s + 1, s + 2] }
        }
        cnt += 1
      default: break
      }
    }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)]()
    for g in 0..<I.count where !I[g].isEmpty { gr.append((flat.count, I[g].count, g)); flat += I[g] }
    guard !flat.isEmpty else { return 0 }
    for k in mats.indices { mats[k].flags |= MatFlag.double }
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: gr)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "facade overlay"))
    if !GP.isEmpty {
      var nrm = [SIMD3<Float>](); var k = 0
      while k + 2 < GP.count { let n = normalize(cross(GP[k + 1] - GP[k], GP[k + 2] - GP[k])); nrm += [n, n, n]; k += 3 }
      let gg = B.addGeo(positions: GP, normals: nrm, indices: (0..<UInt32(GP.count)).map { $0 }, groups: [(0, GP.count, 0)])
      var gm = Material(); gm.baseColor = SIMD4(0.85, 0.9, 0.9, 1); gm.rough = 0.02; gm.transmission = 0.88; gm.ior = 1.5; gm.flags = MatFlag.glass | MatFlag.double
      B.objs.append(ObjRec(geo: gg, xforms: [matrix_identity_float4x4], tints: [], mats: [gm], name: "facade overlay glass"))
    }
    return cnt
  }
}
