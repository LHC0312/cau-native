// 305 (교수연구동, lite bprof) 1 층 필로티 통로 (11-25, 사용자 "사람이 많이 지나다니고 중요한 곳, 사진과 크게 다른 것")
// 사진 pano11746 (통로 안) / pano11747 (앞 판석 마당): 남서 모서리 1 층이 트인 통로 (네모 화강 기둥, 밝은 천장, 안쪽 유리 로비 + 계단), 바닥은 앞마당 판석 (검은 네모 점) 그대로.
// S-Map 2025 정사 (shots/places/z08/smap_f305.jpg): 앞마당 판석 길 (forecourt_305) 이 본체 남서 모서리 (-328.77, 258.2) 쪽으로 들어감 (잼).
// lite bprof '본체' 는 y0 25 -> 86.94 꽉 찬 각기둥이라 통로가 막혔음 -> data/lite_skip.json fix 로 본체 밑을 52.6 (lite facades floors y0) 로 올리고,
// 여기서 1 층 (25 -> 52.6) 을 같은 윤곽에 남서 모서리를 판 꼴로 다시 세움. 통로 폭 14 / 깊이 11 / 기둥 0.9 각 / 간격 6.5 는 사진 눈대중 (어림, 자세 못 풂).
import Foundation
import simd

