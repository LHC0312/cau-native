// 재질 질감 묶음 (CC0 PBR): 색 / 법선 / 거칠기. 세계 공간 삼면 투영으로 붙이고, 평균 알베도는 잰 색 그대로 두고 결만 더함.
// 표: data/materials.json  { "sets": { 이름: { "dir": 경로, "tile": m, "normal": 세기 } } }
import Foundation
import Metal
import MetalKit
import CoreGraphics
import ImageIO

struct TexSetGPU { var mean: SIMD4<Float>; var params: SIMD4<Float>; var albedo: MTLResourceID; var normal: MTLResourceID; var rough: MTLResourceID; var pad: UInt64 = 0 }

final class TextureLib {
  var names: [String] = []
  var textures: [MTLTexture] = []
  var buf: MTLBuffer?
  var gpu: [TexSetGPU] = []
  func index(_ n: String) -> UInt32 { names.firstIndex(of: n).map { UInt32($0 + 1) } ?? 0 }   // 0 = 없음

  init(device: MTLDevice, root: URL, table: URL) {
    guard let d = try? Data(contentsOf: table), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let S = J["sets"] as? [String: [String: Any]] else { log("재질 표 없음"); return }
    let t0 = Date()
    // 12-04 세계 짓기 시간: 묶음마다 따로 (읽기 + mip + 평균) -> 8 스레드로 나눠 읽고 이름 차례대로 붙임 (결과 같음)
    let sets = S.sorted(by: { $0.key < $1.key })
    var res = [(MTLTexture, MTLTexture, MTLTexture, SIMD3<Float>, SIMD3<Float>)?](repeating: nil, count: sets.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: min(8, max(1, sets.count))) { t in
      let loader = MTKTextureLoader(device: device)
      var k = t; while k < sets.count { defer { k += 8 }
        let (name, v) = sets[k]
        guard let dir = v["dir"] as? String else { continue }
        let url = dir.hasPrefix("/") ? URL(fileURLWithPath: dir) : root.appendingPathComponent(dir)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        func find(_ keys: [String]) -> URL? { for k in keys { if let f = files.first(where: { $0.lowercased().contains(k) && ($0.hasSuffix(".jpg") || $0.hasSuffix(".png")) }) { return url.appendingPathComponent(f) } }; return nil }
        guard let cU = find(["_color", "color", "diff"]), let nU = find(["normalgl", "normal_gl", "nor_gl"]), let rU = find(["roughness", "rough"]) else { log("재질 \(name): 파일 없음 \(url.path)"); continue }
        func load(_ u: URL, srgb: Bool) -> MTLTexture? {
          try? loader.newTexture(URL: u, options: [.generateMipmaps: true, .SRGB: srgb, .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
        }
        guard let c = load(cU, srgb: true), let n = load(nU, srgb: false), let r = load(rU, srgb: false) else { log("재질 \(name): 읽기 실패"); continue }
        let mc = TextureLib.meanLinear(cU, srgb: true), mr = TextureLib.meanLinear(rU, srgb: false)
        lock.lock(); res[k] = (c, n, r, mc, mr); lock.unlock()
      }
    }
    for (k, (name, v)) in sets.enumerated() {
      guard let (c, n, r, mc, mr) = res[k] else { continue }
      let tile = Float(v["tile"] as? Double ?? 2), ns = Float(v["normal"] as? Double ?? 1), chroma = Float(v["chroma"] as? Double ?? 1)   // chroma: 질감 결의 색조 변화를 남기는 몫 (1 = 채널마다 그대로, 0 = 밝기 결만)
      names.append(name); textures += [c, n, r]
      gpu.append(TexSetGPU(mean: SIMD4(mc, 1), params: SIMD4(tile, max(mr.x, 0.02), ns, chroma), albedo: c.gpuResourceID, normal: n.gpuResourceID, rough: r.gpuResourceID))
    }
    if !gpu.isEmpty { buf = gpu.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) } }
    log(String(format: "재질 질감 %d 묶음 (%@), %.1f s", names.count, names.joined(separator: ", "), Date().timeIntervalSince(t0)))
  }

  // 64x64 로 줄여 평균 (선형)
  static func meanLinear(_ u: URL, srgb: Bool) -> SIMD3<Float> {
    guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return SIMD3(0.5, 0.5, 0.5) }
    let W = 64, H = 64; var px = [UInt8](repeating: 0, count: W * H * 4)
    let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .medium; ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
    var s = SIMD3<Float>(0, 0, 0)
    for i in 0..<(W * H) { var c = SIMD3(Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2])) / 255
      if srgb { c = SIMD3(c.x <= 0.04045 ? c.x / 12.92 : pow((c.x + 0.055) / 1.055, 2.4), c.y <= 0.04045 ? c.y / 12.92 : pow((c.y + 0.055) / 1.055, 2.4), c.z <= 0.04045 ? c.z / 12.92 : pow((c.z + 0.055) / 1.055, 2.4)) }
      s += c }
    return s / Float(W * H)
  }
}
