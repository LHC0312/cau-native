// 캠퍼스 원본 자료를 엔진이 직접 읽어 세계를 만듦 (웹 사이트 / 브라우저를 거치지 않음). 좌표 = 맵 틀 (x 동, y 위, z 남, m).
//  땅: 3D-Dev-wt/lite/assets/lite/height_demraw.bin (uint16 cm + base_cm, 1 m 격자, lite.json height)
//  바닥 분류: lite seg.png (0.25 m, SAM3 고화질 지도: 차도 / 보도 / 건널목 / 주차 / 잔디 / 나무 / 건물)
//  건물: lite layers/<key>.json solids (각기둥: 윤곽 + 구멍, y0, 지붕 flat / plane), 벽 색 site campus_bldg/outlines.json color, 잰 창 windows.json
import Foundation
import simd
import Metal
import ImageIO
import CoreGraphics

// 12-02: 자료 뿌리 = 실행 파일 자리에서 찾음 (<뿌리>/native/bin/cau). 내려받은 묶음도 그대로 돎. CAU_CG_ROOT 로 덮어쓸 수 있음
let CG_ROOT: String = {
  if let e = ProcessInfo.processInfo.environment["CAU_CG_ROOT"] { return e }
  if let rp = Bundle.main.resourcePath, FileManager.default.fileExists(atPath: rp + "/CG/native/app/shaders") { return rp + "/CG" }   // 12-03: CAU.app (Contents/Resources/CG)
  let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
  let r = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  if FileManager.default.fileExists(atPath: r.path + "/native/app/shaders") { return r.path }
  return "/Users/haechan/Downloads/CG"
}()
let LITE = CG_ROOT + "/3D-Dev-wt/lite/assets/lite"

struct GroundInfo { var x0: Float, z0: Float, d: Float, nx: Int, nz: Int; var h: [Float] }

enum Campus {
  static var ground: GroundInfo?
  static var classCPU: [UInt8] = []
  static var classW = 0, classH = 0
  static func classAt(_ x: Float, _ z: Float) -> UInt8 { let i = Int((x + 560) / 0.25), j = Int((z + 230) / 0.25); return (i >= 0 && j >= 0 && i < classW && j < classH) ? classCPU[j * classW + i] : 0 }
  // 땅 높이 (쌍선형)
  static var bakedSurface: GroundInfo?   // 12-06 P1: 구운 팩의 걷는 면 높이 (타일 / 둘레 층 / 땅을 합쳐 0.5 m 격자로 구움). 있으면 이것만 봄
  static func height(_ G: GroundInfo, _ x: Float, _ z: Float) -> Float {
    if let F = bakedSurface { return gridHeight(F, x, z) }
    if let s = CampusGround.surface(x, z) { return s }   // 캠퍼스 타일 윗면이 있으면 그 높이
    if let s = Surround.surface(x, z) { return s }   // 310 둘레 층 윗면
    let fx = max(0, min(Float(G.nx - 1) - 0.001, (x - G.x0) / G.d)), fz = max(0, min(Float(G.nz - 1) - 0.001, (z - G.z0) / G.d))
    let i = Int(fx), j = Int(fz), tx = fx - Float(i), tz = fz - Float(j)
    let a = G.h[j * G.nx + i], b = G.h[j * G.nx + i + 1], c = G.h[(j + 1) * G.nx + i], d = G.h[(j + 1) * G.nx + i + 1]
    return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz
  }