enum Pilotis305 {
  static func add(_ B: MeshBuilder, tex: TextureLib) {
    let O: [SIMD2<Float>] = [[-328.77, 258.2], [-337.02, 273.15], [-329.85, 277.11], [-334.18, 284.95], [-322.28, 291.52], [-319.49, 286.46],
                             [-323.18, 284.42], [-321.33, 280.99], [-292.99, 296.64], [-290.55, 292.21], [-294.42, 289.91], [-289.02, 280.14]].map { SIMD2($0[0], $0[1]) }
    let A = O[0], e0 = normalize(O[11] - A), e1 = normalize(O[1] - A)   // e0: 남쪽 면 따라 동쪽, e1: 서쪽 면 따라 북쪽 (안쪽)
    let Wu: Float = 14, Dd: Float = 8, yTop: Float = 52.6, yBase: Float = 25
    func L(_ u: Float, _ w: Float) -> SIMD2<Float> { A + e0 * u + e1 * w }
    let gnd = { (q: SIMD2<Float>) -> Float in Campus.ground.map { Campus.height($0, q.x, q.y) } ?? 48.3 }
    var hs = [Float](); for (u, w) in [(1, 1), (7, 1), (13, 1), (1, 6), (7, 6), (1, 10), (7, 10), (-2, -2), (7, -2)] as [(Float, Float)] { hs.append(gnd(L(u, w))) }
    hs.sort(); let yF = hs[hs.count / 2]   // 통로 바닥 = 앞마당 땅 가운데값
    let P1 = L(0, Dd), P2 = L(Wu, Dd), P3 = L(Wu, 0)
    var ring: [SIMD2<Float>] = [P1]; ring += O[1...11]; ring += [P3, P2]
    var V = [[SIMD3<Float>]](repeating: [], count: 5), Nn = [[SIMD3<Float>]](repeating: [], count: 5)
    // 0 화강 벽 / 기둥, 1 밝은 천장, 2 바닥 판석, 3 로비 유리, 4 창살 / 문틀
    func quad(_ g: Int, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
      let nn = cross(b - a, c - a); if length(nn) < 1e-8 { return }
      V[g] += [a, b, c, a, c, d]; Nn[g] += Array(repeating: normalize(nn), count: 6)
    }
    func wall(_ g: Int, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ y0: Float, _ y1: Float) {
      quad(g, SIMD3(a.x, y0, a.y), SIMD3(b.x, y0, b.y), SIMD3(b.x, y1, b.y), SIMD3(a.x, y1, a.y))
    }
    // 1 층 벽: 바깥 윤곽 변은 땅 속 (25) 부터, 판 곳 안쪽 두 면은 통로 바닥부터. 양면 재질 (감기 방향 상관없음)
    for k in 0..<ring.count {
      let a = ring[k], b = ring[(k + 1) % ring.count]
      let inner = (k == ring.count - 2) || (k == ring.count - 1)   // P3 -> P2, P2 -> P1
      wall(0, a, b, inner ? yF - 0.05 : yBase, yTop)
    }
    // 통로 바닥 판석 (땅 타일이 건물 밑에서 비어도 구멍 없게) + 천장 (밝은 판, 사진 pano11746)
    quad(2, SIMD3(A.x, yF, A.y), SIMD3(P1.x, yF, P1.y), SIMD3(P2.x, yF, P2.y), SIMD3(P3.x, yF, P3.y))
    let yc = yTop - 0.02
    quad(1, SIMD3(A.x, yc, A.y), SIMD3(P3.x, yc, P3.y), SIMD3(P2.x, yc, P2.y), SIMD3(P1.x, yc, P1.y))
    // 천장 가장자리 보 (두께 0.6, 남 / 서 두 면): 사진에서 통로 위 돌 띠
    func box(_ g: Int, _ u0: Float, _ u1: Float, _ w0: Float, _ w1: Float, _ y0: Float, _ y1: Float) {
      let p = { (i: Int) -> SIMD3<Float> in let q = L(i & 1 == 0 ? u0 : u1, i & 2 == 0 ? w0 : w1); return SIMD3(q.x, i & 4 == 0 ? y0 : y1, q.y) }
      quad(g, p(0), p(1), p(5), p(4)); quad(g, p(2), p(6), p(7), p(3)); quad(g, p(0), p(4), p(6), p(2))
      quad(g, p(1), p(3), p(7), p(5)); quad(g, p(4), p(5), p(7), p(6)); quad(g, p(0), p(2), p(3), p(1))
    }
    box(0, 0, Wu, 0, 0.5, yTop - 0.6, yTop)
    box(0, 0, 0.5, 0, Dd, yTop - 0.6, yTop)
    // 네모 화강 기둥 0.9 각: 모서리, 남쪽 줄 u 7, 서쪽 줄 w 5.5, 가운데 하나
    for (u, w) in [(0.45, 0.45), (7.0, 0.45), (0.45, 4.5), (7.0, 4.5)] as [(Float, Float)] { box(0, u - 0.45, u + 0.45, w - 0.45, w + 0.45, yF - 0.05, yTop) }
    // 안쪽 유리 로비 (뒤 면 w = Dd 앞 0.15): 문 + 고정창 3.2 m, 그 위 화강
    let g0: Float = 1.5, g1: Float = Wu - 1.5
    box(3, g0, g1, Dd - 0.2, Dd - 0.15, yF, yF + 3.2)
    var u = g0; while u <= g1 + 0.01 { box(4, u - 0.04, u + 0.04, Dd - 0.25, Dd - 0.12, yF, yF + 3.2); u += (g1 - g0) / 8 }
    box(4, g0, g1, Dd - 0.25, Dd - 0.12, yF + 2.3, yF + 2.38); box(4, g0, g1, Dd - 0.25, Dd - 0.12, yF + 3.15, yF + 3.25)
    // 앞 돌 기단 (outlines.json bprof_low, 드론 삼각측량 잼) 밑 통로: 앞 변 기둥 (0.8 각, 끝 + 5 m 안팎 간격), 밝은 천장, 판석 바닥
    let low: [[SIMD2<Float>]] = [[SIMD2(-326.4, 253.9), SIMD2(-320.3, 257.6), SIMD2(-322.5, 261.6), SIMD2(-328.8, 258.2)],
                                 [SIMD2(-320.3, 257.6), SIMD2(-306.8, 264.9), SIMD2(-309.0, 269.1), SIMD2(-322.5, 261.6)]]
    func uw(_ p: SIMD2<Float>) -> (Float, Float) { (dot(p - A, e0), dot(p - A, e1)) }
    for poly in low {
      let q = poly.map { SIMD3($0.x, yc, $0.y) }, f = poly.map { SIMD3($0.x, yF, $0.y) }
      quad(1, q[0], q[3], q[2], q[1]); quad(2, f[0], f[1], f[2], f[3])
      let (ua, wa) = uw(poly[0]), (ub, wb) = uw(poly[1])
      let n = max(1, Int((ub - ua) / 5.2))
      for i in 0...n { let t = Float(i) / Float(n); let u = ua + (ub - ua) * t, w = wa + (wb - wa) * t; box(0, u - 0.4, u + 0.4, w, w + 0.8, yF - 0.05, yTop) }
      box(0, ua, ub, min(wa, wb), max(wa, wb) + 0.5, yTop - 0.6, yTop)   // 앞 보
    }
    var mats = [Material]()
    var gr = Material(); gr.baseColor = SIMD4(0.3, 0.28, 0.28, 1); gr.rough = 0.6; gr.texBase = tex.index("granite"); gr.flags = MatFlag.double; mats.append(gr)   // = facades.json bprof main
    var ce = Material(); ce.baseColor = SIMD4(0.55, 0.55, 0.53, 1); ce.rough = 0.8; ce.flags = MatFlag.double; mats.append(ce)
    var fl = Material(); fl.baseColor = SIMD4(0.42, 0.40, 0.38, 1); fl.rough = 0.6; fl.texBase = tex.index("granite"); mats.append(fl)
    var gl = Material(); gl.baseColor = SIMD4(0.035, 0.04, 0.045, 1); gl.rough = 0.03; gl.flags = MatFlagX.window; mats.append(gl)
    var mu = Material(); mu.baseColor = SIMD4(0.55, 0.55, 0.54, 1); mu.metal = 1; mu.rough = 0.3; mu.texBase = tex.index("metal"); mats.append(mu)
    var flat = [SIMD3<Float>](), fn = [SIMD3<Float>](), groups = [(start: Int, count: Int, mat: Int)]()
    for g in 0..<5 where !V[g].isEmpty { groups.append((flat.count, V[g].count, g)); flat += V[g]; fn += Nn[g] }
    let geo = B.addGeo(positions: flat, normals: fn, indices: (0..<UInt32(flat.count)).map { $0 }, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "pilotis 305"))
    print("305 필로티: 바닥 \(yF)")
  }
}
