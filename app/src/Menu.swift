// 12-04 게임 메뉴 (사용자 "게임처럼 esc 같은 거 버튼 조작되고 설정도"): Esc = 멈춤 메뉴 (계속하기 / 설정 / 조작법 / 끝내기).
//  설정은 UserDefaults (cau.*) 에 남아 다음 실행에도 씀. 메뉴가 열린 동안은 그리지 않음 (GPU 쉼, 마지막 화면 그대로)
import AppKit

struct GameSettings {
  static let d = UserDefaults.standard
  // 화질: 0 자동, 1 낮음 (렌더 0.25), 2 보통 (0.333), 3 높음 (0.5), 4 매우 높음 (0.67)
  static var qualityScales: [Float] { World.raster ? [0, 0.4, 0.5, 0.67, 0.85] : [0, 0.25, 0.333, 0.5, 0.67] }   // 래스터는 화소 비용이 작아 높게
  static let qualityNames = ["자동", "낮음", "보통", "높음", "매우 높음"]
  static func get<T>(_ k: String, _ def: T) -> T { (d.object(forKey: "cau." + k) as? T) ?? def }
  static func set(_ k: String, _ v: Any) { d.set(v, forKey: "cau." + k) }
}

final class MenuOverlay: NSView {
  weak var game: GameView?
  let panel = NSVisualEffectView()
  var page = 0   // 0 멈춤, 1 설정, 2 조작법