  static func gridHeight(_ G: GroundInfo, _ x: Float, _ z: Float) -> Float {
    let fx = max(0, min(Float(G.nx - 1) - 0.001, (x - G.x0) / G.d)), fz = max(0, min(Float(G.nz - 1) - 0.001, (z - G.z0) / G.d))
    let i = Int(fx), j = Int(fz), tx = fx - Float(i), tz = fz - Float(j)
    let a = G.h[j * G.nx + i], b = G.h[j * G.nx + i + 1], c = G.h[(j + 1) * G.nx + i], d = G.h[(j + 1) * G.nx + i + 1]
    return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz
  }
  /// 걷는 면 높이를 격자로 구움 (팩용). 지금 height() 가 보는 것 (캠퍼스 타일 윗면, 310 둘레 층, 땅) 을 그대로 잼
  static func bakeSurface(_ G: GroundInfo, step d: Float = 0.5) -> GroundInfo {
    let w = Float(G.nx - 1) * G.d, hgt = Float(G.nz - 1) * G.d, nx = Int(w / d) + 1, nz = Int(hgt / d) + 1
    var h = [Float](repeating: 0, count: nx * nz)
    h.withUnsafeMutableBufferPointer { hp in
      DispatchQueue.concurrentPerform(iterations: 8) { t in var j = t; while j < nz { for i in 0..<nx { hp[j * nx + i] = height(G, G.x0 + Float(i) * d, G.z0 + Float(j) * d) }; j += 8 } }
    }
    return GroundInfo(x0: G.x0, z0: G.z0, d: d, nx: nx, nz: nz, h: h)
  }
  static func loadGround() throws -> GroundInfo {
    let L = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: LITE + "/lite.json"))) as! [String: Any]
    let H = L["height"] as! [String: Any]
    let nx = H["nx"] as! Int, nz = H["nz"] as! Int, base = Float(H["base_cm"] as! Int)
    let raw = try Data(contentsOf: URL(fileURLWithPath: LITE + "/height_demraw.bin"))
    var h = [Float](repeating: 0, count: nx * nz)
    raw.withUnsafeBytes { p in let u = p.bindMemory(to: UInt16.self); for i in 0..<(nx * nz) { h[i] = (Float(UInt16(littleEndian: u[i])) + base) / 100 } }
    return GroundInfo(x0: Float(H["x0"] as! Double), z0: Float(H["z0"] as! Double), d: Float(H["d"] as! Double), nx: nx, nz: nz, h: h)
  }

  // 땅 메시: 1 m 격자 (전 범위 840 x 910 m)
  static func addTerrain(_ B: MeshBuilder, _ G: GroundInfo, mat: Material) {
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32]()
    P.reserveCapacity(G.nx * G.nz); N.reserveCapacity(G.nx * G.nz)
    for j in 0..<G.nz { for i in 0..<G.nx {
      let x = G.x0 + Float(i) * G.d, z = G.z0 + Float(j) * G.d
      P.append(SIMD3(x, G.h[j * G.nx + i], z))
      let hl = G.h[j * G.nx + max(0, i - 1)], hr = G.h[j * G.nx + min(G.nx - 1, i + 1)], hu = G.h[max(0, j - 1) * G.nx + i], hd = G.h[min(G.nz - 1, j + 1) * G.nx + i]
      N.append(normalize(SIMD3(hl - hr, 2 * G.d, hu - hd)))
    } }
    // 캠퍼스 타일 윗면이 칸 전체 (3 x 3 표본, 가장자리 0.1 m 안쪽까지) 를 덮는 1 m 칸은 옛 땅 사각형을 아예 뺌 (11-19 Z04: 타일 경사로 / 벽 둘레에서
    //  옛 땅이 타일 위로 뚫고 나와 회색 둔덕으로 보였음. 높이 내리기는 이웃 칸과 이어져 다 못 막음). 덮인 칸은 어차피 안 보여야 하니 광선 비용도 줄어듦
    let cut = arg("terrcut") != "0" && CampusGround.loaded
    var nCut = 0, nWall = 0
    // 11-24 (걷기 b310e_walk pe01d, 사용자 "경계 확실하고"): 키 큰 타일 옹벽 (높이 1 m 넘는 wall 묶음) 이 지나는 1 m 칸에서, 옛 땅 사각형이 벽 위 / 아래 높이를 한 사각형으로 이어
    //  벽 앞에 톱니 핀이 섰음 -> 그런 칸 (꼭짓점 높이 차 0.8 m 넘음) 은 빼고 벽 면이 경계가 되게
    var wallCells = Set<Int>()
    if cut {
      for g in CampusGround.groups where g.cls == "wall" {
        var k = 0
        while k + 2 < g.I.count {
          let a = g.P[Int(g.I[k])], b = g.P[Int(g.I[k + 1])], c = g.P[Int(g.I[k + 2])]; k += 3
          if max(a.y, b.y, c.y) - min(a.y, b.y, c.y) < 1.0 { continue }
          for (p, q) in [(a, b), (b, c), (c, a)] {
            let L = length(SIMD2(q.x - p.x, q.z - p.z)), n = max(1, Int(L / 0.25))
            for t in 0...n { let u = Float(t) / Float(n), x = p.x + (q.x - p.x) * u, z = p.z + (q.z - p.z) * u
              let i = Int(floor((x - G.x0) / G.d)), j = Int(floor((z - G.z0) / G.d)); if i >= 0 && j >= 0 && i < G.nx - 1 && j < G.nz - 1 { wallCells.insert(j * G.nx + i) } }
          }
        }
      }
    }
    // 12-02 (z05_walk pm10d / pm13c, B18): 반쯤 덮인 칸 (건물 / 벽 가장자리) 에서 옛 땅 꼭짓점이 둘레 타일 윗면보다 솟아 포장 위에 흰 세모 피라미드가 섰음.
    //  꼭짓점 둘레 2 x 2 칸 표본 (5 x 5) 중 40 % 넘게 타일이 덮고, 꼭짓점이 그 타일 가장 낮은 윗면보다 0.1 m 넘게 높으면 타일 밑 (- 0.03) 으로 내림. 올리지는 않음
    var nLow = 0
    if cut {
      for j in 1..<(G.nz - 1) { for i in 1..<(G.nx - 1) {
        let vx = G.x0 + Float(i) * G.d, vz = G.z0 + Float(j) * G.d, k = j * G.nx + i
        var cov = 0, lo = Float.infinity
        for u: Float in [-0.9, -0.45, 0, 0.45, 0.9] { for v: Float in [-0.9, -0.45, 0, 0.45, 0.9] { if let y = CampusGround.surface(vx + u * G.d, vz + v * G.d) { cov += 1; lo = min(lo, y) } } }
        if cov >= 10 && G.h[k] > lo + 0.1 { P[k].y = lo - 0.03; nLow += 1 }
      } }
    }
    for j in 0..<(G.nz - 1) { for i in 0..<(G.nx - 1) {
      if cut {
        let x0 = G.x0 + Float(i) * G.d, z0 = G.z0 + Float(j) * G.d
        // 3 x 3 표본 중 타일 윗면이 덮은 수. 다 덮이면 뺌, 반 넘게 덮이고 옛 땅이 그 타일보다 위로 솟는 꼭짓점이 있으면 뺌 (가장자리 칸이 포장 위로 세모 조각으로 나왔음, 11-19 Z04)
        var cov = 0, lo = Float.infinity
        for u: Float in [0.1, 0.5, 0.9] { for v: Float in [0.1, 0.5, 0.9] { if let y = CampusGround.surface(x0 + u * G.d, z0 + v * G.d) { cov += 1; lo = min(lo, y) } } }
        let hmax = max(G.h[j * G.nx + i], G.h[j * G.nx + i + 1], G.h[(j + 1) * G.nx + i], G.h[(j + 1) * G.nx + i + 1])
        if cov == 9 { nCut += 1; continue }; _ = hmax; _ = lo
        if wallCells.contains(j * G.nx + i) {
          let hmin = min(G.h[j * G.nx + i], G.h[j * G.nx + i + 1], G.h[(j + 1) * G.nx + i], G.h[(j + 1) * G.nx + i + 1])
          if hmax - hmin > 0.8 { nWall += 1; continue }
        }   // (반 넘게 덮인 칸 빼기는 11-19 시험에서 구멍이 나 끔)
      }
      let a = UInt32(j * G.nx + i), b = a + 1, c = a + UInt32(G.nx), d = c + 1
      I += [a, c, b, b, c, d]
    } }
    if cut { log("타일이 덮어 뺀 옛 땅 칸 \(nCut), 옹벽이 지나는 높이 차 칸 \(nWall), 타일 밑으로 내린 꼭짓점 \(nLow)") }
    let g = B.addGeo(positions: P, normals: N, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [mat], name: "terrain"))
  }

  // 바닥 분류 지도 → r8Uint 질감 (0 none, 1 차도, 2 보도, 3 건널목, 4 주차, 5 잔디, 6 나무, 7 건물)
  static func classTexture(device: MTLDevice) -> MTLTexture? {
    let url = URL(fileURLWithPath: LITE + "/seg.png")
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let W = img.width, Hh = img.height
    var px = [UInt8](repeating: 0, count: W * Hh * 4)
    let ctx = CGContext(data: &px, width: W, height: Hh, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: Hh))
    let pal: [(UInt8, UInt8, UInt8)] = [(128, 128, 128), (70, 70, 78), (200, 200, 190), (245, 245, 245), (120, 140, 170), (125, 185, 70), (40, 105, 45), (190, 120, 90)]
    var cls = [UInt8](repeating: 0, count: W * Hh)
    for i in 0..<(W * Hh) {
      let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2]
      var best = 0, bd = Int.max
      for (k, p) in pal.enumerated() { let d = abs(Int(r) - Int(p.0)) + abs(Int(g) - Int(p.1)) + abs(Int(b) - Int(p.2)); if d < bd { bd = d; best = k } }
      cls[i] = UInt8(best)
    }
    /* 자리별 분류 고침 (data/class_fix.json: 다각형 poly 안 칸 중 from 분류를 to 로, 근거는 항목 src). 11-19 Z08: 후문 둥근 정원 둘레 돌 / 길이 '보도' 로 칠해져 회색 포장 둔덕으로 보였음 */
    if let fd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/class_fix.json")), let FJ = try? JSONSerialization.jsonObject(with: fd) as? [String: Any], let FI = FJ["items"] as? [[String: Any]] {
      for it in FI {
        guard let pp = it["poly"] as? [[Double]], let fr = it["from"] as? [Int], let to = it["to"] as? Int else { continue }
        let pg = pp.map { SIMD2(Float($0[0]), Float($0[1])) }, fs = Set(fr.map { UInt8($0) })
        let i0 = max(0, Int(((pg.map { $0.x }.min() ?? 0) + 560) / 0.25)), i1 = min(W - 1, Int(((pg.map { $0.x }.max() ?? 0) + 560) / 0.25))
        let j0 = max(0, Int(((pg.map { $0.y }.min() ?? 0) + 230) / 0.25)), j1 = min(Hh - 1, Int(((pg.map { $0.y }.max() ?? 0) + 230) / 0.25))
        if i0 > i1 || j0 > j1 { continue }
        for j in j0...j1 { for i in i0...i1 where fs.contains(cls[j * W + i]) {
          if GroundZones.inside(SIMD2(Float(i) * 0.25 - 560 + 0.125, Float(j) * 0.25 - 230 + 0.125), pg) { cls[j * W + i] = UInt8(to) }
        } }
      }
    }
    // 11-24 (사용자 "경계 확실하고 주변요소와 이어지게"): 차도 면을 원본에서 다시 지었으니 (road_surface) 바닥 분류의 '차도 (1)' 는 그 면과 맞춤.
    //  seg 차도 칸이 실제 차도 면보다 넓어, 차도 끝 둑 / 화단 옛 땅이 아스팔트 색 회색 세모로 보였음 -> 차도 면 (둘레 층 윗면) 0.5 m 밖 차도 칸은 잔디 (5)
    if Surround.roadRebuilt {
      var nfix = 0
      for j in 0..<Hh { for i in 0..<W where cls[j * W + i] == 1 {
        let x = Float(i) * 0.25 - 560 + 0.125, z = Float(j) * 0.25 - 230 + 0.125
        // 둘레 층 차도 면 3 m 안 (그 가장자리) 이면서, 0.5 m 안에 둘레 층 면 / 캠퍼스 타일 / 도로망 차도가 없는 칸만
        var edge = false, near = false
        if Surround.surfaceLo(x, z) != nil { continue }   // 차도 면 위 칸은 그대로
        for (dx, dz) in [(Float(0), Float(0)), (0.5, 0), (-0.5, 0), (0, 0.5), (0, -0.5)] where Roads.onRoad(x + dx, z + dz) || (CampusGround.loaded && CampusGround.covered(x + dx, z + dz)) { near = true; break }
        if near { continue }
        for (dx, dz) in [(Float(3), Float(0)), (-3, 0), (0, 3), (0, -3), (2, 2), (-2, 2), (2, -2), (-2, -2)] where Surround.surfaceLo(x + dx, z + dz) != nil { edge = true; break }
        if edge { cls[j * W + i] = 5; nfix += 1 }
      } }
      log("차도 면 밖 차도 분류 칸 -> 잔디 \(nfix)")
    }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: W, height: Hh, mipmapped: false); d.usage = .shaderRead
    let t = device.makeTexture(descriptor: d)!
    t.replace(region: MTLRegionMake2D(0, 0, W, Hh), mipmapLevel: 0, withBytes: cls, bytesPerRow: W)
    classCPU = cls; classW = W; classH = Hh
    return t
  }

  // --- 다각형 삼각화 (귀 자르기, 구멍은 다리로 이음) ---
  static func area(_ p: [SIMD2<Float>]) -> Float { var a: Float = 0; for i in 0..<p.count { let q = p[(i + 1) % p.count]; a += p[i].x * q.y - q.x * p[i].y }; return a / 2 }
  static func triangulate(_ outer0: [SIMD2<Float>], holes: [[SIMD2<Float>]]) -> (pts: [SIMD2<Float>], tris: [UInt32]) {
    var outer = outer0; if area(outer) < 0 { outer.reverse() }   // 반시계
    var poly = outer
    // 구멍: 가장 오른쪽 꼭짓점에서 바깥 고리의 보이는 꼭짓점으로 다리 (간단판: 가장 가까운 꼭짓점)
    for h0 in holes.sorted(by: { ($0.map { $0.x }.max() ?? 0) > ($1.map { $0.x }.max() ?? 0) }) {
      var h = h0; if area(h) > 0 { h.reverse() }
      guard let hi = h.indices.max(by: { h[$0].x < h[$1].x }) else { continue }
      let hp = h[hi]
      var best = 0; var bd = Float.infinity
      for (k, q) in poly.enumerated() where q.x >= hp.x - 1e-3 || true { let d = length_squared(q - hp); if d < bd { bd = d; best = k } }
      var np = Array(poly[0...best])
      for k in 0...h.count { np.append(h[(hi + k) % h.count]) }
      np.append(poly[best]); np += poly[(best + 1)...]
      poly = np
    }
    var idx = Array(0..<poly.count), tris = [UInt32]()
    func cross2(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
    func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool { cross2(a, b, p) > 1e-7 && cross2(b, c, p) > 1e-7 && cross2(c, a, p) > 1e-7 }
    var guardN = 0
    while idx.count > 3 && guardN < 100000 {
      guardN += 1
      var cut = false
      for k in 0..<idx.count {
        let i0 = idx[(k + idx.count - 1) % idx.count], i1 = idx[k], i2 = idx[(k + 1) % idx.count]
        let a = poly[i0], b = poly[i1], c = poly[i2]
        if cross2(a, b, c) <= 1e-9 { continue }
        var ok = true
        for j in idx where j != i0 && j != i1 && j != i2 { if poly[j] != a && poly[j] != b && poly[j] != c && inside(poly[j], a, b, c) { ok = false; break } }
        if ok { tris += [UInt32(i0), UInt32(i1), UInt32(i2)]; idx.remove(at: k); cut = true; break }
      }
      if !cut { // 꼬인 다각형: 부채로 마무리
        for k in 1..<(idx.count - 1) { tris += [UInt32(idx[0]), UInt32(idx[k]), UInt32(idx[k + 1])] }
        idx = []; break
      }
    }
    if idx.count == 3 { tris += idx.map { UInt32($0) } }
    return (poly, tris)
  }

  // 지붕 높이 함수
  static func topY(_ top: [String: Any]?) -> (SIMD2<Float>) -> Float {
    guard let t = top else { return { _ in 0 } }
    let kind = t["kind"] as? String ?? "flat"
    let y = Float(t["y"] as? Double ?? 0)
    if kind == "plane", let p = t["p"] as? [Double], let g = t["g"] as? [Double] {
      let P = SIMD2(Float(p[0]), Float(p[1])), Gd = SIMD2(Float(g[0]), Float(g[1]))
      return { q in y + dot(Gd, q - P) }
    }
    if kind == "loft" { let ym = Float(t["y_max"] as? Double ?? t["y"] as? Double ?? 0); return { _ in max(y, ym) } }
    return { _ in y }
  }

  // 각기둥 하나 → 꼭짓점 / 색인 (벽 평평 음영, 지붕 / 바닥)
  struct Wall { var a: SIMD2<Float>; var b: SIMD2<Float>; var n: SIMD2<Float>; var y0: Float; var y1: Float }
  static var walls: [Wall] = []
  static var campusOutlines: [[SIMD2<Float>]] = []
  static func prism(_ outline: [[Double]], holes: [[[Double]]], y0: Float, top: [String: Any]?, into P: inout [SIMD3<Float>], _ N: inout [SIMD3<Float>], _ I: inout [UInt32], ground: GroundInfo?) {
    let o = outline.map { SIMD2(Float($0[0]), Float($0[1])) }
    guard o.count >= 3 else { return }
    let hs = holes.map { $0.map { SIMD2(Float($0[0]), Float($0[1])) } }
    let ty = topY(top)
    // 땅에 닿는 덩어리 밑은 땅 아래로 (틈 없게)
    var yb = y0
    if let G = ground { let gmin = o.map { height(G, $0.x, $0.y) }.min() ?? y0; if y0 - gmin < 0.6 { yb = min(y0, gmin - 0.3) } }
    // 벽
    for ring0 in [o] + hs {
      var ring = ring0
      let isHole = ring0 != o
      if (area(ring) < 0) != isHole { ring.reverse() }   // 바깥 반시계, 구멍 시계 → 법선 바깥
      for k in 0..<ring.count {
        let a = ring[k], b = ring[(k + 1) % ring.count]
        if length(b - a) < 1e-4 { continue }
        let e = normalize(b - a); let n = SIMD3<Float>(e.y, 0, -e.x)   // (x,z) 반시계 → 오른쪽 = 바깥 (z 남쪽 틀: 아래에서 확인)
        if ground != nil { walls.append(Wall(a: a, b: b, n: SIMD2(n.x, n.z), y0: yb, y1: max(ty(a), ty(b)))) }
        let base = UInt32(P.count)
        P += [SIMD3(a.x, yb, a.y), SIMD3(b.x, yb, b.y), SIMD3(b.x, ty(b), b.y), SIMD3(a.x, ty(a), a.y)]
        N += [n, n, n, n]
        I += [base, base + 2, base + 1, base, base + 3, base + 2]
      }
    }
    // 지붕 / 바닥
    let (pts, tris) = triangulate(o, holes: hs)
    let base = UInt32(P.count)
    for q in pts { P.append(SIMD3(q.x, ty(q), q.y)); N.append(SIMD3(0, 1, 0)) }
    for t in stride(from: 0, to: tris.count, by: 3) { I += [base + tris[t], base + tris[t + 2], base + tris[t + 1]] }
    let bb = UInt32(P.count)
    for q in pts { P.append(SIMD3(q.x, yb, q.y)); N.append(SIMD3(0, -1, 0)) }
    for t in stride(from: 0, to: tris.count, by: 3) { I += [bb + tris[t], bb + tris[t + 1], bb + tris[t + 2]] }
  }

  static func hexColor(_ s: String?) -> SIMD3<Float> {
    guard let s = s, s.hasPrefix("#"), s.count == 7, let v = UInt32(s.dropFirst(), radix: 16) else { return SIMD3(0.55, 0.54, 0.52) }
    let c = SIMD3(Float((v >> 16) & 255), Float((v >> 8) & 255), Float(v & 255)) / 255
    return SIMD3(c.x <= 0.04045 ? c.x / 12.92 : pow((c.x + 0.055) / 1.055, 2.4), c.y <= 0.04045 ? c.y / 12.92 : pow((c.y + 0.055) / 1.055, 2.4), c.z <= 0.04045 ? c.z / 12.92 : pow((c.z + 0.055) / 1.055, 2.4))
  }

  // 건물: lite 층 solids. 이름에 창 / 유리 가 든 얇은 판은 창 재질로
  static func addBuildings(_ B: MeshBuilder, ground: GroundInfo, wallTex: UInt32, roofTex: UInt32, brickTex: UInt32, graniteTex: UInt32, slabTex: UInt32, metalTex: UInt32, rubbleTex: UInt32 = 0) throws -> Int {
    let outl = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/sites/310/live/site/campus_bldg/outlines.json")))) as? [String: Any]
    let colors: [String: String] = ((outl?["buildings"] as? [String: [String: Any]]) ?? [:]).compactMapValues { $0["color"] as? String }
    let keys = ["b105", "b106", "b107", "b108", "b207", "bart", "bdajung", "bgrad", "bjeonsan", "bjungang", "blaw", "bmain", "bpfeiffer", "bprof", "brnd", "bseorabeol", "bsurim", "byeongsin"]
    // 외장 재질: native/data/facades.json (드론 B / A / VR 에서 잰 값, 모두 어림 이하, 근거는 파일 안 src)
    var fac: [String: [String: Any]] = [:]
    if let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/facades.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let b = J["buildings"] as? [String: [String: Any]] { fac = b }
    // 잰 창 (windows.json) 대신 절차 창 격자로 그릴 건물: 303 (법학관) 은 잰 창이 208 개로 사진 (드론 B09 / B20: 층마다 창이 3 m 칸으로 빽빽) 의 약 1/3 이라 듬성듬성 큰 검은 창으로 보였음.
    //  (층고 m, 1 층 바닥 m) — 303: 탑 29.9 ~ 84.6 에 약 14 층 -> 3.9, 바닥 33.6 (저층부 위, 어림)
    let gridSpec: [String: (Float, Float)] = ["blaw": (3.9, 33.6), "bseorabeol": (3.6, 24.0), "b207": (3.6, 30.5)]   // 207 / 209 (11-19 Z11): 잰 창 92 개뿐이라 마당 쪽 벽이 창 없는 30 m 민 벽이었음. VR pano11635 (209 마당) / 11633 = 층마다 고른 창 줄 8 층 (30.1~61.5 m -> 층고 약 3.6, 어림)   // 203 서라벌홀: 잰 창이 벽면을 잘못 잡아 크기 / 자리가 들쭉날쭉한 검은 판으로 떴음 (하늘 세션 pano11764 az54 짝), 사진은 6 층 고른 창 줄 (층고 어림)
    let gridKeys = Set(gridSpec.keys)
    var count = 0
    // lite 층에 없는 캠퍼스 건물 (outlines.json builder 'atl': 303 북쪽 별관, 305 체육관 / 기단, 307, 102 북쪽 날개) 도 그 solids 로 (11-18 밤: 빠져 있어 OSM 규칙 벽돌 상자가 대신 섰음, pano11742 짝 r28)
    let atlKeys = ((outl?["buildings"] as? [String: [String: Any]]) ?? [:]).filter { ($0.value["builder"] as? String) == "atl" }.map { $0.key }.sorted()
    for key in keys + atlKeys {
      let liteSkip: Set<String> = {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/lite_skip.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let A = J["skip"] as? [[String: Any]] else { return [] }
        return Set(A.compactMap { a in (a["bldg"] as? String).flatMap { b in (a["name"] as? String).map { b + "|" + $0 } } })
      }()
      // data/lite_skip.json "fix": lite 덩이 밑 높이 (y0) / 재질 (trim = 짙은 금속 판, 절차 창 없음) 고치기
      let liteFix: [String: [String: Any]] = {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/lite_skip.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let A = J["fix"] as? [[String: Any]] else { return [:] }
        var m = [String: [String: Any]](); for a in A { if let b = a["bldg"] as? String, let n = a["name"] as? String { m[b + "|" + n] = a } }; return m
      }()
      var TP = [SIMD3<Float>](), TN = [SIMD3<Float>](), TI = [UInt32](); var trimAlb = SIMD3<Float>(0.07, 0.07, 0.075)
      var S0: [[String: Any]]? = nil
      if let d = try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: LITE + "/layers/\(key).json"))) as? [String: Any] { S0 = d["solids"] as? [[String: Any]] }
      else if let b = (outl?["buildings"] as? [String: [String: Any]])?[key], let ss = b["solids"] as? [[String: Any]] {
        S0 = ss.map { var t = $0; if t["y0"] == nil { t["y0"] = t["base"] ?? t["y0_measured"] }; return t }   // base = 땅 속까지 (y0_measured - 3)
      }
      guard let S = S0 else { continue }
      var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32]()      // 벽 / 지붕
      var GP = [SIMD3<Float>](), GN = [SIMD3<Float>](), GI = [UInt32]()   // 유리 판
      for s in S {
        guard let o = s["outline"] as? [[Double]] else { continue }
        let name = s["name"] as? String ?? ""
        if liteSkip.contains(key + "|" + name) { continue }   // data/lite_skip.json: 사진과 어긋나 안 세우는 lite 덩이
        if (s["layer"] as? String) == "L0" { campusOutlines.append(o.map { SIMD2(Float($0[0]), Float($0[1])) }) }
        var y0 = Float((s["y0"] as? Double) ?? Double(s["y0"] as? String ?? "0") ?? 0)
        let fx = liteFix[key + "|" + name]
        if let v = fx?["y0"] as? Double { y0 = Float(v) }
        if (fx?["mat"] as? String) == "trim" {
          if let a = fx?["albedo"] as? [Double] { trimAlb = SIMD3(Float(a[0]), Float(a[1]), Float(a[2])) }
          prism(o, holes: s["holes"] as? [[[Double]]] ?? [], y0: y0, top: s["top"] as? [String: Any], into: &TP, &TN, &TI, ground: nil); count += 1; continue
        }
        let holes = s["holes"] as? [[[Double]]] ?? []
        // 박공 갓돌 (비탈): lite 는 평평한 위 (꼭대기 높이) 각기둥이라 박공 앞에 1.7 m 돌판이 섰음 (영신관, 드론 B03 짝 r32). 윤곽 긴 변을 따라 낮은 끝 y0 -> 높은 끝 top 으로 기운 띠 (두께 0.3) 로
        if name.contains("박공 갓돌") && name.contains("비탈"), let ty = (s["top"] as? [String: Any])?["y"] as? Double, o.count >= 4 {
          let pts = o.map { SIMD2(Float($0[0]), Float($0[1])) }
          var best = (0, 1); var bl: Float = 0
          for i in 0..<pts.count { let j = (i + 1) % pts.count; let l = length(pts[j] - pts[i]); if l > bl { bl = l; best = (i, j) } }
          let a = pts[best.0], b = pts[best.1], c2 = pts.reduce(SIMD2<Float>(0, 0), +) / Float(pts.count)
          let up = name.contains("왼") ? (length(a - c2) < length(b - c2) ? a : b) : (length(a - c2) < length(b - c2) ? a : b)
          _ = up
          // 높은 끝 = 건물 가운데 (박공 꼭대기) 쪽: 윤곽 가운데에서 같은 날개 다른 비탈 쪽. 두 끝 중 이웃 비탈 (반대 이름) 과 가까운 끝을 위로 — 간단히 끝점 x 가 날개 가운데 (윤곽 묶음 평균) 에 가까운 쪽
          let wing = S.filter { (($0["name"] as? String) ?? "").contains("박공 갓돌") && (($0["name"] as? String) ?? "").prefix(4) == name.prefix(4) }.compactMap { $0["outline"] as? [[Double]] }.flatMap { $0 }.map { SIMD2(Float($0[0]), Float($0[1])) }
          let wc = wing.reduce(SIMD2<Float>(0, 0), +) / Float(max(1, wing.count))
          let (lo, hi) = length(a - wc) > length(b - wc) ? (a, b) : (b, a)
          let tY = Float(ty), dir = normalize(hi - lo), nrm = SIMD2(-dir.y, dir.x) * 0.15
          let q: [SIMD3<Float>] = [SIMD3(lo.x - nrm.x, y0, lo.y - nrm.y), SIMD3(lo.x + nrm.x, y0, lo.y + nrm.y), SIMD3(hi.x + nrm.x, tY, hi.y + nrm.y), SIMD3(hi.x - nrm.x, tY, hi.y - nrm.y)]
          let qt = q.map { $0 + SIMD3(0, 0.22, 0) }
          let base = UInt32(P.count)
          for v in q + qt { P.append(v); N.append(SIMD3(0, 1, 0)) }
          for f in [[4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]] { I += [base + UInt32(f[0]), base + UInt32(f[1]), base + UInt32(f[2]), base + UInt32(f[0]), base + UInt32(f[2]), base + UInt32(f[3])]; I += [base + UInt32(f[0]), base + UInt32(f[2]), base + UInt32(f[1]), base + UInt32(f[0]), base + UInt32(f[3]), base + UInt32(f[2])] }
          count += 1; continue
        }
        let glass = name.contains("유리") || (name.contains("창") && !name.contains("창고"))
        if gridKeys.contains(key) && name.hasPrefix("창") { continue }   // 절차 창 격자 건물: lite L2 낱 창 상자 (벽에서 떠 그림자를 짐) 는 뺌
        if glass { prism(o, holes: holes, y0: y0, top: s["top"] as? [String: Any], into: &GP, &GN, &GI, ground: nil) }
        else { prism(o, holes: holes, y0: y0, top: s["top"] as? [String: Any], into: &P, &N, &I, ground: ground) }
        count += 1
      }
      var wall = Material(); let wc = hexColor(colors[key]); wall.baseColor = SIMD4(wc, 1); wall.rough = 0.85; wall.texBase = wallTex
      if wc.x > wc.z * 1.6 && wc.x > wc.y * 1.3 { wall.texBase = brickTex }   // 붉은 벽 = 벽돌 (벽 색 기록 기준, 어림)
      if let gk = gridSpec[key] { wall.kind = 3; wall.ior = gk.0; wall.texRM = UInt32((gk.1 + 100) * 100) }   // 절차 창 격자 (셰이더 kind 3, 칸 3 m / 창 60 %)
      if let mn = fac[key]?["main"] as? [String: Any], let kind = mn["kind"] as? String, let a = mn["albedo"] as? [Double] {
        let c = SIMD3(Float(a[0]), Float(a[1]), Float(a[2]))
        wall.baseColor = SIMD4(c, 1); wall.metal = 0
        switch kind {
        case "brick": wall.texBase = brickTex; wall.rough = 0.85
        case "stone_granite": wall.texBase = key == "byeongsin" ? rubbleTex : graniteTex; wall.rough = key == "byeongsin" ? 0.85 : 0.6   // 영신관 = 막돌 쌓기 (자체 생성 질감, tools/rubble_tex.py)
        case "concrete_panel": wall.texBase = slabTex; wall.rough = 0.8
        case "glass_curtain":   // 반사 코팅 유리 + 어두운 실내 + 멀리언 격자 (셰이더 kind 12)
          // 11-19 정문 (VR pano11594 f3 / 11837 f2: 밝은 청록 커튼월): 옛 F0 0.04 무색 유리는 하늘 반사가 약해 검은 상자로 보였음.
          //  310 유리와 같은 코팅 방식 F0 = 0.04 x 색조 x 3, 색조 = facades.json 밝은 면 선형 색도 (0.07 : 0.22 : 0.17 -> R/G 0.32, B/G 0.77) 를 반쯤 누그러뜨림 (0.6, 1, 0.85, 어림)
          wall.texBase = 0; wall.rough = 0.02; wall.baseColor = SIMD4(c * 0.5, 1); wall.flags = MatFlagX.window; wall.emissive = SIMD4(SIMD3<Float>(0.6, 1.0, 0.85) * 3, 0); wall.kind = 12
        case "metal_panel": wall.texBase = metalTex; wall.metal = 0.8; wall.rough = 0.4
        default: wall.texBase = wallTex; wall.rough = 0.85
        }
      }
      var glassM = Material(); glassM.baseColor = SIMD4(0.035, 0.04, 0.045, 1); glassM.rough = 0.03; glassM.flags = MatFlagX.window
      if (fac[key]?["main"] as? [String: Any])?["kind"] as? String == "glass_curtain" { glassM.emissive = wall.emissive; glassM.kind = 12 }   // 커튼월 건물의 lite 유리 덩이도 같은 코팅 유리 + 멀리언 (11-19 정문 R&D 센터: 정면 전체가 이 덩이라 검은 상자로 보였음)
      if !I.isEmpty { let g = B.addGeo(positions: P, normals: N, indices: I, groups: [(0, I.count, 0)]); B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [wall], name: "bldg|\(key)")) }
      if !GI.isEmpty { let g = B.addGeo(positions: GP, normals: GN, indices: GI, groups: [(0, GI.count, 0)]); B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [glassM], name: "glass|\(key)")) }
      if !TI.isEmpty { var tm = Material(); tm.baseColor = SIMD4(trimAlb, 1); tm.rough = 0.45; tm.metal = 0.3; tm.texBase = metalTex; let g = B.addGeo(positions: TP, normals: TN, indices: TI, groups: [(0, TI.count, 0)]); B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [tm], name: "trim|\(key)")) }
    }
    // 잰 창 (campus_bldg windows.json): [x, y, z, 폭, 높이, nx, nz] → 벽 밖 2 cm 판 (어두운 실내 + 매끈한 유리 반사), 창마다 실내 밝기 다름
    if let W = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/sites/310/live/site/campus_bldg/windows.json")))) as? [String: Any], let WW = W["windows"] as? [String: [[Double]]] {
      var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32](), C = [UInt32]()
      var FP = [SIMD3<Float>](), FN = [SIMD3<Float>](), FI = [UInt32]()
      var rng = SplitMix(s: 9)
      var snapped = 0, total = 0
      func box(_ c: SIMD3<Float>, _ ax: SIMD3<Float>, _ ay: SIMD3<Float>, _ az: SIMD3<Float>) {   // 반 길이 축 세 개
        let base = UInt32(FP.count)
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [(az, ax, ay), (-az, ay, ax), (ax, ay, az), (-ax, az, ay), (ay, az, ax), (-ay, ax, az)]
        for (k, f) in faces.enumerated() {
          let n = normalize(f.0), o = c + f.0
          let v0 = o - f.1 - f.2, v1 = o + f.1 - f.2, v2 = o + f.1 + f.2, v3 = o - f.1 + f.2
          FP += [v0, v1, v2, v3]; FN += [n, n, n, n]
          let b = base + UInt32(k * 4); FI += [b, b + 1, b + 2, b, b + 2, b + 3]
        }
      }
      for (wk, list) in WW where !gridKeys.contains(wk) { for w in list where w.count >= 7 {
        total += 1
        var c = SIMD3(Float(w[0]), Float(w[1]), Float(w[2])); let wd = Float(w[3]), ht = Float(w[4])
        var n2 = normalize(SIMD2(Float(w[5]), Float(w[6])))
        // 가장 가까운 평행 벽면 (2.5 m 안) 에 붙임: lite 벽과 잰 창 사이 어긋남 (수십 cm) 때문에 창이 벽 속에 묻히던 것
        var best: (Float, Wall)? = nil
        for wl in walls where dot(wl.n, n2) > 0.9 && c.y > wl.y0 && c.y < wl.y1 + 0.5 {
          let e = wl.b - wl.a, L = length(e); if L < 0.3 { continue }
          let t = dot(SIMD2(c.x, c.z) - wl.a, e) / (L * L); if t < -0.02 || t > 1.02 { continue }
          let dist = dot(SIMD2(c.x, c.z) - wl.a, wl.n)
          if abs(dist) < 2.5 && (best == nil || abs(dist) < abs(best!.0)) { best = (dist, wl) }
        }
        if let (dist, wl) = best { c.x -= wl.n.x * dist; c.z -= wl.n.y * dist; n2 = wl.n; snapped += 1 }
        let n = SIMD3<Float>(n2.x, 0, n2.y), t = SIMD3<Float>(-n.z, 0, n.x), up = SIMD3<Float>(0, 1, 0)
        let o: SIMD3<Float> = c + n * 0.015, base = UInt32(P.count)
        let hx: SIMD3<Float> = t * (wd / 2), hy: SIMD3<Float> = up * (ht / 2)
        let v0: SIMD3<Float> = o - hx - hy, v1: SIMD3<Float> = o + hx - hy, v2: SIMD3<Float> = o + hx + hy, v3: SIMD3<Float> = o - hx + hy
        P += [v0, v1, v2, v3]
        N += [n, n, n, n]
        let v = rng.r(0.6, 2.2); let col = packColor(SIMD3(0.035, 0.04, 0.045) * v); C += [col, col, col, col]
        I += [base, base + 1, base + 2, base, base + 2, base + 3]
        // 창틀: 둘레 4 cm 폭, 6 cm 돌출 (그림자 선). 가운데 세로 창살 하나 (폭 1.2 m 넘으면)
        let fw: Float = 0.04, fd: Float = 0.03
        let fc = c + n * fd
        box(fc + up * (ht / 2), t * (wd / 2 + fw), up * fw, n * fd)
        box(fc - up * (ht / 2), t * (wd / 2 + fw), up * fw * 1.5, n * fd * 1.6)   // 창턱은 조금 더 나옴
        box(fc + t * (wd / 2), t * fw, up * (ht / 2), n * fd)
        box(fc - t * (wd / 2), t * fw, up * (ht / 2), n * fd)
        if wd > 1.2 { box(fc, t * 0.025, up * (ht / 2), n * fd * 0.8) }
      } }
      log("창: \(total) 개 중 벽에 붙임 \(snapped)")
      var fm = Material(); fm.baseColor = SIMD4(0.42, 0.43, 0.44, 1); fm.metal = 0.6; fm.rough = 0.4; fm.texBase = 0
      let fg = B.addGeo(positions: FP, normals: FN, indices: FI, groups: [(0, FI.count, 0)])
      B.objs.append(ObjRec(geo: fg, xforms: [matrix_identity_float4x4], tints: [], mats: [fm], name: "window frames"))
      var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.025; m.flags = MatFlag.vcol | MatFlag.double | MatFlagX.window
      let g = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
      B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "windows"))
    }
    return count
  }
}

