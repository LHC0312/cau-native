// 도로망: recon/road/network/network.json (OpenDRIVE 1.6 과 같은 망, 사용자 "하나로 합친 도로망") 을 엔진이 직접 평가.
//  틀: odr x = 맵 x, odr y = -맵 z. 기준선 조각 line / arc (k0) / poly3 (= paramPoly3, p 0..1), 차로 밀림 3 차식, 차로 폭 3 차식, 칠 [s, 종류, 색].
//  만드는 것: 차로 아스팔트 띠 (땅 + 3 cm), 연석 (curb 차로, height 값, 화강석), 보도 (sidewalk 차로, height 값, 절차 보도블록), 칠 (폭 15 cm, 끊긴 선 3 m / 5 m — 규칙 값, 가정).
//  높이는 땅 높이장에 얹음 (망 높이와 땅 사이 틈이 생기지 않게).
import Foundation
import simd

enum Roads {
  // 길 면 마스크 (0.5 m 칸, 땅 격자 범위): 잔디를 길 위에 깔지 않게
  static var mask = Set<Int64>()
  static func key(_ x: Float, _ z: Float) -> Int64 { Int64(floor(x / 0.5)) &* 1_000_003 &+ Int64(floor(z / 0.5)) }
  static func onRoad(_ x: Float, _ z: Float) -> Bool { mask.contains(key(x, z)) }
  struct Piece { var s: Double, x: Double, y: Double, hdg: Double, len: Double, kind: String, k0: Double, poly: [Double] }
  static func cubic(_ list: [[Any]], _ s: Double) -> Double {
    var best: [Any]? = nil
    for r in list { if let s0 = r[0] as? Double, s0 <= s + 1e-9 { best = r } else { break } }
    guard let b = best ?? list.first, let s0 = b[0] as? Double, let c = b[1] as? [Double] else { return 0 }
    let d = s - s0; return c[0] + c[1] * d + c[2] * d * d + c[3] * d * d * d
  }
  static func refLine(_ P: [Piece], _ s: Double) -> (x: Double, y: Double, h: Double) {
    guard var p = P.first else { return (0, 0, 0) }
    for q in P where q.s <= s + 1e-9 { p = q }
    let ds = max(0, min(p.len, s - p.s))
    switch p.kind {
    case "arc":
      let k = p.k0
      if abs(k) < 1e-9 { return (p.x + cos(p.hdg) * ds, p.y + sin(p.hdg) * ds, p.hdg) }
      let h1 = p.hdg + k * ds
      return (p.x + (sin(h1) - sin(p.hdg)) / k, p.y - (cos(h1) - cos(p.hdg)) / k, h1)
    case "poly3":
      let c = p.poly, t = ds / max(p.len, 1e-9)
      let u = c[0] + c[1] * t + c[2] * t * t + c[3] * t * t * t, v = c[4] + c[5] * t + c[6] * t * t + c[7] * t * t * t
      let du = c[1] + 2 * c[2] * t + 3 * c[3] * t * t, dv = c[5] + 2 * c[6] * t + 3 * c[7] * t * t
      return (p.x + u * cos(p.hdg) - v * sin(p.hdg), p.y + u * sin(p.hdg) + v * cos(p.hdg), p.hdg + atan2(dv, du))
    default:
      return (p.x + cos(p.hdg) * ds, p.y + sin(p.hdg) * ds, p.hdg)
    }
  }

