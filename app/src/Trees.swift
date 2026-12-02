// 나무 생성기 (엔진 안, 외부 프로그램 없음). Weber & Penn 1995 식 재귀 가지 + 진짜 잎 형상 (불투명 삼각형, 하드웨어 광선 추적이라 알파 시험 없음).
// 자리 / 키 / 수관: data/trees.json (사이트 trees.json 사본, 맵 틀, 근거는 각 항목 src).
// 수종: 넓은잎 (종 모름, findings: VR 2048 에서 잎 모양 안 보임), 소나무 (sp=pine, 247 그루).
// 잎 색: 드론 B24 먼 나무 R/G 0.53, B/G 0.33 (findings general.md 11-06, 새 사진이 이김), 잎 반사율 녹색 약 0.12 (문헌 범위 0.08~0.15, 어림).
import Foundation
import simd

struct SplitMix { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
  mutating func f() -> Float { Float(next() >> 40) / Float(1 << 24) }
  mutating func r(_ a: Float, _ b: Float) -> Float { a + (b - a) * f() } }

func p_kind(_ k: TreeKind) -> String { "\(k)" }
enum TreeKind { case broad, pine, conic, maple, bansong, gpine }   // 11-20: maple = 단풍 (낮게 갈라진 여러 줄기, 넓고 납작한 층 수관), bansong = 반송 (밑에서 여러 줄기, 우산 꼴 빽빽한 솔잎 돔), gpine = 다듬은 정원 소나무 (휜 줄기 + 납작한 솔잎 구름 판)   // conic = 원뿔꼴 침엽수 (메타세쿼이아 쪽, 곧은 줄기 + 짧은 수평 가지 + 깃털 잎)