// 잔디: 깎은 잔디 (5~11 cm, 어림) 풀잎 형상 조각 1.2 m 칸. 바닥 분류 '잔디' 칸마다 인스턴스 (돌림 / 밀림 무작위)
enum Lawn {
  static let dbgLawn = ProcessInfo.processInfo.environment["CAU_LAWNDBG"] == "1"
  static var hardHits = [String: Int]()
  static func add(_ B: MeshBuilder, _ G: GroundInfo, limitBox: SIMD4<Float>? = nil) -> Int {
    var rng = SplitMix(s: 4242)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
    let S: Float = 1.2, E: Float = 1.6   // 칸 1.2 m 마다, 조각은 1.6 m (겹쳐서 틈 없게)
    let nBlades = 2200
    for _ in 0..<nBlades {
      let x = rng.r(-E / 2, E / 2), z = rng.r(-E / 2, E / 2), h = rng.r(0.05, 0.11), w = rng.r(0.003, 0.0055)
      let a = rng.r(0, 2 * .pi), lean = rng.r(0.1, 0.6), la = rng.r(0, 2 * .pi)
      let side = SIMD3<Float>(cos(a), 0, sin(a)), bend = SIMD3<Float>(cos(la), 0, sin(la)) * lean
      let nrm = normalize(cross(side, SIMD3(0, 1, 0) + bend))
      let base = SIMD3<Float>(x, -0.01, z)
      let p1 = base + (SIMD3(0, 1, 0) + bend * 0.3) * (h * 0.5), p2 = base + (SIMD3(0, 1, 0) + bend) * h
      let v = rng.r(0.75, 1.25), yel = rng.r(-0.08, 0.15)
      let col = packColor(SIMD3(0.055 + yel * 0.05, 0.095, 0.028) * v)
      let b0 = UInt32(P.count)
      P += [base - side * w, base + side * w, p1 - side * w * 0.7, p1 + side * w * 0.7, p2]
      N += [nrm, nrm, nrm, nrm, nrm]; C += [col, col, col, col, col]
      I += [b0, b0 + 1, b0 + 3, b0, b0 + 3, b0 + 2, b0 + 2, b0 + 3, b0 + 4]
    }
    let geo = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
    var lawnPatches = [([SIMD2<Float>], Float)]()
    if let pd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/ground_marks.json")), let PJ = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let PT = PJ["patches"] as? [[String: Any]] {
      for pt in PT where (pt["mat"] as? String) == "lawn" && (pt["draw"] as? Bool ?? true) { if let poly = pt["poly"] as? [[Double]], let y = pt["y"] as? Double { lawnPatches.append((poly.map { SIMD2(Float($0[0]), Float($0[1])) }, Float(y))) } }
    }
    let soft: Set<String> = ["lawn", "forest_floor", "shrub_bed", "topiary", "bare_soil", "soil"]   // 12-04: 칸마다 새로 만들던 것을 밖으로 (같은 값)
    let noRing = ProcessInfo.processInfo.environment["CAU_LAWNRING"] == "0"   // 12-04: 칸마다 환경 변수를 읽어 (사전 통째 새로 만듦) 잔디 짓기 1.5 s 의 94 % 였음
    let lawnBox = lawnPatches.map { ($0.0.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, $1) }, $0.0.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, $1) }) }
    var xf = [simd_float4x4]()
    var z = G.z0 + 1
    while z < G.z0 + Float(G.nz) - 2 {
      var x = G.x0 + 1
      while x < G.x0 + Float(G.nx) - 2 {
        if let bx = limitBox, x < bx.x || x > bx.z || z < bx.y || z > bx.w { x += S; continue }
        let jx = x + rng.r(-0.3, 0.3), jz = z + rng.r(-0.3, 0.3)
        func isLawn(_ x: Float, _ z: Float) -> Bool { (CampusGround.lawnOK(x, z) ?? (Campus.classAt(x, z) == 5 && !Roads.onRoad(x, z) && Surround.surfaceLo(x, z) == nil && !Precise.covers(x, z))) && !SoccerField.inside(x, z) }   // 310 둘레 층 면 (계단 / 포장) 위는 뺌 (pano16366 짝 r35: 계단 디딤판에 풀잎)
        if isLawn(jx, jz) {
          // 조각 (1.6 m, 돌리면 반지름 1.13) 이 잔디 밖으로 넘치면 줄임: 잔디판 사이 좁은 돌길 위로 풀잎이 났음 (11-19 정문 광장, VR pano11837 은 길이 깨끗)
          func hard(_ x: Float, _ z: Float) -> Bool {   // 단단한 면 (포장 / 길 / 계단) 만 막음. 타일 윗면 격자가 빈 칸 / 옛 분류 지도의 나무 칸은 막지 않음
            if let m = CampusGround.topMat(x, z) { if !soft.contains(m) && dbgLawn { hardHits[m, default: 0] += 1 }; return !soft.contains(m) }
            if CampusGround.loaded && CampusGround.covered(x, z) { return false }
            let c = Campus.classAt(x, z); return c >= 1 && c <= 4 || Roads.onRoad(x, z)
          }   // 단단한 면 (포장 / 길 / 계단) 만 막음
          func ringOK(_ cx: Float, _ cz: Float, _ r: Float) -> Bool { (0..<8).allSatisfy { k in let a = Float(k) * .pi / 4; return !hard(cx + cos(a) * r, cz + sin(a) * r) } }
          func put(_ cx: Float, _ cz: Float, _ fs: Float, tall: Float = 1) {
            var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0)))
            let sc = rng.r(0.85, 1.2) * tall; M = M * simd_float4x4(diagonal: SIMD4(fs, sc, fs, 1))
            var gy = Campus.height(G, cx, cz)
            if let m = CampusGround.topMat(cx, cz), soft.contains(m), let sy = CampusGround.surface(cx, cz), abs(sy - gy) < 3 { gy = sy }   // 12-02: 타일 윗면 위 (tile_edits 로 지은 섬 / 둑 면은 옛 땅보다 0.3~0.7 m 높아 풀이 묻혔음)
            for (k, (pg, py)) in lawnPatches.enumerated() where all(SIMD2(cx, cz) .>= lawnBox[k].0) && all(SIMD2(cx, cz) .<= lawnBox[k].1) && GroundZones.inside(SIMD2(cx, cz), pg) { gy = max(gy, py) }   // 12-04: 테두리 상자로 먼저 거름 (결과 같음, 세계 짓기 시간)   // 잔디 땅 판 (ground_marks mat lawn) 위: 옛 땅은 판 - 5 cm 라 풀잎 반이 판 밑에 묻혔음 (11-24 203 남쪽 잔디)
            M.columns.3 = SIMD4(cx, gy, cz, 1)
            xf.append(M)
          }
          // 조각 (1.6 m, 돌리면 반지름 1.13) 이 단단한 면으로 넘치면 칸을 3 x 3 작은 조각으로 나눠 채움: 잔디판 사이 돌길에 풀잎이 났음 (11-19 정문 광장, VR pano11837 길은 깨끗)
          if CampusGround.topMat(jx, jz) == "forest_floor" {
            // 숲 바닥: 1.6 m 네모 조각을 통째로 깔면 조각 가장자리가 곧은 줄무늬로 보였음 (11-19 Z13 기숙사 숲) -> 작은 풀 포기 (0.25~0.5 배) 몇 개를 흩뿌림
            for _ in 0..<3 { let cx = jx + rng.r(-0.7, 0.7), cz = jz + rng.r(-0.7, 0.7); if rng.f() < 0.6 && !hard(cx, cz) { put(cx, cz, rng.r(0.2, 0.4), tall: rng.r(1.8, 3.2)) } }   // 안 깎은 풀 (키 10~35 cm, 어림)
          }
          else if noRing || ringOK(jx, jz, 1.13) { put(jx, jz, 1) }
          else {
            for oz in [-0.4, 0, 0.4] as [Float] { for ox in [-0.4, 0, 0.4] as [Float] {   // 3 x 3 작은 조각 (0.64 m, 안 되면 0.32 m)
              let cx = jx + ox, cz = jz + oz
              if ringOK(cx, cz, 0.45) { put(cx, cz, 0.4) } else if ringOK(cx, cz, 0.23) { put(cx, cz, 0.2) }
            } }
          }
        }
        x += S
      }
      z += S
    }
    var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.5; m.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    if dbgLawn { log("잔디 막힘 \(hardHits.sorted { $0.value > $1.value }.prefix(12))") }
    B.objs.append(ObjRec(geo: geo, xforms: xf, tints: [], mats: [m], name: "lawn"))
    return xf.count
  }
}

