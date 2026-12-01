// 옛 앱 (sites/310) 의 자체 제작 모델 (glb) 을 그대로 읽어 세움: 에스컬레이터 (tools/esc_build.py) + 유리 덮개 (tools/canopy_build.py).
//  두 생성기는 VR / 드론으로 잰 자리 + surround_rules.json (값마다 근거) 로 만든 기하라 구조를 다시 짜지 않고 씀 (사용자 11-19: "에스컬레이터 덮개는 원래 앱이 훨씬 자세했는데").
//  자리 = surround_layer/escalators.json: 덮개 = origin + 회전 atan2(dir.x, dir.z) + mirror (x 뒤집기), 에스컬레이터 = lo + 회전 atan2(hi - lo) (main.js 와 같음).
//  glb 읽기: JSON 덩이 + BIN 덩이, 노드 TRS / matrix, POSITION / NORMAL / 색인 (u16 / u32), 재질 pbrMetallicRoughness 인수.
import Foundation
import simd
import CoreGraphics
import ImageIO

enum GLBModels {
  struct Prim { var P: [SIMD3<Float>]; var N: [SIMD3<Float>]; var I: [UInt32]; var mat: Int }
  struct Model { var prims: [Prim]; var mats: [(name: String, color: SIMD4<Float>, rough: Float, metal: Float)] }

