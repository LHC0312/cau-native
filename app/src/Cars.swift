// 주차된 차 (data/cars.json, tools/cars_detect.py: S-Map 2025 정사에서 잰 자리 / 방향 / 길이 / 폭 / 지붕 색).
//  12-02: 차 꼴 = Blender 생성기 (tools/cars_blender.py) 의 원형 다섯 glb (data/cars/<원형>_l0 / _l1 / _l2.glb).
//   옛 자체 단면 쓸기 (한 덩이 + 면 가운데로 유리 가름 -> 창 둘레 톱니, 칠 금속 0.5 / 거칠기 0.28 -> 밝은 색은 크롬) 를 바꿈 (Z05 걷기 tw6).
//   l0 = 첫 광선 / 그림자 / 정반사 (마스크 8), l1 = 실시간 간접광 대용 (마스크 4, 나무 대용 수관과 같은 틀). l2 = 먼 거리용 예비 (아직 안 씀).
//  원형 고르기: 길이 < 4.15 m = 경차, 그 밖은 SUV (폭 > 1.86 또는 30 %) 면 suv / suv_l, 아니면 sedan / large 중 길이가 가까운 것.
//   길이 / 폭 배율은 원형 둘레 ±6 % / ±5 % 로 묶음 (정사 덩이 길이에 그림자 / 틈이 섞여 5.2 m 가 많음, 그대로 늘리면 바퀴가 타원).
//  칠 = 투명 코팅 (F_COAT) 아래 안료 + 금속 조각. 흰 / 검정 = 솔리드 (금속 0, 거칠기 0.45), 은 / 회 / 빨강 / 파랑 = 메탈릭 (조각 금속 0.45, 거칠기 0.38).
//   근거: NIST 금속 회색 칠 BRDF = 코팅 4 % 프레넬 거울 + 금속 조각 27 % 방향성 확산 (math.nist.gov/~FHunt/brdf). 한국 흔한 색 순 (흰 > 회 / 은 > 검정) 어림.
import Foundation
import simd

enum Cars {
  struct Proto { var name: String; var L: Float; var W: Float; var WB: Float; var suv: Bool }
  static let protos: [Proto] = [
    Proto(name: "compact", L: 3.595, W: 1.595, WB: 2.40, suv: false),
    Proto(name: "sedan", L: 4.65, W: 1.825, WB: 2.72, suv: false),
    Proto(name: "large", L: 5.035, W: 1.88, WB: 2.895, suv: false),
    Proto(name: "suv", L: 4.63, W: 1.865, WB: 2.755, suv: true),
    Proto(name: "suv_l", L: 4.81, W: 1.90, WB: 2.815, suv: true),
  ]

  // glb 재질 이름 -> 엔진 재질 (값은 어림, 근거는 위 머리말 / tools/cars_blender.py)
  static func mat(_ n: String, metallicPaint: Bool = true) -> Material {
    var m = Material(); m.flags = MatFlag.double
    func set(_ c: SIMD3<Float>, _ r: Float, _ mt: Float = 0, _ f: UInt32 = 0) { m.baseColor = SIMD4(c, 1); m.rough = r; m.metal = mt; m.flags |= f }
    switch n {
    case "paint": if metallicPaint { set(SIMD3(1, 1, 1), 0.38, 0.45, MatFlagX.coat) } else { set(SIMD3(1, 1, 1), 0.45, 0, MatFlagX.coat) }
    case "glass_front": set(SIMD3(0.03, 0.032, 0.034), 0.02, 0, MatFlagX.window)
    case "glass_side", "glass_rear": set(SIMD3(0.012, 0.013, 0.014), 0.02, 0, MatFlagX.window)   // 짙은 선팅 (한국 흔함)
    case "frit": set(SIMD3(repeating: 0.015), 0.3)
    case "cowl": set(SIMD3(repeating: 0.025), 0.6)
    case "trim_black": set(SIMD3(repeating: 0.01), 0.3, 0, MatFlagX.coat)   // 피아노 블랙 (코팅)
    case "plastic_black": set(SIMD3(0.03, 0.03, 0.031), 0.65)
    case "chrome": set(SIMD3(0.8, 0.8, 0.8), 0.06, 1)
    case "grille": set(SIMD3(0.035, 0.035, 0.038), 0.35, 0.4)
    case "grille_back", "liner", "seam": set(SIMD3(repeating: 0.008), 0.9)
    case "rubber": set(SIMD3(repeating: 0.03), 0.85)
    case "rim": set(SIMD3(0.6, 0.6, 0.62), 0.35, 0.6, MatFlagX.coat)   // 은색 칠 알로이 (코팅)
    case "rim_dark": set(SIMD3(0.1, 0.1, 0.11), 0.35, 0.6, MatFlagX.coat)
    case "rim_inner": set(SIMD3(repeating: 0.06), 0.6, 0.3)
    case "brake": set(SIMD3(repeating: 0.28), 0.5, 1)
    case "caliper": set(SIMD3(repeating: 0.04), 0.5)
    case "lamp_head": set(SIMD3(0.7, 0.71, 0.73), 0.25, 1, MatFlagX.coat)   // 투명 렌즈 (코팅) 아래 반사경
    case "lamp_drl": set(SIMD3(repeating: 0.7), 0.3, 0, MatFlagX.coat)
    case "lamp_amber": set(SIMD3(0.45, 0.18, 0.02), 0.2, 0, MatFlagX.coat)
    case "lamp_tail": set(SIMD3(0.25, 0.008, 0.01), 0.2, 0, MatFlagX.coat)
    case "plate": set(SIMD3(0.72, 0.72, 0.70), 0.35)
    case "plate_text": set(SIMD3(repeating: 0.015), 0.5)
    case "mirror_glass": set(SIMD3(0.8, 0.8, 0.82), 0.02, 1)
    case "under": set(SIMD3(repeating: 0.03), 0.9)
    default: set(SIMD3(repeating: 0.05), 0.6)
    }
    return m
  }