// S-Map 2025 정사 (0.25 m, seg 와 같은 격자) 에서 4 m 칸마다 '보도' 화소의 색도 (r/g, b/g) 만 잼 → rgba8 질감 (밝기는 버림: 그림자 영향 제외)
enum GroundTint {
  static func texture(device: MTLDevice) -> MTLTexture? {
    let url = URL(fileURLWithPath: LITE + "/smap.jpg")
    guard Campus.classW > 0, let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == Campus.classW, img.height == Campus.classH else { log("S-Map 색도: 건너뜀"); return nil }
    let W = img.width, H = img.height
    var px = [UInt8](repeating: 0, count: W * H * 4)
    let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
    var lut = [Float](repeating: 0, count: 256); for i in 0..<256 { let c = Float(i) / 255; lut[i] = c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    let C = 16, cw = W / C, ch = H / C
    var out = [UInt8](repeating: 0, count: cw * ch * 4)
    for cj in 0..<ch { for ci in 0..<cw {
      var s = SIMD3<Float>(0, 0, 0); var n: Float = 0
      for j in (cj * C)..<(cj * C + C) { for i in (ci * C)..<(ci * C + C) {
        let k = j * W + i; if Campus.classCPU[k] != 2 { continue }
        let c = SIMD3(lut[Int(px[k * 4])], lut[Int(px[k * 4 + 1])], lut[Int(px[k * 4 + 2])])
        let l = c.x + c.y + c.z; if l < 0.12 || l > 2.4 { continue }   // 그림자 / 날아간 화소 뺌
        s += c / l; n += 1
      } }
      let o = (cj * cw + ci) * 4
      if n >= 12 { let m = s / n; let g = max(m.y, 1e-3)
        out[o] = UInt8(max(0, min(255, (m.x / g) * 127))); out[o + 1] = 127; out[o + 2] = UInt8(max(0, min(255, (m.z / g) * 127))); out[o + 3] = 255 }
      else { out[o] = 127; out[o + 1] = 127; out[o + 2] = 127; out[o + 3] = 0 }
    } }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: cw, height: ch, mipmapped: false); d.usage = .shaderRead
    let t = device.makeTexture(descriptor: d)!; t.replace(region: MTLRegionMake2D(0, 0, cw, ch), mipmapLevel: 0, withBytes: out, bytesPerRow: cw * 4)
    log("S-Map 보도 색도: \(cw)x\(ch) 칸 (4 m)")
    return t
  }
}

