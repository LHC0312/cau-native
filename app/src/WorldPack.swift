// 12-06 P1 토대 1 단계: 구운 세계 팩 (docs/ARCHITECTURE.md). 규칙 생성기 30 여 개가 켤 때마다 세계를 다 짓던 것을
//  한 번 지어 (cau cook, 또는 팩이 없거나 낡았을 때 켜면서) data/cooked/world.pack 에 두고, 다음부터는 그것만 읽음.
//  - 팩 = MeshBuilder 결과 (꼭짓점 / 속성 / 색인 / 형상 / 물체) + 고친 땅 높이 격자 + 등 목록 + 질감 이름 표
//  - 열쇠 (fingerprint) = 팩 판 + 생성기 소스 (렌더러 / 게임 / 메뉴 코드 뺌) + 입력 자료 (경로, 크기, 수정 시각) + 잎 밀도.
//    다르면 그냥 지금처럼 짓고 새로 씀 -> 다른 세션이 생성기 / 자료를 고쳐도 낡은 팩이 화면을 가리지 않음
//  - 앱 번들 (소스 없음) 은 make_app 이 만든 팩을 믿음 (판 + 질감 표만 확인)
//  - 생성기에 영향 주는 시험 인자 (--terrain 0 등) 가 있으면 팩을 안 씀 / 안 씀
//  - 압축: 칸 (64 MB) 마다 LZFSE, 읽을 때 칸을 바로 제자리 배열에 풀어 따로 드는 메모리가 칸 하나 (8 GB M1)
import Foundation
import Compression
import CryptoKit
import simd

enum WorldPack {
  static let version: UInt32 = 3   // 2: 걷는 면 높이 격자, 3: 물체 -> 세계 나무 마디
  static let magic: [UInt8] = Array("CAUWPK".utf8)
  static var path: URL { URL(fileURLWithPath: CG_ROOT + "/native/data/cooked/world.pack") }
  static let chunk = 64 << 20

  // 생성기 결과에 영향이 없는 인자 (렌더 / 시점 / 시험 출력). 이 밖의 인자가 있으면 팩을 안 씀
  static let runtimeArgs: Set<String> = ["raster", "scale", "display", "pose", "eye", "ev", "frames", "save", "outdir", "yawrate", "rcfg", "prof", "pipe", "w", "h", "spp", "out",
    "time", "menutest", "lodk", "impl", "rtune", "rtune2", "rtune3", "cam", "night", "season", "sat", "grain", "rtb", "vis", "clouds", "cloudtau", "evcomp", "bounces", "interp",
    "stillafter", "stillsave", "root", "stillsave", "autostop", "auto", "fov", "pack", "treedensity"]
  static var argsEligible: Bool {
    var i = 2; let a = CommandLine.arguments
    while i < a.count { if a[i].hasPrefix("--") { let k = String(a[i].dropFirst(2)); if !runtimeArgs.contains(k) { log("팩: 생성기 인자 --\(k) 있음 -> 팩 안 씀"); return false }; i += 2 } else { i += 1 } }
    let e = ProcessInfo.processInfo.environment
    return e["CAU_LAWNRING"] == nil && e["CAU_NOPACK"] != "1" && e["SWIFT_DETERMINISTIC_HASHING"] == "1"   // 해시가 실행마다 다르면 짓기 결과가 달라 팩을 쓰면 안 됨
  }

  /// 소스가 있는 개발 실행인가 (번들은 소스가 없음)
  static var devTree: Bool { !Bundle.main.bundlePath.hasSuffix(".app") && FileManager.default.fileExists(atPath: CG_ROOT + "/native/app/src/main.swift") }   // 12-06: 번들 안에도 추적으로 소스가 복사되어 들어가 (지문이 읽으니까) 옛 검사로는 번들을 개발 실행으로 보고 일부 파일로 열쇠를 셈 -> 늘 안 맞아 켤 때마다 세계를 새로 지음. .app 안이면 번들 팩을 믿음

