// 중앙대 실사 게임 (네이티브, Metal 경로 추적)
// 쓰는 법:
//   cau play [--cam 이름 | --pose x,y,z,yaw,pitch,fov] [--time 2025-07-28T13:30] [--scale 0.5]
//   cau shot --cam B12_000657 --spp 256 --w 1920 --h 1080 --out a.png [--time ...] [--denoise 1]
import Foundation
import AppKit
import Metal
import MetalFX
import ImageIO
import UniformTypeIdentifiers
import simd

// 12-04 M1 8 GB 흰 화면 / 강제 종료 (SIGKILL): macOS 큰 할당 캐시가 배열이 자랄 때 버린 옛 공간을 프로세스 메모리에 그대로 둠
//  (1.2 GB 배열이 발자국 3.3 GB, 비워도 안 줄어듦). malloc 은 시작할 때만 환경 변수를 읽으므로 MallocLargeCache=0 을 달고 자기를 다시 실행.
//  M4 Pro 잼: 세계 짓기 끝 3.4 -> 2.4 GB, 최대 7.5 -> 5.3 GB. CAU_KEEPMALLOC=1 = 옛
//  앱 (CAU.app) 은 Info.plist LSEnvironment 로 받음: 서명된 번들 안에서 자기 execv 는 M1 (macOS 27) 에서 바로 SIGKILL 이었음 -> 번들 밖 (bin/cau) 만 다시 실행
// 12-06 P1: 세계 짓기를 매번 같게 (안정 ID / 구운 팩의 전제). Swift 사전 / 집합의 해시 씨앗이 실행마다 달라 사전 순서에 기대는 생성기 결과가
//  실행마다 달랐음 (꼭짓점 36.57 M vs 36.45 M) -> SWIFT_DETERMINISTIC_HASHING=1. 위 malloc 과 같은 길: 번들 밖은 두 변수를 달고 한 번 다시 실행,
//  앱은 Info.plist LSEnvironment (tools/make_app.sh)
if Bundle.main.bundleURL.pathExtension != "app", let exe = Bundle.main.executablePath {
  var again = false
  if getenv("SWIFT_DETERMINISTIC_HASHING") == nil { setenv("SWIFT_DETERMINISTIC_HASHING", "1", 1); again = true }
  if getenv("MallocLargeCache") == nil && getenv("CAU_KEEPMALLOC") == nil { setenv("MallocLargeCache", "0", 1); again = true }
  if again { execv(exe, CommandLine.unsafeArgv) }   // 돌아오면 실패 -> 그냥 이어감
}
if getenv("SWIFT_DETERMINISTIC_HASHING") == nil { log("주의: SWIFT_DETERMINISTIC_HASHING 없음 -> 세계가 실행마다 조금 다를 수 있음 (팩 안 씀)") }
checkLayouts()
let args = CommandLine.arguments
func arg(_ k: String) -> String? { if let i = args.firstIndex(of: "--" + k), i + 1 < args.count { return args[i + 1] }; return nil }
let mode = args.count > 1 && !args[1].hasPrefix("-") ? args[1] : "play"   // Finder 로 열면 -psn_... 이 올 수 있음 -> play
let root = URL(fileURLWithPath: arg("root") ?? (ProcessInfo.processInfo.environment["CAU_ROOT"] ?? CG_ROOT + "/native"))
let device = MTLCreateSystemDefaultDevice()!
guard device.supportsRaytracing else { log("광선 추적을 지원하지 않는 GPU"); exit(1) }
let queue = device.makeCommandQueue()!
let hwRT = device.supportsFamily(.apple9) && ProcessInfo.processInfo.environment["CAU_NOHWRT"] != "1"   // 12-03: 하드웨어 광선 추적 = M3 (Apple9) 이상. M1 / M2 는 소프트웨어 (몇 배 느림)
log(String(format: "GPU: %@, 하드웨어 광선 추적 %@, GPU 메모리 한도 %.1f GB, 기기 메모리 %.0f GB", device.name, hwRT ? "있음" : "없음 (M1/M2: 낮은 품질로 시작)", Double(device.recommendedMaxWorkingSetSize) / 1e9, Double(ProcessInfo.processInfo.physicalMemory) / 1e9))
// 12-04 래스터 길 (Raster.swift): --raster 1 / CAU_RASTER=1 / 설정 "렌더러". 정하지 않으면 하드웨어 광선 추적 없는 칩 (M1 / M2) 만 래스터
World.raster = arg("raster").map { $0 == "1" } ?? (ProcessInfo.processInfo.environment["CAU_RASTER"].map { $0 == "1" } ?? ((mode == "play" ? (UserDefaults.standard.object(forKey: "cau.renderer") as? Int).map { $0 == 1 } : nil) ?? !hwRT))
if mode == "bakeprobes" { World.raster = false }
// 12-06 자동 업데이트 시험 / 명령줄: cau update-test -> 확인, 받기, 확인, 풀어 두기를 끝까지 하고 바꾸기 (다시 켜지 않음). CAU_UPDATE_API / CAU_UPDATE_APP 로 가짜 릴리스 / 앱 자리
if mode == "update-test" {
  let U = Updater.shared
  log("업데이트 시험: 앱 \(U.appURL.path), 판 \(U.myVersion ?? "없음"), 팀 \(U.myTeam ?? "없음"), 막힘 \(U.selfUpdateBlocker() ?? "없음")")
  U.onChange = { st in log("  상태: \(U.statusText)") }
  U.check(manual: true)
  let t0 = Date()
  while Date().timeIntervalSince(t0) < 900 {
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    switch U.state { case .ready, .failed, .upToDate: break; default: continue }
    break
  }
  if case .ready = U.state { U.install(relaunch: false); log("업데이트 시험: 바꾸는 도우미를 띄우고 끝냄") }
  exit(0)
}
log("렌더러: " + (World.raster ? "래스터" : "경로 추적"))
TreeGen.density = Float(arg("treedensity") ?? "0.5")!   // 12-03: 모든 기기 잎 / 솔잎 절반 (잎 하나를 키워 잎 넓이 같음). tw6 / 연못 같은 시점 차이 거의 없고 세계 GPU 5.5 -> 3.6 GB (사용자: "거의 차이가 없으면 이정도는 아예 줄이자"). --treedensity 1 = 옛 밀도
if TreeGen.density != 1 { log(String(format: "잎 밀도 %.2f", TreeGen.density)) }
let texLib = TextureLib(device: device, root: root, table: root.appendingPathComponent("data/materials.json"))
let worldDir = arg("world")
var classMapTex: MTLTexture? = nil
var tintTex: MTLTexture? = nil
let world = try World(device: device, dir: root.appendingPathComponent(worldDir ?? "data/none"), queue: queue) { B, W in
  // 12-06 P1: 구운 세계 팩 (WorldPack.swift). 열쇠가 맞으면 생성기 대신 팩을 읽음, 아니면 지금처럼 짓고 팩을 새로 씀 (cau cook = 늘 짓고 쓰고 끝냄)
  let packUse = worldDir == nil && WorldPack.argsEligible, packKey: String? = packUse && WorldPack.devTree ? WorldPack.fingerprint(treeDensity: TreeGen.density) : nil
  if packUse && mode != "cook", let side = try WorldPack.read(WorldPack.path, key: packKey, into: B, texNames: texLib.names) {
    Campus.ground = side.ground; Campus.bakedSurface = side.surface; Lamps.gpu = side.lamps
    classMapTex = Campus.classTexture(device: device); tintTex = GroundTint.texture(device: device)
    return
  }
  if packUse && !WorldPack.devTree { log("팩: 번들 팩이 없거나 맞지 않음 -> 원본 자료로 지음") }
  if worldDir == nil {
    // 원본 자료로 캠퍼스 (맵 틀)
    let t0 = Date()
    var G = try Campus.loadGround()
    let zf = GroundZones.load()
    GroundZones.carve(&G, zf)
    if (arg("campus") ?? "1") != "0" {   // 땅 세션 캠퍼스 타일 (CampusGround.swift)
      let nt = CampusGround.load(), np = CampusGround.pullTerrain(&G)
      let nfw = CampusGround.fillNearWalls(&G); if arg("fillgaps") != "0" { log("타일 틈 메운 꼭짓점 \(CampusGround.fillTileGaps(&G))") }; if arg("pullbldg") != "0" { log("건물 안 옛 땅 내린 꼭짓점 \(CampusGround.pullInsideBuildings(&G))") }; log("땅 판 밑 꼭짓점 \(CampusGround.pullUnderPatches(&G))"); log("옛 땅 뾰족점 고름 \(CampusGround.flattenSpikes(&G))"); log("벽 밑 메운 꼭짓점 \(nfw)"); log("캠퍼스 땅 타일: 묶음 \(CampusGround.groups.count), 삼각형 \(nt), 옛 땅 내린 꼭짓점 \(np)")
    }
    if (arg("surround") ?? "1") != "0" { let ns = Surround.load(), np = Surround.pullTerrain(&G), nl = (arg("liftterrain") ?? "1") != "0" ? Surround.liftTerrain(&G) : 0, nc = CampusGround.liftToSurround(), ng = Surround.pullInsideGlassBoxes(&G); log("유리 상자 안 옛 땅 내림 \(ng)"); log("310 둘레 층: 묶음 \(Surround.groups.count), 삼각형 \(ns), 옛 땅 내린 꼭짓점 \(np), 올린 꼭짓점 \(nl), 차도 옆 타일 올린 꼭짓점 \(nc)") }
    BankWall.load(root: root); log("옹벽 앞뒤 땅 고친 꼭짓점 \(BankWall.shapeTerrain(&G))")
    Campus.ground = G
    if let dp = ProcessInfo.processInfo.environment["CAU_DUMPG"] {   // 측정용: 고친 뒤 옛 1 m 땅 높이 (float32 nz x nx, 머리 없음, 틀 = lite.json height)
      G.h.withUnsafeBufferPointer { try? Data(buffer: $0).write(to: URL(fileURLWithPath: dp)) }; log("땅 높이 덤프 \(dp) \(G.nx)x\(G.nz)")
    }
    var water = Material(); water.baseColor = SIMD4(0.058, 0.055, 0.016, 1); water.rough = 0.012; water.flags = MatFlag.water   // 11-19 Z03: 같은 시점 물 화소 B/G 렌더 0.19 vs VR pano11838 f0 0.46 (잼, 반사 섞인 값) -> B 0.005 -> 0.016 (어림)   // 탁한 녹황 연못: 하늘 세션 11-18 밤 pano11838 az10 el-4 물 / 107 벽 밝기 비 0.28, R/G 0.82, B/G 0.59 에 맞춘 값 (옛 0.022 0.032 0.016 은 하늘 반사만 남아 푸름, 어림)
    var deck = Material(); deck.baseColor = SIMD4(0.16, 0.08, 0.055, 1); deck.rough = 0.7; deck.texBase = texLib.index("track")   // deck_dark (어림)
    let nz = CampusGround.loaded ? 0 : GroundZones.add(B, zf, waterMat: water, deckMat: deck)   // 캠퍼스 타일에 물 / 데크 면이 있음
    log("땅 구역 면 \(zf.count) 개, 물 / 데크 \(nz)")
    Statue.addDragon(B, tex: texLib)
    Statue.addMonument101(B, tex: texLib, G: G)
    log("옹벽 블록 \(BankWall.add(B, tex: texLib))")
    SoccerField.add(B, G)
    log("등 \(Lamps.add(B))")
    log("주차된 차 \(Cars.add(B, root: root, G: G))")   // data/cars.json (S-Map 정사에서 잼)
    var terr = Material(); terr.flags = MatFlag.terrain; terr.rough = 0.9
    if arg("terrain") != "0" { Campus.addTerrain(B, G, mat: terr) }   // 시험: 옛 1 m 땅 끄기
    if CampusGround.loaded { log("캠퍼스 땅 재질 \(CampusGround.add(B, tex: texLib, water: water))"); log("땅 위 표시 칸 \(GroundMarks.add(B, root: root, G: G, tex: texLib))") }
    if !Surround.groups.isEmpty { log("310 둘레 층 삼각형 \(Surround.add(B, tex: texLib))") }
    if !Surround.groups.isEmpty && (arg("esc") ?? "1") != "0" { log("옛 앱 에스컬레이터 / 유리 덮개 모델 \(GLBModels.add(B, tex: texLib))") }   // sites/310 models/escalator/*.glb
    if (arg("far") ?? "1") != "0" { log("먼 땅 삼각형 \(FarTerrain.add(B, root: root, G: G))") }
    let nb = try Campus.addBuildings(B, ground: G, wallTex: texLib.index("concrete"), roofTex: texLib.index("concrete"), brickTex: texLib.index("brick"), graniteTex: texLib.index("granite"), slabTex: texLib.index("concrete_slab"), metalTex: texLib.index("metal"), rubbleTex: texLib.index("rubble"))
    classMapTex = Campus.classTexture(device: device)
    Entrances.prepare(root)
    let np = (arg("precise") ?? "1") == "0" ? 0 : try Precise.add(B, root: root, tex: texLib)
    log("310 현관 \(Entrances.add(B, root: root, tex: texLib))")
    log("외장 덧붙임 \(FacadeOverlay.add(B, root: root, tex: texLib))")   // data/facade_overlay.json
    let noff = Offcampus.add(B, G, tex: texLib); log("캠퍼스 밖 건물 \(noff)")
    if (arg("roads") ?? "1") != "0" { let (nr, nm) = Roads.add(B, G, tex: texLib); log("도로망: 길 \(nr), 칠 조각 \(nm)") }
    if (arg("grass") ?? "1") != "0" { let ng = Lawn.add(B, G); log("잔디 조각 \(ng)") }
    tintTex = GroundTint.texture(device: device)
    log(String(format: "캠퍼스: 땅 %dx%d, 건물 solid %d, 정밀 재질 묶음 %d, %.1f s", G.nx, G.nz, nb, np, Date().timeIntervalSince(t0)))
  }
  if worldDir == nil && (arg("shrubs") ?? "1") != "0" { if (arg("beds") ?? "1") != "0" { _ = ShrubBeds.add(B, tex: texLib) }; try Shrubs.add(B, path: root.appendingPathComponent("data/trees.json"), skipOffcampus: false); log("사진 생울타리 잎 \(Hedges.add(B, root: root, tex: texLib))");   /* 11-22: 화단 덮개를 먼저 (Shrubs 가 덮은 칸을 봄) */ let (nr, nt) = PondEdge.add(B, tex: texLib); log("연못 물가 막돌 \(nr), 풀 포기 \(nt), 데크 널 \(PondEdge.addDeck(B, tex: texLib)), 바닥 삼각형 \(PondEdge.addBottom(B))"); log("연못 정원 데크 널 \(PondGarden.addDecks(B, tex: texLib)), 판석 삼각형 \(PondGarden.addPaths(B, tex: texLib)), 의자 / 휴지통 \(PondGarden.addProps(B, tex: texLib)), 널길 / 안내판 \(PondGarden.addWalksSigns(B, tex: texLib)), 장소 바위 \(PondGarden.addRocks(B, tex: texLib))") }   // data/hedges_extra.json
  if (arg("trees") ?? "1") != "0" { try Forest.add(B, origin: worldDir == nil ? .zero : W.origin, path: root.appendingPathComponent(arg("treesfile") ?? "data/trees.json"), limit: Int(arg("treelimit") ?? "1000000")!) }
  if packUse && WorldPack.devTree, let key = packKey {
    do { try WorldPack.write(B, side: WorldPack.Side(ground: Campus.ground, surface: Campus.ground.map { Campus.bakeSurface($0) }, lamps: Lamps.gpu, texNames: texLib.names), key: key, to: WorldPack.path) } catch { log("팩 쓰기 실패: \(error)") }
  }
  if mode == "cook" { log("cook 끝"); exit(0) }
}
if mode == "ids" {   // 12-06: cau ids --at x,z [--r 3] -> 그 둘레 인스턴스의 안정 ID (생성 결과가 바뀌어도 같은지 보는 디버그)
  let v = (arg("at") ?? "-114,132").split(separator: ",").map { Float($0)! }; let r = Float(arg("r") ?? "3")!
  log("ids: 자리 \(world.instXf.count), ID \(world.instIDs.count)")
  var hits = [(Float, Int)]()
  for (i, M) in world.instXf.enumerated() where i < world.instIDs.count { let d = simd_length(SIMD2(M.columns.3.x - v[0], M.columns.3.z - v[1])); if d < r { hits.append((d, i)) } }
  for (d, i) in hits.sorted(by: { $0.0 < $1.0 }).prefix(40) { let M = world.instXf[i]; print(String(format: "%-50@ %016llx  (%.2f, %.2f, %.2f)  %.2f m", world.label(ofInstance: i), world.instIDs[i], M.columns.3.x, M.columns.3.y, M.columns.3.z, d)) }
  exit(0)
}
log("세계: " + world.stats); log(world.upTimes); log("GPU MB 갈래: " + world.memInfo)
if Double(world.gpuBytes) > 0.75 * Double(device.recommendedMaxWorkingSetSize) { log(String(format: "경고: 세계 GPU %.1f GB 가 이 기기 GPU 메모리 한도 %.1f GB 의 75 %% 를 넘음 (렌더 실패 / 흰 화면 위험)", Double(world.gpuBytes) / 1e9, Double(device.recommendedMaxWorkingSetSize) / 1e9)) }
let R = try Renderer(device: device, queue: queue, world: world, shaderDir: root.appendingPathComponent("app/shaders"))
R.texLib = texLib
if !Lamps.gpu.isEmpty { R.lampBuf = Lamps.gpu.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }; R.lampCount = Lamps.gpu.count }
if let n = arg("night") { R.forceNight = Int(n)! }
if arg("season") == "autumn" { R.season = 1 }
if let s = arg("sat") { R.post.sat = Float(s)! }
if let rr = R.raster {   // 래스터 시험 손잡이
  if let v = arg("rtune") { let f = v.split(separator: ",").map { Float($0)! }; for (i, x) in f.enumerated() where i < 4 { rr.RS.tune[i] = x } }
  if let v = arg("rtune2") { let f = v.split(separator: ",").map { Float($0)! }; for (i, x) in f.enumerated() where i < 4 { rr.RS.tune2[i] = x } }
  if let v = arg("rtune3") { let f = v.split(separator: ",").map { Float($0)! }; for (i, x) in f.enumerated() where i < 4 { rr.RS.tune3[i] = x } }
  if let v = arg("lodk") { rr.lodK = Float(v)! }
  if let v = arg("impl") { rr.impL = Int(v)! }
}
if let g = arg("grain") { R.post.grain = Float(g)! }
if let b = arg("rtb") { R.realtimeBounces = Float(b)! }   // 실시간 튐 수 (시험용)   // 필름 낟알 세기 (시험용)   // 룩 채도 (시험용)
R.sky.cloudCover = 0.12
R.tintMap = tintTex
// 바닥 분류별 재질 (평균 선형 알베도는 어림 — 사진 짝으로 다시 잼). 0 없음 1 차도 2 보도 3 건널목 4 주차 5 잔디 6 나무 밑 7 건물 밑
do {
  func cm(_ tex: String, _ c: SIMD3<Float>, _ r: Float) -> Material { var m = Material(); m.baseColor = SIMD4(c, 1); m.rough = r; m.texBase = texLib.index(tex); return m }
  let cms = [cm("grass", SIMD3(0.07, 0.09, 0.045), 0.95), cm("asphalt", SIMD3(0.10, 0.10, 0.105), 0.9), cm("concrete", SIMD3(0.30, 0.29, 0.27), 0.8), cm("asphalt", SIMD3(0.55, 0.55, 0.53), 0.7),
             cm("asphalt", SIMD3(0.11, 0.11, 0.115), 0.9), cm("grass", SIMD3(0.04, 0.06, 0.022), 0.95), cm("soil", SIMD3(0.11, 0.085, 0.065), 0.95), cm("concrete", SIMD3(0.32, 0.31, 0.29), 0.85)]
  R.classMats = cms.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
  if let t = classMapTex { R.classMap = t } else {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: 1, height: 1, mipmapped: false); d.usage = .shaderRead
    let t = device.makeTexture(descriptor: d)!; var z: UInt8 = 0; t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &z, bytesPerRow: 1); R.classMap = t
  }
}