// 땅 구역 입력 (recon/atl/ground/campus/<구역>/input.json): 면 = 링 + 분류 + 높이. 지금은 물 (땅을 파고 물 면) 과 데크만 씀
enum GroundZones {
  struct Face { var id: String; var cls: String; var ring: [SIMD2<Float>]; var level: Float? }
  static func load() -> [Face] {
    let dir = CG_ROOT + "/recon/atl/ground/campus"
    var out = [Face]()
    for z in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
      guard let d = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + z + "/input.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let F = J["faces"] as? [[String: Any]] else { continue }
      for f in F {
        guard let r = f["ring"] as? [[Double]], r.count >= 3 else { continue }
        let lv = (f["level"] as? [String: Any])?["y"] as? Double
        out.append(Face(id: f["id"] as? String ?? "", cls: f["cls"] as? String ?? "", ring: r.map { SIMD2(Float($0[0]), Float($0[1])) }, level: lv.map { Float($0) }))
      }
    }
    return out
  }
  static func inside(_ p: SIMD2<Float>, _ r: [SIMD2<Float>]) -> Bool {
    var c = false; var j = r.count - 1
    for i in 0..<r.count { let a = r[i], b = r[j]; if (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { c.toggle() }; j = i }
    return c
  }
  static func distToRing(_ p: SIMD2<Float>, _ r: [SIMD2<Float>]) -> Float {
    var d = Float.infinity
    for i in 0..<r.count { let a = r[i], b = r[(i + 1) % r.count], e = b - a; let t = max(0, min(1, dot(p - a, e) / max(dot(e, e), 1e-6))); d = min(d, length(p - (a + e * t))) }
    return d
  }
  // 물 면 안쪽 땅을 바닥 (물 높이 - 0.8 m, 가장자리 1.5 m 비탈; 깊이는 가정) 로 내림
  static func carve(_ G: inout GroundInfo, _ faces: [Face]) {
    for f in faces where f.cls == "water" {
      guard let lv = f.level else { continue }
      let xs = f.ring.map { $0.x }, zs = f.ring.map { $0.y }
      let i0 = max(0, Int((xs.min()! - G.x0) / G.d) - 2), i1 = min(G.nx - 1, Int((xs.max()! - G.x0) / G.d) + 2)
      let j0 = max(0, Int((zs.min()! - G.z0) / G.d) - 2), j1 = min(G.nz - 1, Int((zs.max()! - G.z0) / G.d) + 2)
      for j in j0...j1 { for i in i0...i1 {
        let p = SIMD2(G.x0 + Float(i) * G.d, G.z0 + Float(j) * G.d)
        let dd = distToRing(p, f.ring), ins = inside(p, f.ring)
        if ins { G.h[j * G.nx + i] = min(G.h[j * G.nx + i], lv - 0.15 - 0.65 * min(1, dd / 1.5)) }
        else if dd < 1.0 { G.h[j * G.nx + i] = min(G.h[j * G.nx + i], max(lv + 0.12, G.h[j * G.nx + i] - 0.3)) }   // 물가 바로 밖은 물보다 조금 높게
      } }
    }
  }
  static func add(_ B: MeshBuilder, _ faces: [Face], waterMat: Material, deckMat: Material) -> Int {
    var n = 0
    for f in faces where (f.cls == "water" || f.cls == "deck") && f.level != nil {
      let y = f.level!
      let (pts, tris) = Campus.triangulate(f.ring, holes: [])
      var P = pts.map { SIMD3<Float>($0.x, y, $0.y) }, I = tris
      var N = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: P.count)
      if f.cls == "deck" {   // 두께 0.15 m 판: 옆면 추가
        let base = UInt32(P.count)
        for q in pts { P.append(SIMD3(q.x, y - 0.15, q.y)); N.append(SIMD3(0, -1, 0)) }
        for k in 0..<pts.count { let a = UInt32(k), b = UInt32((k + 1) % pts.count); I += [a, b, base + b, a, base + b, base + a] }
      }
      let g = B.addGeo(positions: P, normals: f.cls == "deck" ? nil : N, indices: I, groups: [(0, I.count, 0)])
      B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [f.cls == "water" ? waterMat : deckMat], name: "zone|\(f.id)"))
      n += 1
    }
    return n
  }
}

