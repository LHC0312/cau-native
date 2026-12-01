// 310 둘레 층 (310 둘레 세션이 잰 값으로 지은 면: recon/atl/b310_surround/scripts/build_mesh.py 출력 sites/310/live/site/surround_layer/mesh.json) 을 직접 읽음.
//  B3 마당 (35.8), NE / NW 큰 계단 + 에스컬레이터 + 유리 지붕, 옹벽 (W*), 화분 (P*), 304 쪽 마당, 축구장 둘레 물건 등. 형식: groups [{id, mat, cls, pos: 삼각형 목록 x y z ...}], colors {mat: '#rrggbb' (사진 고정 색)}
//  뺌: 310 본체 (B310.*, 정밀 모형이 맡음), 캠퍼스 땅 타일이 덮는 칸 (타일이 나중에 지어져 우선) 의 삼각형
//  옛 1 m 높이장: 둘레 층 윗면 (땅 / 경사) 아래로 내림 (CampusGround 와 같은 방식)
import Foundation
import simd

enum Surround {
  struct Grp { var id: String; var mat: String; var cls: String; var P: [SIMD3<Float>] }
  static var groups = [Grp]()
  // 11-25: 다시 지은 차도 면 (GP.road.xodr) 높이 — 0.5 m 칸 삼각형 목록으로 찾음 (차도 밖 몇 cm 는 가장 가까운 삼각형 평면 연장). 땅 표시 / 연석이 차도를 따라 기울 때
  static var roadCells: [Int64: [Int]]? = nil
  static func roadY(_ x: Float, _ z: Float) -> Float? {
    guard let g = groups.first(where: { $0.id == "GP.road.xodr" }) else { return nil }
    let P = g.P, cs: Float = 0.5
    if roadCells == nil {
      var C = [Int64: [Int]](); var k = 0
      while k + 2 < P.count {
        let a = P[k], b = P[k + 1], c = P[k + 2]
        let i0 = Int(floor(min(a.x, b.x, c.x) / cs)), i1 = Int(floor(max(a.x, b.x, c.x) / cs)), j0 = Int(floor(min(a.z, b.z, c.z) / cs)), j1 = Int(floor(max(a.z, b.z, c.z) / cs))
        if i1 - i0 < 40 && j1 - j0 < 40 { for j in j0...j1 { for i in i0...i1 { C[Int64(i) &* 1_000_003 &+ Int64(j), default: []].append(k) } } }
        k += 3
      }
      roadCells = C
    }
    var best: (Float, Float)? = nil
    let ci = Int(floor(x / cs)), cj = Int(floor(z / cs))
    for dj in -1...1 { for di in -1...1 {
      for k in roadCells![Int64(ci + di) &* 1_000_003 &+ Int64(cj + dj)] ?? [] {
        let a = P[k], b = P[k + 1], c = P[k + 2]
        let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
        let w0 = ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / det, w1 = ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / det, w2 = 1 - w0 - w1
        let d = max(0, -min(w0, w1, w2)), y = w0 * a.y + w1 * b.y + w2 * c.y
        if best == nil || d < best!.0 { best = (d, y) }
        if d == 0 { return y }
      }
    } }
    return best?.1
  }
  static var colors = [String: String]()
  static var sx0: Float = 0, sz0: Float = 0, snx = 0, snz = 0
  static let sd: Float = 0.5
  static var surf = [Float]()
  static var surfSoft = [Bool]()   // 11-22: 칸 윗면 (땅 묶음 가장 높은 면) 이 화단 / 흙 재질
  static func softAt(_ x: Float, _ z: Float) -> Bool { guard !surfSoft.isEmpty else { return false }; let i = Int(floor((x - sx0) / sd)), j = Int(floor((z - sz0) / sd)); guard i >= 0 && j >= 0 && i < snx && j < snz else { return false }; return surfSoft[j * snx + i] }
  static var surfLo = [Float]()   // 땅 내리기용: 모든 윗면 (계단 디딤판 포함, 지붕 / 차양 뺌) 의 가장 낮은 값