  static func load(_ url: URL) -> Model? {
    guard let d = try? Data(contentsOf: url), d.count > 20 else { return nil }
    func u32(_ o: Int) -> UInt32 { d.subdata(in: o..<(o + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
    guard u32(0) == 0x46546C67 else { return nil }
    var off = 12, json: [String: Any]? = nil, bin = Data()
    while off + 8 <= d.count {
      let len = Int(u32(off)), typ = u32(off + 4), body = d.subdata(in: (off + 8)..<min(d.count, off + 8 + len))
      if typ == 0x4E4F534A { json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] } else if typ == 0x004E4942 { bin = body }
      off += 8 + len
    }
    guard let J = json else { return nil }
    let acc = J["accessors"] as? [[String: Any]] ?? [], bvs = J["bufferViews"] as? [[String: Any]] ?? []
    func floats(_ ai: Int, _ comps: Int) -> [Float] {
      let a = acc[ai], bv = bvs[a["bufferView"] as? Int ?? 0], cnt = a["count"] as! Int
      let base = (bv["byteOffset"] as? Int ?? 0) + (a["byteOffset"] as? Int ?? 0), stride = bv["byteStride"] as? Int ?? comps * 4
      var out = [Float](); out.reserveCapacity(cnt * comps)
      bin.withUnsafeBytes { r in for i in 0..<cnt { for c in 0..<comps { out.append(r.loadUnaligned(fromByteOffset: base + i * stride + c * 4, as: Float.self)) } } }
      return out
    }
    func ints(_ ai: Int) -> [UInt32] {
      let a = acc[ai], bv = bvs[a["bufferView"] as? Int ?? 0], cnt = a["count"] as! Int, ct = a["componentType"] as! Int
      let base = (bv["byteOffset"] as? Int ?? 0) + (a["byteOffset"] as? Int ?? 0)
      var out = [UInt32](); out.reserveCapacity(cnt)
      bin.withUnsafeBytes { r in for i in 0..<cnt {
        switch ct { case 5121: out.append(UInt32(r.load(fromByteOffset: base + i, as: UInt8.self)))
        case 5123: out.append(UInt32(r.loadUnaligned(fromByteOffset: base + i * 2, as: UInt16.self)))
        default: out.append(r.loadUnaligned(fromByteOffset: base + i * 4, as: UInt32.self)) }
      } }
      return out
    }
    var mats = [(name: String, color: SIMD4<Float>, rough: Float, metal: Float)]()
    // 11-21: 결 그림 (baseColorTexture, glb 안 png / jpg) 이 있는 재질은 그림 평균색 (sRGB -> 선형) x 인수. 옛날엔 인수가 없어 0.8 흰색이 됐음 (props 의자 나무 등)
    func texAvg(_ ti: Int) -> SIMD3<Float>? {
      guard let T = J["textures"] as? [[String: Any]], ti < T.count, let si = T[ti]["source"] as? Int, let IM = J["images"] as? [[String: Any]], si < IM.count,
            let bvi = IM[si]["bufferView"] as? Int, bvi < bvs.count else { return nil }
      let bv = bvs[bvi], o = bv["byteOffset"] as? Int ?? 0, l = bv["byteLength"] as? Int ?? 0
      guard o + l <= bin.count, let src = CGImageSourceCreateWithData(bin.subdata(in: o..<(o + l)) as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
      let w = 16, h = 16; var px = [UInt8](repeating: 0, count: w * h * 4)
      guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
      ctx.interpolationQuality = .medium; ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
      var s = SIMD3<Float>(0, 0, 0)
      func lin(_ v: UInt8) -> Float { let c = Float(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
      for i in 0..<(w * h) { s += SIMD3(lin(px[i * 4]), lin(px[i * 4 + 1]), lin(px[i * 4 + 2])) }
      return s / Float(w * h)
    }
    for m in J["materials"] as? [[String: Any]] ?? [] {
      let pb = m["pbrMetallicRoughness"] as? [String: Any] ?? [:], c0 = pb["baseColorFactor"] as? [Double]
      var c = c0 ?? [0.8, 0.8, 0.8, 1]
      if let bt = pb["baseColorTexture"] as? [String: Any], let ti = bt["index"] as? Int, let a = texAvg(ti) {
        let f = c0 ?? [1, 1, 1, 1]; c = [Double(a.x) * f[0], Double(a.y) * f[1], Double(a.z) * f[2], f.count > 3 ? f[3] : 1]
      }
      mats.append((m["name"] as? String ?? "", SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), Float(c.count > 3 ? c[3] : 1)), Float(pb["roughnessFactor"] as? Double ?? 0.5), Float(pb["metallicFactor"] as? Double ?? 0)))
    }
    if mats.isEmpty { mats.append(("default", SIMD4(0.6, 0.6, 0.6, 1), 0.6, 0)) }
    let nodes = J["nodes"] as? [[String: Any]] ?? [], meshes = J["meshes"] as? [[String: Any]] ?? []
    func local(_ n: [String: Any]) -> simd_float4x4 {
      if let m = n["matrix"] as? [Double], m.count == 16 { return simd_float4x4(columns: (SIMD4(Float(m[0]), Float(m[1]), Float(m[2]), Float(m[3])), SIMD4(Float(m[4]), Float(m[5]), Float(m[6]), Float(m[7])), SIMD4(Float(m[8]), Float(m[9]), Float(m[10]), Float(m[11])), SIMD4(Float(m[12]), Float(m[13]), Float(m[14]), Float(m[15])))) }
      let t = n["translation"] as? [Double] ?? [0, 0, 0], r = n["rotation"] as? [Double] ?? [0, 0, 0, 1], s = n["scale"] as? [Double] ?? [1, 1, 1]
      var M = simd_float4x4(simd_quatf(ix: Float(r[0]), iy: Float(r[1]), iz: Float(r[2]), r: Float(r[3])))
      M = M * simd_float4x4(diagonal: SIMD4(Float(s[0]), Float(s[1]), Float(s[2]), 1)); M.columns.3 = SIMD4(Float(t[0]), Float(t[1]), Float(t[2]), 1)
      return M
    }
    var prims = [Prim]()
    func visit(_ ni: Int, _ parent: simd_float4x4) {
      let n = nodes[ni], M = parent * local(n)
      if let mi = n["mesh"] as? Int {
        let nm = simd_float3x3(SIMD3(M.columns.0.x, M.columns.0.y, M.columns.0.z), SIMD3(M.columns.1.x, M.columns.1.y, M.columns.1.z), SIMD3(M.columns.2.x, M.columns.2.y, M.columns.2.z)).inverse.transpose
        for p in meshes[mi]["primitives"] as? [[String: Any]] ?? [] {
          guard let at = p["attributes"] as? [String: Int], let pa = at["POSITION"] else { continue }
          let pf = floats(pa, 3); var P = [SIMD3<Float>](), N = [SIMD3<Float>]()
          for i in 0..<(pf.count / 3) { let v = M * SIMD4(pf[i * 3], pf[i * 3 + 1], pf[i * 3 + 2], 1); P.append(SIMD3(v.x, v.y, v.z)) }
          if let na = at["NORMAL"] { let nf = floats(na, 3); for i in 0..<(nf.count / 3) { N.append(normalize(nm * SIMD3(nf[i * 3], nf[i * 3 + 1], nf[i * 3 + 2]))) } }
          let I = (p["indices"] as? Int).map { ints($0) } ?? (0..<UInt32(P.count)).map { $0 }
          if N.count != P.count { N = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: P.count) }
          prims.append(Prim(P: P, N: N, I: I, mat: min(p["material"] as? Int ?? 0, mats.count - 1)))
        }
      }
      for c in n["children"] as? [Int] ?? [] { visit(c, M) }
    }
    let scene = (J["scenes"] as? [[String: Any]])?[J["scene"] as? Int ?? 0]
    for r in scene?["nodes"] as? [Int] ?? Array(nodes.indices) { visit(r, matrix_identity_float4x4) }
    return Model(prims: prims, mats: mats)
  }

  // 맵 틀로 옮겨 하나의 물체로 (재질별 묶음)
  static var matFix = [String: [String: [Double]]]()   // data/surround_skip.json "glb_mat": 모델 -> 재질 이름 -> 색 (선형)
  static func place(_ B: MeshBuilder, _ m: Model, _ T: simd_float4x4, name: String, tex: TextureLib) {
    let key = String(name.split(separator: "|").last ?? "")
    let nm = simd_float3x3(SIMD3(T.columns.0.x, T.columns.0.y, T.columns.0.z), SIMD3(T.columns.1.x, T.columns.1.y, T.columns.1.z), SIMD3(T.columns.2.x, T.columns.2.y, T.columns.2.z)).inverse.transpose
    let flip = simd_determinant(T) < 0
    var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [[UInt32]](repeating: [], count: m.mats.count)
    for p in m.prims {
      let s = UInt32(P.count)
      for v in p.P { let w = T * SIMD4(v, 1); P.append(SIMD3(w.x, w.y, w.z)) }
      for n in p.N { N.append(normalize(nm * n)) }
      var k = 0
      while k + 2 < p.I.count { if flip { I[p.mat] += [s + p.I[k], s + p.I[k + 2], s + p.I[k + 1]] } else { I[p.mat] += [s + p.I[k], s + p.I[k + 1], s + p.I[k + 2]] }; k += 3 }
    }
    var flat = [UInt32](), gr = [(start: Int, count: Int, mat: Int)](), mats = [Material]()
    for (i, idx) in I.enumerated() where !idx.isEmpty {
      let q = m.mats[i]; var mt = Material(); mt.flags = MatFlag.double
      if q.name.contains("glass") {   // 얇은 유리 (둘레 층 유리와 같은 식)
        mt.baseColor = SIMD4(0.85, 0.9, 0.9, 1); mt.rough = 0.02; mt.transmission = 0.88; mt.ior = 1.5; mt.flags = MatFlag.glass | MatFlag.double
      } else {
        mt.baseColor = SIMD4(q.color.x, q.color.y, q.color.z, 1); mt.rough = q.rough; mt.metal = q.metal
        if let c = matFix[key]?[q.name], c.count >= 3 { mt.baseColor = SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), 1) }
        if q.name == "steel" || q.name.hasPrefix("ss_") { mt.metal = 1; mt.rough = 0.22; mt.baseColor = SIMD4(0.62, 0.62, 0.6, 1) }   // 11-22: 스테인리스 (볼라드 몸통). glb 인수가 metallic 없음이라 회색 칠로 보였음
        if q.name.contains("granite") { mt.texBase = tex.index("granite") } else if mt.metal > 0.2 && mt.metal < 0.99 { mt.texBase = tex.index("metal") }
      }
      gr.append((flat.count, idx.count, mats.count)); flat += idx; mats.append(mt)
    }
    guard !flat.isEmpty else { return }
    let g = B.addGeo(positions: P, normals: N, indices: flat, groups: gr)
    B.objs.append(ObjRec(geo: g, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: name))
  }