// 캠퍼스 밖 건물: 원래 앱 3D-Dev-wt/gfx/assets/cau/cau.json buildings (윤곽 p, 밑 b, 높이 h, 층 lv, 종류 k; OSM ODbL + V-World, 출처 gfx/assets/CREDITS.md).
// 사용자 결정 (11-11/12): 학교 밖은 그럴듯하게, 규칙 / 임의 값, 깨짐 없는 것이 먼저. 외장 색과 창 격자는 종류별 규칙 (가정).
enum Offcampus {
  static func add(_ B: MeshBuilder, _ G: GroundInfo, tex: TextureLib) -> Int {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/3D-Dev-wt/gfx/assets/cau/cau.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let BL = J["buildings"] as? [[String: Any]] else { return 0 }
    var rng = SplitMix(s: 2026)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32](), groups = [(start: Int, count: Int, mat: Int)](), mats = [Material]()
    var n = 0
    // S-Map 2025 정사에 없는 건물 (data/bldg_exclude.json)
    var excl = [(SIMD2<Float>, Float)]()
    if let ed = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/bldg_exclude.json")), let EJ = try? JSONSerialization.jsonObject(with: ed) as? [String: Any], let EX = EJ["exclude"] as? [[String: Any]] {
      for e in EX { if let c = e["c"] as? [Double], let r = e["r"] as? Double { excl.append((SIMD2(Float(c[0]), Float(c[1])), Float(r))) } }
    }
    // 건물마다 겉 고치기 (data/bldg_exclude.json "style": c, r, albedo, rough, metal, grid false = 절차 창 없음)
    var styles = [(SIMD2<Float>, Float, [String: Any])]()
    if let ed = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/bldg_exclude.json")), let EJ = try? JSONSerialization.jsonObject(with: ed) as? [String: Any], let ST = EJ["style"] as? [[String: Any]] {
      for e in ST { if let c = e["c"] as? [Double], let r = e["r"] as? Double { styles.append((SIMD2(Float(c[0]), Float(c[1])), Float(r), e)) } }
    }
    for b in BL {
      let k = b["k"] as? String ?? "yes"
      if k == "university" { continue }
      guard let pp = b["p"] as? [[Double]], pp.count >= 3, let h = b["h"] as? Double else { continue }
      let o = pp.map { SIMD2(Float($0[0]), Float($0[1])) }
      let c = o.reduce(SIMD2<Float>(0, 0), +) / Float(o.count)
      if Campus.campusOutlines.contains(where: { GroundZones.inside(c, $0) }) { continue }
      // 꼭짓점 하나라도 캠퍼스 건물 (L0) 안이면 뺌: OSM 'villa 중앙대학교' 가 107 덩어리와 겹쳐 벽돌 상자로 섰음 (11-18 짝 r25)
      if o.contains(where: { v in Campus.campusOutlines.contains(where: { GroundZones.inside(v, $0) }) }) { continue }
      if excl.contains(where: { length(c - $0.0) < $0.1 }) { continue }
      // 정밀 모형 (310 / 204 / 208 / 기숙사) 이 덮는 자리: 꼭짓점 + 가운데 중 절반 넘게 덮이면 뺌
      do { let pts = o + [c]; let n = pts.filter { Precise.covers($0.x, $0.y) }.count; if n * 2 > pts.count { continue } }
      // 사용자 11-18: 맵 (1 m 땅 격자) 안 건물만
      if c.x < G.x0 || c.x > G.x0 + Float(G.nx - 1) * G.d || c.y < G.z0 || c.y > G.z0 + Float(G.nz - 1) * G.d { continue }
      let gs = o.map { Campus.height(G, $0.x, $0.y) }
      let g0 = gs.min() ?? 0, g1 = gs.max() ?? 0
      let H = Float(h)
      let start = I.count
      Campus.prism(pp, holes: [], y0: g0 - 0.5, top: ["kind": "flat", "y": Double(g1 + H)], into: &P, &N, &I, ground: nil)
      var m = Material(); m.rough = 0.85; m.kind = 3; m.ior = 2.9; m.texRM = UInt32(max(0, (g1 + 100) * 100))   // kind 3 = 절차 창 격자, ior = 층고, texRM = 1 층 바닥 높이 (cm + 1 만)
      // 건물마다 자기 자리로 씨앗 (11-19: 한 줄 난수였어서 bldg_exclude 에 하나 빼면 뒤 건물 외장이 모두 바뀌었음 — 벽돌 <-> 콘크리트)
      rng = SplitMix(s: UInt64(bitPattern: Int64(Int32((c.x * 10).rounded()))) &* 73856093 ^ UInt64(bitPattern: Int64(Int32((c.y * 10).rounded()))) &* 19349663 ^ 2026)
      let r = rng.f()
      // 높은 동 (25 m 넘음) 은 흰 / 밝은 회색 아파트 외장 (드론 B12_000612 짝 r30: 흑석동 고층 아파트 105~111 은 모두 흰 칠, 무작위 벽돌은 사진과 다름)
      let kk = H > 25 ? "apartments" : k
      switch kk {
      case "villa":
        if r < 0.5 { m.baseColor = SIMD4(SIMD3<Float>(0.22, 0.10, 0.07) * rng.r(0.8, 1.2), 1); m.texBase = tex.index("brick") }
        else if r < 0.8 { m.baseColor = SIMD4(SIMD3<Float>(0.45, 0.40, 0.33) * rng.r(0.85, 1.15), 1); m.texBase = tex.index("concrete") }
        else { m.baseColor = SIMD4(SIMD3<Float>(0.58, 0.58, 0.56) * rng.r(0.9, 1.05), 1); m.texBase = tex.index("concrete") }
      case "shophouse": m.baseColor = SIMD4(SIMD3<Float>(0.5, 0.48, 0.45) * rng.r(0.7, 1.1), 1); m.texBase = tex.index("concrete"); m.flags |= 0x100   // 1 층 진열창
      case "apartments": m.baseColor = SIMD4(SIMD3<Float>(0.62, 0.61, 0.58) * rng.r(0.9, 1.08), 1); m.texBase = tex.index("concrete")
      default: m.baseColor = SIMD4(SIMD3<Float>(0.5, 0.49, 0.47) * rng.r(0.8, 1.1), 1); m.texBase = tex.index("concrete_slab")
      }
      if let st = styles.first(where: { length(c - $0.0) < $0.1 })?.2 {
        if let a = st["albedo"] as? [Double] { m.baseColor = SIMD4(Float(a[0]), Float(a[1]), Float(a[2]), 1); m.texBase = 0 }
        if let v = st["rough"] as? Double { m.rough = Float(v) }
        if let v = st["metal"] as? Double { m.metal = Float(v) }
        if (st["grid"] as? Bool) == false { m.kind = 0 }
        if let t = st["tex"] as? String { m.texBase = tex.index(t) }
      }
      groups.append((start, I.count - start, mats.count)); mats.append(m); n += 1
    }
    let geo = B.addGeo(positions: P, normals: N, indices: I, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "offcampus"))
    return n
  }
}

