// 12-04 래스터 길 (사용자 "m1, m2 용이 아니라, 그냥 저정도로 가벼워야해 / 레스터용으로도 해봐")
//  경로 추적 길과 나란히: `--raster 1` / 설정 (다시 켜면 적용). 같은 세계 (MeshBuilder) 를 그대로 쓰고
//  1) 세계 짓기: 식물 (나무 / 관목 / 화단 덮개) 연결 조각 LOD, 큰 한 덩이 형상은 공간 칸으로 나눠 잘라 그림, 충돌용 가벼운 TLAS (식물 뺌)
//  2) 프레임: CPU 시야 자르기 + 화면 크기 LOD -> 가시성 버퍼 (불투명 / 유리 한 겹) -> 셰이딩 (raster.metal) -> MetalFX 시간 확대
//  3) 해 그림자 = 캐스케이드 4 장 (카메라 둘레 상자, 움직인 만큼만 다시 그림), 하늘 가림 = 경로 추적으로 구운 프로브 (cau bakeprobes)
import Foundation
import Metal
import MetalFX
import simd

// 그리기 한 번 = 색인 연속 구간 하나. 구간 안 삼각형 -> (재질 묶음, 묶음 안 번호) 는 표 (tab: [개수, (시작 삼각형, 묶음) ...]) 로 찾음 (가시성 버퍼에 표 자리를 씀)
struct RDraw { var tab: UInt32; var idxStart: Int; var triCount: Int; var vbase: Int; var glass: Bool }
struct RChunk { var lo: SIMD3<Float>; var hi: SIMD3<Float>; var draws: [RDraw] }
final class RObj {
  var name = ""; var first = 0; var count = 0; var geo = 0
  var chunks: [RChunk] = []        // 한 덩이 물체 (count == 1)
  var lods: [[RDraw]] = []         // 여러 인스턴스 물체: LOD 단계마다 그리기
  var leafSize: Float = 0          // 물체 공간 잎 크기 (LOD 고르기), 0 = LOD 없음
  var cullPx: Float = 0.6          // 화면 반지름이 이 화소보다 작으면 안 그림
  var sph: [SIMD4<Float>] = []     // 인스턴스마다 세계 구 (가운데, 반지름)
  var scale: [Float] = []          // 인스턴스 배율 (잎 크기 x 배율)
  var veg = false
  var lodTris: [Int] = []
  var maxL = 99                    // 이보다 먼 LOD 가 필요하면 안 그림 (잔디: 땅 질감이 맡음)
  var maxShadowC = 3               // 이 캐스케이드까지만 그림자를 드리움 (잔디 0, 관목 / 화단 1)
  var impInst = -1, impSlot = -1   // 12-05 나무 임포스터: 굽기용 단위 행렬 인스턴스, 지도 칸
  var protoC = SIMD3<Float>(0, 0, 0), protoR: Float = 1
  // 12-06 무리: 인스턴스가 많은 물체를 16 m 칸으로 묶음. 무리 구가 시야 밖 / 너무 작음 / 가려짐이면 안 인스턴스를 하나씩 보지 않고 건너뜀 (M1 CPU 자르기)
  var clOrder: [Int32] = [], clStart: [Int32] = [], clSph: [SIMD4<Float>] = [], clMaxR: [Float] = [], clOf: [Int32] = []
  func buildClusters(cell: Float = 16) {
    clOrder = []; clStart = []; clSph = []; clMaxR = []; clOf = []
    guard count >= 32 else { return }
    var cells: [SIMD2<Int32>: [Int32]] = [:]
    for i in 0..<count { let s = sph[i]; cells[SIMD2(Int32((s.x / cell).rounded(.down)), Int32((s.z / cell).rounded(.down))), default: []].append(Int32(i)) }
    clOf = [Int32](repeating: 0, count: count)
    for key in cells.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
      let m = cells[key]!, ci = Int32(clSph.count); clStart.append(Int32(clOrder.count)); for i in m { clOf[Int(i)] = ci }; clOrder += m; clSph.append(.zero); clMaxR.append(0)
    }
    clStart.append(Int32(clOrder.count))
    for c in 0..<clSph.count { refitCluster(c) }
  }
  func refitCluster(_ c: Int) {   // 움직인 인스턴스 (World.setTransform) 뒤에도 부름
    let a = Int(clStart[c]), b = Int(clStart[c + 1])
    var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo, mr: Float = 0
    for j in a..<b { let s = sph[Int(clOrder[j])], p = SIMD3(s.x, s.y, s.z); lo = simd_min(lo, p - s.w); hi = simd_max(hi, p + s.w); mr = max(mr, s.w) }
    let ctr = (lo + hi) / 2; var r: Float = 0
    for j in a..<b { let s = sph[Int(clOrder[j])]; r = max(r, simd_length(SIMD3(s.x, s.y, s.z) - ctr) + s.w) }
    clSph[c] = SIMD4(ctr, r); clMaxR[c] = mr
  }
}

// 세계 짓기 단계 (World.upload 가 부름)
final class RasterMeta {
  var lodSrc: [Int: (src: Int, level: Int)] = [:]   // LOD 형상 -> (원본 형상, 단계)
  var lodOf: [Int: [Int]] = [:]                      // 원본 형상 -> [단계 1.. 의 형상]
  var leafSize: [Int: Float] = [:]                   // 원본 형상 -> 잎 크기 (물체 공간 m)
  var lodSubBase: [Int: Int] = [:]
  var geoLo: [SIMD3<Float>] = [], geoHi: [SIMD3<Float>] = []
  // 한 덩이 형상 -> 칸: 칸마다 (불투명 / 유리) 구간, 구간 안 묶음 줄 (묶음, 절대 색인 시작, 삼각형 수)
  struct Run { var group: Int; var idx0: Int; var n: Int }
  struct Block { var idx0: Int; var n: Int; var runs: [Run]; var glass: Bool }
  var chunkOf: [Int: [(lo: SIMD3<Float>, hi: SIMD3<Float>, blocks: [Block])]] = [:]
  var objs: [RObj] = []
  var tab: [UInt32] = []
  var info = ""

  func addTab(_ entries: [(tri0: Int, sub: Int)]) -> UInt32 {
    let t = UInt32(tab.count); tab.append(UInt32(entries.count)); for e in entries { tab.append(UInt32(e.tri0)); tab.append(UInt32(e.sub)) }; return t
  }
  // 묶음들이 색인을 빈틈 / 겹침 없이 차례로 채우나 (한 번에 그릴 수 있나)
  static func contiguous(_ G: GeoRec) -> Bool {
    var e = -1; for g in G.groups { if e >= 0 && g.indexOffset != e { return false }; e = g.indexOffset + g.count / 3 * 3; if g.count % 3 != 0 { return false } }; return true
  }

  func finish(_ B: MeshBuilder, objFirst: [Int], objSub: [Int], subs: inout [SubMesh]) {
    var nInst = 0, nChunk = 0
    for (oi, o) in B.objs.enumerated() {
      let r = RObj(); r.name = o.name; r.first = objFirst[oi]; r.count = o.xforms.count; r.geo = o.geo
      let G = B.geos[o.geo]
      func matOf(_ gk: Int) -> Int { let mi = G.groups[gk].mat; return mi < o.mats.count && mi >= 0 ? mi : 0 }
      func isGlass(_ gk: Int) -> Bool { o.mats[matOf(gk)].flags & (MatFlag.glass | MatFlag.water) != 0 }
      if o.name.hasPrefix("treeproxy|") || o.name.hasPrefix("carproxy|") { continue }
      if r.count == 1, let cl = chunkOf[o.geo] {
        let M = o.xforms[0]
        for c in cl {
          var lo = SIMD3<Float>(repeating: .infinity), hi = -lo   // 칸 상자를 세계로 (꼭짓점 8 개)
          for k in 0..<8 { let p = SIMD3<Float>(k & 1 == 0 ? c.lo.x : c.hi.x, k & 2 == 0 ? c.lo.y : c.hi.y, k & 4 == 0 ? c.lo.z : c.hi.z); let w = M * SIMD4(p, 1); lo = simd_min(lo, SIMD3(w.x, w.y, w.z)); hi = simd_max(hi, SIMD3(w.x, w.y, w.z)) }
          var ds = [RDraw]()
          for b in c.blocks {
            var ent = [(tri0: Int, sub: Int)]()
            for run in b.runs {   // 줄마다 가상 묶음 (색인 시작 = 줄 시작)
              ent.append((tri0: (run.idx0 - b.idx0) / 3, sub: subs.count))
              subs.append(SubMesh(indexOffset: UInt32(run.idx0), vertexBase: UInt32(G.vertexBase), matSlot: UInt32(matOf(run.group)), flags: G.hasN ? 1 : 0))
            }
            ds.append(RDraw(tab: addTab(ent), idxStart: b.idx0, triCount: b.n, vbase: G.vertexBase, glass: b.glass))
          }
          if !ds.isEmpty { r.chunks.append(RChunk(lo: lo, hi: hi, draws: ds)); nChunk += 1 }
        }
      } else {
        func drawsFor(_ g: GeoRec, subBase: Int, glassOK: Bool) -> [RDraw] {
          let gs = g.groups.enumerated().filter { $0.element.count >= 3 }
          if gs.isEmpty { return [] }
          let anyGlass = glassOK && gs.contains { isGlass($0.offset) }
          if RasterMeta.contiguous(g) && !anyGlass {
            let i0 = gs[0].element.indexOffset
            let t = addTab(gs.map { (tri0: ($0.element.indexOffset - i0) / 3, sub: subBase + $0.offset) })
            return [RDraw(tab: t, idxStart: i0, triCount: gs.reduce(0) { $0 + $1.element.count / 3 }, vbase: g.vertexBase, glass: false)]
          }
          return gs.map { RDraw(tab: addTab([(tri0: 0, sub: subBase + $0.offset)]), idxStart: $0.element.indexOffset, triCount: $0.element.count / 3, vbase: g.vertexBase, glass: glassOK && isGlass($0.offset)) }
        }
        var levels: [[RDraw]] = [drawsFor(G, subBase: objSub[oi], glassOK: true)]
        for lg in lodOf[o.geo] ?? [] { levels.append(drawsFor(B.geos[lg], subBase: lodSubBase[lg]!, glassOK: false)) }
        r.lods = levels; r.leafSize = leafSize[o.geo] ?? 0
        r.protoC = (geoLo[o.geo] + geoHi[o.geo]) / 2; r.protoR = length(geoHi[o.geo] - geoLo[o.geo]) / 2
        r.lodTris = levels.map { $0.reduce(0) { $0 + $1.triCount } }
        r.veg = RasterPrep.isVeg(o.name)
        if RasterPrep.isBlade(o.name) { r.maxL = levels.count - 1; r.maxShadowC = Int(ProcessInfo.processInfo.environment["CAU_BLADESH"] ?? "1") ?? 1;   /* 12-05: 캐스케이드 1 (56 m) 까지 드리움, 다시 그릴 때 M4 +0.1~0.5 ms. 0 이면 14 m 밖 잔디가 서로 가리지 않아 해 받는 몫 0.92 (경로 추적 0.59) */ r.leafSize *= 0.12 }   // 풀잎: LOD 는 폭 (잎 길이의 약 1/8) 이 화소보다 작아질 때
        else if o.name.hasPrefix("shrub") { r.maxShadowC = 1; r.cullPx = 1.5 }   // 관목 / 화단 덮개 덩이: 화면 반지름 1.5 화소 밑은 안 그림
        let c = (geoLo[o.geo] + geoHi[o.geo]) / 2, rad = length(geoHi[o.geo] - geoLo[o.geo]) / 2
        for M in o.xforms {
          let w = M * SIMD4(c, 1)
          let s = max(length(SIMD3(M.columns.0.x, M.columns.0.y, M.columns.0.z)), max(length(SIMD3(M.columns.1.x, M.columns.1.y, M.columns.1.z)), length(SIMD3(M.columns.2.x, M.columns.2.y, M.columns.2.z))))
          r.sph.append(SIMD4(w.x, w.y, w.z, rad * s)); r.scale.append(s)
        }
        nInst += r.count
        r.buildClusters()
      }
      objs.append(r)
    }
    if ProcessInfo.processInfo.environment["CAU_RSTAT"] == "1" { for r in objs where r.veg && !r.lods.isEmpty { log(String(format: "LOD %@: 인스턴스 %d, 잎 %.3f m, 반지름 %.2f m, 단계 삼각형 %@", r.name, r.count, r.leafSize, r.protoR, r.lodTris.map(String.init).joined(separator: "/"))) } }
    info += String(format: ", 그릴 물체 %d (한 덩이 칸 %d, 인스턴스 %d), 표 %d", objs.count, nChunk, nInst, tab.count)
    log("래스터 그리기 짜임" + info)
  }
}

