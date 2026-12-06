// 12-06 물리 = Jolt Physics 5.7 (MIT, third_party/jolt, C 다리 app/physics/jolt_c.h). docs/ARCHITECTURE.md 6 번 "물리 = Jolt".
//  시간 / 조명처럼 게임 시스템 하나: Simulation (Sim.swift) 고정 60 Hz 틱에서 캐릭터 -> 물리 단계 -> 동적 몸체 변환을 렌더 (World.setTransform) 로.
//  1) 정적 충돌 세계: World.upload 가 GPU 충돌 구조 (BLAS) 에 넣는 것과 같은 물체 (RasterPrep.collides: 식물 / 대용 / 먼 땅 뺌).
//     형상 (MeshBuilder 형상) 하나 = Jolt MeshShape 하나 (인스턴스끼리 공유), 인스턴스 = 정적 몸체 (자리 / 회전 / 크기, user = 안정 ID).
//     꼭짓점 / 색인은 GPU 공유 버퍼 (posBuf / idxBuf) 를 그대로 읽음 (CPU 사본 없음).
//  2) 구운 형상: data/cooked/physics_raster.bin / physics_pt.bin (렌더러마다, Jolt 직렬화, 열쇠 = 충돌 형상 내용 SHA-256). 맞으면 짓지 않고 읽음. 세계 팩 (world.pack) 과 같은 폴더, 따로 파일
//     (팩 형식을 건드리지 않음, 앱 번들은 make_app 이 같이 넣음).
//  3) 캐릭터: Jolt CharacterVirtual (캡슐 r 0.3, 키 1.75, 계단 0.4 m, 경사 50 도, 벽 미끄러짐, 동적 몸체 밀기). 날기 모드 / 끔이면 옛 GPU 광선 질의 길 (Sim.swift).
//  4) 동적 몸체 시범: app/physics/props.json 의 안정 ID (놓인 물체) -> 볼록 껍질 동적 몸체. 떨어지고 밀림, G 키 = 보는 물체 밀기
//  끄기: 설정 "물리" 끔 / CAU_PHYS=0 (옛 걷기 길, 동적 몸체 그대로 멈춤). 짓기는 뒤 스레드 (그동안 옛 길로 걸음)
import Foundation
import simd
import CryptoKit

/// World.upload 가 남기는 충돌 원본 (형상 범위 + 물체 -> 형상 / 인스턴스 범위)
struct CollisionSrc {
  var objGeo = [Int32](), objFirst = [Int](), objCount = [Int32](), objColl = [Bool]()
  var vb = [Int32](), vEnd = [Int32](), grStart = [Int32](), grOff = [Int32](), grCnt = [Int32]()
  init(_ B: MeshBuilder, objFirst f: [Int], nVerts: Int) {
    objFirst = f
    for o in B.objs { objGeo.append(Int32(o.geo)); objCount.append(Int32(o.xforms.count)); objColl.append(RasterPrep.collides(o.name)) }
    for (g, G) in B.geos.enumerated() {
      vb.append(Int32(G.vertexBase)); vEnd.append(Int32(g + 1 < B.geos.count ? B.geos[g + 1].vertexBase : nVerts))
      grStart.append(Int32(grOff.count)); for gr in G.groups { grOff.append(Int32(gr.indexOffset)); grCnt.append(Int32(gr.count)) }
    }
    grStart.append(Int32(grOff.count))
  }
}

final class Physics {
  static var shared: Physics?
  static var memSteps = ""
  /// 설정 "physics" (기본 켬), CAU_PHYS=0 이면 끔
  static var enabled: Bool = ProcessInfo.processInfo.environment["CAU_PHYS"].map { $0 != "0" } ?? GameSettings.get("physics", true)
  static let eyeH: Float = 1.65
  let w: OpaquePointer
  var info = ""
  var synced = false, groundState: Int32 = 3, footVel = SIMD3<Float>(0, 0, 0)
  struct Dyn { var body: UInt32; var inst: Int; var id: UInt64; var M0: simd_float4x4; var c0: SIMD3<Float>; var awake: Bool; var label: String }
  var dyns = [Dyn]()
  var bodyToDyn = [UInt64: Int]()   // 안정 ID -> dyns 차례
  weak var world: World?

  private init(_ w: OpaquePointer) { self.w = w }
  deinit { jp_destroy(w) }

