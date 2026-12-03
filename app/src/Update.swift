// 12-04 새 판 알림 (사용자 "버전 다르면 실행시 업데이트 하게 가능한가?" -> 1 번: 알림 + 내려받기 열기).
//  켤 때 GitHub 최신 릴리스 태그 (v2026.12.04 식) 를 한 번 묻고, 앱 판 (CFBundleShortVersionString) 보다 새면 창을 띄움.
//  번들 밖 (bin/cau 개발 실행) 이거나 인터넷이 없거나 3 초 안에 답이 없으면 조용히 넘어감. 보내는 것은 요청 하나 (개인 정보 없음).
//  "이 판 건너뛰기" 는 UserDefaults cau.skipVersion. CAU_NOUPDATE=1 = 끔
import AppKit

enum UpdateCheck {
  static let api = URL(string: "https://api.github.com/repos/LHC0312/cau-native/releases/latest")!
  static let page = URL(string: "https://github.com/LHC0312/cau-native/releases/latest")!

  // "2026.12.03.4" -> [2026, 12, 3, 4]. 앞 v 는 뺌
  static func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 } }
  static func newer(_ a: String, than b: String) -> Bool {
    let x = parts(a), y = parts(b)
    for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
    return false
  }

  static func run() {
    guard ProcessInfo.processInfo.environment["CAU_NOUPDATE"] != "1",
          let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }   // 번들 밖 (개발 실행) 은 판이 없음
    var req = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept"); req.setValue("CAU-native", forHTTPHeaderField: "User-Agent")
    URLSession.shared.dataTask(with: req) { data, resp, err in
      guard err == nil, (resp as? HTTPURLResponse)?.statusCode == 200, let data,
            let J = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = J["tag_name"] as? String else { if let err { log("새 판 확인 못 함: \(err.localizedDescription)") }; return }
      let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
      log("판: 이 앱 \(mine), 최신 \(latest)")
      guard newer(latest, than: mine), UserDefaults.standard.string(forKey: "cau.skipVersion") != latest else { return }
      var dl = page
      if let assets = J["assets"] as? [[String: Any]], let a = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".dmg") ?? false }), let s = a["browser_download_url"] as? String, let u = URL(string: s) { dl = u }
      let notes = (J["body"] as? String).map { String($0.prefix(600)) } ?? ""
      DispatchQueue.main.async { ask(mine: mine, latest: latest, download: dl, notes: notes) }
    }.resume()
  }

  static func ask(mine: String, latest: String, download: URL, notes: String) {
    if let v = NSApp.keyWindow?.contentView as? GameView { v.release() }   // 마우스를 풀어야 창을 누를 수 있음
    let a = NSAlert()
    a.messageText = "새 판이 있습니다 (\(latest))"
    a.informativeText = "지금 판: \(mine)\n\n" + notes + "\n\n내려받은 dmg 를 열어 CAU.app 을 '응용 프로그램' 으로 끌어 놓으면 바뀝니다."
    a.addButton(withTitle: "내려받기"); a.addButton(withTitle: "나중에"); a.addButton(withTitle: "이 판 건너뛰기")
    switch a.runModal() {
    case .alertFirstButtonReturn: NSWorkspace.shared.open(download)
    case .alertThirdButtonReturn: UserDefaults.standard.set(latest, forKey: "cau.skipVersion")
    default: break
    }
  }
}