  // 정밀 310 모형 (render_bin) 의 낮은 윗면 (y 20~50, 윗면) 도 땅 내리기에 씀: 310 기둥 밑에 옛 높이장이 솟아 베이지 쐐기로 보였음 (pano11765 짝 r28)
  static func precisePlates() -> [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] {
    let S = CG_ROOT + "/sites/310/live/site/v2"
    guard let b64 = try? String(contentsOfFile: S + "/render_bin.txt", encoding: .ascii), let raw = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)),
          let R = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: S + "/render.json")))) as? [String: Any], let G = R["groups"] as? [[String: Any]] else { return [] }
    var out = [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)]()
    raw.withUnsafeBytes { p in
      let f = p.bindMemory(to: Float.self)
      for g in G {
        let name = g["mat"] as? String ?? ""
        if name == "leaf" || name == "bark" || name.hasPrefix("b204") || name.hasPrefix("b208") || name.hasPrefix("bdorm") { continue }
        let off = (g["off"] as? Int ?? 0) / 3, cnt = (g["n"] as? Int ?? 0) / 3 / 3 * 3
        var k = 0
        while k + 2 < cnt {
          let i = (off + k) * 3
          let a = SIMD3(f[i], f[i + 1], f[i + 2]), b = SIMD3(f[i + 3], f[i + 4], f[i + 5]), c = SIMD3(f[i + 6], f[i + 7], f[i + 8]); k += 3
          if a.y < 20 || a.y > 50 { continue }
          let n = cross(b - a, c - a), l = length(n); if l < 1e-8 || abs(n.y) / l < 0.9 { continue }
          out.append((a, b, c))
        }
      }
    }
    return out
  }

  static var roadRebuilt = false
  static var roadRebuiltFile: Bool { (arg("roadsurf") ?? "1") != "0" && FileManager.default.fileExists(atPath: CG_ROOT + "/native/data/road_surface.json") }
  static func load() -> Int {
    let path = CG_ROOT + "/sites/310/live/site/surround_layer/mesh.json"
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let G = J["groups"] as? [[String: Any]] else { return 0 }
    colors = J["colors"] as? [String: String] ?? [:]
    var cutPolys = [[SIMD2<Float>]]()
    if let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let PT = PJ["patches"] as? [[String: Any]] {
      for pt in PT where (pt["cut_tiles"] as? Bool ?? false) && (pt["road_y"] as? String) != "surface" {   // 11-25: 차도 기울기를 따르는 판 (road_y surface) 은 둘레 층 (건널목 표시 / 보도 / 연석) 을 지우지 않음 (pano11757 az300 건널목이 지워졌었음)
      if let poly = pt["poly"] as? [[Double]] { cutPolys.append(poly.map { SIMD2(Float($0[0]), Float($0[1])) }) } }
    }
    var n = 0, dropRoad = 0
    var skip = (arg("surskip") ?? "").split(separator: ",").map(String.init)   // 시험: 둘레 층 덩이 id 앞머리로 빼기
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let A = SJ["skip"] as? [[String: Any]] { skip += A.compactMap { $0["id"] as? String } }
    // data/surround_skip.json "fix": id 앞머리 (+ suffix) 마다 위 높이 자르기 (ymax) / 재질 바꾸기 (mat, color). 첫 맞는 규칙만
    let keepB310: [[String: Any]] = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")))) as? [String: Any])?["keep_b310"] as? [[String: Any]] ?? []
    // 11-25 "cut": [{id (끝 $ = 정확히), box [x0, z0, x1, z1]}] 그 덩이의 상자 안 (무게중심) 삼각형만 뺌 (사진과 다른 몫만 잘라 냄, 덩이 통째 skip 대신)
    let cutRules: [(String, [Float])] = (((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")))) as? [String: Any])?["cut"] as? [[String: Any]] ?? []).compactMap { r in
      guard let i = r["id"] as? String, let b = r["box"] as? [Double], b.count == 4 else { return nil }; return (i, b.map { Float($0) }) }
    let fixRules: [[String: Any]] = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")))) as? [String: Any])?["fix"] as? [[String: Any]] ?? []
    // 11-24 (연못 걷기 pk25b / pk26b): 사진에서 잰 주차장 판 (VR.lot*, asphalt) 과 도로망 차도 (GP.road) 가 다른 높이로 엇갈려 겹쳐 차도가 접힌 금 / 검은 틈으로 보였음
    //  -> 주차장 판이 덮은 0.5 m 칸 (높이 차 0.8 m 안) 의 차도 / 표시 삼각형은 뺌 (주차장 판이 사진 기준)
    var lotCells = [SIMD2<Int32>: Float]()
    for g in G where (g["id"] as? String ?? "").hasPrefix("VR.lot") && (g["mat"] as? String) == "asphalt" {
      guard let pos = g["pos"] as? [Double] else { continue }
      var k = 0
      while k + 8 < pos.count {
        let a = SIMD3(Float(pos[k]), Float(pos[k + 1]), Float(pos[k + 2])), b = SIMD3(Float(pos[k + 3]), Float(pos[k + 4]), Float(pos[k + 5])), c = SIMD3(Float(pos[k + 6]), Float(pos[k + 7]), Float(pos[k + 8])); k += 9
        let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
        let i0 = Int32(floor(min(a.x, b.x, c.x) / 0.5)), i1 = Int32(floor(max(a.x, b.x, c.x) / 0.5)), j0 = Int32(floor(min(a.z, b.z, c.z) / 0.5)), j1 = Int32(floor(max(a.z, b.z, c.z) / 0.5))
        if i1 - i0 > 200 || j1 - j0 > 200 { continue }
        for j in j0...j1 { for i in i0...i1 {
          let px = (Float(i) + 0.5) * 0.5, pz = (Float(j) + 0.5) * 0.5
          let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det, w2 = 1 - w0 - w1
          if w0 >= -0.02 && w1 >= -0.02 && w2 >= -0.02 { lotCells[SIMD2(i, j)] = w0 * a.y + w1 * b.y + w2 * c.y }
        } }
      }
    }
    var dropLot = 0
    roadRebuilt = false
    for g in G {
      let id = g["id"] as? String ?? ""
      var keepBox: [Double]? = nil   // 11-25: 310 덩이 몫 (B310.*) 중 정밀 모형에 없는 조각은 상자 안만 살림 (data/surround_skip.json "keep_b310")
      if id.hasPrefix("B310") {
        guard let kb = keepB310.first(where: { id.hasPrefix($0["id"] as? String ?? "\u{1}") }), let bx = kb["box"] as? [Double] else { continue }
        keepBox = bx
      }
      if skip.contains(where: { $0.hasSuffix("$") ? id == String($0.dropLast()) : id.hasPrefix($0) }) { continue }   // b310 표시는 "310 둘레 몫" (계단 / 옹벽 / 화분) 이라 빼지 않음, 본체만 뺌
      guard var pos = g["pos"] as? [Double], pos.count >= 9 else { continue }
      // 11-24: 차도 면은 tools/road_surface.py 가 한 장으로 다시 지은 것 (차로 띠 / 갈림 메움 조각 사이 바늘 틈 / 두 겹 / 타일과 틈 없음). 그 면은 이미 타일 / 주차장을 뺐으므로 아래 거르기를 안 씀
      var rebuilt = false
      if id == "GP.road.xodr", (arg("roadsurf") ?? "1") != "0", let rd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/road_surface.json")), let RJ = try? JSONSerialization.jsonObject(with: rd) as? [String: Any], let rt = RJ["tris"] as? [Double], rt.count >= 9 { pos = rt; rebuilt = true; roadRebuilt = true }
      if !rebuilt && roadRebuiltFile && id.hasPrefix("VR.lot") && (g["mat"] as? String) == "asphalt" { continue }   // 주차장 판은 다시 지은 차도 면에 들어 있음
      let roadLike = !rebuilt && (id.hasPrefix("GP.road") || id.hasPrefix("GP.xodr"))
      var P = [SIMD3<Float>](); P.reserveCapacity(pos.count / 3)
      var k = 0
      while k + 8 < pos.count {
        let a = SIMD3(Float(pos[k]), Float(pos[k + 1]), Float(pos[k + 2])), b = SIMD3(Float(pos[k + 3]), Float(pos[k + 4]), Float(pos[k + 5])), c = SIMD3(Float(pos[k + 6]), Float(pos[k + 7]), Float(pos[k + 8]))
        k += 9
        let cx = (a.x + b.x + c.x) / 3, cz = (a.z + b.z + c.z) / 3
        if cutRules.contains(where: { r in (r.0.hasSuffix("$") ? id == String(r.0.dropLast()) : id.hasPrefix(r.0)) && cx >= r.1[0] && cz >= r.1[1] && cx <= r.1[2] && cz <= r.1[3] }) { continue }
        if let bx = keepBox, !(Double(cx) >= bx[0] && Double(cz) >= bx[1] && Double(cx) <= bx[2] && Double(cz) <= bx[3]) { continue }
        if !rebuilt && keepBox == nil && CampusGround.loaded && CampusGround.covered(cx, cz) { continue }
        // 11-22 (연못 걷기 점검 pk02d, 사용자 "단차 안 맞거나, 중복되거나"): 도로망 차도 / 표시 (GP.road / GP.xodr) 가 실제 차로보다 넓어 캠퍼스 타일 보도 / 화단 / 판석 위에
        //  ±0.3 m 높이로 한 겹 더 깔려 서로 엇갈린 금 / 기운 판으로 보였음 (차도 삼각형 4110 겹침, 화단 1764 / 보도 706 / 판석 364). 타일이 사진 기준이라 그 칸이 차도 재질이 아니면 차도 쪽을 뺌
        if roadLike, arg("droproad") != "0", CampusGround.loaded, let tm = CampusGround.topMat(cx, cz), !["asphalt", "road", "mark", "drive"].contains(where: { tm.contains($0) }), let ty = CampusGround.surface(cx, cz), abs((a.y + b.y + c.y) / 3 - ty) < 0.6 { dropRoad += 1; continue }
        if roadLike, let ly = lotCells[SIMD2(Int32(floor(cx / 0.5)), Int32(floor(cz / 0.5)))], abs((a.y + b.y + c.y) / 3 - ly) < 0.8 { dropLot += 1; continue }
        if !rebuilt && (g["cls"] as? String) != "sur_object" && cutPolys.contains(where: { GroundZones.inside(SIMD2(cx, cz), $0) }) && max(a.y, b.y, c.y) < 48.5 { continue }   // 땅 판 (cut_tiles) 자리 바닥
        P += [a, b, c]
      }
      if P.isEmpty { continue }
      n += P.count / 3
      var mat = g["mat"] as? String ?? ""
      for r in fixRules where id.hasPrefix(r["id"] as? String ?? "\u{1}") && (r["suffix"] == nil || id.hasSuffix(r["suffix"] as! String)) {
        if let ym = r["ymax"] as? Double { for i in P.indices { P[i].y = min(P[i].y, Float(ym)) } }
        if let yd = r["ydrop"] as? [Double], yd.count == 2 { for i in P.indices where P[i].y > Float(yd[0]) { P[i].y -= Float(yd[1]) } }
        if let sh = r["shift"] as? [Double], sh.count == 2, let bx = r["box"] as? [Double], bx.count == 4 {   // 11-25: 상자 안 (무게중심) 삼각형만 (dx, dz) 옮김 — 사진과 어긋난 도로망 물체 (pano11757 서쪽 고원식 건널목 3.6 m)
          var t = 0
          while t + 2 < P.count {
            let c = (P[t] + P[t + 1] + P[t + 2]) / 3
            if Double(c.x) >= bx[0] && Double(c.z) >= bx[1] && Double(c.x) <= bx[2] && Double(c.z) <= bx[3] { for q in t..<(t + 3) { P[q].x += Float(sh[0]); P[q].z += Float(sh[1]) } }
            t += 3
          }
        }   // 11-24: 위 꼭짓점만 내림 (윗 띠 두께 유지, ymax 는 띠를 납작하게 지움)
        if let m = r["mat"] as? String { mat = m; if let c = r["color"] as? String { colors[m] = c } }
        break
      }
      groups.append(Grp(id: id, mat: mat, cls: g["cls"] as? String ?? "", P: P))
    }
    // 11-25 (배치 점검, pano11757 az300): 자연석 옹벽 돌 (GP.rw_w.rockNNx.0~3) 이 돌마다 옆면 넷만 있는 뚜껑 없는 빈 상자라 속 / 비스듬한 면이 세모 톱니로 보였음
    //  -> data/surround_skip.json "boulders" (id 앞머리) 돌은 네 옆면 꼭짓점으로 잰 상자 (밑 네모 + 높이) 에 맞춘 닫힌 둥근 바윗덩이 (초타원체 + 흔들림) 로 다시 지음. 이웃 돌과 3 % 겹침
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let BP = SJ["boulders"] as? [String], !BP.isEmpty {
      var byRock = [String: [SIMD3<Float>]](), order = [String](), mat0 = "rock", cls0 = "sur_detail"
      groups.removeAll { g in
        guard BP.contains(where: { g.id.hasPrefix($0) }) else { return false }
        let key = g.id.split(separator: ".").dropLast().joined(separator: ".")
        if byRock[key] == nil { order.append(key) }
        byRock[key, default: []] += g.P; mat0 = g.mat; cls0 = g.cls; return true
      }
      var rng = SplitMix(s: 6925); var nb = 0
      for key in order {
        let Q = byRock[key]!; let y0 = Q.map { $0.y }.min()!, y1 = Q.map { $0.y }.max()!
        // 밑 꼭짓점 (y0 근처) 의 볼록 껍질 네 모서리 -> 가운데, 두 축
        var bot = [SIMD2<Float>]()
        for p in Q where p.y < y0 + 0.05 { let q = SIMD2(p.x, p.z); if !bot.contains(where: { length($0 - q) < 0.02 }) { bot.append(q) } }
        guard bot.count >= 3 else { continue }
        let cen = bot.reduce(SIMD2<Float>(0, 0), +) / Float(bot.count)
        var far = bot.max { length($0 - cen) < length($1 - cen) }!
        var ua = normalize(far - cen); var va = SIMD2(-ua.y, ua.x)
        // 축을 가장 긴 변 쪽으로: 변 방향 중 가장 긴 것
        var best: Float = 0
        for i in 0..<bot.count { for j in (i + 1)..<bot.count { let e = bot[j] - bot[i]; if length(e) > best && abs(dot(normalize(e), normalize(far - cen))) < 0.95 { best = length(e); ua = normalize(e) } } }
        va = SIMD2(-ua.y, ua.x); far = cen
        let hu = bot.map { abs(dot($0 - cen, ua)) }.max()! * 1.03, hv = bot.map { abs(dot($0 - cen, va)) }.max()! * 1.03
        let hh = (y1 - y0) * 0.5 * 1.03, cy = (y0 + y1) * 0.5 - 0.02
        let M = 12, L = 8, ex: Float = 2.6
        var noise = [Float](); for _ in 0..<(M * (L + 1)) { noise.append(rng.r(0.9, 1.06)) }
        func f(_ t: Float) -> Float { (t < 0 ? -1 : 1) * pow(abs(t), 2 / ex) }
        func vtx(_ i: Int, _ j: Int) -> SIMD3<Float> {
          let ph = Float.pi * Float(j) / Float(L) - Float.pi / 2, th = 2 * Float.pi * Float(i % M) / Float(M)
          let s = (j == 0 || j == L) ? 1 : noise[(i % M) * (L + 1) + j]
          let x = f(cos(ph) * cos(th)) * hu * s, z = f(cos(ph) * sin(th)) * hv * s, y = f(sin(ph)) * hh * (j == 0 ? 1 : s)
          let q = cen + ua * x + va * z; return SIMD3(q.x, cy + y, q.y)
        }
        var P = [SIMD3<Float>]()
        for j in 0..<L { for i in 0..<M {
          let a = vtx(i, j), b = vtx(i + 1, j), c = vtx(i + 1, j + 1), d = vtx(i, j + 1)
          if j > 0 { P += [a, c, b] }; if j < L - 1 { P += [a, d, c] }
        } }
        groups.append(Grp(id: key + ".boulder", mat: mat0, cls: cls0, P: P)); nb += 1
      }
      if nb > 0 { log("자연석 옹벽 돌 바윗덩이로 다시 지음 \(nb)") }
    }
    // 11-22 (연못 걷기 pk05a / pk07b): 도로망 표시 (GP.xodr.*mark*) 가 기운 차도 위에 평평한 판으로 놓여 차도가 뚫고 나와 톱니로 보였음 -> 표시 꼭짓점을 차도 윗면 + 1.2 cm 로 덮음
    do {
      let rd: Float = 0.25; var RY = [Int64: Float]()
      for g in groups where g.id.hasPrefix("GP.road") {
        var k = 0
        while k + 2 < g.P.count {
          let a = g.P[k], b = g.P[k + 1], c = g.P[k + 2]; k += 3
          let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
          let i0 = Int(floor(min(a.x, b.x, c.x) / rd)), i1 = Int(floor(max(a.x, b.x, c.x) / rd)), j0 = Int(floor(min(a.z, b.z, c.z) / rd)), j1 = Int(floor(max(a.z, b.z, c.z) / rd))
          if i1 - i0 > 200 || j1 - j0 > 200 { continue }
          for j in j0...j1 { for i in i0...i1 {
            let px = (Float(i) + 0.5) * rd, pz = (Float(j) + 0.5) * rd
            let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det, w2 = 1 - w0 - w1
            if w0 < -0.02 || w1 < -0.02 || w2 < -0.02 { continue }
            let y = w0 * a.y + w1 * b.y + w2 * c.y, key = Int64(i) &* 1_000_003 &+ Int64(j)
            RY[key] = max(RY[key] ?? -1e9, y)
          } }
        }
      }
      // 11-24 (연못 걷기 pk26b, 305 앞): 도로망 차도가 같은 자리에 두 겹 (0.05~0.3 m 차) 으로 겹치고 서로 기운 조각이 엇갈려 접힌 금 / 검은 쐐기 -> 차도 꼭짓점을 그 자리 차도 윗면 가장 높은 값으로 (겹친 아래 겹이 윗 겹에 붙음)
      var nSnap = 0
      if arg("roadsnap") != "0" && !roadRebuilt {
        for gi in groups.indices where groups[gi].id.hasPrefix("GP.road") {
          for vi in groups[gi].P.indices {
            let p = groups[gi].P[vi], key = Int64(Int(floor(p.x / rd))) &* 1_000_003 &+ Int64(Int(floor(p.z / rd)))
            if let ty = RY[key], ty > p.y + 0.01, ty < p.y + 0.35 { groups[gi].P[vi].y = ty; nSnap += 1 }
          }
        }
      }
      log("겹친 차도 꼭짓점 윗 겹에 붙임 \(nSnap)")
      var nd = 0
      // 11-25: 차도 기울기를 따르는 판 (ground_marks road_y surface) 안 고원식 건널목 표시는 차도에 구멍 없이 (road_surface.py) 다른 표시처럼 차도 윗면에 덮음 (판 47.3 높이로 떠 두꺼운 판처럼 보였음, pano11757 az60)
      var surfPolys = [[SIMD2<Float>]]()
      var snappedObj = Set<Int>()   // 12-02: 차도 윗면에 덮은 건널목 (판 안 obj) 은 아래 평면 맞춤에서 뺌 (전엔 맞춤이 덮은 높이를 다시 덮어써 기운 차도 위로 뜬 두꺼운 판, pano11757 az0 r63)
      if let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let PT = PJ["patches"] as? [[String: Any]] {
        for pt in PT where (pt["road_y"] as? String) == "surface" { if let poly = pt["poly"] as? [[Double]] { surfPolys.append(poly.map { SIMD2(Float($0[0]), Float($0[1])) }) } }
      }
      for gi in groups.indices where groups[gi].id.hasPrefix("GP.xodr") && groups[gi].mat.hasPrefix("mark") && (!groups[gi].id.hasPrefix("GP.xodr.obj") || (!groups[gi].P.isEmpty && surfPolys.contains { GroundZones.inside(SIMD2(groups[gi].P[0].x, groups[gi].P[0].z), $0) })) {   // obj (고원식 건널목) = 차도에 구멍을 내고 채운 돋움 판이라 그대로
        // 긴 삼각형 (건널목 줄 = 차로 폭 6 m 한 장) 은 끝 꼭짓점만 덮여 가운데가 차도에 묻혔음 -> 가장 긴 변 0.4 m 넘으면 반으로 쪼갬
        var src = groups[gi].P, out = [SIMD3<Float>](); out.reserveCapacity(src.count * 4)
        while !src.isEmpty {
          let c = src.removeLast(), b = src.removeLast(), a = src.removeLast()
          let lab = length(SIMD2(a.x - b.x, a.z - b.z)), lbc = length(SIMD2(b.x - c.x, b.z - c.z)), lca = length(SIMD2(c.x - a.x, c.z - a.z))
          let L = max(lab, lbc, lca)
          if L <= 0.4 || out.count + src.count > 400_000 { out += [a, b, c]; continue }
          if L == lab { let m = (a + b) / 2; src += [a, m, c, m, b, c] } else if L == lbc { let m = (b + c) / 2; src += [a, b, m, a, m, c] } else { let m = (c + a) / 2; src += [a, b, m, m, b, c] }
        }
        groups[gi].P = out
        if groups[gi].id.hasPrefix("GP.xodr.obj") { snappedObj.insert(gi) }
        for vi in groups[gi].P.indices {
          let p = groups[gi].P[vi]
          // 12-02: 다시 지은 차도면 그 자리 삼각형 높이 그대로 (roadY) + 3 mm (노랑 5 mm). 전엔 0.25 m 칸 최댓값 + 1.2 / 2 cm 라 칠이 떠 그림자 테가 생겨 두꺼운 판처럼 보였음 (pano11757 az0 r63)
          let ry: Float? = roadRebuilt ? Surround.roadY(p.x, p.z) : RY[Int64(Int(floor(p.x / rd))) &* 1_000_003 &+ Int64(Int(floor(p.z / rd)))]
          if let y = ry, abs(y - p.y) < 0.6 { groups[gi].P[vi].y = y + (roadRebuilt ? (groups[gi].mat.contains("yellow") ? 0.005 : 0.003) : (groups[gi].mat.contains("yellow") ? 0.02 : 0.012)); nd += 1 }   // 노랑이 흰 판 위 (겹친 두 판이 같은 높이라 섞여 구겨진 띠로 보였음)
        }
      }
      // 고원식 건널목 (GP.xodr.obj.*): 꼭짓점 높이가 들쭉날쭉해 판이 구겨지고 흰 / 노랑 줄 사이로 틈이 보였음 (pk05a / pk07b) -> 건널목 덩이 (3 m 칸 이음) 마다 평면 하나에 맞춤 (최소제곱), 노랑 + 5 mm
      var objIdx = [(Int, Int)]()   // (묶음, 꼭짓점)
      for gi in groups.indices where groups[gi].id.hasPrefix("GP.xodr.obj") && !snappedObj.contains(gi) { for vi in groups[gi].P.indices { objIdx.append((gi, vi)) } }
      func ck(_ p: SIMD3<Float>) -> SIMD2<Int32> { SIMD2(Int32(floor(p.x / 3)), Int32(floor(p.z / 3))) }
      var cells = [SIMD2<Int32>: [(Int, Int)]]()
      for (gi, vi) in objIdx { cells[ck(groups[gi].P[vi]), default: []].append((gi, vi)) }
      var seen = Set<SIMD2<Int32>>(), nPlates = 0
      for c0 in cells.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) where !seen.contains(c0) {
        var comp = [c0], st = [c0]; seen.insert(c0)
        while let c = st.popLast() { for dz: Int32 in -1...1 { for dx: Int32 in -1...1 { let nb = c &+ SIMD2(dx, dz); if cells[nb] != nil && !seen.contains(nb) { seen.insert(nb); comp.append(nb); st.append(nb) } } } }
        let vs = comp.flatMap { cells[$0]! }; if vs.count < 6 { continue }
        var m = simd_double3x3(0), r = SIMD3<Double>(0, 0, 0); var cx = 0.0, cz = 0.0
        for (gi, vi) in vs { cx += Double(groups[gi].P[vi].x); cz += Double(groups[gi].P[vi].z) }; cx /= Double(vs.count); cz /= Double(vs.count)
        for (gi, vi) in vs { let p = groups[gi].P[vi]; let v = SIMD3(1, Double(p.x) - cx, Double(p.z) - cz); m += simd_double3x3(columns: (v * v.x, v * v.y, v * v.z)); r += v * Double(p.y) }
        guard abs(m.determinant) > 1e-9 else { continue }
        let k = m.inverse * r
        for (gi, vi) in vs { let p = groups[gi].P[vi]; groups[gi].P[vi].y = Float(k.x + k.y * (Double(p.x) - cx) + k.z * (Double(p.z) - cz)) + (groups[gi].mat.contains("yellow") ? 0.005 : 0) }
        nPlates += 1
      }
      log("도로 표시 차도 위로 덮음 꼭짓점 \(nd), 고원식 건널목 평면 \(nPlates)")
    }
    // 11-22 (연못 걷기 pk04a / pk07b): 차도 (GP.road) 와 옆 타일 보도는 높이가 3 cm 안으로 같지만 평면에서 0.1~1 m 떨어져 그 틈으로 내린 옛 땅이 검은 홈으로 보였음
    //  -> 차도 가장자리 변 (한 삼각형만 쓰는 변) 마다 바깥으로 0.8 m 평판 (차도보다 2 cm 낮게, 바깥 끝 6 cm 낮게). 옆 면이 더 높으면 그 밑에 숨음
    var nApron = 0, nBr = 0
    for gi in groups.indices where groups[gi].id.hasPrefix("GP.road") && arg("apron") != "0" && !roadRebuilt {
      struct EK: Hashable { var a: SIMD3<Int32>; var b: SIMD3<Int32> }
      func q(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x * 100).rounded()), Int32((p.y * 100).rounded()), Int32((p.z * 100).rounded())) }
      var cnt = [EK: (Int, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)]()
      let P = groups[gi].P; var k = 0
      while k + 2 < P.count {
        for (a, b, c) in [(P[k], P[k + 1], P[k + 2]), (P[k + 1], P[k + 2], P[k]), (P[k + 2], P[k], P[k + 1])] {
          let qa = q(a), qb = q(b), key = (qa.x, qa.y, qa.z) < (qb.x, qb.y, qb.z) ? EK(a: qa, b: qb) : EK(a: qb, b: qa)
          if let v = cnt[key] { cnt[key] = (v.0 + 1, v.1, v.2, v.3) } else { cnt[key] = (1, a, b, c) }
        }
        k += 3
      }
      var add = [SIMD3<Float>]()
      // 11-24 (걷기 b303_walk pt23a / pt24a): 굽은 가장자리에서 변마다 따로 민 덧판 사이 쐐기 틈이 검은 눈금으로 보였음 -> 꼭짓점마다 이웃 가장자리 변 바깥 법선 평균으로 밀어 덧판끼리 맞붙게
      var vn = [SIMD3<Int32>: SIMD2<Float>]()
      var edges = [(SIMD3<Float>, SIMD3<Float>, SIMD2<Float>)]()
      for (_, v) in cnt where v.0 == 1 {
        let a = v.1, b = v.2, c = v.3, e = SIMD2(b.x - a.x, b.z - a.z), L = length(e); if L < 0.02 { continue }
        var n = SIMD2(-e.y, e.x) / L; if dot(n, SIMD2(c.x - a.x, c.z - a.z)) > 0 { n = -n }
        edges.append((a, b, n)); vn[q(a), default: .zero] += n; vn[q(b), default: .zero] += n
      }
      func off(_ p: SIMD3<Float>, _ n: SIMD2<Float>) -> SIMD3<Float> {
        var m = vn[q(p)] ?? n; if length(m) < 0.3 { m = n }   // 뾰족한 끝 / 되접힌 곳은 변 법선
        m = normalize(m); let cs = max(0.5, dot(m, n))
        return SIMD3<Float>(m.x, 0, m.y) * (0.8 / cs)
      }
      // 11-24 (b303_walk pt23a 가까이 본 그림): 차도 안쪽 T 이음 / 차선 묶음 사이 금이 '외톨 변' 으로 잡혀, 금 사이로 그늘진 덧판이 검은 바늘로 보였음
      //  -> 변 바깥 0.12 m 가 같은 차도 위 (0.25 m 칸) 면 금: 덧판 대신 차도 높이 다리 판 (0.2 m) 으로 메움
      var road = Set<SIMD2<Int32>>()
      do { var k2 = 0
        while k2 + 2 < P.count {
          let a = P[k2], b = P[k2 + 1], c = P[k2 + 2]; k2 += 3
          let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
          let i0 = Int32(floor(min(a.x, b.x, c.x) / 0.25)), i1 = Int32(floor(max(a.x, b.x, c.x) / 0.25)), j0 = Int32(floor(min(a.z, b.z, c.z) / 0.25)), j1 = Int32(floor(max(a.z, b.z, c.z) / 0.25))
          if i1 - i0 > 400 || j1 - j0 > 400 { continue }
          for j in j0...j1 { for i in i0...i1 {
            let px = (Float(i) + 0.5) * 0.25, pz = (Float(j) + 0.5) * 0.25
            let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det
            if w0 >= -0.05 && w1 >= -0.05 && 1 - w0 - w1 >= -0.05 { road.insert(SIMD2(i, j)) }
          } }
        } }
      func onRoad(_ x: Float, _ z: Float) -> Bool { road.contains(SIMD2(Int32(floor(x / 0.25)), Int32(floor(z / 0.25)))) }
      var nBridge = 0
      for (a, b, n) in edges {
        let m = (a + b) / 2
        if onRoad(m.x + n.x * 0.12, m.z + n.y * 0.12) && onRoad(m.x + n.x * 0.3, m.z + n.y * 0.3) {
          let o = SIMD3<Float>(n.x, 0, n.y) * 0.2, up = SIMD3<Float>(0, 0.003, 0)
          let a0: SIMD3<Float> = a + up, b0: SIMD3<Float> = b + up, b2: SIMD3<Float> = b0 + o, a2: SIMD3<Float> = a0 + o
          add.append(a0); add.append(b0); add.append(b2); add.append(a0); add.append(b2); add.append(a2); nBridge += 1; continue
        }
        let d1 = SIMD3<Float>(0, 0.02, 0), d2 = SIMD3<Float>(0, 0.06, 0)
        let a1: SIMD3<Float> = a - d1, b1: SIMD3<Float> = b - d1, b2: SIMD3<Float> = b + off(b, n) - d2, a2: SIMD3<Float> = a + off(a, n) - d2
        add.append(a1); add.append(b1); add.append(b2); add.append(a1); add.append(b2); add.append(a2); nApron += 1
      }
      groups[gi].P += add; nBr += nBridge
    }
    log("차도 가장자리 덧판 \(nApron), 차도 금 다리 판 \(nBr)")
    // 11-22 (pk02d): 둘레 층 보도 판 (GP.swalk) 가장자리 변에 세운 면이 없어 차도보다 15 cm 높은 판 밑이 검은 틈으로 보였음 -> 한 삼각형만 쓰는 변마다 0.35 m 내린 연석 면 (같은 묶음)
    var nSk = 0
    for gi in groups.indices where ["GP.swalk", "GP.nwalk", "GP.walk", "GP.isle"].contains(where: { groups[gi].id.hasPrefix($0) }) {   // 11-24: nwalk / walk / isle 도 (305 앞 pt17b: 보도 판 47.94 와 찻길 47.80 사이 검은 틈)
      struct EK: Hashable { var a: SIMD3<Int32>; var b: SIMD3<Int32> }
      func q(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x * 100).rounded()), Int32((p.y * 100).rounded()), Int32((p.z * 100).rounded())) }
      var cnt = [EK: (Int, SIMD3<Float>, SIMD3<Float>)]()
      let P = groups[gi].P; var k = 0
      while k + 2 < P.count {
        for (a, b) in [(P[k], P[k + 1]), (P[k + 1], P[k + 2]), (P[k + 2], P[k])] {
          let qa = q(a), qb = q(b), key = (qa.x, qa.y, qa.z) < (qb.x, qb.y, qb.z) ? EK(a: qa, b: qb) : EK(a: qb, b: qa)
          if let v = cnt[key] { cnt[key] = (v.0 + 1, v.1, v.2) } else { cnt[key] = (1, a, b) }
        }
        k += 3
      }
      for (_, v) in cnt where v.0 == 1 {
        let a = v.1, b = v.2, d = SIMD3<Float>(0, 0.35, 0)
        groups[gi].P += [a, b, b - d, a, b - d, a - d]; nSk += 1
      }
    }
    buildSurface()
    log("도로망 차도 / 표시가 타일 보도 / 화단과 겹친 삼각형 뺌 \(dropRoad), 주차장 판과 겹친 차도 뺌 \(dropLot), 둘레 보도 판 연석 면 \(nSk)")
    return n
  }

  static func buildSurface() {
    var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
    for g in groups { for p in g.P { lo = min(lo, SIMD2(p.x, p.z)); hi = max(hi, SIMD2(p.x, p.z)) } }
    let plates = precisePlates()
    for t in plates { for p in [t.0, t.1, t.2] { lo = min(lo, SIMD2(p.x, p.z)); hi = max(hi, SIMD2(p.x, p.z)) } }
    guard lo.x < hi.x else { return }
    sx0 = floor(lo.x) - 1; sz0 = floor(lo.y) - 1; snx = Int((hi.x - sx0) / sd) + 3; snz = Int((hi.y - sz0) / sd) + 3
    surf = [Float](repeating: .nan, count: snx * snz); surfLo = surf
    let roofy: Set<String> = ["glass", "metal", "dark_panel", "louver", "black_iron", "steel_pillar", "white", "red", "vent_louver", "mirror_face"]
    var tris = [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, Bool, Bool)]()
    let softM: Set<String> = ["garden", "soil", "forest_floor", "bed_dry", "lawn", "grass", "shrub_bed", "planting"]
    for g in groups where !roofy.contains(g.mat) && g.cls != "sur_object" {
      let isGround = g.cls == "sur_ground" || g.cls == "sur_ramp", soft = softM.contains(g.mat)
      var k = 0
      while k + 2 < g.P.count { tris.append((g.P[k], g.P[k + 1], g.P[k + 2], isGround, soft)); k += 3 }
    }
    for t in plates { tris.append((t.0, t.1, t.2, false, false)) }
    surfSoft = [Bool](repeating: false, count: snx * snz)
    do {
      for (a, b, c, isGround, soft) in tris {
        let n = cross(b - a, c - a), ln = length(n)
        guard ln > 1e-9, abs(n.y) / ln > 0.5 else { continue }
        let det = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z); if abs(det) < 1e-9 { continue }
        let i0 = max(0, Int(floor((min(a.x, b.x, c.x) - sx0) / sd))), i1 = min(snx - 1, Int(floor((max(a.x, b.x, c.x) - sx0) / sd)))
        let j0 = max(0, Int(floor((min(a.z, b.z, c.z) - sz0) / sd))), j1 = min(snz - 1, Int(floor((max(a.z, b.z, c.z) - sz0) / sd)))
        if i0 > i1 || j0 > j1 { continue }
        for j in j0...j1 { for i in i0...i1 {
          let px = sx0 + (Float(i) + 0.5) * sd, pz = sz0 + (Float(j) + 0.5) * sd
          let w0 = ((b.z - c.z) * (px - c.x) + (c.x - b.x) * (pz - c.z)) / det, w1 = ((c.z - a.z) * (px - c.x) + (a.x - c.x) * (pz - c.z)) / det, w2 = 1 - w0 - w1
          if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 { continue }
          let y = w0 * a.y + w1 * b.y + w2 * c.y, q = j * snx + i
          if isGround && (surf[q].isNaN || y > surf[q]) { surf[q] = y }
          if surfLo[q].isNaN || y < surfLo[q] { surfLo[q] = y }
          if isGround && (surf[q].isNaN || y >= surf[q] - 1e-4) { surfSoft[q] = soft }
        } }
      }
    }
  }
  static func surfaceLo(_ x: Float, _ z: Float) -> Float? {
    guard !surfLo.isEmpty else { return nil }
    let i = Int(floor((x - sx0) / sd)), j = Int(floor((z - sz0) / sd))
    guard i >= 0 && j >= 0 && i < snx && j < snz else { return nil }
    let v = surfLo[j * snx + i]; return v.isNaN ? nil : v
  }
  static func surface(_ x: Float, _ z: Float) -> Float? {
    guard !surf.isEmpty else { return nil }
    let i = Int(floor((x - sx0) / sd)), j = Int(floor((z - sz0) / sd))
    guard i >= 0 && j >= 0 && i < snx && j < snz else { return nil }
    let v = surf[j * snx + i]; return v.isNaN ? nil : v
  }
  // 옛 땅 내리기: 꼭짓점 1 m 안 둘레 층 윗면의 가장 낮은 값 - 5 cm
  static func pullTerrain(_ G: inout GroundInfo) -> Int {
    guard !surfLo.isEmpty else { return 0 }
    var n = 0
    for j in 0..<G.nz { for i in 0..<G.nx {
      let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
      let ci = Int(floor((x - sx0) / sd)), cj = Int(floor((z - sz0) / sd))
      if ci < -2 || cj < -2 || ci > snx + 1 || cj > snz + 1 { continue }
      var m = Float.infinity
      for dj in -2...1 { for di in -2...1 {
        let a = ci + di, b = cj + dj
        if a < 0 || b < 0 || a >= snx || b >= snz { continue }
        let v = surfLo[b * snx + a]; if !v.isNaN { m = min(m, v) }
      } }
      if m.isFinite, G.h[j * G.nx + i] > m - 0.05 { G.h[j * G.nx + i] = m - 0.05; n += 1 }
    } }
    return n
  }
  // 옛 땅 올리기 (11-22 연못 걷기 점검 pw06b / pw06c): 내리기만 있어 둘레 층 윗면 (도로망 차도 등) 이 옆 옛 땅보다 높은 곳은
  //  면 가장자리 아래가 0.5 m 넘는 단 (검은 옆면) 으로 보였음. 1 m 안에 윗면이 없고 3 m 안에 있는 꼭짓점은 가장 가까운 윗면 높이에서
  //  거리 0.5 m 넘는 만큼 1:2 로 내려가는 어깨까지 올림. 높이 차 2 m 넘으면 (옹벽 / 다리) 안 건드림
  // 11-24 (걷기 b310e_walk pe01c / pe04c): 둘레 층 유리 상자 (SFM.b5gbox, 23.6 ~ 38.95) 안 옛 땅이 위 광장 높이 (30~36) 로 솟아 유리 너머로 톱니 핀이 보였음
  //  -> 유리 상자 (id 에 gbox) 의 평면 볼록 껍질 안 꼭짓점은 상자 밑 높이 - 5 cm
  static func pullInsideGlassBoxes(_ G: inout GroundInfo) -> Int {
    var n = 0
    for g in groups where g.mat == "glass" && g.id.contains("gbox") {
      let pts = g.P.map { SIMD2($0.x, $0.z) }, y0 = (g.P.map { $0.y }.min() ?? 0) - 0.05
      // 볼록 껍질 (모노톤 체인)
      let sp = pts.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
      func cr(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
      var lo = [SIMD2<Float>](), up = [SIMD2<Float>]()
      for p in sp { while lo.count >= 2 && cr(lo[lo.count - 2], lo[lo.count - 1], p) <= 0 { lo.removeLast() }; lo.append(p) }
      for p in sp.reversed() { while up.count >= 2 && cr(up[up.count - 2], up[up.count - 1], p) <= 0 { up.removeLast() }; up.append(p) }
      let hull = Array(lo.dropLast() + up.dropLast()); guard hull.count >= 3 else { continue }
      let bx0 = hull.map { $0.x }.min()!, bx1 = hull.map { $0.x }.max()!, bz0 = hull.map { $0.y }.min()!, bz1 = hull.map { $0.y }.max()!
      for j in max(0, Int((bz0 - G.z0) / G.d) - 1)...min(G.nz - 1, Int((bz1 - G.z0) / G.d) + 1) { for i in max(0, Int((bx0 - G.x0) / G.d) - 1)...min(G.nx - 1, Int((bx1 - G.x0) / G.d) + 1) {
        let p = SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d)
        var inn = GroundZones.inside(p, hull)
        if !inn && G.h[j * G.nx + i] > y0 + 1 {   // 껍질 1 m 안 바깥 꼭짓점도 (상자 모서리 칸에 남은 봉우리 하나)
          for k in 0..<hull.count { let a = hull[k], b = hull[(k + 1) % hull.count], ab = b - a; let t = max(0, min(1, dot(p - a, ab) / dot(ab, ab))); if length(p - (a + ab * t)) < 1.05 { inn = true; break } }
        }
        if inn && G.h[j * G.nx + i] > y0 { G.h[j * G.nx + i] = y0; n += 1 }
      } }
    }
    return n
  }
  static func liftTerrain(_ G: inout GroundInfo) -> Int {
    guard !surfLo.isEmpty else { return 0 }
    var n = 0
    let R = 6
    for j in 0..<G.nz { for i in 0..<G.nx {
      let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
      let ci = Int(floor((x - sx0) / sd)), cj = Int(floor((z - sz0) / sd))
      if ci < -R || cj < -R || ci > snx + R || cj > snz + R { continue }
      var bestD = Float.infinity, bestY: Float = 0, near1 = false
      for dj in -R...R { for di in -R...R {
        let a = ci + di, b = cj + dj
        if a < 0 || b < 0 || a >= snx || b >= snz { continue }
        let v = surfLo[b * snx + a]; if v.isNaN { continue }
        let cx = sx0 + (Float(a) + 0.5) * sd, cz = sz0 + (Float(b) + 0.5) * sd, d = hypot(cx - x, cz - z)
        if d < 1.0 { near1 = true }
        if d < bestD { bestD = d; bestY = v }
      } }
      if near1 || !bestD.isFinite || bestD > 3.0 { continue }
      let h = G.h[j * G.nx + i], target = bestY - 0.05 - max(0, bestD - 0.5) * 0.5
      if target > h && bestY - h < 2.0 { G.h[j * G.nx + i] = target; n += 1 }
    } }
    return n
  }

  static func hexLinear(_ h: String?) -> SIMD3<Float> {
    guard let h = h, h.count >= 7, let v = UInt32(h.dropFirst(), radix: 16) else { return SIMD3(0.3, 0.3, 0.3) }
    func lin(_ c: UInt32) -> Float { let s = Float(c) / 255; return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
    return SIMD3(lin((v >> 16) & 255), lin((v >> 8) & 255), lin(v & 255))
  }
  static func material(_ name: String, tex: TextureLib) -> Material {
    var m = Material(); m.rough = 0.85; m.flags = MatFlag.double
    let c = hexLinear(colors[name]); m.baseColor = SIMD4(c, 1)
    let n = name
    if n == "glass" { m.baseColor = SIMD4(0.85, 0.9, 0.9, 1); m.rough = 0.02; m.transmission = 0.88; m.ior = 1.5; m.flags = MatFlag.glass | MatFlag.double; return m }   // 계단 / 에스컬레이터 유리 지붕, 난간 유리: 얇은 유리 (사진: 하늘 / 건물이 비침, 속이 보임)
    if n == "mirror_face" { m.baseColor = SIMD4(c * 0.4, 1); m.rough = 0.03; m.flags = MatFlagX.window; return m }
    if n.contains("metal") || n.contains("iron") || n.contains("steel") || n == "louver" || n == "vent_louver" { m.metal = 0.6; m.rough = 0.45; m.texBase = tex.index("metal"); return m }
    if n.contains("stair") || n == "tread" { m.texBase = tex.index("concrete_slab"); m.rough = 0.75; return m }
    if n == "stripe_nw" {
      // 북서 윗마당 줄무늬 판석 (spec/params GROUND / 둘레 세션 11-03 잼: 드론 B17_000884 정사, 띠 = s 축과 나란, 밝은 띠 t = 0.85 + 3.2k ~ +1.6, 어두운 = 밝은 x 0.49 (pano11742 그늘 속 비),
      //  색 = GROUND.stripe_block 밝은 (0.42, 0.405, 0.37)). 틀 = YARD 와 같은 P0 (-250.51, 275.61), N (0.46827, -0.88358). 셰이더 kind 6 (0.208 블록 + 띠)
      let P0 = SIMD2<Float>(-250.51, 275.61), Nn = SIMD2<Float>(0.46827, -0.88358), o = P0 + Nn * 0.85
      m.kind = 6; m.baseColor = SIMD4(0.42, 0.405, 0.37, 1); m.metal = 0.49; m.rough = 0.8; m.texBase = 0
      m.emissive = SIMD4(o.x, o.y, atan2(-Nn.x, Nn.y), 0); m.ior = 3.2; m.transmission = 1.6
      return m
    }
    if n == "stripe_floor" || n == "stripe_walk" {
      // 310 둘레 줄무늬 포장 (사이트 ground_mats.js 11-03 / 11-15 잰 값: 2 m 띠 4 개 주기 8 = 어두움 0.52 / 밝음 / 중간 0.74 / 밝음, 로드뷰 1212378302 + pano11765 띠 밝기 비).
      //  kind 6 은 두 색이라 주기 4 (밝음 2 / 어두움 2, 어두운 = 어두움과 중간의 평균 0.63) 로 어림. floor: 띠가 x 축과 나란 (u = z - 333.75, 밝은 띠 시작 u = 2), walk: u = 0.885 x + 0.466 z (위상 안 잼)
      m.kind = 6; m.baseColor = SIMD4(0.42, 0.405, 0.37, 1); m.metal = 0.63; m.rough = 0.85; m.texBase = 0; m.ior = 4.0; m.transmission = 2.0
      if n == "stripe_floor" { m.emissive = SIMD4(0, 335.75, 0, 0) } else { m.emissive = SIMD4(0, 0, atan2(-0.885, 0.466), 0) }
      return m
    }
    if n.contains("paving") || n.contains("stripe") || n.contains("brick") || n.contains("pave") || n == "court" || n.contains("tactile") { m.texBase = tex.index("pavers"); return m }
    if n == "rock" { m.texBase = tex.index("rockphoto"); m.rough = 0.8; return m }   // 11-25: 자연석 옹벽 돌 = 사진에서 자른 조경석 결 (pano11757 az225)
    if n.contains("granite") || n.contains("stone") || n.contains("wall") || n == "kerb" || n.contains("wedge") || n == "planter" { m.texBase = tex.index("granite"); return m }
    if n == "turf" || n == "garden" || n == "topiary" { m.texBase = tex.index("grass"); m.rough = 0.95; return m }
    if n.contains("soil") || n.contains("bed") || n.contains("forest") { m.texBase = tex.index("soil"); m.rough = 0.95; return m }
    if n == "asphalt" { m.texBase = tex.index("asphalt"); m.rough = 0.9; return m }
    if n.contains("conc") || n == "mass_conc" || n == "gutter_conc" { m.texBase = tex.index("concrete"); return m }
    if n.hasPrefix("mark_") { m.rough = 0.6; return m }
    return m
  }

  static func add(_ B: MeshBuilder, tex: TextureLib) -> Int {
    guard !groups.isEmpty else { return 0 }
    var byMat = [String: Int](), mats = [Material](), I = [[UInt32]]()
    var P = [SIMD3<Float>](), N = [SIMD3<Float>]()
    // 유리는 따로 (유리 물체는 TLAS 마스크 2 로 그림자 / 투과를 따로 다룸)
    var GP = [SIMD3<Float>](), GN = [SIMD3<Float>](), GI = [UInt32]()
    for g in groups where g.mat == "glass" {
      var k = 0
      while k + 2 < g.P.count { let a = g.P[k], b = g.P[k + 1], c = g.P[k + 2]; k += 3; var n = cross(b - a, c - a); let l = length(n); if l < 1e-10 { continue }; n /= l; let s0 = UInt32(GP.count); GP += [a, b, c]; GN += [n, n, n]; GI += [s0, s0 + 1, s0 + 2] }
    }
    // 유리 지붕 (NW / NE 계단 / 에스컬레이터 *.can*) 철골: 유리 판 (삼각형 둘 = 네모 하나) 마다 긴 변 보 둘 + 2 m 마다 가로 서까래 + 310 에서 먼 쪽 긴 변 4.5 m 마다 기둥 (땅까지).
    //  사진 pano16366 az90 / 180: 짙은 회색 강철 문틀 (H 형강 약 0.25 m) + 유리, 앞 기둥 줄. 크기 / 간격은 어림
    var SP = [SIMD3<Float>](), SN = [SIMD3<Float>](), SI = [UInt32]()
    var LP = [SIMD3<Float>](), LN = [SIMD3<Float>](), LI = [UInt32]()   // 밝은 회색 철골 (NE 에스컬레이터 지붕, pano11765 az30 사진)
    var light = false, thin: Float = 1
    func beam(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ w0: Float, _ h0: Float) {
      if light { swap(&SP, &LP); swap(&SN, &LN); swap(&SI, &LI) }
      beam0(a, b, w0 * thin, h0 * thin)
      if light { swap(&SP, &LP); swap(&SN, &LN); swap(&SI, &LI) }
    }
    func beam0(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ w: Float, _ h: Float) {
      let d = b - a, L = length(d); guard L > 0.05 else { return }
      let t = d / L; var side = cross(t, SIMD3<Float>(0, 1, 0)); if length(side) < 1e-3 { side = SIMD3(1, 0, 0) }; side = normalize(side) * (w / 2)
      let up = normalize(cross(side, t)) * (h / 2)
      let c: [SIMD3<Float>] = [a - side - up, a + side - up, a + side + up, a - side + up, b - side - up, b + side - up, b + side + up, b - side + up]
      for f in [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] {
        let n = normalize(cross(c[f[1]] - c[f[0]], c[f[2]] - c[f[0]])); let s0 = UInt32(SP.count)
        SP += [c[f[0]], c[f[1]], c[f[2]], c[f[3]]]; SN += [n, n, n, n]; SI += [s0, s0 + 1, s0 + 2, s0, s0 + 2, s0 + 3]
      }
    }
    let ref310 = SIMD2<Float>(-190, 330)
    for g in groups where g.mat == "glass" && g.id.contains(".can") {
      light = g.id.hasPrefix("NE"); thin = light ? 0.65 : 1
      var k = 0
      while k + 5 < g.P.count {
        var u = [SIMD3<Float>]()
        for v in g.P[k..<(k + 6)] where !u.contains(where: { length($0 - v) < 0.01 }) { u.append(v) }
        k += 6
        guard u.count == 4 else { continue }
        // 네모 모서리 순서: 0 에서 가장 먼 점이 대각
        let far = (1..<4).max(by: { length(u[$0] - u[0]) < length(u[$1] - u[0]) })!
        let o = [1, 2, 3].filter { $0 != far }
        let q = [u[0], u[o[0]], u[far], u[o[1]]]
        // 긴 변 쌍
        let (e0a, e0b, e1a, e1b) = length(q[1] - q[0]) >= length(q[3] - q[0]) ? (q[0], q[1], q[3], q[2]) : (q[0], q[3], q[1], q[2])
        let dn = SIMD3<Float>(0, -0.18, 0)
        beam(e0a + dn, e0b + dn, 0.18, 0.28); beam(e1a + dn, e1b + dn, 0.18, 0.28)
        let L = length(e0b - e0a), nR = max(1, Int(L / 2.0))
        for r in 0...nR { let t = Float(r) / Float(nR); beam(e0a + (e0b - e0a) * t + dn, e1a + (e1b - e1a) * t + dn, 0.12, 0.2) }
        // 기둥: 310 에서 먼 쪽 긴 변
        let m0 = (e0a + e0b) / 2, m1 = (e1a + e1b) / 2
        let (pa, pb) = length(SIMD2(m0.x, m0.z) - ref310) > length(SIMD2(m1.x, m1.z) - ref310) ? (e0a, e0b) : (e1a, e1b)
        let nP = max(1, Int(L / 4.5))
        for r in 0...nP {
          let t = Float(r) / Float(nP), top = pa + (pb - pa) * t + dn
          var gy = top.y - 4
          if let s = surfaceLo(top.x, top.z), s < top.y - 0.5 { gy = s } else if let G = Campus.ground { gy = min(gy, Campus.height(G, top.x, top.z)) }
          if top.y - gy > 0.6 { beam(SIMD3(top.x, gy, top.z), top, 0.2, 0.2) }
        }
      }
    }
    if !SI.isEmpty {
      var st = Material(); st.baseColor = SIMD4(0.06, 0.065, 0.07, 1); st.metal = 0.6; st.rough = 0.45; st.texBase = tex.index("metal")
      let sg = B.addGeo(positions: SP, normals: SN, indices: SI, groups: [(0, SI.count, 0)]); B.objs.append(ObjRec(geo: sg, xforms: [matrix_identity_float4x4], tints: [], mats: [st], name: "310 surround canopy steel"))
    }
    if !LI.isEmpty {
      var st = Material(); st.baseColor = SIMD4(0.32, 0.33, 0.34, 1); st.metal = 0.5; st.rough = 0.4; st.texBase = tex.index("metal")   // pano11765 az30: 밝은 은회색 (어림)
      let sg = B.addGeo(positions: LP, normals: LN, indices: LI, groups: [(0, LI.count, 0)]); B.objs.append(ObjRec(geo: sg, xforms: [matrix_identity_float4x4], tints: [], mats: [st], name: "310 surround canopy steel light"))
    }
    if !GI.isEmpty { let gg = B.addGeo(positions: GP, normals: GN, indices: GI, groups: [(0, GI.count, 0)]); B.objs.append(ObjRec(geo: gg, xforms: [matrix_identity_float4x4], tints: [], mats: [material("glass", tex: tex)], name: "310 surround glass")) }
    // 루버 벽 (data/surround_skip.json "louver_slats": ids 앞머리, sp 살 간격, depth 살 깊이, top / bot 위 / 아래 민 띠 높이).
    //  사진 pano11765 az331 / 드론 B21_001161: W1 상자 옆면 = 밝은 회색 가로 살 + 살 사이 짙은 틈, 위 / 아래 민 띠. 둘레 층은 민 금속 판이라 큰 회색 벽으로 보였음 (짝 r48 a331)
    var LS: [String: Any] = [:]
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let l = SJ["louver_slats"] as? [String: Any] { LS = l }
    let lsIds = LS["ids"] as? [String] ?? []
    let lsSp = Float(LS["sp"] as? Double ?? 0.15), lsDep = Float(LS["depth"] as? Double ?? 0.1), lsTop = Float(LS["top"] as? Double ?? 0.4), lsBot = Float(LS["bot"] as? Double ?? 0.3)
    var nSlat = 0
    for g in groups where g.mat != "glass" {
      let slatted = g.mat == "louver" && lsIds.contains(where: { g.id.hasPrefix($0) })
      // 11-22 (310 옥상 주차장 판 a): 충전기 묶음 이름은 "작은 검정 / 큰 흰 / 회색 함" 인데 재질은 charger 하나 (#817a82) 라 모두 보랏빛 분홍 기둥으로 보였음 -> 이름대로 색
      var mk = g.mat
      if g.mat == "charger" { if g.id.contains("검정") { mk = "charger_black"; colors[mk] = "#26282a" } else if g.id.contains("흰") { mk = "charger_white"; colors[mk] = "#c8cac8" } else if g.id.contains("회색") { mk = "charger_gray" } }
      if byMat[mk] == nil { byMat[mk] = mats.count; mats.append(material(mk, tex: tex)); I.append([]) }
      let gi = byMat[mk]!
      var bi = gi, si = gi
      if slatted {
        if byMat["louver_back"] == nil { byMat["louver_back"] = mats.count; var m = Material(); m.baseColor = SIMD4(0.025, 0.026, 0.027, 1); m.rough = 0.9; m.flags = MatFlag.double; mats.append(m); I.append([]) }
        if byMat["louver_slat"] == nil { byMat["louver_slat"] = mats.count; var m = material("louver", tex: tex); m.baseColor = SIMD4(0.36, 0.365, 0.37, 1); m.metal = 0.4; m.rough = 0.5; mats.append(m); I.append([]) }
        bi = byMat["louver_back"]!; si = byMat["louver_slat"]!
      }
      let gc = g.P.reduce(SIMD3<Float>(0, 0, 0), +) / Float(max(1, g.P.count))
      let gy0 = g.P.map { $0.y }.min() ?? 0, gy1 = g.P.map { $0.y }.max() ?? 0
      var k = 0
      while k + 2 < g.P.count {
        let a = g.P[k], b = g.P[k + 1], c = g.P[k + 2]; k += 3
        var n = cross(b - a, c - a); let l = length(n); if l < 1e-10 { continue }; n /= l
        if !slatted || abs(n.y) > 0.2 { let s = UInt32(P.count); P += [a, b, c]; N += [n, n, n]; I[gi] += [s, s + 1, s + 2]; continue }
        // 바깥 = 상자 가운데에서 먼 쪽
        var o = SIMD3<Float>(n.x, 0, n.z); o = normalize(o); if dot(o, (a + b + c) / 3 - gc) < 0 { o = -o }
        do { let s = UInt32(P.count); P += [a, b, c]; N += [o, o, o]; I[bi] += [s, s + 1, s + 2] }   // 짙은 바탕
        func seg(_ y: Float) -> (SIMD3<Float>, SIMD3<Float>)? {   // 삼각형과 y 면 교선
          var pts = [SIMD3<Float>]()
          for (p, q) in [(a, b), (b, c), (c, a)] where (p.y - y) * (q.y - y) <= 0 && abs(p.y - q.y) > 1e-6 { let t = (y - p.y) / (q.y - p.y); pts.append(p + (q - p) * t) }
          guard pts.count >= 2 else { return nil }
          var best = (pts[0], pts[1]); for i in 0..<pts.count { for j in (i + 1)..<pts.count where length(pts[i] - pts[j]) > length(best.0 - best.1) { best = (pts[i], pts[j]) } }
          return length(best.0 - best.1) > 0.01 ? best : nil
        }
        func quad(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>, _ g: Int) {
          var nn = normalize(cross(p1 - p0, p2 - p0)); if dot(nn, o) < 0 { nn = -nn }
          let s = UInt32(P.count); P += [p0, p1, p2, p3]; N += [nn, nn, nn, nn]; I[g] += [s, s + 1, s + 2, s, s + 2, s + 3]
        }
        // 위 / 아래 민 띠 (살 앞면과 같은 깊이)
        for (y0, y1) in [(gy0, gy0 + lsBot + (35.8 - min(gy0, 35.8))), (gy1 - lsTop, gy1)] {
          let ys = stride(from: y0, to: y1 + 1e-4, by: max(0.05, (y1 - y0) / 4)).map { min($0, y1) }
          for i in 0..<(ys.count - 1) { if let s0 = seg(ys[i] + 1e-4), let s1 = seg(ys[i + 1] - 1e-4) { quad(s0.0 + o * lsDep, s0.1 + o * lsDep, s1.1 + o * lsDep, s1.0 + o * lsDep, gi) } }
        }
        var y = gy0 + lsBot + (35.8 - min(gy0, 35.8)) + lsSp * 0.5
        while y < gy1 - lsTop {
          if let (p, q) = seg(y) { quad(p + o * 0.01, q + o * 0.01, q + o * lsDep - SIMD3(0, lsDep * 0.8, 0), p + o * lsDep - SIMD3(0, lsDep * 0.8, 0), si); nSlat += 1 }
          y += lsSp
        }
      }
    }
    if nSlat > 0 { log("루버 살 \(nSlat)") }
    // B3 마당 띠 포장 (spec/params YARD, 310 둘레 세션 잰 값: 띠 폭 1.04 밝음 / 어두움 엇갈림, 줄 5 (0.208), 밝기 비 0.655, 밝은 띠 시작 t 16.25, 구역 s t 상자, 틀 = 기단 북쪽 면 원점 P0 (-250.51, 275.61), s 축 E (0.8836, 0.4683), t 축 N (0.4683, -0.8836)).
    //  바닥 대부분이 정밀 310 판이라, 구역 안 35.8 높이 칸 (0.5 m) 에 띠 판을 1 cm 위로 얹음. 구덩이 (가장 낮은 윗면 < 35.7), 솟은 곳 (> 35.95), 캠퍼스 타일 칸은 뺌
    do {
      let P0 = SIMD2<Float>(-250.51, 275.61), E = SIMD2<Float>(0.88358321, 0.46827418), Nn = SIMD2<Float>(0.46827418, -0.88358321)
      let zones: [SIMD4<Float>] = [SIMD4(18, 77, -1, 24.5), SIMD4(77, 106, 16.2, 24.2)]
      var ym = Material(); ym.kind = 6; ym.baseColor = SIMD4(0.36, 0.355, 0.33, 1); ym.metal = 0.655; ym.rough = 0.8; ym.texBase = 0   // 질감 없음: pavers 는 큰 무늬가 띠를 덮고, concrete_slab 은 판 이음이 긴 직선으로 보였음 (r28). 돌 낱개 / 줄눈은 셰이더 kind 6
      let o = P0 + Nn * 16.25; ym.emissive = SIMD4(o.x, o.y, atan2(-Nn.x, Nn.y), 0)   // v = -dx sin th + dz cos th = t - t0
      ym.ior = 2.08; ym.transmission = 1.04; ym.flags = MatFlag.double
      let yi = mats.count; mats.append(ym); I.append([])
      let cs: Float = 0.5, yy: Float = 35.84
      for zb in zones {
        var sv = zb.x; while sv < zb.y { var tv = zb.z; while tv < zb.w {
          let c = P0 + E * (sv + cs / 2) + Nn * (tv + cs / 2)
          defer { tv += cs }
          if CampusGround.loaded && CampusGround.covered(c.x, c.y) { continue }
          if let lo = surfaceLo(c.x, c.y), lo < 35.7 || lo > 35.95 { continue }
          if let hi = surface(c.x, c.y), hi > 35.95 { continue }
          let a0: SIMD2<Float> = P0 + E * sv, a1: SIMD2<Float> = P0 + E * (sv + cs), t0v: SIMD2<Float> = Nn * tv, t1v: SIMD2<Float> = Nn * (tv + cs)
          let q: [SIMD2<Float>] = [a0 + t0v, a1 + t0v, a1 + t1v, a0 + t1v]
          let s0 = UInt32(P.count)
          for p in q { P.append(SIMD3(p.x, yy, p.y)); N.append(SIMD3(0, 1, 0)) }
          I[yi] += [s0, s0 + 2, s0 + 1, s0, s0 + 3, s0 + 2]
        }; sv += cs }
      }
      log("B3 마당 띠 판 칸 \(I[yi].count / 6)")
    }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)]()
    for k in 0..<I.count where !I[k].isEmpty { gr.append((flat.count, I[k].count, k)); flat += I[k] }
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: gr)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "310 surround"))
    return flat.count / 3
  }
}
