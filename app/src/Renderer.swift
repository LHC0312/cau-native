// 렌더러: 대기 LUT, 경로 추적, MetalFX 노이즈 제거 + 확대, 화면 출력
import Foundation
import Metal
import MetalFX
import simd

struct Camera {
  var pos = SIMD3<Float>(0, 60, 0)
  var yaw: Float = 0      // 라디안, 0 = 북 (-z), +면 동쪽
  var pitch: Float = 0
  var fovY: Float = 50 * .pi / 180
  var fwd: SIMD3<Float> { SIMD3(cos(pitch) * sin(yaw), sin(pitch), -cos(pitch) * cos(yaw)) }
  init() {}
  init(p: SIMD3<Float>, q: simd_quatf, fovDeg: Float) {
    pos = p; fovY = fovDeg * .pi / 180
    let f = q.act(SIMD3<Float>(0, 0, -1))
    yaw = atan2(f.x, -f.z); pitch = asin(max(-1, min(1, f.y)))
  }
}

struct SkySettings {
  var year = 2025, month = 7, day = 28; var hour = 13.5
  var visibilityKm: Float = 25       // 11-18 밤: 파노별 그날 가시거리 (해 반대쪽 하늘 R/G, B/G, 잼) 11757 15, 11831 15, 11764 25, 11838 50, 11765 50+ -> 가운데 25 (보통 날). 파노별 값 = data/vr_sun.json vis_km
  var cloudCover: Float = 0.35, cloudTau: Float = 3.0, cloudHeightKm: Float = 7.0, wind: Float = 0
  var cumulusCover: Float = Float(ProcessInfo.processInfo.environment["CAU_CUMULUS"] ?? "0") ?? 0   // 낮은 갠날 적운 덮임 (0 = 없음). 사진: pano11764 약 0.15, 11739 많음, 11765 / 11838 없음. 기본 0 (README 남은 일 2: 한국 여름 하늘은 옅은 층). 짝은 CAU_CUMULUS 로
  var ev100: Float = 14.6
  var groundAlbedo: Float = 0.15
  var aerosol: Float {   // 가시거리 V 의 땅 소멸 3.912 / V (km^-1) 에서 맑은 대기 몫을 뺀 것 / 기본 Mie 소멸 4.44e-3
    let ext = 3.912 / max(visibilityKm, 1) - 0.0135   // 레일리 녹색 몫
    return max(0.3, ext / 4.44e-3)   // 기본 Mie 소멸 4.44e-3 (산란 3.996e-3 + 흡수 0.444e-3, Hillaire 2020)
  }
}