  // glb -> (칠 형상, 나머지 형상 + 재질 목록)
  static func geos(_ B: MeshBuilder, _ m: GLBModels.Model) -> (paint: Int, rest: Int, restMats: [Material])? {
    var PP = [SIMD3<Float>](), PN = [SIMD3<Float>](), PI = [UInt32]()
    var RP = [SIMD3<Float>](), RN = [SIMD3<Float>](), RI = [[UInt32]](repeating: [], count: m.mats.count)
    for p in m.prims {
      if m.mats[p.mat].name == "paint" { let s = UInt32(PP.count); PP += p.P; PN += p.N; PI += p.I.map { $0 + s } }
      else { let s = UInt32(RP.count); RP += p.P; RN += p.N; RI[p.mat] += p.I.map { $0 + s } }
    }
    guard !PI.isEmpty else { return nil }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)](), mats = [Material]()
    for (i, idx) in RI.enumerated() where !idx.isEmpty { gr.append((flat.count, idx.count, mats.count)); flat += idx; mats.append(mat(m.mats[i].name)) }
    let pg = B.addGeo(positions: PP, normals: PN, indices: PI, groups: [(0, PI.count, 0)])
    let rg = B.addGeo(positions: RP, normals: RN, indices: flat, groups: gr)
    return (pg, rg, mats)
  }

  static func add(_ B: MeshBuilder, root: URL, G: GroundInfo) -> Int {
    guard let d = try? Data(contentsOf: root.appendingPathComponent("data/cars.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let C = J["cars"] as? [[String: Any]] else { return 0 }
    var g0 = [(paint: Int, rest: Int, restMats: [Material])?](), g1 = [(paint: Int, rest: Int, restMats: [Material])?]()
    for p in protos {
      let u0 = root.appendingPathComponent("data/cars/\(p.name)_l0.glb"), u1 = root.appendingPathComponent("data/cars/\(p.name)_l1.glb")
      g0.append(GLBModels.load(u0).flatMap { geos(B, $0) })
      g1.append(World.useTreeProxy ? GLBModels.load(u1).flatMap { geos(B, $0) } : nil)
      if g0.last! == nil { log("차 원형 glb 없음 \(u0.path) (tools/cars_blender.py 로 만듦)") }
    }
    let K = protos.count
    var X = [[simd_float4x4]](repeating: [], count: K), T = [[UInt32]](repeating: [], count: K), metal = [[Bool]](repeating: [], count: K)
    var rng = SplitMix(s: 4711), n = 0
    for c in C {
      guard let x = c["x"] as? Double, let z = c["z"] as? Double, let yaw = c["yaw"] as? Double, let len = c["len"] as? Double, let wid = c["wid"] as? Double, let col = c["col"] as? [Double] else { continue }
      let lf = Float(len), wf = Float(wid)
      let isSUV = lf < 4.15 ? false : (wf > 1.86 || rng.f() < 0.3)
      var k = 0
      if lf >= 4.15 { k = (1..<K).filter { protos[$0].suv == isSUV }.min { abs(log(lf / protos[$0].L)) < abs(log(lf / protos[$1].L)) }! }
      let p = protos[k]
      guard g0[k] != nil else { continue }
      let sx = min(max(lf / p.L, 0.94), 1.06), sz = min(max(wf / p.W, 0.95), 1.05)
      // 앉히기 (11-19 점검: 비탈 / 연석에 반쯤 걸쳐 묻히거나 뜸): 네 바퀴 자리 땅 높이로 기울기 (앞뒤 / 옆) 를 맞추고,
      //  바퀴 자리 높이 차가 0.35 m 넘거나 잔디 / 숲 / 화단 위면 정사 검출이 틀린 것으로 보고 뺌 (어림). 바퀴 자리 = 원형 축간 / 바퀴 간격
      let ang = -Float(yaw) + (rng.f() < 0.5 ? 0 : .pi)
      let fwd = SIMD2<Float>(cos(ang), -sin(ang)), side = SIMD2<Float>(sin(ang), cos(ang))
      let hx = p.WB / 2 * sx, hz = (p.W / 2 - 0.15) * sz, c0 = SIMD2(Float(x), Float(z))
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
      M = M * simd_float4x4(diagonal: SIMD4(sx, sx, sz, 1)); M.columns.3 = SIMD4(Float(x), y, Float(z), 1)   // 높이 배율 = 길이 배율 (바퀴가 둥글게)
      X[k].append(M)
      // 정사 지붕 색 -> 흔한 차 칠 (짝 r32: 정사 색 그대로는 그늘 / 아스팔트가 섞여 모두 흙갈색). 밝기 / 색조로 흰 / 은 / 짙은 회 / 검정, 색조 뚜렷하면 빨강 / 파랑 (어림)
      let o = SIMD3<Float>(Float(col[0]), Float(col[1]), Float(col[2])), lum = 0.2126 * o.x + 0.7152 * o.y + 0.0722 * o.z
      let mx = max(o.x, o.y, o.z), mn = min(o.x, o.y, o.z), sat = (mx - mn) / max(mx, 1e-3)
      var cc: SIMD3<Float>, met = true
      if sat > 0.35 && o.x > o.y * 1.4 { cc = SIMD3(0.35, 0.03, 0.03) }
      else if sat > 0.3 && o.z > o.x * 1.3 { cc = SIMD3(0.03, 0.07, 0.2) }
      else if lum > 0.3 { met = rng.f() < 0.45; cc = met ? SIMD3(0.62, 0.63, 0.64) : SIMD3(0.74, 0.74, 0.72) }   // 흰 (솔리드 / 펄) 또는 은 (메탈릭)
      else if lum > 0.17 { cc = SIMD3(0.36, 0.37, 0.38) }
      else if lum > 0.08 { cc = SIMD3(0.11, 0.115, 0.12) }
      else { cc = SIMD3(repeating: 0.022); met = rng.f() < 0.5 }
      cc *= rng.r(0.92, 1.06)
      T[k].append(packColor(cc)); metal[k].append(met); n += 1
    }
    for k in 0..<K where !X[k].isEmpty {
      guard let g = g0[k] else { continue }
      let nm = protos[k].name
      for met in [true, false] {
        let idx = X[k].indices.filter { metal[k][$0] == met }
        if idx.isEmpty { continue }
        B.objs.append(ObjRec(geo: g.paint, xforms: idx.map { X[k][$0] }, tints: idx.map { T[k][$0] }, mats: [mat("paint", metallicPaint: met)], name: "car|\(nm) paint \(met ? "metal" : "solid")"))
      }
      B.objs.append(ObjRec(geo: g.rest, xforms: X[k], tints: [], mats: g.restMats, name: "car|\(nm) parts"))
      if let h = g1[k] {   // 간접광 대용 (l1)
        B.objs.append(ObjRec(geo: h.paint, xforms: X[k], tints: T[k], mats: [mat("paint")], name: "carproxy|\(nm) paint"))
        B.objs.append(ObjRec(geo: h.rest, xforms: X[k], tints: [], mats: h.restMats, name: "carproxy|\(nm) parts"))
      }
    }
    return n
  }
}
