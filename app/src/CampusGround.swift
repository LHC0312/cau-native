// 캠퍼스 땅 타일: 땅 세션들이 근거 (점군, 망, 사진) 로 지은 바닥 면 (recon/tools/campus_ground.py 출력, sites/310 site/campus/) 을 직접 읽음.
//  형식: index.json (타일 목록, mask) + t_<i>_<j>.bin = [u32 머리 길이][머리 JSON {groups: [{cls, mat, lod, nv, ni, off}]}][바이너리: off 에서 위치 nv x 3 f32, 색인 ni u32]
//  재질: data/campus/mats.json (tools/campus_mats.py: params 잰 값 > site 사진 고정 색 > 색표)
//  옛 1 m 높이장 처리: 새 면 윗면 높이를 0.5 m 칸 (surf) 에 그려 두고, 새 면 1 m 안의 옛 땅은 그 높이 - 5 cm 아래로 내림 (옛 땅이 새 면 위로 솟지 않게).
//    사이트는 mask.png 로 옛 땅을 화소마다 버리지만, 경로 추적에서는 교차 함수 비용이 들어 높이를 내리는 쪽을 씀. 새 면이 없는 틈은 옛 땅이 그대로 보임.
//  Campus.height 는 surf 가 있으면 그 값을 줌 (잔디, 나무, 등 자리가 새 면 위에 섬).
import Foundation
import simd
import CoreGraphics
import ImageIO

enum CampusGround {
  static let dir = CG_ROOT + "/sites/310/live/site/campus"
  struct Grp { var mat: String; var cls: String; var P: [SIMD3<Float>]; var I: [UInt32]; var edit = false }   // edit = tile_edits add (고친 면, 땅 판 자르기에서 안 빠짐)
  static var groups = [Grp]()
  static var editSurf = [[SIMD2<Float>]]()   // tile_edits "surface" 다각형 (12-02)
  // 윗면 높이 칸 (0.5 m)
  static var sx0: Float = 0, sz0: Float = 0, snx = 0, snz = 0
  static let sd: Float = 0.5
  static var surf = [Float]()
  static var surfMat = [Int16](), matNames = [String]()   // 칸 윗면 재질 (가장 높은 면)
  static func topMat(_ x: Float, _ z: Float) -> String? {
    guard !surfMat.isEmpty else { return nil }
    let i = Int(floor((x - sx0) / sd)), j = Int(floor((z - sz0) / sd))
    guard i >= 0 && j >= 0 && i < snx && j < snz else { return nil }
    let m = surfMat[j * snx + i]; return m < 0 ? nil : matNames[Int(m)]
  }
  // 잔디 잎을 심을 자리: 캠퍼스 면이 있으면 그 재질이 잔디일 때만, 없으면 nil (옛 분류 지도로 판단)
  static func lawnOK(_ x: Float, _ z: Float) -> Bool? {
    guard loaded, let m = topMat(x, z) else { return nil }
    if m == "forest_floor" {   // 숲 바닥: 3 m 칸 값 소음으로 약 반만 풀 (낙엽 땅 사이 풀 무더기, 어림)
      let gx = x / 3, gz = z / 3, ix = floor(gx), iz = floor(gz), fx = gx - ix, fz = gz - iz
      func h(_ a: Float, _ b: Float) -> Float { var v = UInt32(bitPattern: Int32(a)) &* 73856093 ^ UInt32(bitPattern: Int32(b)) &* 19349663; v ^= v >> 13; v = v &* 1274126177; v ^= v >> 16; return Float(v & 0xffff) / 65535 }
      let sx = fx * fx * (3 - 2 * fx), sz = fz * fz * (3 - 2 * fz)
      let n = (h(ix, iz) * (1 - sx) + h(ix + 1, iz) * sx) * (1 - sz) + (h(ix, iz + 1) * (1 - sx) + h(ix + 1, iz + 1) * sx) * sz
      return n > 0.5
    }
    return m == "lawn"
  }
  // mask (0.25 m, 255 = 새 면이 덮음)
  static var mask = [UInt8](), mx0: Float = 0, mz0: Float = 0, mres: Float = 0.25, mw = 0, mh = 0
  static var loaded: Bool { !groups.isEmpty }
  // 땅 판 (data/ground_marks.json patches, cut_tiles) 다각형: 도로망 / 둘레 층 / 타일이 이 안은 안 그림
  static var patchCut: [[SIMD2<Float>]] = {
    guard let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let PT = PJ["patches"] as? [[String: Any]] else { return [] }
    return PT.filter { ($0["cut_tiles"] as? Bool) ?? false }.compactMap { (($0["tile_cut"] ?? $0["poly"]) as? [[Double]])?.map { SIMD2(Float($0[0]), Float($0[1])) } }
  }()

  static func covered(_ x: Float, _ z: Float) -> Bool {
    let i = Int(floor((x - mx0) / mres)), j = Int(floor((z - mz0) / mres))
    return i >= 0 && j >= 0 && i < mw && j < mh && mask[j * mw + i] > 127
  }
  // 12-02: 윗면 칸 가운데 값 겹선형 (평평 / 고른 비탈이면 정확). 땅 표시 (점자 줄 등) 가 옛 땅 대신 타일 윗면을 따르게
  static func surfaceLerp(_ x: Float, _ z: Float) -> Float? {
    guard !surf.isEmpty else { return nil }
    let fx = (x - sx0) / sd - 0.5, fz = (z - sz0) / sd - 0.5, i = Int(floor(fx)), j = Int(floor(fz)), u = fx - Float(i), v = fz - Float(j)
    var acc: Float = 0, wsum: Float = 0
    for (di, dj, w) in [(0, 0, (1 - u) * (1 - v)), (1, 0, u * (1 - v)), (0, 1, (1 - u) * v), (1, 1, u * v)] {
      let a = i + di, b = j + dj; guard a >= 0, b >= 0, a < snx, b < snz else { continue }
      let y = surf[b * snx + a]; if y.isNaN || w <= 0 { continue }; acc += y * w; wsum += w
    }
    guard wsum > 0.3 else { return surface(x, z) }
    return acc / wsum
  }
  static func surface(_ x: Float, _ z: Float) -> Float? {
    guard !surf.isEmpty else { return nil }
    let i = Int(floor((x - sx0) / sd)), j = Int(floor((z - sz0) / sd))
    guard i >= 0 && j >= 0 && i < snx && j < snz else { return nil }
    let v = surf[j * snx + i]; return v.isNaN ? nil : v
  }