final class Renderer {
  static let mipK: Float = Float(ProcessInfo.processInfo.environment["CAU_MIPBIAS"] ?? "0.5") ?? 0.5   // mip 치우침 = mipK x log2(렌더 / 출력). 0 = 렌더 해상도 기준 (옛), 1 = 출력 기준
  static let sharp: Float = { let st = Float(ProcessInfo.processInfo.environment["CAU_SHARP"] ?? "-1") ?? -1; return st < 0 ? 0 : exp2(-st) }()   // 선명화 (stops, FSR 식; 음수 = 끔). 12-05 밤: 기본 끔 — 0.3 이면 잎 / 질감 앨리어싱을 키워 알갱이 2 배, 깜빡임 +30~45 % (사용자 "자글자글")
  static let perf: UInt32 = UInt32(ProcessInfo.processInfo.environment["CAU_PERF"] ?? "0") ?? 0   // 성능 시험 깃발 (1 = 캐시 모드 둘째 표면 질감 생략, 2 = 캐시 갱신 생략)
  static let linOut = ProcessInfo.processInfo.environment["CAU_LIN"] == "1"
  static let dbg: UInt32 = UInt32(ProcessInfo.processInfo.environment["CAU_DBG"] ?? "0") ?? 0
  let device: MTLDevice, queue: MTLCommandQueue
  let world: World
  var texLib: TextureLib?
  var classMap: MTLTexture?
  var classMats: MTLBuffer?
  var tintMap: MTLTexture?
  var lampBuf: MTLBuffer?
  var lampCount = 0
  var season: Int = 0   // 0 여름, 1 가을 (camUp.w 로 넘김)
  var forceNight: Int = -1   // -1 자동 (해 고도 < 1°), 0 끔, 1 켬
  var lib: MTLLibrary!
  var psoTrace, psoTrans, psoMS, psoSky, psoPresent, psoProbe, psoMeter, psoCacheUpd, psoCacheRes, psoIll: MTLComputePipelineState!
  var illBuf: MTLBuffer!
  var cacheBuf: MTLBuffer!
  var useCache = true
  var meterBuf: MTLBuffer!
  var meterGroups = 0
  var autoExposure = true
  var exposureComp: Float = -0.25   // EV 보정 (+ = 밝게). 11-18 밤: VR 파노 해 위치로 촬영 시각을 잰 뒤 (전에는 14:00 가정이라 그늘 / 해 면이 뒤바뀜) 같은 시점 3 개 가운데 휘도 사진 - 렌더 log2: 보정 +1 에서 -1.16 / -1.20 / -1.18, 0 에서 -0.22 / -0.28 / -0.24 → -0.25 (잼). 옛 값 +1.0 은 시각 틀린 짝 5 개로 정한 것
  var depthPSO: MTLRenderPipelineState!
  var transLUT, msLUT, skyLUT: MTLTexture!
  // 렌더 해상도 텍스처
  var color, depthR, motion, normal, diff, spec, rough, accum, depth: MTLTexture!
  var output: MTLTexture!     // 화면 해상도 HDR
  var denoiser: MTLFXTemporalDenoisedScaler?
  var renderSize = SIMD2<Int>(0, 0), outSize = SIMD2<Int>(0, 0)
  var U = Uniforms()
  var post = PostU()
  var sky = SkySettings()
  var skyDirty = true
  var frame: UInt32 = 0
  var accumN: UInt32 = 0
  var prevVP = matrix_identity_float4x4
  var resetHistory = true
  var maxBounces: Float = 4
  var realtimeBounces: Float = 2   // 실시간: 2 튐 + 노이즈 제거, 정지 누적: maxBounces
  var useDenoiser = true
  var lastSunKey = ""
  var cacheHalf = ProcessInfo.processInfo.environment["CAU_CACHEHALF"] != "0"   // 12-03: 빛 캐시 갱신을 프레임마다 8x8 묶음 반만 (엇갈림). 같은 시점 짝 / 깜빡임 같고 GPU -0.4 ms. CAU_CACHEHALF=0 = 옛 (매 프레임 전부)
  var profSplit = false   // 12-03 시험: 캐시 / 경로 추적 / 노이즈 제거를 따로 commit 해서 GPU 시간을 나눠 잼 (rtcap --prof 1)
  var profT = [Double](repeating: 0, count: 3)
  var sunInfo = (alt: 0.0, az: 0.0)
  var raster: RasterRenderer?   // 12-04 래스터 길 (World.raster 일 때, Raster.swift)