  static func add(_ B: MeshBuilder, _ G: GroundInfo, tex: TextureLib) -> (Int, Int) {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/recon/road/network/network.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let R = J["roads"] as? [[String: Any]] else { return (0, 0) }
    // 재질 묶음 (그룹): 0 아스팔트, 1 연석, 2 보도, 3 흰 칠, 4 노랑 칠
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]](repeating: [], count: 5)
    func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ dd: SIMD3<Float>, _ g: Int) {
      let cen = (a + b + c + dd) / 4
      if CampusGround.loaded && CampusGround.covered(cen.x, cen.z) { return }   // 캠퍼스 타일 (차도, 연석, 칠 포함) 이 덮은 자리는 타일 몫
      if Surround.surfaceLo(cen.x, cen.z) != nil || Surround.surfaceLo(a.x, a.z) != nil || Surround.surfaceLo(c.x, c.z) != nil { return }   // 310 둘레 층이 땅을 지은 자리 (11-19: 두 층이 다른 높이로 겹쳐 쐐기 / 기운 판으로 보였음)
      if CampusGround.patchCut.contains(where: { GroundZones.inside(SIMD2(cen.x, cen.z), $0) }) { return }
      if CampusGround.editSurf.contains(where: { GroundZones.inside(SIMD2(cen.x, cen.z), $0) }) { return }   // 12-02: 사진으로 다시 지은 보도 / 화단 면 (tile_edits surface) 자리: 망 보도 차로가 0.26 m 위에 한 겹 더 (pano11757 섬 앞 보도)   // 사진으로 잰 땅 판 (ground_marks patches cut_tiles) 자리
      let n = normalize(cross(c - a, b - a)); let nn = n.y < 0 && abs(n.y) > 0.5 ? -n : n
      let base = UInt32(P.count); P += [a, b, c, dd]; N += [nn, nn, nn, nn]; I[g] += [base, base + 1, base + 2, base, base + 2, base + 3]
      if g <= 2 {   // 마스크: 네 꼭짓점 상자 칸
        let xs = [a.x, b.x, c.x, dd.x], zs = [a.z, b.z, c.z, dd.z]
        var x = xs.min()! - 0.25; while x <= xs.max()! + 0.25 { var z = zs.min()! - 0.25; while z <= zs.max()! + 0.25 { mask.insert(key(x, z)); z += 0.5 }; x += 0.5 }
      }
    }
    var nMarks = 0, nRoads = 0
    for r in R {
      guard let pcs = r["pieces"] as? [[String: Any]], let L = r["length"] as? Double, let secs = r["sections"] as? [[String: Any]] else { continue }
      let pieces = pcs.map { Piece(s: $0["s"] as? Double ?? 0, x: $0["x"] as? Double ?? 0, y: $0["y"] as? Double ?? 0, hdg: $0["hdg"] as? Double ?? 0, len: $0["length"] as? Double ?? 0, kind: $0["kind"] as? String ?? "line", k0: $0["k0"] as? Double ?? 0, poly: $0["poly"] as? [Double] ?? [0, 0, 0, 0, 0, 0, 0, 0]) }
      let offs = r["offset"] as? [[Any]] ?? []
      let inJunction = (r["junction_id"] as? Int ?? -1) >= 0
      nRoads += 1
      for (si, sec) in secs.enumerated() {
        let s0 = sec["s"] as? Double ?? 0, s1 = si + 1 < secs.count ? (secs[si + 1]["s"] as? Double ?? L) : L
        if s1 - s0 < 0.05 { continue }
        let step = 0.5, n = max(1, Int(ceil((s1 - s0) / step)))
        // 표본마다: 기준점, 왼쪽 법선, 차로 경계 t
        struct Sm { var p: SIMD2<Double>; var nl: SIMD2<Double>; var s: Double }
        var sm = [Sm]()
        for k in 0...n {
          let s = s0 + (s1 - s0) * Double(k) / Double(n)
          let rl = refLine(pieces, s)
          let nl = SIMD2(-sin(rl.h), cos(rl.h)), off = cubic(offs, s)
          sm.append(Sm(p: SIMD2(rl.x, rl.y) + nl * off, nl: nl, s: s))
        }
        func mapPt(_ q: SIMD2<Double>, _ dy: Float) -> SIMD3<Float> { let x = Float(q.x), z = Float(-q.y); return SIMD3(x, Campus.height(G, x, z) + dy, z) }
        func addMark(_ pts: [(SIMD2<Double>, SIMD2<Double>, Double)], t: [Double], broken: Bool, g: Int) {
          let w = 0.075
          for k in 0..<(pts.count - 1) {
            if broken { let ph = fmod(pts[k].2, 8.0); if ph > 3.0 { continue } }
            let a = pts[k].0 + pts[k].1 * t[k], b = pts[k + 1].0 + pts[k + 1].1 * t[k + 1]
            quad(mapPt(a - pts[k].1 * w, 0.045), mapPt(b - pts[k + 1].1 * w, 0.045), mapPt(b + pts[k + 1].1 * w, 0.045), mapPt(a + pts[k].1 * w, 0.045), g)
          }
          nMarks += 1
        }
        // 한쪽 차로들 (왼쪽 = +t, 오른쪽 = -t)
        for (side, sign) in [("left", 1.0), ("right", -1.0)] {
          var lanes = (sec[side] as? [[String: Any]]) ?? []
          lanes.sort { abs($0["id"] as? Int ?? 0) < abs($1["id"] as? Int ?? 0) }
          var inner = [Double](repeating: 0, count: sm.count)
          for ln in lanes {
            let type = ln["type"] as? String ?? "driving", W = ln["w"] as? [[Any]] ?? []
            let hgt = (ln["height"] as? [Double]) ?? [0, 0]
            var outer = inner
            for k in 0..<sm.count { outer[k] = inner[k] + max(0, cubic(W, sm[k].s - s0)) }
            let lift: Float = type == "curb" || type == "sidewalk" ? Float(max(hgt[0], 0.12)) : 0.03
            let g = type == "curb" ? 1 : type == "sidewalk" ? 2 : 0
            if type == "driving" || type == "curb" || type == "sidewalk" || type == "shoulder" {
              for k in 0..<(sm.count - 1) {
                let a0 = sm[k].p + sm[k].nl * (inner[k] * sign), a1 = sm[k].p + sm[k].nl * (outer[k] * sign)
                let b0 = sm[k + 1].p + sm[k + 1].nl * (inner[k + 1] * sign), b1 = sm[k + 1].p + sm[k + 1].nl * (outer[k + 1] * sign)
                if outer[k] - inner[k] < 0.02 && outer[k + 1] - inner[k + 1] < 0.02 { continue }
                quad(mapPt(a0, lift), mapPt(b0, lift), mapPt(b1, lift), mapPt(a1, lift), g)
                if lift > 0.05 {   // 턱 옆면 (안쪽 경계: 땅 높이 + 2 cm 까지)
                  quad(mapPt(a0, 0.02), mapPt(b0, 0.02), mapPt(b0, lift), mapPt(a0, lift), g)
                }
              }
            }
            // 칠: 차로 바깥 경계 (안쪽 차로끼리 / 가장자리)
            if type == "driving" && !inJunction, let mk = (ln["marks"] as? [[Any]])?.first, let mt = mk[1] as? String, mt == "solid" || mt == "broken" {
              let yellow = (mk[2] as? String) == "yellow"
              addMark(sm.map { ($0.p, $0.nl, $0.s) }, t: outer.map { $0 * sign }, broken: mt == "broken", g: yellow ? 4 : 3)
            }
            inner = outer
          }
        }
        if !inJunction, let cm = (sec["center_marks"] as? [[Any]])?.first, let mt = cm[1] as? String, mt == "solid" || mt == "broken" {
          addMark(sm.map { ($0.p, $0.nl, $0.s) }, t: [Double](repeating: 0, count: sm.count), broken: mt == "broken", g: (cm[2] as? String) == "yellow" ? 4 : 3)
        }
      }
    }
    var groups = [(start: Int, count: Int, mat: Int)](), flat = [UInt32]()
    for g in 0..<5 where !I[g].isEmpty { groups.append((flat.count, I[g].count, g)); flat += I[g] }
    func mat(_ c: SIMD3<Float>, _ r: Float, _ t: String, kind: UInt32 = 0) -> Material { var m = Material(); m.baseColor = SIMD4(c, 1); m.rough = r; m.texBase = tex.index(t); m.kind = kind; m.flags = MatFlag.double; return m }
    let mats = [mat(SIMD3(0.10, 0.10, 0.105), 0.9, "asphalt"), mat(SIMD3(0.42, 0.41, 0.39), 0.6, "granite"), mat(SIMD3(0.30, 0.29, 0.27), 0.8, "concrete", kind: 1),
                mat(SIMD3(0.62, 0.62, 0.6), 0.55, "concrete"), mat(SIMD3(0.55, 0.40, 0.06), 0.55, "concrete")]   // 칠 색 (어림)
    let geo = B.addGeo(positions: P, normals: N, indices: flat, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "roads"))
    return (nRoads, nMarks)
  }
}