func parseTime(_ s: String?) {
  guard let s = s else { return }
  let p = s.split(whereSeparator: { "-T: ".contains($0) }).map { String($0) }
  if p.count >= 3 { R.sky.year = Int(p[0])!; R.sky.month = Int(p[1])!; R.sky.day = Int(p[2])! }
  if p.count >= 4 { R.sky.hour = Double(p[3])! + (p.count >= 5 ? Double(p[4])! / 60 : 0) }
}
parseTime(arg("time"))
if let v = arg("vis") { R.sky.visibilityKm = Float(v)! }
if let v = arg("clouds") { R.sky.cloudCover = Float(v)! }
if let v = arg("cloudtau") { R.sky.cloudTau = Float(v)! }
if let v = arg("ev") { R.sky.ev100 = Float(v)! }
if let v = arg("evcomp") { R.exposureComp = Float(v)! }
if let v = arg("bounces") { R.maxBounces = Float(v)! }

func initialCamera() -> Camera {
  if let n = arg("cam"), let c = world.cams[n] { return Camera(p: c.p, q: c.q, fovDeg: c.fov) }
  if let p = arg("pose") { let v = p.split(separator: ",").map { Float($0)! }; var c = Camera(); c.pos = SIMD3(v[0], v[1], v[2]); c.yaw = v[3]; c.pitch = v[4]; if v.count > 5 { c.fovY = v[5] * .pi / 180 }
    if let e = arg("eye"), let G = Campus.ground { c.pos.y = Campus.height(G, c.pos.x, c.pos.z) + Float(e)! }   // 땅 + 눈높이
    return c }
  // 기본: 청룡 연못 서쪽 둑 눈높이에서 청룡상 + 107 / 104 쪽 (11-19: 옛 자리 (-187.5, 36, 233) 는 갈색 벽 바로 앞이라 첫 화면이 벽만 보였음)
  var c = Camera(); c.pos = SIMD3(-114, 0, 132); c.pos.y = (Campus.ground.map { Campus.height($0, -114, 132) } ?? 7) + 1.6; c.yaw = 30 * .pi / 180; c.pitch = 0.1; return c
}