// 먼 땅: 서울 30 m DEM (32 x 32 km, native/data/far/seoul30m.f32). 캠퍼스 1 m 격자 안쪽 꼭짓점은 5 m 내려 겹침을 숨김.
// 재질은 셰이더 규칙 (kind 4): 경사 / 높이로 숲 수관 / 시가지 (가정, 먼 거리라 대기 원근이 덮음)
enum FarTerrain {
  static func add(_ B: MeshBuilder, root: URL, G: GroundInfo) -> Int {
    guard let jd = try? Data(contentsOf: root.appendingPathComponent("data/far/seoul30m.json")), let J = try? JSONSerialization.jsonObject(with: jd) as? [String: Any],
          let raw = try? Data(contentsOf: root.appendingPathComponent("data/far/seoul30m.f32")) else { return 0 }
    let nx = J["nx"] as! Int, nz = J["nz"] as! Int, x0 = Float(J["x0"] as! Double), z0 = Float(J["z0"] as! Double), d = Float(J["d"] as! Double)
    var H = [Float](repeating: 0, count: nx * nz)
    raw.withUnsafeBytes { p in let f = p.bindMemory(to: Float.self); for i in 0..<(nx * nz) { H[i] = f[i] } }
    let gx0 = G.x0 + 15, gx1 = G.x0 + Float(G.nx) * G.d - 15, gz0 = G.z0 + 15, gz1 = G.z0 + Float(G.nz) * G.d - 15
    // 숲 마스크: OSM natural=wood / landuse=forest / leisure=park 폴리곤 (data/osm/green_3km.json, ODbL) 을 격자에 칠함 + 경사 규칙은 셰이더
    var forest = [Bool](repeating: false, count: nx * nz)
    if let gd = try? Data(contentsOf: root.appendingPathComponent("data/osm/green_3km.json")), let GJ = try? JSONSerialization.jsonObject(with: gd) as? [String: Any], let E = GJ["elements"] as? [[String: Any]] {
      let LAT0 = 37.50672, LON0 = 126.95852, KX = 111320 * cos(LAT0 * .pi / 180), KZ = 110940.0
      var rings = [[SIMD2<Float>]]()
      for e in E {
        if let g = e["geometry"] as? [[String: Double]] { rings.append(g.map { SIMD2(Float(($0["lon"]! - LON0) * KX), Float(-($0["lat"]! - LAT0) * KZ)) }) }
        if let mem = e["members"] as? [[String: Any]] { for m in mem where (m["role"] as? String) == "outer" { if let g = m["geometry"] as? [[String: Double]] { rings.append(g.map { SIMD2(Float(($0["lon"]! - LON0) * KX), Float(-($0["lat"]! - LAT0) * KZ)) }) } } }
      }
      for r in rings where r.count >= 3 {
        let xs = r.map { $0.x }, zs = r.map { $0.y }
        let i0 = max(0, Int((xs.min()! - x0) / d)), i1 = min(nx - 1, Int((xs.max()! - x0) / d) + 1), j0 = max(0, Int((zs.min()! - z0) / d)), j1 = min(nz - 1, Int((zs.max()! - z0) / d) + 1)
        if i1 < i0 || j1 < j0 { continue }
        for j in j0...j1 { for i in i0...i1 where !forest[j * nx + i] { if GroundZones.inside(SIMD2(x0 + Float(i) * d, z0 + Float(j) * d), r) { forest[j * nx + i] = true } } }
      }
    }
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32](), C = [UInt32]()
    for j in 0..<nz { for i in 0..<nx {
      let x = x0 + Float(i) * d, z = z0 + Float(j) * d
      C.append(forest[j * nx + i] ? 0xFFFFFFFF : 0xFF000000)
      var y = H[j * nx + i]
      if x > gx0 && x < gx1 && z > gz0 && z < gz1 { y = Campus.height(G, x, z) - 5 }
      P.append(SIMD3(x, y, z))
      let hl = H[j * nx + max(0, i - 1)], hr = H[j * nx + min(nx - 1, i + 1)], hu = H[max(0, j - 1) * nx + i], hd = H[min(nz - 1, j + 1) * nx + i]
      N.append(normalize(SIMD3(hl - hr, 2 * d, hu - hd)))
    } }
    for j in 0..<(nz - 1) { for i in 0..<(nx - 1) {
      let x = x0 + (Float(i) + 0.5) * d, z = z0 + (Float(j) + 0.5) * d
      if x > gx0 + d && x < gx1 - d && z > gz0 + d && z < gz1 - d { continue }   // 캠퍼스 안쪽 칸은 아예 뺌
      let a = UInt32(j * nx + i), b = a + 1, c = a + UInt32(nx), e = c + 1
      I += [a, c, b, b, c, e]
    } }
    var m = Material(); m.kind = 4; m.rough = 0.95; m.baseColor = SIMD4(1, 1, 1, 1); m.flags = MatFlag.vcol
    let g = B.addGeo(positions: P, normals: N, colors: C, indices: I, groups: [(0, I.count, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "far terrain"))
    return I.count / 3
  }
}

// 먼 도시: OSM 건물 (native/data/osm/bld_3km_map.json, ODbL). 1 m 땅 격자 밖만 (안쪽은 원래 앱 자료). 밑 = 30 m DEM.
enum FarCity {
  static func add(_ B: MeshBuilder, root: URL, G: GroundInfo, tex: TextureLib) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/osm/bld_3km_map.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let BL = J["buildings"] as? [[String: Any]],
          let jd = try? Data(contentsOf: root.appendingPathComponent("data/far/seoul30m.json")), let FJ = try? JSONSerialization.jsonObject(with: jd) as? [String: Any],
          let raw = try? Data(contentsOf: root.appendingPathComponent("data/far/seoul30m.f32")) else { return 0 }
    let nx = FJ["nx"] as! Int, x0 = Float(FJ["x0"] as! Double), z0 = Float(FJ["z0"] as! Double), dd = Float(FJ["d"] as! Double)
    let H: [Float] = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    func dem(_ x: Float, _ z: Float) -> Float { let i = max(0, min(nx - 2, Int((x - x0) / dd))), j = max(0, min(nx - 2, Int((z - z0) / dd))); return H[j * nx + i] }
    let gx0 = G.x0, gx1 = G.x0 + Float(G.nx) * G.d, gz0 = G.z0, gz1 = G.z0 + Float(G.nz) * G.d
    var rng = SplitMix(s: 99)
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32](), groups = [(start: Int, count: Int, mat: Int)](), mats = [Material]()
    var n = 0
    for b in BL {
      guard let pp = b["p"] as? [[Double]], pp.count >= 3, let h = b["h"] as? Double else { continue }
      let o = pp.map { SIMD2(Float($0[0]), Float($0[1])) }
      let c = o.reduce(SIMD2<Float>(0, 0), +) / Float(o.count)
      if c.x > gx0 && c.x < gx1 && c.y > gz0 && c.y < gz1 { continue }
      let gs = o.map { dem($0.x, $0.y) }, g0 = gs.min()!, g1 = gs.max()!
      let start = I.count
      Campus.prism(pp, holes: [], y0: g0 - 2, top: ["kind": "flat", "y": Double(g1) + h], into: &P, &N, &I, ground: nil)
      let k = b["k"] as? String ?? "yes"
      var m = Material(); m.rough = 0.85; m.kind = 3; m.ior = 2.9; m.texRM = UInt32(max(0, (g1 + 100) * 100))
      let r = rng.f()
      if k == "apartments" { m.baseColor = SIMD4(SIMD3<Float>(0.62, 0.61, 0.58) * rng.r(0.9, 1.05), 1) }
      else if r < 0.45 { m.baseColor = SIMD4(SIMD3<Float>(0.22, 0.10, 0.07) * rng.r(0.8, 1.2), 1); m.texBase = tex.index("brick") }
      else { m.baseColor = SIMD4(SIMD3<Float>(0.5, 0.47, 0.42) * rng.r(0.8, 1.15), 1) }
      groups.append((start, I.count - start, mats.count)); mats.append(m); n += 1
    }
    let geo = B.addGeo(positions: P, normals: N, indices: I, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "far city (OSM)"))
    return n
  }
}