  /// 열쇠: 생성기 소스 내용 + 입력 자료 목록 (경로 / 크기 / 수정 시각) + 잎 밀도 + 판
  static func fingerprint(treeDensity: Float) -> String {
    var h = SHA256()
    func add(_ s: String) { h.update(data: Data(s.utf8)) }
    add("v\(version) dens \(treeDensity)")
    let fm = FileManager.default
    let src = CG_ROOT + "/native/app/src"
    let runtimeOnly: Set<String> = ["Raster.swift", "Renderer.swift", "Game.swift", "Menu.swift", "Update.swift", "Textures.swift", "WorldPack.swift", "Occlusion.swift", "Device.swift"]
    for f in ((try? fm.contentsOfDirectory(atPath: src)) ?? []).sorted() where f.hasSuffix(".swift") && !runtimeOnly.contains(f) {
      add(f); if let d = fm.contents(atPath: src + "/" + f) { h.update(data: d) } }
    // 입력 자료 (docs/inputs.md). 실행 때만 쓰는 것 (질감, 프로브, 구운 팩) 은 뺌
    let roots = ["native/data", "sites/310/live/site", "3D-Dev-wt/lite/assets/lite", "3D-Dev-wt/gfx/assets/cau/cau.json", "recon/road/network/network.json",
                 "recon/night/lamps_campus.json", "recon/atl/ground/campus", "recon/atl/b310_surround/stair_field"]
    let skip = ["native/data/tex_dl", "native/data/tex_gen", "native/data/tex_photo", "native/data/probes", "native/data/cooked", "native/data/test"]
    for r in roots {
      let base = CG_ROOT + "/" + r
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: base, isDirectory: &isDir) else { add("missing \(r)"); continue }
      let files: [String] = isDir.boolValue ? (fm.enumerator(atPath: base)?.compactMap { $0 as? String } ?? []).map { r + "/" + $0 } : [r]
      for f in files.sorted() where !skip.contains(where: { f.hasPrefix($0) }) {
        guard let at = try? fm.attributesOfItem(atPath: CG_ROOT + "/" + f), (at[.type] as? FileAttributeType) == .typeRegular else { continue }
        add("\(f) \((at[.size] as? NSNumber)?.int64Value ?? 0) \(Int(((at[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))")
      }
    }
    return h.finalize().map { String(format: "%02x", $0) }.joined()
  }

  struct Side { var ground: GroundInfo?; var surface: GroundInfo?; var lamps: [LampGPU]; var texNames: [String]; var objNode: [String] = [] }

  // MARK: 쓰기
  static func write(_ B: MeshBuilder, side: Side, key: String, to url: URL) throws {
    let t0 = Date()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let tmp = url.appendingPathExtension("tmp")
    FileManager.default.createFile(atPath: tmp.path, contents: nil)
    let fh = try FileHandle(forWritingTo: tmp)
    defer { try? fh.close() }
    var raw = 0, comp = 0
    func w(_ d: Data) { fh.write(d) }
    func u32(_ v: UInt32) { var x = v; w(Data(bytes: &x, count: 4)) }
    func u64(_ v: UInt64) { var x = v; w(Data(bytes: &x, count: 8)) }
    // 큰 덩이: [원래 길이][칸 수] + 칸마다 [원래][압축][바이트]
    func blob(_ p: UnsafeRawBufferPointer) {
      u64(UInt64(p.count)); let n = (p.count + chunk - 1) / chunk; u32(UInt32(n))
      let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk + 4096); defer { dst.deallocate() }
      for c in 0..<n {
        let o = c * chunk, len = min(chunk, p.count - o)
        let cl = compression_encode_buffer(dst, chunk + 4096, p.baseAddress!.advanced(by: o).assumingMemoryBound(to: UInt8.self), len, nil, COMPRESSION_LZFSE)
        if cl == 0 || cl >= len { u32(UInt32(len)); u32(0); w(Data(bytes: p.baseAddress!.advanced(by: o), count: len)) }   // 압축 안 됨 -> 날것
        else { u32(UInt32(len)); u32(UInt32(cl)); w(Data(bytes: dst, count: cl)) }
        raw += len; comp += (cl == 0 || cl >= len) ? len : cl
      }
    }
    func arr<T>(_ a: [T]) { a.withUnsafeBytes { blob($0) } }
    // 작은 구조 (형상 / 물체 / 곁 자료) 는 한 덩이로 모아 압축
    var meta = Data()
    func mu32(_ v: UInt32) { var x = v; meta.append(Data(bytes: &x, count: 4)) }
    func mstr(_ s: String) { let d = Data(s.utf8); mu32(UInt32(d.count)); meta.append(d) }
    func marr<T>(_ a: [T]) { mu32(UInt32(a.count)); a.withUnsafeBytes { meta.append(contentsOf: $0) } }
    mu32(UInt32(B.geos.count))
    for g in B.geos { mu32(UInt32(g.vertexBase)); mu32(g.hasN ? 1 : 0); mu32(UInt32(g.groups.count)); for gr in g.groups { mu32(UInt32(gr.indexOffset)); mu32(UInt32(gr.count)); mu32(UInt32(bitPattern: Int32(gr.mat))) } }
    mu32(UInt32(B.objs.count))
    for o in B.objs { mu32(UInt32(o.geo)); mstr(o.name); mu32(o.tintMode); marr(o.xforms); marr(o.tints); marr(o.mats); marr(o.flagsX) }
    for gg in [side.ground, side.surface] { if let G = gg { mu32(1); var f = [G.x0, G.z0, G.d]; meta.append(Data(bytes: &f, count: 12)); mu32(UInt32(G.nx)); mu32(UInt32(G.nz)); marr(G.h) } else { mu32(0) } }
    marr(side.lamps)
    mu32(UInt32(side.texNames.count)); for n in side.texNames { mstr(n) }
    mu32(UInt32(side.objNode.count)); for n in side.objNode { mstr(n) }   // 3: 물체 -> 세계 나무 마디
    // 머리
    w(Data(magic)); u32(version); mstr2(key, w); u32(UInt32(MemoryLayout<VAttr>.stride)); u32(UInt32(MemoryLayout<Material>.stride))
    meta.withUnsafeBytes { blob($0) }
    arr(B.pos); arr(B.attrs); arr(B.idx)
    try fh.synchronize(); try? fh.close()
    try? FileManager.default.removeItem(at: url)
    try FileManager.default.moveItem(at: tmp, to: url)
    log(String(format: "팩 씀: %@ (%.0f MB -> %.0f MB, %.1f s)", url.lastPathComponent, Double(raw) / 1e6, Double(comp) / 1e6, Date().timeIntervalSince(t0)))
  }
  private static func mstr2(_ s: String, _ w: (Data) -> Void) { let d = Data(s.utf8); var n = UInt32(d.count); w(Data(bytes: &n, count: 4)); w(d) }

  // MARK: 읽기
  enum PackError: Error { case bad(String) }
  /// key = nil 이면 열쇠를 안 봄 (번들). 맞지 않으면 nil
  static func read(_ url: URL, key: String?, into B: MeshBuilder, texNames: [String]) throws -> Side? {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? fh.close() }
    let t0 = Date()
    func rd(_ n: Int) throws -> Data { let d = try fh.read(upToCount: n) ?? Data(); if d.count != n { throw PackError.bad("짧음") }; return d }
    func ru32() throws -> UInt32 { try rd(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
    func ru64() throws -> UInt64 { try rd(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) } }
    guard try rd(magic.count) == Data(magic), try ru32() == version else { log("팩: 판이 다름 -> 새로 지음"); return nil }
    let kl = Int(try ru32()); let k = String(data: try rd(kl), encoding: .utf8) ?? ""
    if let key, k != key { log("팩: 입력 / 생성기가 바뀜 -> 새로 지음"); return nil }
    guard try ru32() == UInt32(MemoryLayout<VAttr>.stride), try ru32() == UInt32(MemoryLayout<Material>.stride) else { log("팩: 구조 크기가 다름 -> 새로 지음"); return nil }
    // 덩이를 제자리 배열로
    func blob<T>(_ type: T.Type) throws -> [T] {
      let total = Int(try ru64()), n = Int(try ru32())
      let count = total / MemoryLayout<T>.stride
      var out = [T](); var failed: Error?
      out = [T](unsafeUninitializedCapacity: count) { buf, init_ in
        let dst = UnsafeMutableRawPointer(buf.baseAddress!)
        var o = 0
        do {
          for _ in 0..<n {
            let len = Int(try ru32()), cl = Int(try ru32())
            if cl == 0 { let d = try rd(len); d.withUnsafeBytes { dst.advanced(by: o).copyMemory(from: $0.baseAddress!, byteCount: len) } }
            else { let d = try rd(cl); let got = d.withUnsafeBytes { compression_decode_buffer(dst.advanced(by: o).assumingMemoryBound(to: UInt8.self), len, $0.baseAddress!.assumingMemoryBound(to: UInt8.self), cl, nil, COMPRESSION_LZFSE) }; if got != len { throw PackError.bad("풀기 실패") } }
            o += len
          }
        } catch { failed = error }
        init_ = failed == nil ? count : 0
      }
      if let failed { throw failed }
      return out
    }
    let meta: [UInt8] = try blob(UInt8.self)
    var mo = 0
    func mu32() -> UInt32 { let v = meta.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: mo, as: UInt32.self) }; mo += 4; return v }
    func mstr() -> String { let n = Int(mu32()); let s = String(decoding: meta[mo..<(mo + n)], as: UTF8.self); mo += n; return s }
    func marr<T>(_ t: T.Type) -> [T] { let n = Int(mu32()); let bytes = n * MemoryLayout<T>.stride; let a = meta.withUnsafeBytes { p in (0..<n).map { p.loadUnaligned(fromByteOffset: mo + $0 * MemoryLayout<T>.stride, as: T.self) } }; mo += bytes; return a }
    var geos = [GeoRec]()
    for _ in 0..<Int(mu32()) { let vb = Int(mu32()), hn = mu32() != 0, ng = Int(mu32()); var gs = [(indexOffset: Int, count: Int, mat: Int)](); for _ in 0..<ng { gs.append((Int(mu32()), Int(mu32()), Int(Int32(bitPattern: mu32())))) }; geos.append(GeoRec(vertexBase: vb, groups: gs, hasN: hn)) }
    var objs = [ObjRec]()
    for _ in 0..<Int(mu32()) { let g = Int(mu32()), name = mstr(), tm = mu32(); let xf = marr(simd_float4x4.self), ti = marr(UInt32.self), ms = marr(Material.self), fx = marr(UInt32.self)
      objs.append(ObjRec(geo: g, xforms: xf, tints: ti, mats: ms, name: name, tintMode: tm, flagsX: fx)) }
    func grid() -> GroundInfo? { guard mu32() == 1 else { return nil }; let f = meta.withUnsafeBytes { p in (0..<3).map { p.loadUnaligned(fromByteOffset: mo + $0 * 4, as: Float.self) } }; mo += 12; let nx = Int(mu32()), nz = Int(mu32()); return GroundInfo(x0: f[0], z0: f[1], d: f[2], nx: nx, nz: nz, h: marr(Float.self)) }
    let ground = grid(), surface = grid()
    let lamps = marr(LampGPU.self)
    var names = [String](); for _ in 0..<Int(mu32()) { names.append(mstr()) }
    var objNode = [String](); for _ in 0..<Int(mu32()) { objNode.append(mstr()) }
    if names != texNames { log("팩: 질감 표가 다름 -> 새로 지음"); return nil }
    B.pos = try blob(Float.self); B.attrs = try blob(VAttr.self); B.idx = try blob(UInt32.self)
    B.geos = geos; B.objs = objs
    log(String(format: "팩 읽음: 형상 %d, 물체 %d, 꼭짓점 %d, %.1f s", geos.count, objs.count, B.pos.count / 3, Date().timeIntervalSince(t0)))
    return Side(ground: ground, surface: surface, lamps: lamps, texNames: names, objNode: objNode)
  }
}