func savePNG(_ tex: MTLTexture, _ path: String) {
  let w = tex.width, h = tex.height
  let rb = device.makeBuffer(length: w * h * 4, options: .storageModeShared)!
  let cb = queue.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!
  bl.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1), to: rb, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
  bl.endEncoding(); cb.commit(); cb.waitUntilCompleted()
  // BGRA → CGImage
  let cs = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(data: rb.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
  let img = ctx.makeImage()!
  let url = URL(fileURLWithPath: path)
  try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  let dst = CGImageDestinationCreateWithURL(url as CFURL, (path.hasSuffix(".jpg") ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary); CGImageDestinationFinalize(dst)
}

if mode == "bakeprobes" {
  // 12-04 래스터 길용 하늘 가림 프로브 굽기 (경로 추적 세계 + 광선 추적): data/probes/skyvis.bin (lzfse). 세계가 바뀌면 다시 구움
  let t0 = Date()
  guard let G = Campus.ground else { log("땅 없음"); exit(1) }
  let nx = ProbeFile.nx, nz = ProbeFile.nz, L = ProbeFile.levels, nl = L.count, n = nx * nz * nl
  var base = [Float](repeating: 0, count: nx * nz)
  DispatchQueue.concurrentPerform(iterations: nz) { iz in for ix in 0..<nx { base[iz * nx + ix] = Campus.height(G, ProbeFile.x0 + Float(ix) * ProbeFile.d, ProbeFile.z0 + Float(iz) * ProbeFile.d) } }
  var pts = [SIMD4<Float>](repeating: .zero, count: n)
  for l in 0..<nl { for iz in 0..<nz { for ix in 0..<nx { pts[(l * nz + iz) * nx + ix] = SIMD4(ProbeFile.x0 + Float(ix) * ProbeFile.d, base[iz * nx + ix] + L[l], ProbeFile.z0 + Float(iz) * ProbeFile.d, 0) } } }
  let pso = try device.makeComputePipelineState(function: R.lib.makeFunction(name: "bakeProbes")!)
  let pb = pts.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! }
  let vb = device.makeBuffer(length: n * 4, options: .storageModeShared)!, vb2 = device.makeBuffer(length: n * 4, options: .storageModeShared)!, vb3 = device.makeBuffer(length: n * 4, options: .storageModeShared)!, vb4 = device.makeBuffer(length: n * 4, options: .storageModeShared)!, vb5 = device.makeBuffer(length: n * 4, options: .storageModeShared)!, ab = device.makeBuffer(length: n * 4, options: .storageModeShared)!
  let chunk = 65536; var i0 = 0
  while i0 < n {
    var cnt = UInt32(min(chunk, n - i0))
    let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
    e.setComputePipelineState(pso); e.setBytes(&cnt, length: 4, index: 0); e.setBuffer(pb, offset: i0 * 16, index: 1); e.setBuffer(vb, offset: i0 * 4, index: 2); e.setBuffer(ab, offset: i0 * 4, index: 3); e.setBuffer(vb2, offset: i0 * 4, index: 14); e.setBuffer(vb3, offset: i0 * 4, index: 15); e.setBuffer(vb4, offset: i0 * 4, index: 16); e.setBuffer(vb5, offset: i0 * 4, index: 17)
    e.setAccelerationStructure(world.tlas, bufferIndex: 4); world.useBLAS(e)
    e.setBuffer(world.instBuf, offset: 0, index: 5); e.setBuffer(world.subBuf, offset: 0, index: 6); e.setBuffer(world.matBuf, offset: 0, index: 7)
    e.setBuffer(world.idxBuf, offset: 0, index: 8); e.setBuffer(world.posBuf, offset: 0, index: 9); e.setBuffer(world.attrBuf, offset: 0, index: 10)
    if let b = texLib.buf { e.setBuffer(b, offset: 0, index: 11); e.useResources(texLib.textures, usage: .read) } else { e.setBuffer(world.matBuf, offset: 0, index: 11) }
    e.setBuffer(R.classMats ?? world.matBuf, offset: 0, index: 12); e.setBuffer(R.lampBuf ?? world.matBuf, offset: 0, index: 13)
    e.setTexture(R.classMap ?? R.transLUT, index: 11); e.setTexture(R.tintMap ?? R.transLUT, index: 12)
    e.dispatchThreads(MTLSize(width: Int(cnt), height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)); e.endEncoding()
    cb.commit(); cb.waitUntilCompleted(); if cb.status == .error { log("굽기 GPU 오류 \(cb.error.map { "\($0)" } ?? "?")"); exit(1) }
    i0 += chunk
  }
  var d = Data(count: 64)
  let stamp = String(format: "CAUP5 %dx%dx%d inst %d vert %d %@", nx, nz, nl, world.instanceCount, world.posBuf.length / 12, ISO8601DateFormatter().string(from: Date()))
  d.replaceSubrange(0..<min(64, stamp.utf8.count), with: Data(stamp.utf8.prefix(64)))
  base.withUnsafeBytes { d.append(contentsOf: $0) }
  d.append(Data(bytes: vb.contents(), count: n * 4)); d.append(Data(bytes: vb2.contents(), count: n * 4)); d.append(Data(bytes: vb3.contents(), count: n * 4)); d.append(Data(bytes: vb4.contents(), count: n * 4)); d.append(Data(bytes: vb5.contents(), count: n * 4));   /* 12-05 CAUP5: zw = 잎 투과 */ d.append(Data(bytes: ab.contents(), count: n * 4))
  let comp = try (d as NSData).compressed(using: .lzfse) as Data
  let out = ProbeFile.path(root); try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true); try comp.write(to: out)
  let A = ab.contents().assumingMemoryBound(to: UInt8.self); var valid = 0; for i in 0..<n where A[i * 4 + 3] > 127 { valid += 1 }
  log(String(format: "프로브 굽기: %d 칸 (쓸 수 있음 %.0f %%), %.1f MB -> %.1f MB, %.1f s -> %@", n, Double(valid) * 100 / Double(n), Double(d.count) / 1e6, Double(comp.count) / 1e6, Date().timeIntervalSince(t0), out.path))
  exit(0)
}
if mode == "bench" {
  // 프레임마다 기다려 GPU 시간을 겹침 없이 잼: 렌더 해상도 x 튐 수 x 노이즈 제거
  let w = Int(arg("w") ?? "2560")!, h = Int(arg("h") ?? "1440")!
  let cam = initialCamera()
  let cfgs: [(Double, Int, Bool, Bool)] = arg("quick") == "1" ? [(0.5, 2, false, true), (0.5, 0, false, false)] : [(0.5, 2, true, true), (0.5, 2, false, true), (0.5, 2, false, false), (0.5, 1, false, false), (0.5, 0, false, false), (0.4, 2, true, true)]
  for (scale, b, dn, ch) in cfgs {
    R.useDenoiser = dn; R.realtimeBounces = Float(b); R.useCache = ch
    R.resize(render: SIMD2(Int(Double(w) * scale), Int(Double(h) * scale)), output: SIMD2(w, h))
    var ts = [Double]()
    for i in 0..<40 { let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: cam, accumulate: false); cb.commit(); cb.waitUntilCompleted(); if i >= 8 { ts.append(cb.gpuEndTime - cb.gpuStartTime) } }
    ts.sort()
    log(String(format: "배율 %.2f (%dx%d) 튐 %d 노이즈제거 %@ 캐시 %@: GPU 가운데 %.1f ms (p90 %.1f)", scale, R.renderSize.x, R.renderSize.y, b, dn ? "켬" : "끔", ch ? "켬" : "끔", ts[ts.count / 2] * 1000, ts[ts.count * 9 / 10] * 1000))
  }
  exit(0)
}
if mode == "rtcap" {
  // 12-03 실시간 화질 시험 (창 없이 게임과 같은 길): 화면 --w x --h, 경로 추적 = 화면 x --scale (게임 0.4), 노이즈 제거 출력 = 화면 x --display (0.67).
  //  --frames N 장을 60 fps 간격으로 그리며 카메라를 --yawrate 도/초 로 돌림. --save 0 이 아니면 마지막 --save 장을 --outdir/f###.png 로 (자글거림 = 프레임 사이 흔들림, tools/rt_flicker.py)
  let w = Int(arg("w") ?? "3200")!, h = Int(arg("h") ?? "1800")!, sc = Float(arg("scale") ?? "0.4")!, ds = Float(arg("display") ?? "0.67")!
  let n = Int(arg("frames") ?? "96")!, ns = Int(arg("save") ?? "16")!, yr = Float(arg("yawrate") ?? "0")! * .pi / 180
  let outdir = arg("outdir") ?? root.appendingPathComponent("shots/rtcap").path
  try? FileManager.default.createDirectory(atPath: outdir, withIntermediateDirectories: true)
  var cam = initialCamera()
  if let f0 = arg("frame0") { R.frame = UInt32(f0)! }   // 난수 씨앗 (32 의 배수면 지터 순서는 같음): 두 번 돌려 같은 프레임끼리 빼면 순수 잡음
  let out = SIMD2(Int(Float(w) * ds), Int(Float(h) * ds)), rs = SIMD2(Int(Float(w) * sc), Int(Float(h) * sc))
  R.resize(render: rs, output: out)
  let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: out.x, height: out.y, mipmapped: false); d.usage = [.shaderWrite, .shaderRead]; d.storageMode = .private
  let ldr = device.makeTexture(descriptor: d)!
  if arg("ev") == nil {   // 게임처럼 측광 (정지 누적으로 몇 장)
    for _ in 0..<2 { for _ in 0..<4 { let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: cam, accumulate: true); cb.commit() }
      let cb = queue.makeCommandBuffer()!; R.encodeMeter(cb); cb.commit(); cb.waitUntilCompleted(); R.sky.ev100 = R.meteredEV(); R.accumN = 0 }
    R.resetHistory = true
  }
  var gt = [Double]()
  if !hwRT { R.realtimeBounces = 1 }   // 12-04: 게임과 같게 (M1 / M2 튐 1)
  R.profSplit = arg("prof") == "1"; var pc = [Double](), pt = [Double](), rp = [[Double]]()
  if arg("pipe") == "1" {   // 게임처럼 기다리지 않고 이어 그림 (2 장까지 겹침): GPU 가 쉬며 클럭을 낮추는지 확인
    let sem = DispatchSemaphore(value: 2); let lock = NSLock(); var ts = [Double](); let t0 = Date()
    var cpuE = [Double](), reflE = [Double]()   // 12-06: 장마다 CPU 인코딩 시간 (CPU 가 막는지)
    for i in 0..<n { sem.wait(); cam.yaw += yr / 60; let cb = queue.makeCommandBuffer()!; let te = Date(); R.encodeFrame(cb, cam: cam, accumulate: false); R.encodePresent(cb, src: R.displaySource, dst: ldr); if i >= 8 { cpuE.append(Date().timeIntervalSince(te) * 1000); reflE.append(R.raster?.reflMs ?? 0); R.raster?.reflMs = 0 }
      cb.addCompletedHandler { c in lock.lock(); if i >= 8 { ts.append(c.gpuEndTime - c.gpuStartTime) }; lock.unlock(); sem.signal() }; cb.commit() }
    for _ in 0..<2 { sem.wait() }
    ts.sort(); log(String(format: "이어 그림: GPU 가운데 %.2f ms (p90 %.2f), 벽시계 %.2f ms/장", ts[ts.count / 2] * 1000, ts[ts.count * 9 / 10] * 1000, Date().timeIntervalSince(t0) * 1000 / Double(n)))
    if let rr = R.raster { log(String(format: "래스터: 삼각형 %d, 그리기 %d, 인스턴스 목록 %d, CPU 자르기 %.2f ms", rr.stats.tris, rr.stats.draws, rr.stats.inst, rr.cullMs)) }
    cpuE.sort(); log(String(format: "CPU 인코딩: 가운데 %.2f ms (p90 %.2f), 반사 면 평균 %.2f ms/장", cpuE[cpuE.count / 2], cpuE[cpuE.count * 9 / 10], reflE.reduce(0, +) / Double(max(reflE.count, 1))))
    log(String(format: "메모리: 최대 %.2f GB, 지금 %.2f GB", peakGB(), footGB()))
    exit(0)
  }
  if arg("interp") == "1" {   // 12-03 시험: MetalFX 프레임 보간. 진짜 프레임은 30 fps 간격 (각도 2 배) 으로 그리고 사이 프레임을 보간 -> 60 fps 줄 f###.png (짝수 진짜, 홀수 보간)
    let fd = MTLFXFrameInterpolatorDescriptor()
    fd.colorTextureFormat = .rgba16Float; fd.outputTextureFormat = .rgba16Float; fd.depthTextureFormat = .depth32Float; fd.motionTextureFormat = .rg16Float
    fd.inputWidth = rs.x; fd.inputHeight = rs.y; fd.outputWidth = out.x; fd.outputHeight = out.y
    guard let fi = fd.makeFrameInterpolator(device: device) else { log("프레임 보간기 만들기 실패"); exit(1) }
    func t16(_ u: MTLTextureUsage) -> MTLTexture { let q = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: out.x, height: out.y, mipmapped: false); q.usage = u; q.storageMode = .private; return device.makeTexture(descriptor: q)! }
    let cur = t16(fi.colorTextureUsage.union([.shaderRead])), prev = t16(fi.colorTextureUsage.union([.shaderRead])), mid = t16(fi.outputTextureUsage.union([.shaderRead, .shaderWrite]))
    let mvs = Float(arg("mvs") ?? "1")!
    var it = [Double](); var k = 0
    for i in 0..<n {
      cam.yaw += 2 * yr / 60
      let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: cam, accumulate: false)
      let bl = cb.makeBlitCommandEncoder()!; bl.copy(from: cur, to: prev); bl.copy(from: R.output, to: cur); bl.endEncoding()
      cb.commit(); cb.waitUntilCompleted()
      if i == 0 { continue }
      let c2 = queue.makeCommandBuffer()!
      fi.colorTexture = cur; fi.prevColorTexture = prev; fi.depthTexture = R.depth; fi.motionTexture = R.motion; fi.outputTexture = mid
      fi.motionVectorScaleX = mvs; fi.motionVectorScaleY = mvs; fi.deltaTime = 1.0 / 30; fi.nearPlane = 0.05; fi.farPlane = 2e5; fi.fieldOfView = cam.fovY * 180 / .pi; fi.aspectRatio = Float(rs.x) / Float(rs.y)
      fi.jitterOffsetX = R.U.jitter.x; fi.jitterOffsetY = R.U.jitter.y; fi.shouldResetHistory = i == 1; fi.isDepthReversed = true
      fi.encode(commandBuffer: c2); c2.commit(); c2.waitUntilCompleted(); if i >= 8 { it.append(c2.gpuEndTime - c2.gpuStartTime) }
      if ns > 0 && i >= n - ns {
        let c3 = queue.makeCommandBuffer()!; R.encodePresent(c3, src: mid, dst: ldr); c3.commit(); c3.waitUntilCompleted(); savePNG(ldr, outdir + String(format: "/f%03d.png", 2 * k))
        let c4 = queue.makeCommandBuffer()!; R.encodePresent(c4, src: cur, dst: ldr); c4.commit(); c4.waitUntilCompleted(); savePNG(ldr, outdir + String(format: "/f%03d.png", 2 * k + 1)); k += 1
      }
    }
    it.sort(); log(String(format: "프레임 보간 GPU 가운데 %.2f ms (p90 %.2f), 입력 %dx%d -> %dx%d", it[it.count / 2] * 1000, it[it.count * 9 / 10] * 1000, rs.x, rs.y, out.x, out.y))
    exit(0)
  }
  if let cf = arg("rcfg"), let rr = R.raster {   // 12-04 래스터 갈래 비용: 깃발 묶음마다 --frames 장씩 나눠 잼 (세계 한 번 짓기). 예: --rcfg 0,256,512,2048+4096,t0 (t0 = SSR / GTAO 끔)
    R.profSplit = true
    for c in cf.split(separator: ",") {
      let parts = c.split(separator: "+"); rr.perfX = 0; rr.RS.tune2.z = 1; rr.RS.tune2.w = 1; cam = initialCamera()   // 묶음마다 같은 시점 줄
      for p in parts { if p == "t0" { rr.RS.tune2.z = 0; rr.RS.tune2.w = 0 } else if p == "ssr0" { rr.RS.tune2.z = 0 } else if p == "ao0" { rr.RS.tune2.w = 0 } else if let v = UInt32(p) { rr.perfX |= v } }
      var q = [[Double]]()
      for i in 0..<n { cam.yaw += yr / 60; let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: cam, accumulate: false); R.encodePresent(cb, src: R.displaySource, dst: ldr); cb.commit(); cb.waitUntilCompleted(); if i >= 8 { var t = rr.profT; t[3] += (cb.gpuEndTime - cb.gpuStartTime) * 1000; q.append(t) } }
      let k = q.count / 2; func md(_ j: Int) -> Double { q.map { $0[j] }.sorted()[k] }
      log(String(format: "래스터 갈래 [%@]: 가시성 %.2f, 셰이딩 %.2f, 확대 + 출력 %.2f ms", String(c), md(1), md(2), md(3)))
    }
    exit(0)
  }
  // --stillafter K: K 장 뒤 카메라 멈춤 -> 게임과 같게 36 장 (0.6 초) 노이즈 제거를 잇고 그 뒤 누적. --stillsave a,b 장은 새 방식 (노이즈 제거 화면 + 누적 128 -> 512 섞기) / 옛 방식 (누적 날것) 을 둘 다 저장
  let still = Int(arg("stillafter") ?? "-1")!, ss = Set((arg("stillsave") ?? "").split(separator: ",").compactMap { Int($0) })
  let ldr2 = device.makeTexture(descriptor: d)!
  // 12-06 시험: CAU_MOVETEST=<이름 일부> -> 카메라 앞 15 m 에 가장 가까운 그 이름 인스턴스를 움직임 (움직이는 인스턴스 / 움직임 벡터 확인)
  let moveT: (Int, simd_float4x4)? = ProcessInfo.processInfo.environment["CAU_MOVETEST"].flatMap { key in
    let c0 = initialCamera(), target = c0.pos + normalize(c0.fwd) * 15   // 카메라 앞 15 m 에 가장 가까운 것
    return world.instXf.indices.filter { $0 < world.instObj.count && world.instObj[$0] >= 0 && world.objNames[Int(world.instObj[$0])].contains(key) }
      .min(by: { simd_length(SIMD3(world.instXf[$0].columns.3.x, world.instXf[$0].columns.3.y, world.instXf[$0].columns.3.z) - target) < simd_length(SIMD3(world.instXf[$1].columns.3.x, world.instXf[$1].columns.3.y, world.instXf[$1].columns.3.z) - target) })
      .map { ($0, world.instXf[$0]) } }
  if let (mi, M) = moveT { let c0 = initialCamera(); log("움직임 시험: \(world.label(ofInstance: mi)) 자리 \(M.columns.3) 딸림 \(world.dependents[mi] ?? []) 카메라 \(c0.pos) 앞 \(c0.fwd)") }
  for i in 0..<n {
    if let (mi, M0) = moveT {   // CAU_MOVEY=<m> = 처음부터 그만큼 올림 (고정), 없으면 ±5 m 위아래로 흔듦
      var M = M0; M.columns.3.y += Float(ProcessInfo.processInfo.environment["CAU_MOVEY"] ?? "") ?? 5 * sin(Float(i) * 0.2); world.setTransform(mi, M) }
    let moving = still < 0 || i < still
    if moving { cam.yaw += yr / 60 }
    let acc = !moving && i - still >= 36
    if !acc { R.accumN = 0 }
    let cb = queue.makeCommandBuffer()!
    R.encodeFrame(cb, cam: cam, accumulate: acc)
    if acc && R.denoiser != nil {
      let t = min(1, max(0, (Float(R.accumN) - 128) / 384)); let w = t * t * (3 - 2 * t)
      R.encodePresent(cb, src: R.output, dst: ldr, blend: R.color, weight: w)
      if ss.contains(i) { R.encodePresent(cb, src: R.color, dst: ldr2) }
    } else { R.encodePresent(cb, src: R.displaySource, dst: ldr); if ss.contains(i) { R.encodePresent(cb, src: R.displaySource, dst: ldr2) } }
    if ss.contains(i) { cb.commit(); cb.waitUntilCompleted(); savePNG(ldr, outdir + String(format: "/new_%04d.png", i)); savePNG(ldr2, outdir + String(format: "/old_%04d.png", i)); continue }
    cb.commit(); cb.waitUntilCompleted()
    if i >= 8 { gt.append(cb.gpuEndTime - cb.gpuStartTime); pc.append(R.profT[0]); pt.append(R.profT[1]); if let rr = R.raster { var q = rr.profT; q[3] += (cb.gpuEndTime - cb.gpuStartTime) * 1000; rp.append(q) } }
    if ns > 0 && i >= n - ns { savePNG(ldr, outdir + String(format: "/f%03d.png", i)) }
  }
  gt.sort(); pc.sort(); pt.sort()
  if R.profSplit && R.raster == nil { log(String(format: "나눠 잼 (가운데): 캐시 정리 + 갱신 %.2f ms, 경로 추적 %.2f ms, 노이즈 제거 + 출력 %.2f ms", pc[pc.count / 2] * 1000, pt[pt.count / 2] * 1000, gt[gt.count / 2] * 1000)) }
  if R.profSplit, let rr = R.raster { let k = rp.count / 2; log(String(format: "래스터 나눠 잼 (가운데): 그림자 %.2f, 가시성 %.2f, 셰이딩 (+GTAO / SSR) %.2f, 확대 + 출력 %.2f ms", rp.map { $0[0] }.sorted()[k], rp.map { $0[1] }.sorted()[k], rp.map { $0[2] }.sorted()[k], rp.map { $0[3] }.sorted()[k])); _ = rr }
  log(String(format: "실시간 %dx%d -> 출력 %dx%d, GPU 가운데 %.2f ms (p90 %.2f), %d 장, 회전 %.1f 도/초", rs.x, rs.y, out.x, out.y, gt[gt.count / 2] * 1000, gt[gt.count * 9 / 10] * 1000, n, yr * 180 / .pi))
  if let rr = R.raster { log(String(format: "래스터: 삼각형 %d, 그리기 %d, 인스턴스 목록 %d, 그림자 삼각형 (마지막 다시 그림) %d, CPU 자르기 %.2f ms", rr.stats.tris, rr.stats.draws, rr.stats.inst, rr.stats.shadowTris, rr.cullMs)) }
  exit(0)
}
if mode == "survey" {
  // 여러 시점 한 번에 (세계 한 번 짓기): --poses 파일, 줄마다 "이름 x z yaw(도) pitch(도) fov(도) [눈높이 1.6]", # 은 설명
  //   눈높이는 땅 (Campus.height) 위. 출력 --outdir/이름.jpg
  let w = Int(arg("w") ?? "1280")!, h = Int(arg("h") ?? "720")!, spp = Int(arg("spp") ?? "48")!
  let outdir = arg("outdir") ?? root.appendingPathComponent("shots/survey").path
  R.useDenoiser = false
  R.resize(render: SIMD2(w, h), output: SIMD2(w, h))
  let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); outDesc.usage = [.shaderWrite, .shaderRead]; outDesc.storageMode = .private
  let ldr = device.makeTexture(descriptor: outDesc)!
  let lines = (try String(contentsOfFile: arg("poses")!, encoding: .utf8)).split(separator: "\n")
  for ln in lines {
    let f = ln.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
    if f.count < 6 || f[0].hasPrefix("#") { continue }
    var c = Camera(); let x = Float(f[1])!, z = Float(f[2])!
    let eye = f.count > 6 ? Float(f[6])! : 1.6
    c.pos = SIMD3(x, f.count > 7 ? Float(f[7])! : (Campus.ground.map { Campus.height($0, x, z) } ?? 0) + eye, z)   // 12-02: 8 번째 칸 = 절대 높이 (파노 카메라, 정밀 모형 바닥 위 등)
    c.yaw = Float(f[3])! * .pi / 180; c.pitch = Float(f[4])! * .pi / 180; c.fovY = Float(f[5])! * .pi / 180
    R.accumN = 0
    for _ in 0..<2 {
      for _ in 0..<4 { let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: c, accumulate: true); cb.commit() }
      let cb = queue.makeCommandBuffer()!; R.encodeMeter(cb); cb.commit(); cb.waitUntilCompleted()
      R.sky.ev100 = R.meteredEV(); R.accumN = 0
    }
    for i in 0..<spp {
      let cb = queue.makeCommandBuffer()!
      R.encodeFrame(cb, cam: c, accumulate: true)
      if i == spp - 1 { R.encodePresent(cb, src: R.color, dst: ldr); cb.commit(); cb.waitUntilCompleted() } else { cb.commit() }
    }
    savePNG(ldr, outdir + "/" + f[0] + "." + (arg("ext") ?? "jpg"))
    log(String(format: "%@ (%.1f, %.2f, %.1f)", f[0], c.pos.x, c.pos.y, c.pos.z))
  }
  exit(0)
}
if mode == "shot" {
  let w = Int(arg("w") ?? "1920")!, h = Int(arg("h") ?? "1080")!, spp = Int(arg("spp") ?? "256")!
  let denoise = (arg("denoise") ?? "0") == "1"
  R.useDenoiser = denoise
  let cam = initialCamera()
  // 사진 카메라는 사진 화면비 그대로 (fov 는 세로)
  R.resize(render: denoise ? SIMD2(w / 2, h / 2) : SIMD2(w, h), output: SIMD2(w, h))
  let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); outDesc.usage = [.shaderWrite, .shaderRead]; outDesc.storageMode = .private
  let ldr = device.makeTexture(descriptor: outDesc)!
  // 자동 노출: 몇 장으로 측광 → EV 고정 → 누적 다시 (사진기 측광과 같은 식)
  if arg("ev") == nil {
    for _ in 0..<2 {
      for _ in 0..<4 { let cb = queue.makeCommandBuffer()!; R.encodeFrame(cb, cam: cam, accumulate: true); cb.commit() }
      let cb = queue.makeCommandBuffer()!; R.encodeMeter(cb); cb.commit(); cb.waitUntilCompleted()
      R.sky.ev100 = R.meteredEV(); R.accumN = 0
    }
    log(String(format: "측광 EV100 %.2f", R.sky.ev100))
  }
  let t0 = Date()
  var gpu = 0.0
  for i in 0..<spp {
    let cb = queue.makeCommandBuffer()!
    R.encodeFrame(cb, cam: cam, accumulate: !denoise)
    if i == spp - 1 { R.encodePresent(cb, src: R.raster != nil ? R.displaySource : (denoise ? R.output : R.color), dst: ldr) }
    cb.commit(); if i % 8 == 7 { cb.waitUntilCompleted(); gpu += cb.gpuEndTime - cb.gpuStartTime } else if i == spp - 1 { cb.waitUntilCompleted() }
  }
  let out = arg("out") ?? root.appendingPathComponent("shots/shot.png").path
  savePNG(ldr, out)
  log(String(format: "촬영 %@ %dx%d %d spp, %.1f s, GPU 평균 %.2f ms/프레임 (8 장마다 잼) (해 고도 %.1f° 방위 %.0f°)", out, w, h, spp, Date().timeIntervalSince(t0), gpu * 1000 / Double(max(1, spp / 8)), R.sunInfo.alt, R.sunInfo.az))
  exit(0)
}

