// 12-06 물리 자동 시험 (CAU_PHYSTEST=1 bin/cau play --raster 1). 창을 띄운 채 고정 틱으로 돌고 결과를 적은 뒤 끝냄.
//  1) 떨어뜨리기: props.json 동적 물체를 1.5 m 위에서 (돌려서) 떨어뜨려 멈출 때까지 -> 멈춘 높이 / 처음 높이 차, 멈춘 시간
//  2) 걷기 장면 (app/physics/tests.json): 자리 / 방향에서 키를 누른 채 몇 초 -> 0.25 s 마다 발 자리, 땅 상태, 요약 (간 거리, 오른 높이, 틱당 최대 낙하, 땅 위 높이 최소)
//  CAU_PHYSTEST=drop 이면 1 만, =walk 면 2 만
import Foundation
import simd

final class PhysTest {
  struct Scene { var name: String; var x: Float; var z: Float; var yaw: Float; var secs: Float; var keys: Set<UInt16>; var y: Float? }
  var scenes = [Scene]()
  var phase = 0, t0 = 0, si = -1, sceneStart = 0
  let doDrop: Bool, doWalk: Bool
  var samples = [(t: Float, foot: SIMD3<Float>, gs: Int32)]()
  var maxDrop: Float = 0, minAbove: Float = 99, lastFoot: SIMD3<Float>? = nil, startFoot = SIMD3<Float>(0, 0, 0)
  var autoDone = false, dynAtStart = [SIMD3<Float>]()

  /// 둘레를 Jolt 광선으로 훑어 계단 / 경사 / 벽 시험 자리를 찾음 (걷는 면 높이 +-1.5 m 만, 지붕 뺌)
  func autoScenes(_ P: Physics, center: SIMD2<Float>, radius: Float) -> [Scene] {
    let t0 = Date(); var nRay = 0
    func top(_ x: Float, _ z: Float) -> Float? {
      nRay += 1
      guard let (d, _) = P.ray(SIMD3(x, 300, z), SIMD3(0, -1, 0), 400) else { return nil }
      let y = 300 - d
      if let G = Campus.ground, abs(y - Campus.height(G, x, z)) > 1.5 { return nil }
      return y
    }
    let dirs: [SIMD2<Float>] = [SIMD2(1, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1)]
    var bestStair: (n: Int, x: Float, z: Float, d: SIMD2<Float>, rise: Float)? = nil
    var bestSlope: (err: Float, x: Float, z: Float, d: SIMD2<Float>, g: Float)? = nil
    var bestWall: (x: Float, z: Float, d: SIMD2<Float>, dist: Float)? = nil
    var x = center.x - radius
    while x <= center.x + radius {
      var z = center.y - radius
      while z <= center.y + radius {
        defer { z += 2 }
        guard let h0 = top(x, z) else { continue }
        for d in dirs {
          var hs = [Float](); hs.reserveCapacity(31)
          for i in 0...30 { guard let h = top(x + d.x * Float(i) * 0.1, z + d.y * Float(i) * 0.1) else { break }; hs.append(h) }
          if hs.count == 31 {
            let df = zip(hs.dropFirst(), hs).map { $0 - $1 }
            // 계단: 디딤판 (평평한 0.1 m 칸) 사이에 0.08~0.25 m 단. 평평한 칸이 단의 2 배 넘게 (가파른 경사와 구별)
            let steps = df.filter { $0 > 0.08 && $0 < 0.25 }.count, flats = df.filter { abs($0) < 0.012 }.count, rise = hs[30] - hs[0]
            if df.allSatisfy({ abs($0) < 0.012 || ($0 > 0.08 && $0 < 0.25) }) && steps >= 3 && flats >= 2 * steps && rise > 0.35 && steps > (bestStair?.n ?? 0) { bestStair = (steps, x, z, d, rise) }
            let g = rise / 3, err = df.map { abs($0 - g * 0.1) }.max()!
            if g > 0.18 && g < 0.6 && err < 0.012 && (bestSlope == nil || g > bestSlope!.g) { bestSlope = (err, x, z, d, g) }
          }
          // 벽: 발 + 1.0 / + 0.3 수평 광선이 둘 다 1.5~3 m 에서 비슷한 거리로 맞음
          // 벽: 높이 0.3 / 1.0 / 1.7 m, 옆으로 -0.6 / 0 / +0.6 m 의 수평 광선 9 개가 모두 1.8~2.6 m 에서 같은 거리 (+-3 cm) = 평평한 수직 벽
          if bestWall == nil {
            let side = SIMD2(-d.y, d.x); var ds = [Float]()
            for hh in [Float(0.3), 1.0, 1.7] { for o in [Float(-0.6), 0, 0.6] { if let (a, _) = P.ray(SIMD3(x + side.x * o, h0 + hh, z + side.y * o), SIMD3(d.x, 0, d.y), 3) { ds.append(a) } } }
            if ds.count == 9, let mn = ds.min(), let mx = ds.max(), mn > 1.8, mx < 2.6, mx - mn < 0.03 { bestWall = (x, z, d, mn) }
          }
        }
      }
      x += 2
    }
    var out = [Scene]()
    func yaw(_ d: SIMD2<Float>) -> Float { atan2(d.x, -d.y) }   // f = (sin yaw, -cos yaw)
    if let s = bestStair { out.append(Scene(name: String(format: "계단 오르기 (단 %d, 오름 %.2f m / 3 m)", s.n, s.rise), x: s.x - s.d.x * 1.0, z: s.z - s.d.y * 1.0, yaw: yaw(s.d), secs: 4, keys: [13], y: nil))
      out.append(Scene(name: "계단 내려가기", x: s.x + s.d.x * 4.0, z: s.z + s.d.y * 4.0, yaw: yaw(-s.d), secs: 4, keys: [13], y: nil)) }
    if let s = bestSlope { out.append(Scene(name: String(format: "경사 오르기 (기울기 %.0f 도)", atan(s.g) * 180 / .pi), x: s.x, z: s.z, yaw: yaw(s.d), secs: 3, keys: [13], y: nil)) }
    if let s = bestWall {   // 벽 쪽으로 50 도 비스듬히: 벽을 따라 미끄러져야 함
      let c = cos(Float(50) * .pi / 180), sn = sin(Float(50) * .pi / 180), r = SIMD2(s.d.x * c - s.d.y * sn, s.d.x * sn + s.d.y * c)
      out.append(Scene(name: String(format: "벽에 비스듬히 (벽까지 %.1f m)", s.dist), x: s.x, z: s.z, yaw: yaw(r), secs: 4, keys: [13], y: nil))
      out.append(Scene(name: "벽에 똑바로", x: s.x, z: s.z, yaw: yaw(s.d), secs: 3, keys: [13], y: nil)) }
    log(String(format: "물리 시험 자리 찾기: 광선 %d, %.2f s, 계단 %@, 경사 %@, 벽 %@", nRay, Date().timeIntervalSince(t0), bestStair.map { String(format: "(%.0f, %.0f)", $0.x, $0.z) } ?? "없음", bestSlope.map { String(format: "(%.0f, %.0f)", $0.x, $0.z) } ?? "없음", bestWall.map { String(format: "(%.0f, %.0f)", $0.x, $0.z) } ?? "없음"))
    return out
  }

