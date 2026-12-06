// 세계: (1) MeshBuilder 에 형상 / 물체를 모음 (웹 내보내기 + 엔진 생성물: 나무 등) → (2) GPU 버퍼 + 가속 구조 (BLAS / TLAS)
import Foundation
import Metal
import simd

struct GeoRec { var vertexBase: Int; var groups: [(indexOffset: Int, count: Int, mat: Int)]; var hasN: Bool }
struct ObjRec { var geo: Int; var xforms: [simd_float4x4]; var tints: [UInt32]; var mats: [Material]; var name: String; var tintMode: UInt32 = 1; var flagsX: [UInt32] = [] }   // flagsX: 인스턴스마다 더 붙일 깃발 (bit2 + 위 24 비트 = 여름 잎색 배율, Forest)

final class MeshBuilder {
  var pos = [Float](), attrs = [VAttr](), idx = [UInt32]()
  var geos = [GeoRec]()
  var objs = [ObjRec]()
  init() { pos.reserveCapacity(1 << 24); attrs.reserveCapacity(1 << 22); idx.reserveCapacity(1 << 24) }
  // 꼭짓점 / 색인 (지역 색인) 을 붙이고 형상 번호를 돌려줌. groups 의 indexOffset 은 이 형상 안 색인 위치
  func addGeo(positions: [SIMD3<Float>], normals: [SIMD3<Float>]?, uvs: [SIMD2<Float>]? = nil, colors: [UInt32]? = nil, indices: [UInt32], groups: [(start: Int, count: Int, mat: Int)]) -> Int {
    let vb = pos.count / 3, ib = idx.count
    for (i, p) in positions.enumerated() {
      pos.append(p.x); pos.append(p.y); pos.append(p.z)
      attrs.append(VAttr(nrm: normals.map { octEncode($0[i]) } ?? 0, uv: uvs?[i] ?? .zero, col: colors?[i] ?? 0xFFFFFFFF, rough: 52000, metal: 0))
    }
    idx.append(contentsOf: indices)
    geos.append(GeoRec(vertexBase: vb, groups: groups.map { (indexOffset: ib + $0.start, count: $0.count, mat: $0.mat) }, hasN: normals != nil))
    return geos.count - 1
  }
}

final class World {
  let device: MTLDevice
  var posBuf: MTLBuffer!, attrBuf: MTLBuffer!, idxBuf: MTLBuffer!
  var subBuf: MTLBuffer!, instBuf: MTLBuffer!, matBuf: MTLBuffer!
  var heap: MTLHeap?   // nil = 압축한 BLAS 를 따로 둠 (8 GB Mac), useBLAS 로 씀
  func useBLAS(_ e: MTLComputeCommandEncoder) { if let h = heap { e.useHeap(h) } else { e.useResources(blas, usage: .read) } }
  var memInfo = ""   // GPU MB 가 큰 물체 갈래
  var gpuBytes = 0
  var blas: [MTLAccelerationStructure] = []
  var tlas: MTLAccelerationStructure!
  var instanceCount = 0
  var cams: [String: (p: SIMD3<Float>, q: simd_quatf, fov: Float)] = [:]
  var origin = SIMD2<Float>(0, 0)   // 맵 틀 → 사이트 틀: (x - cx, z - cz)
  var stats = ""
  var proxyInfo = ""
  var upTimes = ""
  // 12-04 래스터 길 (Raster.swift): 경로 추적 대신 래스터로 그릴 때. 세계 짓기 전에 정함 (main --raster / 설정)
  static var raster = false
  var rmeta: RasterMeta?          // 물체별 인스턴스 범위, 칸 (큰 형상), 식물 LOD
  var xfBuf: MTLBuffer!           // 모든 인스턴스 물체 -> 세계 (RawInstance 배치, 래스터 꼭짓점 셰이더가 읽음)
  var subCount = 0
  // 12-06 안정 ID (StableID.swift): 인스턴스 -> ID / 물체, ID -> 인스턴스
  var objNode = [String]()   // 12-06 물체 차례 -> 만든 세계 나무 마디 (WorldGraph)
  var instIDs = [UInt64](), instObj = [Int32](), idToInst = [UInt64: Int](), objNames = [String](), instXf = [simd_float4x4](), dependents = [Int: [Int]]()
  // 12-06 움직이는 인스턴스 (Scene.swift): TLAS 인스턴스 버퍼 / 서술 / 인스턴스 -> TLAS 칸 (래스터는 충돌용만이라 -1 있음)
  var prevXfBuf: MTLBuffer?, movedThis = Set<Int>(), movedLast = Set<Int>()
  var tlInstBuf: MTLBuffer?, tlDesc: MTLInstanceAccelerationStructureDescriptor?, tlScratch: MTLBuffer?, instToTL = [Int32](), dynamicDirty = false, dynRebuilds = 0
  var physSrc: CollisionSrc?   /* 12-06 물리 (app/physics/Physics.swift): 충돌 형상 원본 (형상 꼭짓점 / 색인 범위, 물체 -> 형상) */