  static var cachePath: String { CG_ROOT + "/native/data/cooked/physics_" + (World.raster ? "raster" : "pt") + ".bin" }   /* 렌더러마다 (래스터 준비가 형상 차례 / 내용을 바꿔 열쇠가 다름) */
  static var propsPath: String { CG_ROOT + "/native/app/physics/props.json" }

  /// 뒤 스레드에서 짓고, 끝나면 주 스레드에서 shared 에 둠
  static func start(_ world: World) {
    guard shared == nil, world.physSrc != nil, ProcessInfo.processInfo.environment["CAU_PHYS"] != "0" else { return }   /* CAU_PHYS=0 = 아예 안 지음 (옛 길, 메모리 비교용) */
    let src = world.physSrc!
    if ProcessInfo.processInfo.environment["CAU_PHYSSYNC"] == "1" { let p = build(world, src); shared = p; log(p.info); log(memSteps); return }   /* 재기: 주 스레드에서 (렌더와 안 섞인 메모리 / 시간) */
    DispatchQueue.global(qos: .userInitiated).async {
      let p = build(world, src)
      DispatchQueue.main.async { shared = p; log(p.info); log(memSteps) }
    }
  }

  // MARK: 짓기
  static func build(_ world: World, _ S: CollisionSrc) -> Physics {
    let t0 = Date(), m0 = footGB()
    // 동적 시범 물체 (안정 ID)
    var dynCfg = [UInt64: (mass: Float, friction: Float, rest: Float)]()
    if let d = FileManager.default.contents(atPath: propsPath), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let L = J["dynamic"] as? [[String: Any]] {
      for e in L { guard let s = e["id"] as? String, let id = UInt64(s, radix: 16) else { continue }
        dynCfg[id] = (Float(e["mass"] as? Double ?? 20), Float(e["friction"] as? Double ?? 0.6), Float(e["restitution"] as? Double ?? 0.1)) }
    }
    // 충돌 인스턴스와 쓰인 형상 (처음 쓰인 차례 = 형상 표 차례)
    var geoOrder = [Int32](), geoSlot = [Int32: Int32]()
    var insts = [(inst: Int, geo: Int32)]()
    var dynInsts = [(inst: Int, geo: Int32)]()
    for oi in 0..<S.objGeo.count where S.objColl[oi] {
      let g = S.objGeo[oi]
      for k in 0..<Int(S.objCount[oi]) {
        let i = S.objFirst[oi] + k; guard i < world.instXf.count, i < world.instIDs.count else { continue }
        if dynCfg[world.instIDs[i]] != nil { dynInsts.append((i, g)); continue }
        if geoSlot[g] == nil { geoSlot[g] = Int32(geoOrder.count); geoOrder.append(g) }
        insts.append((i, g))
      }
    }
    let P = world.posBuf.contents().assumingMemoryBound(to: Float.self), I = world.idxBuf.contents().assumingMemoryBound(to: UInt32.self)
    func tris(_ g: Int32) -> [UInt32] {
      var t = [UInt32](); let a = Int(S.grStart[Int(g)]), b = Int(S.grStart[Int(g) + 1])
      for k in a..<b { let o = Int(S.grOff[k]), n = Int(S.grCnt[k]); t.append(contentsOf: UnsafeBufferPointer(start: I + o, count: n)) }
      return t
    }
    // 열쇠: 형상 내용 (꼭짓점 + 색인) + 다리 판
    var h = SHA256(); h.update(data: Data("jolt5.7 cau1 r0.02".utf8))
    var nTris = 0
    for g in geoOrder {
      let v0 = Int(S.vb[Int(g)]), v1 = Int(S.vEnd[Int(g)])
      h.update(bufferPointer: UnsafeRawBufferPointer(start: P + v0 * 3, count: (v1 - v0) * 12))
      let a = Int(S.grStart[Int(g)]), b = Int(S.grStart[Int(g) + 1])
      for k in a..<b { let o = Int(S.grOff[k]), n = Int(S.grCnt[k]); nTris += n / 3; h.update(bufferPointer: UnsafeRawBufferPointer(start: I + o, count: n * 4)) }
    }
    let key = h.finalize().map { String(format: "%02x", $0) }.joined()
    let tKey = Date()
    let nBodiesEst = insts.count * 2 + dynInsts.count + 4096
    var w = jp_create(Int32(min(nBodiesEst, 1 << 22)), 0)!
    var cacheNote = "구운 형상 읽음"
    let mBefore = footGB()
    let nLoaded = jp_shapes_load(w, cachePath, key)
    let mLoad = footGB()
    if nLoaded != Int32(geoOrder.count) {
      if nLoaded >= 0 { cacheNote = "구운 형상 수 다름 -> 새로 지음" } else { cacheNote = "구운 형상 없음 / 낡음 -> 새로 지음" }
      if nLoaded > 0 { jp_destroy(w); w = jp_create(Int32(min(nBodiesEst, 1 << 22)), 0)! }   /* 일어나지 않아야 함 (열쇠가 맞는데 수가 다름) */
      for g in geoOrder {
        let v0 = Int(S.vb[Int(g)]), v1 = Int(S.vEnd[Int(g)]); let t = tris(g)
        _ = t.withUnsafeBufferPointer { jp_shape_mesh(w, P + v0 * 3, Int32(v1 - v0), $0.baseAddress, Int32(t.count / 3)) }
      }
      try? FileManager.default.createDirectory(atPath: (cachePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
      if jp_shapes_save(w, cachePath, key) == 0 { log("물리: 구운 형상 쓰기 실패 \(String(cString: jp_last_error(w)))") }
    }
    let tShapes = Date(), mShapes = footGB()
    let p = Physics(w); p.world = world
    // 정적 몸체
    var nBodies = 0, nScaled = 0, nBaked = 0
    for (i, g) in insts {
      let M = world.instXf[i]; let id = world.instIDs[i]
      let hd = geoSlot[g]!
      if let (pos, q, s) = decompose(M) {
        if abs(s.x - 1) > 1e-4 || abs(s.y - 1) > 1e-4 || abs(s.z - 1) > 1e-4 { nScaled += 1 }
        nBodies += Int(jp_static_add(w, hd, a3(pos), [q.imag.x, q.imag.y, q.imag.z, q.real], a3(s), id))
      } else {   // 기운 (shear) 변환: 꼭짓점을 세계로 옮겨 이 인스턴스만의 메시
        let v0 = Int(S.vb[Int(g)]), v1 = Int(S.vEnd[Int(g)]); var V = [Float](); V.reserveCapacity((v1 - v0) * 3)
        for v in v0..<v1 { let q = M * SIMD4(P[v * 3], P[v * 3 + 1], P[v * 3 + 2], 1); V += [q.x, q.y, q.z] }
        let t = tris(g)
        let hb = V.withUnsafeBufferPointer { vp in t.withUnsafeBufferPointer { jp_shape_mesh(w, vp.baseAddress, Int32(v1 - v0), $0.baseAddress, Int32(t.count / 3)) } }
        nBodies += Int(jp_static_add(w, hb, [0, 0, 0], [0, 0, 0, 1], [1, 1, 1], id)); nBaked += 1
      }
    }
    jp_static_flush(w)
    let tStatic = Date()
    // 동적 몸체: 그 인스턴스 형상의 세계 꼭짓점 -> 볼록 껍질 (가운데 기준)
    for (i, g) in dynInsts {
      let M = world.instXf[i], id = world.instIDs[i], cfg = dynCfg[id]!
      let v0 = Int(S.vb[Int(g)]), v1 = Int(S.vEnd[Int(g)])
      var W = [SIMD3<Float>](); W.reserveCapacity(v1 - v0)
      var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
      for v in v0..<v1 { let q = M * SIMD4(P[v * 3], P[v * 3 + 1], P[v * 3 + 2], 1); let s = SIMD3(q.x, q.y, q.z); W.append(s); lo = simd_min(lo, s); hi = simd_max(hi, s) }
      let c = (lo + hi) * 0.5
      var pts = [Float](); pts.reserveCapacity(W.count * 3); for s in W { pts += [s.x - c.x, s.y - c.y, s.z - c.z] }
      let hd = pts.withUnsafeBufferPointer { jp_shape_hull(w, $0.baseAddress, Int32(W.count)) }
      guard hd >= 0 else { log("물리: 볼록 껍질 실패 \(world.label(ofInstance: i)) \(String(cString: jp_last_error(w)))"); continue }
      let b = jp_dynamic_add(w, hd, a3(c), [0, 0, 0, 1], cfg.mass, cfg.friction, cfg.rest, id)
      guard b != 0xffffffff else { continue }
      p.bodyToDyn[id] = p.dyns.count
      p.dyns.append(Dyn(body: b, inst: i, id: id, M0: M, c0: c, awake: true, label: world.label(ofInstance: i)))
    }
    // 캐릭터 (자리는 처음 걸을 때 맞춤)
    jp_char_create(w, 0.3, 1.75, [0, -1000, 0], 50, 0.4, 70, 300)
    let missing = dynCfg.count - p.dyns.count
    memSteps = String(format: "메모리 단계: 시작 %.3f, 열쇠 뒤 / 세계 만든 뒤 %.3f, 형상 읽은 뒤 %.3f, 형상 끝 %.3f, 끝 %.3f GB", m0, mBefore, mLoad, mShapes, footGB())
    p.info = String(format: "물리 (Jolt 5.7): %@, 형상 %d (삼각형 %d, Jolt %.0f MB), 정적 몸체 %d (크기 바꿈 %d, 기운 변환 구움 %d), 동적 %d%@ | 열쇠 %.2f s, 형상 %.2f s, 몸체 %.2f s, 전체 %.2f s | 메모리 %.2f -> 형상 뒤 %.2f -> 끝 %.2f GB",
                    cacheNote, geoOrder.count, nTris, Double(jp_shapes_bytes(w)) / 1e6, nBodies, nScaled, nBaked, p.dyns.count, missing > 0 ? " (props.json 에서 못 찾음 \(missing))" : "",
                    tKey.timeIntervalSince(t0), tShapes.timeIntervalSince(tKey), tStatic.timeIntervalSince(tShapes), Date().timeIntervalSince(t0), m0, mShapes, footGB())
    return p
  }

  /// 물체 -> 세계 변환을 자리 / 회전 / 크기로 (기울어짐이 있으면 nil). 거울 (행렬식 < 0) 은 x 크기를 음수로
  static func decompose(_ M: simd_float4x4) -> (SIMD3<Float>, simd_quatf, SIMD3<Float>)? {
    var c0 = SIMD3(M.columns.0.x, M.columns.0.y, M.columns.0.z), c1 = SIMD3(M.columns.1.x, M.columns.1.y, M.columns.1.z), c2 = SIMD3(M.columns.2.x, M.columns.2.y, M.columns.2.z)
    var s = SIMD3(length(c0), length(c1), length(c2))
    guard s.x > 1e-6, s.y > 1e-6, s.z > 1e-6 else { return nil }
    c0 /= s.x; c1 /= s.y; c2 /= s.z
    if abs(dot(c0, c1)) > 2e-3 || abs(dot(c0, c2)) > 2e-3 || abs(dot(c1, c2)) > 2e-3 { return nil }
    if dot(cross(c0, c1), c2) < 0 { c0 = -c0; s.x = -s.x }
    let q = simd_quatf(simd_float3x3(c0, c1, c2)).normalized
    return (SIMD3(M.columns.3.x, M.columns.3.y, M.columns.3.z), q, s)
  }

  // MARK: 캐릭터 (PlayerController 가 부름). 처리했으면 true
  var active: Bool { Physics.enabled }
  func drive(_ pl: PlayerController, _ c: inout SimContext, _ dt: Float) -> Bool {
    guard Physics.enabled, pl.walk else { synced = false; return false }
    if !synced { jp_char_set(w, a3(pl.pos - SIMD3(0, Physics.eyeH, 0))); synced = true; pl.velY = 0 }
    let keys = c.input.keys
    let speed: Float = 1.4 * (keys.contains(56) || keys.contains(60) ? 3.6 : 1)
    let f = SIMD3<Float>(sin(c.input.yaw), 0, -cos(c.input.yaw)), rgt = SIMD3<Float>(cos(c.input.yaw), 0, sin(c.input.yaw))
    var mv = SIMD3<Float>(0, 0, 0)
    if keys.contains(13) { mv += f }; if keys.contains(1) { mv -= f }; if keys.contains(2) { mv += rgt }; if keys.contains(0) { mv -= rgt }
    let v = simd_length(mv) > 0 ? normalize(mv) * speed : .zero
    var fa = [Float](repeating: 0, count: 3), va = [Float](repeating: 0, count: 3)
    groundState = jp_char_step(w, dt, v.x, v.z, keys.contains(49) ? 4.2 : 0, &fa, &va)
    var foot = SIMD3(fa[0], fa[1], fa[2]); let vel = SIMD3(va[0], va[1], va[2])
    footVel = vel
    // 안전망: 걷는 면보다 2 m 넘게 내려가면 위로 (옛 길과 같음)
    if let G = Campus.ground { let hgt = Campus.height(G, foot.x, foot.z); if foot.y < hgt - 2 { foot = SIMD3(foot.x, hgt + 0.3, foot.z); jp_char_set(w, a3(foot)); log("물리: 땅 밑으로 빠짐 -> 땅 위로 되돌림") } }
    let np = foot + SIMD3(0, Physics.eyeH, 0)
    if simd_distance(np, pl.pos) > 1e-5 { pl.moved = true }
    pl.pos = np; pl.velY = vel.y
    return true
  }

  // MARK: 물리 단계 (캐릭터 다음) + 동적 몸체 -> 렌더
  func step(_ dt: Float) {
    jp_step(w, dt)
    guard let world else { return }
    for k in dyns.indices {
      let a = jp_body_active(w, dyns[k].body) != 0
      guard a || dyns[k].awake else { continue }
      dyns[k].awake = a
      world.setTransform(dyns[k].inst, matrix(k))
    }
  }
  func matrix(_ k: Int) -> simd_float4x4 {
    var p = [Float](repeating: 0, count: 3), q: [Float] = [0, 0, 0, 1]
    jp_body_get(w, dyns[k].body, &p, &q)
    var T = simd_float4x4(simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3])); T.columns.3 = SIMD4(p[0], p[1], p[2], 1)
    var C = matrix_identity_float4x4; C.columns.3 = SIMD4(-dyns[k].c0, 1)
    return T * C * dyns[k].M0
  }
  func bodyPos(_ k: Int) -> SIMD3<Float> { var p = [Float](repeating: 0, count: 3), q: [Float] = [0, 0, 0, 1]; jp_body_get(w, dyns[k].body, &p, &q); return SIMD3(p[0], p[1], p[2]) }

