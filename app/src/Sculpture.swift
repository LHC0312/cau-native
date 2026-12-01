// 잔디 위 강철 관 조형물 (data/sculpture_*.json): 꼭짓점 + 잇는 관 (8 각 원통) + 마디 공. 11-19 하늘·유리 세션 (Precise.add 끝에서 부름)
import Foundation
import simd

enum Sculpture {
  static func add(_ B: MeshBuilder, root: URL, tex: TextureLib) -> Int {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("data").path) else { return 0 }
    var n = 0
    for f in files where f.hasPrefix("sculpture_") && f.hasSuffix(".json") {
      guard let d = try? Data(contentsOf: root.appendingPathComponent("data/" + f)), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let nodes = J["nodes"] as? [String: [Double]], let edges = J["edges"] as? [[String]] else { continue }
      let r = Float(J["radius"] as? Double ?? 0.0225)
      func V(_ k: String) -> SIMD3<Float>? { guard let a = nodes[k] else { return nil }; return SIMD3(Float(a[0]), Float(a[1]), Float(a[2])) }
      var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32]()
      let seg = 8
      for e in edges {
        guard e.count == 2, let a = V(e[0]), let b = V(e[1]) else { continue }
        let ax = normalize(b - a); let up: SIMD3<Float> = abs(ax.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        let u = normalize(cross(ax, up)), w = cross(ax, u)
        let base = UInt32(P.count)
        for i in 0..<seg {
          let t = Float(i) / Float(seg) * 2 * .pi; let dir = u * cos(t) + w * sin(t)
          P.append(a + dir * r); N.append(dir); P.append(b + dir * r); N.append(dir)
        }
        for i in 0..<seg { let i0 = base + UInt32(i * 2), i1 = base + UInt32(((i + 1) % seg) * 2); I += [i0, i1, i0 + 1, i1, i1 + 1, i0 + 1] }
      }
      for (_, a) in nodes {   // 마디: 작은 8 면체
        let c = SIMD3(Float(a[0]), Float(a[1]), Float(a[2])), s = r * 2.2
        let vs: [SIMD3<Float>] = [SIMD3(s, 0, 0), SIMD3(-s, 0, 0), SIMD3(0, s, 0), SIMD3(0, -s, 0), SIMD3(0, 0, s), SIMD3(0, 0, -s)]
        let base = UInt32(P.count); for v in vs { P.append(c + v); N.append(normalize(v)) }
        for (x, y, z) in [(0, 2, 4), (4, 2, 1), (1, 2, 5), (5, 2, 0), (4, 3, 0), (1, 3, 4), (5, 3, 1), (0, 3, 5)] { I += [base + UInt32(x), base + UInt32(y), base + UInt32(z)] }
      }
      var pP = [SIMD3<Float>](), pN = [SIMD3<Float>](), pI = [UInt32](); var pcol = SIMD3<Float>(0.33, 0.33, 0.32)
      for po in (J["posts"] as? [[String: Any]]) ?? [] {   // 둥근 기둥 (환기통 등): 16 각 원통 + 윗면
        let x = Float(po["x"] as! Double), z = Float(po["z"] as! Double), y0 = Float(po["y0"] as! Double), h = Float(po["h"] as! Double), pr = Float(po["r"] as! Double)
        if let c = po["color"] as? [Double] { pcol = SIMD3(Float(c[0]), Float(c[1]), Float(c[2])) }
        let base = UInt32(pP.count), sg = 16
        for i in 0..<sg { let t = Float(i) / Float(sg) * 2 * .pi; let dir = SIMD3<Float>(cos(t), 0, sin(t)); pP.append(SIMD3(x, y0 - 0.05, z) + dir * pr); pN.append(dir); pP.append(SIMD3(x, y0 + h, z) + dir * pr); pN.append(dir) }
        for i in 0..<sg { let i0 = base + UInt32(i * 2), i1 = base + UInt32(((i + 1) % sg) * 2); pI += [i0, i0 + 1, i1, i1, i0 + 1, i1 + 1] }
        let cTop = UInt32(pP.count); pP.append(SIMD3(x, y0 + h, z)); pN.append(SIMD3(0, 1, 0))
        for i in 0..<sg { pI += [cTop, base + UInt32(((i + 1) % sg) * 2 + 1), base + UInt32(i * 2 + 1)] }
      }
      if !pI.isEmpty {
        let pg = B.addGeo(positions: pP, normals: pN, indices: pI, groups: [(0, pI.count, 0)])
        var pm = Material(); pm.baseColor = SIMD4(pcol, 1); pm.rough = 0.6; pm.flags = MatFlag.double; pm.texBase = tex.index("concrete")
        B.objs.append(ObjRec(geo: pg, xforms: [matrix_identity_float4x4], tints: [], mats: [pm], name: "posts|" + f))
      }
      if I.isEmpty { continue }
      let g = B.addGeo(positions: P, normals: N, indices: I, groups: [(0, I.count, 0)])
      var m = Material(); m.baseColor = SIMD4(0.62, 0.62, 0.6, 1); m.metal = 1; m.rough = 0.3; m.flags = MatFlag.double; m.texBase = tex.index("metal")
      B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: [m], name: "sculpture|" + f)); n += 1
    }
    return n
  }
}
