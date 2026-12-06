// 12-06 자동 업데이트 (사용자 "자동업데이트도 가능하게 하자"). 12-04 의 알림 (내려받기 페이지 열기) 을 바꿈.
//  흐름: 켤 때 (그리고 메뉴 "지금 확인") GitHub 최신 릴리스를 물음 -> 더 새 판이면 dmg 를 뒤에서 내려받음 (게임 계속)
//   -> 확인 (1) SHA-256 = 릴리스 asset digest (없으면 릴리스 글의 "SHA-256: ...") (2) 서명 = 지금 앱과 같은 팀의 Developer ID
//      (3) Apple 공증 (spctl) (4) 안의 판이 더 새 것 -> 지금 앱 옆에 .CAU-update-<판>.app 으로 풀어 둠 (같은 볼륨이라 바꾸기가 이름 바꾸기 한 번)
//   -> "다시 시작해 적용" (메뉴) 또는 끝낼 때: 작은 셸 도우미가 이 프로세스가 끝나길 기다렸다가 옛 앱 -> .old, 새 앱 -> 자리, 실패하면 되돌림, 다시 켬
//  스스로 못 바꾸는 경우 (번들 밖 개발 실행, 앱 자리에 쓸 수 없음, App Translocation (내려받은 폴더에서 바로 실행), 서명 팀을 모름) 는 옛 알림으로.
//  설정 cau.updateMode: 0 자동 (기본), 1 알림만, 2 끔. 보내는 것은 GitHub 요청 / 내려받기뿐 (개인 정보 없음).
//  시험용: CAU_UPDATE_API (릴리스 JSON 주소, file:// 가능), CAU_UPDATE_APP (바꿀 앱 자리), CAU_NOUPDATE=1 (끔), CAU_UPDATE_NONOTARY=1 (공증 확인 건너뜀, 시험 dmg 용)
import AppKit
import CryptoKit
import Security

final class Updater: NSObject, URLSessionDownloadDelegate {
  static let shared = Updater()
  enum State: Equatable { case idle, checking, upToDate, downloading(String, Double), verifying(String), ready(String), failed(String) }
  private(set) var state: State = .idle { didSet { let s = state; DispatchQueue.main.async { self.onChange?(s) } } }
  var onChange: ((State) -> Void)?   // 게임 창 알림 / 메뉴 글