  init(game: GameView) {
    self.game = game
    super.init(frame: game.bounds)
    autoresizingMask = [.width, .height]; appearance = NSAppearance(named: .darkAqua)
    wantsLayer = true; layer?.backgroundColor = NSColor(white: 0, alpha: 0.45).cgColor
    panel.material = .hudWindow; panel.blendingMode = .withinWindow; panel.state = .active; panel.wantsLayer = true; panel.layer?.cornerRadius = 14
    addSubview(panel)
    build()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func mouseDown(with e: NSEvent) {}   // 뒤 게임 화면으로 클릭이 새지 않게
  override func layout() { super.layout(); place() }
  func place() {
    let s = panel.fittingSize; let w = max(s.width, 420), h = s.height
    panel.frame = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
  }

  func label(_ t: String, size: CGFloat = 13, bold: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: t); l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size); l.textColor = .white; return l
  }
  func button(_ t: String, _ sel: Selector) -> NSButton {
    let b = NSButton(title: t, target: self, action: sel); b.bezelStyle = .rounded; b.controlSize = .large; b.font = .systemFont(ofSize: 15)
    b.widthAnchor.constraint(equalToConstant: 260).isActive = true; return b
  }
  func row(_ name: String, _ v: NSView) -> NSView {
    let l = label(name); l.alignment = .right; l.widthAnchor.constraint(equalToConstant: 130).isActive = true
    let box = NSStackView(views: [v, NSView()]); box.orientation = .horizontal; box.alignment = .centerY; box.widthAnchor.constraint(equalToConstant: 330).isActive = true   // 오른쪽 칸 폭 고정 (줄마다 왼쪽 시작이 같게)
    let s = NSStackView(views: [l, box]); s.orientation = .horizontal; s.spacing = 12; return s
  }
  func slider(_ v: Double, _ lo: Double, _ hi: Double, _ tag: Int) -> NSSlider {
    let s = NSSlider(value: v, minValue: lo, maxValue: hi, target: self, action: #selector(sliderChanged(_:))); s.tag = tag; s.isContinuous = true
    s.widthAnchor.constraint(equalToConstant: 240).isActive = true; return s
  }
  func seg(_ names: [String], _ sel: Int, _ tag: Int) -> NSSegmentedControl {
    let c = NSSegmentedControl(labels: names, trackingMode: .selectOne, target: self, action: #selector(segChanged(_:))); c.selectedSegment = sel; c.tag = tag; return c
  }

  func build() {
    panel.subviews.forEach { $0.removeFromSuperview() }
    guard let g = game else { return }
    var views: [NSView] = []
    switch page {
    case 1:
      views.append(label("설정", size: 22, bold: true))
      let dp = DeviceProfile.current!   // 12-06 기기 / 지원 표시 (Device.swift)
      views.append(row("기기", label(dp.menuDevice, size: 12)))
      views.append(row("기기 단계", label(dp.menuTier, size: 12)))
      views.append(row("지원", label(dp.menuSupport, size: 12)))
      views.append(row("렌더러", seg([dp.recommendRaster ? "경로 추적" : "경로 추적 (권장)", dp.recommendRaster ? "래스터 (권장)" : "래스터"], GameSettings.get("renderer", World.raster ? 1 : 0), 7)))
      if !dp.hwRT && !World.raster { views.append(row("", label("이 칩은 HW 광선 추적이 없어 경로 추적이 몇 배 느림", size: 12))) }   // 12-04: 다시 켜면 적용 (세계 짓기가 다름)
      views.append(row("화질", seg(GameSettings.qualityNames, g.qualityIndex, 1)))
      let fiSeg = seg(["끔", "켬"], g.interpOn && dp.frameInterp ? 1 : 0, 2); fiSeg.isEnabled = dp.frameInterp
      views.append(row("프레임 보간", dp.frameInterp ? fiSeg : label("이 기기는 지원 안 함", size: 12)))
      views.append(row("출력 배율", seg(["0.5", "0.67", "1"], g.displayScale < 0.6 ? 0 : (g.displayScale < 0.9 ? 1 : 2), 3)))
      views.append(row("시야 (도)", slider(Double(g.cam.fovY * 180 / .pi), 35, 90, 10)))
      views.append(row("마우스 감도", slider(Double(g.lookSens / 0.0022), 0.3, 3, 11)))
      views.append(row("시각 (시)", slider(g.r.sky.hour, 5, 20.5, 12)))
      views.append(row("계절", seg(["여름", "가을"], g.r.season, 4)))
      views.append(row("밤 불빛", seg(["자동", "켬", "끔"], g.r.forceNight == -1 ? 0 : (g.r.forceNight == 1 ? 1 : 2), 5)))
      views.append(row("구름", slider(Double(g.r.sky.cloudCover), 0, 1, 13)))
      views.append(row("가시거리 (km)", slider(Double(g.r.sky.visibilityKm), 3, 80, 14)))
      views.append(row("노출 보정 (EV)", slider(Double(g.r.exposureComp), -2, 2, 15)))
      views.append(row("물리 (Jolt)", seg(["끔", "켬"], Physics.enabled ? 1 : 0, 9)))   /* 12-06: 켬 = Jolt 캐릭터 (계단 / 경사 / 벽 미끄러짐, 물체 밀기), 끔 = 옛 GPU 광선 걷기. 바로 적용 */
      let pb = NSButton(title: "물체 떨어뜨리기", target: self, action: #selector(physDrop)); pb.bezelStyle = .rounded; pb.isEnabled = Physics.shared != nil
      views.append(row("물리 시범", pb))
      views.append(row("성능 표시", seg(["끔", "켬"], g.hud.isHidden ? 0 : 1, 6)))
      views.append(row("업데이트", seg(["자동", "알림만", "끔"], GameSettings.get("updateMode", 0), 8)))   // 12-06: 자동 = 뒤에서 받아 두고 다시 시작 / 끝낼 때 바꿈
      let ul = label(Updater.shared.statusText, size: 12); updStatus = ul
      let ub = NSButton(title: "지금 확인", target: self, action: #selector(checkUpdate)); ub.bezelStyle = .rounded
      let us = NSStackView(views: [ub, ul]); us.orientation = .horizontal; us.spacing = 10
      views.append(row("", us))
      views.append(button("뒤로", #selector(back)))
    case 2:
      views.append(label("조작법", size: 22, bold: true))
      for t in ["클릭: 마우스로 둘러보기 (Esc 로 메뉴)", "W A S D: 걷기,  Shift: 달리기", "Space: 뛰기 (날기: 위),  C: 날기 아래", "F 또는 Space 두 번: 걷기 / 날기 바꾸기", "[ ]: 시각 -/+ 15 분,  - =: 노출", ", .: 가시거리,  K: 구름,  N: 밤,  L: 계절", "I: 프레임 보간 켬 / 끔,  1~4: 화질 고정", "G: 보는 물체 밀기 (물리)", "휠: 시야 (확대 / 축소)", "멈춰 있으면 점점 기준 화질로 맑아짐"] { views.append(label(t, size: 14)) }
      views.append(button("뒤로", #selector(back)))
    default:
      views.append(label("일시 정지", size: 24, bold: true))
      views.append(button("계속하기", #selector(resume)))
      views.append(button("설정", #selector(openSettings)))
      views.append(button("조작법", #selector(openControls)))
      if case .ready(let v) = Updater.shared.state { views.append(button("업데이트 적용 (\(v), 다시 시작)", #selector(applyUpdate))) }
      views.append(button("끝내기", #selector(quit)))
    }
    let st = NSStackView(views: views); st.orientation = .vertical; st.alignment = .centerX; st.spacing = 12
    st.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 24, right: 28); st.translatesAutoresizingMaskIntoConstraints = false
    panel.addSubview(st)
    NSLayoutConstraint.activate([st.leadingAnchor.constraint(equalTo: panel.leadingAnchor), st.trailingAnchor.constraint(equalTo: panel.trailingAnchor), st.topAnchor.constraint(equalTo: panel.topAnchor), st.bottomAnchor.constraint(equalTo: panel.bottomAnchor)])
    panel.layoutSubtreeIfNeeded(); place()
  }

  @objc func resume() { game?.closeMenu(capture: true) }
  @objc func openSettings() { page = 1; build() }
  @objc func openControls() { page = 2; build() }
  @objc func back() { page = 0; build() }
  @objc func physDrop() { Physics.shared?.dropAll(height: 1.5); game?.closeMenu(capture: true) }   /* 12-06 연못 정원 의자 / 휴지통을 1.5 m 위에서 떨어뜨림 */
  @objc func quit() { NSApp.terminate(nil) }
  var updStatus: NSTextField?
  @objc func checkUpdate() { Updater.shared.check(manual: true); refreshUpdate() }
  @objc func applyUpdate() { Updater.shared.install(relaunch: true); NSApp.terminate(nil) }
  func refreshUpdate() {
    updStatus?.stringValue = Updater.shared.statusText
    if page == 0 { build() }   // 준비되면 '업데이트 적용' 단추가 생김
  }

  @objc func segChanged(_ c: NSSegmentedControl) {
    guard let g = game else { return }
    let i = c.selectedSegment
    switch c.tag {
    case 1: g.setQuality(i)
    case 2: g.interpOn = i == 1; g.makeInterp(g.r.renderSize, g.r.outSize); GameSettings.set("interp", g.interpOn)
    case 3: g.displayScale = [0.5, 0.67, 1.0][i]; GameSettings.set("display", g.displayScale)
    case 4: g.r.season = i; g.r.accumN = 0; GameSettings.set("season", i)
    case 5: g.r.forceNight = [-1, 1, 0][i]; g.r.skyDirty = true; g.r.accumN = 0; GameSettings.set("night", g.r.forceNight)
    case 6: g.hud.isHidden = i == 0; GameSettings.set("hud", i == 1)
    case 7: GameSettings.set("renderer", i); log("렌더러 \(i == 1 ? "래스터" : "경로 추적") -> 다시 켜면 적용")
    case 9: Physics.enabled = i == 1; GameSettings.set("physics", i == 1); g.sim.player.velY = 0; log("물리 \(i == 1 ? "켬 (Jolt 캐릭터)" : "끔 (옛 GPU 광선 걷기)")")
    case 8: GameSettings.set("updateMode", i); if i == 0 { Updater.shared.check(manual: true) }; refreshUpdate()
    default: break
    }
    g.lastMove = CACurrentMediaTime()
  }
  @objc func sliderChanged(_ s: NSSlider) {
    guard let g = game else { return }
    let v = s.doubleValue
    switch s.tag {
    case 10: g.cam.fovY = Float(v) * .pi / 180; GameSettings.set("fov", v)
    case 11: g.lookSens = Float(v) * 0.0022; GameSettings.set("sens", v)
    case 12: g.r.sky.hour = v; GameSettings.set("hour", v)
    case 13: g.r.sky.cloudCover = Float(v); GameSettings.set("clouds", v)
    case 14: g.r.sky.visibilityKm = Float(v); GameSettings.set("vis", v)
    case 15: g.r.exposureComp = Float(v); GameSettings.set("evcomp", v)
    default: break
    }
    g.r.accumN = 0; g.lastMove = CACurrentMediaTime(); g.redrawOnce = true
  }
}