// play
if let s = arg("scale") { _ = s }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate(make: {
  let v = GameView(frame: NSRect(x: 0, y: 0, width: 1600, height: 900), renderer: R, cam: initialCamera())
  R.post.grain = Float(arg("grain") ?? "0")!   // 12-03: 게임은 낟알 끔 (매 프레임 바뀌는 잡음이 자글거림으로 보임). 사진 (shot) 은 그대로
  if World.raster { v.renderScale = 0.5; v.displayScale = 1; v.maxScale = 0.85 }   // 12-04 래스터: 화소 비용이 작음 (MetalFX 시간 확대로 화면까지)
  else if !hwRT { v.renderScale = 0.25; v.displayScale = 0.5; v.maxScale = 0.35; R.realtimeBounces = 1 }   // M1 / M2: 소프트웨어 광선 추적
  v.applySaved(skipTime: arg("time") != nil)   // 12-04 메뉴에서 저장한 설정 (명령줄이 이김)
  if let s = arg("scale") { v.renderScale = Float(s)!; v.autoScale = false }
  v.autoMove = arg("automove") == "1"
  if let t = arg("autostop") { v.autoStop = Int(t)! }
  if let d = arg("display") { v.displayScale = Float(d)! }
  if let n = arg("menutest") { v.menuTest = Int(n)!; v.autoPath = arg("out") ?? root.appendingPathComponent("shots/menu.png").path }
  if let n = arg("autoshot") { v.autoShot = Int(n)!; v.autoPath = arg("out") ?? root.appendingPathComponent("shots/play_auto.png").path }
  return v
})
app.delegate = delegate
app.run()