  static func add(_ B: MeshBuilder, tex: TextureLib) -> Int {
    let S = CG_ROOT + "/sites/310/live/site"
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: S + "/surround_layer/escalators.json")), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return 0 }
    var cache = [String: Model](), n = 0
    if let sd = try? Data(contentsOf: URL(fileURLWithPath: CG_ROOT + "/native/data/surround_skip.json")), let SJ = try? JSONSerialization.jsonObject(with: sd) as? [String: Any], let G = SJ["glb_mat"] as? [String: Any] {
      for (k, v0) in G { guard let v = v0 as? [String: Any] else { continue }; var mm = [String: [Double]](); for (mk, c) in v { if let a = c as? [Double] { mm[mk] = a } }; matFix[k] = mm }
    }
    func model(_ k: String) -> Model? { if let m = cache[k] { return m }; let m = load(URL(fileURLWithPath: S + "/models/escalator/\(k).glb")); cache[k] = m; return m }
    func xf(_ o: [Double], _ ang: Float, _ mirror: Bool) -> simd_float4x4 {
      // three.js rotation.y = ang: 모델 +z -> (sin, cos), 모델 +x -> (cos, -sin)
      var M = simd_float4x4(simd_quatf(angle: ang, axis: SIMD3(0, 1, 0)))
      if mirror { M = M * simd_float4x4(diagonal: SIMD4(-1, 1, 1, 1)) }
      M.columns.3 = SIMD4(Float(o[0]), Float(o[1]), Float(o[2]), 1); return M
    }
    for e in J["items"] as? [[String: Any]] ?? [] {
      guard let k = e["model"] as? String, let lo = e["lo"] as? [Double], let hi = e["hi"] as? [Double], let m = model(k) else { continue }
      place(B, m, xf(lo, atan2(Float(hi[0] - lo[0]), Float(hi[2] - lo[2])), false), name: "esc|\(k)", tex: tex); n += 1
    }
    for c in J["canopies"] as? [[String: Any]] ?? [] {
      guard let k = c["model"] as? String, let o = c["origin"] as? [Double], let dr = c["dir"] as? [Double], let m = model(k) else { continue }
      place(B, m, xf(o, atan2(Float(dr[0]), Float(dr[1])), c["mirror"] as? Bool ?? false), name: "canopy|\(k)", tex: tex); n += 1
    }
    return n
  }
}