final class TreeGen {
  static var density: Float = 1   // 12-03: 잎 / 솔잎 밀도 (GPU 메모리 작은 기기 = 0.5, 잎 하나를 키워 잎 넓이는 그대로). main 이 정함
  var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32]()
  var barkEnd = 0   // 색인 수 (앞 = 껍질, 뒤 = 잎)
  var leaves = 0
  var rng: SplitMix
  let kind: TreeKind
  // 정규화된 나무: 키 H, 수관 반지름 R, 수관 밑 높이 Y1
  let H: Float, R: Float, Y1: Float
  var leafI = [UInt32]()
  init(kind: TreeKind, seed: UInt64, H: Float, R: Float, Y1: Float) { self.kind = kind; rng = SplitMix(s: seed); self.H = H; self.R = R; self.Y1 = Y1 }

  // 수관 타원체 안까지 거리 (o 에서 d 방향). o 가 밖이면 0
  func envelope(_ o: SIMD3<Float>, _ d: SIMD3<Float>) -> Float {
    if kind == .conic {   // 둥근 원뿔: 높이 y 의 반지름 = R ((H - y) / (H - Y1))^0.7, 밑은 Y1 - 0.5 까지
      func inside(_ q: SIMD3<Float>) -> Bool { q.y > Y1 - 0.5 && q.y < H && length(SIMD2(q.x, q.z)) < R * pow(min(1, max(0, (H - q.y) / (H - Y1))), 0.5) }
      if !inside(o) { return 0 }
      var t: Float = 0; while t < 2 * R + H && inside(o + d * (t + 0.05)) { t += 0.05 }
      return t
    }
    let cy = kind == .bansong ? H * 0.42 : Y1 + (H - Y1) * (kind == .maple ? 0.5 : 0.45), ry = kind == .bansong ? H * 0.58 : (H - Y1) * (kind == .maple ? 0.5 : 0.56)
    let s = SIMD3<Float>(1 / R, 1 / ry, 1 / R)
    let oo = (o - SIMD3(0, cy, 0)) * s, dd = d * s
    let a = dot(dd, dd), b = dot(oo, dd), c = dot(oo, oo) - 1
    if c > 0 { return 0 }
    return (-b + sqrt(max(0, b * b - a * c))) / a
  }

  func frame(_ d: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
    let t = abs(d.y) < 0.95 ? normalize(cross(d, SIMD3(0, 1, 0))) : normalize(cross(d, SIMD3(1, 0, 0)))
    return (t, cross(t, d))
  }
  func rotate(_ v: SIMD3<Float>, axis: SIMD3<Float>, _ ang: Float) -> SIMD3<Float> { simd_quatf(angle: ang, axis: normalize(axis)).act(v) }

  // 관 (껍질): 길을 따라 고리, 굵기 테이퍼
  func tube(_ path: [SIMD3<Float>], _ radii: [Float], sides: Int, bark: SIMD3<Float>) {
    guard path.count >= 2 else { return }
    let base = UInt32(P.count)
    var (t, _) = frame(normalize(path[1] - path[0]))
    for k in 0..<path.count {
      let d = normalize(k + 1 < path.count ? path[k + 1] - path[k] : path[k] - path[k - 1])
      t = normalize(t - d * dot(t, d)); let b = cross(d, t)
      let shade = 0.85 + 0.3 * rng.f()
      for s in 0..<sides {
        let a = Float(s) / Float(sides) * 2 * .pi
        let n = t * cos(a) + b * sin(a)
        // 껍질 결: 작은 굵기 흔들림
        let rr = radii[k] * (1 + 0.06 * sin(a * 3 + Float(k) * 1.7))
        P.append(path[k] + n * rr); N.append(n); C.append(packColor(bark * shade))
      }
    }
    for k in 0..<(path.count - 1) { for s in 0..<sides {
      let a = base + UInt32(k * sides + s), b2 = base + UInt32(k * sides + (s + 1) % sides), c = a + UInt32(sides), d = b2 + UInt32(sides)
      I += [a, c, b2, b2, c, d] } }
  }

  // 넓은잎 잎 하나: 잎자루 끝 p, 잎 축 a, 길이 L, 폭 W. 5 꼭짓점 4 삼각형 (가운데 잎맥 접힘)
  func leaf(_ p: SIMD3<Float>, axis a0: SIMD3<Float>, L L0: Float, W W0: Float, col: SIMD3<Float>) {
    let dn = TreeGen.density; if dn < 1 && rng.f() > dn { return }
    let ks: Float = dn < 1 ? 1 / dn.squareRoot() : 1, L = L0 * ks, W = W0 * ks
    // 잎 면 법선: 위쪽 기울기 (planophile 평균 약 27°) + 무작위
    let tilt = rng.r(0, 0.95)   // rad, 0 = 수평
    var a = a0; a.y = a.y * 0.35; a = normalize(a + SIMD3(rng.r(-0.3, 0.3), 0, rng.r(-0.3, 0.3)))
    let side = normalize(cross(a, SIMD3(0, 1, 0)))
    var n = normalize(rotate(SIMD3(0, 1, 0), axis: a, rng.r(-tilt, tilt)))
    n = normalize(n - a * dot(n, a))
    let w = normalize(cross(n, a)); _ = side
    let base = UInt32(P.count)
    let mid = p + a * (L * 0.45) + n * (W * 0.12)
    let v: [SIMD3<Float>] = [p, p + a * (L * 0.4) - w * (W * 0.5), p + a * L, p + a * (L * 0.4) + w * (W * 0.5), mid]
    let ns: [SIMD3<Float>] = [n, normalize(n + w * 0.35), n, normalize(n - w * 0.35), n]
    let c = packColor(col)
    for k in 0..<5 { P.append(v[k]); N.append(ns[k]); C.append(c) }
    leafI += [base, base + 1, base + 4, base + 4, base + 1, base + 2, base, base + 4, base + 3, base + 4, base + 2, base + 3]
    leaves += 1
  }

  // 솔잎 뭉치 (반송 / 정원 소나무 판, 11-20): 바늘 하나하나는 멀리서 화소보다 가늘어 빈 가지로 보였음 ->
  //  바늘 여러 개가 겹친 띠 (폭 w, 길이 len) 를 부채꼴로 n 장. 정규화 키 10 m 원형 기준 값, 세우면 0.3~0.6 배 (어림)
  func tuft(_ p: SIMD3<Float>, _ d: SIMD3<Float>, count c0: Int, len: Float, w w0: Float, col: SIMD3<Float>) {
    let count = TreeGen.density < 1 ? max(1, Int(Float(c0) * TreeGen.density)) : c0, w = w0 / min(1, TreeGen.density)
    let (t, b) = frame(d)
    for _ in 0..<count {
      let a = rng.r(0, 2 * .pi), spread = rng.r(0.2, 0.9)
      let dir = normalize(d + (t * cos(a) + b * sin(a)) * spread)
      let side = normalize(cross(dir, t * sin(a) - b * cos(a))) * (w * 0.5)
      let nn = normalize(cross(side, dir)).y < 0 ? -normalize(cross(side, dir)) : normalize(cross(side, dir))
      let l = len * rng.r(0.75, 1.15), o = p - dir * l * 0.15
      let cc = packColor(col * rng.r(0.8, 1.2)), ct = packColor(col * rng.r(1.0, 1.35))
      let base = UInt32(P.count)
      let mid: SIMD3<Float> = o + dir * (l * 0.55), tip: SIMD3<Float> = o + dir * l, s4: SIMD3<Float> = side * 0.4
      let q0: SIMD3<Float> = o - s4, q1: SIMD3<Float> = o + s4, q2: SIMD3<Float> = mid + side, q3: SIMD3<Float> = mid - side
      P.append(q0); P.append(q1); P.append(q2); P.append(q3); P.append(tip)
      for _ in 0..<5 { N.append(nn) }
      C.append(cc); C.append(cc); C.append(ct); C.append(ct); C.append(ct)
      leafI += [base, base + 1, base + 2, base, base + 2, base + 3, base + 3, base + 2, base + 4]
      leaves += 1
    }
  }

  // 솔잎 다발: 가지 끝 p 에서 방향 d 로 바늘 n 개 (얇은 삼각형)
  func needles(_ p: SIMD3<Float>, _ d: SIMD3<Float>, count c0: Int, len: Float, col: SIMD3<Float>) {
    let count = TreeGen.density < 1 ? max(1, Int(Float(c0) * TreeGen.density)) : c0, wk: Float = 1 / min(1, TreeGen.density)
    let (t, b) = frame(d)
    for _ in 0..<count {
      let a = rng.r(0, 2 * .pi), spread = rng.r(0.3, 1.2)
      let dir = normalize(d + (t * cos(a) + b * sin(a)) * spread + SIMD3(0, 0.25, 0))
      let base = UInt32(P.count), off = p + d * rng.r(-0.12, 0.02)
      let side = normalize(cross(dir, t * sin(a) - b * cos(a))) * 0.0013 * wk
      let nn = normalize(cross(dir, side))
      let cc = packColor(col * rng.r(0.8, 1.15))
      P += [off - side, off + side, off + dir * len * rng.r(0.8, 1.1)]; N += [nn, nn, nn]; C += [cc, cc, cc]
      leafI += [base, base + 1, base + 2]
    }
    leaves += count
  }

  func branch(_ o: SIMD3<Float>, _ d0: SIMD3<Float>, len: Float, r0: Float, level: Int, maxLevel: Int, bark: SIMD3<Float>, leafCol: SIMD3<Float>) {
    let segLen: Float = [0.5, 0.35, 0.18, 0.08, 0.05][min(level, 4)]
    let nseg = max(2, Int(len / segLen))
    var path = [o], radii = [r0], d = d0, p = o
    let up = SIMD3<Float>(0, 1, 0)
    let wig: Float = [0.04, 0.10, 0.16, 0.22, 0.25][min(level, 4)]
    let photo: Float = kind == .pine ? [0, 0.01, -0.02, 0, 0][min(level, 4)] : [0.02, 0.05, 0.03, 0.02, 0][min(level, 4)]
    for k in 1...nseg {
      d = normalize(d + SIMD3(rng.r(-wig, wig), rng.r(-wig, wig) * 0.5, rng.r(-wig, wig)) + up * photo)
      p += d * (len / Float(nseg)); path.append(p)
      radii.append(max(0.0015, r0 * (1 - 0.75 * Float(k) / Float(nseg))))
    }
    let sides = [12, 8, 6, 4, 3][min(level, 4)]
    tube(path, radii, sides: sides, bark: bark * (level >= 2 ? 1.08 : 1.0))
    if level >= maxLevel {
      // 잔가지에 잎
      if kind == .conic {
        // 깃털 잎 다발: 잔가지를 따라 2.5 cm 마다 양옆으로 번갈아 다발 판 하나 (길이 12~16 cm, 폭 4.5 cm, 원형 키 10 m 기준 = 세우면 약 2 배).
        //  다발 = 잎 두 줄을 한 장으로 본 것 (멀리서 보는 둑 위 나무, 가까이 보는 일은 드묾 — 어림). 다발마다 비스듬한 둘째 판으로 두께
        //  원형당 잎 넓이 약 100 m² (양옆, 가지 18) (원뿔 겉넓이 약 63 m² 의 2/3, 겹 포함 — 어림. 첫 판 낱잎 7.7 m² 는 빈 가지로 보였음, 짝 r20)
        let n = max(2, Int(len / 0.025))
        for k in 0..<n {
          let t = 0.08 + 0.92 * Float(k) / Float(n)
          let i = min(path.count - 2, Int(t * Float(path.count - 1)))
          let q = path[i] + (path[i + 1] - path[i]) * rng.f()
          let dd = normalize(path[i + 1] - path[i])
          let (ft, _) = frame(dd)
          for side: Float in [1, -1] {
            let sh = normalize(dd * 0.5 + ft * side * 0.85 + SIMD3(0, rng.r(-0.15, 0.25), 0))
            let sl = rng.r(0.12, 0.17), v0 = rng.r(0.8, 1.2)
            leaf(q, axis: sh, L: sl, W: 0.06, col: leafCol * v0)
            leaf(q + sh * 0.01, axis: normalize(sh + SIMD3(0, 0.35, 0)), L: sl * 0.8, W: 0.05, col: leafCol * v0 * 1.1)
          }
        }
      } else if kind == .broad || kind == .maple {
        // 잔가지를 따라 6 cm 마다 새순 하나, 새순마다 잎 5~7 장 (엽면적 지수 약 4 를 목표로, 어림)
        let n = max(2, Int(len / 0.06))
        for k in 0..<n {
          let t = 0.15 + 0.85 * Float(k) / Float(n)
          let i = min(path.count - 2, Int(t * Float(path.count - 1)))
          let q = path[i] + (path[i + 1] - path[i]) * rng.f()
          let dd = normalize(path[i + 1] - path[i])
          let (ft, fb) = frame(dd)
          let sa = rng.r(0, 2 * .pi)
          let shoot = normalize(dd * 0.6 + (ft * cos(sa) + fb * sin(sa)) * 0.8)
          let sl = rng.r(0.04, 0.10)
          let v0 = rng.r(0.85, 1.15)
          let nl = Int(rng.r(5, 8))
          for j in 0..<nl {
            let a = sa + Float(j) * 2.4 + rng.r(-0.3, 0.3)
            let q2 = q + shoot * (sl * Float(j + 1) / Float(nl))
            let ax = normalize(shoot * 0.45 + (ft * cos(a) + fb * sin(a)))
            let v = v0 * rng.r(0.9, 1.1), hue = rng.r(-0.05, 0.05)
            leaf(q2, axis: ax, L: rng.r(0.07, 0.11), W: rng.r(0.035, 0.05), col: leafCol * v * SIMD3(1 + hue, 1, 1 - hue * 2))
          }
        }
      } else {
        // 가지 끝과 가지를 따라 15 cm 마다 솔잎 다발
        // 솔잎 다발 (소나무 바늘 2 개씩 8~14 cm, 가지 끝에 수백 개가 뭉침): 끝 큰 다발 + 8 cm 마다 다발
        // 11-22 (짝 r51 c210, pano11742 적송): 사진 수관은 짙고 빽빽한 덩이 (하늘이 거의 안 비침), 렌더는 가지가 드러나 비침 -> 잔가지 다발 간격 8 -> 5 cm, 다발 바늘 90 -> 130,
        //  길이 0.08~0.12 -> 0.11~0.16 (여러 해 솔잎이 겹친 새순 솔 길이 어림), 끝 다발 170 -> 220
        needles(p, normalize(d + SIMD3(0, 0.4, 0)), count: 220, len: rng.r(0.12, 0.16), col: leafCol)
        var tt: Float = 0.3
        while tt < 0.97 { let i = min(path.count - 1, Int(tt * Float(path.count - 1))); needles(path[i], normalize(d + SIMD3(rng.r(-0.4, 0.4), 0.5, rng.r(-0.4, 0.4))), count: 130, len: rng.r(0.11, 0.16), col: leafCol); tt += 0.05 / max(len, 0.2) }
      }
      return
    }
    // 자식 가지
    let nChild: Int, down: (Float, Float), lenR: Float, start: Float
    if kind == .conic {
      nChild = [0, 18, 0, 0][level]; down = [(0, 0), (0.95, 0.4), (0, 0), (0, 0)][level]
      lenR = [0, 0.4, 0, 0][level]; start = [0, 0.15, 0, 0][level]
    } else if kind == .broad || kind == .maple {
      nChild = [0, 14, 12, 9][level]; down = [(0, 0), (0.45, 0.25), (0.75, 0.3), (0.8, 0.35)][level]
      lenR = [0, 0.45, 0.42, 0.45][level]; start = [0, 0.15, 0.1, 0.1][level]
    } else {
      nChild = [0, 10, 8, 6][level]; down = [(0, 0), (0.9, 0.3), (0.7, 0.4), (0.6, 0.4)][level]
      lenR = [0, 0.45, 0.5, 0.45][level]; start = [0, 0.1, 0.15, 0.2][level]
    }
    var az = rng.r(0, 2 * .pi)
    for c in 0..<nChild {
      let t = start + (1 - start) * (Float(c) + rng.f()) / Float(nChild)
      let i = min(path.count - 2, Int(t * Float(path.count - 1)))
      let q = path[i], pd = normalize(path[i + 1] - path[i])
      az += 2.399 + rng.r(-0.3, 0.3)   // 황금각
      let (ft, fb) = frame(pd)
      let side = ft * cos(az) + fb * sin(az)
      let ang = down.0 + rng.r(-down.1, down.1)
      var cd = normalize(pd * cos(ang) + side * sin(ang))
      if (kind == .pine || kind == .conic) && level == 1 { cd = normalize(SIMD3(cd.x, cd.y * 0.3 - 0.05, cd.z)) }
      var cl = len * lenR * (1.15 - 0.6 * t) * rng.r(0.75, 1.2)
      let env = envelope(q, cd); cl = min(cl, max(env, len * 0.08))
      if cl < 0.05 { continue }
      branch(q, cd, len: cl, r0: radii[i] * 0.55, level: level + 1, maxLevel: maxLevel, bark: bark, leafCol: leafCol)
    }
  }

  // 공간 식민화 (Runions, Lane, Prusinkiewicz 2007): 수관 타원체 안 끌개 점으로 가지가 자라 수관을 채움
  func generateSC(bark: SIMD3<Float>, leafCol: SIMD3<Float>) {
    let cy = Y1 + (H - Y1) * (kind == .maple ? 0.5 : 0.45), ry = (H - Y1) * (kind == .maple ? 0.5 : 0.56)   // envelope 와 같은 타원체
    var att = [SIMD3<Float>]()
    // 수관 = 큰 가지 끝 잎 덩이 (둥치) 의 합. 11-20 짝 r49 (연못 정원 pano11838):
    //  옛 판 (둥치 4~7, 가운데 몰림) 은 둥치 사이가 비어 하늘 구멍 + 아래가 빈 막대사탕 꼴 (c0),
    //  큰 타원체를 고르게 채우면 매끈한 공 나무 (c1, c2) → 둥치 9~13 개를 수관 겉 가까이 (중심 0.45~0.8 R), 아래까지 (높이 -0.75~0.5) 흩고 가운데 큰 둥치 하나.
    //  둥치 안은 겉쪽이 더 빽빽 (잎은 바깥에 몰림), 둥치 사이 틈은 그늘진 속으로 보임
    var lobes = [(SIMD3<Float>, SIMD3<Float>)]()
    let nl = Int(rng.r(9, 14)); var la = rng.r(0, 2 * .pi)
    for _ in 0..<nl {
      la += 2.399 + rng.r(-0.4, 0.4)
      let rr = rng.r(0.45, 0.8), hy = rng.r(-0.75, 0.5)
      let c = SIMD3<Float>(cos(la) * R * rr, cy + hy * ry, sin(la) * R * rr)
      let e = rng.r(0.4, 0.6)
      lobes.append((c, SIMD3<Float>(R * e, ry * e * rng.r(0.75, 1.0), R * e)))
    }
    lobes.append((SIMD3(0, cy + ry * 0.05, 0), SIMD3(R * 0.62, ry * 0.7, R * 0.62)))
    let nA = 9000
    var tries = 0
    while att.count < nA && tries < nA * 40 {
      tries += 1
      let L = lobes[Int(rng.next() % UInt64(lobes.count))]
      let v = SIMD3<Float>(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1)); let l = length(v); if l > 1 || l < 0.05 { continue }
      if rng.f() > 0.25 + 0.75 * l * l { continue }   // 둥치 겉쪽이 빽빽
      let q = L.0 + v * L.1
      if envelope(q, SIMD3(0, 1, 0)) <= 0 { continue }
      att.append(q)
    }
    var np = [SIMD3<Float>](), par = [Int]()
    // 줄기
    var p = SIMD3<Float>(0, -0.3, 0); np.append(p); par.append(-1)
    let step: Float = 0.16
    var d = normalize(SIMD3(rng.r(-0.05, 0.05), 1, rng.r(-0.05, 0.05)))
    let di: Float = 1.1, dk: Float = 0.28
    // 줄기: 수관 밑까지, 그 뒤 끌개 점이 영향 거리 안에 들 때까지 더 자람 (안 그러면 넓은 수관에서 성장이 멈춤)
    while p.y < H * 0.9 {
      d = normalize(d + SIMD3(rng.r(-0.03, 0.03), 0, rng.r(-0.03, 0.03))); p += d * step; np.append(p); par.append(np.count - 2)
      if p.y >= Y1 { break }
    }
    // 수관 밑에서 큰 가지 3~5 개가 비스듬히 갈라짐 (넓게 퍼진 활엽수 꼴; 사진 pano11739 등 줄기가 2~3 m 에서 갈라짐)
    let fork = np.count - 1
    let nl0 = kind == .maple ? Int(rng.r(3, 5)) : Int(rng.r(3, 6)); var az0 = rng.r(0, 2 * .pi)
    for _ in 0..<nl0 {
      az0 += 2 * .pi / Float(nl0) + rng.r(-0.3, 0.3)
      let lean = kind == .maple ? rng.r(0.75, 1.15) : rng.r(0.6, 0.95)   // 단풍: 낮게 갈라진 줄기가 옆으로 많이 누움 (층진 넓은 수관)
      var q = np[fork], dd = normalize(SIMD3(cos(az0) * sin(lean), cos(lean), sin(az0) * sin(lean))), prev = fork
      let L = rng.r(0.25, 0.45) * min(R, H - Y1)
      for _ in 0..<max(2, Int(L / step)) { dd = normalize(dd + SIMD3(rng.r(-0.05, 0.05), 0.02, rng.r(-0.05, 0.05))); q += dd * step; np.append(q); par.append(prev); prev = np.count - 1 }
    }
    let cell = di
    func key(_ q: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32(floor(q.x / cell)), Int32(floor(q.y / cell)), Int32(floor(q.z / cell))) }
    var grid = [SIMD3<Int32>: [Int]]()
    for i in 0..<np.count { grid[key(np[i]), default: []].append(i) }
    var alive = [Bool](repeating: true, count: att.count)
    for _ in 0..<300 {
      var acc = [Int: SIMD3<Float>](), cnt = [Int: Int]()
      var any = false
      for (ai, a) in att.enumerated() where alive[ai] {
        let k = key(a); var best = -1; var bd = di * di
        for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
          if let L = grid[k &+ SIMD3(Int32(dx), Int32(dy), Int32(dz))] { for i in L { let dd = length_squared(np[i] - a); if dd < bd { bd = dd; best = i } } } } } }
        if best < 0 { continue }
        if bd < dk * dk { alive[ai] = false; continue }
        acc[best, default: .zero] += normalize(a - np[best]); cnt[best, default: 0] += 1; any = true
      }
      if !any { break }
      for (i, v) in acc {
        let g = normalize(normalize(v) + SIMD3(0, np[i].y > cy ? 0.12 : -0.04, 0) + SIMD3(rng.r(-0.08, 0.08), rng.r(-0.08, 0.08), rng.r(-0.08, 0.08)))
        let q = np[i] + g * step
        np.append(q); par.append(i); grid[key(q), default: []].append(np.count - 1)
      }
    }
    // 파이프 모형 굵기 (끝 4 mm, 지수 2.5)
    let n = np.count
    var kids = [[Int]](repeating: [], count: n)
    for i in 1..<n where par[i] >= 0 { kids[par[i]].append(i) }
    var rad = [Float](repeating: 0.004, count: n)
    for i in stride(from: n - 1, through: 0, by: -1) {
      if kids[i].isEmpty { rad[i] = 0.005 } else { var s: Float = 0; for c in kids[i] { s += pow(rad[c], 2.5) }; rad[i] = pow(s, 1 / 2.5) }
    }
    let trunkScale = (H * 0.022) / max(rad[0], 1e-3)
    for i in 0..<n { rad[i] = max(0.004, rad[i] * min(1.6, trunkScale)) }
    // 사슬로 관 만들기: 가지 시작점마다 가장 굵은 자식을 따라 이어감
    var stack = [0]
    while let s0 = stack.popLast() {
      var chain = [s0]; var cur = s0
      if par[s0] >= 0 { chain.insert(par[s0], at: 0) }
      while true {
        let ks = kids[cur]; if ks.isEmpty { break }
        let main = ks.max(by: { rad[$0] < rad[$1] })!
        for k in ks where k != main { stack.append(k) }
        chain.append(main); cur = main
      }
      let pts = chain.map { np[$0] }, rs = chain.map { rad[$0] }
      let sides = rs[0] > 0.08 ? 12 : rs[0] > 0.03 ? 8 : rs[0] > 0.012 ? 5 : 3
      tube(pts, rs, sides: sides, bark: bark * (rs[0] < 0.02 ? 1.1 : 1.0))
    }
    // 잎: 가는 마디 (굵기 < 1.6 cm) 마다 새순 몇 개, 새순마다 잎 5~8 장.
    //  11-18 짝 r22 (pano11739 큰 나무): 새순 끝 5 / 중간 3 은 사진 (빈틈 거의 없는 짙은 수관) 보다 성겨 8 / 5 로 (어림)
    for i in 0..<n where rad[i] < 0.013 && par[i] >= 0 {
      let dd = normalize(np[i] - np[par[i]])
      let (ft, fb) = frame(dd)
      let ns = kids[i].isEmpty ? 8 : 5
      for _ in 0..<ns {
        let sa = rng.r(0, 2 * .pi)
        let shoot = normalize(dd * 0.5 + (ft * cos(sa) + fb * sin(sa)) * 0.9)
        let q = np[i] + (np[par[i]] - np[i]) * rng.f()
        let sl = rng.r(0.06, 0.16), v0 = rng.r(0.85, 1.15)
        let nl = Int(rng.r(5, 9))
        for j in 0..<nl {
          let a = sa + Float(j) * 2.4 + rng.r(-0.3, 0.3)
          let q2 = q + shoot * (sl * Float(j + 1) / Float(nl))
          let ax = normalize(shoot * 0.4 + (ft * cos(a) + fb * sin(a)))
          let v = v0 * rng.r(0.9, 1.1), hue = rng.r(-0.05, 0.05)
          leaf(q2, axis: ax, L: rng.r(0.07, 0.11), W: rng.r(0.035, 0.05), col: leafCol * v * SIMD3(1 + hue, 1, 1 - hue * 2))
        }
      }
    }
  }

  // 원뿔꼴 침엽수: 곧은 줄기 끝까지, Y1 위로 18 cm 마다 수평 가지 (길이 = 원뿔 반지름), 가지마다 잔가지 + 깃털 잎 (두 줄 작은 잎).
  //  메타세쿼이아 (문헌: 곧은 원뿔 수관, 잎 1~2 cm 깃꼴 두 줄) 쪽 어림. 잎색 짙은 초록 (사진 az143 그늘 쪽 어림)
  func generateConic() {
    let bark = SIMD3<Float>(0.17, 0.11, 0.08), leafCol = SIMD3<Float>(0.048, 0.098, 0.032)   // 짝 r30 (드론 B24_001335): 0.034/0.066/0.028 은 짙은 가문비로 보였음, 메타세쿼이아 밝은 초록 쪽 (어림)
    let trunkR = H * 0.02
    var path = [SIMD3<Float>(0, -0.3, 0)], radii: [Float] = [trunkR * 1.2]
    let n = max(6, Int(H / 0.4))
    for k in 1...n { let t = Float(k) / Float(n); path.append(SIMD3(rng.r(-0.02, 0.02), -0.3 + (H + 0.3) * t, rng.r(-0.02, 0.02))); radii.append(max(0.01, trunkR * (1.1 - t))) }
    tube(path, radii, sides: 12, bark: bark)
    var az = rng.r(0, 2 * .pi), y = Y1
    while y < H * 0.97 {
      az += 2.399 + rng.r(-0.3, 0.3)
      let up = rng.r(-0.05, 0.25)
      let cd = normalize(SIMD3(cos(az), up, sin(az)))
      let o = SIMD3<Float>(0, y, 0)
      let L = max(0.25, min(R * pow(min(1, (H - y) / (H - Y1)), 0.5) * rng.r(0.8, 1.05), envelope(o, cd) + 0.1))
      branch(o, cd, len: L, r0: max(0.008, trunkR * (1.1 - y / H) * 0.4), level: 1, maxLevel: 2, bark: bark * 1.1, leafCol: leafCol)
      y += rng.r(0.10, 0.18)
    }
  }


  // 반송 (Pinus densiflora f. multicaulis): 밑동에서 줄기 6~9 개가 부채꼴로 갈라져 우산 꼴 돔. 돔 겉을 솔잎 덩이가 빽빽이 덮음 (안은 빈 줄기).
  //  사진: VR pano11869 f0 (R&D 앞), pano11838 f0 / f2 (연못 둘레) - 납작한 돔, 짙은 청록, 덩이 사이 그늘 틈 (어림)
  func generateBansong() {
    let bark = SIMD3<Float>(0.17, 0.10, 0.07), leafCol = SIMD3<Float>(0.026, 0.056, 0.032)   // 붉은 껍질 (적송 계열), 짙은 청록 솔잎 (어림)
    let ns = Int(rng.r(6, 10))
    var tips = [SIMD3<Float>]()
    var az = rng.r(0, 2 * .pi)
    for _ in 0..<ns {
      az += 2 * .pi / Float(ns) + rng.r(-0.35, 0.35)
      let lean = rng.r(0.35, 0.85)
      var d = normalize(SIMD3(cos(az) * sin(lean), cos(lean), sin(az) * sin(lean)))
      var p = SIMD3<Float>(rng.r(-0.15, 0.15), -0.3, rng.r(-0.15, 0.15))
      var path = [p], radii: [Float] = [H * 0.016]
      let L = H * rng.r(0.55, 0.75), n = 10
      for k in 1...n {
        d = normalize(d + SIMD3(rng.r(-0.08, 0.08), rng.r(-0.02, 0.05), rng.r(-0.08, 0.08)))
        p += d * (L / Float(n)); path.append(p); radii.append(H * 0.016 * (1 - 0.7 * Float(k) / Float(n)))
        if envelope(p, d) < 0.4 { break }
      }
      tube(path, radii, sides: 8, bark: bark)
      tips += path.suffix(path.count / 2)
    }
    // 돔 겉 솔잎 덩이: 겉에 고루 (위쪽 반구 + 아래 테), 가장 가까운 줄기 점에서 가는 가지로 이음
    let cy = H * 0.42, ry = H * 0.58
    var pads = [SIMD3<Float>]()
    var tries = 0
    while pads.count < 480 && tries < 20000 {
      tries += 1
      let v = normalize(SIMD3(rng.r(-1, 1), rng.r(-0.45, 1), rng.r(-1, 1)))
      let sh = rng.r(0.88, 1.0); let q = SIMD3(v.x * R * sh, cy + v.y * ry * sh, v.z * R * sh)
      if q.y < H * 0.2 || q.y > H { continue }
      if pads.contains(where: { length($0 - q) < R * 0.095 }) { continue }
      pads.append(q)
    }
    for q in pads {
      let src = tips.min(by: { length_squared($0 - q) < length_squared($1 - q) }) ?? SIMD3(0, H * 0.4, 0)
      let dd = q - src; let l = length(dd)
      if l > 0.1 { tube([src, src + dd * 0.5 + SIMD3(0, l * 0.08, 0), q], [H * 0.006, H * 0.004, H * 0.0025], sides: 4, bark: bark * 1.1) }
      let out = normalize(SIMD3((q.x) / R, (q.y - cy) / ry * 1.3 + 0.35, (q.z) / R))
      let (t, b) = frame(out)
      let nb = Int(rng.r(7, 11))
      for _ in 0..<nb {
        let a = rng.r(0, 2 * .pi), rr = rng.r(0, R * 0.11)
        let o = q + (t * cos(a) + b * sin(a)) * rr + out * rng.r(-0.05, 0.12)
        tuft(o, normalize(out + (t * cos(a) + b * sin(a)) * 0.4), count: 40, len: rng.r(0.35, 0.5), w: 0.06, col: leafCol * rng.r(0.85, 1.15))
      }
    }
  }

  // 다듬은 정원 소나무 (조경 소나무): 휘어 기운 줄기, 층마다 수평 가지 끝에 납작한 솔잎 구름 판 (위가 볕, 밑은 그늘 틈), 꼭대기 큰 판.
  //  사진: VR pano11869 f0 (R&D 앞 화단 두 그루), pano11838 f2 / f3 (연못 남서), pano11835 f2 (로터리) - 판 4~8 개, 판 사이로 줄기가 보임 (어림)
  func generateGardenPine() {
    let barkLo = SIMD3<Float>(0.13, 0.10, 0.08), barkHi = SIMD3<Float>(0.30, 0.13, 0.07), leafCol = SIMD3<Float>(0.032, 0.070, 0.034)
    let la = rng.r(0, 2 * .pi), lean = rng.r(0.15, 0.4)
    var path = [SIMD3<Float>(0, -0.3, 0)], radii: [Float] = [H * 0.03]
    var p = path[0], d = normalize(SIMD3(cos(la) * lean, 1, sin(la) * lean))
    let n = 16
    for k in 1...n {
      let t = Float(k) / Float(n)
      // S 자: 처음은 기운 쪽, 위로 갈수록 되돌아와 꼭대기가 밑동 위쪽 (조경 소나무 꼴)
      d = normalize(d + SIMD3(-cos(la), 0, -sin(la)) * (t > 0.45 ? 0.07 : 0) + SIMD3(rng.r(-0.05, 0.05), 0, rng.r(-0.05, 0.05)))
      p += d * (H * 0.86 / Float(n)); path.append(p); radii.append(H * 0.03 * (1 - 0.75 * t))
    }
    tube(path, radii, sides: 12, bark: barkLo)
    // 구름 판: 층 Y1..H, 방위 엇갈림
    let np = Int(rng.r(7, 11))   // 11-22 짝 r51 f255 (pano11742 303 화단 정원 소나무): 판이 얇고 성글어 분재처럼 보였음, 사진은 두껍고 이어진 짙은 덩이 -> 판 수 / 크기 / 두께 / 다발 늘림 (어림)
    var az = rng.r(0, 2 * .pi)
    var padsC = [(SIMD3<Float>, Float)]()
    for k in 0..<np {
      let t = Float(k) / Float(max(1, np - 1))
      let y = Y1 + (H * 0.88 - Y1) * t
      let i = min(path.count - 1, max(1, Int(y / H * Float(path.count - 1))))
      let base = path[i]
      az += 2.2 + rng.r(-0.5, 0.5)
      let reach = (k == np - 1) ? 0 : R * rng.r(0.45, 0.85) * (1.1 - 0.5 * t)
      let c = base + SIMD3(cos(az) * reach, rng.r(0.0, 0.25) * reach, sin(az) * reach)
      let pr = (k == np - 1) ? R * 0.5 : R * rng.r(0.34, 0.5) * (1.15 - 0.4 * t)
      if reach > 0.2 { let m = (base + c) * 0.5 + SIMD3(0, reach * 0.12, 0); tube([base, m, c], [radii[i] * 0.55, radii[i] * 0.4, radii[i] * 0.25], sides: 6, bark: barkHi) }
      padsC.append((c, pr))
    }
    for (c, pr) in padsC {
      // 판 = 납작한 타원체 (두께 0.35) 윗면 / 옆 테에 솔잎 다발. 판 안 잔가지 몇 개
      for _ in 0..<5 { let a = rng.r(0, 2 * .pi); let e = c + SIMD3(cos(a), 0, sin(a)) * pr * rng.r(0.5, 0.9); tube([c, e], [H * 0.004, H * 0.002], sides: 3, bark: barkHi) }
      let nb = Int(40 + pr * pr * 50)
      for _ in 0..<nb {
        let a = rng.r(0, 2 * .pi), rr = pr * sqrt(rng.f())
        let edge = rr / pr
        let o = c + SIMD3(cos(a) * rr, pr * 0.42 * sqrt(max(0, 1 - edge * edge)) * rng.r(0.35, 1.0), sin(a) * rr)
        let out = normalize(SIMD3(cos(a) * edge * 0.8, 1.0, sin(a) * edge * 0.8))
        tuft(o, out, count: 36, len: rng.r(0.35, 0.5), w: 0.06, col: leafCol * rng.r(0.85, 1.15))
      }
    }
  }

  func generate() {
    if kind == .conic { generateConic(); barkEnd = I.count; I += leafI; return }
    if kind == .bansong { generateBansong(); barkEnd = I.count; I += leafI; return }
    if kind == .gpine { generateGardenPine(); barkEnd = I.count; I += leafI; return }
    if kind == .maple { generateSC(bark: SIMD3(0.13, 0.115, 0.10), leafCol: SIMD3(0.105, 0.122, 0.054)); barkEnd = I.count; I += leafI; return }   // 단풍: 회갈색 매끈한 껍질, 잎은 밝은 연두 (어림, VR pano16343 f1 / 11838 f2 의 단풍 잎). 잎색은 아래 넓은잎 주석 (11-20 짝 r49)
    let bark: SIMD3<Float> = kind == .pine ? SIMD3(0.15, 0.10, 0.075) : SIMD3(0.16, 0.14, 0.12)
    // 잎 선형 알베도: G 0.12, R/G 0.53, B/G 0.33 (드론 B 2025) — 솔잎은 더 어둡고 푸름 (어림)
    let leafCol: SIMD3<Float> = kind == .pine ? SIMD3(0.035, 0.075, 0.035) : SIMD3(0.096, 0.113, 0.054)   // 11-20 짝 r49 (pano11838 az90/270, 계단 회색으로 사진 화이트밸런스 확인 b/g 7 % 따뜻함): 사진 수관 sRGB r/g 0.92 b/g 0.55 (올리브), 렌더 (0.064/0.12/0.040) 0.62/0.33 (짙은 초록, 잎 사이 여러 번 튐에 파랑이 빠짐) → 알베도 r, b 올림 (재서 맞춤)
    let trunkR = H * 0.022
    if kind == .broad {
      generateSC(bark: bark, leafCol: leafCol)
    } else {
      // 소나무: 기운 줄기, 위쪽 1/3 에 수평 가지, 솔잎 다발
      let lean = rng.r(0.0, 0.18), la = rng.r(0, 2 * .pi)
      var path = [SIMD3<Float>(0, -0.3, 0)], radii: [Float] = [trunkR * 1.1]
      var p = SIMD3<Float>(0, -0.3, 0), d = normalize(SIMD3(cos(la) * lean, 1, sin(la) * lean))
      let n = max(4, Int(H / 0.5))
      for k in 1...n { d = normalize(d + SIMD3(rng.r(-0.06, 0.06), 0, rng.r(-0.06, 0.06))); p += d * (H * 0.95 / Float(n)); path.append(p); radii.append(trunkR * (1.05 - 0.8 * Float(k) / Float(n))) }
      tube(path, radii, sides: 12, bark: bark)
      let nb = Int(rng.r(18, 28))
      for b in 0..<nb {
        let t = (Y1 / H) + (1 - Y1 / H) * (Float(b) + rng.f()) / Float(nb)
        let i = min(path.count - 2, Int(t * Float(path.count - 1)))
        let a = rng.r(0, 2 * .pi)
        let cd = normalize(SIMD3(cos(a), rng.r(-0.15, 0.35), sin(a)))
        let L = min(R * rng.r(0.8, 1.2) * (1.3 - 0.6 * t), max(envelope(path[i], cd), 0.6))
        branch(path[i], cd, len: L, r0: radii[i] * 0.45, level: 1, maxLevel: 3, bark: bark * 1.2, leafCol: leafCol)
      }
    }
    barkEnd = I.count
    I += leafI
  }
}

