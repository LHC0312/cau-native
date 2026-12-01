// 사진 / 점군으로 잰 옹벽 (data/bank_wall.json): 돌 블록 앞면 + 갓돌 + 위 울타리, 옹벽 앞뒤 땅 고치기.
//  첫 대상: 310 동쪽 농구장 남쪽 옹벽 (VR pano11764 az130: 짙은 화강석 블록 + 밝은 줄눈, 위 검은 울타리). 사이트 자료에는 잔디 비탈뿐.
//  1 m 땅 격자로는 곧은 단을 못 만들어, 옹벽을 두께 2.2 m 덩어리로 짓고 그 안에서 땅이 오르게 함:
//    앞 (s > 0, 8 m 안) = min(땅, base), 덩어리 안 (-2.0 <= s <= 0) = min(땅, base), 뒤 (-5 < s < -2.0) = max(땅, top - 0.05)
import Foundation
import simd

enum BankWall {
  struct Wall { var foot: [SIMD2<Float>]; var front: SIMD2<Float>; var base: Float; var top: Float; var fence: Float; var block: SIMD2<Float> }
  static var walls = [Wall]()
  static var treeCfg: [String: Any]?

  static func load(root: URL) {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/bank_wall.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
    for w in (J["walls"] as? [[String: Any]]) ?? [] {
      let f = (w["foot"] as! [[Double]]).map { SIMD2(Float($0[0]), Float($0[1])) }
      let fr = w["front"] as! [Double], b = w["block"] as? [Double] ?? [0.78, 0.38]
      walls.append(Wall(foot: f, front: SIMD2(Float(fr[0]), Float(fr[1])), base: Float(w["base"] as! Double), top: Float(w["top"] as! Double), fence: Float(w["fence"] as? Double ?? 0), block: SIMD2(Float(b[0]), Float(b[1]))))
    }
    treeCfg = J["trees"] as? [String: Any]
  }

  // 점 p 에서 꺾은선까지 부호 거리 (앞 = +) 와 꺾은선 안 (끝 넘지 않음) 여부
  static func signedDist(_ w: Wall, _ p: SIMD2<Float>) -> (Float, Bool) {
    var best: Float = .infinity, sgn: Float = 1, inside = false
    let fsign: Float = {
      let u = normalize(w.foot[1] - w.foot[0]), v = SIMD2(-u.y, u.x)
      return dot(w.front - w.foot[0], v) > 0 ? 1 : -1
    }()
    for k in 0..<(w.foot.count - 1) {
      let a = w.foot[k], b = w.foot[k + 1], ab = b - a, L = length(ab), u = ab / L
      let t = dot(p - a, u), tc = max(0, min(L, t)), q = a + u * tc, dd = length(p - q)
      if dd < best { best = dd; let v = SIMD2(-u.y, u.x); sgn = dot(p - q, v) * fsign >= 0 ? 1 : -1; inside = (t >= -0.01 && t <= L + 0.01) || (k > 0 && t < 0) || (k < w.foot.count - 2 && t > L) }
    }
    return (best * sgn, inside)
  }