  /// 시범: 동적 물체를 처음 자리 위 h m 로 올려 떨어뜨림 (조금씩 돌려서)
  func dropAll(height h: Float) {
    for (k, d) in dyns.enumerated() {
      let qq = simd_quatf(angle: 0.25 + 0.2 * Float(k % 3), axis: normalize(SIMD3(1, 0.3, Float(k % 2) - 0.5)))
      jp_body_set(w, d.body, a3(d.c0 + SIMD3(0, h, 0)), [qq.imag.x, qq.imag.y, qq.imag.z, qq.real]); dyns[k].awake = true
    }
  }
  /// G 키: 눈에서 보는 쪽 4 m 안 동적 물체를 밈. 밀었으면 이름
  func shove(eye: SIMD3<Float>, dir: SIMD3<Float>) -> String? {
    var dist: Float = 0, user: UInt64 = 0
    guard jp_raycast(w, a3(eye), a3(dir), 4, &dist, &user) != 0, let k = bodyToDyn[user] else { return nil }
    jp_body_impulse(w, dyns[k].body, a3(normalize(SIMD3(dir.x, max(dir.y, 0) + 0.25, dir.z)) * 60)); dyns[k].awake = true
    return dyns[k].label
  }
  /// 광선 (디버그 / 시험): 거리, 안정 ID
  func ray(_ o: SIMD3<Float>, _ d: SIMD3<Float>, _ maxD: Float) -> (Float, UInt64)? {
    var dist: Float = 0, user: UInt64 = 0
    return jp_raycast(w, a3(o), a3(d), maxD, &dist, &user) != 0 ? (dist, user) : nil
  }
}

@inline(__always) func a3(_ v: SIMD3<Float>) -> [Float] { [v.x, v.y, v.z] }   /* C 다리에 넘길 float[3] */

/// Simulation.systems 에 붙는 물리 단계 (PlayerController 다음)
final class PhysicsStepSystem: GameSystem {
  func step(_ c: inout SimContext, _ dt: Float) { Physics.shared?.step(dt) }
}