  static func fromEnv() -> PhysTest? {
    guard let v = ProcessInfo.processInfo.environment["CAU_PHYSTEST"], v != "0" else { return nil }
    return PhysTest(drop: v != "walk", walk: v != "drop")
  }
  init(drop: Bool, walk: Bool) {
    doDrop = drop; doWalk = walk
    let path = CG_ROOT + "/native/app/physics/tests.json"
    if let d = FileManager.default.contents(atPath: path), let J = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let L = J["walk"] as? [[String: Any]] {
      let km: [Character: UInt16] = ["W": 13, "S": 1, "A": 0, "D": 2, "J": 49, "R": 56]
      for e in L {
        guard let n = e["name"] as? String, let p = e["at"] as? [Double], p.count >= 3 else { continue }
        let ks = Set((e["keys"] as? String ?? "W").compactMap { km[$0] })
        scenes.append(Scene(name: n, x: Float(p[0]), z: Float(p[1]), yaw: Float(p[2]) * .pi / 180, secs: Float(e["secs"] as? Double ?? 4), keys: ks, y: (e["y"] as? Double).map { Float($0) }))
      }
    }
  }

  func tick(_ g: GameView, _ keys: inout Set<UInt16>) {
    keys.removeAll()
    let sim = g.sim
    guard let P = Physics.shared, sim.ticks > 30 else { if sim.ticks > 60 * 120 { log("물리 시험: 물리가 2 분 안에 준비 안 됨"); exit(1) }; return }
    switch phase {
    case 0:   // 준비됨
      log("물리 시험 시작: " + P.info)
      if let v = ProcessInfo.processInfo.environment["CAU_PHYSRAY"] {   /* x,z 수직선의 맞는 면을 위에서부터 (디버그) */
        let xz = v.split(separator: ",").map { Float($0)! }; var y: Float = 300
        while let (d, u) = P.ray(SIMD3(xz[0], y, xz[1]), SIMD3(0, -1, 0), y + 50) {
          let hy = y - d, i = g.r.world.instance(of: u) ?? -1
          log(String(format: "  광선 (%.1f, %.1f): y %.3f %@", xz[0], xz[1], hy, i >= 0 ? g.r.world.label(ofInstance: i) : "?")); y = hy - 0.01; if y < -50 { break }
        }
      }
      phase = doDrop ? 1 : 2; t0 = sim.ticks
      if doDrop { P.dropAll(height: 1.5); log("떨어뜨리기: 동적 \(P.dyns.count) 개, 1.5 m 위에서") }
    case 1:
      let el = sim.ticks - t0
      let sleeping = P.dyns.allSatisfy { !$0.awake }
      if (sleeping && el > 30) || el > 60 * 10 {
        for (k, d) in P.dyns.enumerated() {
          let p = P.bodyPos(k)
          log(String(format: "  %@: 처음 가운데 y %.3f -> 멈춘 y %.3f (차 %+.3f m), 수평 이동 %.2f m, %@", d.label, d.c0.y, p.y, p.y - d.c0.y, simd_length(SIMD2(p.x - d.c0.x, p.z - d.c0.z)), d.awake ? "아직 움직임" : "잠듦"))
        }
        log(String(format: "떨어뜨리기 끝: %.2f s (%@)", Float(el) / 60, sleeping ? "모두 잠듦" : "시간 다 됨"))
        phase = 2
      }
    case 2:   // 다음 장면
      if doWalk && !autoDone { autoDone = true; scenes += autoScenes(P, center: SIMD2(-114, 132), radius: 60) }
      if !doWalk || si + 1 >= scenes.count { finish(g); return }
      si += 1; let s = scenes[si]
      let gy = s.y ?? (P.ray(SIMD3(s.x, 300, s.z), SIMD3(0, -1, 0), 400).map { 300 - $0.0 } ?? 0)
      sim.player.pos = SIMD3(s.x, gy + Physics.eyeH + 0.05, s.z); sim.prevPos = sim.player.pos; P.synced = false
      g.cam.yaw = s.yaw; g.cam.pitch = 0
      dynAtStart = P.dyns.indices.map { P.bodyPos($0) }
      sceneStart = sim.ticks; samples.removeAll(); maxDrop = 0; minAbove = 99; lastFoot = nil
      startFoot = sim.player.pos - SIMD3(0, Physics.eyeH, 0)
      log(String(format: "장면 %@: (%.1f, %.1f) 땅 %.2f, 방향 %.0f 도, %.1f s", s.name, s.x, s.z, gy, s.yaw * 180 / .pi, s.secs))
      phase = 3
    case 3:
      let s = scenes[si], el = sim.ticks - sceneStart
      if el > 20 { keys = s.keys }   // 처음 1/3 s 는 내려앉기
      g.cam.yaw = s.yaw; g.cam.pitch = 0   /* 마우스가 창 위에서 움직여도 방향 고정 */
      let foot = sim.player.pos - SIMD3(0, Physics.eyeH, 0)
      if let l = lastFoot { maxDrop = max(maxDrop, l.y - foot.y) }
      lastFoot = foot
      if let G = Campus.ground { minAbove = min(minAbove, foot.y - Campus.height(G, foot.x, foot.z)) }
      if el % 15 == 0 { samples.append((Float(el) / 60, foot, P.groundState)) }
      if el % 60 == 0 { log(String(format: "    t %.0f s 발 (%.2f, %.3f, %.2f) 상태 %d", Float(el) / 60, foot.x, foot.y, foot.z, P.groundState)) }
      if Float(el) >= s.secs * 60 + 20 {
        let gsName = ["땅", "가파름", "받침 없음", "공중"]
        log("  t(s)  x  y  z  상태: " + samples.map { String(format: "%.2f (%.2f, %.3f, %.2f) %@", $0.t, $0.foot.x, $0.foot.y, $0.foot.z, gsName[Int(min(3, max(0, $0.gs)))]) }.joined(separator: " | "))
        let d = foot - startFoot
        log(String(format: "  요약 %@: 수평 %.2f m, 높이 %+.3f m, 틱당 최대 낙하 %.3f m, 걷는 면 위 최소 %.2f m, 끝 상태 %@", s.name, simd_length(SIMD2(d.x, d.z)), d.y, maxDrop, minAbove, gsName[Int(min(3, max(0, P.groundState)))]))
        for k in P.dyns.indices where k < dynAtStart.count { let m = P.bodyPos(k) - dynAtStart[k]; if simd_length(m) > 0.05 { log(String(format: "  밀린 물체 %@: (%.2f, %.2f, %.2f) m", P.dyns[k].label, m.x, m.y, m.z)) } }
        phase = 2
      }
    default: break
    }
  }

  func finish(_ g: GameView) {
    let ft = g.frameTimes.suffix(600).sorted()
    log(String(format: "물리 시험 끝: 메모리 %.2f GB (최대 %.2f), 프레임 가운데 %.1f ms", footGB(), peakGB(), ft.isEmpty ? 0 : ft[ft.count / 2] * 1000))
    exit(0)
  }
}
