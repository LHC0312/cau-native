// 게임 창: 1인칭 걷기 / 날기, 시각 바꾸기, 정지하면 누적 (기준 화질)
import AppKit
import QuartzCore
import Metal
import simd
import MetalFX

final class GameView: NSView {
  var layerM: CAMetalLayer { layer as! CAMetalLayer }
  let r: Renderer
  var cam: Camera
  var keys = Set<UInt16>()
  var captured = false
  var walk = true
  var lastT = CACurrentMediaTime()
  var stillFrames = 0
  var renderScale: Float = 0.333   // 화면 대비 경로 추적 해상도 (레티나 3200x1800 → 1066x600). 12-04 사용자 고름: 0.4 -> 0.333 (출력 2144x1206 으로 2 배 확대, GPU -27 %, GTA6 처럼 낮은 내부 해상도 + 확대)
  var displayScale: Float = 0.67   // 노이즈 제거 출력 = 화면 x 이 값, 그 뒤 MetalFX 공간 확대 (1 이면 끔)
  var ldr: MTLTexture?
  var spatial: MTLFXSpatialScaler?
  var hud: NSTextField!
  var fpsAcc = 0.0, fpsN = 0, fpsShow = 0.0
  var probeIn: MTLBuffer!, probeDir: MTLBuffer!, probeOut: MTLBuffer!
  var lastProbe: [Float] = [-1, -1, -1, -1, -1]
  var probeEyePending = SIMD3<Float>(0, 0, 0), lastProbeEye = SIMD3<Float>(0, 0, 0)   // 12-06: 질의를 쏜 눈 자리
  var probeOK = false   // 12-03: 발밑 질의가 한 번이라도 성공했나 (그 전엔 중력 없음)
  var inflight = DispatchSemaphore(value: 2)
  var lastMove = CACurrentMediaTime()
  var autoShot = 0, autoPath = "", ticks = 0, autoMove = false, rendered = 0, gpuTimes = [Double](), t0Test = CACurrentMediaTime()
  var frameTimes = [Double]()
  var autoStop = 0
  var recentGpu = [Double]()   // 최근 60 프레임 GPU 시간
  var gpuErrors = 0, lastAdaptT = CACurrentMediaTime(), lastAdaptN = 0
  var autoScale = true, maxScale: Float = 0.5   // 1~4 키로 배율을 정하면 자동 끔
  // 12-04 프레임 보간 (사용자 고름 "둘 다 넣기"): 움직이는 동안 진짜 프레임은 틱 둘에 하나 (30 fps), 그 틱에 앞 진짜와 이번 진짜 사이를 MetalFX 로 보간해 먼저 보이고
  //  다음 틱에 진짜를 보임 (화면 60 fps, 진짜 한 장 늦음). 두 표시는 1/60 초 간격 (present afterMinimumDuration). I 키 / CAU_INTERP=0 = 끔
  var interpOn = ProcessInfo.processInfo.environment["CAU_INTERP"] != "0"
  var fi: MTLFXFrameInterpolator?, fiCur: MTLTexture?, fiPrev: MTLTexture?, fiMid: MTLTexture?
  var fiValid = false      // fiCur 에 앞 진짜 프레임이 있음
  var fiShowReal = false   // 다음 틱 = 진짜 프레임 보이기 (경로 추적 안 함)
  // 12-04 메뉴 / 설정 (Menu.swift)
  var pauseMenu: MenuOverlay?
  var lookSens: Float = 0.0022
  var qualityIndex = 0          // 0 자동, 1~4 고정 (GameSettings.qualityScales)
  var autoStartScale: Float = 0.333
  var redrawOnce = false        // 메뉴가 열린 동안 설정을 바꾸면 한 장만 다시 그림
  var menuTest = -1

