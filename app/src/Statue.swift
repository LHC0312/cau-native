// 청룡상 (청룡 연못 가운데). 형상 = 원래 앱 3D-Dev-wt/gfx/src/cau_dragon.js 를 옮김 (관 / 타원체 / 원뿔). 값은 recon/findings/pond_statue.md 로 고침:
//  가운데 (-106.62, 120.33) 잼, 물 높이 4.91, 앞 방향 회전 약 -16° 어림 (gfx -36.9), 작은 용머리 7 개 R 3.62 각 13/64/114/164/214/268/318° 잼 (gfx 6 개 R 5.4),
//  지구본 R 1.55 / 물 위 2.75 잼, 녹청 확산 알베도 휘도 약 0.13, 색도 r/g 0.50 b/g 1.40, 금속 0~0.2, 거칠기 0.6~0.9 (어림). 물줄기는 사진 (pano11838) 에 안 보여 뺌.
import Foundation
import simd

final class PartMesh {
  var P = [SIMD3<Float>](), N = [SIMD3<Float>](), I = [UInt32](), G = [(start: Int, count: Int, mat: Int)]()
  var curMat = 0
  func begin(_ m: Int) { if let l = G.last, l.mat == m, l.start + l.count == I.count { curMat = m; return }; G.append((I.count, 0, m)); curMat = m }
  func push(_ p: [SIMD3<Float>], _ n: [SIMD3<Float>], _ idx: [UInt32]) {
    let b = UInt32(P.count); P += p; N += n; I += idx.map { $0 + b }; G[G.count - 1].count += idx.count
  }
  // Catmull-Rom (중심) 곡선 위 점 / 접선
  static func crPoint(_ pts: [SIMD3<Float>], _ t: Float) -> SIMD3<Float> {
    let n = pts.count - 1, f = max(0, min(Float(n) - 1e-4, t * Float(n))), i = Int(f), u = f - Float(i)
    let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[min(n, i + 1)], p3 = pts[min(n, i + 2)]
    let u2: Float = u * u, u3: Float = u2 * u
    let a: SIMD3<Float> = 2 * p1
    let b: SIMD3<Float> = (p2 - p0) * u
    let c0: SIMD3<Float> = 2 * p0 - 5 * p1
    let c: SIMD3<Float> = (c0 + 4 * p2 - p3) * u2
    let d0: SIMD3<Float> = 3 * p1 - p0
    let d: SIMD3<Float> = (d0 - 3 * p2 + p3) * u3
    return 0.5 * (a + b + c + d)
  }
  func tube(_ pts: [SIMD3<Float>], segs: Int, radial: Int, rad: (Float) -> Float, M: simd_float4x4) {
    var ps = [SIMD3<Float>](), ns = [SIMD3<Float>](), idx = [UInt32]()
    var prevT = SIMD3<Float>(0, 0, 0), nrm = SIMD3<Float>(0, 0, 0)
    for i in 0...segs {
      let t = Float(i) / Float(segs)
      let p = PartMesh.crPoint(pts, t), tg = normalize(PartMesh.crPoint(pts, min(1, t + 0.002)) - PartMesh.crPoint(pts, max(0, t - 0.002)))
      if i == 0 { nrm = normalize(abs(tg.y) < 0.9 ? cross(tg, SIMD3(0, 1, 0)) : cross(tg, SIMD3(1, 0, 0))) } else { nrm = normalize(nrm - tg * dot(nrm, tg)) }
      prevT = tg; let bn = cross(tg, nrm), r = rad(t)
      for j in 0..<radial { let a = Float(j) / Float(radial) * 2 * .pi; let d = nrm * cos(a) + bn * sin(a); ps.append(p + d * r); ns.append(d) }
    }
    _ = prevT
    for i in 0..<segs { for j in 0..<radial { let a = UInt32(i * radial + j), b = UInt32(i * radial + (j + 1) % radial); idx += [a, a + UInt32(radial), b, b, a + UInt32(radial), b + UInt32(radial)] } }
    push(ps.map { xf(M, $0) }, ns.map { xn(M, $0) }, idx)
  }
  // 비늘 몸: 속 관 (r x 0.86) + 겹친 둥근 비늘 (줄 간격 sp, 둘레 n 장, 뒤끝이 겉으로 들림). 배 쪽 (belly 방향, 몸 둘레 각 ±50°) 은 넓은 배 판.
  //  pano11838 확대 (11-18): 비늘 폭 약 0.25 m, 줄마다 반 칸 어긋남, 뒤끝 들림 뚜렷 (잼: 보임 / 어림: 크기)
  func scaledTube(_ pts: [SIMD3<Float>], segs: Int, rad: (Float) -> Float, belly: (SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float>, scaleMat: Int, bellyMat: Int, M: simd_float4x4) {
    tube(pts, segs: segs, radial: 14, rad: { rad($0) * 0.86 }, M: M)
    // 곡선 길이로 줄 놓기
    var L: Float = 0; var prev = PartMesh.crPoint(pts, 0)
    var acc = [Float](repeating: 0, count: 401)
    for i in 1...400 { let q = PartMesh.crPoint(pts, Float(i) / 400); L += length(q - prev); acc[i] = L; prev = q }
    func tAt(_ d: Float) -> Float { var lo = 0, hi = 400; while hi - lo > 1 { let m = (lo + hi) / 2; if acc[m] < d { lo = m } else { hi = m } }; return Float(lo) / 400 }
    var nrm = SIMD3<Float>(0, 0, 0), first = true
    var d: Float = 0.05, row = 0
    var sp: [SIMD3<Float>] = [], sn: [SIMD3<Float>] = [], si: [UInt32] = []
    var bp: [SIMD3<Float>] = [], bn: [SIMD3<Float>] = [], bi: [UInt32] = []
    while d < L - 0.05 {
      let t = tAt(d), p = PartMesh.crPoint(pts, t), tg = normalize(PartMesh.crPoint(pts, min(1, t + 0.002)) - PartMesh.crPoint(pts, max(0, t - 0.002)))
      if first { nrm = normalize(abs(tg.y) < 0.9 ? cross(tg, SIMD3(0, 1, 0)) : cross(tg, SIMD3(1, 0, 0))); first = false } else { nrm = normalize(nrm - tg * dot(nrm, tg)) }
      let bnm = cross(tg, nrm), r = rad(t)
      let bel = normalize(belly(p, tg) - tg * dot(belly(p, tg), tg))
      // 둥근 물고기 비늘 (짝 r29: 사진 비늘은 폭 약 0.17 m 둥근 끝이 겹친 꼴, 옛 판은 각진 널로 보였음): 앞 (머리 쪽) 가운데에서 뒤로 반원 테두리 부채.
      //  테두리가 겉으로 볼록 (가운데 들림 2 cm, 테두리 1 cm), 법선은 겉 + 뒤 기울기. 줄마다 반 칸 어긋남
      let ns = max(10, Int(2 * .pi * r / 0.17)), step: Float = min(0.13, r * 0.4)
      for j in 0..<ns {
        let a = (Float(j) + (row % 2 == 0 ? 0 : 0.5)) / Float(ns) * 2 * .pi
        let o = nrm * cos(a) + bnm * sin(a)
        if dot(o, bel) > 0.64 { continue }   // 배 쪽은 배 판
        let side = normalize(cross(tg, o)), w = 2 * .pi * r / Float(ns) * 0.62, ln = step * 1.6
        let base = UInt32(sp.count)
        let c0 = p + o * (r * 0.86 + 0.012)
        sp.append(c0 + tg * (ln * 0.15)); sn.append(o)
        let K = 9
        for k in 0...K {
          let th = Float.pi * Float(k) / Float(K)            // 0 = 한쪽 옆, pi/2 = 맨 뒤, pi = 다른 옆
          let cs = cos(th), sn2 = sin(th)
          let rim = c0 + side * (cs * w) - tg * (sn2 * ln * 0.75) + o * (0.018 + 0.012 * sn2)
          sp.append(rim); sn.append(normalize(o * 1.0 + side * (cs * 0.5) - tg * (sn2 * 0.35)))
        }
        for k in 0..<K { si += [base, base + UInt32(k + 1), base + UInt32(k + 2)] }
      }
      // 배 판: 배 방향 ±50° 띠 하나 (두께 2 cm, 줄 사이 홈)
      let bb = UInt32(bp.count)
      for k in 0...6 {
        let a = (Float(k) / 6 - 0.5) * 1.75
        let b2 = normalize(cross(tg, bel))
        let o = bel * cos(a) + b2 * sin(a)
        for e in 0..<2 { let q = p + o * (r * 0.9 + 0.02) - tg * (Float(e) * step * 0.8); bp.append(q); bn.append(normalize(o + tg * 0.15 * Float(1 - e))) }
      }
      for k in 0..<6 { let a0 = bb + UInt32(k * 2); bi += [a0, a0 + 2, a0 + 1, a0 + 1, a0 + 2, a0 + 3] }
      d += step; row += 1
    }
    begin(scaleMat); push(sp.map { xf(M, $0) }, sn.map { xn(M, $0) }, si)
    begin(bellyMat); push(bp.map { xf(M, $0) }, bn.map { xn(M, $0) }, bi)
  }
  func ellipsoid(_ c: SIMD3<Float>, _ r: SIMD3<Float>, rot: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0)), seg: Int = 18, M: simd_float4x4) {
    var ps = [SIMD3<Float>](), ns = [SIMD3<Float>](), idx = [UInt32]()
    let rs = seg / 2 + 2
    for i in 0...rs { let v = Float(i) / Float(rs) * .pi
      for j in 0..<seg { let u = Float(j) / Float(seg) * 2 * .pi
        let d = SIMD3<Float>(sin(v) * cos(u), cos(v), sin(v) * sin(u))
        ps.append(c + rot.act(d * r)); ns.append(normalize(rot.act(d / r))) } }
    for i in 0..<rs { for j in 0..<seg { let a = UInt32(i * seg + j), b = UInt32(i * seg + (j + 1) % seg); idx += [a, b, a + UInt32(seg), b, b + UInt32(seg), a + UInt32(seg)] } }
    push(ps.map { xf(M, $0) }, ns.map { xn(M, $0) }, idx)
  }
  func cone(_ a: SIMD3<Float>, _ b: SIMD3<Float>, r0: Float, r1: Float = 0, seg: Int = 6, M: simd_float4x4) {
    let d = normalize(b - a), t = normalize(abs(d.y) < 0.9 ? cross(d, SIMD3(0, 1, 0)) : cross(d, SIMD3(1, 0, 0))), bn = cross(d, t)
    var ps = [SIMD3<Float>](), ns = [SIMD3<Float>](), idx = [UInt32]()
    for j in 0..<seg { let an = Float(j) / Float(seg) * 2 * .pi; let o = t * cos(an) + bn * sin(an); ps += [a + o * r0, b + o * r1]; ns += [o, o] }
    for j in 0..<seg { let i0 = UInt32(j * 2), i1 = UInt32(((j + 1) % seg) * 2); idx += [i0, i1, i0 + 1, i1, i1 + 1, i0 + 1] }
    push(ps.map { xf(M, $0) }, ns.map { xn(M, $0) }, idx)
  }
  func xf(_ M: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> { let q = M * SIMD4(p, 1); return SIMD3(q.x, q.y, q.z) }
  func xn(_ M: simd_float4x4, _ n: SIMD3<Float>) -> SIMD3<Float> { let q = M * SIMD4(n, 0); return normalize(SIMD3(q.x, q.y, q.z)) }
}

