// 12-06 교내 지도를 뿌리부터 쌓기 (사용자 "교내 지도를 체계적으로 쌓아줄 수 있어? 월드 구성의 루트를 따라가면 하나로 결정 되게").
//  세계 = 뿌리 (WorldGraph.root) 아래 단계 (stage) / 마디 (node) 의 나무. 마디마다 id 경로, 하는 일, 입력 자료, 앞선 마디 (deps), 끄는 인자.
//  짓기는 나무 차례 그대로 한 번씩 (deps 가 앞에 없으면 멈춤). 마디는 자기 결과만 만들고, 공유 상태 (땅 격자 G 등) 는 그 단계가 끝날 때
//  한 번 내보냄 (ground/publish). 마디가 만든 물체는 출처 (마디 id) 를 달고 (World.objNode), 장소 (구역 / 건물) 는 PlaceIndex 가 한 곳으로 정함.
//  => 어느 자리든 "뿌리 -> 장소 -> 단계 -> 마디 -> 입력 자료 -> 물체" 로 하나로 따라감 (`cau world tree`, `cau world where x,z`).
//  옛 main.swift 세계 짓기 closure 를 차례 / 코드 그대로 옮김 (화면 같음). 웹 내보내기 세계 (--world) 는 옛 길.
import Foundation
import Metal
import simd

struct WorldNode {
  let id: String          // "단계/이름"
  let title: String
  let inputs: [String]    // CG_ROOT 기준 입력 자료 (출처 따라가기 / 팩 열쇠)
  var deps: [String] = []
  var toggle: String? = nil   // --<인자> 0 이면 끔
  let run: (WorldBuild) throws -> String   // 돌려준 글 = 기록 한 줄
}

/// 짓는 동안 마디들이 같이 쓰는 것 (단계가 내보낸 것만)
final class WorldBuild {
  let B: MeshBuilder, W: World, tex: TextureLib, root: URL, device: MTLDevice
  var G: GroundInfo!                    // ground 단계가 고치고 ground/publish 가 내보냄
  var zones: [GroundZones.Face] = []
  var water = Material(), deck = Material(), terr = Material()
  var classMapTex: MTLTexture?, tintTex: MTLTexture?
  var nb = 0, np = 0
  var record: [(node: String, objs: Range<Int>, secs: Double, note: String)] = []
  init(B: MeshBuilder, W: World, tex: TextureLib, root: URL, device: MTLDevice) { self.B = B; self.W = W; self.tex = tex; self.root = root; self.device = device }
}

enum WorldGraph {
  static let lite = "3D-Dev-wt/lite/assets/lite", site = "sites/310/live/site", zonesDir = "recon/atl/ground/campus"
  static func on(_ k: String) -> Bool { (arg(k) ?? "1") != "0" }