// 나무 원형을 만들어 trees.json 자리에 인스턴스로 세움
enum Forest {
  static func add(_ B: MeshBuilder, origin: SIMD2<Float>, path: URL, limit: Int = .max) throws {
    let t0 = Date()
    guard let J = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any], var T = J["trees"] as? [[String: Any]] else { return }
    if let G = Campus.ground { T += BankWall.extraTrees(G) }   // 사진으로 더한 나무 (data/bank_wall.json)
    // S-Map 수관 채우기 + Z12 잰 수관 (data/trees_extra.json, tools/canopy_fill.py): h (땅 위 키) 또는 top (해발)
    if let G = Campus.ground, let ed = try? Data(contentsOf: path.deletingLastPathComponent().appendingPathComponent("trees_extra.json")), let EJ = try? JSONSerialization.jsonObject(with: ed) as? [String: Any], let ET = EJ["trees"] as? [[String: Any]] {
      for e in ET {
        guard let x = e["x"] as? Double, let z = e["z"] as? Double else { continue }
        if let tm = CampusGround.topMat(Float(x), Float(z)), ["stripe", "paving", "asphalt", "granite", "brick", "court", "turf", "kerb", "mark", "stair", "deck", "water"].contains(where: { tm.contains($0) }) { continue }   // 단단한 바닥 / 운동장 위는 뺌
        let y0 = Double(Campus.height(G, Float(x), Float(z))) - 0.1
        let top = (e["top"] as? Double) ?? (y0 + (e["h"] as? Double ?? 10))
        if top - y0 < 2 { continue }
        var t: [String: Any] = ["x": x, "z": z, "y0": y0, "top": top, "cr": e["cr"] as? Double ?? 3]
        if let sp = e["sp"] as? String { t["sp"] = sp }
        T.append(t)
      }
    }
    // 사진으로 고친 수종 / 크기 (data/tree_fix.json)
    if let fd = try? Data(contentsOf: path.deletingLastPathComponent().appendingPathComponent("tree_fix.json")), let FJ = try? JSONSerialization.jsonObject(with: fd) as? [String: Any], let FX = FJ["fix"] as? [[String: Any]] {
      for f in FX {
        guard let fx = f["x"] as? Double, let fz = f["z"] as? Double else { continue }
        if f["add"] as? Bool == true, let y0 = f["y0"] as? Double, let h = f["h"] as? Double {
          var t: [String: Any] = ["x": fx, "z": fz, "y0": y0, "top": y0 + h, "cr": f["cr"] as? Double ?? 3.0]
          if let sp = f["sp"] as? String, sp != "broad" { t["sp"] = sp }
          T.append(t); continue
        }
        for k in T.indices {
          guard let x = T[k]["x"] as? Double, let z = T[k]["z"] as? Double, hypot(x - fx, z - fz) < 0.6, var y0 = T[k]["y0"] as? Double else { continue }
          if f["remove"] as? Bool == true { T[k]["top"] = y0; continue }   // 키 0 = 안 세움
          if let to = f["to"] as? [Double] { T[k]["x"] = to[0]; T[k]["z"] = to[1]; y0 = to[2]; T[k]["y0"] = y0 }
          if let sp = f["sp"] as? String { T[k]["sp"] = sp == "broad" ? nil : sp }
          if let h = f["h"] as? Double { T[k]["top"] = y0 + h }
          if let cr = f["cr"] as? Double { T[k]["cr"] = cr }
        }
      }
    }
    // 정원 짜임 (data/gardens.json): 다각형 안 옛 나무는 모두 빼고 계획 나무만
    if !Gardens.list.isEmpty {
      let before = T.count
      T = T.filter { t in guard let x = t["x"] as? Double, let z = t["z"] as? Double else { return true }; return Gardens.garden(Float(x), Float(z)) == nil }
      let G = Gardens.trees(); T += G; log("정원 나무 걷는 면에서 옮김 \(Gardens.movedTrees)")
      log("정원 짜임: 옛 나무 \(before - T.count + G.count) 그루 뺌, 계획 나무 \(G.count)")
    }
    // 원형: 넓은잎 8 (수관 폭 / 키 비 두 갈래), 소나무 4. 정규화 키 10 m
    struct Proto { let kind: TreeKind; let H: Float; let R: Float; let Y1: Float; var geo = -1 }
    var protos: [Proto] = []
    for s in 0..<4 { protos.append(Proto(kind: .broad, H: 10, R: 3.0, Y1: 2.8 + Float(s % 2) * 0.6)) }
    for s in 0..<4 { protos.append(Proto(kind: .broad, H: 10, R: 4.6, Y1: 2.4 + Float(s % 2) * 0.5)) }
    for s in 0..<4 { protos.append(Proto(kind: .pine, H: 10, R: 3.6, Y1: 3.2 + Float(s % 2))) }
    for s in 0..<3 { protos.append(Proto(kind: .conic, H: 10, R: 2.5 + Float(s) * 0.2, Y1: 1.2 + Float(s) * 0.3)) }
    for s in 0..<3 { protos.append(Proto(kind: .maple, H: 10, R: 5.2 + Float(s) * 0.5, Y1: 1.4 + Float(s) * 0.4)) }   // 11-20 정원 나무 (단풍 / 반송 / 다듬은 소나무)
    for s in 0..<2 { protos.append(Proto(kind: .bansong, H: 10, R: 6.5 + Float(s) * 0.8, Y1: 2.0)) }
    for s in 0..<3 { protos.append(Proto(kind: .gpine, H: 10, R: 4.2 + Float(s) * 0.5, Y1: 3.0 + Float(s) * 0.5)) }
    var gens = [TreeGen?](repeating: nil, count: protos.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: protos.count) { i in
      let p = protos[i]; let g = TreeGen(kind: p.kind, seed: UInt64(1000 + i * 7919), H: p.H, R: p.R, Y1: p.Y1); g.generate()
      lock.lock(); gens[i] = g; lock.unlock()
    }
    var tris = 0, leaves = 0
    for i in 0..<protos.count {
      let g = gens[i]!
      protos[i].geo = B.addGeo(positions: g.P, normals: g.N, colors: g.C, indices: g.I, groups: [(0, g.barkEnd, 0), (g.barkEnd, g.I.count - g.barkEnd, 1)])
      tris += g.I.count / 3; leaves += g.leaves
      if ProcessInfo.processInfo.environment["CAU_TREESTAT"] == "1" { log("나무 원형 \(i) \(p_kind(protos[i].kind)): 껍질 \(g.barkEnd / 3), 잎 삼각형 \((g.I.count - g.barkEnd) / 3), 꼭짓점 \(g.P.count)") }
    }
    var bark = Material(); bark.baseColor = SIMD4(1, 1, 1, 1); bark.rough = 0.85; bark.flags = MatFlag.vcol
    var leaf = Material(); leaf.baseColor = SIMD4(1, 1, 1, 1); leaf.rough = 0.45; leaf.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    // 자리마다 원형 고르기 + 크기 맞춤
    var perProto = [[simd_float4x4]](repeating: [], count: protos.count)
    var perTint = [[UInt32]](repeating: [], count: protos.count)
    var perFlags = [[UInt32]](repeating: [], count: protos.count)
    var rng = SplitMix(s: 77)
    var n = 0
    for t in T {
      guard n < limit, let x = t["x"] as? Double, let z = t["z"] as? Double, let y0 = t["y0"] as? Double, let top = t["top"] as? Double else { continue }
      let cr = Float(t["cr"] as? Double ?? 3), H = Float(top - y0)
      if H < 1.5 { continue }
      let spn = (t["sp"] as? String) ?? ""
      let pine = spn == "pine", conic = spn == "conic"
      let wide = cr / H > 0.38
      let want: TreeKind = conic ? .conic : pine ? .pine : spn.hasPrefix("maple") ? .maple : spn == "bansong" ? .bansong : spn == "gpine" ? .gpine : .broad
      let cands = (0..<protos.count).filter { protos[$0].kind == want && (want != .broad || ((protos[$0].R > 4) == wide)) }
      let pi = cands[Int(rng.next() % UInt64(cands.count))]
      let p = protos[pi]
      let sy = H / p.H, sxz = max(sy * 0.6, min(sy * 1.6, cr / p.R))
      let yaw = rng.r(0, 2 * .pi)
      var M = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
      M = M * simd_float4x4(diagonal: SIMD4(sxz, sy, sxz, 1))
      M.columns.3 = SIMD4(Float(x) - origin.x, Float(y0), Float(z) - origin.y, 1)
      perProto[pi].append(M); n += 1
      // 가을 잎색 (넓은잎만): 노랑 40 % / 주황 20 % / 빨강 15 % / 초록 남음 25 % (가정, 수종 모름)
      let r = rng.f(); let tc: SIMD3<Float> = (pine || conic) ? SIMD3(0.035, 0.075, 0.035) : r < 0.4 ? SIMD3(0.55, 0.45, 0.05) : r < 0.6 ? SIMD3(0.6, 0.28, 0.04) : r < 0.75 ? SIMD3(0.5, 0.08, 0.04) : SIMD3(0.064, 0.12, 0.04)
      perTint[pi].append(packColor(tc))
      // 여름 잎색 배율 (11-20, 사용자 "막 배치한 느낌"): 모든 넓은잎이 한 색이었음. 나무마다 밝기 0.8~1.2, 노랑 / 푸른 기 흔들림 (개체 차, 어림),
      //  수종 색: maple_red / tint purple = 홍단풍 (짙은 적자색, S-Map 2025 정사 연못 서남 수관 선형 색도 어림), tint yellow = 연두 (느티 / 은행 쪽)
      let tn = (t["tint"] as? String) ?? (spn == "maple_red" ? "purple" : "")
      var sm: SIMD3<Float>
      if tn == "bronze" { sm = SIMD3(1.35, 0.8, 0.45) * rng.r(0.9, 1.1) }   // 11-21 연못 동쪽 둑 (pano11838 az90 / az135): 밝은 주황 갈색 잎 (어림)
      else if tn == "purple" { sm = SIMD3(0.95, 0.42, 0.64) * rng.r(0.85, 1.1) }   // 11-21: 짝 r50 az180 에서 벽돌빛 붉은색으로 보여 채도를 낮춤 (짙은 적자, 어림)   // 11-20 넓은잎 알베도 (0.096, 0.113, 0.054) 로 바꿀 때 홍단풍 절대색은 그대로 (옛 0.064 x 1.55 ...)
      else if tn == "yellow" { sm = SIMD3(0.9, 1.22, 0.48) * rng.r(0.9, 1.1) }
      else if pine || conic || want == .bansong || want == .gpine { let v = rng.r(0.85, 1.15); sm = SIMD3(v, v, v * rng.r(0.9, 1.1)) }
      else { let v = rng.r(0.8, 1.2), h = rng.r(-0.14, 0.14); sm = SIMD3(v * (1 + h), v, v * (1 - h * 1.6)) }
      sm = simd_clamp(sm, SIMD3(repeating: 0), SIMD3(repeating: 2))
      perFlags[pi].append(4 | (UInt32(sm.x * 127.5) << 8) | (UInt32(sm.y * 127.5) << 16) | (UInt32(sm.z * 127.5) << 24))
    }
    for i in 0..<protos.count where !perProto[i].isEmpty {
      B.objs.append(ObjRec(geo: protos[i].geo, xforms: perProto[i], tints: perTint[i], mats: [bark, leaf], name: "tree|proto\(i)", tintMode: 2, flagsX: perFlags[i]))
    }
    log(String(format: "나무: 원형 %d (삼각형 %d, 잎 %d), 자리 %d, %.1f s", protos.count, tris, leaves, n, Date().timeIntervalSince(t0)))
  }
}

