// 사진에서 잰 땅 위 표시 (data/ground_marks.json): 꺾은선을 폭 w 띠로 캠퍼스 땅 윗면 + 5 mm 에 깜 (점자 블록 줄 등).
//  재질 = data/campus/mats.json 의 같은 이름 (색 / 거칠기 / 질감). 점자 블록은 0.3 m 칸마다 가는 홈 (줄눈) 을 둠.
//  캠퍼스 타일 윗면이 이미 같은 재질인 칸은 건너뜀 (겹침 방지)
import Foundation
import CoreGraphics
import ImageIO
import simd

enum GroundMarks {
  static func add(_ B: MeshBuilder, root: URL, G: GroundInfo, tex: TextureLib) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/ground_marks.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let lines = J["lines"] as? [[String: Any]] else { return 0 }
    let MJ = (try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("data/campus/mats.json")))) as? [String: Any]
    let M = MJ?["mats"] as? [String: [String: Any]] ?? [:]
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]](), mats = [Material](), byMat = [String: Int]()
    var n = 0
    for ln in lines {
      let key = ln["mat"] as? String ?? "mark_tactile"
      if byMat[key] == nil {
        var m = Material(); let v = M[key]; let a = (v?["albedo"] as? [Double]) ?? [0.72, 0.4, 0.09]
        m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = Float(v?["rough"] as? Double ?? 0.6)
        if let t = v?["tex"] as? String { m.texBase = tex.index(t) }
        byMat[key] = mats.count; mats.append(m); I.append([])
        var j = Material(); j.baseColor = SIMD4(SIMD3<Float>(Float(a[0]), Float(a[1]), Float(a[2])) * 0.45, 1); j.rough = 0.9   // 칸 사이 줄눈 (어두운 같은 색, 어림)
        byMat[key + "|joint"] = mats.count; mats.append(j); I.append([])
      }
      let g = byMat[key]!, gj = byMat[key + "|joint"]!
      let pts = (ln["pts"] as! [[Double]]).map { SIMD2(Float($0[0]), Float($0[1])) }
      let w = Float(ln["w"] as? Double ?? 0.3)
      let onRoad = (ln["on_road"] as? Bool ?? false) && Surround.roadRebuilt   // 11-25: 차도 표시 = 다시 지은 차도 면 + 1.2 cm (고정 y 는 차도 높이가 바뀌면 뜸, pano11757 건널목)
      let lift = Float(ln["lift"] as? Double ?? 0.003)   // 12-02: 차도 위 높이 (도랑 띠 1.5 mm < 칠 3 mm)
      let fixY = onRoad ? nil : (ln["y"] as? Double).map { Float($0) }, tiled = (ln["tile"] as? Int ?? 1) != 0
      let ylin = (ln["y_lin"] as? [[Double]])?.map { (Float($0[0]), Float($0[1])) }   // 12-02: [[z, y]...] z 로 곧게 (정밀 데크 위 주차 칸 선)
      func yl(_ z: Float) -> Float? { guard let L = ylin, !L.isEmpty else { return nil }; if z <= L[0].0 { return L[0].1 }; for i in 1..<L.count where z <= L[i].0 { let t = (z - L[i - 1].0) / (L[i].0 - L[i - 1].0); return L[i - 1].1 + t * (L[i].1 - L[i - 1].1) }; return L.last!.1 }
      for k in 0..<(pts.count - 1) {
        let a = pts[k], b = pts[k + 1], L = length(b - a), u = (b - a) / L, v = SIMD2(-u.y, u.x)
        // 0.3 m 칸마다 판 하나 (땅을 따라 높이), 칸 사이 2 cm 줄눈
        var t: Float = 0
        while t < L - 0.05 {
          let t1 = min(L, t + w)
          let c0 = a + u * t, c1 = a + u * t1, mid = (c0 + c1) / 2
          if CampusGround.topMat(mid.x, mid.y) == key { t = t1; continue }
          func h(_ q: SIMD2<Float>) -> Float { if onRoad, let ry = Surround.roadY(q.x, q.y) { return ry + lift }   /* 12-02: 1.2 cm -> 3 mm (칠 두께, 뜬 판 그림자 테 r63) */; if let y = yl(q.y) { return y + 0.004 }; if let y = fixY { return y }; if let y = CampusGround.surfaceLerp(q.x, q.y), abs(y - Campus.height(G, q.x, q.y)) < 3 { return y + 0.006 }; return Campus.height(G, q.x, q.y) + 0.005 }   /* 12-02: 높이 없는 표시는 타일 윗면 (옛 땅은 경사로 바닥 밑이라 점자 줄이 군데군데 묻혔음, pano11757 az170) */
          let hw: SIMD2<Float> = v * (w / 2), jt: Float = tiled ? 0.01 : 0
          let hi: SIMD2<Float> = v * (w / 2 - jt), uj: SIMD2<Float> = u * jt
          let q: [SIMD2<Float>] = [c0 - hw, c1 - hw, c1 + hw, c0 + hw]
          let a0: SIMD2<Float> = c0 + uj, a1: SIMD2<Float> = c1 - uj
          let qi: [SIMD2<Float>] = [a0 - hi, a1 - hi, a1 + hi, a0 + hi]
          // 줄눈 판 (아래) + 블록 판 (2 mm 위)
          // 칸 모서리 높이가 0.3 m 넘게 벌어지면 (띠 끝이 현관 / 벽 밑으로 들어가 높은 면을 집음) 가장 낮은 값으로 평평하게: 전에는 세로 쐐기 / 노란 줄이 벽을 타고 섰음 (11-19 310 현관 A, 땅 세션 r41 ent5)
          let hs = q.map { h($0) }; let hmin = hs.min()!, flat = hs.max()! - hmin > 0.3
          for (poly, gg, dy) in (tiled ? [(q, gj, Float(0)), (qi, g, Float(0.002))] : [(qi, g, Float(0))]) {   // 12-02: 줄눈 없는 칠 줄은 밑 판 없이 한 장
            let s = UInt32(P.count)
            for p in poly { P.append(SIMD3(p.x, (flat ? hmin : h(p)) + dy, p.y)); N.append(SIMD3(0, 1, 0)) }
            I[gg] += [s, s + 2, s + 1, s, s + 3, s + 2]
          }
          n += 1; t = t1
        }
      }
    }
    // 12-02 둥근 판 (discs): 맨홀 / 우수 뚜껑. on_road = 차도 면 + 4 mm, 아니면 캠퍼스 타일 윗면 + 4 mm (pano11757 az262 / az305 / az0)
    for dk in (J["discs"] as? [[String: Any]]) ?? [] {
      guard let c = dk["c"] as? [Double] else { continue }
      let key = "disc|" + (dk["mat"] as? String ?? "iron")
      if byMat[key] == nil {
        var m = Material(); let a = (dk["albedo"] as? [Double]) ?? [0.05, 0.047, 0.043]
        m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = 0.55; m.metal = 0.5; m.texBase = tex.index("metal")
        byMat[key] = mats.count; mats.append(m); I.append([])
      }
      let cx = Float(c[0]), cz = Float(c[1]), r = Float(dk["r"] as? Double ?? 0.3), seg = 28, onRoad = (dk["on_road"] as? Bool ?? false) && Surround.roadRebuilt
      func h(_ x: Float, _ z: Float) -> Float { if onRoad, let ry = Surround.roadY(x, z) { return ry + 0.004 }; return (CampusGround.surface(x, z) ?? Campus.height(G, x, z)) + 0.004 }
      let s0 = UInt32(P.count); P.append(SIMD3(cx, h(cx, cz), cz)); N.append(SIMD3(0, 1, 0))
      for k in 0..<seg { let a = Float(k) / Float(seg) * 2 * .pi, x = cx + cos(a) * r, z = cz + sin(a) * r; P.append(SIMD3(x, h(x, z), z)); N.append(SIMD3(0, 1, 0)) }
      for k in 0..<seg { I[byMat[key]!] += [s0, s0 + 1 + UInt32((k + 1) % seg), s0 + 1 + UInt32(k)] }
      n += 1
    }
    // 땅 판 (patches): 다각형을 높이 y 평판으로 (옛 높이장이 맞지 않는 곳, 재질 = mats.json 이름 또는 asphalt)
    for pt in (J["patches"] as? [[String: Any]]) ?? [] {
      guard let poly = pt["poly"] as? [[Double]], poly.count >= 3, let yv = pt["y"] as? Double, (pt["draw"] as? Bool ?? true), !((pt["into_road"] as? Bool ?? false) && Surround.roadRebuilt) else { continue }   // into_road = 차도 면 (road_surface) 에 들어감 / draw false = 땅 내리기 / 타일 빼기만
      let base = pt["mat"] as? String ?? "asphalt", alb = pt["albedo"] as? [Double]   // 11-24: albedo = 이웃 면 색에 맞춤 (둘레 층 찻길 0.159 옆 판이 mats asphalt 0.072 로 짙은 얼룩)
      let key = alb.map { base + "|" + $0.map { String($0) }.joined(separator: ",") } ?? base
      if byMat[key] == nil {
        var m = Material(); let v = M[base]; let a = alb ?? (v?["albedo"] as? [Double]) ?? [0.11, 0.11, 0.115]
        m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = Float(v?["rough"] as? Double ?? 0.9); m.texBase = tex.index((v?["tex"] as? String) ?? "asphalt")
        if let st = v?["stripe"] as? [String: Any], let o = st["origin"] as? [Double], let L = st["light"] as? [Double], let D = st["dark"] as? [Double] {   // 줄무늬 / 벽돌 바둑판 포장: CampusGround 와 같은 셰이더 인수 (타일 구멍 메우기)
          m.kind = (st["mosaic"] as? Bool ?? false) ? 7 : 6
          m.emissive = SIMD4(Float(o[0]), Float(o[1]), Float(st["theta"] as! Double), 0)
          m.ior = Float(st["period"] as! Double); m.transmission = Float(st["light_w"] as! Double)
          m.baseColor = SIMD4(Float(L[0]), Float(L[1]), Float(L[2]), 1); m.metal = Float((D[0] + D[1] + D[2]) / (L[0] + L[1] + L[2]))
          if base.hasPrefix("stripe_z08") { m.transmission = m.ior - 1.0 }
        }
        byMat[key] = mats.count; mats.append(m); I.append([])
      }
      let g = byMat[key]!, s0 = UInt32(P.count)
      for q in poly { P.append(SIMD3(Float(q[0]), Float(yv), Float(q[1]))); N.append(SIMD3(0, 1, 0)) }
      for k in 1..<(poly.count - 1) { I[g] += [s0, s0 + UInt32(k + 1), s0 + UInt32(k)] }
      // 11-24 (걷기 b302_walk pq14b): 판 가장자리가 옆 타일보다 몇 cm 높으면 판 밑이 검은 틈으로 보였음 -> 변마다 0.15 m 내린 옆면 (같은 재질). 옆 면이 높으면 그 밑에 숨음
      let sk = Float(pt["skirt"] as? Double ?? 0)   // 11-24: 판 옆면은 덮는 것이라 기본 0 (항목에서 켤 때만)
      if sk > 0 {
        for k in 0..<poly.count {
          let a = poly[k], b = poly[(k + 1) % poly.count]
          let A = SIMD3(Float(a[0]), Float(yv), Float(a[1])), Bv = SIMD3(Float(b[0]), Float(yv), Float(b[1])), d = SIMD3<Float>(0, sk, 0)
          let e = SIMD2(Bv.x - A.x, Bv.z - A.z); if length(e) < 0.01 { continue }
          let nn = normalize(SIMD3(e.y, 0, -e.x)), t0 = UInt32(P.count)
          P += [A, Bv, Bv - d, A - d]; N += [nn, nn, nn, nn]
          I[g] += [t0, t0 + 1, t0 + 2, t0, t0 + 2, t0 + 3, t0, t0 + 2, t0 + 1, t0, t0 + 3, t0 + 2]
        }
      }
      n += 1
    }
    // 땅 위 그림 (rasters): 흑백 마스크 png (흰 = 칠) 를 상자 [x0, z0, x1, z1] 에 펴고 (그림 행 = z 증가), 줄마다 이어진 칸을 판 하나로. 높이 = 땅 윗면 + lift
    for rs in (J["rasters"] as? [[String: Any]]) ?? [] {
      guard let f = rs["file"] as? String, let bx = rs["box"] as? [Double], bx.count == 4,
            let src = CGImageSourceCreateWithURL(root.appendingPathComponent(f) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
      let w = img.width, h = img.height
      var px = [UInt8](repeating: 0, count: w * h)
      px.withUnsafeMutableBytes { p in if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h)) } }
      let key = "raster|" + f
      if byMat[key] == nil {
        var m = Material(); let a = (rs["albedo"] as? [Double]) ?? [0.2, 0.2, 0.19]
        m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = Float(rs["rough"] as? Double ?? 0.85); m.texBase = tex.index((rs["tex"] as? String) ?? "pavers")
        byMat[key] = mats.count; mats.append(m); I.append([])
      }
      let g = byMat[key]!, lift = Float(rs["lift"] as? Double ?? 0.006)
      let x0 = Float(bx[0]), z0 = Float(bx[1]), cw = (Float(bx[2]) - x0) / Float(w), ch = (Float(bx[3]) - z0) / Float(h)
      let step = max(1, Int(rs["step"] as? Int ?? 2))   // 행을 step 칸씩 묶음 (판 수 줄임)
      var j = 0
      while j < h {
        var i = 0
        while i < w {
          if px[j * w + i] < 128 { i += 1; continue }
          let i0 = i; while i < w && px[j * w + i] >= 128 { i += 1 }
          let xa = x0 + Float(i0) * cw, xb = x0 + Float(i) * cw, za = z0 + Float(j) * ch, zb = z0 + Float(min(h, j + step)) * ch
          let fy = (rs["y"] as? Double).map { Float($0) }   // 고정 높이 (마당이 정밀 / B3 마당 판이라 땅 높이장에 없는 곳)
          func Y(_ x: Float, _ z: Float) -> Float { (fy ?? Campus.height(G, x, z)) + lift }
          let s0 = UInt32(P.count)
          P += [SIMD3(xa, Y(xa, za), za), SIMD3(xb, Y(xb, za), za), SIMD3(xb, Y(xb, zb), zb), SIMD3(xa, Y(xa, zb), zb)]
          N += [SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0)]
          I[g] += [s0, s0 + 2, s0 + 1, s0, s0 + 3, s0 + 2]
        }
        j += step
      }
      log("땅 위 그림 \(f): \(w)x\(h), 판 \(I[g].count / 6)")
      n += 1
    }
    // 11-24 (걷기 b302_walk pq04c, 사용자 '주변이랑 어울리게'): 캠퍼스 타일 포장 묶음 사이 좁은 금 (0.25~0.5 m, 면 없음) 으로 내린 옛 땅이 검은 줄로 보였음
    //  -> 덮임 지도 (0.25 m) 의 빈 칸 중 맞은편 (가로 / 세로 / 두 대각선, 1~2 칸) 이 모두 단단한 포장이고 높이가 4 cm 안이면, 낮은 쪽 - 4 mm 에 칸 판 (이음 띠 색)
    if CampusGround.loaded && CampusGround.mw > 0 && arg("crackfill") == "1" {   // 11-24: 덮는 판이라 기본 끔 (tile_edits slits 가 타일 자체로 메움)
      let soft: Set<String> = ["lawn", "forest_floor", "bare_soil", "soil", "water", "shrub_bed", "topiary", "rock", "planter_brick", "planter_stone", "stone_wall", "concrete_wall", "kerb"]
      let r = CampusGround.mres, W = CampusGround.mw, Hh = CampusGround.mh
      func cov(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < W && j < Hh && CampusGround.mask[j * W + i] > 127 }
      func cxz(_ i: Int, _ j: Int) -> SIMD2<Float> { SIMD2(CampusGround.mx0 + (Float(i) + 0.5) * r, CampusGround.mz0 + (Float(j) + 0.5) * r) }
      func hard(_ q: SIMD2<Float>) -> Float? { guard let m = CampusGround.topMat(q.x, q.y), !soft.contains(m), let y = CampusGround.surface(q.x, q.y) else { return nil }; return y }
      var cm = Material(); cm.baseColor = SIMD4(0.22, 0.214, 0.198, 1); cm.rough = 0.85; cm.texBase = tex.index("pavers")
      let gc = mats.count; mats.append(cm); I.append([])
      var nc = 0
      for j in 1..<(Hh - 1) { for i in 1..<(W - 1) where !cov(i, j) {
        let c = cxz(i, j)
        if Surround.surface(c.x, c.y) != nil { continue }
        var yfill: Float? = nil
        outer: for (di, dj) in [(1, 0), (0, 1), (1, 1), (1, -1)] { for s in 1...2 {
          let a = (i - di * s, j - dj * s), b = (i + di * s, j + dj * s)
          guard cov(a.0, a.1), cov(b.0, b.1) else { continue }
          // 사이 칸은 모두 빈 칸이어야 (금 폭 = 1~3 칸)
          guard let ya = hard(cxz(a.0, a.1)), let yb = hard(cxz(b.0, b.1)), abs(ya - yb) < 0.04 else { continue }
          yfill = min(ya, yb) - 0.004; break outer
        } }
        guard let y = yfill else { continue }
        let x0 = c.x - r * 0.5 - 0.03, x1 = c.x + r * 0.5 + 0.03, z0 = c.y - r * 0.5 - 0.03, z1 = c.y + r * 0.5 + 0.03, s0 = UInt32(P.count)
        P += [SIMD3(x0, y, z0), SIMD3(x1, y, z0), SIMD3(x1, y, z1), SIMD3(x0, y, z1)]; N += [SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0)]
        I[gc] += [s0, s0 + 2, s0 + 1, s0, s0 + 3, s0 + 2]; nc += 1
      } }
      log("포장 금 메운 칸 \(nc)")
    }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)]()
    for k in 0..<I.count where !I[k].isEmpty { gr.append((flat.count, I[k].count, k)); flat += I[k] }
    guard !flat.isEmpty else { return 0 }
    for k in mats.indices { mats[k].flags |= MatFlag.double }
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: gr)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "ground marks"))
    return n
  }
}