  /// 뿌리: 단계 차례 = 짓는 차례. 단계 이름은 id 앞머리
  static let root: [WorldNode] = [
    // --- 1. ground: 땅 격자 (1 m DEM) 를 단계별로 고쳐 한 번 내보냄
    WorldNode(id: "ground/dem", title: "옛 1 m 땅 높이 (lite DEM)", inputs: [lite + "/height_demraw.bin", lite + "/lite.json"]) { b in b.G = try Campus.loadGround(); return "\(b.G.nx)x\(b.G.nz)" },
    WorldNode(id: "ground/zones", title: "땅 구역 면으로 땅 파기 (물 / 데크)", inputs: [zonesDir], deps: ["ground/dem"]) { b in b.zones = GroundZones.load(); GroundZones.carve(&b.G, b.zones); return "면 \(b.zones.count)" },
    WorldNode(id: "ground/campus-tiles", title: "캠퍼스 땅 타일 (땅 세션) 에 땅 맞추기", inputs: [site + "/campus", "native/data/campus", "native/data/class_fix.json"], deps: ["ground/zones"], toggle: "campus") { b in
      let nt = CampusGround.load(), np = CampusGround.pullTerrain(&b.G)
      let nfw = CampusGround.fillNearWalls(&b.G); if arg("fillgaps") != "0" { log("타일 틈 메운 꼭짓점 \(CampusGround.fillTileGaps(&b.G))") }; if arg("pullbldg") != "0" { log("건물 안 옛 땅 내린 꼭짓점 \(CampusGround.pullInsideBuildings(&b.G))") }; log("땅 판 밑 꼭짓점 \(CampusGround.pullUnderPatches(&b.G))"); log("옛 땅 뾰족점 고름 \(CampusGround.flattenSpikes(&b.G))"); log("벽 밑 메운 꼭짓점 \(nfw)")
      return "묶음 \(CampusGround.groups.count), 삼각형 \(nt), 옛 땅 내린 꼭짓점 \(np)" },
    WorldNode(id: "ground/surround", title: "310 둘레 층에 땅 맞추기", inputs: [site + "/surround_layer", "native/data/road_surface.json", "native/data/surround_skip.json"], deps: ["ground/campus-tiles"], toggle: "surround") { b in
      let ns = Surround.load(), np = Surround.pullTerrain(&b.G), nl = (arg("liftterrain") ?? "1") != "0" ? Surround.liftTerrain(&b.G) : 0, nc = CampusGround.liftToSurround(), ng = Surround.pullInsideGlassBoxes(&b.G); log("유리 상자 안 옛 땅 내림 \(ng)")
      return "묶음 \(Surround.groups.count), 삼각형 \(ns), 옛 땅 내린 꼭짓점 \(np), 올린 꼭짓점 \(nl), 차도 옆 타일 올린 꼭짓점 \(nc)" },
    WorldNode(id: "ground/bank-walls", title: "옹벽 앞뒤 땅 고치기", inputs: ["native/data/bank_wall.json"], deps: ["ground/dem"]) { b in BankWall.load(root: b.root); return "꼭짓점 \(BankWall.shapeTerrain(&b.G))" },
    WorldNode(id: "ground/publish", title: "땅 격자 내보내기 (뒤 마디는 읽기만)", inputs: [], deps: ["ground/bank-walls"]) { b in
      Campus.ground = b.G
      if let dp = ProcessInfo.processInfo.environment["CAU_DUMPG"] { b.G.h.withUnsafeBufferPointer { try? Data(buffer: $0).write(to: URL(fileURLWithPath: dp)) }; log("땅 높이 덤프 \(dp) \(b.G.nx)x\(b.G.nz)") }
      var water = Material(); water.baseColor = SIMD4(0.058, 0.055, 0.016, 1); water.rough = 0.012; water.flags = MatFlag.water   /* 11-19 Z03 / 11-18 밤 pano11838 탁한 녹황 연못 (main.swift 옛 주석) */
      var deck = Material(); deck.baseColor = SIMD4(0.16, 0.08, 0.055, 1); deck.rough = 0.7; deck.texBase = b.tex.index("track")
      var terr = Material(); terr.flags = MatFlag.terrain; terr.rough = 0.9
      b.water = water; b.deck = deck; b.terr = terr
      return "\(b.G.nx)x\(b.G.nz)" },
    // --- 2. map: 바닥 분류 / 색조 지도
    WorldNode(id: "map/class-map", title: "바닥 분류 지도 (lite seg.png)", inputs: [lite + "/seg.png"], deps: []) { b in b.classMapTex = Campus.classTexture(device: b.device); return "\(Campus.classW)x\(Campus.classH)" },
    WorldNode(id: "map/tint", title: "바닥 색조 지도 (S-Map)", inputs: [lite + "/smap.jpg"], deps: ["map/class-map"]) { b in b.tintTex = GroundTint.texture(device: b.device); return "" },
    // --- 3. surface: 바닥 면
    WorldNode(id: "surface/zone-faces", title: "땅 구역 물 / 데크 면 (캠퍼스 타일이 없을 때만)", inputs: [zonesDir], deps: ["ground/publish"]) { b in let nz = CampusGround.loaded ? 0 : GroundZones.add(b.B, b.zones, waterMat: b.water, deckMat: b.deck); return "면 \(b.zones.count), 물 / 데크 \(nz)" },
    WorldNode(id: "surface/terrain", title: "옛 1 m 땅 면", inputs: [], deps: ["ground/publish"], toggle: "terrain") { b in Campus.addTerrain(b.B, b.G, mat: b.terr); return "" },
    WorldNode(id: "surface/campus-tiles", title: "캠퍼스 땅 타일 면 + 땅 위 표시", inputs: [site + "/campus", "native/data/ground_marks.json", "native/data/marks"], deps: ["ground/campus-tiles"]) { b in
      guard CampusGround.loaded else { return "타일 없음" }
      return "재질 \(CampusGround.add(b.B, tex: b.tex, water: b.water)), 표시 칸 \(GroundMarks.add(b.B, root: b.root, G: b.G, tex: b.tex))" },
    WorldNode(id: "surface/surround-layer", title: "310 둘레 층 면", inputs: [site + "/surround_layer"], deps: ["ground/surround"]) { b in Surround.groups.isEmpty ? "없음" : "삼각형 \(Surround.add(b.B, tex: b.tex))" },
    WorldNode(id: "surface/far-terrain", title: "먼 땅 (서울 DEM)", inputs: ["native/data/far"], deps: ["ground/publish"], toggle: "far") { b in "삼각형 \(FarTerrain.add(b.B, root: b.root, G: b.G))" },
    // --- 4. structure: 건물 / 구조물
    WorldNode(id: "structure/bank-walls", title: "자연석 옹벽 블록", inputs: ["native/data/bank_wall.json"], deps: ["ground/bank-walls"]) { b in "블록 \(BankWall.add(b.B, tex: b.tex))" },
    WorldNode(id: "structure/glb-models", title: "옛 앱 에스컬레이터 / 유리 덮개 모델", inputs: [site + "/models"], deps: ["ground/surround"], toggle: "esc") { b in Surround.groups.isEmpty ? "없음" : "모델 \(GLBModels.add(b.B, tex: b.tex))" },
    WorldNode(id: "structure/buildings", title: "캠퍼스 건물 (윤곽 + 창 + 외장)", inputs: [site + "/campus_bldg/outlines.json", site + "/campus_bldg/windows.json", "native/data/facades.json", "native/data/bldg_exclude.json", "native/data/lite_skip.json"], deps: ["ground/publish"]) { b in
      b.nb = try Campus.addBuildings(b.B, ground: b.G, wallTex: b.tex.index("concrete"), roofTex: b.tex.index("concrete"), brickTex: b.tex.index("brick"), graniteTex: b.tex.index("granite"), slabTex: b.tex.index("concrete_slab"), metalTex: b.tex.index("metal"), rubbleTex: b.tex.index("rubble")); return "solid \(b.nb)" },
    WorldNode(id: "structure/entrances-prepare", title: "310 현관 준비", inputs: ["native/data/b310_entrances.json"], deps: []) { b in Entrances.prepare(b.root); return "" },
    WorldNode(id: "structure/precise", title: "정밀 건물 (310 등, 사이트 v2)", inputs: [site + "/v2", "native/data/precise"], deps: ["ground/publish"], toggle: "precise") { b in b.np = try Precise.add(b.B, root: b.root, tex: b.tex); return "재질 묶음 \(b.np)" },
    WorldNode(id: "structure/entrances", title: "310 현관", inputs: ["native/data/b310_entrances.json"], deps: ["structure/entrances-prepare"]) { b in "\(Entrances.add(b.B, root: b.root, tex: b.tex))" },
    WorldNode(id: "structure/facade-overlay", title: "외장 덧붙임", inputs: ["native/data/facade_overlay.json"], deps: ["structure/buildings"]) { b in "\(FacadeOverlay.add(b.B, root: b.root, tex: b.tex))" },
    WorldNode(id: "structure/offcampus", title: "캠퍼스 밖 건물 (gfx 앱 규칙)", inputs: ["3D-Dev-wt/gfx/assets/cau/cau.json", "native/data/osm"], deps: ["ground/publish"]) { b in "\(Offcampus.add(b.B, b.G, tex: b.tex))" },
    // --- 5. network: 도로망
    WorldNode(id: "network/roads", title: "도로망 (OpenDRIVE 망)", inputs: ["recon/road/network/network.json", "native/data/road_extend.json", "native/data/road_humps.json"], deps: ["ground/publish"], toggle: "roads") { b in let (nr, nm) = Roads.add(b.B, b.G, tex: b.tex); return "길 \(nr), 칠 조각 \(nm)" },
    // --- 6. place: 장소 (연못, 축구장)
    WorldNode(id: "place/soccer-field", title: "축구장", inputs: [], deps: ["ground/publish"]) { b in SoccerField.add(b.B, b.G); return "" },
    WorldNode(id: "place/pond-edge", title: "청룡 연못 물가 / 데크 / 바닥", inputs: [], deps: ["ground/publish"], toggle: "shrubs") { b in let (nr, nt) = PondEdge.add(b.B, tex: b.tex); return "막돌 \(nr), 풀 포기 \(nt), 데크 널 \(PondEdge.addDeck(b.B, tex: b.tex)), 바닥 삼각형 \(PondEdge.addBottom(b.B))" },
    WorldNode(id: "place/pond-garden", title: "연못 정원 (데크, 판석, 의자, 안내판, 바위)", inputs: ["native/data/pond_garden.json"], deps: ["place/pond-edge"], toggle: "shrubs") { b in
      "데크 널 \(PondGarden.addDecks(b.B, tex: b.tex)), 판석 삼각형 \(PondGarden.addPaths(b.B, tex: b.tex)), 의자 / 휴지통 \(PondGarden.addProps(b.B, tex: b.tex)), 널길 / 안내판 \(PondGarden.addWalksSigns(b.B, tex: b.tex)), 장소 바위 \(PondGarden.addRocks(b.B, tex: b.tex))" },
    // --- 7. vegetation: 식물
    WorldNode(id: "vegetation/lawn", title: "잔디 조각", inputs: ["native/data/ground_marks.json"], deps: ["map/class-map", "network/roads"], toggle: "grass") { b in "조각 \(Lawn.add(b.B, b.G))" },
    WorldNode(id: "vegetation/shrub-beds", title: "화단 덮개", inputs: ["native/data/gardens.json"], deps: ["ground/publish"], toggle: "beds") { b in _ = ShrubBeds.add(b.B, tex: b.tex); return "" },
    WorldNode(id: "vegetation/shrubs", title: "관목 (화단 덮개가 덮은 칸을 봄)", inputs: ["native/data/trees.json"], deps: ["vegetation/shrub-beds"], toggle: "shrubs") { b in try Shrubs.add(b.B, path: b.root.appendingPathComponent("data/trees.json"), skipOffcampus: false); return "" },
    WorldNode(id: "vegetation/hedges", title: "사진 생울타리", inputs: ["native/data/hedges_extra.json"], deps: ["vegetation/shrubs"], toggle: "shrubs") { b in "잎 \(Hedges.add(b.B, root: b.root, tex: b.tex))" },
    WorldNode(id: "vegetation/trees", title: "나무 (숲 / 정원 짜임)", inputs: ["native/data/trees.json", "native/data/trees_extra.json", "native/data/tree_fix.json", "native/data/forest_polys.json"], deps: ["ground/publish"], toggle: "trees") { b in
      try Forest.add(b.B, origin: .zero, path: b.root.appendingPathComponent(arg("treesfile") ?? "data/trees.json"), limit: Int(arg("treelimit") ?? "1000000")!); return "" },
    // --- 8. landmark: 표지물
    WorldNode(id: "landmark/dragon", title: "청룡상", inputs: ["native/data/place_props.json"], deps: ["ground/publish"]) { b in Statue.addDragon(b.B, tex: b.tex); return "" },
    WorldNode(id: "landmark/monument101", title: "101 앞 기념물", inputs: [], deps: ["ground/publish"]) { b in Statue.addMonument101(b.B, tex: b.tex, G: b.G); return "" },
    // --- 9. props: 소품
    WorldNode(id: "props/parked-cars", title: "주차된 차 (S-Map 정사)", inputs: ["native/data/cars.json", "native/data/cars"], deps: ["ground/publish"]) { b in "차 \(Cars.add(b.B, root: b.root, G: b.G))" },
    // --- 10. light: 빛
    WorldNode(id: "light/lamps", title: "가로등 (밤 사진 자리)", inputs: ["recon/night/lamps_campus.json"], deps: []) { b in "등 \(Lamps.add(b.B))" },
  ]

