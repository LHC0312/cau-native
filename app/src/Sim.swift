// 12-06 P1 토대 4 단계: 게임 루프를 시스템으로 나눔 (docs/ARCHITECTURE.md "고정 틱 시뮬 + 가변 렌더 + 보간").
//  Simulation 이 고정 60 Hz 로 시스템들을 차례로 돌리고 (남은 시간은 다음 장으로), 렌더는 앞 / 이번 틱 사이를 보간한 자리로 그림.
//  시스템: PlayerController (걷기 / 날기 / 중력 / 벽, 옛 GameView.update 를 그대로 옮김), PhysicsStepSystem (12-06 Jolt, app/physics). 나중에 상호작용, 문, 사람 / 차가 여기 붙음.
//  시스템은 SimContext 로 입력 / 세계 (setTransform) / 충돌 질의 결과를 받음. 마우스 시점은 렌더 장마다 (반응 지연 없게)
import Foundation
import simd

struct SimInput { var keys = Set<UInt16>(); var yaw: Float = 0 }
struct SimContext {
  let world: World
  var input: SimInput
  var probe: [Float]       // GPU 광선 질의 (발밑, 앞, 뒤, 오른쪽, 왼쪽) 거리. 물리 엔진 (P2) 이 들어오면 바뀜
  var groundY: Float?      // 발밑 땅 높이 (질의를 쏜 눈 자리 - 거리): 질의가 한 장 늦어도 / 한 장에 틱이 여럿이어도 맞음
  var probeOK: Bool
  var tick: Int = 0
}
protocol GameSystem: AnyObject { func step(_ c: inout SimContext, _ dt: Float) }

final class PlayerController: GameSystem {
  var pos = SIMD3<Float>(0, 0, 0), velY: Float = 0, walk = true
  var moved = false
  let eyeH: Float = 1.65
  // 조작: WASD 이동, Shift 달리기, Space 점프 / 위, C 아래 (옛 GameView.update)
  func step(_ c: inout SimContext, _ dt: Float) {
    if let P = Physics.shared, P.drive(self, &c, dt) { return }   /* 12-06 걷기 = Jolt 캐릭터 (app/physics/Physics.swift). 날기 / 물리 끔 / 짓는 중이면 아래 옛 GPU 질의 길 */
    let keys = c.input.keys
    let speedBase: Float = walk ? 1.4 : 12
    let speed = speedBase * (keys.contains(56) || keys.contains(60) ? (walk ? 3.6 : 6) : 1)
    let f = SIMD3<Float>(sin(c.input.yaw), 0, -cos(c.input.yaw)), rgt = SIMD3<Float>(cos(c.input.yaw), 0, sin(c.input.yaw))
    var mv = SIMD3<Float>(0, 0, 0)
    if keys.contains(13) { mv += f }; if keys.contains(1) { mv -= f }; if keys.contains(2) { mv += rgt }; if keys.contains(0) { mv -= rgt }
    if !walk { if keys.contains(49) { mv.y += 1 }; if keys.contains(8) { mv.y -= 1 } }
    if simd_length(mv) > 0 {
      var stepV = normalize(mv) * speed * dt
      if walk {   // 벽: 앞뒤좌우 질의가 0.35 m 안이면 그 방향 성분을 막음
        let pr = c.probe
        let dirs: [(SIMD3<Float>, Float)] = [(f, pr[1]), (-f, pr[2]), (rgt, pr[3]), (-rgt, pr[4])]
        for (d, dist) in dirs where dist > 0 && dist < 0.35 + simd_length(stepV) { let k = dot(stepV, d); if k > 0 { stepV -= d * k } }
      }
      pos += stepV; moved = true
    }
    if walk && c.probeOK {   // 12-03 '몸이 계속 떨어짐': 질의 결과가 없을 때는 중력 없음, 땅을 지나치면 땅에 내려놓음
      var target: Float? = nil
      if let gy = c.groundY {
        let t = gy + eyeH; target = t
        if pos.y < t + 0.02 && velY <= 0 { pos.y += min(t - pos.y, 0.5) * min(1, dt * 18); velY = 0; if keys.contains(49) { velY = 4.2 } }
        else { velY -= 9.81 * dt }
      } else { velY -= 9.81 * dt }
      velY = max(velY, -12)   // 끝 속도 제한
      if velY != 0 {
        var dy = velY * dt
        if let t = target, velY < 0, pos.y + dy < t { dy = t - pos.y; velY = 0 }
        pos.y += dy; moved = true
      }
      // 안전망: 걷는 면보다 2 m 넘게 내려가면 위로 되돌림 (타일 / 다리 아래로 빠진 경우)
      if let G = Campus.ground { let h = Campus.height(G, pos.x, pos.z); if pos.y < h - 2 { pos.y = h + eyeH + 0.3; velY = 0; log("땅 밑으로 빠짐 -> 땅 위로 되돌림") } }
    }
  }
}

final class Simulation {
  let fixedDt: Float = 1.0 / 60
  var acc: Float = 0, ticks = 0
  let player = PlayerController()
  var systems: [GameSystem] = []
  var prevPos = SIMD3<Float>(0, 0, 0)
  init() { systems = [player] }
  /// 실제 흐른 시간만큼 고정 틱을 돌리고 렌더용 (보간) 자리를 돌려줌. 질의 결과는 한 장 늦음 (렌더가 GPU 로 쏨)
  func advance(_ realDt: Float, _ c: inout SimContext) -> (pos: SIMD3<Float>, moved: Bool) {
    acc = min(acc + realDt, fixedDt * 8)   // 느린 장에 틱이 몰려 멈추지 않게 (최대 8 틱)
    player.moved = false
    var n = 0
    while acc >= fixedDt {
      prevPos = player.pos
      c.tick = ticks
      for s in systems { s.step(&c, fixedDt) }
      acc -= fixedDt; ticks += 1; n += 1
    }
    let a = acc / fixedDt
    return (n > 0 || player.moved ? simd_mix(prevPos, player.pos, SIMD3(repeating: a)) : player.pos, player.moved)
  }
}