  static let defaultAPI = "https://api.github.com/repos/LHC0312/cau-native/releases/latest"
  static let page = URL(string: "https://github.com/LHC0312/cau-native/releases/latest")!
  let env = ProcessInfo.processInfo.environment
  var mode: Int { GameSettings.get("updateMode", 0) }   // 0 자동, 1 알림만, 2 끔
  lazy var appURL: URL = env["CAU_UPDATE_APP"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.bundleURL
  lazy var myVersion: String? = (Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
  lazy var myTeam: String? = Updater.teamID(of: appURL)
  var cacheDir: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("io.github.lhc0312.cau-native/updates") }
  private var pending: (version: String, sha: String?, url: URL)?
  private var staged: URL?
  private var installing = false
  private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

  // "2026.12.03.4" -> [2026, 12, 3, 4]
  static func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 } }
  static func newer(_ a: String, than b: String) -> Bool {
    let x = parts(a), y = parts(b)
    for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
    return false
  }

  /// 스스로 바꿀 수 있나 (이유를 돌려줌, nil = 됨)
  func selfUpdateBlocker() -> String? {
    if myVersion == nil { return "번들 밖 (개발 실행)" }
    if appURL.path.contains("/AppTranslocation/") { return "내려받은 폴더에서 바로 실행 중 (App Translocation): CAU.app 을 '응용 프로그램' 으로 옮기면 자동 업데이트" }
    if myTeam == nil { return "앱 서명 팀을 모름" }
    let parent = appURL.deletingLastPathComponent()
    if !FileManager.default.isWritableFile(atPath: parent.path) { return "앱 자리 (\(parent.path)) 에 쓸 수 없음" }
    return nil
  }

  func checkAtLaunch() {
    guard env["CAU_NOUPDATE"] != "1", mode != 2, myVersion != nil else { return }
    if let s = UserDefaults.standard.string(forKey: "cau.updateStagedPath"), let v = UserDefaults.standard.string(forKey: "cau.updateStagedVersion"),
       FileManager.default.fileExists(atPath: s), let mine = myVersion, Updater.newer(v, than: mine) {   // 앞 실행에서 풀어 둔 것
      staged = URL(fileURLWithPath: s); state = .ready(v); log("업데이트: 풀어 둔 \(v) 있음 (끝낼 때 적용)"); return
    }
    cleanStale()
    check(manual: false)
  }

  func check(manual: Bool) {
    guard let mine = myVersion else { if manual { state = .failed("개발 실행에는 판이 없음") }; return }
    if case .downloading = state { return }; if case .verifying = state { return }; if case .ready = state { return }
    state = .checking
    let api = URL(string: env["CAU_UPDATE_API"] ?? Updater.defaultAPI)!
    var req = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept"); req.setValue("CAU-native", forHTTPHeaderField: "User-Agent")
    URLSession.shared.dataTask(with: req) { data, resp, err in
      let code = (resp as? HTTPURLResponse)?.statusCode ?? (api.isFileURL ? 200 : 0)
      guard err == nil, code == 200, let data, let J = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = J["tag_name"] as? String else {
        log("업데이트 확인 못 함: \(err?.localizedDescription ?? "HTTP \(code)")"); self.state = manual ? .failed("확인 못 함 (인터넷?)") : .idle; return }
      let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
      log("판: 이 앱 \(mine), 최신 \(latest)")
      guard Updater.newer(latest, than: mine) else { self.state = .upToDate; return }
      let assets = (J["assets"] as? [[String: Any]]) ?? []
      guard let a = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".dmg") ?? false }), let s = a["browser_download_url"] as? String, let u = URL(string: s) else {
        self.state = .failed("새 판에 dmg 가 없음"); return }
      // 받을 파일의 SHA-256: GitHub asset digest ("sha256:...") 가 먼저, 없으면 릴리스 글의 "SHA-256: <hex>"
      var sha = (a["digest"] as? String).flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)).lowercased() : nil }
      if sha == nil, let body = J["body"] as? String, let r = body.range(of: #"SHA-256:\s*([0-9a-fA-F]{64})"#, options: .regularExpression) {
        sha = String(body[r]).components(separatedBy: CharacterSet(charactersIn: ": ")).last?.lowercased() }
      let notes = (J["body"] as? String).map { String($0.prefix(600)) } ?? ""
      if self.mode == 1 || self.selfUpdateBlocker() != nil {   // 알림만 (또는 스스로 못 바꿈)
        if let b = self.selfUpdateBlocker() { log("업데이트: 자동으로 못 바꿈 (\(b)) -> 알림") }
        self.state = .idle
        guard UserDefaults.standard.string(forKey: "cau.skipVersion") != latest || manual else { return }
        DispatchQueue.main.async { self.askManual(mine: mine, latest: latest, download: u, notes: notes, why: self.selfUpdateBlocker()) }
        return
      }
      guard sha != nil else { log("업데이트: \(latest) 에 SHA-256 이 없어 자동으로 안 받음"); self.state = .failed("새 판 해시 없음 -> 받지 않음"); return }
      self.pending = (latest, sha, u)
      let dmg = self.cacheDir.appendingPathComponent("CAU-\(latest).dmg")
      if let h = Updater.sha256(of: dmg), h == sha { log("업데이트: 받아 둔 \(latest) dmg 씀"); self.verifyAndStage(dmg); return }
      try? FileManager.default.createDirectory(at: self.cacheDir, withIntermediateDirectories: true)
      self.state = .downloading(latest, 0)
      log("업데이트: \(latest) 내려받기 시작 (\(u.lastPathComponent))")
      if u.isFileURL { try? FileManager.default.removeItem(at: dmg); do { try FileManager.default.copyItem(at: u, to: dmg); self.verifyAndStage(dmg) } catch { self.state = .failed("복사 실패: \(error.localizedDescription)") }; return }
      self.session.downloadTask(with: u).resume()
    }.resume()
  }

  // MARK: 내려받기
  func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
    guard let p = pending, e > 0 else { return }
    let f = Double(w) / Double(e); if case .downloading(_, let old) = state, f - old < 0.02 && f < 1 { return }
    state = .downloading(p.version, f)
  }
  func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
    guard let p = pending else { return }
    if let code = (t.response as? HTTPURLResponse)?.statusCode, code != 200 { state = .failed("내려받기 HTTP \(code)"); return }
    let dmg = cacheDir.appendingPathComponent("CAU-\(p.version).dmg")
    try? FileManager.default.removeItem(at: dmg)
    do { try FileManager.default.moveItem(at: loc, to: dmg) } catch { state = .failed("받은 파일 옮기기 실패"); return }
    verifyAndStage(dmg)
  }
  func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
    if let e { log("업데이트 내려받기 실패: \(e.localizedDescription)"); state = .failed("내려받기 실패 (다음에 다시)") }
  }

  // MARK: 확인 + 풀어 두기
  func verifyAndStage(_ dmg: URL) {
    guard let p = pending, let mine = myVersion, let team = myTeam else { return }
    state = .verifying(p.version)
    DispatchQueue.global(qos: .utility).async {
      func fail(_ m: String) { log("업데이트 확인 실패: \(m)"); try? FileManager.default.removeItem(at: dmg); self.state = .failed(m) }
      guard let h = Updater.sha256(of: dmg), h == p.sha else { return fail("SHA-256 이 다름") }
      let mnt = FileManager.default.temporaryDirectory.appendingPathComponent("cau-update-\(UUID().uuidString.prefix(8))")
      try? FileManager.default.createDirectory(at: mnt, withIntermediateDirectories: true)
      guard Updater.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mnt.path]).0 == 0 else { return fail("dmg 열기 실패") }
      defer { _ = Updater.run("/usr/bin/hdiutil", ["detach", mnt.path, "-force"]); try? FileManager.default.removeItem(at: mnt) }
      let newApp = mnt.appendingPathComponent("CAU.app")
      guard let nv = Bundle(url: newApp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return fail("dmg 안에 CAU.app 이 없음") }
      guard nv == p.version, Updater.newer(nv, than: mine) else { return fail("dmg 판 (\(nv)) 이 릴리스 (\(p.version)) 와 다르거나 새 것이 아님") }
      guard Updater.teamID(of: newApp) == team, Updater.validSignature(newApp, team: team) else { return fail("서명이 이 앱 (팀 \(team)) 과 다름") }
      if self.env["CAU_UPDATE_NONOTARY"] != "1" {
        let (rc, out) = Updater.run("/usr/sbin/spctl", ["--assess", "--type", "execute", "-vv", newApp.path])
        guard rc == 0, out.contains("Notarized") else { return fail("Apple 공증 확인 실패: \(out.prefix(200))") }
      }
      let dest = self.appURL.deletingLastPathComponent().appendingPathComponent(".CAU-update-\(nv).app")
      try? FileManager.default.removeItem(at: dest)
      guard Updater.run("/usr/bin/ditto", [newApp.path, dest.path]).0 == 0 else { return fail("새 앱 복사 실패") }
      guard Updater.validSignature(dest, team: team) else { try? FileManager.default.removeItem(at: dest); return fail("복사한 앱 서명 확인 실패") }
      try? FileManager.default.removeItem(at: dmg)
      self.staged = dest
      UserDefaults.standard.set(dest.path, forKey: "cau.updateStagedPath"); UserDefaults.standard.set(nv, forKey: "cau.updateStagedVersion")
      log("업데이트: \(nv) 준비됨 (\(dest.path)), 끝낼 때 또는 메뉴에서 다시 시작해 적용")
      self.state = .ready(nv)
    }
  }

  /// 풀어 둔 새 앱으로 바꿈. relaunch = 바꾼 뒤 다시 켬. 이 프로세스가 끝나야 바꾸므로 부른 뒤 앱을 끝냄 (메뉴) / 이미 끝나는 중 (applicationWillTerminate)
  func install(relaunch: Bool) {
    guard !installing, let staged, case .ready(let v) = state, selfUpdateBlocker() == nil else { return }
    installing = true
    let app = appURL.path, old = appURL.deletingLastPathComponent().appendingPathComponent(".CAU-old-\(myVersion ?? "x").app").path
    func q(_ x: String) -> String { "'" + x.replacingOccurrences(of: "'", with: "'\\''") + "'" }   // 셸 작은따옴표 안전
    let script = """
    #!/bin/sh
    # CAU 자동 업데이트 도우미: 앱 (pid \(getpid())) 이 끝나길 기다렸다가 바꿈, 실패하면 되돌림
    i=0; while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; i=$((i+1)); [ $i -gt 300 ] && exit 1; done
    rm -rf \(q(old))
    if mv \(q(app)) \(q(old)); then
      if mv \(q(staged.path)) \(q(app)); then rm -rf \(q(old)); echo ok; else mv \(q(old)) \(q(app)); echo rollback; exit 1; fi
    else exit 1; fi
    \(relaunch ? "open " + q(app) : "")
    """
    let sp = FileManager.default.temporaryDirectory.appendingPathComponent("cau-update-\(v).sh")
    do { try script.write(to: sp, atomically: true, encoding: .utf8) } catch { installing = false; return }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = [sp.path]
    p.standardOutput = FileHandle(forWritingAtPath: "/dev/null"); p.standardError = FileHandle(forWritingAtPath: "/dev/null")
    do { try p.run() } catch { installing = false; log("업데이트 도우미 실행 실패"); return }
    UserDefaults.standard.removeObject(forKey: "cau.updateStagedPath"); UserDefaults.standard.removeObject(forKey: "cau.updateStagedVersion")
    log("업데이트: \(v) 로 바꾸는 도우미 시작 (다시 켬 \(relaunch))")
  }

  /// 끝난 / 버린 찌꺼기 (옛 앱, 다른 판 풀어 둔 것, 받다 만 dmg) 정리
  func cleanStale() {
    let parent = appURL.deletingLastPathComponent()
    for f in (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [] where f.hasPrefix(".CAU-old-") || f.hasPrefix(".CAU-update-") { try? FileManager.default.removeItem(at: parent.appendingPathComponent(f)) }
    for f in (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? [] { try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(f)) }
  }

  func askManual(mine: String, latest: String, download: URL, notes: String, why: String?) {
    if let v = NSApp.keyWindow?.contentView as? GameView { v.release() }
    let a = NSAlert()
    a.messageText = "새 판이 있습니다 (\(latest))"
    a.informativeText = "지금 판: \(mine)\n\n" + notes + "\n\n" + (why.map { "자동으로 바꾸지 못함: \($0)\n\n" } ?? "") + "내려받은 dmg 를 열어 CAU.app 을 '응용 프로그램' 으로 끌어 놓으면 바뀝니다."
    a.addButton(withTitle: "내려받기"); a.addButton(withTitle: "나중에"); a.addButton(withTitle: "이 판 건너뛰기")
    switch a.runModal() {
    case .alertFirstButtonReturn: NSWorkspace.shared.open(download)
    case .alertThirdButtonReturn: UserDefaults.standard.set(latest, forKey: "cau.skipVersion")
    default: break
    }
  }

  var statusText: String {
    switch state {
    case .idle: return mode == 2 ? "꺼짐" : "—"
    case .checking: return "확인 중"
    case .upToDate: return "최신 (\(myVersion ?? "?"))"
    case .downloading(let v, let f): return String(format: "%@ 받는 중 %.0f %%", v, f * 100)
    case .verifying(let v): return "\(v) 확인 중"
    case .ready(let v): return "\(v) 준비됨 (다시 시작하면 적용)"
    case .failed(let m): return m
    }
  }

  // MARK: 도구
  static func sha256(of url: URL) -> String? {
    guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? h.close() }
    var d = SHA256()
    while true { guard let c = try? h.read(upToCount: 4 << 20), !c.isEmpty else { break }; d.update(data: c) }
    return d.finalize().map { String(format: "%02x", $0) }.joined()
  }
  static func teamID(of app: URL) -> String? {
    var sc: SecStaticCode?; guard SecStaticCodeCreateWithPath(app as CFURL, [], &sc) == errSecSuccess, let sc else { return nil }
    var info: CFDictionary?; guard SecCodeCopySigningInformation(sc, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [String: Any] else { return nil }
    return d[kSecCodeInfoTeamIdentifier as String] as? String
  }
  static func validSignature(_ app: URL, team: String) -> Bool {
    var sc: SecStaticCode?; guard SecStaticCodeCreateWithPath(app as CFURL, [], &sc) == errSecSuccess, let sc else { return false }
    var req: SecRequirement?
    guard SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &req) == errSecSuccess else { return false }
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    return SecStaticCodeCheckValidity(sc, flags, req) == errSecSuccess
  }
  @discardableResult static func run(_ exe: String, _ args: [String]) -> (Int32, String) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    do { try p.run() } catch { return (-1, "\(error)") }
    let out = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return (p.terminationStatus, String(data: out, encoding: .utf8) ?? "")
  }
}