  /// 나무 차례대로 짓기. 끈 마디 (toggle) 는 건너뜀. deps 가 앞에 (또는 꺼져) 없으면 멈춤
  static func build(_ b: WorldBuild) throws {
    var done = Set<String>(), skipped = Set<String>()
    let t0 = Date()
    for n in root {
      for d in n.deps where !done.contains(d) && !skipped.contains(d) { fatalError("세계 나무: \(n.id) 가 앞선 마디 \(d) 를 기다리는데 앞에 없음 (WorldGraph.root 차례)") }
      if let t = n.toggle, !on(t) { skipped.insert(n.id); b.record.append((n.id, b.B.objs.count..<b.B.objs.count, 0, "꺼짐 (--\(t) 0)")); continue }
      if n.id == "vegetation/shrub-beds" && !on("shrubs") { skipped.insert(n.id); continue }   // 옛 짓기: 화단 덮개는 --shrubs 와 --beds 둘 다
      let o0 = b.B.objs.count, ts = Date()
      let note = try n.run(b)
      let secs = Date().timeIntervalSince(ts)
      b.record.append((n.id, o0..<b.B.objs.count, secs, note))
      if !note.isEmpty { log("[\(n.id)] \(n.title): \(note)") }
      done.insert(n.id)
    }
    log(String(format: "세계 나무: 마디 %d (끔 %d), 물체 %d, %.1f s", done.count, skipped.count, b.B.objs.count, Date().timeIntervalSince(t0)))
    if ProcessInfo.processInfo.environment["CAU_WGHASH"] == "1" { log("세계 지문: " + contentHash(b.B)) }
  }