  // 포장 / 차도 / 광장 묶음 가장자리 꼭짓점이 안쪽 이웃보다 0.4 m 넘게 낮으면 (생성기가 가장자리를 벽 밑 땅 높이로 집어 면이 이빨처럼 꺼짐,
  //  11-19 점검 s006: 주차장 가장자리 0.9 m 톱니) 0.3 m 넘게 높은 이웃들의 가운데 값으로 올림. 연석 (kerb) 재질은 뺌. tools/survey/teeth2.py 와 같은 규칙
  static func liftEdgeTeeth() -> Int {
    let flat: Set<String> = ["paving", "road", "plaza", "drive"]
    struct K: Hashable { var x: Int32; var z: Int32 }
    func key(_ p: SIMD3<Float>) -> K { K(x: Int32((p.x * 100).rounded()), z: Int32((p.z * 100).rounded())) }
    var n = 0
    for gi in groups.indices where flat.contains(groups[gi].cls) && groups[gi].mat != "kerb" {
      let P = groups[gi].P, I = groups[gi].I
      var ec = [K: [K: Int]](), nb = [K: [Float]](), yv = [K: Float]()
      var t = 0
      while t + 2 < I.count {
        let v = [P[Int(I[t])], P[Int(I[t + 1])], P[Int(I[t + 2])]], k3 = v.map(key)
        for e in 0..<3 {
          let a = k3[e], b = k3[(e + 1) % 3]; let (lo, hi) = (a.x, a.z) < (b.x, b.z) ? (a, b) : (b, a)
          ec[lo, default: [:]][hi, default: 0] += 1
          yv[k3[e]] = v[e].y
          for j in 0..<3 where j != e { nb[k3[e], default: []].append(v[j].y) }
        }
        t += 3
      }
      var bnd = Set<K>()
      for (a, m) in ec { for (b, c) in m where c == 1 { bnd.insert(a); bnd.insert(b) } }
      var newY = [K: Float]()
      for k in bnd {
        guard let y = yv[k], let L = nb[k], let mx = L.max(), mx - y > 0.4 else { continue }
        let hi = L.filter { $0 > y + 0.3 }.sorted(); if hi.isEmpty { continue }
        newY[k] = hi[hi.count / 2]
      }
      if newY.isEmpty { continue }
      for q in groups[gi].P.indices { if let y = newY[key(groups[gi].P[q])] { groups[gi].P[q].y = y } }
      n += newY.count
    }
    return n
  }
  // 포장 / 차도 / 광장 묶음의 45 도 넘는 삼각형 (높이 차 0.3 m 넘음) 은 뺌: 생성기가 면 가장자리를 벽 밑 땅까지 끌어내려 둑 / 벽 앞에 톱니가 생겼음 (11-19 점검 s006).
  //  실제 포장 / 경사로는 15 도 안. 벽 면 (wall 분류) 은 그대로 있어 그 자리를 막음
  static func dropSteepFlat() -> Int {
    let flat: Set<String> = ["paving", "road", "plaza", "drive"]
    var n = 0
    for gi in groups.indices where flat.contains(groups[gi].cls) && groups[gi].mat != "kerb" {
      let P = groups[gi].P; var keep = [UInt32](); keep.reserveCapacity(groups[gi].I.count)
      var t = 0
      while t + 2 < groups[gi].I.count {
        let a = P[Int(groups[gi].I[t])], b = P[Int(groups[gi].I[t + 1])], c = P[Int(groups[gi].I[t + 2])]
        let nn = cross(b - a, c - a), l = length(nn), dy = max(a.y, b.y, c.y) - min(a.y, b.y, c.y)
        if l > 1e-9 && abs(nn.y) / l < 0.7 && dy > 0.3 { n += 1 } else { keep += [groups[gi].I[t], groups[gi].I[t + 1], groups[gi].I[t + 2]] }
        t += 3
      }
      groups[gi].I = keep
    }
    return n
  }
  static let tileSkip = Set((arg("tileskip") ?? "").split(separator: ",").map(String.init))   // 시험: 타일 분류 빼기
  static func load() -> Int {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: dir + "/index.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let T = J["tiles"] as? [[String: Any]] else { return 0 }
    var ntri = 0
    for t in T {
      guard let id = t["id"] as? String, let b = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + id)), b.count > 4 else { continue }
      b.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        let hl = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self))
        guard let H = try? JSONSerialization.jsonObject(with: b.subdata(in: 4..<(4 + hl))) as? [String: Any], let G = H["groups"] as? [[String: Any]] else { return }
        let b0 = 4 + hl
        for g in G {
          let nv = g["nv"] as? Int ?? 0, ni = g["ni"] as? Int ?? 0, off = g["off"] as? Int ?? 0
          guard nv > 0 else { continue }
          var P = [SIMD3<Float>](); P.reserveCapacity(nv)
          for k in 0..<nv { let o = b0 + off + k * 12; P.append(SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self))) }
          var I = [UInt32]()
          if ni > 0 { I.reserveCapacity(ni); for k in 0..<ni { I.append(raw.loadUnaligned(fromByteOffset: b0 + off + nv * 12 + k * 4, as: UInt32.self)) } }
          else { I = (0..<UInt32(nv)).map { $0 } }
          if tileSkip.contains(g["cls"] as? String ?? "") { continue }
          ntri += I.count / 3
          groups.append(Grp(mat: g["mat"] as? String ?? "", cls: g["cls"] as? String ?? "", P: P, I: I))
        }
      }
    }
    // 타일 메시 자체 고치기 (data/campus/tile_edits.json, tools/tile_edit.py, 11-24 사용자 "덮어씌운다고 해결되는게 아니잖아"): drop 무게중심 삼각형 빼고, 구멍을 둘레 꼭짓점 그대로 메운 add 를 같은 재질 묶음에
    if (arg("tileedit") ?? "1") != "0", let ed = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/campus/tile_edits.json")), let EJ = try? JSONSerialization.jsonObject(with: ed) as? [String: Any], let EI = EJ["items"] as? [[String: Any]] {
      var nSl = 0
      for it in (EJ["slit_fill"] as? [[String: Any]]) ?? [] {   // 포장 사이 가는 틈 (tools/tile_edit.py slits): 둘레 꼭짓점 그대로 메움
        guard let add = it["add"] as? [Double], add.count >= 9, let am = it["add_mat"] as? String else { continue }
        var P = [SIMD3<Float>](); var k = 0
        while k + 2 < add.count { P.append(SIMD3(Float(add[k]), Float(add[k + 1]), Float(add[k + 2]))); k += 3 }
        groups.append(Grp(mat: am, cls: "plaza", P: P, I: (0..<UInt32(P.count)).map { $0 })); nSl += 1
      }
      if nSl > 0 { log("포장 사이 틈 타일로 메움 \(nSl) 곳") }
      for it in EI {
        if it["surface"] != nil, let pg = it["poly"] as? [[Double]] { editSurf.append(pg.map { SIMD2(Float($0[0]), Float($0[1])) }) }   // 12-02: 새로 지은 면 다각형 (Roads 가 이 자리 보도 차로를 겹쳐 그리지 않게)
        let drops = ((it["drop"] as? [[Double]]) ?? []).map { SIMD3(Float($0[0]), Float($0[1]), Float($0[2])) }
        var nd = 0
        if !drops.isEmpty {
          for gi in groups.indices {
            var keep = [UInt32](); var k = 0; let g = groups[gi]
            while k + 2 < g.I.count {
              let c = (g.P[Int(g.I[k])] + g.P[Int(g.I[k + 1])] + g.P[Int(g.I[k + 2])]) / 3
              if drops.contains(where: { length($0 - c) < 0.003 }) { nd += 1 } else { keep += [g.I[k], g.I[k + 1], g.I[k + 2]] }
              k += 3
            }
            groups[gi].I = keep
          }
        }
        if let add = it["add"] as? [Double], add.count >= 9, let am = it["add_mat"] as? String {
          var P = [SIMD3<Float>](); var k = 0
          while k + 2 < add.count { P.append(SIMD3(Float(add[k]), Float(add[k + 1]), Float(add[k + 2]))); k += 3 }
          groups.append(Grp(mat: am, cls: "plaza", P: P, I: (0..<UInt32(P.count)).map { $0 }, edit: true))
        }
        log("타일 고침 \(it["name"] as? String ?? ""): 뺀 삼각형 \(nd), 메운 삼각형 \(((it["add"] as? [Double])?.count ?? 0) / 9)")
      }
    }
    if arg("dropsteep") == "1" { log("포장 / 차도 가파른 삼각형 뺌 \(dropSteepFlat())") }   // 시험 (11-19): 둑에 구멍이 나 기본 끔
    if arg("liftteeth") == "1" { log("포장 가장자리 이빨 올림 꼭짓점 \(liftEdgeTeeth())") }   // 시험 (11-19): 주차장 둑에서 접힌 커튼처럼 더 나빠져 기본 끔
    // 화분 / 낮은 벽 고치기 (data/campus/wall_caps.json, 11-22): 벽만 높게 서고 윗면이 빈 화분
    if let wd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/campus/wall_caps.json")), let WJ = try? JSONSerialization.jsonObject(with: wd) as? [String: Any], let WI = WJ["items"] as? [[String: Any]] {
      for it in WI {
        guard let pl = it["poly"] as? [[Double]], let cap = it["cap"] as? Double else { continue }
        let poly = pl.map { SIMD2(Float($0[0]), Float($0[1])) }, C = Float(cap)
        func near(_ q: SIMD3<Float>) -> Bool { let p = SIMD2(q.x, q.z); if GroundZones.inside(p, poly) { return true }
          for k in 0..<poly.count { let a = poly[k], b = poly[(k + 1) % poly.count], ab = b - a; let t = max(0, min(1, dot(p - a, ab) / dot(ab, ab))); if length(p - (a + ab * t)) < 0.3 { return true } }; return false }
        var nv = 0
        let wpoly = ((it["wall_poly"] as? [[Double]]) ?? []).map { SIMD2(Float($0[0]), Float($0[1])) }
        for gi in groups.indices where groups[gi].cls == "wall" { for vi in groups[gi].P.indices where groups[gi].P[vi].y > C && (wpoly.isEmpty ? near(groups[gi].P[vi]) : GroundZones.inside(SIMD2(groups[gi].P[vi].x, groups[gi].P[vi].z), wpoly)) { groups[gi].P[vi].y = C; nv += 1 } }
        if let fm = it["fill"] as? String, let fy = it["fill_y"] as? Double {
          let P3 = poly.map { SIMD3<Float>($0.x, Float(fy), $0.y) }; var I3 = [UInt32]()
          let cen = poly.reduce(SIMD2<Float>(0, 0), +) / Float(poly.count)
          var P4 = P3; P4.append(SIMD3(cen.x, Float(fy), cen.y)); let c = UInt32(P3.count)
          for k in 0..<poly.count { I3 += [c, UInt32((k + 1) % poly.count), UInt32(k)] }
          groups.append(Grp(mat: fm, cls: "planting", P: P4, I: I3))
        }
        log("화분 벽 자름 \(it["name"] as? String ?? ""): 꼭짓점 \(nv)")
      }
    }
    // 높이 고치기 (data/campus/height_fix.json): 면 틀 (법선 방위 az, a = t 축, d = n 축) 상자 안 꼭짓점 y 를 d 따라 곧은 비탈로, drop_cls 삼각형은 뺌
    if let hd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/campus/height_fix.json")), let HJ = try? JSONSerialization.jsonObject(with: hd) as? [String: Any], let HI = HJ["items"] as? [[String: Any]] {
      for it in HI {
        guard let az = it["normal_az"] as? Double, let ar = it["a"] as? [Double], let dr = it["d"] as? [Double], let rp = it["ramp"] as? [Double] else { continue }
        let A = Float(az * .pi / 180), n = SIMD2<Float>(sin(A), -cos(A)), t = SIMD2<Float>(cos(A), sin(A))
        let a0 = Float(ar[0]), a1 = Float(ar[1]), dA = Float(min(dr[0], dr[1])), dB = Float(max(dr[0], dr[1]))
        let d0 = Float(rp[0]), y0 = Float(rp[1]), d1 = Float(rp[2]), y1 = Float(rp[3])
        let drop = Set((it["drop_cls"] as? [String]) ?? [])
        func inside(_ q: SIMD3<Float>) -> (Bool, Float) { let p = SIMD2(q.x, q.z), a = dot(p, t), d = dot(p, n); return (a >= a0 && a <= a1 && d >= dA && d <= dB, d) }
        // "plane": [x0, z0, y0, gx, gz] 이면 비탈 대신 평면 y = y0 + gx (x - x0) + gz (z - z0) (두 방향으로 기운 마당, 11-19 Z03)
        let pl = (it["plane"] as? [Double])?.map { Float($0) }
        var curP = SIMD3<Float>(0, 0, 0)
        func target(_ d: Float) -> Float {
          if let q = pl, q.count >= 5 { return q[2] + q[3] * (curP.x - q[0]) + q[4] * (curP.z - q[1]) }
          let u = max(0, min(1, (d - d0) / (d1 - d0))); return y0 + (y1 - y0) * u }
        var nv = 0, nd = 0
        for gi in groups.indices {
          if drop.contains(groups[gi].cls) {
            var keep = [UInt32](); var k = 0
            while k + 2 < groups[gi].I.count {
              let c = (groups[gi].P[Int(groups[gi].I[k])] + groups[gi].P[Int(groups[gi].I[k + 1])] + groups[gi].P[Int(groups[gi].I[k + 2])]) / 3
              if inside(c).0 { nd += 1 } else { keep += [groups[gi].I[k], groups[gi].I[k + 1], groups[gi].I[k + 2]] }
              k += 3
            }
            groups[gi].I = keep; continue
          }
          let oldP = groups[gi].P
          var moved = [Bool](repeating: false, count: oldP.count)
          let addMode = it["add"] as? Bool ?? false   // 12-02: add = 높이를 덮어쓰지 않고 (target - 시작 높이) 만큼 더함 (땅이 통째로 기울 때 화단 / 연석 상대 높이 유지, 302 정문 앞)
          for vi in groups[gi].P.indices { let (ok, d) = inside(groups[gi].P[vi]); if ok { curP = groups[gi].P[vi]; groups[gi].P[vi].y = addMode ? groups[gi].P[vi].y + (target(d) - y0) : target(d) + (groups[gi].cls == "mark" ? 0.01 : 0); moved[vi] = true; nv += 1 } }
          // 상자 경계에 걸친 삼각형: 안 꼭짓점만 내려가 밖 (예: 유리선 안쪽 높은 타일) 과 0.5 m 넘게 벌어지면 긴 쐐기 / 세로 줄로 섰음 (11-19 310 현관 A, 땅 세션 r41 ent5) -> 뺌
          var keep2 = [UInt32](); var k2 = 0
          while k2 + 2 < groups[gi].I.count {
            let ii = [Int(groups[gi].I[k2]), Int(groups[gi].I[k2 + 1]), Int(groups[gi].I[k2 + 2])]
            let mix = ii.contains { moved[$0] } && ii.contains { !moved[$0] }
            let ys = ii.map { groups[gi].P[$0].y }
            if mix && (ys.max()! - ys.min()! > 0.5) && (ii.map { oldP[$0].y }.max()! - ii.map { oldP[$0].y }.min()! < ys.max()! - ys.min()!) { nd += 1 } else { keep2 += [groups[gi].I[k2], groups[gi].I[k2 + 1], groups[gi].I[k2 + 2]] }
            k2 += 3
          }
          groups[gi].I = keep2
        }
        log("땅 타일 높이 고침 \(it["name"] as? String ?? ""): 꼭짓점 \(nv), 뺀 삼각형 \(nd)")
        fixBoxes.append((t, n, a0, a1, dA, dB, { (q: SIMD3<Float>) -> Float in curP = q; return target(dot(SIMD2(q.x, q.z), n)) }))
      }
    }
    // mask.png
    if let M = J["mask"] as? [String: Any], let f = M["file"] as? String, let box = M["box"] as? [Double],
       let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: dir + "/" + f) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
      mw = img.width; mh = img.height; mx0 = Float(box[0]); mz0 = Float(box[1]); mres = Float(M["res"] as? Double ?? 0.25)
      mask = [UInt8](repeating: 0, count: mw * mh)
      let cs = CGColorSpaceCreateDeviceGray()
      mask.withUnsafeMutableBytes { p in
        if let ctx = CGContext(data: p.baseAddress, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) { ctx.draw(img, in: CGRect(x: 0, y: 0, width: mw, height: mh)) }
      }
      // CGBitmapContext 메모리는 0 행 = 그림 맨 위 행 (png 0 행 = z0) 이라 뒤집지 않음.
      //  11-18 밤: 옛 코드가 한 번 더 뒤집어 마스크가 z 로 거울상이었음 (파이썬으로 p11764 / 연못 / p11739 덮임 확인, Swift 는 반대). 도로망 빼기 칸도 그동안 틀렸음
    }
    buildSurface()
    PondGarden.retagSurface()   // 연못 정원 길 / 데크 칸 이름 (data/pond_garden.json)
    return ntri
  }

  // 도로 이음 (11-22 연못 걷기 점검 pw06b / pw06c): 둘레 층 차도 (도로망 xodr) 와 캠퍼스 타일은 따로 지은 높이라 차도 옆 무른 땅 (숲 바닥 / 잔디 / 흙 / 화단)
  //  이 차도 가장자리보다 0.4~0.6 m 낮고 그 단을 stone_wall 세운 면이 메워 검은 벽으로 보였음. 차도 윗면 2.5 m 안 무른 땅 꼭짓점을
  //  (차도 높이 - 0.15 연석) 에서 0.3 m 넘는 거리만큼 1:2 로 내려가는 어깨까지 올림. 높이 차 1.5 m 넘는 곳 (옹벽) 은 안 건드림. Surround.load 뒤에 부름
  static func liftToSurround() -> Int {
    guard !Surround.surfLo.isEmpty else { return 0 }
    let soft: Set<String> = ["forest_floor", "lawn", "soil", "bare_soil", "shrub_bed", "topiary"]
    let R = 5, sd = Surround.sd
    var n = 0
    for gi in groups.indices where (soft.contains(groups[gi].mat) || groups[gi].cls == "zone_edge") && !groups[gi].edit {   // 12-02: tile_edits 로 지은 면은 둘레 층 높이로 올리지 않음 (섬 잔디가 연석 위로 0.2 m 솟아 치마가 짙은 세모로 보였음, pano11757 az0)
      for vi in groups[gi].P.indices {
        let p = groups[gi].P[vi]
        let ci = Int(floor((p.x - Surround.sx0) / sd)), cj = Int(floor((p.z - Surround.sz0) / sd))
        if ci < -R || cj < -R || ci > Surround.snx + R || cj > Surround.snz + R { continue }
        var bestD = Float.infinity, bestY: Float = 0
        for dj in -R...R { for di in -R...R {
          let a = ci + di, b = cj + dj
          if a < 0 || b < 0 || a >= Surround.snx || b >= Surround.snz { continue }
          let v = Surround.surfLo[b * Surround.snx + a]; if v.isNaN { continue }
          let d = hypot(Surround.sx0 + (Float(a) + 0.5) * sd - p.x, Surround.sz0 + (Float(b) + 0.5) * sd - p.z)
          if d < bestD { bestD = d; bestY = v }
        } }
        guard bestD <= 2.5 else { continue }
        let target = bestY - 0.05 - max(0, bestD - 0.6) * 0.5   // 첫 판 (- 0.15, 0.3 m) 은 단이 0.3 m 남았음
        if target > p.y + 0.02 && bestY - p.y < 1.5 { groups[gi].P[vi].y = target; n += 1 }
      }
    }
    if n > 0 { buildSurface(); PondGarden.retagSurface() }
    return n
  }

  // 윗면 (법선 y > 0.5) 삼각형을 0.5 m 칸에 그림: 칸 가운데가 삼각형 안이면 그 높이, 겹치면 높은 값 (화단 위 등)
  static func buildSurface() {
    var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
    for g in groups { for p in g.P { lo = min(lo, SIMD2(p.x, p.z)); hi = max(hi, SIMD2(p.x, p.z)) } }
    guard lo.x < hi.x else { return }
    sx0 = floor(lo.x) - 1; sz0 = floor(lo.y) - 1
    snx = Int((hi.x - sx0) / sd) + 3; snz = Int((hi.y - sz0) / sd) + 3
    surf = [Float](repeating: .nan, count: snx * snz); surfMat = [Int16](repeating: -1, count: snx * snz)
    var mid = [String: Int16]()
    for g in groups where g.cls != "fence" && g.cls != "rail" {
      if mid[g.mat] == nil { mid[g.mat] = Int16(matNames.count); matNames.append(g.mat) }
      let gm = mid[g.mat]!
      var k = 0
      while k + 2 < g.I.count {
        let a = g.P[Int(g.I[k])], b = g.P[Int(g.I[k + 1])], c = g.P[Int(g.I[k + 2])]; k += 3
        let n = cross(b - a, c - a), ln = length(n)
        guard ln > 1e-9, abs(n.y) / ln > 0.5 else { continue }
        let x0 = min(a.x, b.x, c.x), x1 = max(a.x, b.x, c.x), z0 = min(a.z, b.z, c.z), z1 = max(a.z, b.z, c.z)
        let i0 = max(0, Int(floor((x0 - sx0) / sd))), i1 = min(snx - 1, Int(floor((x1 - sx0) / sd)))
        let j0 = max(0, Int(floor((z0 - sz0) / sd))), j1 = min(snz - 1, Int(floor((z1 - sz0) / sd)))
        if i0 > i1 || j0 > j1 { continue }
        // 2D 무게 중심 좌표
        let d = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
        if abs(d) < 1e-9 { continue }
        for j in j0...j1 { for i in i0...i1 {
          let px = sx0 + (Float(i) + 0.5) * sd, pz = sz0 + (Float(j) + 0.5) * sd
          let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / d, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / d, w2 = 1 - w0 - w1
          if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 { continue }
          let y = w0 * a.y + w1 * b.y + w2 * c.y, q = j * snx + i
          if surf[q].isNaN || y > surf[q] { surf[q] = y; surfMat[q] = gm }
        } }
      }
    }
  }

  // 옛 땅 내리기: 꼭짓점 1 m 안 (칸 2 개) 새 윗면의 가장 낮은 값 - 5 cm 보다 높으면 그만큼으로
  // 옛 땅 뾰족점 (11-22 310 남쪽 걷기 ps01a / ps02d: 건물 밑 마른 도랑 옆 잔디에 회색 피라미드): 캠퍼스 타일 틈의 옛 1 m 땅 꼭짓점 하나가 이웃 8 개보다
  //  모두 0.3 m 넘게 높으면 (외딴 봉우리) 이웃 가운데 값으로. 타일이 덮은 꼭짓점과 넓은 비탈 (이웃 중 하나라도 비슷하게 높음) 은 안 건드림
  static func flattenSpikes(_ G: inout GroundInfo) -> Int {
    var n = 0
    for _ in 0..<2 {
      let H = G.h
      for j in 1..<(G.nz - 1) { for i in 1..<(G.nx - 1) {
        let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
        if surface(x, z) != nil { continue }
        let h = H[j * G.nx + i]
        var nb = [Float](); for dj in -1...1 { for di in -1...1 where di != 0 || dj != 0 { nb.append(H[(j + dj) * G.nx + i + di]) } }
        guard let mx = nb.max(), h > mx + 0.3 else { continue }
        nb.sort(); G.h[j * G.nx + i] = nb[4]; n += 1
      } }
    }
    // 톱니 메우기: 타일 틈 메우기 (fillTileGaps) 가 올린 꼭짓점과 안 올린 꼭짓점이 대각선 계단으로 섞여 (예: 203 남쪽 잔디 23.6 옆 옛 DEM 21.x) 피라미드 줄로 보였음
    //  -> 타일 없는 꼭짓점이 이웃 8 개 중 4 개 넘게 0.5 m 넘게 높으면 그 높은 이웃들의 가운데 값으로 (3 번 되풀이 = 3 m 안만 번짐)
    for _ in 0..<3 {
      let H = G.h
      for j in 1..<(G.nz - 1) { for i in 1..<(G.nx - 1) {
        let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
        if surface(x, z) != nil { continue }
        let h = H[j * G.nx + i]
        var up = [Float](); for dj in -1...1 { for di in -1...1 where di != 0 || dj != 0 { let v = H[(j + dj) * G.nx + i + di]; if v > h + 0.5 { up.append(v) } } }
        if up.count >= 4 { up.sort(); G.h[j * G.nx + i] = up[up.count / 2]; n += 1 }
      } }
    }
    return n
  }
  static func pullTerrain(_ G: inout GroundInfo) -> Int {
    guard !surf.isEmpty else { return 0 }
    var n = 0
    for j in 0..<G.nz { for i in 0..<G.nx {
      let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
      let ci = Int(floor((x - sx0) / sd)), cj = Int(floor((z - sz0) / sd))
      if ci < -2 || cj < -2 || ci > snx + 1 || cj > snz + 1 { continue }
      var m = Float.infinity
      for dj in -2...1 { for di in -2...1 {
        let a = ci + di, b = cj + dj
        if a < 0 || b < 0 || a >= snx || b >= snz { continue }
        let v = surf[b * snx + a]; if !v.isNaN { m = min(m, v) }
      } }
      if m.isFinite, G.h[j * G.nx + i] > m - 0.05 { G.h[j * G.nx + i] = m - 0.05; n += 1 }
    } }
    return n
  }

  // 같은 포장 두 구역 사이 이음 세운 면 ('kerb' 삼각형 둘레 0.7 m 네 점의 윗면이 모두 z08 줄무늬 포장). pano11739 사진은 그 자리가 평평한 회색 벽돌 띠 + 빗물받이
  //  (하늘 세션 11-18 밤, 짝 r22 / r26) 인데 타일엔 0.15~0.19 m 단 (한쪽 47.98 / 다른 쪽 47.80) 이 있었음
  static var seamPts = [(SIMD2<Float>, Float)]()   // 이음 점 xz, 낮은 쪽 높이
  static func seamTri(_ g: Grp, _ k: Int) -> Bool {
    let ia = Int(g.I[k]), ib = Int(g.I[k + 1]), ic = Int(g.I[k + 2])
    let cx = (g.P[ia].x + g.P[ib].x + g.P[ic].x) / 3, cz = (g.P[ia].z + g.P[ib].z + g.P[ic].z) / 3
    var ok = 0, st = 0
    for d in [(Float(0.7), Float(0)), (-0.7, 0), (0, 0.7), (0, -0.7)] {
      if let m = topMat(cx + d.0, cz + d.1), m.hasPrefix("stripe_z08") || m == "kerb" { ok += 1; if m.hasPrefix("stripe_z08") { st += 1 } }
    }
    return ok >= 3 && st >= 1   // 이음 끝 (한 쪽이 화단 등) 조각도 잡게 넷 중 셋. 12-02 (z05_walk tw2): 둘레가 모두 연석 (넓은 연석 타일, Z05 전산정보관 앞) 이면 이음이 아님 — 덮개가 밝은 쐐기로 섰음
  }
  static func seamPass() {
    seamPts = []
    for g in groups where g.mat == "kerb" {
      var k = 0
      while k + 2 < g.I.count {
        if seamTri(g, k) {
          let ia = Int(g.I[k]), ib = Int(g.I[k + 1]), ic = Int(g.I[k + 2])
          let cx = (g.P[ia].x + g.P[ib].x + g.P[ic].x) / 3, cz = (g.P[ia].z + g.P[ib].z + g.P[ic].z) / 3
          var ys = [Float]()
          for d in [(Float(0.7), Float(0)), (-0.7, 0), (0, 0.7), (0, -0.7)] { if topMat(cx + d.0, cz + d.1) != "kerb", let y = surface(cx + d.0, cz + d.1) { ys.append(y) } }
          if let yl = ys.min() { seamPts.append((SIMD2(cx, cz), yl)) }
        }
        k += 3
      }
    }
  }
  static func seamNear(_ x: Float, _ z: Float) -> (Float, Float)? {
    var best: (Float, Float)? = nil
    for (p, y) in seamPts { let d = length(p - SIMD2(x, z)); if d < 2.0, best == nil || d < best!.1 { best = (y, d) } }
    return best
  }

  // 건물 벽 밑 메움: 옛 1 m 높이장이 캠퍼스 타일 가장자리와 건물 벽 사이에서 1~3 m 꺼져 있던 곳 (203 남쪽 벽 밑 21~22 vs 앞 보도 23.9, pano11764 짝 r36: 생울타리가 뜸)
  //  lite L0 윤곽 바깥 3 m 안 꼭짓점이 4 m 안 타일 윗면 최고값보다 0.4 m 넘게 낮으면 그 값 - 5 cm 로 올림
  // 땅 판 (data/ground_marks.json patches) 밑으로 옛 높이장 내리기 (1 m 둘레까지)
  static func pullUnderPatches(_ G: inout GroundInfo) -> Int {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let PT = J["patches"] as? [[String: Any]] else { return 0 }
    var n = 0
    for pt in PT {
      guard let poly = pt["poly"] as? [[Double]], let yv = pt["y"] as? Double else { continue }
      let r = poly.map { SIMD2(Float($0[0]), Float($0[1])) }
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity); for p in r { lo = min(lo, p); hi = max(hi, p) }
      lo -= 1.5; hi += 1.5
      for j in max(0, Int((lo.y - G.z0) / G.d))...min(G.nz - 1, Int((hi.y - G.z0) / G.d) + 1) { for i in max(0, Int((lo.x - G.x0) / G.d))...min(G.nx - 1, Int((hi.x - G.x0) / G.d) + 1) {
        let p = SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d)
        let strict = GroundZones.inside(p, r)
        var inside = strict
        if !inside { for dx: Float in [-1, 0, 1] { for dz: Float in [-1, 0, 1] where GroundZones.inside(p + SIMD2(dx, dz), r) { inside = true } } }
        // 올리기는 다각형 안 꼭짓점만, height_fix 상자 안은 안 올림 (11-19: 310 북동 잔디 판 35.83 의 남쪽 모서리가 현관 A 앞 마당 (23.6) 까지 걸쳐, 1 m 넓힌 칸까지 옛 땅을 35.78 로 올려 현관 앞에 12 m 세로 쐐기가 섰음, 땅 세션 r41 ent5)
        let inFix = fixBoxes.contains { b in let a = dot(p, b.t), d = dot(p, b.n); return a >= b.a0 - 1 && a <= b.a1 + 1 && d >= b.dA - 4 && d <= b.dB + 1 }
        let raise = strict && !inFix && (pt["draw"] as? Bool ?? true) && G.h[j * G.nx + i] < Float(yv) - 0.6
        if strict && !inFix && (pt["flatten"] as? Bool ?? false) { G.h[j * G.nx + i] = Float(yv); n += 1; continue }   // flatten (판 안 그림): 옛 땅 자체를 y 로 (11-24 203 남쪽 잔디: 판 가장자리가 옆 땅보다 0.1 m 솟은 턱으로 보였음)
        if inside, G.h[j * G.nx + i] > Float(yv) - 0.05 || raise { G.h[j * G.nx + i] = Float(yv) - 0.05; n += 1 }
      } }
    }
    return n
  }

  // 타일 틈 메우기 (11-19 Z03 영신관 / 107 남쪽: 타일 사이 빈 칸으로 1~2 m 낮은 옛 땅이 검은 도랑 / 구덩이로 보였음, tools/survey/holes.py 로 347 칸).
  //  옛 땅 꼭짓점 칸에 타일 윗면이 없고 2.5 m 안 타일 윗면이 0.4 m 넘게 높으면, 1 m 안 타일 윗면의 가장 낮은 값 (없으면 가장 가까운 윗면) - 5 cm 로 올림.
  //  가장 낮은 값을 써서 옆 낮은 타일 위로 땅이 솟지 않게 함
  static var fixBoxes = [(t: SIMD2<Float>, n: SIMD2<Float>, a0: Float, a1: Float, dA: Float, dB: Float, target: (SIMD3<Float>) -> Float)]()
  static func fillTileGaps(_ G: inout GroundInfo) -> Int {
    guard !surf.isEmpty else { return 0 }
    var n = 0
    // height_fix 상자 안 옛 땅: 타일을 내린 높이 - 5 cm 아래로 (11-19 310 현관 A: 현관 안 / 유리선 쪽 타일 없는 칸의 옛 땅 24.2~25.3 이 내린 마당 23.6 위로 세로 쐐기로 섰음)
    for b in fixBoxes {
      for j in 0..<G.nz { for i in 0..<G.nx {
        let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d, p = SIMD2(x, z), a = dot(p, b.t), d = dot(p, b.n)
        if a < b.a0 - 1 || a > b.a1 + 1 || d < b.dA - 4 || d > b.dB + 1 { continue }   // d 작은 쪽 (310 은 건물 안쪽) 은 4 m 더: 상자 밖 첫 꼭짓점 (26 m) 과 잇는 쐐기가 유리선 앞에 섰음
        let y = b.target(SIMD3(x, 0, z)) - 0.05, q = j * G.nx + i
        if G.h[q] > y { G.h[q] = y; n += 1 }
      } }
    }
    
    for j in 0..<G.nz { for i in 0..<G.nx {
      let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
      let ci = Int(floor((x - sx0) / sd)), cj = Int(floor((z - sz0) / sd))
      if ci < 5 || cj < 5 || ci >= snx - 5 || cj >= snz - 5 { continue }
      if !surf[cj * snx + ci].isNaN { continue }
      var near1 = Float.infinity, nearest: Float? = nil, nd = Int.max, hi = -Float.infinity
      for dj in -5...5 { for di in -5...5 {
        let v = surf[(cj + dj) * snx + ci + di]; if v.isNaN { continue }
        let r2 = di * di + dj * dj; if r2 > 25 { continue }
        hi = max(hi, v)
        if r2 <= 4 { near1 = min(near1, v) }
        if r2 < nd { nd = r2; nearest = v }
      } }
      let q = j * G.nx + i
      // 내리기: 1 m 안 타일 윗면보다 높은 옛 땅 (벽과 포장 가장자리 사이 틈에서 둔덕으로 솟았음, 11-19 Z04 106 유리벽 밑) -> 그 높이 - 5 cm
      if near1.isFinite && G.h[q] > near1 - 0.05 { G.h[q] = near1 - 0.05; n += 1; continue }
      guard let nv = nearest, hi - G.h[q] > 0.4 else { continue }
      let y = (near1.isFinite ? near1 : nv) - 0.05
      if y > G.h[q] { G.h[q] = y; n += 1 }
    } }
    return n
  }
  // 건물 윤곽 (lite L0) 안 옛 땅 내리기 (11-19 Z04 106 유리벽 밑 '눈 더미'): 비탈에 선 건물 안 옛 땅이 거리보다 높아,
  //  그 꼭짓점과 바깥 포장 꼭짓점을 잇는 삼각형이 벽 밑 포장을 뚫고 회색 둔덕으로 보였음. 윤곽 안 꼭짓점을 4 m 안 타일 윗면 가장 낮은 값 - 0.1 아래로
  static func pullInsideBuildings(_ G: inout GroundInfo) -> Int {
    guard !surf.isEmpty else { return 0 }
    var rings = [[SIMD2<Float>]]()
    let dir = LITE + "/layers"
    for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasPrefix("b") && f.hasSuffix(".json") {
      guard let d = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + f)), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let S = J["solids"] as? [[String: Any]] else { continue }
      for so in S where (so["layer"] as? String) == "L0" { if let o = so["outline"] as? [[Double]], o.count >= 3 { rings.append(o.map { SIMD2(Float($0[0]), Float($0[1])) }) } }
    }
    // 12-02 (z05_walk pm10d / tw2 / tw4, B18): 캠퍼스 밖 건물 (cau.json, Offcampus) 윤곽 안 옛 땅도. 마을 집 밑 옛 땅 꼭짓점이 골목 타일보다 높아 집 벽 밑에 흰 세모 피라미드가 섰음
    if let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/3D-Dev-wt/gfx/assets/cau/cau.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let BL = J["buildings"] as? [[String: Any]] {
      var excl = [(SIMD2<Float>, Float)]()   // 세우지 않는 건물 (data/bldg_exclude.json) 밑은 그대로 (안 내림: 건물 없이 구덩이가 됨)
      if let ed = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/bldg_exclude.json")), let EJ = try? JSONSerialization.jsonObject(with: ed) as? [String: Any], let EX = EJ["exclude"] as? [[String: Any]] {
        for e in EX { if let c = e["c"] as? [Double], let r = e["r"] as? Double { excl.append((SIMD2(Float(c[0]), Float(c[1])), Float(r))) } }
      }
      for b in BL where (b["k"] as? String) != "university" {
        guard let pp = b["p"] as? [[Double]], pp.count >= 3 else { continue }
        let o = pp.map { SIMD2(Float($0[0]), Float($0[1])) }, c = o.reduce(SIMD2<Float>(0, 0), +) / Float(o.count)
        if excl.contains(where: { length(c - $0.0) < $0.1 }) { continue }
        rings.append(o)
      }
    }
    // 12-04 세계 짓기 시간 (3.3 s): 꼭짓점마다 값 m 은 자리에만 달림 (고리와 무관) -> 고리 안 꼭짓점을 한 번만 모으고 (겹친 고리 중복 뺌) 8 스레드로 나눠 셈. 결과 같음
    var mark = [Bool](repeating: false, count: G.nx * G.nz)
    for r in rings {
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for p in r { lo = min(lo, p); hi = max(hi, p) }
      let i0 = max(0, Int((lo.x - G.x0) / G.d)), i1 = min(G.nx - 1, Int((hi.x - G.x0) / G.d) + 1)
      let j0 = max(0, Int((lo.y - G.z0) / G.d)), j1 = min(G.nz - 1, Int((hi.y - G.z0) / G.d) + 1)
      if i0 > i1 || j0 > j1 { continue }
      for j in j0...j1 { for i in i0...i1 where !mark[j * G.nx + i] {
        if GroundZones.inside(SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d), r) { mark[j * G.nx + i] = true }
      } }
    }
    let qs = mark.indices.filter { mark[$0] }
    _ = steepCells.count   // 게으른 정적 값을 스레드 나누기 전에 만듦
    var ms = [Float](repeating: .infinity, count: qs.count)
    let nx = G.nx, x0 = G.x0, z0 = G.z0, d = G.d, T = 8
    ms.withUnsafeMutableBufferPointer { mp in
      let out = mp
      DispatchQueue.concurrentPerform(iterations: T) { t in
        var k = t; while k < qs.count {
          let q = qs[k], p = SIMD2(x0 + Float(q % nx) * d, z0 + Float(q / nx) * d)
          var m = Float.infinity
          var dz: Float = -4; while dz <= 4 { var dx: Float = -4; while dx <= 4 { if dx * dx + dz * dz <= 16, let v = surface(p.x + dx, p.y + dz) { m = min(m, v) }; dx += 0.5 }; dz += 0.5 }
          // 둘레 세운 타일 면 (빛우물 / 성큰 벽) 밑끝도 봄: 106 유리벽 앞 빛우물 (벽 밑 12.0, 포장 15.4) 에 옛 땅이 15 m 로 남아 둔덕으로 보였음
          let ci = Int64(floor(p.x / 0.25)), cj = Int64(floor(p.y / 0.25))
          for di in -16...16 { for dj in -16...16 where di * di + dj * dj <= 256 { if let v = steepCells[(ci + Int64(di)) &* 1_000_003 &+ (cj + Int64(dj))] { m = min(m, v.x) } } }
          out[k] = m; k += T
        }
      }
    }
    var n = 0
    for (k, q) in qs.enumerated() { let m = ms[k]; if m.isFinite && G.h[q] > m - 0.1 { G.h[q] = m - 0.1; n += 1 } }
    return n
  }
  static func fillNearWalls(_ G: inout GroundInfo) -> Int {
    guard !surf.isEmpty else { return 0 }
    var rings = [[SIMD2<Float>]]()
    let dir = LITE + "/layers"
    for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasPrefix("b") && f.hasSuffix(".json") {
      guard let d = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + f)), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let S = J["solids"] as? [[String: Any]] else { continue }
      for so in S where (so["layer"] as? String) == "L0" { if let o = so["outline"] as? [[Double]], o.count >= 3 { rings.append(o.map { SIMD2(Float($0[0]), Float($0[1])) }) } }
    }
    var n = 0
    for r in rings {
      var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
      for p in r { lo = min(lo, p); hi = max(hi, p) }
      lo -= 3.5; hi += 3.5
      let i0 = max(0, Int((lo.x - G.x0) / G.d)), i1 = min(G.nx - 1, Int((hi.x - G.x0) / G.d) + 1)
      let j0 = max(0, Int((lo.y - G.z0) / G.d)), j1 = min(G.nz - 1, Int((hi.y - G.z0) / G.d) + 1)
      if i0 > i1 || j0 > j1 { continue }
      for j in j0...j1 { for i in i0...i1 {
        let p = SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d)
        if GroundZones.inside(p, r) { continue }
        var dmin = Float.infinity
        for k in 0..<r.count { let a = r[k], b = r[(k + 1) % r.count], ab = b - a, l2 = dot(ab, ab); if l2 < 1e-6 { continue }; let t = max(0, min(1, dot(p - a, ab) / l2)); dmin = min(dmin, length(p - (a + ab * t))) }
        if dmin > 3 { continue }
        // 11-19 Z03: 꼭짓점 칸에 타일 윗면이 있으면 건드리지 않고 (옛 땅은 그 밑에 숨어야 함), 1 m 안 타일 윗면의 가장 낮은 값을 넘지 않게.
        //  전에는 4 m 안 가장 높은 면 (화단 3.5 m) 으로 올려 낮은 광장 (2.2) 위로 옛 땅이 줄무늬 쐐기로 솟았음 (y24b)
        if surface(p.x, p.y) != nil { continue }
        var top = -Float.infinity, lo1 = Float.infinity
        var dz: Float = -4; while dz <= 4 { var dx: Float = -4; while dx <= 4 { if dx * dx + dz * dz <= 16, let v = surface(p.x + dx, p.y + dz) { top = max(top, v); if dx * dx + dz * dz <= 1 { lo1 = min(lo1, v) } }; dx += 0.5 }; dz += 0.5 }
        if lo1.isFinite { top = min(top, lo1) }
        let q = j * G.nx + i
        if top.isFinite && top - G.h[q] > 0.4 { G.h[q] = top - 0.05; n += 1 }
      } }
    }
    return n
  }

  static var nSkirt = 0, nSkirtSkip = 0
  static let skirtsOn = arg("skirts") != "0"
  // 이미 세운 타일 면 (벽 / 화분 벽 / 연석 옆면 등, |ny| < 0.5) 이 지나는 0.25 m 칸: 치마가 그 면과 겹쳐 줄무늬로 깜빡였음 (11-19 Z06 204 밑 화분 벽)
  static var steepCells: [Int64: SIMD2<Float>] = {   // 칸 -> (세운 면 가장 낮은 y, 가장 높은 y)
    var S = [Int64: SIMD2<Float>]()
    for g in groups {
      var k = 0
      while k + 2 < g.I.count {
        let a = g.P[Int(g.I[k])], b = g.P[Int(g.I[k + 1])], c = g.P[Int(g.I[k + 2])]; k += 3
        let n = cross(b - a, c - a), l = length(n); if l < 1e-9 || abs(n.y) / l >= 0.5 { continue }
        let lo = min(a.y, b.y, c.y), hi = max(a.y, b.y, c.y)
        for (p, q) in [(a, b), (b, c), (c, a)] {
          let L = length(SIMD2(q.x - p.x, q.z - p.z)), m = max(1, Int(L / 0.12))
          for t in 0...m { let u = Float(t) / Float(m), x = p.x + (q.x - p.x) * u, z = p.z + (q.z - p.z) * u
            let key = Int64(floor(x / 0.25)) &* 1_000_003 &+ Int64(floor(z / 0.25))
            if let v = S[key] { S[key] = SIMD2(min(v.x, lo), max(v.y, hi)) } else { S[key] = SIMD2(lo, hi) } }
        }
      }
    }
    return S
  }()
  // 변 가운데 (x, y, z) 에서 0.25 m 안에 그 높이까지 올라오고 0.3 m 아래까지 내려가는 세운 면이 이미 있으면 true
  static func nearSteep(_ x: Float, _ y: Float, _ z: Float) -> Bool {
    let i = Int64(floor(x / 0.25)), j = Int64(floor(z / 0.25))
    for di in -1...1 { for dj in -1...1 { if let v = steepCells[(i + Int64(di)) &* 1_000_003 &+ (j + Int64(dj))], v.y >= y - 0.1, v.x <= y - 0.3 { return true } } }
    return false
  }
  static func add(_ B: MeshBuilder, tex: TextureLib, water: Material) -> Int {
    guard loaded else { return 0 }
    seamPass()
    var patchPolys = [[SIMD2<Float>]]()
    if let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let PT = PJ["patches"] as? [[String: Any]] {
      for pt in PT where (pt["cut_tiles"] as? Bool ?? false) { if let poly = (pt["tile_cut"] ?? pt["poly"]) as? [[Double]] { patchPolys.append(poly.map { SIMD2(Float($0[0]), Float($0[1])) }) } }
    }
    var overrides = [(box: SIMD4<Float>, from: [String], name: String, mat: Material, poly: [SIMD2<Float>])]()   /* poly (있으면): 상자 안 + 다각형 안 무게 중심만 (11-19 Z08: 겹치는 면마다 다른 색) */
    if let od = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/campus/mat_override.json")), let OJ = try? JSONSerialization.jsonObject(with: od) as? [String: Any], let OI = OJ["items"] as? [[String: Any]] {
      for o in OI {
        guard let bx = o["box"] as? [Double], let fr = o["from"] as? [String], let to = o["to"] as? [String: Any], let nm = to["name"] as? String, let al = to["albedo"] as? [Double] else { continue }
        var m = Material(); m.baseColor = SIMD4(Float(al[0]), Float(al[1]), Float(al[2]), 1); m.rough = Float(to["rough"] as? Double ?? 0.85); m.flags = MatFlag.double
        if let t = to["tex"] as? String { m.texBase = tex.index(t) }
        overrides.append((SIMD4(Float(bx[0]), Float(bx[1]), Float(bx[2]), Float(bx[3])), fr, nm, m, ((o["poly"] as? [[Double]]) ?? []).map { SIMD2(Float($0[0]), Float($0[1])) }))
      }
    }
    let MJ = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/campus/mats.json")))) as? [String: Any]
    let M = MJ?["mats"] as? [String: [String: Any]] ?? [:]
    // 재질마다 한 묶음. 법선: 같은 색인 꼭짓점끼리 면 법선 합 (생성기가 매끈한 분류는 꼭짓점을 합쳐 둠)
    var byMat = [String: Int](), mats = [Material]()
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]]()
    // 치마 재질: 화단 (shrub_bed / topiary) 옆 = 화강 막돌 벽 (VR pano16343 화분 벽 짙은 회색 돌, 어림), 잔디 / 숲 / 흙 옆 = 짙은 흙 둑, 나머지 = 그 면 재질
    func skirtSlot(_ key: String) -> Int {
      let kind: String? = ["shrub_bed", "topiary"].contains(key) ? "skirt_stone" : (["lawn", "forest_floor", "bare_soil", "soil"].contains(key) ? "skirt_soil" : nil)
      guard let k = kind else { return byMat[key]! }
      if let v = byMat[k] { return v }
      var m = Material(); m.flags = MatFlag.double; m.rough = 0.85
      if k == "skirt_stone" { let a = (M["stone_wall"]?["albedo"] as? [Double]) ?? [0.144, 0.125, 0.122]; m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.texBase = tex.index("granite") }
      else { m.baseColor = SIMD4(0.055, 0.048, 0.034, 1); m.texBase = tex.index("soil") }
      byMat[k] = mats.count; mats.append(m); I.append([]); return byMat[k]!
    }
    for g in groups {
      let key = g.mat
      if byMat[key] == nil {
        byMat[key] = mats.count; I.append([])
        var m = Material()
        if key == "water" { m = water }
        else {
          let v = M[key]; let a = (v?["albedo"] as? [Double]) ?? [0.3, 0.3, 0.29]
          m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.rough = Float(v?["rough"] as? Double ?? 0.85)
          // 화단 흙: 관목 덮개 (ShrubBeds) 틈으로 보이는 땅. 사진 pano11764 az150 은 짙은 흙 + 이끼 / 풀 -> 붉은 기를 뺀 짙은 갈녹 (어림, params 0.094 0.055 0.038 은 분홍으로 보였음)
          if key == "shrub_bed" { m.baseColor = SIMD4(0.050, 0.046, 0.030, 1) }
          // 숲 바닥 (나무 밑 비탈): params 0.147 0.086 0.059 (R/G 1.7) 이 AgX 룩 채도에서 분홍 비탈로 보였음 (11-19 점검 s006 / s012 / s032).
          //  여름 캠퍼스 숲 밑은 짙은 낙엽 + 풀 -> 짙은 갈녹 (어림, shrub_bed 와 같은 까닭), 풀잎은 Lawn 이 얼룩지게 덮음 (lawnOK)
          if key == "forest_floor" { m.baseColor = SIMD4(0.066, 0.058, 0.036, 1) }
          // 맨흙 (bare_soil): params 0.261 0.153 0.105 (R/G 1.71) 은 연어색. S-Map 2025 정사의 bare_soil 면 화소 (305 점): 선형 R/G 1.09, B/G 0.82, 밝기 = 아스팔트 면의 0.74 배
          //  (같은 정사에서 포장 / 아스팔트 색도가 알베도와 맞아 (R/G 1.05 vs 1.02) 정사 색도를 믿음) -> 아스팔트 알베도 밝기 0.0685 x 0.74 (11-19 정문 광장 북쪽 흙 띠, 잼)
          if key == "bare_soil" { m.baseColor = SIMD4(0.055, 0.0504, 0.0413, 1) }
          // ramp_green (본관 앞 경사로 칠, 자료 값은 '가정' 0.12 0.20 0.12 -> 민트색 판): S-Map 2025 정사 그 면 화소 (222 점) 선형 R/G 0.89, B/G 0.82, 밝기 = 같은 둘레 아스팔트의 1.4 배 (잼)
          //  -> 아스팔트 알베도 밝기 0.0685 x 1.4 (11-19 Z05, VR pano11852 f1: 바랜 초록 칠)
          if key == "ramp_green" { m.baseColor = SIMD4(0.088, 0.099, 0.081, 1) }
          if let t = v?["tex"] as? String, !t.isEmpty { m.texBase = tex.index(t) }
          m.kind = UInt32(v?["kind"] as? Int ?? 0)
          if key == "black_iron" { m.metal = 0.6 }
          if let st = v?["stripe"] as? [String: Any], let o = st["origin"] as? [Double], let L = st["light"] as? [Double], let D = st["dark"] as? [Double] {
            // 줄무늬 포장 (셰이더 kind 6 블록 띠, kind 7 벽돌 바둑판): emissive.xyz = 원점 x z + 각 (a = 0 이라 빛 없음), ior = 주기, transmission = 밝은 띠 폭, metal = 어두운 / 밝은 비
            m.kind = (st["mosaic"] as? Bool ?? false) ? 7 : 6
            m.emissive = SIMD4(Float(o[0]), Float(o[1]), Float(st["theta"] as! Double), 0)
            m.ior = Float(st["period"] as! Double); m.transmission = Float(st["light_w"] as! Double)
            m.baseColor = SIMD4(Float(L[0]), Float(L[1]), Float(L[2]), 1)
            m.metal = Float((D[0] + D[1] + D[2]) / (L[0] + L[1] + L[2]))
            // z08 (302 앞 / 후문 길) 회색 띠 폭: 사진 pano11739 바닥 정사 (하늘 세션, near_ground.md 11-18 밤) 회색 띠 약 1.0 m -> 밝은 폭 = 주기 3.2 - 1.0 (자료 1.6 은 회색 1.6 m)
            if key.hasPrefix("stripe_z08") { m.transmission = m.ior - 1.0 }
          }
          m.flags = MatFlag.double
        }
        mats.append(m)
      }
      let gi = byMat[key]!, base = UInt32(P.count)
      // 구역 이음 단 없애기 (아래 seamPass 참고): z08 포장 꼭짓점은 이음 2 m 안이면 낮은 쪽 높이로 비스듬히 내리고, 이음 세운 면 (kerb) 은 뺌
      var gI = g.I, gP = g.P
      var coverP = [SIMD3<Float>]()   // 이음 덮개 판 꼭짓점 (4 개씩), 타일 꼭짓점 뒤에 붙임
      if key.hasPrefix("stripe_z08") {
        for q in gP.indices {
          if let (ylow, dd) = seamNear(gP[q].x, gP[q].z), gP[q].y > ylow + 0.02 { gP[q].y = ylow + (gP[q].y - ylow) * min(1, dd / 2.0) }
        }
      } else if key == "kerb" {
        var keep = [UInt32](); var k2 = 0
        while k2 + 2 < g.I.count {
          if !seamTri(g, k2) { keep += [g.I[k2], g.I[k2 + 1], g.I[k2 + 2]] }
          k2 += 3
        }
        gI = keep
        // 이음 덮개: 세운 면을 빼면 두 구역 사이 틈 (약 0.1 m) 이 검게 보였음 (r26) -> 세운 면 삼각형마다 xz 로 가장 먼 두 꼭짓점을 잇는 폭 0.45 m 평판을 낮은 쪽 높이 + 3 mm 에 (회색 벽돌 띠, 사진)
        var k3 = 0
        if byMat["seam_cover"] == nil {
          byMat["seam_cover"] = mats.count; I.append([])
          var sm = Material(); sm.baseColor = SIMD4(0.22, 0.214, 0.198, 1); sm.rough = 0.85; sm.texBase = tex.index("pavers"); sm.flags = MatFlag.double   // GROUND z08 어두운 띠 색 (어림)
          mats.append(sm)
        }
        while k3 + 2 < g.I.count {
          if seamTri(g, k3) {
            let t3 = [g.P[Int(g.I[k3])], g.P[Int(g.I[k3 + 1])], g.P[Int(g.I[k3 + 2])]]
            var best = (0, 1), bd: Float = -1
            for (i, j) in [(0, 1), (0, 2), (1, 2)] { let dd = length(SIMD2(t3[i].x - t3[j].x, t3[i].z - t3[j].z)); if dd > bd { bd = dd; best = (i, j) } }
            if bd > 0.02 {
              let pa = SIMD2(t3[best.0].x, t3[best.0].z), pb = SIMD2(t3[best.1].x, t3[best.1].z)
              let uu = (pb - pa) / bd, vv = SIMD2(-uu.y, uu.x) * 0.225, ext = uu * 0.03
              let cxz = (pa + pb) / 2
              let yl = (seamNear(cxz.x, cxz.y)?.0 ?? min(t3[0].y, t3[1].y, t3[2].y)) + 0.003
              let e0: SIMD2<Float> = pa - ext, e1: SIMD2<Float> = pb + ext
              let q: [SIMD2<Float>] = [e0 - vv, e1 - vv, e1 + vv, e0 + vv]
              coverP += q.map { SIMD3($0.x, yl, $0.y) }
            }
          }
          k3 += 3
        }
      }
      var nn = [SIMD3<Float>](repeating: .zero, count: gP.count)
      var k = 0
      while k + 2 < g.I.count {
        let ia = Int(g.I[k]), ib = Int(g.I[k + 1]), ic = Int(g.I[k + 2]); k += 3
        let f = cross(gP[ib] - gP[ia], gP[ic] - gP[ia])
        nn[ia] += f; nn[ib] += f; nn[ic] += f
      }
      for q in 0..<gP.count { let l = length(nn[q]); nn[q] = l > 1e-12 ? nn[q] / l : SIMD3(0, 1, 0) }
      // 꺾인 곳 법선 나누기 (11-19 Z04 106 앞 보도: 평평한 포장과 세운 면이 꼭짓점을 같이 써 평균 법선이 기울어, 평평한 포장에 밝은 '눈 더미' 세모가 그려졌음).
      //  면 법선과 꼭짓점 법선이 35 도 넘게 다른 삼각형은 제 꼭짓점 셋 (면 법선) 을 따로 가짐
      do {
        var k2 = 0
        while k2 + 2 < gI.count {
          let ia = Int(gI[k2]), ib = Int(gI[k2 + 1]), ic = Int(gI[k2 + 2])
          let f = cross(gP[ib] - gP[ia], gP[ic] - gP[ia]), lf = length(f)
          if lf > 1e-12 {
            let fn = f / lf
            if min(dot(fn, nn[ia]), dot(fn, nn[ib]), dot(fn, nn[ic])) < 0.82 {
              let nv = UInt32(gP.count); gP += [gP[ia], gP[ib], gP[ic]]; nn += [fn, fn, fn]
              gI[k2] = nv; gI[k2 + 1] = nv + 1; gI[k2 + 2] = nv + 2
            }
          }
          k2 += 3
        }
      }
      for q in 0..<gP.count { P.append(gP[q]); N.append(nn[q]) }
      // 자리별 재질 바꾸기 (data/campus/mat_override.json)
      var keepI = [UInt32]()
      var k5 = 0
      while k5 + 2 < gI.count {
        let a = gP[Int(gI[k5])], b = gP[Int(gI[k5 + 1])], c = gP[Int(gI[k5 + 2])], cx = (a.x + b.x + c.x) / 3, cz = (a.z + b.z + c.z) / 3
        if !g.edit && patchPolys.contains(where: { pg in [SIMD2(cx, cz), SIMD2(a.x, a.z), SIMD2(b.x, b.z), SIMD2(c.x, c.z)].contains(where: { GroundZones.inside($0, pg) }) }) { k5 += 3; continue }   // 땅 판 (ground_marks patches) 이 대신함. 12-02: tile_edits 로 고친 면 (g.edit) 은 빼지 않음 — 310 옥상 주차장 데크 밑 판 (z ~413) 이 섬 / 보도 면을 통째로 빼 구멍 (pano11757 r63)
        // 연못 정원 판석 길 (data/pond_garden.json): 무게 중심이 길 안이고 세 꼭짓점이 길 + 0.5 m 안인 윗면 타일은 판석 판이 대신함 (11-21 짝 r50: 밑 포장 / 연석 줄이 판석 위로 밝은 줄로 비쳤음). 계단 / 벽 / 물은 둠
        if !["stair", "water"].contains(key) && topMat(cx, cz) != "stair" && PondGarden.inPath(SIMD2(cx, cz))   /* 11-22 pk12b: 판석은 계단 칸을 건너뛰니 그 칸 밑 타일은 둠 (계단 발치 검은 홈) */ && ([a, b, c].allSatisfy({ PondGarden.inPath(SIMD2($0.x, $0.z), margin: 0.5) }) || (2 * length(cross(b - a, c - a)) / 2 / max(length(b - a), length(c - b), length(a - c)) < 0.35 && [a, b, c].allSatisfy({ PondGarden.inPath(SIMD2($0.x, $0.z), margin: 1.5) }))) { k5 += 3; continue }   // 가는 띠 (폭 < 0.35 m, 연석 / 표시 줄) 는 무게 중심만 길 안이어도
        if let ov = overrides.first(where: { $0.from.contains(key) && cx >= $0.box.x && cz >= $0.box.y && cx <= $0.box.z && cz <= $0.box.w && ($0.poly.isEmpty || GroundZones.inside(SIMD2(cx, cz), $0.poly)) }) {
          if byMat[ov.name] == nil { byMat[ov.name] = mats.count; I.append([]); mats.append(ov.mat) }
          I[byMat[ov.name]!] += [gI[k5] + base, gI[k5 + 1] + base, gI[k5 + 2] + base]
        } else { keepI += [gI[k5], gI[k5 + 1], gI[k5 + 2]] }
        k5 += 3
      }
      I[gi] += keepI.map { $0 + base }
      // 가장자리 치마 (11-19 Z03 107 남쪽): 높은 면 (숲 바닥 2.7) 과 낮은 면 (포장 1.7) 사이 단에 세운 면이 없어, 낮은 쪽에서 높은 타일 밑 (어두운 옛 땅) 이
      //  검은 틈으로 보였음. 거의 수평인 삼각형의 묶음 가장자리 변 (한 삼각형만 쓰는 변) 마다 같은 재질로 1.2 m 내린 세운 면. 옆 면이 같은 높이면 그 밑에 숨음
      if skirtsOn && !["mark", "wall", "water", "rail", "fence"].contains(g.cls) && !key.hasPrefix("mark") && key != "water" {
        struct EK: Hashable { var a: SIMD3<Int32>; var b: SIMD3<Int32> }
        func kq(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x * 100).rounded()), Int32((p.y * 100).rounded()), Int32((p.z * 100).rounded())) }
        var cnt = [EK: (Int, UInt32, UInt32, UInt32)]()
        var k6 = 0
        while k6 + 2 < keepI.count {
          let t3 = [keepI[k6], keepI[k6 + 1], keepI[k6 + 2]]; k6 += 3
          let a = gP[Int(t3[0])], b = gP[Int(t3[1])], c = gP[Int(t3[2])], nn = cross(b - a, c - a), l = length(nn)
          if l < 1e-9 || abs(nn.y) / l < 0.5 { continue }
          for e in 0..<3 {
            let ia = t3[e], ib = t3[(e + 1) % 3], qa = kq(gP[Int(ia)]), qb = kq(gP[Int(ib)])
            let key2 = (qa.x, qa.y, qa.z) < (qb.x, qb.y, qb.z) ? EK(a: qa, b: qb) : EK(a: qb, b: qa)
            if let v = cnt[key2] { cnt[key2] = (v.0 + 1, v.1, v.2, v.3) } else { cnt[key2] = (1, ia, ib, t3[(e + 2) % 3]) }
          }
        }
        for (_, v) in cnt where v.0 == 1 {
          var a = gP[Int(v.1)], b = gP[Int(v.2)]
          if length(SIMD2(b.x - a.x, b.z - a.z)) < 0.02 { continue }
          // 면 안쪽으로 4 cm 들임: 이미 세운 타일 면 (화분 벽 등) 이 있으면 그 뒤에 숨어 겹침 줄무늬가 안 생기고, 없는 곳에서만 보임
          let c3 = gP[Int(v.3)], e2 = normalize(SIMD2(b.x - a.x, b.z - a.z)); var inw = SIMD2(-e2.y, e2.x)
          if dot(SIMD2(c3.x - a.x, c3.z - a.z), inw) < 0 { inw = -inw }
          let off = SIMD3(inw.x, 0, inw.y) * 0.04; a += off; b += off
          let dn = SIMD3<Float>(0, -3.0, 0), s0 = UInt32(P.count)   // 3 m (1.2 m 는 y09d 처럼 아래 땅이 더 낮은 단에서 밑이 떠 보였음)
          var nrm = normalize(cross(b - a, dn)); if !nrm.x.isFinite { nrm = SIMD3(0, 0, 1) }
          P += [a, b, b + dn, a + dn]; N += [nrm, nrm, nrm, nrm]
          I[skirtSlot(key)] += [s0, s0 + 1, s0 + 2, s0, s0 + 2, s0 + 3]; nSkirt += 1
        }
      }
      if !coverP.isEmpty {
        var k4 = 0
        while k4 + 3 < coverP.count { let s0 = UInt32(P.count); P += Array(coverP[k4..<(k4 + 4)]); N += [SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 0)]; I[byMat["seam_cover"]!] += [s0, s0 + 1, s0 + 2, s0, s0 + 2, s0 + 3]; k4 += 4 }
      }
    }
    var flat = [UInt32](), G = [(start: Int, count: Int, mat: Int)]()
    // 11-20 맑은 연못: 물 면은 따로 인스턴스 (마스크 2 = 유리 쪽: 그림자 광선이 물 면을 지나 바닥까지 감, 셰이더 F_WATER 유전체)
    let wslot = byMat["water"]
    for (gi, ix) in I.enumerated() where !ix.isEmpty && gi != wslot { G.append((flat.count, ix.count, gi)); flat += ix }
    if let w = wslot, !I[w].isEmpty {
      var remap = [UInt32: UInt32](), WP = [SIMD3<Float>](), WN = [SIMD3<Float>](), WI = [UInt32]()
      for i in I[w] { if let r = remap[i] { WI.append(r) } else { let r = UInt32(WP.count); remap[i] = r; WP.append(P[Int(i)]); WN.append(N[Int(i)]); WI.append(r) } }
      let wg = B.addGeo(positions: WP, normals: WN, indices: WI, groups: [(0, WI.count, 0)])
      B.objs.append(ObjRec(geo: wg, xforms: [matrix_identity_float4x4], tints: [], mats: [mats[w]], name: "pond water"))
    }
    log("캠퍼스 타일 가장자리 치마 \(nSkirt) 변 (세운 면과 겹쳐 뺀 변 \(nSkirtSkip))")
    if let dv = ProcessInfo.processInfo.environment["CAU_DUMPTILE"] {   // 측정용: "x,z,r" 안 삼각형 (재질 이름, 꼭짓점 셋) 을 출력
      let v = dv.split(separator: ",").map { Float($0)! }; let names = byMat.sorted { $0.value < $1.value }.map { $0.key }
      for (gi, ix) in I.enumerated() { var k = 0; while k + 2 < ix.count { let a = P[Int(ix[k])], b = P[Int(ix[k + 1])], c = P[Int(ix[k + 2])]; let cc = (a + b + c) / 3
        if length(SIMD2(cc.x - v[0], cc.z - v[1])) < v[2] && max(a.y, b.y, c.y) > (v.count > 3 ? v[3] : -1e9) { print("TRI \(names[gi]) \(a) \(b) \(c)") }; k += 3 } }
    }
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: G)
    if ProcessInfo.processInfo.environment["CAU_INSTLIST"] == "1" { let names = byMat.sorted { $0.value < $1.value }.map { $0.key }; for (k, g) in G.enumerated() { print("GEO campus \(k) \(names[g.mat])") } }   // 측정용: 묶음 번호 (CAU_DBG=7) -> 재질 이름
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "campus ground tiles"))
    return mats.count
  }
}