  init(device: MTLDevice, queue: MTLCommandQueue, world: World, shaderDir: URL) throws {
    self.device = device; self.queue = queue; self.world = world
    var src = ""
    for f in ["common.h", "atmosphere.metal", "cache.metal", "pathtrace.metal", "raster.metal", "post.metal"] {
      var s = try String(contentsOf: shaderDir.appendingPathComponent(f), encoding: .utf8)
      if f != "common.h" { s = s.replacingOccurrences(of: "#include \"common.h\"", with: "") }
      s = s.replacingOccurrences(of: "#pragma once", with: "")
      src += s + "\n"
    }
    src += """
    struct VSOut { float4 pos [[position]]; float2 uv; };
    vertex VSOut fsTri(uint vid [[vertex_id]]) { float2 p = float2((vid << 1) & 2, vid & 2); VSOut o; o.pos = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o; }
    struct DOut { float d [[depth(any)]]; };
    fragment DOut depthCopy(VSOut in [[stage_in]], texture2d<float> t [[texture(0)]]) { DOut o; o.d = t.read(uint2(in.pos.xy)).r; return o; }
    """
    let opt = MTLCompileOptions(); opt.mathMode = .fast; opt.languageVersion = .version3_2
    let t0 = Date()
    lib = try device.makeLibrary(source: src, options: opt)
    func pso(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: lib.makeFunction(name: n)!) }
    psoTrace = try pso("pathTrace"); psoTrans = try pso("atmoTransmittance"); psoMS = try pso("atmoMultiScatter"); psoSky = try pso("atmoSkyView"); psoPresent = try pso("present"); psoProbe = try pso("probe"); psoMeter = try pso("meter"); psoCacheUpd = try pso("cacheUpdate"); psoCacheRes = try pso("cacheResolve"); psoIll = try pso("illuminant")
    illBuf = device.makeBuffer(length: 16, options: .storageModeShared)
    cacheBuf = device.makeBuffer(length: World.raster ? 64 * 24 : (1 << 22) * 24, options: .storageModePrivate)   // 래스터는 빛 캐시 안 씀 (100 MB 아낌)
    do { let cb = queue.makeCommandBuffer()!, bl = cb.makeBlitCommandEncoder()!; bl.fill(buffer: cacheBuf, range: 0..<cacheBuf.length, value: 0); bl.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
    let rd = MTLRenderPipelineDescriptor(); rd.vertexFunction = lib.makeFunction(name: "fsTri"); rd.fragmentFunction = lib.makeFunction(name: "depthCopy"); rd.depthAttachmentPixelFormat = .depth32Float
    depthPSO = try device.makeRenderPipelineState(descriptor: rd)
    log(String(format: "셰이더 컴파일 %.1f s", Date().timeIntervalSince(t0)))
    func lut(_ w: Int, _ h: Int) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
    transLUT = lut(256, 64); msLUT = lut(32, 32); skyLUT = lut(192, 108)
    if World.raster { raster = try RasterRenderer(r: self, root: shaderDir.deletingLastPathComponent().deletingLastPathComponent()) }
  }