  /// 차례와 무관한 세계 지문: 물체마다 (이름, 변환, 재질, 형상 꼭짓점 / 색인) 해시를 모아 정렬해 다시 해시. 짓는 차례를 바꿔도 같은 세계인지 확인
  static func contentHash(_ B: MeshBuilder) -> String {
    var per = [UInt64]()
    for (gi, o) in B.objs.enumerated() {
      _ = gi
      let G = B.geos[o.geo]; let v0 = G.vertexBase
      let v1 = o.geo + 1 < B.geos.count ? B.geos[o.geo + 1].vertexBase : B.pos.count / 3
      var h = Array(o.name.utf8).withUnsafeBytes { StableID.fnv($0) }
      h = o.xforms.withUnsafeBytes { StableID.fnv($0, h) }; h = o.mats.withUnsafeBytes { StableID.fnv($0, h) }; h = o.tints.withUnsafeBytes { StableID.fnv($0, h) }
      if v1 > v0 { h = B.pos[(v0 * 3)..<(v1 * 3)].withUnsafeBytes { StableID.fnv($0, h) } }
      for gr in G.groups { h = B.idx[gr.indexOffset..<(gr.indexOffset + gr.count)].withUnsafeBytes { StableID.fnv($0, h) }; var m = Int32(gr.mat); h = withUnsafeBytes(of: &m) { StableID.fnv($0, h) } }
      per.append(h)
    }
    per.sort()
    return String(format: "%016llx (물체 %d)", per.withUnsafeBytes { StableID.fnv($0) }, per.count)
  }