// 축구장 (310 옆): sites/310 spec/params.json FIELD (드론 B14 / B10, VR pano11831 에서 잰 값; 출처는 그 파일). 면 = 평평한 판 (높이 = 범위 안 땅 중앙값), 무늬는 셰이더 (kind 5)
enum SoccerField {
  static let x0: Float = -187.55, x1: Float = -148.65, z0: Float = 315.6, z1: Float = 380.65
  static func inside(_ x: Float, _ z: Float) -> Bool { x > x0 - 3 && x < x1 + 3 && z > z0 - 3 && z < z1 + 3 }
  static func add(_ B: MeshBuilder, _ G: GroundInfo) {
    var hs = [Float](); var x = x0; while x <= x1 { var z = z0; while z <= z1 { hs.append(Campus.height(G, x, z)); z += 2 }; x += 2 }
    hs.sort(); let y = hs[hs.count / 2] + 0.03
    let e: Float = 3   // 선 밖 여유 (인조 잔디가 선 밖으로 3 m, 어림)
    let P: [SIMD3<Float>] = [SIMD3(x0 - e, y, z0 - e), SIMD3(x1 + e, y, z0 - e), SIMD3(x1 + e, y, z1 + e), SIMD3(x0 - e, y, z1 + e)]
    var m = Material(); m.kind = 5; m.rough = 0.85; m.baseColor = SIMD4(0.02, 0.075, 0.026, 1)
    let g = B.addGeo(positions: P, normals: [SIMD3](repeating: SIMD3(0, 1, 0), count: 4), indices: [0, 2, 1, 0, 3, 2], groups: [(0, 6, 0)])
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "soccer field"))
    // 골대: 규정 7.32 x 2.44 m (규칙 값), 기둥 r 0.06, 가운데 x = 골 상자 가운데 (-168.07)
    let S = PartMesh(); S.begin(0)
    for gz in [z0, z1] {
      let cx: Float = -168.07, w: Float = 3.66
      S.cone(SIMD3(cx - w, y, gz), SIMD3(cx - w, y + 2.44, gz), r0: 0.06, r1: 0.06, seg: 10, M: matrix_identity_float4x4)
      S.cone(SIMD3(cx + w, y, gz), SIMD3(cx + w, y + 2.44, gz), r0: 0.06, r1: 0.06, seg: 10, M: matrix_identity_float4x4)
      S.cone(SIMD3(cx - w - 0.06, y + 2.44, gz), SIMD3(cx + w + 0.06, y + 2.44, gz), r0: 0.06, r1: 0.06, seg: 10, M: matrix_identity_float4x4)
    }
    // 가운데 CAU 글자 (FIELD.logo_x / logo_z, 마스크 recon/atl/b310_surround/stair_field/field_logo.png 500x500 = 10 x 10 m: pano11831 2 cm 정사 모양 + 드론 B14 자리 / 방향, 맞춤 상관 0.90).
    //  마스크 2 cm 칸 그대로 줄마다 이어진 칸을 판 하나로 (흰 칠, FIELD.line_rgb 0.72 어림), 잔디 위 4 mm
    do {
      let path = CG_ROOT + "/recon/atl/b310_surround/stair_field/field_logo.png"
      if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { p in if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h)) } }
        let lx0: Float = -173, lx1: Float = -163, lz0: Float = 343, lz1: Float = 353, k = 1
        let cw = (lx1 - lx0) / Float(w / k), ch = (lz1 - lz0) / Float(h / k)
        var LP = [SIMD3<Float>](), LI = [UInt32]()
        for j in 0..<(h / k) {
          var i = 0
          while i < w / k {
            func on(_ ii: Int) -> Bool { var c = 0; for dj in 0..<k { for di in 0..<k { if px[(j * k + dj) * w + ii * k + di] > 127 { c += 1 } } }; return c * 2 >= k * k }
            if !on(i) { i += 1; continue }
            let i0 = i; while i < w / k && on(i) { i += 1 }
            let xa = lx0 + Float(i0) * cw, xb = lx0 + Float(i) * cw, za = lz0 + Float(j) * ch, zb = za + ch, yy = y + 0.004
            let b0 = UInt32(LP.count); LP += [SIMD3(xa, yy, za), SIMD3(xb, yy, za), SIMD3(xb, yy, zb), SIMD3(xa, yy, zb)]
            LI += [b0, b0 + 2, b0 + 1, b0, b0 + 3, b0 + 2]
          }
        }
        if !LI.isEmpty {
          var lm = Material(); lm.baseColor = SIMD4(0.72, 0.72, 0.7, 1); lm.rough = 0.8; lm.flags = MatFlag.double
          let lg = B.addGeo(positions: LP, normals: [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: LP.count), indices: LI, groups: [(0, LI.count, 0)])
          B.objs.append(ObjRec(geo: lg, xforms: [matrix_identity_float4x4], tints: [], mats: [lm], name: "field logo"))
        }
      }
    }
    var wm = Material(); wm.baseColor = SIMD4(0.7, 0.7, 0.68, 1); wm.rough = 0.35
    let gg = B.addGeo(positions: S.P, normals: S.N, indices: S.I, groups: S.G)
    B.objs.append(ObjRec(geo: gg, xforms: [matrix_identity_float4x4], tints: [], mats: [wm], name: "goals"))
  }
}

// 가로등 / 보행등: recon/night/lamps_campus.json (등 하나마다 머리 / 밑 3D 자리와 사진 근거, 59 개). 광속 / 색온도는 종류별 가정 값.
enum Lamps {
  static var gpu: [LampGPU] = []
  static func kelvin(_ k: Float) -> SIMD3<Float> {   // 흑체 근사 (선형 sRGB), 휘도 1
    let c: SIMD3<Float> = k <= 3200 ? SIMD3(1.0, 0.71, 0.42) : k <= 4200 ? SIMD3(1.0, 0.82, 0.64) : SIMD3(1.0, 0.89, 0.81)
    return c / (0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z)
  }
  static func add(_ B: MeshBuilder) -> Int {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/recon/night/lamps_campus.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let I = J["items"] as? [[String: Any]] else { return 0 }
    // 모델별 (광속 lm, 색온도 K, 머리 반지름 m) — 가정 (야경 사진은 노출을 몰라 밝기를 못 잼; M5 는 야경에서 '따뜻한 빛')
    var spec = [String: (Float, Float, Float)]()
    spec["M1"] = (3000, 3500, 0.2); spec["M1s"] = (1200, 3500, 0.15); spec["M2"] = (9000, 4500, 0.25); spec["M2L"] = (12000, 4500, 0.3)
    spec["M3"] = (7000, 4000, 0.22); spec["M3a"] = (7000, 4000, 0.22); spec["M5"] = (500, 3000, 0.12); spec["M6"] = (3000, 4000, 0.15)
    spec["M18"] = (7000, 4000, 0.25); spec["M19"] = (800, 3000, 0.08); spec["M20"] = (1500, 3500, 0.1); spec["M13"] = (2500, 3500, 0.18); spec["M7"] = (0, 4000, 0.3)
    let S = PartMesh(); var heads = [(SIMD3<Float>, Float, SIMD3<Float>, Float)]()
    for it in I {
      guard let h = it["head"] as? [Double], let b = it["base"] as? [Double] else { continue }
      let mdl = it["model"] as? String ?? "M1", sp = spec[mdl] ?? (2000, 4000, 0.15)
      let hp = SIMD3(Float(h[0]), Float(h[1]), Float(h[2])), bp = SIMD3(Float(b[0]), Float(b[1]), Float(b[2]))
      if mdl == "M2" || mdl == "M2L" {
        // 12-02 차도 가로등 M2 (models: '굽은 팔 + 둥근 판 LED, CCTV 달린 것 있음'): 사진 pano11757 az298 / az318 = 은회색 가는 기둥이 위에서 굽어 (거위목) 납작한 원판 머리,
        //  기둥 중간에 CCTV 상자 + 아래 작은 돔. 전엔 모든 등이 검은 원뿔 + 공 머리. 치수는 사진 화소 어림 (기둥 지름 약 0.12, 원판 지름 약 0.6, 팔 길이 = 밑-머리 수평 거리)
        let up = SIMD3<Float>(0, 1, 0); var dh = SIMD3(hp.x - bp.x, 0, hp.z - bp.z)
        if length(dh) < 0.1 { let az = Float(it["az"] as? Double ?? 0) * .pi / 180; dh = SIMD3(sin(az), 0, -cos(az)) * 0.5 }
        let dir = normalize(dh), reach = max(0.3, length(dh)), top = hp.y + 0.07, M0 = matrix_identity_float4x4
        let pts: [SIMD3<Float>] = [bp - SIMD3(0, 0.2, 0), bp + up * (top - bp.y - 0.9), bp + up * (top - bp.y - 0.3) + dir * (reach * 0.15), bp + up * (top - bp.y) + dir * (reach * 0.55), SIMD3(hp.x, top, hp.z) - dir * 0.05]
        S.begin(2); S.tube(pts, segs: 14, radial: 10, rad: { 0.065 - 0.025 * $0 }, M: M0)
        let rot = simd_quatf(angle: -atan2(dir.z, dir.x), axis: up)
        S.ellipsoid(SIMD3(hp.x, top, hp.z) + dir * 0.18, SIMD3(0.31, 0.05, 0.3), rot: rot, seg: 20, M: M0)   // 원판 갓
        S.begin(1); S.ellipsoid(SIMD3(hp.x, top - 0.035, hp.z) + dir * 0.18, SIMD3(0.26, 0.025, 0.25), rot: rot, seg: 20, M: M0)   // 빛 나는 판 (밑)
        if (it["kind"] as? String ?? "").contains("CCTV") {
          let c1 = bp + up * 2.35 + dir * 0.3, c2 = bp + up * 1.85 + dir * 0.2
          S.begin(2); S.cone(bp + up * 2.35, c1 - dir * 0.12, r0: 0.03, r1: 0.025, seg: 6, M: M0); S.cone(bp + up * 1.95, c2 + up * 0.08, r0: 0.025, r1: 0.02, seg: 6, M: M0)
          S.begin(3); S.ellipsoid(c1, SIMD3(0.2, 0.07, 0.08), rot: rot, seg: 12, M: M0); S.ellipsoid(c2, SIMD3(0.075, 0.08, 0.075), seg: 12, M: M0)
        }
      } else {
      S.begin(0); S.cone(bp - SIMD3(0, 0.2, 0), hp - SIMD3(0, sp.2, 0), r0: 0.07, r1: 0.05, seg: 10, M: matrix_identity_float4x4)
      S.begin(1); S.ellipsoid(hp, SIMD3(sp.2, sp.2 * 0.8, sp.2), seg: 12, M: matrix_identity_float4x4)
      }
      if sp.0 > 0 { heads.append((hp, sp.0, kelvin(sp.1), sp.2)) }
    }
    var pole = Material(); pole.baseColor = SIMD4(0.05, 0.05, 0.05, 1); pole.metal = 0.5; pole.rough = 0.45
    var head = Material(); head.baseColor = SIMD4(0.6, 0.6, 0.6, 1); head.rough = 0.3; head.flags = 0x400
    var avgI: Float = 1
    if !heads.isEmpty { var sumI: Float = 0; for h in heads { let r2: Float = h.3 * h.3; sumI += h.1 / (4 * Float.pi) / (Float.pi * r2) }; avgI = sumI / Float(heads.count) }
    head.emissive = SIMD4(1.0, 0.85, 0.65, avgI)   // 머리 휘도 = 광도 / 머리 단면 (평균, 어림)
    let g = B.addGeo(positions: S.P, normals: S.N, indices: S.I, groups: S.G)
    var pole2 = Material(); pole2.baseColor = SIMD4(0.32, 0.33, 0.34, 1); pole2.metal = 0.5; pole2.rough = 0.45   // M2 은회색 기둥 (사진, 어림)
    var cctv = Material(); cctv.baseColor = SIMD4(0.6, 0.6, 0.58, 1); cctv.rough = 0.4
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [pole, head, pole2, cctv], name: "lamps"))
    gpu = heads.map { LampGPU(posFlux: SIMD4($0.0, $0.1), colRad: SIMD4($0.2, $0.3)) }
    return heads.count
  }
}