enum Statue {
  static func addDragon(_ B: MeshBuilder, tex: TextureLib) {
    let cx: Float = -106.62, cz: Float = 120.33, yw: Float = 4.91
    let M = simd_float4x4(translation: SIMD3(cx, yw, cz)) * simd_float4x4(simd_quatf(angle: -16 * .pi / 180, axis: SIMD3(0, 1, 0)))
    let S = PartMesh()
    let V = { (x: Float, y: Float, z: Float) in SIMD3<Float>(x, y, z) }
    let BR = 0, BL = 1, BD = 2, ST = 3   // 청동 / 밝은 청동 / 어두운 청동 / 받침 돌
    // 받침과 지구본
    let Gc = V(0, 2.75, 0), GR: Float = 1.55
    // 받침: 청동 원기둥 (findings: 물 닿는 폭 약 1.6, 1 m 높이 폭 약 2.0, 꼭대기 1.27, 돌 받침 안 보임). 옛 돌 관 (반지름 1.3) 은 사진보다 넓었음
    S.begin(BD); S.tube([V(0, -0.4, 0), V(0, 0.4, 0), V(0, 1.3, 0)], segs: 6, radial: 24, rad: { 0.8 + 0.2 * min(1, max(0, ($0 - 0.2) / 0.6)) }, M: M)
    S.begin(4); S.ellipsoid(Gc, SIMD3(repeating: GR), seg: 48, M: M)
    // 지구본 경위선: 뺌 (짝 r29: 사진 지구본은 거친 주물 겉 + 낮은 대륙 돋을새김, 줄은 안 보임)
    S.begin(BR)
    // 몸통
    // 몸 길 (11-18 다시 놓음): pano11838 사진 화소를 지구본 틀 (반지름 1.55 m = 화소 약 200 / m) 로 옮긴 (u = 화면 오른쪽, y = 물 위, d = 카메라 쪽) 점.
    //  카메라 방향을 받침 틀로 돌리면 화면 오른쪽 Rr = (0.86, 0, 0.52), 카메라 쪽 Cc = (-0.52, 0, 0.86). 뒤로 돌아가는 점의 d 는 어림 (안 보임).
    //  꼬리 (뒤 아래) -> 받침 앞 아래 감김 (오른쪽 -> 왼쪽) -> 뒤로 올라 -> 지구본 앞 아래 반을 왼쪽 -> 오른쪽으로 가로지름 -> 오른쪽 뒤 -> 왼쪽 뒤 위로 -> 목 (지구본 위 왼쪽 뒤에서 곧게 섬)
    let Rr = V(0.86, 0, 0.52), Cc = V(-0.52, 0, 0.86)
    let UD = { (u: Float, y: Float, d: Float) in Rr * u + Cc * d + V(0, y, 0) }
    var P = [UD(0, 0.35, -1.25), UD(1.1, 0.5, -0.7), UD(1.3, 0.8, 0.6), UD(0.2, 1.0, 1.35), UD(-1.3, 1.2, 0.6), UD(-1.2, 1.6, -1.2), UD(0.6, 2.2, -1.75), UD(1.8, 2.6, -0.6),
             UD(1.5, 2.35, 1.15), UD(0.2, 2.2, 1.95), UD(-1.2, 2.35, 1.35), UD(-1.75, 2.9, -0.3), UD(-1.35, 3.6, -1.0), UD(-0.55, 4.25, -0.7), UD(-0.6, 4.9, -0.35), UD(-0.6, 5.55, -0.2)]
    let rad: (Float) -> Float = { t in t < 0.14 ? 0.06 + t / 0.14 * 0.3 : t < 0.86 ? 0.36 + 0.08 * sin(.pi * (t - 0.14) / 0.72) : 0.36 + (t - 0.86) * 0.25 }   // 사진 앞 감김 굵기 약 0.85 m (화소 170 / 200)
    // 감김 조이기 (11-18 짝 r24: 옛 몸은 받침에서 0.6 m, 지구본에서 0.5 m 떠서 큰 고리로 보였음. 사진은 바짝 감김):
    //  받침 높이 (y < 1.4) 점 = 축에서 받침 반지름 + 몸 반지름, 지구본 둘레 점 = 지구본 가운데에서 R + 몸 반지름 x 0.9
    for k in 0..<P.count {
      let tk = Float(k) / Float(P.count - 1), rb = rad(tk)
      if P[k].y < 1.4 { let h = SIMD2(P[k].x, P[k].z); if length(h) > 0.01 { let hn = normalize(h) * (0.95 + rb); P[k].x = hn.x; P[k].z = hn.y } }
      else if P[k].y < Gc.y + 1.2 { let o = P[k] - Gc; P[k] = Gc + normalize(o) * min(length(o), GR + rb * 0.9) }
    }
    let headF = normalize(Rr * 0.9 + Cc * 0.3 + V(0, -0.15, 0))   // 머리: 화면 오른쪽 + 조금 카메라 쪽 (사진 주둥이 u 0.65 y 5.4)
    let neckFront = Cc   // 목 배 판: 사진 (pano11838) 에서 카메라 쪽 앞면에 가로 판 (카메라 방향을 받침 틀로 돌린 값)
    S.scaledTube(P, segs: 220, rad: rad, belly: { p, _ in p.y > Gc.y + 1.2 ? neckFront : (p.y < 1.4 ? normalize(V(-p.x, 0, -p.z)) : normalize(Gc - p)) }, scaleMat: BR, bellyMat: BL, M: M)
    S.begin(BR)
    // 등 가시
    S.begin(BL)
    var t: Float = 0.16
    while t < 0.985 {
      let p = PartMesh.crPoint(P, t), tg = normalize(PartMesh.crPoint(P, t + 0.002) - PartMesh.crPoint(P, t - 0.002))
      var o = p - Gc; o.y = p.y - Gc.y + 0.4; o = normalize(o)
      let base = p + o * rad(t) * 0.8
      S.cone(base, base + o * (0.12 + 0.04 * sin(t * 40)) - tg * 0.08, r0: 0.05, seg: 5, M: M)   // 등 지느러미 가시 (사진: 낮음, 옛 0.26 은 큼)
      t += 0.03
    }
    // 머리
    let HS: Float = 1.0, Hb = P[P.count - 1], f = headF, s = normalize(cross(V(0, 1, 0), f)), u = normalize(cross(f, s))
    let H = { (a: Float, b: Float, c: Float) in Hb + f * (a * HS) + u * (b * HS) + s * (c * HS) }
    let hq = simd_quatf(simd_float3x3(columns: (f, u, s)))
    func part(_ r: SIMD3<Float>, _ at: SIMD3<Float>, _ m: Int = BR, extra: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))) { S.begin(m); S.ellipsoid(H(at.x, at.y, at.z), r * HS, rot: hq * extra, seg: 14, M: M) }
    // 머리 (11-18 밤, 사진 pano11838 az41 el17 hfov20 확대 = 약 250 px/m): 큰 머리 (길이 약 1.2, 갈기 포함 높이 약 1.25), 벌린 입 (아래턱 약 30° 내림), 이마 위 둥근 눈두덩 + 큰 눈,
    //  코끝 혹 + 콧구멍, 위아래 이빨 짧게, 뒤로 흐르는 불꽃 갈기, 휜 뿔, 긴 수염이 아래로 말려 여의주를 받침 (어림: 크기 / 모양은 사진 눈대중)
    part(V(0.42, 0.36, 0.34), V(0.02, 0.06, 0))                                   // 머리통
    part(V(0.44, 0.15, 0.21), V(0.62, 0.07, 0), extra: simd_quatf(angle: 0.1, axis: SIMD3(0, 0, 1)))   // 윗주둥이
    part(V(0.15, 0.13, 0.21), V(0.98, 0.12, 0))                                   // 코끝 혹
    part(V(0.4, 0.075, 0.17), V(0.5, -0.27, 0), extra: simd_quatf(angle: -0.5, axis: SIMD3(0, 0, 1)))   // 벌린 아래턱
    part(V(0.3, 0.05, 0.11), V(0.55, -0.12, 0), BD, extra: simd_quatf(angle: -0.25, axis: SIMD3(0, 0, 1)))   // 입 안 (어두움)
    for k: Float in [-1, 1] {
      part(V(0.06, 0.05, 0.05), V(1.06, 0.2, k * 0.1), BD)                                 // 콧구멍
      part(V(0.24, 0.1, 0.13), V(0.3, 0.29, k * 0.17), BR, extra: simd_quatf(angle: k * 0.3, axis: SIMD3(0, 1, 0)))   // 눈두덩
      part(V(0.1, 0.1, 0.09), V(0.42, 0.2, k * 0.21), BL)                                  // 눈
      part(V(0.2, 0.12, 0.08), V(0.1, -0.05, k * 0.3), BR, extra: simd_quatf(angle: k * 0.2, axis: SIMD3(0, 1, 0)))   // 볼
      S.begin(BL)
      // 뿔: 이마 뒤에서 뒤 / 위로 휨, 끝이 앞으로 살짝 (사진 뿔 끝 물 위 약 6.56, findings 잼)
      S.tube([H(0.0, 0.32, k * 0.16), H(-0.12, 0.55, k * 0.19), H(-0.2, 0.78, k * 0.2), H(-0.12, 0.92, k * 0.2)], segs: 16, radial: 8, rad: { (0.06 * (1 - $0) + 0.012) * HS }, M: M)   // 짝 r29: 1.18 은 사진보다 김
      // 이빨: 위 4 + 송곳니, 아래 3 (짧게)
      for i in 0..<4 { let x = 0.95 - Float(i) * 0.12; S.cone(H(x, -0.03, k * (0.12 + Float(i) * 0.015)), H(x + 0.02, -0.12, k * (0.12 + Float(i) * 0.015)), r0: 0.025 * HS, seg: 5, M: M) }
      S.cone(H(0.88, -0.02, k * 0.15), H(0.92, -0.2, k * 0.15), r0: 0.035 * HS, seg: 5, M: M)
      for i in 0..<3 { let x = 0.78 - Float(i) * 0.13; S.cone(H(x, -0.42 + Float(i) * 0.06, k * 0.12), H(x, -0.32 + Float(i) * 0.06, k * 0.12), r0: 0.022 * HS, seg: 5, M: M) }
      S.begin(BR)
      // 불꽃 갈기: 머리 뒤 / 위에서 뒤로 흐르는 끝 뾰족한 다발 6 개
      for i in 0..<6 {
        let fi = Float(i), y0 = 0.3 - fi * 0.11, sp = 0.18 + fi * 0.03
        S.tube([H(-0.2, y0, k * sp), H(-0.36, y0 + 0.05 - fi * 0.01, k * (sp + 0.05)), H(-0.52, y0 + 0.0 - fi * 0.03, k * (sp + 0.07)), H(-0.62, y0 + 0.07 - fi * 0.04, k * (sp + 0.06))], segs: 12, radial: 6, rad: { (0.08 * (1 - $0) + 0.008) * HS }, M: M)   // 짝 r29: 1 m 갈래는 갈퀴처럼 보여 짧고 굵게
      }
      // 수염: 윗주둥이 옆에서 앞 / 아래로 길게 말림
      S.tube([H(0.9, 0.02, k * 0.2), H(1.04, -0.1, k * 0.27), H(1.0, -0.3, k * 0.3), H(0.86, -0.42, k * 0.27)], segs: 16, radial: 5, rad: { (0.02 * (1 - $0) + 0.006) * HS }, M: M)   // 짝 r29: 큰 고리는 사진에 없음
    }
    // 혀 + 여의주: 아래턱에서 말린 혀가 여의주를 받침 (사진 여의주 u 300 v 690 = 입 아래 약 0.7 m, 어림)
    S.begin(BR); S.tube([H(0.6, -0.25, 0), H(0.82, -0.36, 0.02), H(0.9, -0.52, 0.02), H(0.88, -0.66, 0)], segs: 14, radial: 6, rad: { _ in 0.026 * HS }, M: M)
    part(V(0.12, 0.12, 0.12), V(0.88, -0.78, 0), BL)
    // 팔 (11-18): 앞팔 = 앞 감김 (u -0.7) 에서 지구본 앞 (u 0, y 3.3, 사진 손 화소 680,720) 을 움켜쥠, 든 팔 = 목 밑 오른쪽에서 팔꿈치 거쳐 붓을 든 손 (findings 손 끝 물 위 5.45)
    S.begin(BR)
    S.tube([UD(-0.75, 2.45, 1.75), UD(-0.55, 2.85, 1.75), UD(-0.15, 3.2, 1.6)], segs: 24, radial: 12, rad: { 0.2 - $0 * 0.05 }, M: M)
    let hand = UD(0.0, 3.32, 1.52)
    S.ellipsoid(hand, V(0.2, 0.2, 0.1), rot: simd_quatf(from: V(0, 0, 1), to: normalize(hand - Gc)), seg: 12, M: M)
    S.begin(BL)
    for (k, a) in [(-1.0, 0.0), (-0.35, 0.0), (0.3, 0.0), (0.95, 0.0)].enumerated() {   // 손가락 넷: 지구본 겉을 따라 위 / 오른쪽으로 펼침
      let ang = Float(a.0) * 0.45, dir = normalize(Rr * sin(ang + 0.5) + V(0, 1, 0) * cos(ang + 0.5))
      var f0 = hand, pts = [SIMD3<Float>]()
      for st in 0..<4 { pts.append(f0); f0 = Gc + normalize(f0 + dir * 0.17 - Gc) * (GR + 0.07) }
      pts.append(f0); _ = k
      S.tube(pts, segs: 10, radial: 6, rad: { 0.055 - $0 * 0.02 }, M: M)
      S.cone(f0, f0 + dir * 0.1 - normalize(f0 - Gc) * 0.05, r0: 0.035, seg: 5, M: M)
    }
    S.begin(BR)
    S.tube([UD(0.1, 4.3, -0.1), UD(0.7, 4.05, 0.35), UD(1.0, 4.2, 0.4), UD(1.32, 4.6, 0.32)], segs: 24, radial: 10, rad: { 0.15 - $0 * 0.04 }, M: M)   // 짝 r29: 사진 팔은 목 밑 오른쪽 어깨에서 가늘게, 팔꿈치가 지구본 위 가까이
    let W = UD(1.38, 4.75, 0.3); S.ellipsoid(W, V(0.2, 0.24, 0.2), seg: 12, M: M)
    S.begin(BL)
    for d in [V(-0.14, 0.95, -0.06), V(0.0, 1.08, 0.06), V(0.13, 0.92, 0.0), V(0.24, 0.8, 0.1)] {
      let a = V(W.x - d.x * 0.3, W.y - 0.3, W.z - d.z * 0.3), b = W + (d - Rr * 0.3) * 0.5   // 붓 다발: 짧게 머리 쪽으로 기움 (사진 붓 끝이 손 위 약 0.5 m, 11-18 밤 head 짝)
      S.cone(a, b, r0: 0.03, r1: 0.03, seg: 8, M: M); S.cone(b, b + normalize(b - a) * 0.14, r0: 0.045, seg: 8, M: M)
    }
    // 11-21 (짝 r50 g0): 몸 높이들은 옛 카메라 높이 7.57 로 잰 값. 카메라 6.97 (땅 증거) 로 다시 재면 구 가운데 물 위 약 1.95 (옛 2.75), 뿔 끝 약 5.8 (옛 6.56) -> 본체를 0.6 m 내림 (맨 아래 감김은 물에 잠김, 사진도 감김이 물에 닿음). 작은 용머리는 물 높이 기준이라 그대로
    for i in 0..<S.P.count { S.P[i].y -= 0.6 }
    // 작은 용머리 7 개 (R 3.62, 각도 잼)
    for degA: Float in [13, 64, 114, 164, 214, 268, 318] {
      let a = degA * .pi / 180, c = cos(a), sn = sin(a), R0: Float = 3.62
      let at = { (rr: Float, y: Float) in SIMD3<Float>(c * rr, y, sn * rr) }
      // 막대 위 작은 용 (사진: 물 위 약 0.6, 폭 0.3, 몸을 세운 꼴, 머리는 가운데 쪽) — 어림
      S.begin(BR)
      S.tube([at(R0, -0.4), at(R0, 0.12)], segs: 2, radial: 8, rad: { _ in 0.05 }, M: M)
      S.tube([at(R0 + 0.04, 0.1), at(R0 + 0.02, 0.3), at(R0 - 0.04, 0.45), at(R0 - 0.1, 0.52)], segs: 10, radial: 10, rad: { 0.11 - $0 * 0.04 }, M: M)
      S.ellipsoid(at(R0 - 0.16, 0.56), V(0.09, 0.08, 0.08), seg: 10, M: M)
      S.ellipsoid(at(R0 - 0.27, 0.54), V(0.07, 0.045, 0.05), seg: 8, M: M)
      for k2: Float in [-1, 1] { let side = SIMD3<Float>(-sn, 0, c) * (k2 * 0.05); S.cone(at(R0 - 0.13, 0.6) + side, at(R0 - 0.05, 0.72) + side * 1.4, r0: 0.018, seg: 4, M: M) }
    }
    // 재질: 녹청 (findings 어림) + 밝은 / 어두운 변주, 받침 돌
    let g: Float = 0.141
    // pano11838 (정면광) 에서 sRGB 60~90 의 짙은 청동: 확산 휘도 0.13 (findings) 보다 어둡고 반사가 있음 → 휘도 약 0.08, 색도 r/g 0.75 b/g 1.15, 금속 0.3, 거칠기 0.45 (어림)
    _ = g
    func bronze(_ k: Float) -> Material { var m = Material(); m.baseColor = SIMD4(SIMD3<Float>(0.062, 0.072, 0.058) * k, 1); m.metal = 0.5; m.rough = 0.36;   /* 짝 r29 (2025-09-29 13:13 해): 0.038 은 사진 녹청 청동보다 짙은 회색, 해 받는 면 녹청 초록 쪽으로 (어림) */ m.kind = 0; return m }   // kind 2 (절차 두드림 무늬) 는 비늘 형상과 겹쳐 자갈처럼 보여 뺌 (11-18)   // 11-18 pano11838 햇빛 받은 청동 sRGB 50~70 올리브 갈색에 맞춤 (어림)
    var stone = Material(); stone.baseColor = SIMD4(0.06, 0.062, 0.058, 1); stone.rough = 0.8
    let geo = B.addGeo(positions: S.P, normals: S.N, indices: S.I, groups: S.G)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: [bronze(1), bronze(1.35), bronze(0.6), stone, { var m = Material(); m.baseColor = SIMD4(0.075, 0.066, 0.05, 1); m.metal = 0.35; m.rough = 0.6; m.texBase = tex.index("granite"); return m }()   /* 지구본: 사진은 무광 밝은 청동 (어림) */], name: "dragon statue"))
  }
  // 영신관 (101) 앞 동상 + 흰 돌 기념비 (드론 B03_000134 화소, lite 면 틀 0.0446 m/px): 기념비 가운데 x -52.0 (남쪽을 보는 카메라: 그림 오른쪽 = 서쪽), 위 = 땅 + 약 6.0 (화소 6.0, 정면보다 앞이라 조금 작게 어림),
  //  폭 약 2.7 (두 판 V), 앞에 흰 돌 받침 (약 1.5 x 1.1 x 1.25) 위 앉은 청동 인물 (어림). 깊이 (벽 앞 2.5 m) 는 사진 한 장이라 가정
  static func addMonument101(_ B: MeshBuilder, tex: TextureLib, G: GroundInfo) {
    let cx: Float = -52.0, cz: Float = 70.6, y = Campus.height(G, cx, cz)
    let S = PartMesh()
    func box(_ c: SIMD3<Float>, _ hs: SIMD3<Float>, _ yaw: Float, _ tilt: Float = 0) {
      let q = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: tilt, axis: SIMD3(0, 0, 1))
      let cs: [SIMD3<Float>] = [(-1,-1,-1),(1,-1,-1),(1,1,-1),(-1,1,-1),(-1,-1,1),(1,-1,1),(1,1,1),(-1,1,1)].map { SIMD3<Float>(Float($0.0), Float($0.1), Float($0.2)) }
      let P = cs.map { c + q.act($0 * hs) }
      for f in [[0,1,2,3],[5,4,7,6],[4,0,3,7],[1,5,6,2],[3,2,6,7],[4,5,1,0]] {
        let n = normalize(cross(P[f[1]] - P[f[0]], P[f[2]] - P[f[0]]))
        S.push([P[f[0]], P[f[1]], P[f[2]], P[f[3]]], [n, n, n, n], [0, 2, 1, 0, 3, 2])
      }
    }
    let I = matrix_identity_float4x4
    S.begin(0)   // 흰 돌
    box(SIMD3(cx - 0.55, y + 2.9, cz + 0.9), SIMD3(0.65, 2.9, 0.17), 0.12, 0.05)
    box(SIMD3(cx + 0.6, y + 2.6, cz + 0.95), SIMD3(0.6, 2.6, 0.17), -0.12, -0.05)
    box(SIMD3(cx, y + 0.8, cz - 0.1), SIMD3(0.8, 0.8, 0.6), 0)   // 받침 키 1.6 (사진 화소, 짝 r32)
    S.begin(1)   // 청동 인물 (앉음, -z 를 봄)
    let b = SIMD3<Float>(cx, y + 1.6, cz - 0.15)
    box(b + 1.4 * SIMD3<Float>(0, 0.25, 0.15), 1.4 * SIMD3<Float>(0.32, 0.25, 0.3), 0)                        // 의자
    S.ellipsoid(b + 1.4 * SIMD3<Float>(0, 0.85, 0.12), 1.4 * SIMD3<Float>(0.24, 0.38, 0.17), seg: 14, M: I)      // 몸통
    S.ellipsoid(b + 1.4 * SIMD3<Float>(0, 1.38, 0.08), 1.4 * SIMD3<Float>(0.12, 0.14, 0.13), seg: 12, M: I)      // 머리
    for k: Float in [-1, 1] {
      S.tube([b + 1.4 * SIMD3<Float>(k * 0.13, 0.52, 0.05), b + 1.4 * SIMD3<Float>(k * 0.14, 0.5, -0.35)], segs: 4, radial: 8, rad: { _ in 0.126 }, M: I)     // 넓적다리
      S.tube([b + 1.4 * SIMD3<Float>(k * 0.14, 0.5, -0.38), b + 1.4 * SIMD3<Float>(k * 0.15, 0.05, -0.42)], segs: 4, radial: 8, rad: { _ in 0.098 }, M: I)    // 정강이
      S.tube([b + 1.4 * SIMD3<Float>(k * 0.26, 1.1, 0.12), b + 1.4 * SIMD3<Float>(k * 0.3, 0.8, 0.0), b + 1.4 * SIMD3<Float>(k * 0.18, 0.62, -0.2)], segs: 6, radial: 7, rad: { _ in 0.084 }, M: I)   // 팔
    }
    var stone = Material(); stone.baseColor = SIMD4(0.5, 0.49, 0.46, 1); stone.rough = 0.6; stone.texBase = tex.index("granite")
    var br = Material(); br.baseColor = SIMD4(0.062, 0.066, 0.055, 1); br.metal = 0.5; br.rough = 0.4
    let geo = B.addGeo(positions: S.P, normals: S.N, indices: S.I, groups: S.G)
    B.objs.append(ObjRec(geo: geo, xforms: [I], tints: [], mats: [stone, br], name: "monument 101"))
  }

}

extension simd_float4x4 { init(translation t: SIMD3<Float>) { self = matrix_identity_float4x4; columns.3 = SIMD4(t, 1) } }