  func resize(render: SIMD2<Int>, output out: SIMD2<Int>) {
    renderSize = render; outSize = out
    func tex(_ f: MTLPixelFormat, _ s: SIMD2<Int>, _ u: MTLTextureUsage = [.shaderRead, .shaderWrite]) -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: s.x, height: s.y, mipmapped: false); d.usage = u; d.storageMode = .private; return device.makeTexture(descriptor: d)!
    }
    color = tex(.rgba16Float, render); depthR = tex(.r32Float, render); motion = tex(.rg16Float, render); normal = tex(.rgba16Float, render)
    let albF: MTLPixelFormat = ProcessInfo.processInfo.environment["CAU_ALB8"] == "0" ? .rgba16Float : .rgba8Unorm   // 12-03: 노이즈 제거 알베도 안내 버퍼 8 비트 (알베도 0..1, 질감도 8 비트). 짝 / 깜빡임 같고 노이즈 제거 -0.4 ms. CAU_ALB8=0 = 옛 16 비트
    diff = tex(albF, render); spec = tex(albF, render); rough = tex(.r16Float, render); accum = tex(.rgba32Float, render)
    depth = tex(.depth32Float, render, [.shaderRead, .renderTarget])
    output = tex(.rgba16Float, out, [.shaderRead, .shaderWrite, .renderTarget])
    denoiser = nil
    if let rr = raster { rr.resize(render: render, output: out) }
    else if useDenoiser && MTLFXTemporalDenoisedScalerDescriptor.supportsDevice(device) {
      let d = MTLFXTemporalDenoisedScalerDescriptor()
      d.colorTextureFormat = .rgba16Float; d.depthTextureFormat = .depth32Float; d.motionTextureFormat = .rg16Float
      d.diffuseAlbedoTextureFormat = diff.pixelFormat; d.specularAlbedoTextureFormat = spec.pixelFormat; d.normalTextureFormat = .rgba16Float; d.roughnessTextureFormat = .r16Float
      d.outputTextureFormat = .rgba16Float
      d.inputWidth = render.x; d.inputHeight = render.y; d.outputWidth = out.x; d.outputHeight = out.y
      d.requiresSynchronousInitialization = true
      denoiser = d.makeTemporalDenoisedScaler(device: device)
      if denoiser == nil { log("MetalFX 노이즈 제거기 만들기 실패 → 누적만") }
    }
    meterGroups = ((render.x + 15) / 16) * ((render.y + 15) / 16)
    meterBuf = device.makeBuffer(length: meterGroups * 8, options: .storageModeShared)
    resetHistory = true; accumN = 0
  }

  func updateSky(_ cb: MTLCommandBuffer) {
    let s = sunDirection(year: sky.year, month: sky.month, day: sky.day, hourKST: sky.hour)
    sunInfo = (s.alt, s.az)
    U.sunDir = SIMD4(s.dir, 0.2667 * .pi / 180)
    let exposure = 1 / (1.2 * pow(2, sky.ev100))
    let E: Float = 128000   // 대기 밖 해 조도 (lx), 흰색으로 둠
    U.sunIllum = SIMD4(SIMD3(repeating: E * exposure), exposure)
    U.atmo = SIMD4(6360, 6460, max(0, U.camPos.y) / 1000, sky.aerosol)
    U.params.x = sky.groundAlbedo
    U.clouds = SIMD4(sky.cloudCover, sky.cloudTau, sky.cloudHeightKm, sky.wind)
    let on: Bool = forceNight == 1 || (forceNight == -1 && s.alt < 1.0)
    U.night = SIMD4(on ? 1 : 0, Float(lampCount), 0.35, 12)   // 창 불빛 비율 / 휘도 cd/m2 (어림)
    let key = "\(s.dir) \(sky.aerosol) \(sky.groundAlbedo)"
    if key == lastSunKey && !skyDirty { return }
    lastSunKey = key; skyDirty = false
    let enc = cb.makeComputeCommandEncoder()!
    func run(_ p: MTLComputePipelineState, _ out: MTLTexture, _ ins: [MTLTexture]) {
      enc.setComputePipelineState(p); enc.setTexture(out, index: 0); for (i, t) in ins.enumerated() { enc.setTexture(t, index: i + 1) }
      enc.setBytes(&U, length: MemoryLayout<Uniforms>.stride, index: 0)
      enc.dispatchThreads(MTLSize(width: out.width, height: out.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    }
    run(psoTrans, transLUT, []); run(psoMS, msLUT, [transLUT]); run(psoSky, skyLUT, [transLUT, msLUT])
    enc.endEncoding()
    let e2 = cb.makeComputeCommandEncoder()!
    e2.setComputePipelineState(psoIll); e2.setBytes(&U, length: MemoryLayout<Uniforms>.stride, index: 0); e2.setBuffer(illBuf, offset: 0, index: 1)
    e2.setTexture(transLUT, index: 0); e2.setTexture(skyLUT, index: 2)
    e2.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1)); e2.endEncoding()
    resetHistory = true; accumN = 0
  }

  func bindTrace(_ enc: MTLComputeCommandEncoder) {
    enc.setComputePipelineState(psoTrace)
    enc.setBytes(&U, length: MemoryLayout<Uniforms>.stride, index: 0)
    enc.setAccelerationStructure(world.tlas, bufferIndex: 1)
    world.useBLAS(enc)
    enc.setBuffer(world.instBuf, offset: 0, index: 2); enc.setBuffer(world.subBuf, offset: 0, index: 3); enc.setBuffer(world.matBuf, offset: 0, index: 4)
    enc.setBuffer(world.idxBuf, offset: 0, index: 5); enc.setBuffer(world.posBuf, offset: 0, index: 6); enc.setBuffer(world.attrBuf, offset: 0, index: 7)
    if let tl = texLib, let b = tl.buf { enc.setBuffer(b, offset: 0, index: 8); enc.useResources(tl.textures, usage: .read) } else { enc.setBuffer(world.matBuf, offset: 0, index: 8) }
    let texs: [MTLTexture] = [transLUT, msLUT, skyLUT, color, depthR, motion, normal, diff, spec, rough, accum]
    for (i, t) in texs.enumerated() { enc.setTexture(t, index: i) }
    enc.setTexture(classMap ?? transLUT, index: 11)
    enc.setTexture(tintMap ?? transLUT, index: 12)
    enc.setBuffer(classMats ?? world.matBuf, offset: 0, index: 9)
    enc.setBuffer(cacheBuf, offset: 0, index: 10)
    enc.setBuffer(lampBuf ?? world.matBuf, offset: 0, index: 11)
    enc.setBuffer(world.xfBuf, offset: 0, index: 12); enc.setBuffer(world.prevXfBuf ?? world.xfBuf, offset: 0, index: 13)   // 12-06 움직이는 인스턴스 움직임 벡터
  }

  // 한 프레임: accumulate = 정지 / 촬영 누적 (노이즈 제거 없음)
  func encodeFrame(_ cb: MTLCommandBuffer, cam: Camera, accumulate: Bool) {
    if world.encodeDynamic(cb) {   // 12-06: 움직인 인스턴스 (Scene.swift) -> TLAS 다시 지음, 래스터 그림자 지도 / 경로 추적 누적 새로
      if let rr = raster { for c in 0..<4 { rr.cascadeAt[c] = nil } } else { accumN = 0 }
    }
    let aspect = Float(renderSize.x) / Float(renderSize.y)
    let fwd = normalize(cam.fwd), right = normalize(cross(fwd, SIMD3(0, 1, 0))), up = cross(right, fwd)
    U.camPos = SIMD4(cam.pos, tan(cam.fovY / 2)); U.camRight = SIMD4(right, aspect); U.camUp = SIMD4(up, Float(season)); U.camFwd = SIMD4(fwd, sky.cumulusCover)   // w = 낮은 적운 덮임 (셰이더 cumulusLayer)
    updateSky(cb)
    let view = lookTo(eye: cam.pos, fwd: fwd, up: up), proj = perspectiveReversedInfinite(fovY: cam.fovY, aspect: aspect, near: 0.05)
    let vp = proj * view
    U.viewProj = vp; U.prevViewProj = (resetHistory ? vp : prevVP)
    let j = SIMD2(halton(Int(frame % 32) + 1, 2), halton(Int(frame % 32) + 1, 3)) - 0.5
    U.jitter = j
    U.size = SIMD2(UInt32(renderSize.x), UInt32(renderSize.y))
    U.extra.x = pow(min(1, Float(renderSize.y) / Float(max(outSize.y, 1))), Renderer.mipK)   // 12-05 밤: 질감은 출력 해상도 기준 (시간 확대가 화소 사이 무늬를 모음). 렌더 기준이면 0.5 배율에서 질감이 한 단계 흐렸음
    U.frame = frame; U.accumIndex = accumN
    let cacheOn = useCache && !accumulate
    U.flags = (accumulate ? 1 : 0) | ((!accumulate && denoiser != nil) ? 2 : 0) | (cacheOn ? 4 : 0) | (cacheHalf ? (1 << 30) : 0) | (Renderer.dbg << 4) | (Renderer.perf << 8)   // CAU_DBG: 1 유리 / 창 가림판, 2 창 반사만, 3 창 실내만 (측정용)
    U.params.y = accumulate ? maxBounces : min(maxBounces, realtimeBounces)
    U.instanceCount = UInt32(world.instanceCount)
    if let rr = raster {   // 래스터 길: 누적 없음 (멈추면 시간 확대가 수렴)
      U.flags = (Renderer.dbg << 4) | ((Renderer.perf | rr.perfX) << 8); accumN = 0
      rr.encode(cb, view: view, proj: proj, cam: cam)
      prevVP = vp; resetHistory = false; frame &+= 1
      return
    }
    var cbT = cb
    if profSplit { cbT = queue.makeCommandBuffer()! }
    let enc = cbT.makeComputeCommandEncoder()!
    if cacheOn {   // 캐시 정리 → 갱신 → 본 렌더 (같은 인코더, 순서대로)
      var fr = frame
      enc.setComputePipelineState(psoCacheRes); enc.setBuffer(cacheBuf, offset: 0, index: 0); enc.setBytes(&fr, length: 4, index: 1)
      enc.dispatchThreads(MTLSize(width: 1 << 20, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
      enc.memoryBarrier(scope: .buffers)
    }
    bindTrace(enc)
    if cacheOn && (Renderer.perf & 2) == 0 {
      enc.setComputePipelineState(psoCacheUpd)
      enc.dispatchThreads(MTLSize(width: (renderSize.x + 3) / 4, height: (renderSize.y + 3) / 4, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
      enc.memoryBarrier(scope: .buffers)
      enc.setComputePipelineState(psoTrace)
    }
    var enc2 = enc
    if profSplit { enc.endEncoding(); cbT.commit(); cbT.waitUntilCompleted(); profT[0] = cbT.gpuEndTime - cbT.gpuStartTime; cbT = queue.makeCommandBuffer()!; enc2 = cbT.makeComputeCommandEncoder()!; bindTrace(enc2) }
    enc2.dispatchThreads(MTLSize(width: renderSize.x, height: renderSize.y, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    enc2.endEncoding()
    if profSplit { cbT.commit(); cbT.waitUntilCompleted(); profT[1] = cbT.gpuEndTime - cbT.gpuStartTime }
    if accumulate { accumN += 1 }
    if !accumulate, let dn = denoiser {
      // 깊이: r32f → depth32Float (전체 화면 삼각형)
      let rp = MTLRenderPassDescriptor(); rp.depthAttachment.texture = depth; rp.depthAttachment.loadAction = .dontCare; rp.depthAttachment.storeAction = .store
      let re = cb.makeRenderCommandEncoder(descriptor: rp)!
      re.setRenderPipelineState(depthPSO); let ds = MTLDepthStencilDescriptor(); ds.depthCompareFunction = .always; ds.isDepthWriteEnabled = true
      re.setDepthStencilState(device.makeDepthStencilState(descriptor: ds)); re.setFragmentTexture(depthR, index: 0)
      re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); re.endEncoding()
      dn.colorTexture = color; dn.depthTexture = depth; dn.motionTexture = motion; dn.normalTexture = normal
      dn.diffuseAlbedoTexture = diff; dn.specularAlbedoTexture = spec; dn.roughnessTexture = rough; dn.outputTexture = output
      dn.jitterOffsetX = j.x; dn.jitterOffsetY = j.y; dn.motionVectorScaleX = 1; dn.motionVectorScaleY = 1
      dn.shouldResetHistory = resetHistory; dn.isDepthReversed = true
      dn.worldToViewMatrix = view; dn.viewToClipMatrix = proj
      dn.encode(commandBuffer: cb)
    }
    prevVP = vp; resetHistory = false; frame &+= 1
  }

  func encodeMeter(_ cb: MTLCommandBuffer) {
    let e = cb.makeComputeCommandEncoder()!
    e.setComputePipelineState(psoMeter); e.setTexture(color, index: 0); e.setBuffer(meterBuf, offset: 0, index: 0)
    e.dispatchThreadgroups(MTLSize(width: (renderSize.x + 15) / 16, height: (renderSize.y + 15) / 16, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)); e.endEncoding()
  }
  // 측광 결과 → 장면이 18 % 회색이 되는 EV100 (사전 노출을 되돌려 물리 휘도로)
  func meteredEV() -> Float {
    let p = meterBuf.contents().assumingMemoryBound(to: SIMD2<Float>.self); var s = SIMD2<Float>(0, 0)
    for i in 0..<meterGroups { s += p[i] }
    guard s.y > 0, s.x.isFinite else { return sky.ev100 }
    let avgPre = pow(2, s.x / s.y), lum = avgPre / U.sunIllum.w   // cd/m2
    if !(avgPre > 2e-5) || !lum.isFinite { return sky.ev100 }   // 12-03: 검은 / 실패 프레임 (GPU 오류, 아직 안 그림) 을 재면 노출이 끝까지 올라 이후 화면이 하얗게 됨 (M2 흰 화면 보고)
    // 장면 밝기별 키 (Krawczyk, Mantiuk, Myszkowski, Seidel 2005): 어두운 장면은 회색보다 어둡게 둠. 낮 (2000 cd/m2) 대비 비율만 써서 낮 보정은 그대로
    func key(_ L: Float) -> Float { 1.03 - 2 / (2 + log10(L + 1)) }
    return min(17, max(1, log2(max(lum, 1e-4) * 100 / 12.5) - exposureComp + log2(key(2000) / max(key(lum), 0.02))))   // 낮 해 아래 ~15, 밤 가로등 ~5
  }
  // HDR (렌더 또는 출력 해상도) → 표시 텍스처
  func encodePresent(_ cb: MTLCommandBuffer, src: MTLTexture, dst: MTLTexture, blend: MTLTexture? = nil, weight: Float = 0) {
    post.inSize = SIMD2(UInt32(src.width), UInt32(src.height)); post.outSize = SIMD2(UInt32(dst.width), UInt32(dst.height)); post.frame = frame
    let enc = cb.makeComputeCommandEncoder()!
    enc.setComputePipelineState(psoPresent); enc.setTexture(src, index: 0); enc.setTexture(dst, index: 1); enc.setTexture(blend ?? src, index: 2)
    post.p1 = blend != nil && weight > 0 ? weight.bitPattern : 0   // 섞을 몫 (float 비트)
    post.p2 = Renderer.sharp > 0 ? Renderer.sharp.bitPattern : 0   // 12-05 밤: RCAS 선명화 세기 (exp2(-stops))
    post.p0 = Renderer.linOut ? 1 : 0   // 측정용: 선형 HDR 을 sqrt(c / 16) 로 (톤 / WB / 비네팅 없음)
    enc.setBytes(&post, length: MemoryLayout<PostU>.stride, index: 0)
    enc.setBuffer(illBuf, offset: 0, index: 1)
    enc.dispatchThreads(MTLSize(width: dst.width, height: dst.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    enc.endEncoding()
  }
  var displaySource: MTLTexture { raster != nil ? (raster!.scaler != nil ? output : color) : ((denoiser != nil && accumN == 0) ? output : color) }
}

// 12-03: 로그는 터미널 (stderr) + ~/Library/Logs/CAU-native.log (Finder 로 연 앱도 무슨 일이 났는지 남게, 켤 때마다 새로)
let logFile: FileHandle? = {
  let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let u = dir.appendingPathComponent("CAU-native.log"); FileManager.default.createFile(atPath: u.path, contents: nil); return try? FileHandle(forWritingTo: u)
}()
/* 12-04: 지금 프로세스 메모리 발자국 (GB, Activity Monitor "메모리" 와 같은 값, 8 GB Mac 은 이게 넘치면 시스템이 죽임) */
func footGB() -> Double { var info = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
  return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1e9 : -1 }
/* 12-04: 프로세스 최대 메모리 발자국 (GB) */
func peakGB() -> Double { var info = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
  return kr == KERN_SUCCESS ? Double(info.ledger_phys_footprint_peak) / 1e9 : -1 }
func log(_ s: String) { let d = (s + "\n").data(using: .utf8)!; FileHandle.standardError.write(d); logFile?.write(d) }