  static func shapeTerrain(_ G: inout GroundInfo) -> Int {
    var n = 0
    for w in walls {
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for p in w.foot { lo = min(lo, p); hi = max(hi, p) }
      lo -= 9; hi += 9
      let i0 = max(0, Int((lo.x - G.x0) / G.d)), i1 = min(G.nx - 1, Int((hi.x - G.x0) / G.d) + 1)
      let j0 = max(0, Int((lo.y - G.z0) / G.d)), j1 = min(G.nz - 1, Int((hi.y - G.z0) / G.d) + 1)
      for j in j0...j1 { for i in i0...i1 {
        let p = SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d)
        let (s, inside) = signedDist(w, p); if !inside { continue }
        let q = j * G.nx + i, h0 = G.h[q]
        if s > 0 && s <= 8 { G.h[q] = min(h0, w.base) }
        else if s <= 0 && s >= -2.0 { G.h[q] = min(h0, w.base) }
        else if s < -2.0 && s > -5 { G.h[q] = max(h0, w.top - 0.05) }
        if G.h[q] != h0 { n += 1 }
      } }
    }
    return n
  }

  static func add(_ B: MeshBuilder, tex: TextureLib) -> Int {
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [[UInt32]](repeating: [], count: 4)   // 0 블록, 1 줄눈 / 몸, 2 갓돌, 3 울타리
    var rng = SplitMix(s: 2025)
    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ n: SIMD3<Float>, _ g: Int, _ col: SIMD3<Float> = SIMD3(1, 1, 1)) {
      let s = UInt32(P.count), cc = packColor(col); P += [a, b, c, d]; N += [n, n, n, n]; C += [cc, cc, cc, cc]
      if dot(cross(b - a, c - a), n) >= 0 { I[g] += [s, s + 1, s + 2, s, s + 2, s + 3] } else { I[g] += [s, s + 2, s + 1, s, s + 3, s + 2] }
    }
    var nb = 0
    for w in walls {
      let fsign: Float = { let u = normalize(w.foot[1] - w.foot[0]), v = SIMD2(-u.y, u.x); return dot(w.front - w.foot[0], v) > 0 ? 1 : -1 }()
      let T: Float = 2.2, H = w.top - w.base, y0 = w.base - 0.3
      var along: Float = 0
      for k in 0..<(w.foot.count - 1) {
        let a = w.foot[k], b = w.foot[k + 1], L = length(b - a), u = (b - a) / L
        let nf = SIMD2(-u.y, u.x) * fsign            // 앞 법선
        let n3 = SIMD3(nf.x, 0, nf.y), u3 = SIMD3(u.x, 0, u.y)
        func P3(_ t: Float, _ s: Float, _ y: Float) -> SIMD3<Float> { let q = a + u * t + nf * s; return SIMD3(q.x, y, q.y) }
        // 몸 (줄눈 색 앞면 + 갓돌 밑 뒤 덩어리). 꺾인 곳 틈: 양 끝 5 cm 늘림
        let e0: Float = k == 0 ? 0 : -0.05, e1: Float = k == w.foot.count - 2 ? L : L + 0.05
        quad(P3(e0, -0.02, y0), P3(e1, -0.02, y0), P3(e1, -0.02, w.top - 0.12), P3(e0, -0.02, w.top - 0.12), n3, 1)
        // 블록: 줄마다 반 칸 어긋남 + 폭 흔들기, 블록은 줄눈면 앞 2~4 cm
        let bw = w.block.x, bh = w.block.y, gap: Float = 0.022
        var row = 0, y = y0
        while y < w.top - 0.12 - 0.05 {
          let yh = min(bh, w.top - 0.12 - y)
          var t = e0 - (row % 2 == 0 ? 0 : bw * 0.5) - (along.truncatingRemainder(dividingBy: bw))
          while t < e1 {
            let wdt = bw * rng.r(0.75, 1.3)
            let t0 = max(t, e0) + gap * 0.5, t1 = min(t + wdt, e1) - gap * 0.5
            if t1 - t0 > 0.05 {
              let s = rng.r(0.02, 0.045), ya = y + gap * 0.5, yb = y + yh - gap * 0.5
              let g = rng.r(0.5, 1.0), tint = rng.r(-0.04, 0.04)
              let col = SIMD3<Float>(g * (1 + tint), g, g * (1 - tint))
              quad(P3(t0, s, ya), P3(t1, s, ya), P3(t1, s, yb), P3(t0, s, yb), n3, 0, col)
              // 블록 옆면 (그늘 줄눈)
              quad(P3(t0, -0.02, yb), P3(t1, -0.02, yb), P3(t1, s, yb), P3(t0, s, yb), SIMD3(0, 1, 0), 0, col)
              quad(P3(t0, -0.02, ya), P3(t0, -0.02, yb), P3(t0, s, yb), P3(t0, s, ya), -u3, 0, col)
              quad(P3(t1, -0.02, ya), P3(t1, s, ya), P3(t1, s, yb), P3(t1, -0.02, yb), u3, 0, col)
              nb += 1
            }
            t += wdt
          }
          y += yh; row += 1
        }
        // 갓돌 (앞 6 cm 내밈, 두께 0.12)
        let ct = w.top - 0.12
        quad(P3(e0, 0.06, w.top), P3(e1, 0.06, w.top), P3(e1, -T, w.top), P3(e0, -T, w.top), SIMD3(0, 1, 0), 2)
        quad(P3(e0, 0.06, ct), P3(e1, 0.06, ct), P3(e1, 0.06, w.top), P3(e0, 0.06, w.top), n3, 2)
        quad(P3(e0, 0.06, ct), P3(e1, 0.06, ct), P3(e1, -0.02, ct), P3(e0, -0.02, ct), SIMD3(0, -1, 0), 2)
        // 끝 옆면
        if k == 0 { quad(P3(0, 0.06, y0), P3(0, -T, y0), P3(0, -T, w.top), P3(0, 0.06, w.top), -u3, 1) }
        if k == w.foot.count - 2 { quad(P3(L, 0.06, y0), P3(L, -T, y0), P3(L, -T, w.top), P3(L, 0.06, w.top), u3, 1) }
        // 울타리: 기둥 2.4 m, 세로살 0.12 m (지름 2 cm 납작살), 위 / 아래 띠. 갓돌 안쪽 0.25 m
        if w.fence > 0 {
          let fs: Float = -0.25, fy0 = w.top, fy1 = w.top + w.fence
          var t: Float = 0.06
          while t < L {
            let isPost = Int((along + t) / 0.12) % 20 == 0
            let hw: Float = isPost ? 0.03 : 0.009
            quad(P3(t - hw, fs, fy0), P3(t + hw, fs, fy0), P3(t + hw, fs, fy1), P3(t - hw, fs, fy1), n3, 3)
            quad(P3(t, fs - hw, fy0), P3(t, fs + hw, fy0), P3(t, fs + hw, fy1), P3(t, fs - hw, fy1), u3, 3)
            t += 0.12
          }
          for ry in [fy0 + 0.1, fy1 - 0.05] { quad(P3(0, fs + 0.012, ry - 0.025), P3(L, fs + 0.012, ry - 0.025), P3(L, fs + 0.012, ry + 0.025), P3(0, fs + 0.012, ry + 0.025), n3, 3) }
        }
        along += L
        _ = H
      }
    }
    guard !P.isEmpty else { return 0 }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)]()
    for g in 0..<4 where !I[g].isEmpty { gr.append((flat.count, I[g].count, g)); flat += I[g] }
    // 재질 (어림): 블록 = 짙은 회색 화강석 (사진: 그늘에서 줄눈보다 훨씬 어두움), 줄눈 = 밝은 회색 모르타르, 갓돌 = 밝은 화강석, 울타리 = 검은 도장 쇠
    var blk = Material(); blk.baseColor = SIMD4(0.10, 0.10, 0.104, 1); blk.rough = 0.8; blk.texBase = tex.index("granite"); blk.flags = MatFlag.vcol
    var mor = Material(); mor.baseColor = SIMD4(0.32, 0.31, 0.29, 1); mor.rough = 0.9; mor.texBase = tex.index("concrete"); mor.flags = MatFlag.vcol
    var cap = Material(); cap.baseColor = SIMD4(0.28, 0.275, 0.26, 1); cap.rough = 0.7; cap.texBase = tex.index("granite"); cap.flags = MatFlag.vcol
    var fen = Material(); fen.baseColor = SIMD4(0.025, 0.026, 0.028, 1); fen.rough = 0.45; fen.metal = 0.3; fen.flags = MatFlag.vcol | MatFlag.double
    let geo = B.addGeo(positions: P, normals: N, colors: C, indices: flat, groups: gr)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [blk, mor, cap, fen], name: "bank wall"))
    return nb
  }

  // 둑 위 나무 자리 (trees.json 꼴 사전) — Forest.add 가 더해 씀
  static func extraTrees(_ G: GroundInfo) -> [[String: Any]] {
    guard let c = treeCfg, let box = c["box"] as? [Double] else { return [] }
    let sp = Float(c["spacing"] as? Double ?? 5.5), top = (c["top"] as? [Double]) ?? [49, 54], cr = (c["cr"] as? [Double]) ?? [3, 4]
    var rng = SplitMix(s: 9090), out = [[String: Any]]()
    var z = Float(box[1]) + sp * 0.4
    var row = 0
    while z < Float(box[3]) {
      var x = Float(box[0]) + (row % 2 == 0 ? sp * 0.3 : sp * 0.8)
      while x < Float(box[2]) {
        let px = x + rng.r(-1.2, 1.2), pz = z + rng.r(-1.0, 1.0)
        // 옹벽 위 덩어리 (뒤 2.2 m) 에는 안 심음
        var ok = true
        for w in walls { let (s, ins) = signedDist(w, SIMD2(px, pz)); if ins && s > -2.8 { ok = false } }
        if ok {
          let y0 = Campus.height(G, px, pz)
          let tp = Double(rng.r(Float(top[0]), Float(top[1])))
          out.append(["x": Double(px), "z": Double(pz), "y0": Double(y0) - 0.1, "top": tp, "cr": Double(rng.r(Float(cr[0]), Float(cr[1]))), "sp": c["sp"] as? String ?? "conic"])
        }
        x += sp
      }
      z += sp * 0.87; row += 1
    }
    return out
  }
}