// 관목 생성기: 정규화 (반지름 1, 키 1, 밑 = 0). clip = 다듬은 초타원체 겉에 잎, loose = 여러 줄기 + 잎 뭉치, reed = 긴 잎
enum ShrubKind { case clip, loose, reed }
final class ShrubGen {
  var P = [SIMD3<Float>](), N = [SIMD3<Float>](), C = [UInt32](), I = [UInt32](), leaves = 0
  var rng: SplitMix
  init(seed: UInt64) { rng = SplitMix(s: seed) }
  func leaf(_ p: SIMD3<Float>, _ n0: SIMD3<Float>, L: Float, W: Float, col: SIMD3<Float>) {
    var n = normalize(n0 + SIMD3(rng.r(-0.5, 0.5), rng.r(-0.5, 0.5), rng.r(-0.5, 0.5)))
    let a = normalize(cross(n, SIMD3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1))))
    n = normalize(cross(a, cross(n, a)))
    let w = normalize(cross(n, a)), b = UInt32(P.count), c = packColor(col)
    P += [p - a * (L * 0.5), p - w * (W * 0.5), p + a * (L * 0.5), p + w * (W * 0.5)]; N += [n, n, n, n]; C += [c, c, c, c]
    I += [b, b + 1, b + 2, b, b + 2, b + 3]; leaves += 1
  }
  func generate(_ kind: ShrubKind) {
    switch kind {
    case .clip:
      // 다듬은 꼴: |x|^e + |y|^e + |z|^e = 1 (e 4: 윗면 평평). 겉에서 0~6 cm 안쪽에 잎 (겉넓이당 잎 약 2 층)
      let e: Float = 4, col0 = SIMD3<Float>(0.0436, 0.0594, 0.0172)   // core_color (VR 잰 값, hedge meta)
      let n = 9000
      for _ in 0..<n {
        var d = normalize(SIMD3(rng.r(-1, 1), rng.r(-0.2, 1), rng.r(-1, 1)))
        let r = pow(pow(abs(d.x), e) + pow(abs(d.y), e) + pow(abs(d.z), e), -1 / e)
        d *= r
        let q = SIMD3<Float>(d.x, 0.5 + d.y * 0.5, d.z) * (1 - rng.r(0, 0.06))
        let nn = normalize(SIMD3(pow(abs(d.x), e - 1) * (d.x < 0 ? -1 : 1), pow(abs(d.y), e - 1) * (d.y < 0 ? -1 : 1) * 2, pow(abs(d.z), e - 1) * (d.z < 0 ? -1 : 1)))
        let tintR = rng.r(0.9, 1.15), vv = rng.r(0.7, 1.5); let lc: SIMD3<Float> = col0 * vv * SIMD3<Float>(tintR, 1, 1)
        leaf(q, nn, L: rng.r(0.022, 0.035), W: rng.r(0.012, 0.02), col: lc)
      }
      // 속: 어두운 가지 덩어리 (틈으로 보이는 속)
      for _ in 0..<1500 { let q = SIMD3<Float>(rng.r(-0.8, 0.8), rng.r(0.05, 0.85), rng.r(-0.8, 0.8)); leaf(q, SIMD3(0, 1, 0), L: 0.05, W: 0.01, col: SIMD3(0.03, 0.025, 0.02)) }
    case .loose:
      // 줄기 6~10 개가 밑에서 퍼지고, 밑동부터 잎 (위로 갈수록 뭉치가 큼). 줄기는 가는 사각 관 (보임)
      let ns = Int(rng.r(6, 11)), col0 = SIMD3<Float>(0.05, 0.085, 0.025)
      for _ in 0..<ns {
        let a = rng.r(0, 2 * .pi), lean = rng.r(0.15, 0.7)
        var p = SIMD3<Float>(rng.r(-0.12, 0.12), -0.02, rng.r(-0.12, 0.12)), d = normalize(SIMD3(cos(a) * sin(lean), cos(lean), sin(a) * sin(lean)))
        let L = rng.r(0.75, 1.05); let segs = 8
        for k in 0..<segs {
          let p0 = p
          d = normalize(d + SIMD3(rng.r(-0.15, 0.15), rng.r(-0.05, 0.1), rng.r(-0.15, 0.15))); p += d * (L / Float(segs))
          // 줄기 조각 (폭 1.2 cm → 0.5 cm)
          let w = 0.012 * (1 - Float(k) / Float(segs)) + 0.004
          let sd = normalize(cross(d, SIMD3(0.3, 0, 1))) * w, sd2 = normalize(cross(d, sd)) * w
          let b = UInt32(P.count), c = packColor(SIMD3(0.06, 0.045, 0.035))
          for (u, v) in [(sd, sd2), (sd2, -sd)] { let bb = UInt32(P.count); let nn = normalize(cross(u, d)); P += [p0 - u, p0 + u, p + u, p - u]; N += [nn, nn, nn, nn]; C += [c, c, c, c]; I += [bb, bb + 1, bb + 2, bb, bb + 2, bb + 3]; _ = v }
          _ = b
          let t = Float(k) / Float(segs), rc: Float = 0.12 + 0.16 * t, nlv = Int(25 + 70 * t)
          for _ in 0..<nlv { let q = p + SIMD3(rng.r(-rc, rc), rng.r(-rc * 0.8, rc * 0.8), rng.r(-rc, rc)); leaf(SIMD3(q.x, max(q.y, 0.02), q.z), normalize(q - SIMD3(0, 0.25, 0)), L: rng.r(0.03, 0.05), W: rng.r(0.015, 0.025), col: col0 * rng.r(0.7, 1.35)) }
        }
      }
    case .reed:
      for _ in 0..<600 {
        let base = SIMD3<Float>(rng.r(-0.8, 0.8), 0, rng.r(-0.8, 0.8)), h = rng.r(0.6, 1.0), a = rng.r(0, 2 * .pi)
        let bend = SIMD3<Float>(cos(a), 0, sin(a)) * rng.r(0.05, 0.35), side = SIMD3<Float>(-sin(a), 0, cos(a)) * 0.006
        let tip = base + (SIMD3(0, 1, 0) + bend) * h, mid = base + (SIMD3(0, 1, 0) + bend * 0.3) * (h * 0.5)
        let n = normalize(cross(side, tip - base)), b = UInt32(P.count), c = packColor(SIMD3(0.07, 0.1, 0.035) * rng.r(0.7, 1.3))
        P += [base - side, base + side, mid - side * 0.8, mid + side * 0.8, tip]; N += [n, n, n, n, n]; C += [c, c, c, c, c]
        I += [b, b + 1, b + 3, b, b + 3, b + 2, b + 2, b + 3, b + 4]; leaves += 1
      }
    }
  }
}