enum RasterPrep {
  static func isBlade(_ n: String) -> Bool { n.hasPrefix("lawn") || n.hasPrefix("pond tuft") }   // 풀잎: LOD 는 폭만 넓힘 (키 그대로), 2 단계까지
  // 12-06 임포스터 원형: 나무 + 화단 덩이 (반지름 약 1.1 m, 3 만 6 천 개). 화단 덩이의 마지막 LOD 는 잎을 거의 다 버리고도 360 삼각형 (줄기 / 밑동) 이라
  //  50 m 밖에선 화소당 2~8 삼각형 (작은 삼각형 문제), 가시성의 23~44 % 였음. CAU_IMPBED=0 = 옛 (나무만)
  static func impostorable(_ n: String) -> Bool { n.hasPrefix("tree|") || (n.hasPrefix("shrub bed") && ProcessInfo.processInfo.environment["CAU_IMPBED"] != "0") }
  static func isVeg(_ n: String) -> Bool { n.hasPrefix("tree|") || n.hasPrefix("shrub") || n.hasPrefix("lawn") || n.hasPrefix("pond tuft") }
  // 걷기 충돌 (발밑 / 벽 질의): 식물은 뺌 (경로 추적 길은 나무 잎까지 막았으나 래스터는 메모리가 먼저)
  static func collides(_ n: String) -> Bool { !(isVeg(n) || n.hasPrefix("treeproxy|") || n.hasPrefix("carproxy|") || n.hasPrefix("far ")) }   // 먼 땅 / 먼 도시는 걸어갈 수 없음 (땅 높이장 안전망)