  /// 물체 차례 -> 만든 마디 id (World.objNode). 팩에도 넣음
  static func objNodes(_ b: WorldBuild) -> [String] {
    var out = [String](repeating: "", count: b.B.objs.count)
    for r in b.record { for i in r.objs where i < out.count { out[i] = r.node } }
    return out
  }

  /// cau world tree: 나무 (단계 / 마디 / 입력 / deps / 물체 수)
  static func printTree(objNode: [String], instCount: [Int]) {
    var byNode = [String: (n: Int, inst: Int)]()
    for (i, nid) in objNode.enumerated() where i < instCount.count { var e = byNode[nid] ?? (0, 0); e.n += 1; e.inst += instCount[i]; byNode[nid] = e }
    print("세계 뿌리 (WorldGraph.root, 짓는 차례)")
    var stage = ""
    for n in root {
      let st = String(n.id.split(separator: "/").first ?? "")
      if st != stage { stage = st; print("├─ \(st)") }
      let c = byNode[n.id].map { " — 물체 \($0.n), 인스턴스 \($0.inst)" } ?? ""
      print("│  ├─ \(n.id)  \(n.title)\(c)" + (n.toggle.map { "  [--\($0) 0 = 끔]" } ?? ""))
      if !n.deps.isEmpty { print("│  │    앞: " + n.deps.joined(separator: ", ")) }
      if !n.inputs.isEmpty { print("│  │    입력: " + n.inputs.joined(separator: ", ")) }
    }
  }
}