enum Shrubs {
  static func add(_ B: MeshBuilder, path: URL, skipOffcampus: Bool) throws {
    let t0 = Date()
    guard let J = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any], let S = J["shrubs"] as? [[String: Any]] else { return }
    let kinds: [ShrubKind] = [.clip, .clip, .loose, .loose, .loose, .reed]
    var geos = [Int](), tris = 0
    var gens = [ShrubGen?](repeating: nil, count: kinds.count); let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: kinds.count) { i in let g = ShrubGen(seed: UInt64(500 + i)); g.generate(kinds[i]); lock.lock(); gens[i] = g; lock.unlock() }
    for g in gens { let g = g!; geos.append(B.addGeo(positions: g.P, normals: g.N, colors: g.C, indices: g.I, groups: [(0, g.I.count, 0)])); tris += g.I.count / 3 }
    var per = [[simd_float4x4]](repeating: [], count: kinds.count)
    var rng = SplitMix(s: 31)
    for s in S {
      guard let x = s["x"] as? Double, let z = s["z"] as? Double, let y = s["y"] as? Double, let sy = s["sy"] as? Double else { continue }
      let body = s["body"] as? String ?? "-"
      if skipOffcampus && body == "under" { continue }
      if let g = Gardens.garden(Float(x), Float(z)), !g.keep.contains(where: { (s["src"] as? String ?? "").hasPrefix($0) }) { continue }   // 정원 짜임 안 (data/gardens.json)
      // 연못 둘레 디자인 배치 갈대 (Z05P, 자리 / 크기 안 잰 것) 는 뺌: 사진 pano11838 물가는 막돌 + 풀 포기 (PondEdge). 잰 갈대 무리 (Z05R N1 / N2) 는 둠
      if body == "reed", (s["src"] as? String ?? "").hasPrefix("Z05P") { continue }
      let sx = Float(s["sx"] as? Double ?? 0.8)
      // 화단 덮개 (ShrubBeds) 가 덮는 화단 안의 낮은 성긴 관목은 뺌: 깎은 덮개 위로 성긴 줄기만 삐쳐 보였음 (r19 짝)
      if body != "clip", sy < 1.4, let tm = CampusGround.topMat(Float(x), Float(z)), ShrubBeds.bedMats.contains(tm) { continue }
      // 11-22 (짝 r53 pano11764 az100 / az160): 규칙 격자 채움 관목 (src "CV ...", 1.6 m 격자) 이 덮개 위로 뾰족 솟아 흩뿌린 느낌. 사진 화단은 다듬은 덮개뿐
      //  -> 덮개가 실제로 덮은 칸 (310 둘레 층 화단 포함, 타일 재질로는 못 잡던 곳) 의 CV 성긴 관목은 키와 상관없이 뺌
      if body != "clip", (s["src"] as? String ?? "").hasPrefix("CV "), ShrubBeds.covered(Float(x), Float(z)) { continue }
      //  격자가 화단 밖 포장으로 넘친 칸 (310 둘레 층 면 = 지은 광장 / 단단한 타일 재질): 바닥에 홀로 선 포기로 보였음
      if body != "clip", (s["src"] as? String ?? "").hasPrefix("CV ") {
        if let tm = CampusGround.topMat(Float(x), Float(z)), ["paving", "brick", "asphalt", "granite", "stair", "deck", "kerb", "conc", "stripe"].contains(where: { tm.contains($0) }) { continue }
        if CampusGround.topMat(Float(x), Float(z)) == nil, Surround.surfaceLo(Float(x), Float(z)) != nil { continue }
        if let tm = CampusGround.topMat(Float(x), Float(z)), ShrubBeds.bedMats.contains(tm), !ShrubBeds.covered(Float(x), Float(z)) { continue }   // 화단 타일인데 덮개가 안 덮은 칸 = 위에 다른 면 (310 둘레 층 광장 등) 이 덮음 (짝 r53 az160 포장 위 풀포기)
      }
      let k: Int = body == "clip" ? Int(rng.next() % 2) : body == "reed" ? 5 : 2 + Int(rng.next() % 3)
      // sy = 타원체 세로 지름 (밑이 땅에 조금 묻힘, 어림) → 보이는 키 약 0.85 sy
      let h = Float(sy) * 0.85, r = body == "clip" ? sx * 1.25 : sx   // 다듬은 칸은 이웃과 겹쳐 띠로 이어지게 (1 m 간격, r 0.65)
      var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0)))
      M = M * simd_float4x4(diagonal: SIMD4(r, h, r, 1)); M.columns.3 = SIMD4(Float(x), Float(y) - 0.05, Float(z), 1)
      per[k].append(M)
    }
    // 정원 관목 덩이: 다듬은 관목 원형 (0, 1) 을 겹쳐 둔덕으로, 덩이마다 색 배율 (여름 잎색 깃발)
    var gx = [[simd_float4x4]](repeating: [], count: 5), gf = [[UInt32]](repeating: [], count: 5)
    var srng = SplitMix(s: 2211)
    let steepItems: [(SIMD3<Float>, Float, Float, SIMD3<Float>, Bool)] = ShrubBeds.steep.filter { p in Gardens.offWalk(p.x, p.z, clear: 0.8).map { $0 == SIMD2(p.x, p.z) } ?? false }.map { p in   // 11-22 pk04a: 차도 옆 올린 화단 칸 (liftToSurround 비탈) 의 덤불이 차도 위로 떴음 -> 걷는 면 0.8 m 안 뺌
      let h = srng.r(1.1, 2.0), dark = srng.f() < 0.6
      return (p, h * srng.r(0.5, 0.7), h, (dark ? SIMD3<Float>(0.62, 0.72, 0.8) : SIMD3<Float>(1, 1, 1)) * srng.r(0.88, 1.12), true)
    }
    for (p, r, h, c, nat) in Gardens.massShrubs() + steepItems {
      if !Gardens.footClear(p.x, p.z, r * 0.75) { continue }   // 11-22 pk04a: 가운데는 타일 틈이라 걷는 면 판단을 빠져나가 반지름 1.2 덩이가 차도 / 보도 위로 떴음
      let k = nat ? 2 + Int(rng.next() % 3) : Int(rng.next() % 2)
      var M = simd_float4x4(simd_quatf(angle: rng.r(0, 2 * .pi), axis: SIMD3(0, 1, 0)))
      M = M * simd_float4x4(diagonal: SIMD4(r, h, r, 1)); M.columns.3 = SIMD4(p.x, p.y - 0.08, p.z, 1)
      gx[k].append(M); let cc = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 2))
      gf[k].append(4 | (UInt32(cc.x * 127.5) << 8) | (UInt32(cc.y * 127.5) << 16) | (UInt32(cc.z * 127.5) << 24))
    }
    var m = Material(); m.baseColor = SIMD4(1, 1, 1, 1); m.rough = 0.5; m.flags = MatFlag.vcol | MatFlag.leaf | MatFlag.double
    var n = 0
    for k in 0..<5 where !gx[k].isEmpty { B.objs.append(ObjRec(geo: geos[k], xforms: gx[k], tints: [], mats: [m], name: "shrubgarden\(k)", flagsX: gf[k])); n += gx[k].count }
    for (i, xf) in per.enumerated() where !xf.isEmpty { B.objs.append(ObjRec(geo: geos[i], xforms: xf, tints: [], mats: [m], name: "shrub\(i)")); n += xf.count }
    log(String(format: "관목: 원형 %d (삼각형 %d), 자리 %d, %.1f s", kinds.count, tris, n, Date().timeIntervalSince(t0)))
  }
}