  static func prepare(_ B: MeshBuilder) -> RasterMeta {
    let t0 = Date(); let M = RasterMeta()
    // 형상 상자 (물체 공간)
    let nV = B.pos.count / 3
    M.geoLo = [SIMD3<Float>](repeating: SIMD3(repeating: .infinity), count: B.geos.count); M.geoHi = [SIMD3<Float>](repeating: SIMD3(repeating: -.infinity), count: B.geos.count)
    B.pos.withUnsafeBufferPointer { P in
      for (g, G) in B.geos.enumerated() {
        let v1 = g + 1 < B.geos.count ? B.geos[g + 1].vertexBase : nV
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for v in G.vertexBase..<max(G.vertexBase, v1) { let p = SIMD3(P[v * 3], P[v * 3 + 1], P[v * 3 + 2]); lo = simd_min(lo, p); hi = simd_max(hi, p) }
        if lo.x > hi.x { lo = .zero; hi = .zero }
        M.geoLo[g] = lo; M.geoHi[g] = hi
      }
    }
    // 1) 한 덩이 형상 (인스턴스 1): 삼각형을 (세계 32 m 칸, 유리 여부, 묶음) 차례로 다시 늘어놓아 칸마다 불투명 / 유리 구간을 한 번에 그림 (래스터 길만, 경로 추적 길은 안 거침)
    var geoUse = [Int: (n: Int, o: Int)]()
    for (oi, o) in B.objs.enumerated() { let u = geoUse[o.geo]; geoUse[o.geo] = (n: (u?.n ?? 0) + o.xforms.count, o: oi) }
    var nChunked = 0
    for (g, u) in geoUse where u.n == 1 {
      let G = B.geos[g], o = B.objs[u.o], W = o.xforms[0]
      guard RasterMeta.contiguous(G), let first = G.groups.first(where: { $0.count >= 3 }) else { continue }
      let i0 = G.groups.first!.indexOffset, nt = G.groups.reduce(0) { $0 + $1.count / 3 }
      _ = first
      if nt == 0 { continue }
      // 칸 크기: 32 m, 넓은 형상 (먼 땅 수십 km) 은 칸이 300 개 안팎이 되게 키움
      var wlo = SIMD3<Float>(repeating: .infinity), whi = -wlo
      for k in 0..<8 { let p = SIMD3<Float>(k & 1 == 0 ? M.geoLo[g].x : M.geoHi[g].x, k & 2 == 0 ? M.geoLo[g].y : M.geoHi[g].y, k & 4 == 0 ? M.geoLo[g].z : M.geoHi[g].z); let w = W * SIMD4(p, 1); wlo = simd_min(wlo, SIMD3(w.x, w.y, w.z)); whi = simd_max(whi, SIMD3(w.x, w.y, w.z)) }
      let cell: Float = nt < 20000 ? 1e9 : max(32, ((whi.x - wlo.x) * (whi.z - wlo.z) / 300).squareRoot())
      func glassG(_ gk: Int) -> Bool { let mi = G.groups[gk].mat; let m = mi < o.mats.count && mi >= 0 ? o.mats[mi] : o.mats[0]; return m.flags & (MatFlag.glass | MatFlag.water) != 0 }
      var chunks = [(lo: SIMD3<Float>, hi: SIMD3<Float>, blocks: [RasterMeta.Block])]()
      B.idx.withUnsafeMutableBufferPointer { I in B.pos.withUnsafeBufferPointer { P in
        // 삼각형마다 열쇠 = 칸 (위 40 비트) | 유리 (1) | 묶음 (16)
        var keys = [(UInt64, Int32)](); keys.reserveCapacity(nt)
        var t = 0
        for (gk, gr) in G.groups.enumerated() {
          let gl: UInt64 = glassG(gk) ? 1 : 0
          for k in 0..<(gr.count / 3) {
            var c = SIMD3<Float>(0, 0, 0)
            for q in 0..<3 { let v = Int(I[gr.indexOffset + k * 3 + q]) + G.vertexBase; c += SIMD3(P[v * 3], P[v * 3 + 1], P[v * 3 + 2]) }
            let w = W * SIMD4(c / 3, 1)
            let kx = UInt64(Int64(floor(w.x / cell)) + 50000) & 0xFFFFF, kz = UInt64(Int64(floor(w.z / cell)) + 50000) & 0xFFFFF
            keys.append(((kx << 37) | (kz << 17) | (gl << 16) | UInt64(gk), Int32(t))); t += 1
          }
        }
        keys.sort { $0.0 < $1.0 }
        var tmp = [UInt32](repeating: 0, count: nt * 3)
        for (j, kt) in keys.enumerated() { for q in 0..<3 { tmp[j * 3 + q] = I[i0 + Int(kt.1) * 3 + q] } }
        for j in 0..<(nt * 3) { I[i0 + j] = tmp[j] }
        var j = 0
        while j < nt {
          let ck = keys[j].0 >> 17; var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
          var blocks = [RasterMeta.Block]()
          while j < nt && keys[j].0 >> 17 == ck {
            let gl = (keys[j].0 >> 16) & 1
            var blk = RasterMeta.Block(idx0: i0 + j * 3, n: 0, runs: [], glass: gl == 1)
            while j < nt && keys[j].0 >> 16 == (ck << 1 | gl) {
              let gk = Int(keys[j].0 & 0xFFFF); var e = j
              while e < nt && keys[e].0 == keys[j].0 {
                for q in 0..<3 { let v = Int(I[i0 + e * 3 + q]) + G.vertexBase; let p = SIMD3(P[v * 3], P[v * 3 + 1], P[v * 3 + 2]); lo = simd_min(lo, p); hi = simd_max(hi, p) }
                e += 1
              }
              blk.runs.append(RasterMeta.Run(group: gk, idx0: i0 + j * 3, n: e - j)); blk.n += e - j
              j = e
            }
            blocks.append(blk)
          }
          chunks.append((lo: lo, hi: hi, blocks: blocks))
        }
      } }
      M.chunkOf[g] = chunks
      if ProcessInfo.processInfo.environment["CAU_RSTAT"] == "1" && chunks.count > 200 { log("칸 많음: \(o.name) 삼각형 \(nt) 묶음 \(G.groups.count) 칸 \(chunks.count)") }
      nChunked += 1
    }
    let t1 = Date()
    // 2) 식물 LOD: 묶음마다 연결 조각 (잎 하나 / 가지 관 하나) 을 찾아, 단계 L 에서 잎 조각은 1/4^L 만 남기고 가운데 기준 2^L 배 (잎 넓이 그대로, 잎 밀도 0.5 와 같은 규칙),
    //    나무 껍질 조각은 굵기 어림 (넓이 / (2 pi 길이)) 이 단계 문턱보다 가는 것을 뺌. 관목 / 화단 = 형상 상자 대각선의 12 % 보다 작은 조각이 잎
    var nLod = 0, lodTris = 0
    let vegGeos = Set(B.objs.filter { isVeg($0.name) && $0.xforms.count > 1 }.map { $0.geo })
    // 12-06: 잎을 남길지 고르는 해시 씨앗 = 형상을 쓰는 첫 물체 이름 (전엔 형상 번호라 생성기 차례가 바뀌면 남는 잎이 바뀌었음 -> 세계 나무를 따라 하나로)
    var geoSeed = [Int: UInt64](); for o in B.objs where geoSeed[o.geo] == nil { geoSeed[o.geo] = Array(o.name.utf8).withUnsafeBytes { StableID.fnv($0) } }
    for g in vegGeos.sorted() {
      let G = B.geos[g]; let isTree = B.objs.contains { $0.geo == g && $0.name.hasPrefix("tree|") }, blade = B.objs.contains { $0.geo == g && isBlade($0.name) }
      let v1 = g + 1 < B.geos.count ? B.geos[g + 1].vertexBase : nV; let nv = v1 - G.vertexBase
      let gdiag = length(M.geoHi[g] - M.geoLo[g])
      // 묶음마다 조각
      struct Comp { var tri0: Int; var nt: Int; var c: SIMD3<Float>; var area: Float; var diag: Float; var leaf: Bool; var r: Float; var h: Float; var side: SIMD3<Float> }
      var groupComps = [[Comp]](), groupTris = [[Int32]]()
      var parent = [Int32](repeating: 0, count: nv)
      var leafDiags = [Float]()
      B.idx.withUnsafeBufferPointer { I in B.pos.withUnsafeBufferPointer { P in
        for (gk, gr) in G.groups.enumerated() {
          for i in 0..<nv { parent[i] = Int32(i) }
          func find(_ a: Int32) -> Int32 { var x = a; while parent[Int(x)] != x { parent[Int(x)] = parent[Int(parent[Int(x)])]; x = parent[Int(x)] }; return x }
          let nt = gr.count / 3
          for t in 0..<nt { let a = find(Int32(I[gr.indexOffset + t * 3])); for k in 1..<3 { let b = find(Int32(I[gr.indexOffset + t * 3 + k])); if a != b { parent[Int(b)] = a } } }
          var root = [Int32](repeating: 0, count: nt); var idOf = [Int32: Int32](); var cnt = [Int32]()
          for t in 0..<nt { let r = find(Int32(I[gr.indexOffset + t * 3])); var id = idOf[r]; if id == nil { id = Int32(cnt.count); idOf[r] = id; cnt.append(0) }; root[t] = id!; cnt[Int(id!)] += 1 }
          // 조각별로 삼각형 모으기 (세기 정렬)
          var start = [Int](repeating: 0, count: cnt.count + 1); for c in 0..<cnt.count { start[c + 1] = start[c] + Int(cnt[c]) }
          var fill = start; var order = [Int32](repeating: 0, count: nt)
          for t in 0..<nt { let c = Int(root[t]); order[fill[c]] = Int32(t); fill[c] += 1 }
          var comps = [Comp](); comps.reserveCapacity(cnt.count)
          for c in 0..<cnt.count {
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo, area: Float = 0, cs = SIMD3<Float>(0, 0, 0)
            for q in start[c]..<start[c + 1] {
              let t = Int(order[q])
              @inline(__always) func vp(_ k: Int) -> SIMD3<Float> { let v = Int(I[gr.indexOffset + t * 3 + k]) + G.vertexBase; return SIMD3(P[v * 3], P[v * 3 + 1], P[v * 3 + 2]) }
              let p0 = vp(0), p1 = vp(1), p2 = vp(2)
              lo = simd_min(lo, simd_min(p0, simd_min(p1, p2))); hi = simd_max(hi, simd_max(p0, simd_max(p1, p2)))
              let a = 0.5 * length(cross(p1 - p0, p2 - p0)); area += a; cs += (p0 + p1 + p2) / 3 * a
            }
            let diag = length(hi - lo), cen = area > 0 ? cs / area : (lo + hi) / 2
            var side = SIMD3<Float>(1, 0, 0)
            if blade, start[c + 1] > start[c] { let t = Int(order[start[c]]); let a = Int(I[gr.indexOffset + t * 3]) + G.vertexBase, b = Int(I[gr.indexOffset + t * 3 + 1]) + G.vertexBase; let d = SIMD3(P[b * 3] - P[a * 3], P[b * 3 + 1] - P[a * 3 + 1], P[b * 3 + 2] - P[a * 3 + 2]); if length(d) > 1e-6 { side = normalize(d) } }   // 풀잎 폭 방향 = 첫 두 꼭짓점
            let leaf = isTree ? (gk == 1) : (blade || diag < 0.12 * gdiag)
            var h = UInt64(UInt32(c) &* 2654435761) ^ ((geoSeed[g] ?? UInt64(g)) << 32) ^ UInt64(gk) << 48; h = (h ^ (h >> 31)) &* 0xBF58476D1CE4E5B9; h ^= h >> 29
            comps.append(Comp(tri0: start[c], nt: Int(cnt[c]), c: cen, area: area, diag: diag, leaf: leaf, r: area / (2 * .pi * max(diag, 1e-3)), h: Float(h >> 40) / Float(1 << 24), side: side))
            if leaf && leafDiags.count < 4000 { leafDiags.append(diag) }
          }
          groupComps.append(comps); groupTris.append(order)
        }
      } }
      leafDiags.sort(); let ls = leafDiags.isEmpty ? 0 : leafDiags[leafDiags.count / 2]
      if ls <= 0 { continue }
      M.leafSize[g] = ls
      // 단계: 잎 1/4^L, 껍질 굵기 문턱 (원형 키 10 m 기준 m)
      let barkR: [Float] = [0, 0.012, 0.03, 0.06, 0.12, 0.2, 0.3]
      var lods = [Int]()
      // 12-05 밤: 나무 / 관목은 첫 단계에 잎을 다 두고 잎 하나를 2 삼각형 (가운데 잎맥 접힘 뺀 연 모양, 같은 윤곽) 으로만 줄임. 그 뒤 단계가 하나씩 밀림
      //  (전: 첫 단계부터 1/4 만 남기고 2 배 -> 중간 거리 나무가 큰 잎 카드 덩어리로 보였음, 경로 추적은 촘촘). CAU_LEAFSIMP=1 = 켬 (기본 꺼짐: 가시성 M4 5.9 -> 10.3 ms, LOD 삼각형 4.9 -> 12 M, 사용자 고름 기다림)
      let simpOn = !blade && ProcessInfo.processInfo.environment["CAU_LEAFSIMP"] == "1"
      for L in 1...(blade ? 2 : (simpOn ? 7 : 6)) {
        let ln = simpOn ? L - 1 : L
        let keep = pow(0.25, Float(ln)), sc = pow(2, Float(ln))   // 풀잎: 1/4^L 남기고 폭만 2^L 배 (4^L 배는 연못가 풀이 넓은 잎 카드로 보였음, 덮임은 단계마다 반)
        var P2 = [Float](), A2 = [VAttr](), I2 = [UInt32](), groups = [(start: Int, count: Int, mat: Int)]()
        var remapK = [UInt32](), remapV = [UInt32]()   // 조각 안 꼭짓점 새 번호 (조각이 작아 선형 찾기)
        var nLeafKept = 0
        B.idx.withUnsafeBufferPointer { I in B.pos.withUnsafeBufferPointer { P in
          for (gk, gr) in G.groups.enumerated() {
            let s0 = I2.count
            for cp in groupComps[gk] {
              let take = cp.leaf ? cp.h < keep : (!isTree || cp.r >= barkR[min(L, barkR.count - 1)])
              if !take { continue }
              if cp.leaf { nLeafKept += 1 }
              remapK.removeAll(keepingCapacity: true); remapV.removeAll(keepingCapacity: true)
              let big = cp.nt > 64; var remap = [UInt32: UInt32]()
              var tl = [UInt32](); tl.reserveCapacity(cp.nt * 3)
              for q in cp.tri0..<(cp.tri0 + cp.nt) { let t = Int(groupTris[gk][q]); for k in 0..<3 { tl.append(I[gr.indexOffset + t * 3 + k]) } }
              if cp.leaf && cp.nt == 4 {   // 잎 4 삼각형 (가운데 꼭짓점 하나를 넷이 나눔) -> 바깥 4 꼭짓점 고리로 2 삼각형 (12-05 밤: 모든 단계)
                var cnt = [UInt32: Int](); for v in tl { cnt[v, default: 0] += 1 }
                let outer = cnt.filter { $0.value == 2 }.map { $0.key }
                if cnt.count == 5, cnt.values.contains(4), outer.count == 4 {
                  var nb = [UInt32: [UInt32]]()
                  for t in 0..<4 { let tri = Array(tl[t * 3..<t * 3 + 3]).filter { cnt[$0] == 2 }; if tri.count == 2 { nb[tri[0], default: []].append(tri[1]); nb[tri[1], default: []].append(tri[0]) } }
                  var ring = [outer.min()!]; var prev = UInt32.max   /* 사전 순서와 무관하게 같은 대각선 */
                  while ring.count < 4, let nx = nb[ring.last!]?.first(where: { $0 != prev && !ring.contains($0) }) { prev = ring.last!; ring.append(nx) }
                  if ring.count == 4 { tl = [ring[0], ring[1], ring[2], ring[0], ring[2], ring[3]] }
                }
              }
              for q in 0..<(tl.count / 3) {
                for k in 0..<3 {
                  let lv = tl[q * 3 + k]
                  if big { if let m = remap[lv] { I2.append(m); continue } }
                  else if let j = remapK.firstIndex(of: lv) { I2.append(remapV[j]); continue }
                  let v = Int(lv) + G.vertexBase
                  var p = SIMD3(P[v * 3], P[v * 3 + 1], P[v * 3 + 2]); if cp.leaf { p = blade ? p + cp.side * (dot(p - cp.c, cp.side) * (sc - 1)) : cp.c + (p - cp.c) * sc }
                  P2.append(p.x); P2.append(p.y); P2.append(p.z); A2.append(B.attrs[v])
                  let ni = UInt32(A2.count - 1); I2.append(ni)
                  if big { remap[lv] = ni } else { remapK.append(lv); remapV.append(ni) }
                }
              }
            }
            groups.append((start: s0, count: I2.count - s0, mat: gr.mat))
          }
        } }
        if nLeafKept < 6 || I2.isEmpty { break }
        // 꼭짓점 속성 (법선 / uv / 색 / 거칠기 / 금속) 은 원본 그대로 복사 (잎은 자리만 키움)
        let vb = B.pos.count / 3, ib = B.idx.count
        B.pos.append(contentsOf: P2); B.attrs.append(contentsOf: A2); B.idx.append(contentsOf: I2)
        B.geos.append(GeoRec(vertexBase: vb, groups: groups.map { (indexOffset: ib + $0.start, count: $0.count, mat: $0.mat) }, hasN: G.hasN))
        let lg = B.geos.count - 1
        M.lodSrc[lg] = (src: g, level: L); lods.append(lg); nLod += 1; lodTris += I2.count / 3
        M.geoLo.append(M.geoLo[g] - SIMD3(repeating: ls * sc)); M.geoHi.append(M.geoHi[g] + SIMD3(repeating: ls * sc))
      }
      M.lodOf[g] = lods
      // 12-05 밤: 원본 (L0) 잎도 2 삼각형 연 모양으로 (가운데 잎맥 접힘 0.12 W 는 몇 m 밖에선 안 보이고, 꼭짓점 법선 (n ± 0.35 w) 은 그대로라 빛 결도 같음).
      //  가까운 나무 셋이 가시성 삼각형의 40 % (원형 하나 L0 약 1 M) 였음. 그림자 지도도 같은 형상이라 같이 줄어듦. CAU_LEAFKITE=0 = 끔
      if ProcessInfo.processInfo.environment["CAU_LEAFKITE"] != "0" {
        var newGroups = B.geos[g].groups
        for (gk, gr) in G.groups.enumerated() {
          var out = [UInt32](); out.reserveCapacity(gr.count); var changed = false
          for cp in groupComps[gk] {
            var tl = [UInt32](); for q in cp.tri0..<(cp.tri0 + cp.nt) { let t = Int(groupTris[gk][q]); for k in 0..<3 { tl.append(B.idx[gr.indexOffset + t * 3 + k]) } }
            if cp.leaf && cp.nt == 4 {
              var cnt = [UInt32: Int](); for v in tl { cnt[v, default: 0] += 1 }
              let outer = cnt.filter { $0.value == 2 }.map { $0.key }
              if cnt.count == 5, cnt.values.contains(4), outer.count == 4 {
                var nb = [UInt32: [UInt32]]()
                for t in 0..<4 { let tri = Array(tl[t * 3..<t * 3 + 3]).filter { cnt[$0] == 2 }; if tri.count == 2 { nb[tri[0], default: []].append(tri[1]); nb[tri[1], default: []].append(tri[0]) } }
                var ring = [outer.min()!]; var prev = UInt32.max   /* 사전 순서와 무관하게 같은 대각선 */
                while ring.count < 4, let nx = nb[ring.last!]?.first(where: { $0 != prev && !ring.contains($0) }) { prev = ring.last!; ring.append(nx) }
                if ring.count == 4 { tl = [ring[0], ring[1], ring[2], ring[0], ring[2], ring[3]]; changed = true }
              }
            }
            out += tl
          }
          if changed { for (i, v) in out.enumerated() { B.idx[gr.indexOffset + i] = v }; newGroups[gk] = (indexOffset: gr.indexOffset, count: out.count, mat: gr.mat) }
        }
        B.geos[g].groups = newGroups
      }
    }
    M.info = String(format: "래스터 준비: 칸 나눈 형상 %d (%.1f s), 식물 LOD 형상 %d (삼각형 %d, %.1f s)", nChunked, t1.timeIntervalSince(t0), nLod, lodTris, Date().timeIntervalSince(t1))
    log(M.info)
    return M
  }
}

func octDecodeCPU(_ p: UInt32) -> SIMD3<Float> {
  var e = SIMD2<Float>(Float(p & 0xffff), Float(p >> 16)) / 65535 * 2 - 1
  var n = SIMD3<Float>(e.x, e.y, 1 - abs(e.x) - abs(e.y))
  let t = max(-n.z, 0); n.x += n.x >= 0 ? -t : t; n.y += n.y >= 0 ? -t : t; e = .zero
  return normalize(n)
}

struct ImpPassC { var vp: simd_float4x4; var camPos: SIMD4<Float>; var dirL: SIMD4<Float> }
struct ImpDrawC { var cr: SIMD4<Float>; var slot: UInt32; var p0: UInt32 = 0, p1: UInt32 = 0, p2: UInt32 = 0 }
// 셰이딩 상수 (raster.metal RShade 와 1:1)
struct RShade {
  var shadowVP: (simd_float4x4, simd_float4x4, simd_float4x4, simd_float4x4) = (matrix_identity_float4x4, matrix_identity_float4x4, matrix_identity_float4x4, matrix_identity_float4x4)
  var shadowInfo: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero)
  var probeOrigin = SIMD4<Float>(0, 0, 2, 12)
  var probeDims = SIMD4<UInt32>(1, 1, 1, 0)
  var probeLevels: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero)
  var tune = SIMD4<Float>(1.0, 0.6, 4, 0)
  var tune2 = SIMD4<Float>(1.0, 1.5, 1, 1)
  var vpJ = matrix_identity_float4x4, invVpJ = matrix_identity_float4x4, view = matrix_identity_float4x4
  var projP = SIMD4<Float>(1, 1, 0.05, 0.5)   // w = GTAO 반지름 (12-05: 1 m 는 프로브와 겹쳐 차 / 수관을 25~30 % 더 어둡게 함)
  var reflC = SIMD4<Float>(0, 0, 0, 0)   // 12-06 반사 큐브: xyz = 가운데 (그린 카메라 자리), w = 씀 (1)
  var tune3 = SIMD4<Float>(0.5, 0, 0.05, 1)   // x = 잎 그림자 법선 밀기 (텍셀 배수), y = 잎 깊이 치우침 배수, z = 그림자 깊이 치우침 (m), w = 하드웨어 기울기 치우침 상한 (텍셀).
  //  12-05 밤: 옛 값 (1.5, 1, 0.15 m, 상한 0.01 = 깊이 범위 3000 m 의 30 m) 은 해에 비스듬한 잎 / 풀잎을 그림자 지도에서 수십 cm~수 m 뒤로 밀어 수관 속 잎이 해를 받는 몫이 경로 추적 0.28 의 1.7 배 (0.47), 잔디 0.59 -> 0.92 였음. 잎 = 법선 밀기만 (얇은 면), 상한 1 텍셀
}