// --- 장소: 어느 자리든 한 곳으로. 차례 = 건물 윤곽 안 -> 땅 구역 (recon/atl/ground/campus/z*, 서로 안 겹침) -> 캠퍼스 남은 곳 -> 캠퍼스 밖
enum PlaceIndex {
  struct Place { let id: String; let name: String; let rings: [[SIMD2<Float>]] }
  static var zones: [Place] = [], buildings: [Place] = []
  static var campusBox = SIMD4<Float>(-560, -230, 281, 681)   // lite 맵 격자 (x0, z0, x1, z1): 이 안 = 캠퍼스
  static func load() {
    let dir = CG_ROOT + "/" + WorldGraph.zonesDir
    zones = []
    for z in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted() where z.hasPrefix("z") {
      guard let d = FileManager.default.contents(atPath: dir + "/" + z + "/input.json"), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = J["aoi"] as? [[Double]] else { continue }
      var rings = [a.map { SIMD2(Float($0[0]), Float($0[1])) }]
      for r in (J["aoi_more"] as? [[[Double]]]) ?? [] where r.count >= 3 { rings.append(r.map { SIMD2(Float($0[0]), Float($0[1])) }) }
      zones.append(Place(id: "zone/" + z, name: J["name"] as? String ?? z, rings: rings))
    }
    buildings = []
    if let d = FileManager.default.contents(atPath: CG_ROOT + "/" + WorldGraph.site + "/campus_bldg/outlines.json"), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
      let B = (J["buildings"] as? [String: Any]) ?? J
      for (k, v) in B.sorted(by: { $0.key < $1.key }) {
        guard let o = v as? [String: Any] else { continue }
        let solids = (o["solids"] as? [[String: Any]]) ?? []   // 덩이 (L0 = 몸채) 윤곽
        let rings = solids.filter { ($0["layer"] as? String ?? "L0") == "L0" }.compactMap { $0["outline"] as? [[Double]] }.filter { $0.count >= 3 }.map { $0.map { SIMD2(Float($0[0]), Float($0[1])) } }
        if !rings.isEmpty { buildings.append(Place(id: "building/" + k, name: ((o["num"] as? String).map { $0 + " " } ?? "") + ((o["name"] as? String) ?? k), rings: rings)) }
      }
    }
  }
  static func inside(_ p: SIMD2<Float>, _ r: [SIMD2<Float>]) -> Bool {
    var c = false; var j = r.count - 1
    for i in 0..<r.count { if (r[i].y > p.y) != (r[j].y > p.y) && p.x < (r[j].x - r[i].x) * (p.y - r[i].y) / (r[j].y - r[i].y) + r[i].x { c.toggle() }; j = i }
    return c
  }
  /// 한 자리 -> 장소 하나
  static func place(at p: SIMD2<Float>) -> (id: String, name: String) {
    for b in buildings where b.rings.contains(where: { inside(p, $0) }) { return (b.id, b.name) }
    for z in zones where z.rings.contains(where: { inside(p, $0) }) { return (z.id, z.name) }
    if p.x >= campusBox.x && p.x <= campusBox.z && p.y >= campusBox.y && p.y <= campusBox.w { return ("campus/other", "캠퍼스 (구역 밖)") }
    return ("offcampus", "캠퍼스 밖")
  }
}