  init(frame: NSRect, renderer: Renderer, cam: Camera) {
    r = renderer; self.cam = cam
    super.init(frame: frame)
    wantsLayer = true
    let l = CAMetalLayer(); l.device = r.device; l.pixelFormat = .bgra8Unorm; l.framebufferOnly = false; l.maximumDrawableCount = 3
    l.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    layer = l
    hud = NSTextField(labelWithString: ""); hud.textColor = .white; hud.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    hud.frame = NSRect(x: 8, y: 8, width: 900, height: 34); hud.autoresizingMask = [.maxXMargin, .maxYMargin]; addSubview(hud)
    probeIn = r.device.makeBuffer(length: 16 * 8, options: .storageModeShared); probeDir = r.device.makeBuffer(length: 16 * 8, options: .storageModeShared); probeOut = r.device.makeBuffer(length: 4 * 8, options: .storageModeShared)
    let dl = displayLink(target: self, selector: #selector(tick)); dl.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60); dl.add(to: .main, forMode: .common)   // 12-03: 60 fps 상한 (ProMotion 120 Hz 에서 두 배로 그려 무거웠음)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var acceptsFirstResponder: Bool { true }
  override func makeBackingLayer() -> CALayer { CAMetalLayer() }

  func sizes() -> (SIMD2<Int>, SIMD2<Int>, SIMD2<Int>) {
    let s = convertToBacking(bounds).size
    let scr = SIMD2(max(64, Int(s.width)), max(64, Int(s.height)))
    let out = displayScale < 0.999 ? SIMD2(Int(Float(scr.x) * displayScale), Int(Float(scr.y) * displayScale)) : scr
    let rs = SIMD2(max(32, Int(Float(scr.x) * renderScale)), max(32, Int(Float(scr.y) * renderScale)))
    return (rs, out, scr)
  }
  func makeInterp(_ rs: SIMD2<Int>, _ out: SIMD2<Int>) {
    fi = nil; fiValid = false; fiShowReal = false
    guard interpOn, r.denoiser != nil || r.raster != nil, MTLFXFrameInterpolatorDescriptor.supportsDevice(r.device) else { return }
    let fd = MTLFXFrameInterpolatorDescriptor()
    fd.colorTextureFormat = .rgba16Float; fd.outputTextureFormat = .rgba16Float; fd.depthTextureFormat = .depth32Float; fd.motionTextureFormat = .rg16Float
    fd.inputWidth = rs.x; fd.inputHeight = rs.y; fd.outputWidth = out.x; fd.outputHeight = out.y
    guard let f = fd.makeFrameInterpolator(device: r.device) else { log("프레임 보간기 만들기 실패 -> 보간 없이"); return }
    func t(_ u: MTLTextureUsage) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: out.x, height: out.y, mipmapped: false); d.usage = u.union([.shaderRead]); d.storageMode = .private; return r.device.makeTexture(descriptor: d)! }
    fiCur = t(f.colorTextureUsage); fiPrev = t(f.colorTextureUsage); fiMid = t(f.outputTextureUsage.union([.shaderWrite])); fi = f
  }
  // HDR -> 화면 (출력 < 화면이면 MetalFX 공간 확대)
  func toScreen(_ cb: MTLCommandBuffer, _ src: MTLTexture, _ drawable: CAMetalDrawable) {
    if let sp = spatial, let l = ldr {
      r.encodePresent(cb, src: src, dst: l)
      sp.colorTexture = l; sp.outputTexture = drawable.texture; sp.inputContentWidth = l.width; sp.inputContentHeight = l.height
      sp.encode(commandBuffer: cb)
    } else { r.encodePresent(cb, src: src, dst: drawable.texture) }
  }
  func makeSpatial(_ out: SIMD2<Int>, _ scr: SIMD2<Int>) {
    spatial = nil; ldr = nil
    guard out != scr else { return }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: out.x, height: out.y, mipmapped: false); d.usage = [.shaderRead, .shaderWrite, .renderTarget]; d.storageMode = .private
    ldr = r.device.makeTexture(descriptor: d)
    let sd = MTLFXSpatialScalerDescriptor(); sd.colorTextureFormat = .bgra8Unorm; sd.outputTextureFormat = .bgra8Unorm
    sd.inputWidth = out.x; sd.inputHeight = out.y; sd.outputWidth = scr.x; sd.outputHeight = scr.y; sd.colorProcessingMode = .perceptual
    spatial = sd.makeSpatialScaler(device: r.device)
  }

  func setQuality(_ i: Int) {
    qualityIndex = i; GameSettings.set("quality", i)
    if i == 0 { autoScale = true; renderScale = autoStartScale } else { autoScale = false; renderScale = GameSettings.qualityScales[i] }
    redrawOnce = true
  }
  // 저장된 설정 (메뉴에서 바꾼 것). skipTime = 명령줄 --time 이 있으면 시각은 그대로
  func applySaved(skipTime: Bool) {
    autoStartScale = renderScale
    let q: Int = GameSettings.get("quality", 0); if q > 0 && q < GameSettings.qualityScales.count { qualityIndex = q; autoScale = false; renderScale = GameSettings.qualityScales[q] }
    interpOn = GameSettings.get("interp", interpOn)
    displayScale = Float(GameSettings.get("display", Double(displayScale)))
    cam.fovY = Float(GameSettings.get("fov", Double(cam.fovY * 180 / .pi))) * .pi / 180
    lookSens = Float(GameSettings.get("sens", 1.0)) * 0.0022
    if !skipTime { r.sky.hour = GameSettings.get("hour", r.sky.hour) }
    r.season = GameSettings.get("season", r.season); r.forceNight = GameSettings.get("night", r.forceNight)
    r.sky.cloudCover = Float(GameSettings.get("clouds", Double(r.sky.cloudCover))); r.sky.visibilityKm = Float(GameSettings.get("vis", Double(r.sky.visibilityKm)))
    r.exposureComp = Float(GameSettings.get("evcomp", Double(r.exposureComp)))
    hud.isHidden = !GameSettings.get("hud", true)
  }
  func openMenu() {
    guard pauseMenu == nil else { return }
    release(); keys.removeAll()
    let m = MenuOverlay(game: self); m.frame = bounds; addSubview(m); pauseMenu = m
  }
  func closeMenu(capture: Bool) {
    pauseMenu?.removeFromSuperview(); pauseMenu = nil; lastT = CACurrentMediaTime(); lastMove = lastT
    if capture { captured = true; NSCursor.hide(); CGAssociateMouseAndMouseCursorPosition(0) }
    window?.makeFirstResponder(self)
  }

  @objc func tick() {
    if menuTest >= 0 && ticks >= 90 && pauseMenu == nil {   // 시험: 메뉴 페이지를 열고 창 전체 (게임 화면 + 메뉴) 를 PNG 로 저장하고 끝냄 (--menutest 0/1/2)
      openMenu(); pauseMenu?.page = menuTest; pauseMenu?.build(); ticks += 1
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
        let cv = window!.contentView!; let rep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds)!; cv.cacheDisplay(in: cv.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: autoPath))   // AppKit 층만 (Metal 화면은 안 담길 수 있음)
        log("메뉴 시험 저장 \(autoPath)"); exit(0)
      }
    }
    if pauseMenu != nil && !redrawOnce { lastT = CACurrentMediaTime(); return }   // 메뉴: 그리지 않음 (마지막 화면 그대로, GPU 쉼)
    let (rs, out, scr) = sizes()
    if out != r.outSize || rs != r.renderSize || layerM.drawableSize.width != CGFloat(scr.x) { layerM.drawableSize = CGSize(width: scr.x, height: scr.y); r.resize(render: rs, output: out); makeSpatial(out, scr); makeInterp(rs, out) }
    let now = CACurrentMediaTime(); let dt = Float(min(0.1, now - lastT)); lastT = now
    if autoMove && autoStop > 0 && ticks >= autoStop { autoMove = false; log("자동 회전 멈춤 (틱 \(ticks))") }   // 시험: 멈춘 뒤 화면
    if autoMove { cam.yaw += 0.25 * dt }
    r.sky.wind += dt * 0.0023   // 구름이 바람 따라 흐름 (2.3 m/s, findings KMA 값과 같은 크기, 높은 구름 바람은 더 셈 — 어림)
    let moved = (pauseMenu == nil ? stepSim(dt) : false) || autoMove || redrawOnce
    if redrawOnce { redrawOnce = false; fiValid = false }
    if moved { stillFrames = 0; r.accumN = 0; lastMove = now } else { stillFrames += 1 }
    // 0.3 s 넘게 멈추면 누적 (경로 추적 기준 화질로 수렴)
    // 12-03: 멈추자마자 누적 날것 (1~수십 장) 을 보여 자글거렸음 (사용자 "조금이라도 멈추면 자글거려") -> 0.6 초는 노이즈 제거를 이어 깨끗한 화면을 만들고,
    //  그 뒤 누적하는 동안 그 화면을 그대로 보여 주다 누적 128 -> 512 장에서 천천히 섞어 기준 화질로 (노이즈 제거기가 없으면 옛 방식)
    let accumulate = r.raster == nil && (now - lastMove) > 0.6 && stillFrames > 20   // 래스터: 누적 없음
    if r.raster != nil && stillFrames > 90 && !autoMove && menuTest < 0 { return }   // 래스터: 1.5 초 멈추면 시간 확대가 다 모였으니 그리지 않음 (GPU 쉼)
    // 12-03 자동 해상도: 움직이는 동안 1.5 초마다 실제 그린 fps 를 재서 55 넘으면 렌더 배율 올림 (자글거림 줄임), 30 밑이면 내림. 상한 = maxScale (M3 이상 0.5, M1/M2 0.35)
    if accumulate || rendered < 150 || now - lastAdaptT > 3 { lastAdaptT = now; lastAdaptN = rendered }   // 시작 예열 (빛 캐시 / 노이즈 제거 첫 프레임) 은 뺌
    else if now - lastAdaptT > 1.5 {
      let fps = Double(rendered - lastAdaptN) / (now - lastAdaptT); lastAdaptT = now; lastAdaptN = rendered
      let g = recentGpu.sorted(); let gm = g.isEmpty ? 1.0 : g[g.count / 2]
      let k = fi != nil ? 0.5 : 1.0   // 보간 중엔 진짜 프레임 목표 30 fps (GPU 예산 33 ms 의 70 % = 23 ms)
      if autoScale && fps < 40 * k && renderScale > 0.16 { renderScale = max(0.15, renderScale * 0.85); log(String(format: "느림 %.0f fps -> 렌더 배율 %.2f", fps, renderScale)) }
      else if autoScale && fps > 56 * k && gm < 0.0115 / k && renderScale < maxScale - 0.005 { renderScale = min(maxScale, renderScale * 1.08); log(String(format: "여유 %.0f fps, GPU %.1f ms -> 렌더 배율 %.2f", fps, gm * 1000, renderScale)) }   // 12-03 '무거움': GPU 를 꽉 채우지 않게 60 fps 에서 GPU 70 % (11.5 ms) 밑일 때만 올림
    }
    if !accumulate && r.accumN > 0 { r.accumN = 0 }
    // 12-03 '무거움': 멈춰서 누적이 1024 장 (기준 화질) 에 닿거나 창이 안 보이면 더 그리지 않음 (GPU 쉼)
    if accumulate && r.accumN >= 1024 { return }
    if let w = window, !w.occlusionState.contains(.visible) { return }
    let useFI = fi != nil && !accumulate && r.accumN == 0
    if !useFI { fiValid = false; fiShowReal = false }
    if useFI && fiShowReal {   // 보간 둘째 틱: 경로 추적 없이 진짜 프레임 (fiCur) 만 보임
      guard let drawable = layerM.nextDrawable(), let cb = r.queue.makeCommandBuffer() else { return }
      toScreen(cb, fiCur!, drawable); cb.present(drawable, afterMinimumDuration: 1.0 / 60); cb.commit(); fiShowReal = false; ticks += 1; return
    }
    guard inflight.wait(timeout: .now()) == .success else { return }
    guard let drawable = layerM.nextDrawable(), let cb = r.queue.makeCommandBuffer() else { inflight.signal(); return }
    // 발밑 / 앞 질의 (결과는 다음 프레임에 씀)
    encodeProbe(cb)
    r.encodeFrame(cb, cam: cam, accumulate: accumulate)
    if r.autoExposure { r.encodeMeter(cb) }
    if useFI, let f = fi, let cur = fiCur, let prev = fiPrev, let mid = fiMid {
      let bl = cb.makeBlitCommandEncoder()!; bl.copy(from: cur, to: prev); bl.copy(from: r.output, to: cur); bl.endEncoding()
      if fiValid {   // 앞 진짜 (prev) 와 이번 진짜 (cur) 사이를 보간해 먼저 보이고, 다음 틱에 진짜
        f.colorTexture = cur; f.prevColorTexture = prev; f.depthTexture = r.depth; f.motionTexture = r.motion; f.outputTexture = mid
        f.motionVectorScaleX = 1; f.motionVectorScaleY = 1; f.deltaTime = 2.0 / 60; f.nearPlane = 0.05; f.farPlane = 2e5
        f.fieldOfView = cam.fovY * 180 / .pi; f.aspectRatio = Float(rs.x) / Float(rs.y); f.jitterOffsetX = r.U.jitter.x; f.jitterOffsetY = r.U.jitter.y
        f.shouldResetHistory = false; f.isDepthReversed = true
        f.encode(commandBuffer: cb)
        toScreen(cb, mid, drawable); fiShowReal = true
      } else { toScreen(cb, cur, drawable) }
      fiValid = true
    } else if let sp = spatial, let l = ldr {
      present(cb, l)
      sp.colorTexture = l; sp.outputTexture = drawable.texture; sp.inputContentWidth = l.width; sp.inputContentHeight = l.height
      sp.encode(commandBuffer: cb)
    } else { present(cb, drawable.texture) }
    ticks += 1
    if autoShot > 0 && ticks == autoShot {   // 자체 시험: 이 프레임의 화면을 PNG 로 저장하고 끝냄
      let tex = drawable.texture, path = autoPath
      cb.addCompletedHandler { _ in DispatchQueue.main.async { savePNG(tex, path); let ft = self.frameTimes.sorted(); let gt = self.gpuTimes.sorted(); let el = CACurrentMediaTime() - self.t0Test; _ = ft
          log(String(format: "창 시험: 틱 %d, 그린 프레임 %d (%.1f fps 평균), GPU 가운데 %.1f ms (p90 %.1f), 화면 %dx%d, 노이즈 제거 출력 %dx%d, 렌더 %dx%d, 움직임 %@ → %@", self.ticks, self.rendered, Double(self.rendered - 60) / el, gt.isEmpty ? 0 : gt[gt.count / 2] * 1000, gt.isEmpty ? 0 : gt[gt.count * 9 / 10] * 1000, tex.width, tex.height, out.x, out.y, rs.x, rs.y, self.autoMove ? "켬" : "끔", path)); exit(0) } }
    }
    if ticks > 5 { frameTimes.append(Double(dt)) }
    if useFI { cb.present(drawable, afterMinimumDuration: 1.0 / 60) } else { cb.present(drawable) }
    let t0 = now
    let pe = probeEyePending
    cb.addCompletedHandler { [weak self] c in
      guard let self else { return }
      let gpu = c.gpuEndTime - c.gpuStartTime
      if c.status == .error {   // 12-03: GPU 오류 (메모리 / 너무 긴 프레임으로 macOS 가 끊음) -> 알리고 해상도 낮춤 (M2 흰 화면 보고)
        let msg = c.error.map { "\($0)" } ?? "?"
        DispatchQueue.main.async { self.gpuErrors += 1; if self.gpuErrors <= 3 || self.gpuErrors % 60 == 0 { log("GPU 오류 \(self.gpuErrors): \(msg)") }
          if self.gpuErrors % 3 == 0 && self.renderScale > 0.16 { self.renderScale = max(0.15, self.renderScale * 0.7); self.r.realtimeBounces = 1; log(String(format: "렌더 배율 낮춤 -> %.2f", self.renderScale)) } }
        self.inflight.signal(); return
      }
      let p = self.probeOut.contents().assumingMemoryBound(to: Float.self); let v = (0..<5).map { p[$0] }
      let ev = self.r.meteredEV()
      DispatchQueue.main.async { if self.r.accumN == 0 { self.recentGpu.append(gpu); if self.recentGpu.count > 60 { self.recentGpu.removeFirst() } } }
      DispatchQueue.main.async { self.rendered += 1; if self.rendered == 60 { self.t0Test = CACurrentMediaTime() }; if self.ticks > 30 && self.gpuTimes.count < 4000 { self.gpuTimes.append(gpu) }; self.lastProbe = v; self.lastProbeEye = pe; self.probeOK = true; if self.r.autoExposure && self.r.accumN == 0 { let d = ev - self.r.sky.ev100; if abs(d) > 0.02 { self.r.sky.ev100 += d * 0.08 } }; self.fpsAcc += gpu; self.fpsN += 1; if self.fpsN >= 20 { self.fpsShow = self.fpsAcc / Double(self.fpsN); self.fpsAcc = 0; self.fpsN = 0 } }
      self.inflight.signal(); _ = t0
    }
    cb.commit()
    let mode = (walk ? "걷기" : "날기") + String(format: " 출력 x%.2f", displayScale) + (fi != nil ? " 보간" : "")
    hud.stringValue = String(format: "GPU %.1f ms  렌더 %dx%d → %dx%d  %@  누적 %d  |  %04d-%02d-%02d %.2f시 해 고도 %.1f° 방위 %.0f°  EV %.1f  가시 %.0f km  |  위치 %.1f %.1f %.1f",
                         fpsShow * 1000, rs.x, rs.y, out.x, out.y, mode, r.accumN, r.sky.year, r.sky.month, r.sky.day, r.sky.hour, r.sunInfo.alt, r.sunInfo.az, r.sky.ev100, r.sky.visibilityKm, cam.pos.x, cam.pos.y, cam.pos.z)
  }

  func present(_ cb: MTLCommandBuffer, _ dst: MTLTexture) {
    if r.denoiser != nil && r.accumN > 0 {   // 누적 중: 마지막 노이즈 제거 화면 (r.output, 멈춰 있으니 그대로) 위에 누적을 섞음
      let t = min(1, max(0, (Float(r.accumN) - 128) / 384)); let w = t * t * (3 - 2 * t)
      r.encodePresent(cb, src: r.output, dst: dst, blend: r.color, weight: w)
    } else { r.encodePresent(cb, src: r.displaySource, dst: dst) }
  }

  func encodeProbe(_ cb: MTLCommandBuffer) {
    let o = probeIn.contents().assumingMemoryBound(to: SIMD4<Float>.self), d = probeDir.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    let f = SIMD3<Float>(sin(cam.yaw), 0, -cos(cam.yaw)), rgt = SIMD3<Float>(cos(cam.yaw), 0, sin(cam.yaw))
    let eye = cam.pos; probeEyePending = eye   // 12-06: 질의를 쏜 눈 자리 (결과 = 이 자리 기준 거리 -> 땅 높이로 바꿈)
    o[0] = SIMD4(eye, 50); d[0] = SIMD4(0, -1, 0, 0)                  // 발밑
    o[1] = SIMD4(eye - SIMD3(0, 1.1, 0), 3); d[1] = SIMD4(f, 0)        // 앞 (무릎 위)
    o[2] = SIMD4(eye - SIMD3(0, 1.1, 0), 3); d[2] = SIMD4(-f, 0)
    o[3] = SIMD4(eye - SIMD3(0, 1.1, 0), 3); d[3] = SIMD4(rgt, 0)
    o[4] = SIMD4(eye - SIMD3(0, 1.1, 0), 3); d[4] = SIMD4(-rgt, 0)
    var n: UInt32 = 5
    let e = cb.makeComputeCommandEncoder()!
    e.setComputePipelineState(r.psoProbe); e.setBuffer(probeIn, offset: 0, index: 0); e.setBuffer(probeDir, offset: 0, index: 1); e.setBuffer(probeOut, offset: 0, index: 2)
    e.setAccelerationStructure(r.world.tlas, bufferIndex: 3); r.world.useBLAS(e); e.setBytes(&n, length: 4, index: 4)
    e.dispatchThreads(MTLSize(width: 5, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1)); e.endEncoding()
  }

  // 12-06: 이동 / 중력 / 벽은 Simulation (Sim.swift) 의 고정 60 Hz 틱으로. 여기선 입력을 넘기고 보간한 자리를 카메라에
  //  조작: WASD 이동, 마우스 시점 (클릭으로 잡기, Esc 풀기), Shift 달리기, F 걷기/날기, Space 점프/위, C 아래,
  //  [ ] 시각 -/+ 0.25 h, - = 노출, , . 가시거리, 1 2 3 렌더 배율 0.33 / 0.5 / 0.75, B 튐 수, P 촬영
  lazy var sim: Simulation = { let s = Simulation(); s.player.pos = cam.pos; s.prevPos = cam.pos
    s.systems.append(PhysicsStepSystem()); Physics.start(r.world)   /* 12-06 물리 (Jolt, app/physics): 뒤 스레드에서 짓고 되면 걷기가 Jolt 캐릭터로 */
    return s }()
  lazy var physTest: PhysTest? = PhysTest.fromEnv()   /* 12-06 CAU_PHYSTEST=1: 떨어뜨리기 + 계단 / 경사 / 벽 걷기 자동 시험 (app/physics/PhysTest.swift) */
  func stepSim(_ dt: Float) -> Bool {
    sim.player.walk = walk
    if sim.player.walk != walkPrev { sim.player.velY = 0; walkPrev = walk }
    var k = keys
    if walkTest {   // 12-06 시험 CAU_WALKTEST=1: 틱 60~300 동안 W 를 누른 채 걷고 자리 / 땅 높이를 적고 끝냄
      if sim.ticks >= 60 && sim.ticks < 300 { k.insert(13) }
      if sim.ticks % 60 == 0 && sim.ticks != wtLast { wtLast = sim.ticks; let g = Campus.ground.map { Campus.height($0, cam.pos.x, cam.pos.z) } ?? -1; log(String(format: "걷기 시험 틱 %d: 자리 (%.2f, %.2f, %.2f) 땅 %.2f 눈높이 %.2f 질의 %@", sim.ticks, cam.pos.x, cam.pos.y, cam.pos.z, g, cam.pos.y - g, probeOK ? "됨" : "아직")) }
      if sim.ticks >= 420 { let ft = frameTimes.suffix(300).sorted(); log(String(format: "걷기 시험 끝: 물리 %@, 프레임 가운데 %.1f ms (p90 %.1f), 메모리 %.2f GB (최대 %.2f)", Physics.shared != nil && Physics.enabled ? "Jolt" : "끔 (GPU 질의)", ft.isEmpty ? 0 : ft[ft.count / 2] * 1000, ft.isEmpty ? 0 : ft[ft.count * 9 / 10] * 1000, footGB(), peakGB())); exit(0) }
    }
    if let t = physTest { t.tick(self, &k) }
    var c = SimContext(world: r.world, input: SimInput(keys: k, yaw: cam.yaw), probe: lastProbe, groundY: lastProbe[0] > 0 ? lastProbeEye.y - lastProbe[0] : nil, probeOK: probeOK)
    let (p, mv) = sim.advance(dt, &c)
    cam.pos = p
    return mv
  }
  var walkPrev = true
  var lastSpace = 0.0   // 12-06 Space 두 번 = 걷기 / 날기 (사용자 "나는 거 스페이스 두 번으로 가능하게 해")
  let walkTest = ProcessInfo.processInfo.environment["CAU_WALKTEST"] == "1"; var wtLast = -1
  var r_ac = 0
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 53 { if pauseMenu != nil { closeMenu(capture: true) } else { openMenu() }; return }   // Esc = 멈춤 메뉴 / 닫기
    if pauseMenu != nil { return }
    keys.insert(e.keyCode)
    if e.keyCode == 49 && !e.isARepeat {   // Space 두 번 (0.3 s 안) = F 와 같음. 한 번은 그대로 뛰기 / 날기 위 (바로 반응, 첫 번에 살짝 뜸 = 흔한 게임과 같음)
      let t = CACurrentMediaTime()
      if t - lastSpace < 0.3 { walk.toggle(); sim.player.velY = 0; lastSpace = 0; log(walk ? "Space 두 번: 걷기" : "Space 두 번: 날기") } else { lastSpace = t }
    }
    switch e.charactersIgnoringModifiers ?? "" {
    case "f": walk.toggle(); sim.player.velY = 0
    case "g": if let P = Physics.shared { let d = SIMD3<Float>(sin(cam.yaw) * cos(cam.pitch), sin(cam.pitch), -cos(cam.yaw) * cos(cam.pitch)); if let n = P.shove(eye: cam.pos, dir: d) { log("밀기: \(n)") } }   /* 12-06 보는 물체 밀기 (Jolt 동적 몸체) */
    case "[": r.sky.hour -= 0.25; r.accumN = 0
    case "]": r.sky.hour += 0.25; r.accumN = 0
    case "-": r.exposureComp -= 0.25; r.accumN = 0
    case "=": r.exposureComp += 0.25; r.accumN = 0
    case "e": r.autoExposure.toggle()
    case "n": r.forceNight = r.forceNight == 1 ? 0 : (r.forceNight == 0 ? -1 : 1); r.accumN = 0; r.skyDirty = true
    case "l": r.season = 1 - r.season; r.accumN = 0
    case "k": r.sky.cloudCover = r.sky.cloudCover >= 0.95 ? 0 : min(1, r.sky.cloudCover + 0.15); r.accumN = 0
    case ",": r.sky.visibilityKm = max(2, r.sky.visibilityKm / 1.25); r.accumN = 0
    case ".": r.sky.visibilityKm = min(200, r.sky.visibilityKm * 1.25); r.accumN = 0
    case "1": renderScale = 0.333; autoScale = false; case "2": renderScale = 0.5; autoScale = false; case "3": renderScale = 0.75; autoScale = false; case "4": renderScale = 1.0; autoScale = false
    case "i": interpOn.toggle(); makeInterp(r.renderSize, r.outSize); log("프레임 보간 " + (fi != nil ? "켬" : "끔"))
    case "9": displayScale = displayScale < 0.999 ? 1.0 : 0.67
    case "b": r.maxBounces = r.maxBounces >= 6 ? 1 : r.maxBounces + 1; r.accumN = 0
    case "p": print(String(format: "pose %.3f,%.3f,%.3f,%.4f,%.4f,%.2f", cam.pos.x, cam.pos.y, cam.pos.z, cam.yaw, cam.pitch, cam.fovY * 180 / .pi))
    default: break
    }
  }
  override func keyUp(with e: NSEvent) { keys.remove(e.keyCode) }
  override func flagsChanged(with e: NSEvent) { if e.modifierFlags.contains(.shift) { keys.insert(56) } else { keys.remove(56) } }
  override func mouseDown(with e: NSEvent) { if pauseMenu == nil && !captured { captured = true; NSCursor.hide(); CGAssociateMouseAndMouseCursorPosition(0) } }
  // 12-06: 업데이트 알림 (오른쪽 위 작은 글, 게임을 멈추지 않음)
  var updLabel: NSTextField?
  func updateBanner(_ st: Updater.State) {
    if updLabel == nil {
      let l = NSTextField(labelWithString: ""); l.textColor = .white; l.font = .systemFont(ofSize: 12, weight: .medium); l.alignment = .right
      l.wantsLayer = true; l.layer?.backgroundColor = NSColor(white: 0, alpha: 0.45).cgColor; l.layer?.cornerRadius = 6
      l.autoresizingMask = [.minXMargin, .minYMargin]; addSubview(l); updLabel = l
    }
    guard let l = updLabel else { return }
    var t = ""
    switch st { case .downloading, .verifying: t = "  새 판 " + Updater.shared.statusText + "  "; case .ready(let v): t = "  새 판 \(v) 준비됨 — Esc 메뉴에서 '업데이트 적용' (또는 끝낼 때 바뀜)  "; case .failed(let m): t = "  업데이트: \(m)  "; default: t = "" }
    l.stringValue = t; l.isHidden = t.isEmpty; l.sizeToFit()
    l.frame = NSRect(x: bounds.width - l.frame.width - 10, y: bounds.height - l.frame.height - 10, width: l.frame.width, height: l.frame.height)
    if case .failed = st { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in if case .failed = Updater.shared.state { self?.updLabel?.isHidden = true } } }
    pauseMenu?.refreshUpdate()
  }
  func release() { if captured { captured = false; NSCursor.unhide(); CGAssociateMouseAndMouseCursorPosition(1) } }
  override func mouseMoved(with e: NSEvent) { look(e) }
  override func mouseDragged(with e: NSEvent) { look(e) }
  func look(_ e: NSEvent) {
    guard captured else { return }
    cam.yaw += Float(e.deltaX) * lookSens; cam.pitch = max(-1.5, min(1.5, cam.pitch - Float(e.deltaY) * lookSens))
    r.accumN = 0; stillFrames = 0; lastMove = CACurrentMediaTime()
  }
  override func scrollWheel(with e: NSEvent) { cam.fovY = max(10 * .pi / 180, min(100 * .pi / 180, cam.fovY - Float(e.scrollingDeltaY) * 0.002)); r.accumN = 0; lastMove = CACurrentMediaTime() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  var window: NSWindow!
  let make: () -> GameView
  init(make: @escaping () -> GameView) { self.make = make }
  func applicationDidFinishLaunching(_ n: Notification) {
    let v = make()
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    window.title = World.raster ? "CAU — 래스터" : "CAU — 실시간 경로 추적"; window.contentView = v; window.acceptsMouseMovedEvents = true; window.center(); window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(v)
    NSApp.activate(ignoringOtherApps: true)
    Updater.shared.onChange = { [weak v] st in v?.updateBanner(st) }
    Updater.shared.checkAtLaunch()   // 12-06: 자동 업데이트 (Update.swift)
  }
  func applicationWillTerminate(_ n: Notification) { Updater.shared.install(relaunch: false) }   // 풀어 둔 새 판이 있으면 끝날 때 바꿈
  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