  init(device: MTLDevice, dir: URL, queue: MTLCommandQueue, extra: (MeshBuilder, World) throws -> Void) throws {
    self.device = device
    let t0 = Date()
    let B = MeshBuilder()
    if FileManager.default.fileExists(atPath: dir.appendingPathComponent("world.json").path) { try loadWeb(dir: dir, into: B) }
    let tWeb = Date().timeIntervalSince(t0)
    try extra(B, self)
    log(String(format: "메모리: 세계 짓기 끝 %.2f GB", footGB()))
    try upload(B, queue: queue)
    stats += String(format: ", 웹 읽기 %.1f s, 전체 %.1f s", tWeb, Date().timeIntervalSince(t0))
  }

  func loadWeb(dir: URL, into B: MeshBuilder) throws {
    let jdata = try Data(contentsOf: dir.appendingPathComponent("world.json"))
    let bin = try Data(contentsOf: dir.appendingPathComponent("world.bin"), options: .alwaysMapped)
    guard let J = try JSONSerialization.jsonObject(with: jdata) as? [String: Any],
          let geos = J["geos"] as? [[String: Any]], let objs = J["objs"] as? [[String: Any]] else { throw NSError(domain: "world", code: 1) }
    if let o = J["origin_cx_cz"] as? [Double] { origin = SIMD2(Float(o[0]), Float(o[1])) }
    if let C = J["cams"] as? [String: [String: Any]] {
      for (k, v) in C { if let p = v["p"] as? [Double], let q = v["q"] as? [Double], let f = v["fov"] as? Double {
        cams[k] = (SIMD3(Float(p[0]), Float(p[1]), Float(p[2])), simd_quatf(ix: Float(q[0]), iy: Float(q[1]), iz: Float(q[2]), r: Float(q[3])), Float(f)) } }
    }
    func floats(_ a: [String: Any]?) -> (UnsafePointer<Float>, Int, Int)? {
      guard let a = a, let off = a["off"] as? Int, let n = a["n"] as? Int, let k = a["k"] as? Int else { return nil }
      return (bin.withUnsafeBytes { $0.baseAddress!.advanced(by: off).assumingMemoryBound(to: Float.self) }, n, k)
    }
    var geoMap = [Int](repeating: -1, count: geos.count)
    var geoFlags = [(vcol: Bool, vrm: Bool)](repeating: (false, false), count: geos.count)
    for (gi, g) in geos.enumerated() {
      let A = g["attrs"] as? [String: Any] ?? [:]
      guard let P = floats(A["position"] as? [String: Any]) else { continue }
      let N = floats(A["normal"] as? [String: Any]), UV = floats(A["uv"] as? [String: Any])
      let COL = floats(A["mcol"] as? [String: Any]) ?? floats(A["color"] as? [String: Any])
      let RM = floats(A["mrm"] as? [String: Any])
      let vb = B.pos.count / 3, n = P.1
      for i in 0..<n {
        B.pos.append(P.0[i * P.2]); B.pos.append(P.0[i * P.2 + 1]); B.pos.append(P.0[i * P.2 + 2])
        var nn: UInt32 = 0
        if let N = N { nn = octEncode(SIMD3(N.0[i * N.2], N.0[i * N.2 + 1], N.0[i * N.2 + 2])) }
        var uv = SIMD2<Float>(0, 0); if let U = UV { uv = SIMD2(U.0[i * U.2], U.0[i * U.2 + 1]) }
        var col: UInt32 = 0xFFFFFFFF; if let C = COL { col = packColor(SIMD3(C.0[i * C.2], C.0[i * C.2 + 1], C.0[i * C.2 + 2])) }
        var r: UInt16 = 52000, m: UInt16 = 0
        if let R = RM { r = UInt16(max(0, min(1, R.0[i * R.2])) * 65535); m = R.2 > 1 ? UInt16(max(0, min(1, R.0[i * R.2 + 1])) * 65535) : 0 }
        B.attrs.append(VAttr(nrm: nn, uv: uv, col: col, rough: r, metal: m))
      }
      let ib = B.idx.count
      var count = 0
      if let I = g["index"] as? [String: Any], let off = I["off"] as? Int, let ic = I["n"] as? Int {
        bin.withUnsafeBytes { raw in let p = raw.baseAddress!.advanced(by: off).assumingMemoryBound(to: UInt32.self); B.idx.append(contentsOf: UnsafeBufferPointer(start: p, count: ic)) }
        count = ic
      } else { for i in 0..<n { B.idx.append(UInt32(i)) }; count = n }
      count -= count % 3
      var groups: [(Int, Int, Int)] = []
      let dr = g["drawRange"] as? [Any] ?? []
      let dStart = (dr.first as? Double).map { Int($0) } ?? 0
      let dCount = (dr.count > 1 ? (dr[1] as? Double) : nil).flatMap { $0.isFinite ? Int($0) : nil } ?? count
      if let G = g["groups"] as? [[Any]], !G.isEmpty {
        for gr in G {
          let gs = Int(gr[0] as? Double ?? 0), gc = (gr[1] as? Double).flatMap { $0.isFinite ? Int($0) : nil } ?? count, gm = Int(gr[2] as? Double ?? 0)
          let s = max(gs, dStart), e = min(gs + gc, count, dStart + dCount); if e - s >= 3 { groups.append((ib + s, (e - s) / 3 * 3, gm)) }
        }
      } else { let s = dStart, e = min(count, dStart + dCount); if e - s >= 3 { groups.append((ib + s, (e - s) / 3 * 3, 0)) } }
      if groups.isEmpty { continue }
      B.geos.append(GeoRec(vertexBase: vb, groups: groups.map { (indexOffset: $0.0, count: $0.1, mat: $0.2) }, hasN: N != nil))
      geoMap[gi] = B.geos.count - 1; geoFlags[gi] = (COL != nil, RM != nil)
    }
    for o in objs {
      guard let gi0 = o["geo"] as? Int, gi0 < geoMap.count, geoMap[gi0] >= 0, let mw = o["m"] as? [Double] else { continue }
      let gi = geoMap[gi0]
      let mlist = o["mats"] as? [Any] ?? []
      let ud = o["ud"] as? [String: Any] ?? [:]
      var mats = [Material](); var lift: Float = 0
      for mm in mlist {
        let md = mm as? [String: Any] ?? [:]
        mats.append(World.mapMaterial(md, ud: ud, vcol: geoFlags[gi0].vcol, vrm: geoFlags[gi0].vrm))
        if let po = md["po"] as? [Double] { lift = max(lift, min(0.03, 0.004 * Float(1 + abs(po[0]) + abs(po[1]) * 0.25))) }
      }
      if mats.isEmpty { mats = [Material()] }
      let f = mw.map { Float($0) }
      let W = simd_float4x4(columns: (SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]), SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13] + lift, f[14], f[15])))
      var xf: [simd_float4x4] = [], tints: [UInt32] = []
      if let I = o["inst"] as? [String: Any], let off = I["off"] as? Int, let n = I["n"] as? Int {
        bin.withUnsafeBytes { raw in
          let p = raw.baseAddress!.advanced(by: off).assumingMemoryBound(to: Float.self)
          for i in 0..<n { let b = i * 16; xf.append(W * simd_float4x4(columns: (SIMD4(p[b], p[b+1], p[b+2], p[b+3]), SIMD4(p[b+4], p[b+5], p[b+6], p[b+7]), SIMD4(p[b+8], p[b+9], p[b+10], p[b+11]), SIMD4(p[b+12], p[b+13], p[b+14], p[b+15])))) }
          if let ic = o["instColor"] as? Int { let c = raw.baseAddress!.advanced(by: ic).assumingMemoryBound(to: Float.self); for i in 0..<n { tints.append(packColor(SIMD3(c[i*3], c[i*3+1], c[i*3+2]))) } }
        }
      } else { xf = [W] }
      B.objs.append(ObjRec(geo: gi, xforms: xf, tints: tints, mats: mats, name: (o["name"] as? String ?? "") + "|" + (ud["kind"] as? String ?? "") + "|" + (ud["cls"] as? String ?? "")))
    }
  }

  // 간접광 대용 수관 (11-18 밤, 하늘·유리 세션): 실시간 캐시 모드의 확산 둘째 광선이 진짜 잎 (삼각형 천만 개 남짓) 대신 원형마다 타원체 하나를 봄.
  // 타원체 = 잎 꼭짓점 범위 (가운데 + 반지름 x 0.9), 막힘 확률 = 1 - exp(-0.5 x 잎 넓이 밀도 x 평균 현 길이 4V/S) (무작위 잎, G = 0.5).
  // 색 = 잎 꼭짓점 색 평균 (선형). 마스크: 진짜 나무 0x08, 대용 0x04. CAU_TREEPROXY=0 이면 안 만듦
  static let useTreeProxy = ProcessInfo.processInfo.environment["CAU_TREEPROXY"] != "0"
  func addTreeProxies(_ B: MeshBuilder) -> Int {
    guard World.useTreeProxy else { return 0 }
    // 단위 구 (정이십면체 2 번 나눔, 삼각형 320)
    var V: [SIMD3<Float>] = [], F: [SIMD3<UInt32>] = []
    let t: Float = (1 + sqrt(5)) / 2
    for v in [SIMD3<Float>(-1, t, 0), SIMD3(1, t, 0), SIMD3(-1, -t, 0), SIMD3(1, -t, 0), SIMD3(0, -1, t), SIMD3(0, 1, t), SIMD3(0, -1, -t), SIMD3(0, 1, -t), SIMD3(t, 0, -1), SIMD3(t, 0, 1), SIMD3(-t, 0, -1), SIMD3(-t, 0, 1)] { V.append(normalize(v)) }
    F = [SIMD3(0, 11, 5), SIMD3(0, 5, 1), SIMD3(0, 1, 7), SIMD3(0, 7, 10), SIMD3(0, 10, 11), SIMD3(1, 5, 9), SIMD3(5, 11, 4), SIMD3(11, 10, 2), SIMD3(10, 7, 6), SIMD3(7, 1, 8),
         SIMD3(3, 9, 4), SIMD3(3, 4, 2), SIMD3(3, 2, 6), SIMD3(3, 6, 8), SIMD3(3, 8, 9), SIMD3(4, 9, 5), SIMD3(2, 4, 11), SIMD3(6, 2, 10), SIMD3(8, 6, 7), SIMD3(9, 8, 1)]
    for _ in 0..<2 {
      var mid = [UInt64: UInt32](); var F2: [SIMD3<UInt32>] = []
      func m(_ a: UInt32, _ b: UInt32) -> UInt32 { let k = UInt64(min(a, b)) << 32 | UInt64(max(a, b)); if let i = mid[k] { return i }; V.append(normalize(V[Int(a)] + V[Int(b)])); mid[k] = UInt32(V.count - 1); return UInt32(V.count - 1) }
      for f in F { let ab = m(f.x, f.y), bc = m(f.y, f.z), ca = m(f.z, f.x); F2 += [SIMD3(f.x, ab, ca), SIMD3(f.y, bc, ab), SIMD3(f.z, ca, bc), SIMD3(ab, bc, ca)] }
      F = F2
    }
    let sphIdx = F.flatMap { [$0.x, $0.y, $0.z] }
    func dec(_ c: UInt32) -> SIMD3<Float> { func f(_ v: UInt32) -> Float { let x = Float(v & 255) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }; return SIMD3(f(c), f(c >> 8), f(c >> 16)) }
    var made = [Int: (geo: Int, pBlock: Float, chord: Float)](); var n = 0
    let trees = B.objs.filter { $0.name.hasPrefix("tree|") }
    for o in trees {
      guard o.mats.count > 1, o.mats[1].flags & MatFlag.leaf != 0 else { continue }
      if made[o.geo] == nil {
        let G = B.geos[o.geo]
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo, area: Float = 0, csum = SIMD3<Float>(0, 0, 0), cn: Float = 0
        B.idx.withUnsafeBufferPointer { IX in B.pos.withUnsafeBufferPointer { PS in   // 12-04: 삼각형마다 배열 두 개를 만들던 것을 없앰 (같은 계산 차례, 대용 수관 1.03 -> 0.14 s)
          for gr in G.groups where gr.mat == 1 {
            var k = gr.indexOffset
            while k + 2 < gr.indexOffset + gr.count {
              let i0 = Int(IX[k]) + G.vertexBase, i1 = Int(IX[k + 1]) + G.vertexBase, i2 = Int(IX[k + 2]) + G.vertexBase
              let p0 = SIMD3(PS[i0 * 3], PS[i0 * 3 + 1], PS[i0 * 3 + 2]), p1 = SIMD3(PS[i1 * 3], PS[i1 * 3 + 1], PS[i1 * 3 + 2]), p2 = SIMD3(PS[i2 * 3], PS[i2 * 3 + 1], PS[i2 * 3 + 2])
              lo = simd_min(lo, p0); hi = simd_max(hi, p0); lo = simd_min(lo, p1); hi = simd_max(hi, p1); lo = simd_min(lo, p2); hi = simd_max(hi, p2)
              area += 0.5 * length(cross(p1 - p0, p2 - p0))
              if k % 30 == gr.indexOffset % 30 { csum += dec(B.attrs[i0].col); cn += 1 }
              k += 3
            }
          }
        } }
        if !(area > 0) { continue }
        let c = (lo + hi) / 2, r = simd_max((hi - lo) / 2 * 0.9, SIMD3(repeating: 0.05))
        let vol = 4 / 3 * Float.pi * r.x * r.y * r.z
        let pp: Float = 1.6075, sa = 4 * Float.pi * pow((pow(r.x * r.y, pp) + pow(r.x * r.z, pp) + pow(r.y * r.z, pp)) / 3, 1 / pp)   // Knud Thomsen
        let chord = 4 * vol / sa, pBlock = 1 - exp(-0.5 * area / vol * chord)
        let col = packColor(cn > 0 ? csum / cn : SIMD3(0.05, 0.08, 0.03))
        let P = V.map { c + $0 * r }, N = V.map { normalize($0 / r) }
        let g = B.addGeo(positions: P, normals: N, colors: [UInt32](repeating: col, count: V.count), indices: sphIdx, groups: [(0, sphIdx.count, 0)])
        made[o.geo] = (g, pBlock, chord)
      }
      guard let pr = made[o.geo] else { continue }
      var pm = o.mats[1]; pm.flags |= 0x800; pm.transmission = pr.pBlock; pm.ior = pr.chord; pm.texBase = 0   // ior 칸 = 평균 현 길이 (안에서 나갈 때 쓰임)
      B.objs.append(ObjRec(geo: pr.geo, xforms: o.xforms, tints: o.tints, mats: [pm], name: "treeproxy|" + o.name, tintMode: o.tintMode, flagsX: o.flagsX)); n += o.xforms.count
    }
    if !made.isEmpty { let pb = made.values.map { $0.pBlock }; proxyInfo = String(format: ", 대용 수관 %d (원형 %d, 막힘 %.2f~%.2f)", n, made.count, pb.min()!, pb.max()!) }
    return n
  }

  func upload(_ B: MeshBuilder, queue: MTLCommandQueue) throws {
    let tu0 = Date()
    if World.raster { rmeta = RasterPrep.prepare(B) } else { _ = addTreeProxies(B) }   // 래스터: 대용 수관 대신 식물 LOD + 큰 형상 칸
    let tu1 = Date()
    var mlog = String(format: "메모리: 대용 수관 뒤 %.2f", footGB())
    var subs = [SubMesh](), insts = [InstData](), raws = [RawInstance](), mats = [Material]()
    var geoSubBase = [Int](repeating: -1, count: B.geos.count), usedGeo = [Int](repeating: -1, count: B.geos.count), blasGeo = [Int]()
    var craws = [RawInstance]()   // 래스터: 걷기 충돌용 (식물 뺌) TLAS
    func addInst(_ M: simd_float4x4, _ o: ObjRec, _ sb: Int, _ mb: Int, _ i: Int) {
      let coll = !World.raster || RasterPrep.collides(o.name)
      if coll && usedGeo[o.geo] < 0 { usedGeo[o.geo] = blasGeo.count; blasGeo.append(o.geo) }
      let c = M.columns
      let r = RawInstance(m: (c.0.x, c.0.y, c.0.z, c.1.x, c.1.y, c.1.z, c.2.x, c.2.y, c.2.z, c.3.x, c.3.y, c.3.z), options: MTLAccelerationStructureInstanceOptions.opaque.rawValue, mask: o.mats.contains(where: { $0.flags & (MatFlag.glass | MatFlag.water) != 0 }) ? 0x02 : ((o.name.hasPrefix("treeproxy|") || o.name.hasPrefix("carproxy|")) ? 0x04 : ((o.name.hasPrefix("tree|") || o.name.hasPrefix("car|")) && World.useTreeProxy && !World.raster ? 0x08 : 0x01)), iftOffset: 0, asIndex: UInt32(max(0, usedGeo[o.geo])))
      raws.append(r); if World.raster && coll { craws.append(r) }
      instToTL.append(World.raster ? (coll ? Int32(craws.count - 1) : -1) : Int32(raws.count - 1))
      insts.append(InstData(subBase: UInt32(sb), matBase: UInt32(mb), flags: (o.tints.isEmpty ? 0 : o.tintMode) | (o.flagsX.isEmpty ? 0 : o.flagsX[i]), tint: o.tints.isEmpty ? 0 : o.tints[i]))
    }
    var objFirst = [Int](), objSub = [Int](), objMat = [Int]()
    for o in B.objs {
      objFirst.append(raws.count)
      let G = B.geos[o.geo]
      let matBase = mats.count; mats.append(contentsOf: o.mats); objMat.append(matBase)
      if geoSubBase[o.geo] < 0 {
        geoSubBase[o.geo] = subs.count
        for gr in G.groups { subs.append(SubMesh(indexOffset: UInt32(gr.indexOffset), vertexBase: UInt32(G.vertexBase), matSlot: UInt32(max(0, gr.mat)), flags: G.hasN ? 1 : 0)) }
      }
      // 재질 칸이 모자라면 0 번으로 (형상을 공유하는 물체끼리 재질 수가 다를 수 있음)
      if G.groups.contains(where: { $0.mat >= o.mats.count }) {
        let base = subs.count
        for gr in G.groups { subs.append(SubMesh(indexOffset: UInt32(gr.indexOffset), vertexBase: UInt32(G.vertexBase), matSlot: UInt32(gr.mat < o.mats.count ? gr.mat : 0), flags: G.hasN ? 1 : 0)) }
        objSub.append(base)
        for (i, M) in o.xforms.enumerated() { addInst(M, o, base, matBase, i) }
      } else { objSub.append(geoSubBase[o.geo]); for (i, M) in o.xforms.enumerated() { addInst(M, o, geoSubBase[o.geo], matBase, i) } }
      if usedGeo[o.geo] < 0 && (!World.raster || RasterPrep.collides(o.name)) { usedGeo[o.geo] = blasGeo.count; blasGeo.append(o.geo) }
    }
    if World.raster, let rm = rmeta {   // LOD 형상 묶음 (물체에 안 붙은 형상): 재질 칸은 원본 묶음 그대로
      for (g, _) in rm.lodSrc.sorted(by: { $0.key < $1.key }) {
        let G = B.geos[g]; rm.lodSubBase[g] = subs.count
        for gr in G.groups { subs.append(SubMesh(indexOffset: UInt32(gr.indexOffset), vertexBase: UInt32(G.vertexBase), matSlot: UInt32(max(0, gr.mat)), flags: G.hasN ? 1 : 0)) }
      }
      rm.finish(B, objFirst: objFirst, objSub: objSub, subs: &subs)
      // 12-05 나무 임포스터 굽기용: 원형마다 물체 틀 그대로 (단위 행렬) 인스턴스 하나 (그리기 목록 / TLAS 에는 안 들어감)
      for r in rm.objs where RasterPrep.impostorable(r.name) && r.count > 1 {   // 12-06: 화단 덩이도 (먼 것이 마지막 LOD 에서 화소당 삼각형 2~8 개)
        guard let oi = B.objs.firstIndex(where: { $0.name == r.name && $0.geo == r.geo }) else { continue }
        r.impInst = raws.count
        raws.append(RawInstance(m: (1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0), options: 0, mask: 0x01, iftOffset: 0, asIndex: 0)); instToTL.append(-1)
        insts.append(InstData(subBase: UInt32(objSub[oi]), matBase: UInt32(objMat[oi]), flags: 0, tint: 0))
      }
    }
    subCount = subs.count
    instanceCount = raws.count
    assignStableIDs(B, objFirst: objFirst)
    physSrc = CollisionSrc(B, objFirst: objFirst, nVerts: B.attrs.count)   /* 12-06 물리: 꼭짓점 / 색인은 GPU 공유 버퍼 (posBuf / idxBuf) 를 그대로 읽음 */
    instXf = B.objs.flatMap { $0.xforms }   // 인스턴스 자리 (디버그 / 고르기용, 물체 순서 = 인스턴스 순서)
    if ProcessInfo.processInfo.environment["CAU_INSTLIST"] == "1" { var i = 0; for o in B.objs { print("INST \(i) \(o.xforms.count) \(o.name)"); i += o.xforms.count } }   // 측정용: 인스턴스 번호 -> 물체 이름
    func buf<T>(_ a: [T]) -> MTLBuffer { a.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared)! } }
    mlog += String(format: ", 버퍼 앞 %.2f", footGB())
    // 12-04: 버퍼 하나 만들 때마다 CPU 배열을 바로 버림 (세 배열이 GPU 사본과 한꺼번에 겹치던 최대 메모리를 줄임, 결과 같음)
    let nPos0 = B.pos.count, nAttr0 = B.attrs.count, nIdx0 = B.idx.count
    posBuf = buf(B.pos); B.pos = []; attrBuf = buf(B.attrs); B.attrs = []; idxBuf = buf(B.idx); B.idx = []
    subBuf = buf(subs); instBuf = buf(insts); matBuf = buf(mats)
    xfBuf = buf(raws); prevXfBuf = buf(raws)   // 12-06: 두 렌더러 모두 (움직이는 인스턴스의 앞 장 변환 -> 움직임 벡터)
    // 12-04 M1 8 GB 강제 종료 (SIGKILL, 발자국 8 GB): GPU 버퍼 (공유 메모리) 로 복사한 뒤에도 CPU 배열을 들고 BLAS 를 지어 같은 꼭짓점이 두 벌 -> 개수만 남기고 바로 버림
    let nPos = nPos0, nAttr = nAttr0, nIdx = nIdx0
    mlog += String(format: ", 버퍼 만든 뒤 %.2f", footGB())
    B.pos = []; B.attrs = []; B.idx = []
    mlog += String(format: ", 비운 뒤 %.2f", footGB())
    let tu2 = Date()
    var descs = [MTLPrimitiveAccelerationStructureDescriptor](); var tris = 0
    for gi in blasGeo {
      let G = B.geos[gi]
      let d = MTLPrimitiveAccelerationStructureDescriptor()
      d.geometryDescriptors = G.groups.map { gr in
        let t = MTLAccelerationStructureTriangleGeometryDescriptor()
        t.vertexBuffer = posBuf; t.vertexBufferOffset = G.vertexBase * 12; t.vertexStride = 12; t.vertexFormat = .float3
        t.indexBuffer = idxBuf; t.indexBufferOffset = gr.indexOffset * 4; t.indexType = .uint32; t.triangleCount = gr.count / 3; t.opaque = true
        tris += gr.count / 3; return t
      }
      d.usage = .preferFastIntersection
      descs.append(d)
    }
    let sizes = descs.map { device.accelerationStructureSizes(descriptor: $0) }
    var heapSize = 0
    for s in sizes { let sa = device.heapAccelerationStructureSizeAndAlign(size: s.accelerationStructureSize); heapSize = (heapSize + sa.align - 1) / sa.align * sa.align + sa.size }
    // 12-03: BLAS 압축 (copyAndCompact): 메모리 3.4 -> 1.9 GB 지만 M4 Pro 게임에서 GPU 가 두 배 느려짐 (68 -> 34 fps, 같은 시점 잼) -> 큰 기기는 끔, CAU_COMPACT=1 로 켬
    var compactInfo = ""
    let estBytes = nPos * 4 + nAttr * 24 + nIdx * 4 + heapSize
    let tight = World.raster || Double(estBytes) > 0.6 * Double(device.recommendedMaxWorkingSetSize) || device.recommendedMaxWorkingSetSize < 8_000_000_000   // 8 GB Mac 등 (M1 8 GB 한도 5.7 GB, 어림 3.4 GB 로 0.6 문턱에 딱 걸쳐 압축이 빠질 수 있었음): 느려도 메모리 안에 드는 게 먼저
    // 스크래치 256 MB 안팎으로 BLAS 를 묶어 지음
    func batches(_ f: (Range<Int>, MTLBuffer, [Int]) -> Void) {
      var i = 0
      while i < descs.count {
        var j = i, scratch = 0, offs = [Int]()
        while j < descs.count && (scratch < (256 << 20) || j == i) { offs.append(scratch); scratch += (sizes[j].buildScratchBufferSize + 255) / 256 * 256; j += 1 }
        autoreleasepool { f(i..<j, device.makeBuffer(length: max(scratch, 256), options: .storageModePrivate)!, offs) }   // 12-04: 묶음마다 임시 (압축 전 BLAS / 스크래치) 를 바로 놓음 (풀이 안 비워 최대 메모리가 +1.1 GB 쌓였음)
        i = j
      }
    }
    if ProcessInfo.processInfo.environment["CAU_COMPACT"] == "1" || (tight && ProcessInfo.processInfo.environment["CAU_COMPACT"] != "0") {
      // 12-04 M1 8 GB 강제 종료: 옛 방식은 압축 안 한 힙 (2.2 GB) 을 다 지은 뒤 압축 힙 (1.1 GB) 을 하나 더 만들어 두 벌이 겹침 (최대 +1.1 GB).
      // -> 묶음마다 짓고 바로 압축해 따로 둠: 최대 = 지금까지 압축한 것 + 한 묶음 + 스크래치. 힙 없이 useResources 로 씀
      heap = nil; var out = [MTLAccelerationStructure](); var total = 0
      batches { r, sb, offs in
        let tmp = r.map { device.makeAccelerationStructure(size: sizes[$0].accelerationStructureSize)! }
        let szBuf = device.makeBuffer(length: r.count * 8, options: .storageModeShared)!
        do { let cb = queue.makeCommandBuffer()!, enc = cb.makeAccelerationStructureCommandEncoder()!
          for k in r { enc.build(accelerationStructure: tmp[k - r.lowerBound], descriptor: descs[k], scratchBuffer: sb, scratchBufferOffset: offs[k - r.lowerBound]) }
          for (k, a) in tmp.enumerated() { enc.writeCompactedSize(accelerationStructure: a, buffer: szBuf, offset: k * 8, sizeDataType: .ulong) }
          enc.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
        let cs = (0..<tmp.count).map { Int(szBuf.contents().load(fromByteOffset: $0 * 8, as: UInt64.self)) }
        let nb = cs.map { device.makeAccelerationStructure(size: $0)! }
        let cb = queue.makeCommandBuffer()!, enc = cb.makeAccelerationStructureCommandEncoder()!
        for k in 0..<tmp.count { enc.copyAndCompact(sourceAccelerationStructure: tmp[k], destinationAccelerationStructure: nb[k]) }
        enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        out += nb; total += cs.reduce(0, +)
      }
      compactInfo = String(format: ", BLAS 압축 %.0f -> %.0f MB (묶음마다)", Double(heapSize) / 1e6, Double(total) / 1e6)
      blas = out; heapSize = total
    } else {
      let hd = MTLHeapDescriptor(); hd.size = heapSize + (1 << 20); hd.storageMode = .private
      heap = device.makeHeap(descriptor: hd)!
      blas = sizes.map { heap!.makeAccelerationStructure(size: $0.accelerationStructureSize)! }
      batches { r, sb, offs in
        let cb = queue.makeCommandBuffer()!, enc = cb.makeAccelerationStructureCommandEncoder()!
        for k in r { enc.build(accelerationStructure: blas[k], descriptor: descs[k], scratchBuffer: sb, scratchBufferOffset: offs[k - r.lowerBound]) }
        enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
      }
    }
    let tu3 = Date()
    mlog += String(format: ", BLAS 뒤 %.2f", footGB())
    let tl = World.raster ? craws : raws   // 래스터: 충돌용만 (발밑 / 벽 질의)
    let rawBuf = tl.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 64), options: .storageModeShared)! }
    let td = MTLInstanceAccelerationStructureDescriptor()
    td.instanceDescriptorBuffer = rawBuf; td.instanceCount = tl.count; td.instancedAccelerationStructures = blas; td.instanceDescriptorType = .default
    td.usage = .preferFastIntersection
    tlInstBuf = rawBuf; tlDesc = td   // 움직이는 인스턴스 (Scene.swift) 가 다시 지을 때
    let ts = device.accelerationStructureSizes(descriptor: td)
    tlas = device.makeAccelerationStructure(size: ts.accelerationStructureSize)!
    let sb = device.makeBuffer(length: max(ts.buildScratchBufferSize, 256), options: .storageModePrivate)!
    let cb = queue.makeCommandBuffer()!, enc = cb.makeAccelerationStructureCommandEncoder()!
    enc.build(accelerationStructure: tlas, descriptor: td, scratchBuffer: sb, scratchBufferOffset: 0)
    enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    mlog += String(format: ", TLAS 뒤 %.2f GB", footGB())
    upTimes = mlog + "\n" + String(format: "올리기: 대용 수관 %.2f, 인스턴스 / 버퍼 %.2f, BLAS %.2f, TLAS %.2f s", tu1.timeIntervalSince(tu0), tu2.timeIntervalSince(tu1), tu3.timeIntervalSince(tu2), Date().timeIntervalSince(tu3))   // 12-04 세계 짓기 시간 나눠 보기
    let mb = Double(nPos * 4 + nAttr * 24 + nIdx * 4 + heapSize + ts.accelerationStructureSize) / 1e6
    gpuBytes = Int(mb * 1e6)
    _ = compactInfo
    // 12-03: 무엇이 GPU 메모리를 먹나 (물체 이름 앞 낱말별: 꼭짓점 36 B + 색인 + BLAS). 형상을 나눠 쓰면 처음 물체에 셈
    do {
      var vEnd = [Int](repeating: 0, count: B.geos.count)
      for g in 0..<B.geos.count { vEnd[g] = g + 1 < B.geos.count ? B.geos[g + 1].vertexBase : nAttr }
      var byCat = [String: Double](), seen = Set<Int>()
      for o in B.objs where !seen.contains(o.geo) {
        seen.insert(o.geo); let G = B.geos[o.geo]
        var bytes = Double((vEnd[o.geo] - G.vertexBase) * 36 + G.groups.reduce(0) { $0 + $1.count } * 4)
        if usedGeo[o.geo] >= 0 { bytes += Double(sizes[usedGeo[o.geo]].accelerationStructureSize) }
        let cat = String(o.name.split(whereSeparator: { $0 == " " || $0 == "|" }).first ?? "?")
        byCat[cat, default: 0] += bytes
      }
      memInfo = byCat.sorted { $0.value > $1.value }.prefix(14).map { String(format: "%@ %.0f", $0.key, $0.value / 1e6) }.joined(separator: ", ")
    }
    var instTris = 0; for o in B.objs { let t = B.geos[o.geo].groups.reduce(0) { $0 + $1.count / 3 }; instTris += t * o.xforms.count }
    stats = String(format: "형상 %d, 물체 %d, 인스턴스 %d, 꼭짓점 %d, 삼각형 %d (펼치면 %ld), 재질 %d, GPU %.0f MB", B.geos.count, B.objs.count, raws.count, nAttr, tris, instTris, mats.count, mb) + proxyInfo + compactInfo
  }

  // 웹 재질 값 → 경로 추적 재질. 웹의 꼭짓점 값 (mcol, mrm) 이 있으면 그것이 이김.
  static func mapMaterial(_ md: [String: Any], ud: [String: Any], vcol: Bool, vrm: Bool) -> Material {
    var m = Material()
    let name = ((md["name"] as? String ?? "") + " " + (ud["kind"] as? String ?? "") + " " + (ud["cls"] as? String ?? "")).lowercased()
    if let c = md["color"] as? [Double] { m.baseColor = SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), 1) }
    if let r = md["rough"] as? Double { m.rough = Float(r) }
    if let me = md["metal"] as? Double { m.metal = Float(me) }
    let op = Float(md["op"] as? Double ?? 1), tr = md["tr"] as? Bool ?? false
    m.baseColor.w = tr ? op : 1
    if let e = md["emissive"] as? [Double], let ei = md["ei"] as? Double, ei > 0, e.reduce(0, +) > 0 { m.emissive = SIMD4(Float(e[0]), Float(e[1]), Float(e[2]), Float(ei)) }
    if vcol || (md["vc"] as? Bool ?? false) { m.flags |= MatFlag.vcol }
    if vrm { m.flags |= MatFlag.vrm }
    if (md["side"] as? Int ?? 0) == 2 { m.flags |= MatFlag.double }
    let trans = Float(md["trans"] as? Double ?? 0)
    if name.contains("glass") || name.contains("유리") || trans > 0.1 || (tr && op < 0.6 && !name.contains("leaf") && !name.contains("shadow")) {
      m.flags |= MatFlag.glass; m.transmission = max(trans, 1 - op)
    }
    if name.contains("water") || name.contains("pond") { m.flags |= MatFlag.water; m.rough = 0.03; m.metal = 0 }
    return m
  }
}