// 하늘 가림 프로브 자료 (data/probes/skyvis.bin, lzfse): 머리 64 B ("CAUP3 ...") + 기둥 바닥 높이 (float) + 축 열림 (+x -x +y -y) (uchar4) + (+z -z 열림, +z -z 가린 면 알베도 x2) (uchar4)
//  + 축 위를 보는 가린 면 알베도 x2 (+x -x +y -y) (uchar4) + 축 세운 / 아래 보는 가린 면 알베도 x2 (+x -x +y -y) (uchar4) + (+z -z) (uchar2) + 가린 면 평균 알베도 rgb / 쓸 수 있음 (uchar4)
//  V2 의 zw = 위를 보는 가린 면 (+z -z). 12-05 CAUP4. 12-05 밤 CAUP5: V5 4 B (zw = 위 / 옆 가린 면 잎 투과 알베도 x 2)
enum ProbeFile {
  static let levels: [Float] = [0.3, 1.2, 2.5, 4.5, 7, 10, 14, 19, 26, 35, 47, 62]
  static let x0: Float = -560, z0: Float = -230, d: Float = 2, nx = 421, nz = 456
  static func path(_ root: URL) -> URL { root.appendingPathComponent("data/probes/skyvis.bin") }
  struct Loaded { var base: [Float]; var v: Data; var v2: Data; var v3: Data; var v4: Data; var v5: Data; var a: Data; var stamp: String }
  static func load(_ root: URL) -> Loaded? {
    guard let raw = try? Data(contentsOf: path(root)), let d = try? (raw as NSData).decompressed(using: .lzfse) as Data else { return nil }
    let n = nx * nz * levels.count
    guard d.count > 64 else { return nil }
    let hdr = String(data: d.prefix(64), encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")) ?? ""
    let nb = nx * nz * 4
    guard hdr.hasPrefix("CAUP5"), d.count == 64 + nb + n * 24 else { log("프로브 파일 판 / 크기 다름 (\(hdr)) -> cau bakeprobes 로 다시 구움"); return nil }
    let base = d.subdata(in: 64..<(64 + nb)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let o = 64 + nb
    return Loaded(base: base, v: d.subdata(in: o..<(o + n * 4)), v2: d.subdata(in: (o + n * 4)..<(o + n * 8)), v3: d.subdata(in: (o + n * 8)..<(o + n * 12)), v4: d.subdata(in: (o + n * 12)..<(o + n * 16)), v5: d.subdata(in: (o + n * 16)..<(o + n * 20)), a: d.subdata(in: (o + n * 20)..<d.count), stamp: hdr)
  }
}

final class RasterRenderer {
  unowned let r: Renderer
  let device: MTLDevice
  let meta: RasterMeta
  var visPSO: MTLRenderPipelineState!, shadowPSO: MTLRenderPipelineState!, shadePSO: MTLComputePipelineState!, skyPSO: MTLComputePipelineState!
  var dsWrite: MTLDepthStencilState!, dsShadow: MTLDepthStencilState!
  var vis: MTLTexture!, gvis: MTLTexture!, depthG: MTLTexture!, prevColor: MTLTexture!, aoTex: MTLTexture!
  var gtaoPSO: MTLComputePipelineState!
  var shadowTex: MTLTexture!
  let shadowRes = 2048
  var cascadeR: [Float] = [14, 56, 220, 800]
  var cascadeAt: [SIMD3<Float>?] = [nil, nil, nil, nil]
  static let ssrLow = ProcessInfo.processInfo.environment["CAU_SSRLOW"] == "1"   // 시험: 옛 SSR 원천 (렌더 해상도 앞 장)
  static let shRedo = ProcessInfo.processInfo.environment["CAU_SHREDO"] == "1"
  var cascadeClamp: [Float] = [0.01, 0.01, 0.01, 0.01]   // 캐스케이드마다 하드웨어 기울기 치우침 상한 (깊이 단위)
  var cascadeSun: [SIMD3<Float>] = [.zero, .zero, .zero, .zero]
  var probeK1: MTLTexture!, probeK2: MTLTexture!
  var glassPSO: MTLComputePipelineState!, auxTex: MTLTexture!
  let coverage = CoverageBuffer(); var covPSO: MTLComputePipelineState!   // 12-06 가려짐 자르기 (Occlusion.swift)   // 12-05 밤: 유리 / 물 층 따로 (rasterGlass)
  var probeV: MTLTexture!, probeV2: MTLTexture!, probeV3: MTLTexture!, probeV4: MTLTexture!, probeV5: MTLTexture!, probeA: MTLTexture!, probeB: MTLTexture!
  var skyIrr: MTLTexture!, skyIrrPSO: MTLComputePipelineState!, skyIrrKey = ""
  var skyRad: MTLTexture!, skyRadPSO: MTLComputePipelineState!
  var apPSO: MTLComputePipelineState!, apIns: MTLTexture!, apTr: MTLTexture!   // 대기 원근 LUT (12-05 밤)
  var skyBuf: MTLBuffer!, skyMPSO: MTLComputePipelineState!
  var tabBuf: MTLBuffer!
  var lists: [MTLBuffer] = []; var listIdx = 0
  var scaler: MTLFXTemporalScaler?
  var RS = RShade()
  // 12-06 반사 큐브 (GTA V 식 카메라 둘레 큐브를 한 장에 한 면씩 + 거리 큐브로 광선 찾기 = Szirmay-Kalos 2005 거리 임포스터). SSR 이 못 맞힌 (화면 밖) 반사를 채움. CAU_REFLN=0 = 끔
  static let reflNoTrace = ProcessInfo.processInfo.environment["CAU_REFLTRACE"] == "0"   // 시험: 면은 그리고 찾기는 안 함 (비용 나누기)
  // 면 갱신 간격 (장): HW RT 없는 칩 (M1 / M2) 은 2 (M1 310 유리 시점: 장마다 한 면이면 셰이딩 +2.65 ms, 그중 면 그리기가 약 2/3), 나머지 1
  static let reflEvery = max(1, Int(ProcessInfo.processInfo.environment["CAU_REFLEVERY"] ?? (MTLCreateSystemDefaultDevice()?.supportsFamily(.apple9) == true ? "1" : "2")) ?? 1)
  static let reflTracked = ProcessInfo.processInfo.environment["CAU_REFLTRACK"] == "1"   // 시험: 옛 (위험 추적)
  // 12-06 반사 계단 줄이기: 거리 쌍선형 (가장자리는 가까운 쪽), 색 조회를 화소 / 장마다 텍셀 안에서 흔듦 (MetalFX 가 모음). CAU_REFLBILIN=0 / CAU_REFLJIT=0 = 옛
  static func reflConsts(_ fc: MTLFunctionConstantValues) {
    let e = ProcessInfo.processInfo.environment
    var b = e["CAU_REFLBILIN"] != "0", j = Float(e["CAU_REFLJIT"] ?? "1") ?? 1
    fc.setConstantValue(&b, type: .bool, index: 2); fc.setConstantValue(&j, type: .float, index: 3)
    var it = Int32(e["CAU_REFLITER"] ?? "12") ?? 12; fc.setConstantValue(&it, type: .int, index: 4)
  }
  static let reflN = Int(ProcessInfo.processInfo.environment["CAU_REFLN"] ?? "256") ?? 256   // 12-06: 128 -> 256 (유리 ꟻLIP 0.250 -> 0.248, M1 벽시계 / 메모리 같음)
  var reflCube: MTLTexture?, reflDist: MTLTexture!, reflFace: [MTLTexture] = [], reflDFace: [MTLTexture] = []
  var visF: MTLTexture!, gvisF: MTLTexture!, depthF: MTLTexture!, motF: MTLTexture!, auxF: MTLTexture!, aoF: MTLTexture!, reflDistPSO: MTLComputePipelineState!
  var shadePSOc: MTLComputePipelineState!, reflFence: MTLFence?
  var reflDone = 0, reflCenter = SIMD3<Float>(0, 0, 0), reflMs = 0.0
  var lodK: Float = Float(ProcessInfo.processInfo.environment["CAU_LODK"] ?? "4") ?? 4   // 잎 하나가 이 화소보다 작아지면 다음 LOD (12-04 M1 재고 3 -> 6, 12-05 먼 나무를 임포스터로 돌리고 4: 6 은 중간 나무 잎이 큰 카드로 보였음)
  var stats = (tris: 0, draws: 0, inst: 0, shadowTris: 0)
  var cullMs = 0.0

  init(r: Renderer, root: URL) throws {
    self.r = r; device = r.device; meta = r.world.rmeta!
    let lib = r.lib!
    let vd = MTLRenderPipelineDescriptor(); vd.vertexFunction = lib.makeFunction(name: "visVS"); vd.fragmentFunction = lib.makeFunction(name: "visFS")
    vd.colorAttachments[0].pixelFormat = .rg32Uint; vd.depthAttachmentPixelFormat = .depth32Float
    visPSO = try device.makeRenderPipelineState(descriptor: vd)
    let sd = MTLRenderPipelineDescriptor(); sd.vertexFunction = lib.makeFunction(name: "shadowVS"); sd.fragmentFunction = nil; sd.depthAttachmentPixelFormat = .depth32Float
    shadowPSO = try device.makeRenderPipelineState(descriptor: sd)
    do {   // 12-05 밤: 함수 상수로 측정 출력 코드를 평소엔 빼고 컴파일 (CAU_DBG 일 때만 넣음), CAU_NOGLASS=1 = 유리 / 물 층 뺀 시험
      let fc = MTLFunctionConstantValues(); var g = ProcessInfo.processInfo.environment["CAU_NOGLASS"] != "1"; var d = Renderer.dbg != 0 || ProcessInfo.processInfo.environment["CAU_DBGCODE"] == "1"
      fc.setConstantValue(&g, type: .bool, index: 0); fc.setConstantValue(&d, type: .bool, index: 1); RasterRenderer.reflConsts(fc)
      shadePSO = try device.makeComputePipelineState(function: try lib.makeFunction(name: "rasterShade", constantValues: fc))
      glassPSO = try device.makeComputePipelineState(function: try lib.makeFunction(name: "rasterGlass", constantValues: fc))
      covPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "coverageReduce")!)
    }
    skyPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "skySH")!)
    skyMPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "skyAmbM")!)
    skyIrrPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "skyIrradiance")!)
    gtaoPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "gtao")!)
    let cd = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: 16, mipmapped: false); cd.usage = [.shaderRead, .shaderWrite]; cd.storageMode = .private
    skyIrr = device.makeTexture(descriptor: cd)
    skyRadPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "skyRadCube")!)
    apPSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "apLUT")!)
    let ad = MTLTextureDescriptor(); ad.textureType = .type3D; ad.pixelFormat = .rgba16Float; ad.width = 32; ad.height = 32; ad.depth = 32; ad.usage = [.shaderRead, .shaderWrite]; ad.storageMode = .private
    apIns = device.makeTexture(descriptor: ad); apTr = device.makeTexture(descriptor: ad)
    let rd2 = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: 64, mipmapped: false); rd2.usage = [.shaderRead, .shaderWrite]; rd2.storageMode = .private
    skyRad = device.makeTexture(descriptor: rd2)
    log("MetalFX: 시간 확대 \(MTLFXTemporalScalerDescriptor.supportsDevice(device) ? "됨" : "안 됨"), 프레임 보간 \(MTLFXFrameInterpolatorDescriptor.supportsDevice(device) ? "됨" : "안 됨")")
    let d1 = MTLDepthStencilDescriptor(); d1.depthCompareFunction = .greater; d1.isDepthWriteEnabled = true; dsWrite = device.makeDepthStencilState(descriptor: d1)   // 역 Z
    let d2 = MTLDepthStencilDescriptor(); d2.depthCompareFunction = .less; d2.isDepthWriteEnabled = true; dsShadow = device.makeDepthStencilState(descriptor: d2)
    let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: shadowRes, height: shadowRes, mipmapped: false)
    td.textureType = .type2DArray; td.arrayLength = 4; td.usage = [.renderTarget, .shaderRead]; td.storageMode = .private
    shadowTex = device.makeTexture(descriptor: td)
    skyBuf = device.makeBuffer(length: (11 + 36) * 16, options: .storageModePrivate)
    tabBuf = meta.tab.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared)! }
    let cap = (r.world.instanceCount * 5 + 4096) * 4
    for _ in 0..<3 { lists.append(device.makeBuffer(length: cap, options: .storageModeShared)!) }
    loadProbes(root)
    // 12-05 임포스터 파이프라인 + 굽기
    let id = MTLRenderPipelineDescriptor(); id.vertexFunction = lib.makeFunction(name: "impVS"); id.fragmentFunction = lib.makeFunction(name: "impFS")
    id.colorAttachments[0].pixelFormat = .rg32Uint; id.depthAttachmentPixelFormat = .depth32Float; impPSO = try device.makeRenderPipelineState(descriptor: id)
    let isd = MTLRenderPipelineDescriptor(); isd.vertexFunction = lib.makeFunction(name: "impVS"); isd.fragmentFunction = lib.makeFunction(name: "impShadowFS"); isd.depthAttachmentPixelFormat = .depth32Float
    impShadowPSO = try device.makeRenderPipelineState(descriptor: isd)
    impBakePSO = try device.makeComputePipelineState(function: lib.makeFunction(name: "impBake")!)
    bakeImpostors()
    if RasterRenderer.reflN > 0 { try makeRefl(RasterRenderer.reflN) }
  }

  func bakeImpostors() {
    let t0 = Date()
    let trees = meta.objs.filter { $0.impInst >= 0 }
    for (k, o) in trees.enumerated() { o.impSlot = k }
    let A = 512, nS = max(1, trees.count)
    func arr(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: A, height: A, mipmapped: false); d.textureType = .type2DArray; d.arrayLength = nS; d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
    impA = arr(.rgba8Unorm); impN = arr(.rgba8Unorm)
    if trees.isEmpty { return }
    func tex(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: A, height: A, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
    let v = tex(.rg32Uint), dz = tex(.depth32Float)
    let lb = device.makeBuffer(length: 4 * trees.count, options: .storageModeShared)!
    for (k, o) in trees.enumerated() { lb.contents().assumingMemoryBound(to: UInt32.self)[k] = UInt32(o.impInst) }
    let W = r.world
    for (k, o) in trees.enumerated() {
      let cb = r.queue.makeCommandBuffer()!
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = v; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 4294967295, green: 4294967295, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
      rp.depthAttachment.texture = dz; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 0; rp.depthAttachment.storeAction = .dontCare
      let e = cb.makeRenderCommandEncoder(descriptor: rp)!
      e.setRenderPipelineState(visPSO); e.setDepthStencilState(dsWrite); e.setCullMode(.none)
      e.setVertexBuffer(W.posBuf, offset: 0, index: 0); e.setVertexBuffer(W.xfBuf, offset: 0, index: 1); e.setVertexBuffer(lb, offset: 0, index: 2)
      let c = o.protoC, R = o.protoR
      for j in 0..<8 { for i in 0..<8 {
        let dv = RasterRenderer.hemiOctDec(SIMD2((Float(i) + 0.5) / 8, (Float(j) + 0.5) / 8))
        let up0: SIMD3<Float> = abs(dv.y) > 0.99 ? SIMD3(0, 0, 1) : SIMD3(0, 1, 0)
        let view = lookTo(eye: c + dv * (2 * R), fwd: -dv, up: up0)
        let pr = simd_float4x4(columns: (SIMD4(1 / R, 0, 0, 0), SIMD4(0, 1 / R, 0, 0), SIMD4(0, 0, 1 / (4 * R), 0), SIMD4(0, 0, 1, 1)))   // 역 Z 정사영 (가까울수록 큼)
        var V = pr * view; e.setVertexBytes(&V, length: 64, index: 3)
        e.setViewport(MTLViewport(originX: Double(i * 64), originY: Double(j * 64), width: 64, height: 64, znear: 0, zfar: 1))
        _ = encodeDraws(e, [Batch(draws: o.lods[0], n: 1, off: k)], glass: false, frag: true)
      } }
      e.endEncoding()
      let ce = cb.makeComputeCommandEncoder()!
      var Uc = r.U; var cr = SIMD4(c, R); var sl = UInt32(k)
      ce.setComputePipelineState(impBakePSO); ce.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0)
      ce.setBuffer(W.instBuf, offset: 0, index: 2); ce.setBuffer(W.subBuf, offset: 0, index: 3); ce.setBuffer(W.matBuf, offset: 0, index: 4)
      ce.setBuffer(W.idxBuf, offset: 0, index: 5); ce.setBuffer(W.posBuf, offset: 0, index: 6); ce.setBuffer(W.attrBuf, offset: 0, index: 7)
      if let tl = r.texLib, let b = tl.buf { ce.setBuffer(b, offset: 0, index: 8); ce.useResources(tl.textures, usage: .read) } else { ce.setBuffer(W.matBuf, offset: 0, index: 8) }
      ce.setBuffer(r.classMats ?? W.matBuf, offset: 0, index: 9); ce.setBuffer(r.lampBuf ?? W.matBuf, offset: 0, index: 11)
      ce.setBuffer(W.xfBuf, offset: 0, index: 12); ce.setBytes(&cr, length: 16, index: 13); ce.setBuffer(tabBuf, offset: 0, index: 15); ce.setBytes(&sl, length: 4, index: 16)
      ce.setTexture(r.classMap ?? r.transLUT, index: 11); ce.setTexture(r.tintMap ?? r.transLUT, index: 12); ce.setTexture(v, index: 13); ce.setTexture(impA, index: 0); ce.setTexture(impN, index: 1)
      ce.dispatchThreads(MTLSize(width: A, height: A, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); ce.endEncoding()
      cb.commit(); cb.waitUntilCompleted()
      if cb.status == .error { log("임포스터 굽기 GPU 오류 \(cb.error.map { "\($0)" } ?? "?")") }
    }
    log(String(format: "나무 임포스터: 원형 %d, 지도 %dx%d x %d, %.2f s, LOD %d 단계부터", trees.count, A, A, trees.count, Date().timeIntervalSince(t0), impL))
  }
  func makeRefl(_ N: Int) throws {
    let cd = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: N, mipmapped: true); cd.usage = [.shaderRead, .shaderWrite, .pixelFormatView]; cd.storageMode = .private
    // 위험 추적 끔: 추적하면 다음 장 셰이딩이 앞 장 면 쓰기 (장 끝) 를 기다려 장 사이 겹침이 깨짐 (M1 310 유리 시점 GPU +1.3 ms 인데 벽시계 +6.7 ms). 한 장 안 차례는 펜스로, 앞 장과 겹쳐 읽는 것은 한 면 한 장 어긋남이라 둠
    if !RasterRenderer.reflTracked { cd.hazardTrackingMode = .untracked }
    let c = device.makeTexture(descriptor: cd)!
    let dd = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .r16Float, size: N, mipmapped: false); dd.usage = [.shaderRead, .shaderWrite, .pixelFormatView]; dd.storageMode = .private; if !RasterRenderer.reflTracked { dd.hazardTrackingMode = .untracked }
    reflDist = device.makeTexture(descriptor: dd)!
    reflFace = (0..<6).map { c.makeTextureView(pixelFormat: .rgba16Float, textureType: .type2D, levels: 0..<1, slices: $0..<($0 + 1))! }
    reflDFace = (0..<6).map { reflDist.makeTextureView(pixelFormat: .r16Float, textureType: .type2D, levels: 0..<1, slices: $0..<($0 + 1))! }
    func tex(_ f: MTLPixelFormat, _ u: MTLTextureUsage, _ n: Int = N) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: false); d.usage = u; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
    visF = tex(.rg32Uint, [.renderTarget, .shaderRead]); gvisF = tex(.rg32Uint, [.renderTarget, .shaderRead]); depthF = tex(.depth32Float, [.renderTarget, .shaderRead])
    motF = tex(.rg16Float, [.shaderRead, .shaderWrite]); auxF = tex(.rg16Float, [.shaderRead, .shaderWrite]); aoF = tex(.r16Float, [.shaderRead, .shaderWrite], 1)
    reflDistPSO = try device.makeComputePipelineState(function: r.lib.makeFunction(name: "reflDistK")!)
    do {   // 유리 / 물 층은 큐브에 안 그림: 비운 gvis 한 번
      let cb = r.queue.makeCommandBuffer()!; let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = gvisF; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 4294967295, green: 4294967295, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
      cb.makeRenderCommandEncoder(descriptor: rp)!.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    }
    let fc = MTLFunctionConstantValues(); var g = false, d = false; fc.setConstantValue(&g, type: .bool, index: 0); fc.setConstantValue(&d, type: .bool, index: 1); RasterRenderer.reflConsts(fc)
    shadePSOc = try device.makeComputePipelineState(function: try r.lib.makeFunction(name: "rasterShade", constantValues: fc))
    reflFence = device.makeFence()
    reflCube = c
    log("반사 큐브 \(N)² (\(RasterRenderer.reflEvery) 장에 한 면, 거리 큐브로 광선 찾기)")
  }

  // 면 f 를 카메라 자리에서 그림: 가시성 (불투명 + 임포스터) -> rasterShade (SSR / GTAO 끔, 대기 원근은 화소마다) -> 거리
  func encodeReflFace(_ cb: MTLCommandBuffer, cam: Camera, list: MTLBuffer, lp: UnsafeMutablePointer<UInt32>, off: inout Int) {
    guard let cube = reflCube else { return }
    let N = cube.width, f = Int((r.frame / UInt32(RasterRenderer.reflEvery)) % 6)
    if off + r.world.instanceCount + 64 > list.length / 4 { return }   // 목록 버퍼가 모자라면 이번 장은 건너뜀
    let t0 = Date()
    // 면 기준 (cubeDir 과 같은 규약): 앞, 오른쪽 (u 증가), 위 (v 증가)
    let F: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [(SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 1, 0)), (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)), (SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1)),
                                                     (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)), (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(0, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 1, 0))]
    let (fw, rt, up) = F[f], e = cam.pos
    let view = simd_float4x4(columns: (SIMD4(rt.x, up.x, -fw.x, 0), SIMD4(rt.y, up.y, -fw.y, 0), SIMD4(rt.z, up.z, -fw.z, 0), SIMD4(-dot(rt, e), -dot(up, e), dot(fw, e), 1)))
    let proj = perspectiveReversedInfinite(fovY: .pi / 2, aspect: 1, near: 0.05), vp = proj * view
    var batches = [Batch]()
    cull(planes: RasterRenderer.planes(vp), cam: e, pixAngle: 2 / Float(N), list: lp, off: &off, lodBias: 0, cullScale: 2, out: &batches)
    do {
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = visF; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 4294967295, green: 4294967295, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
      rp.depthAttachment.texture = depthF; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 0; rp.depthAttachment.storeAction = .store
      let en = cb.makeRenderCommandEncoder(descriptor: rp)!
      en.setRenderPipelineState(visPSO); en.setDepthStencilState(dsWrite); en.setCullMode(.none)
      en.setVertexBuffer(r.world.posBuf, offset: 0, index: 0); en.setVertexBuffer(r.world.xfBuf, offset: 0, index: 1); en.setVertexBuffer(list, offset: 0, index: 2)
      var V = vp; en.setVertexBytes(&V, length: 64, index: 3)
      _ = encodeDraws(en, batches, glass: false, frag: true)
      encodeImpostors(en, batches, shadow: false, pass: ImpPassC(vp: vp, camPos: SIMD4(e, 0), dirL: .zero), back: visPSO)
      en.endEncoding()
    }
    var Uc = r.U
    Uc.camPos = SIMD4(e, 1); Uc.camRight = SIMD4(rt, 1); Uc.camUp = SIMD4(up, r.U.camUp.w); Uc.camFwd = SIMD4(fw, r.U.camFwd.w)
    Uc.viewProj = vp; Uc.prevViewProj = vp; Uc.jitter = .zero; Uc.size = SIMD2(UInt32(N), UInt32(N)); Uc.extra.x = 1
    Uc.flags |= (64 << 8)   // 대기 원근: froxel LUT 은 본 카메라 화면 기준이라 화소마다 적분
    var Rc = RS; Rc.tune2.z = 0; Rc.tune2.w = 0; Rc.reflC = SIMD4(e, 0);   /* w = 0: 면을 그릴 땐 큐브를 안 읽음 (되먹임 없음), xyz = 거리 재는 가운데 */ Rc.vpJ = vp; Rc.invVpJ = vp.inverse; Rc.view = view; Rc.projP = SIMD4(1, 1, 0.05, RS.projP.w)
    let en = cb.makeComputeCommandEncoder()!
    bindShade(en, Uc: &Uc, R: &Rc, vis: visF, gvis: gvisF, depth: depthF, color: reflFace[f], motion: motF, aux: auxF, ao: aoF)
    en.setComputePipelineState(shadePSOc)
    en.dispatchThreads(MTLSize(width: N, height: N, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    en.setComputePipelineState(reflDistPSO); en.setBytes(&Rc, length: MemoryLayout<RShade>.stride, index: 13); en.setTexture(depthF, index: 0); en.setTexture(reflDFace[f], index: 1)
    en.dispatchThreads(MTLSize(width: N, height: N, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    if let fe = reflFence { en.updateFence(fe) }
    en.endEncoding()
    let bl = cb.makeBlitCommandEncoder()!; if let fe = reflFence { bl.waitForFence(fe) }; bl.generateMipmaps(for: cube); bl.endEncoding()
    reflDone += 1; reflCenter = e
    reflMs = Date().timeIntervalSince(t0) * 1000
  }

  static func hemiOctDec(_ uv: SIMD2<Float>) -> SIMD3<Float> { let p = uv * 2 - 1; let qx = (p.x + p.y) * 0.5, qz = (p.x - p.y) * 0.5; return normalize(SIMD3(qx, 1 - abs(qx) - abs(qz), qz)) }

  func loadProbes(_ root: URL) {
    func tex3(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ d: Int) -> MTLTexture { let t = MTLTextureDescriptor(); t.textureType = .type3D; t.pixelFormat = f; t.width = w; t.height = h; t.depth = d; t.usage = .shaderRead; t.storageMode = .shared; return device.makeTexture(descriptor: t)! }
    let L = ProbeFile.levels
    RS.probeLevels = (SIMD4(L[0], L[1], L[2], L[3]), SIMD4(L[4], L[5], L[6], L[7]), SIMD4(L[8], L[9], L[10], L[11]))
    RS.probeOrigin = SIMD4(ProbeFile.x0, ProbeFile.z0, ProbeFile.d, Float(L.count))
    if let P = ProbeFile.load(root) {
      let nx = ProbeFile.nx, nz = ProbeFile.nz, nl = L.count
      probeV = tex3(.rgba8Unorm, nx, nz, nl); probeV2 = tex3(.rgba8Unorm, nx, nz, nl); probeV3 = tex3(.rgba8Unorm, nx, nz, nl); probeA = tex3(.rgba8Unorm, nx, nz, nl)
      probeV4 = tex3(.rgba8Unorm, nx, nz, nl); probeV5 = tex3(.rgba8Unorm, nx, nz, nl)   // 12-05 CAUP5: rg = 아래 보는 가린 면 (+z -z), ba = 위 / 옆 잎 투과
      P.v5.withUnsafeBytes { probeV5.replace(region: MTLRegionMake3D(0, 0, 0, nx, nz, nl), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 4, bytesPerImage: nx * nz * 4) }
      for (t, dd) in [(probeV!, P.v), (probeV2!, P.v2), (probeV3!, P.v3), (probeV4!, P.v4)] { dd.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, nx, nz, nl), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 4, bytesPerImage: nx * nz * 4) } }
      P.a.withUnsafeBytes { probeA.replace(region: MTLRegionMake3D(0, 0, 0, nx, nz, nl), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 4, bytesPerImage: nx * nz * 4) }
      // 12-05 밤: 같은 바이트를 두 장에 묶음 (K1 = V V2 V3 V4, K2 = V5 A, 칸마다 uint 하나씩) -> 셰이딩이 칸마다 여섯 번 대신 두 번 읽음. 옛 여섯 장은 비움 (약 55 MB)
      do {
        let n = nx * nz * nl
        var k1 = [UInt32](repeating: 0, count: n * 4), k2 = [UInt32](repeating: 0, count: n * 2)
        func w(_ d: Data) -> [UInt32] { d.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) } }
        let a0 = w(P.v), a1 = w(P.v2), a2 = w(P.v3), a3 = w(P.v4), a4 = w(P.v5), a5 = w(P.a)
        for i in 0..<n { k1[i * 4] = a0[i]; k1[i * 4 + 1] = a1[i]; k1[i * 4 + 2] = a2[i]; k1[i * 4 + 3] = a3[i]; k2[i * 2] = a4[i]; k2[i * 2 + 1] = a5[i] }
        probeK1 = tex3(.rgba32Uint, nx, nz, nl); probeK2 = tex3(.rg32Uint, nx, nz, nl)
        k1.withUnsafeBytes { probeK1.replace(region: MTLRegionMake3D(0, 0, 0, nx, nz, nl), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 16, bytesPerImage: nx * nz * 16) }
        k2.withUnsafeBytes { probeK2.replace(region: MTLRegionMake3D(0, 0, 0, nx, nz, nl), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 8, bytesPerImage: nx * nz * 8) }
        probeV = tex3(.rgba8Unorm, 1, 1, 1); probeV2 = tex3(.rgba8Unorm, 1, 1, 1); probeV3 = tex3(.rgba8Unorm, 1, 1, 1); probeV4 = tex3(.rgba8Unorm, 1, 1, 1); probeV5 = tex3(.rgba8Unorm, 1, 1, 1); probeA = tex3(.rgba8Unorm, 1, 1, 1)
      }
      let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: nx, height: nz, mipmapped: false); bd.usage = .shaderRead; bd.storageMode = .shared
      probeB = device.makeTexture(descriptor: bd)!
      P.base.withUnsafeBytes { probeB.replace(region: MTLRegionMake2D(0, 0, nx, nz), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: nx * 4) }
      RS.probeDims = SIMD4(UInt32(nx), UInt32(nz), UInt32(nl), 1)
      log("하늘 가림 프로브: \(nx)x\(nz)x\(nl) (\(P.stamp))")
    } else {
      probeK1 = tex3(.rgba32Uint, 1, 1, 1); probeK2 = tex3(.rg32Uint, 1, 1, 1)
      probeV = tex3(.rgba8Unorm, 1, 1, 1); probeV2 = tex3(.rgba8Unorm, 1, 1, 1); probeV3 = tex3(.rgba8Unorm, 1, 1, 1); probeV4 = tex3(.rgba8Unorm, 1, 1, 1); probeV5 = tex3(.rg8Unorm, 1, 1, 1); probeA = tex3(.rgba8Unorm, 1, 1, 1)
      let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false); bd.usage = .shaderRead; probeB = device.makeTexture(descriptor: bd)!
      RS.probeDims = SIMD4(1, 1, 1, 0)
      log("하늘 가림 프로브 없음 (data/probes/skyvis.bin) -> 가림 없이 (cau bakeprobes 로 구움)")
    }
  }

  func resize(render rs: SIMD2<Int>, output out: SIMD2<Int>) {
    func tex(_ f: MTLPixelFormat, _ u: MTLTextureUsage) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: rs.x, height: rs.y, mipmapped: false); d.usage = u; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
    vis = tex(.rg32Uint, [.renderTarget, .shaderRead]); gvis = tex(.rg32Uint, [.renderTarget, .shaderRead]); depthG = tex(.depth32Float, [.renderTarget, .shaderRead])
    prevColor = tex(.rgba16Float, [.shaderRead])
    auxTex = tex(.rg16Float, [.shaderRead, .shaderWrite])   // 물속 길 / 깊이 (rasterShade -> rasterGlass)
    coverage.resize(device: device, render: rs)
    do { let full = ProcessInfo.processInfo.environment["CAU_AOFULL"] == "1"; let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: full ? rs.x : (rs.x + 1) / 2, height: full ? rs.y : (rs.y + 1) / 2, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; aoTex = device.makeTexture(descriptor: d) }   // 12-05 밤: GTAO 반 해상도 (CAU_AOFULL=1 = 화면 해상도)
    scaler = nil
    if MTLFXTemporalScalerDescriptor.supportsDevice(device) {
      let d = MTLFXTemporalScalerDescriptor()
      d.colorTextureFormat = .rgba16Float; d.depthTextureFormat = .depth32Float; d.motionTextureFormat = .rg16Float; d.outputTextureFormat = .rgba16Float
      d.inputWidth = rs.x; d.inputHeight = rs.y; d.outputWidth = out.x; d.outputHeight = out.y
      d.isAutoExposureEnabled = false
      scaler = d.makeTemporalScaler(device: device)
    }
    if scaler == nil { log("MetalFX 시간 확대 만들기 실패 -> 렌더 해상도 그대로") }
  }

  // 시야 6 면 (열 우선 행렬: 행 = (m[0][i], m[1][i], m[2][i], m[3][i]))
  static func planes(_ m: simd_float4x4) -> [SIMD4<Float>] {
    let r0 = SIMD4(m.columns.0.x, m.columns.1.x, m.columns.2.x, m.columns.3.x), r1 = SIMD4(m.columns.0.y, m.columns.1.y, m.columns.2.y, m.columns.3.y)
    let r2 = SIMD4(m.columns.0.z, m.columns.1.z, m.columns.2.z, m.columns.3.z), r3 = SIMD4(m.columns.0.w, m.columns.1.w, m.columns.2.w, m.columns.3.w)
    return [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2].map { $0 / max(length(SIMD3($0.x, $0.y, $0.z)), 1e-9) }
  }

  struct Batch { var draws: [RDraw]; var n: Int; var off: Int; var o: Int = 0; var lod: Int = 0; var imp = false }
  // 12-05 임포스터
  var impPSO: MTLRenderPipelineState!, impShadowPSO: MTLRenderPipelineState!, impBakePSO: MTLComputePipelineState!
  var impA: MTLTexture!, impN: MTLTexture!
  var impL = Int(ProcessInfo.processInfo.environment["CAU_IMPL"] ?? "1") ?? 1   // 이 LOD 단계부터 임포스터 후보 (99 = 끔)
  var impPx = Float(ProcessInfo.processInfo.environment["CAU_IMPPX"] ?? "32") ?? 32   // 나무 화면 반지름이 이 화소 밑이면 임포스터 (칸 64 텍셀 = 지름)
  static let rstat = ProcessInfo.processInfo.environment["CAU_RSTAT"] == "1"
  static let skipObj = ProcessInfo.processInfo.environment["CAU_SKIPOBJ"].map { $0.split(separator: ",").map(String.init) }
  // 자르기 + LOD -> 그릴 묶음 (목록 버퍼 off 부터 씀). lodBias: 그림자 먼 캐스케이드는 거칠게
  // ortho > 0: 그림자 (정사영) 텍셀 크기 m -> 화소 발자국이 거리와 무관
  func cull(planes pl: [SIMD4<Float>], cam: SIMD3<Float>, pixAngle: Float, ortho: Float = 0, list: UnsafeMutablePointer<UInt32>, off: inout Int, lodBias: Int, cullScale: Float, shadowC: Int = -1, occ: CoverageBuffer? = nil, out: inout [Batch]) {
    @inline(__always) func sphereIn(_ s: SIMD4<Float>) -> Bool { for p in pl { if p.x * s.x + p.y * s.y + p.z * s.z + p.w < -s.w { return false } }; return true }
    @inline(__always) func boxIn(_ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> Bool {
      for p in pl { let q = SIMD3(p.x >= 0 ? hi.x : lo.x, p.y >= 0 ? hi.y : lo.y, p.z >= 0 ? hi.z : lo.z); if p.x * q.x + p.y * q.y + p.z * q.z + p.w < 0 { return false } }; return true }
    var tmp = [[UInt32]](repeating: [], count: 8); var tImp = [UInt32]()
    for (oi, o) in meta.objs.enumerated() {
      if shadowC >= 0 && o.maxShadowC < shadowC { continue }
      if let sk = RasterRenderer.skipObj, sk.contains(where: { o.name.hasPrefix($0) }) { continue }   // 시험 CAU_SKIPOBJ=a,b (이름 앞부분): 비용 나누기
      if !o.chunks.isEmpty {
        var ds = [RDraw]()
        for c in o.chunks where boxIn(c.lo, c.hi) { if let oc = occ { let cc = (c.lo + c.hi) * 0.5; if oc.occluded(SIMD4(cc, simd_length(c.hi - c.lo) * 0.5)) { continue } }; ds += c.draws }
        if !ds.isEmpty { list[off] = UInt32(o.first); out.append(Batch(draws: ds, n: 1, off: off, o: oi)); off += 1 }
        continue
      }
      if o.lods.isEmpty { continue }
      for k in 0..<tmp.count { tmp[k].removeAll(keepingCapacity: true) }
      let nl = o.lods.count
      o.sph.withUnsafeBufferPointer { S in o.scale.withUnsafeBufferPointer { SC in
        func inst(_ i: Int) {
          let s = S[i]; if !sphereIn(s) { return }
          let d = max(length(SIMD3(s.x, s.y, s.z) - cam), 0.1), fp = ortho > 0 ? max(ortho, d * pixAngle) : d * pixAngle
          if s.w / fp < o.cullPx * cullScale { return }
          if let oc = occ, oc.occluded(s) { return }   // 12-06 가려짐 자르기
          var L = 0
          if o.leafSize > 0 && nl > 1 { let K = o.maxL < 99 ? 1.0 : lodK; let leafPx = o.leafSize * SC[i] / fp; L = leafPx >= K ? 0 : Int(log2(K / max(leafPx, 1e-6)).rounded(.up)); if L > o.maxL { return }; L = min(nl - 1, L) }   // 풀잎은 폭 1 화소 기준 (12-05: 4 화소면 몇 m 밖 잔디가 사라져 바닥이 밋밋)
          L = min(nl - 1, L + lodBias)
          if o.impSlot >= 0 && L >= impL && s.w / fp < impPx { tImp.append(UInt32(o.first + i)); return }   // 화면 반지름이 칸 해상도 (64 텍셀 / 지름) 보다 작을 때만: 크게 보이면 모자이크
          tmp[L].append(UInt32(o.first + i))
        }
        if o.clSph.isEmpty { for i in 0..<o.count { inst(i) } }
        else { for c in 0..<o.clSph.count {   // 무리 먼저 (시야 / 가장 큰 인스턴스의 가장 가까운 화면 크기 / 가려짐)
          let cs = o.clSph[c]; if !sphereIn(cs) { continue }
          let dn = max(length(SIMD3(cs.x, cs.y, cs.z) - cam) - cs.w, 0.1), fpn = ortho > 0 ? max(ortho, dn * pixAngle) : dn * pixAngle
          if o.clMaxR[c] / fpn < o.cullPx * cullScale { continue }
          if let oc = occ, oc.occluded(cs) { continue }
          for j in Int(o.clStart[c])..<Int(o.clStart[c + 1]) { inst(Int(o.clOrder[j])) }
        } }
      } }
      for L in 0..<nl where !tmp[L].isEmpty {
        let n = tmp[L].count
        tmp[L].withUnsafeBufferPointer { (list + off).update(from: $0.baseAddress!, count: n) }
        out.append(Batch(draws: o.lods[L], n: n, off: off, o: oi, lod: L)); off += n
      }
      if !tImp.isEmpty {
        let n = tImp.count; tImp.withUnsafeBufferPointer { (list + off).update(from: $0.baseAddress!, count: n) }
        out.append(Batch(draws: [], n: n, off: off, o: oi, lod: 7, imp: true)); off += n; tImp.removeAll(keepingCapacity: true)
      }
    }
  }

  // 임포스터 사각형 (인스턴스마다 2 삼각형). pso 를 바꾸고 끝나면 되돌림
  func encodeImpostors(_ e: MTLRenderCommandEncoder, _ batches: [Batch], shadow: Bool, pass: ImpPassC, back: MTLRenderPipelineState) {
    var P = pass; var any = false
    for b in batches where b.imp {
      if !any { e.setRenderPipelineState(shadow ? impShadowPSO : impPSO); e.setVertexBytes(&P, length: MemoryLayout<ImpPassC>.stride, index: 3); e.setFragmentTexture(impA, index: 0); any = true }
      let o = meta.objs[b.o]; var D = ImpDrawC(cr: SIMD4(o.protoC, o.protoR), slot: UInt32(o.impSlot))
      e.setVertexBytes(&D, length: MemoryLayout<ImpDrawC>.stride, index: 4)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: b.n, baseInstance: b.off); stats.draws += 1
    }
    if any { e.setRenderPipelineState(back) }
  }

  func encodeDraws(_ e: MTLRenderCommandEncoder, _ batches: [Batch], glass: Bool?, frag: Bool) -> Int {
    var tris = 0
    let ib = r.world.idxBuf!
    for b in batches where !b.imp {
      for d in b.draws {
        if let g = glass, d.glass != g { continue }
        if frag { var t = d.tab; e.setFragmentBytes(&t, length: 4, index: 0) }
        e.drawIndexedPrimitives(type: .triangle, indexCount: d.triCount * 3, indexType: .uint32, indexBuffer: ib, indexBufferOffset: d.idxStart * 4, instanceCount: b.n, baseVertex: d.vbase, baseInstance: b.off)
        tris += d.triCount * b.n; stats.draws += 1
      }
    }
    return tris
  }

  var occStats = (tested: 0, culled: 0)
  var perfX: UInt32 = 0   // 시험 깃발 (rtcap --rcfg 로 실행 중 바꿈)
  var profT = [Double](repeating: 0, count: 4)   // --prof 1: 그림자, 가시성, 셰이딩, 확대 (ms)
  func encode(_ cb0: MTLCommandBuffer, view: simd_float4x4, proj: simd_float4x4, cam: Camera) {
    var cb = r.profSplit ? r.queue.makeCommandBuffer()! : cb0   // 나눠 잴 때는 따로 (부른 쪽 명령 버퍼는 그대로 둠)
    func split(_ k: Int) { if r.profSplit { cb.commit(); cb.waitUntilCompleted(); profT[k] = (cb.gpuEndTime - cb.gpuStartTime) * 1000; cb = r.queue.makeCommandBuffer()! } }
    let U = r.U
    let list = lists[listIdx]; listIdx = (listIdx + 1) % lists.count
    let lp = list.contents().assumingMemoryBound(to: UInt32.self)
    var off = 0
    stats = (0, 0, 0, stats.shadowTris)
    let tc0 = Date()
    // 지터: 경로 추적과 같은 화소 광선 (gid + 0.5 + jitter) -> 투영을 그만큼 옮김
    var pj = proj; pj.columns.2.x -= 2 * U.jitter.x / Float(r.renderSize.x); pj.columns.2.y += 2 * U.jitter.y / Float(r.renderSize.y)
    let vpJ = pj * view
    RS.vpJ = vpJ; RS.invVpJ = vpJ.inverse; RS.view = view; RS.projP = SIMD4(proj.columns.0.x, proj.columns.1.y, 0.05, RS.projP.w)
    let pixAngle = 2 * tan(cam.fovY / 2) / Float(r.renderSize.y)
    var batches = [Batch]()
    coverage.prepare(view: view, proj: proj, near: 0.05)
    cull(planes: RasterRenderer.planes(proj * view), cam: cam.pos, pixAngle: pixAngle, list: lp, off: &off, lodBias: 0, cullScale: 1, occ: coverage.valid ? coverage : nil, out: &batches)
    occStats = coverage.stats
    if RasterRenderer.rstat && r.frame % 30 == 0 {   // 측정: 물체별 삼각형 (LOD 단계별 인스턴스 수)
      var by = [Int: (t: Int, n: [Int])]()
      for b in batches { var e = by[b.o] ?? (0, [0, 0, 0, 0, 0]); e.t += b.draws.reduce(0) { $0 + $1.triCount } * b.n; e.n[min(b.lod, 4)] += b.n; by[b.o] = e }
      log("래스터 물체별 삼각형: " + by.sorted { $0.value.t > $1.value.t }.prefix(14).map { String(format: "%@ %.2fM %@", meta.objs[$0.key].name, Double($0.value.t) / 1e6, $0.value.n.map(String.init).joined(separator: "/")) }.joined(separator: ", "))
    }
    // 그림자 캐스케이드: 해가 바뀌었거나 카메라가 반지름의 20 % 넘게 움직인 것만 (프레임마다 하나, 처음엔 다)
    let sunD = SIMD3(U.sunDir.x, U.sunDir.y, U.sunDir.z)
    var redo = [Int]()
    if RasterRenderer.shRedo { for c in 0..<4 { cascadeAt[c] = nil } }   // 시험 CAU_SHREDO=1: 그림자 지도를 장마다 다시 그림 (비용 재기)
    for c in 0..<4 { if cascadeAt[c] == nil || simd_distance(cascadeSun[c], sunD) > 1e-4 || simd_distance(cascadeAt[c]!, cam.pos) > cascadeR[c] * 0.2 { redo.append(c) } }
    if cascadeAt.contains(where: { $0 != nil }) && redo.count > 1 && !redo.contains(where: { cascadeAt[$0] == nil || simd_distance(cascadeSun[$0], sunD) > 1e-4 }) { redo = [redo[0]] }
    var shadowBatches = [(Int, [Batch], simd_float4x4)]()
    for c in redo {
      let R = cascadeR[c], texel = 2 * R / Float(shadowRes)
      let up: SIMD3<Float> = abs(sunD.y) > 0.99 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
      let lv0 = lookTo(eye: .zero, fwd: -sunD, up: up)
      var cl = lv0 * SIMD4(cam.pos, 1); cl.x = (cl.x / texel).rounded() * texel; cl.y = (cl.y / texel).rounded() * texel   // 텍셀에 붙임 (흔들림 없음)
      let ctr = simd_inverse(lv0) * SIMD4(cl.x, cl.y, cl.z, 1)
      let eye = SIMD3(ctr.x, ctr.y, ctr.z) + sunD * 1500
      let lv = lookTo(eye: eye, fwd: -sunD, up: up)
      let n: Float = 0, f: Float = 3000
      let pr = simd_float4x4(columns: (SIMD4(1 / R, 0, 0, 0), SIMD4(0, 1 / R, 0, 0), SIMD4(0, 0, -1 / (f - n), 0), SIMD4(0, 0, -n / (f - n), 1)))
      let vp = pr * lv
      var sb = [Batch]()
      cull(planes: RasterRenderer.planes(vp), cam: cam.pos, pixAngle: pixAngle, ortho: texel, list: lp, off: &off, lodBias: 0, cullScale: 1, shadowC: c, out: &sb)
      shadowBatches.append((c, sb, vp))
      cascadeAt[c] = cam.pos; cascadeSun[c] = sunD
      setCascade(c, vp, SIMD4(texel, RS.tune3.z / (f - n) + texel * 0.5 / (f - n), 1, R)); cascadeClamp[c] = RS.tune3.w * texel / (f - n)
    }
    cullMs = Date().timeIntervalSince(tc0) * 1000
    // 그림자 지도
    for (c, sb, vp) in shadowBatches {
      let rp = MTLRenderPassDescriptor(); rp.depthAttachment.texture = shadowTex; rp.depthAttachment.slice = c; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .store
      let e = cb.makeRenderCommandEncoder(descriptor: rp)!
      e.setRenderPipelineState(shadowPSO); e.setDepthStencilState(dsShadow); e.setCullMode(.none); e.setDepthBias(1, slopeScale: 2, clamp: cascadeClamp[c])
      e.setVertexBuffer(r.world.posBuf, offset: 0, index: 0); e.setVertexBuffer(r.world.xfBuf, offset: 0, index: 1); e.setVertexBuffer(list, offset: 0, index: 2)
      var V = vp; e.setVertexBytes(&V, length: 64, index: 3)
      stats.shadowTris = encodeDraws(e, sb, glass: false, frag: false)
      encodeImpostors(e, sb, shadow: true, pass: ImpPassC(vp: vp, camPos: SIMD4(0, 0, 0, 1), dirL: SIMD4(sunD, 0)), back: shadowPSO)
      e.endEncoding()
    }
    split(0)
    // 가시성: 불투명
    do {
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = vis; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 4294967295, green: 4294967295, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
      rp.depthAttachment.texture = r.depth; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 0; rp.depthAttachment.storeAction = .store
      let e = cb.makeRenderCommandEncoder(descriptor: rp)!
      e.setRenderPipelineState(visPSO); e.setDepthStencilState(dsWrite); e.setCullMode(.none)
      e.setVertexBuffer(r.world.posBuf, offset: 0, index: 0); e.setVertexBuffer(r.world.xfBuf, offset: 0, index: 1); e.setVertexBuffer(list, offset: 0, index: 2)
      var V = vpJ; e.setVertexBytes(&V, length: 64, index: 3)
      stats.tris = encodeDraws(e, batches, glass: false, frag: true)
      encodeImpostors(e, batches, shadow: false, pass: ImpPassC(vp: vpJ, camPos: SIMD4(cam.pos, 0), dirL: .zero), back: visPSO)
      e.endEncoding()
    }
    // 유리 / 물 한 겹: 불투명 깊이를 복사해 그 앞 가장 가까운 것
    do {
      let bl = cb.makeBlitCommandEncoder()!; bl.copy(from: r.depth, to: depthG); bl.endEncoding()
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = gvis; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 4294967295, green: 4294967295, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
      rp.depthAttachment.texture = depthG; rp.depthAttachment.loadAction = .load; rp.depthAttachment.storeAction = .dontCare
      let e = cb.makeRenderCommandEncoder(descriptor: rp)!
      e.setRenderPipelineState(visPSO); e.setDepthStencilState(dsWrite); e.setCullMode(.none)
      e.setVertexBuffer(r.world.posBuf, offset: 0, index: 0); e.setVertexBuffer(r.world.xfBuf, offset: 0, index: 1); e.setVertexBuffer(list, offset: 0, index: 2)
      var V = vpJ; e.setVertexBytes(&V, length: 64, index: 3)
      stats.tris += encodeDraws(e, batches, glass: true, frag: true)
      e.endEncoding()
    }
    split(1)
    // 하늘빛 SH + 셰이딩
    do {
      var Uc = r.U
      let e = cb.makeComputeCommandEncoder()!
      e.setComputePipelineState(skyPSO); e.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0); e.setBuffer(skyBuf, offset: 0, index: 1)
      e.setTexture(r.transLUT, index: 0); e.setTexture(r.skyLUT, index: 2)
      e.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
      // 하늘 조도 큐브 (16x16x6, 법선마다 위 반구 하늘을 256 방향으로 직접 적분): 해 / 하늘 값이 바뀌었거나 8 프레임마다 (구름 흐름)
      let key = "\(Uc.sunDir) \(Uc.atmo) \(Uc.clouds.x) \(Uc.clouds.y) \(Uc.camFwd.w) \(Uc.sunIllum.w)"
      if key != skyIrrKey || r.frame % 8 == 0 {
        skyIrrKey = key
        e.setComputePipelineState(skyIrrPSO); e.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0); e.setTexture(skyIrr, index: 0); e.setTexture(r.transLUT, index: 1); e.setTexture(r.skyLUT, index: 2)
        e.dispatchThreads(MTLSize(width: 16, height: 16, depth: 6), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        e.setComputePipelineState(skyRadPSO); e.setTexture(skyRad, index: 0)
        e.dispatchThreads(MTLSize(width: 64, height: 64, depth: 6), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        e.memoryBarrier(scope: .textures)
        e.setComputePipelineState(skyMPSO); e.setBuffer(skyBuf, offset: 0, index: 1); e.setTexture(skyRad, index: 0)   // 방향 있는 하늘 가림 표 (12-05)
        e.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
      }
      e.setComputePipelineState(apPSO); e.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0); e.setTexture(r.transLUT, index: 0); e.setTexture(r.msLUT, index: 1); e.setTexture(apIns, index: 2); e.setTexture(apTr, index: 3)
      e.dispatchThreads(MTLSize(width: 32, height: 32, depth: 32), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))   // 대기 원근 LUT (장마다: 보는 방향 따라 칸이 바뀜)
      if coverage.on && coverage.w > 0 {   // 가려짐 자르기: 이 장 깊이를 칸마다 가장 먼 값으로 (다음 장 CPU 가 읽음)
        let (cbuf, ci) = coverage.beginWrite(vp: vpJ, frame: Int(r.frame))
        var dim = SIMD2<UInt32>(UInt32(coverage.w), UInt32(coverage.h))
        e.setComputePipelineState(covPSO); e.setTexture(r.depth, index: 0); e.setBuffer(cbuf, offset: 0, index: 0); e.setBytes(&dim, length: 8, index: 1)
        e.dispatchThreads(MTLSize(width: coverage.w, height: coverage.h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        let cov = coverage; cb.addCompletedHandler { _ in cov.markReady(ci) }
      }
      if RS.tune2.w > 0.5 {   // GTAO (깊이만 읽음)
        e.setComputePipelineState(gtaoPSO); e.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0); e.setBytes(&RS, length: MemoryLayout<RShade>.stride, index: 13)
        e.setTexture(r.depth, index: 0); e.setTexture(aoTex, index: 1)
        e.dispatchThreads(MTLSize(width: aoTex.width, height: aoTex.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
      }
      e.memoryBarrier(scope: .buffers); e.memoryBarrier(scope: .textures)
      RS.reflC = reflCube != nil && reflDone >= 6 && !RasterRenderer.reflNoTrace ? SIMD4(reflCenter, 1) : .zero
      bindShade(e, Uc: &Uc, R: &RS, vis: vis, gvis: gvis, depth: r.depth, color: r.color, motion: r.motion, aux: auxTex, ao: aoTex)
      e.setComputePipelineState(shadePSO)
      e.dispatchThreads(MTLSize(width: r.renderSize.x, height: r.renderSize.y, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
      if ProcessInfo.processInfo.environment["CAU_NOGLASS"] != "1" {   // 유리 / 물 한 겹 (rasterShade 가 쓴 color / aux 위에)
        e.memoryBarrier(scope: .textures)
        e.setComputePipelineState(glassPSO)
        e.dispatchThreads(MTLSize(width: r.renderSize.x, height: r.renderSize.y, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
      }
      e.endEncoding()
    }
    if scaler == nil || RasterRenderer.ssrLow { let bl = cb.makeBlitCommandEncoder()!; bl.copy(from: r.color, to: prevColor); bl.endEncoding() }   // 다음 프레임 SSR 용 (MetalFX 없을 때만)
    if reflCube != nil && r.frame % UInt32(RasterRenderer.reflEvery) == 0 { encodeReflFace(cb, cam: cam, list: list, lp: lp, off: &off) }   // 12-06 반사 큐브 한 면 (다음 장부터 씀)
    split(2)
    // MetalFX 시간 확대 -> r.output
    if let sc = scaler {
      sc.colorTexture = r.color; sc.depthTexture = r.depth; sc.motionTexture = r.motion; sc.outputTexture = r.output
      sc.inputContentWidth = r.renderSize.x; sc.inputContentHeight = r.renderSize.y
      sc.jitterOffsetX = U.jitter.x; sc.jitterOffsetY = U.jitter.y; sc.motionVectorScaleX = 1; sc.motionVectorScaleY = 1
      sc.reset = r.resetHistory; sc.isDepthReversed = true
      sc.encode(commandBuffer: cb)
    }
    if r.profSplit { cb.commit(); cb.waitUntilCompleted(); profT[3] = (cb.gpuEndTime - cb.gpuStartTime) * 1000 }
    stats.inst = off
  }

  // 셰이딩 커널 묶음 (rasterShade / rasterGlass 같은 자리). 본 화면과 반사 큐브 면이 같이 씀
  func bindShade(_ e: MTLComputeCommandEncoder, Uc: inout Uniforms, R: inout RShade, vis: MTLTexture, gvis: MTLTexture, depth: MTLTexture, color: MTLTexture, motion: MTLTexture, aux: MTLTexture, ao: MTLTexture) {
    e.setBytes(&Uc, length: MemoryLayout<Uniforms>.stride, index: 0)
    let W = r.world
    e.setBuffer(W.instBuf, offset: 0, index: 2); e.setBuffer(W.subBuf, offset: 0, index: 3); e.setBuffer(W.matBuf, offset: 0, index: 4)
    e.setBuffer(W.idxBuf, offset: 0, index: 5); e.setBuffer(W.posBuf, offset: 0, index: 6); e.setBuffer(W.attrBuf, offset: 0, index: 7)
    if let tl = r.texLib, let b = tl.buf { e.setBuffer(b, offset: 0, index: 8); e.useResources(tl.textures, usage: .read) } else { e.setBuffer(W.matBuf, offset: 0, index: 8) }
    e.setBuffer(r.classMats ?? W.matBuf, offset: 0, index: 9); e.setBuffer(r.lampBuf ?? W.matBuf, offset: 0, index: 11)
    e.setBuffer(W.xfBuf, offset: 0, index: 12); e.setBytes(&R, length: MemoryLayout<RShade>.stride, index: 13); e.setBuffer(skyBuf, offset: 0, index: 14); e.setBuffer(W.prevXfBuf ?? W.xfBuf, offset: 0, index: 16); e.setBuffer(tabBuf, offset: 0, index: 15)
    e.setTexture(r.transLUT, index: 0); e.setTexture(r.msLUT, index: 1); e.setTexture(r.skyLUT, index: 2); e.setTexture(color, index: 3); e.setTexture(motion, index: 5)
    e.setTexture(r.classMap ?? r.transLUT, index: 11); e.setTexture(r.tintMap ?? r.transLUT, index: 12)
    e.setTexture(vis, index: 13); e.setTexture(gvis, index: 15); e.setTexture(shadowTex, index: 16)
    e.setTexture(probeV, index: 17); e.setTexture(probeA, index: 18); e.setTexture(probeB, index: 19); e.setTexture(probeV2, index: 20); e.setTexture(probeV3, index: 21); e.setTexture(skyIrr, index: 22)
    e.setTexture(depth, index: 23); e.setTexture(scaler != nil && !RasterRenderer.ssrLow ? r.output : prevColor, index: 24);   /* 12-05 밤: SSR 은 앞 장 MetalFX 출력 (화면 해상도, 지터 없음) 에서 읽음. 렌더 해상도 앞 장이면 물 반사가 흐렸음 (고주파 PT 의 1/3) */ e.setTexture(ao, index: 25); e.setTexture(skyRad, index: 26); e.setTexture(probeV4, index: 27); e.setTexture(probeV5, index: 28); e.setTexture(impA, index: 29); e.setTexture(impN, index: 30)
    e.setTexture(apIns, index: 4); e.setTexture(apTr, index: 6); e.setTexture(probeK1, index: 7); e.setTexture(probeK2, index: 8); e.setTexture(aux, index: 9)
    e.setTexture(reflCube ?? skyRad, index: 10); e.setTexture(reflCube != nil ? reflDist : skyRad, index: 14)   // 12-06 반사 큐브 + 거리
  }

  func setCascade(_ c: Int, _ vp: simd_float4x4, _ info: SIMD4<Float>) {
    switch c { case 0: RS.shadowVP.0 = vp; RS.shadowInfo.0 = info; case 1: RS.shadowVP.1 = vp; RS.shadowInfo.1 = info; case 2: RS.shadowVP.2 = vp; RS.shadowInfo.2 = info; default: RS.shadowVP.3 = vp; RS.shadowInfo.3 = info }
  }
}
