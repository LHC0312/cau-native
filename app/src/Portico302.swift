// 302 (대학원) 정문 (11-25, 사용자 "사람이 많이 지나다니고 중요한 곳, 사진과 크게 다른 것"): 렌더는 벽에 검은 직사각 (campus_bldg windows.json bgrad 7.9 x 6.18 창 하나) 뿐,
// 사진 pano11739 (az30 hfov34, shots/places/b302_door) = 돌 테두리 안 2 층 높이 유리 칸 + 그 앞 네모 돌기둥 둘 + 박공 차양 (흰 간판 띠 + 삼각 박공 "302") + 스테인리스 문틀 + 앞 낮은 단.
// 자리 / 크기: 창 칸 가운데 (-314.52, 205.08), 바깥 법선 (-0.488, 0.873), 폭 7.9, 높이 6.18, 바닥 48.02 (잼, windows.json). 기둥 / 박공 치수는 사진 화소 (칸 폭 7.9 m = 550 px) 로 잰 어림.
import Foundation
import simd

enum Portico302 {
  static func add(_ B: MeshBuilder, tex: TextureLib) {
    var c = SIMD2<Float>(-314.52, 205.08); var n = normalize(SIMD2<Float>(-0.488, 0.873))
    let W: Float = 7.9, y0: Float = 48.41, H: Float = 51.11 + 6.18 / 2 - y0   // 12-02 (pano11739 az15): 문 바닥 48.02 -> 48.41. 같은 시점 창 줄은 사진과 맞는데 (거리 / 기울기 맞음) 문 밑만 19 화소 (22.7 m 에서 0.39 m) 낮았음 = 사진 마당이 문 쪽으로 오르막 (height_fix 302 정문 앞 마당). 위 끝 54.2 는 그대로
    // 창 칸처럼 가장 가까운 평행 lite 벽면 (2.5 m 안) 에 붙임 (잰 창 자리와 lite 벽이 1 m 넘게 어긋나 처음엔 박공이 벽 속에 묻혔음)
    var best: (Float, Campus.Wall)? = nil
    for wl in Campus.walls where dot(wl.n, n) > 0.9 && 51.11 > wl.y0 && 51.11 < wl.y1 + 0.5 {
      let e = wl.b - wl.a, L = length(e); if L < 0.3 { continue }
      let tt = dot(c - wl.a, e) / (L * L); if tt < -0.02 || tt > 1.02 { continue }
      let dist = dot(c - wl.a, wl.n); if abs(dist) < 2.5 && (best == nil || abs(dist) < abs(best!.0)) { best = (dist, wl) }
    }
    if let (dist, wl) = best { c -= wl.n * dist; n = wl.n; print("302 정문: 벽면에 붙임 \(dist) m") }
    let t = SIMD2<Float>(-n.y, n.x)
    var P = [[SIMD3<Float>]](repeating: [], count: 4), N = [[SIMD3<Float>]](repeating: [], count: 4)
    // 0 돌 (테두리 / 기둥 / 박공), 1 흰 간판 띠, 2 어두운 금속 창살, 3 스테인리스 문틀
    func W3(_ u: Float, _ w: Float, _ y: Float) -> SIMD3<Float> { let q = c + t * u + n * w; return SIMD3(q.x, y, q.y) }
    func quad(_ g: Int, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ cc: SIMD3<Float>, _ d: SIMD3<Float>) {
      var nn = cross(b - a, cc - a); if length(nn) < 1e-8 { return }; nn = normalize(nn)
      P[g] += [a, b, cc, a, cc, d]; N[g] += Array(repeating: nn, count: 6)
    }
    func box(_ g: Int, _ u0: Float, _ u1: Float, _ w0: Float, _ w1: Float, _ ya: Float, _ yb: Float) {
      let p = { (i: Int) -> SIMD3<Float> in W3(i & 1 == 0 ? u0 : u1, i & 2 == 0 ? w0 : w1, i & 4 == 0 ? ya : yb) }
      quad(g, p(0), p(1), p(5), p(4))   // w0 (벽 쪽)
      quad(g, p(2), p(6), p(7), p(3))   // w1 (앞)
      quad(g, p(0), p(4), p(6), p(2))   // u0
      quad(g, p(1), p(3), p(7), p(5))   // u1
      quad(g, p(4), p(5), p(7), p(6))   // 위
      quad(g, p(0), p(2), p(3), p(1))   // 밑
    }
    let gnd = { (u: Float, w: Float) -> Float in let q = c + t * u + n * w; return Campus.ground.map { Campus.height($0, q.x, q.y) } ?? y0 }
    // 돌 테두리 (칸 둘레, 0.6 폭, 0.35 돌출) — 사진: 칸 양옆 / 위에 밝은 돌 띠
    box(0, -W / 2 - 0.6, -W / 2, -0.1, 0.35, y0 - 0.05, y0 + H + 0.6)
    box(0, W / 2, W / 2 + 0.6, -0.1, 0.35, y0 - 0.05, y0 + H + 0.6)
    box(0, -W / 2, W / 2, -0.1, 0.35, y0 + H, y0 + H + 0.6)
    // 유리 칸 창살: 세로 0.79 m, 가로 = 문 머리 2.1 / 간판 뒤 2.75 / 그 위 0.77 m 마다 (사진 칸 6 줄)
    var u = -W / 2; while u <= W / 2 + 0.01 { box(2, u - 0.035, u + 0.035, 0, 0.1, y0, y0 + H); u += W / 10 }
    for yy: Float in [2.1, 2.75, 3.52, 4.29, 5.06, 5.83] { box(2, -W / 2, W / 2, 0, 0.09, y0 + yy - 0.04, y0 + yy + 0.04) }
    // 문: 가운데 4 m, 스테인리스 틀 (사진 문 넷 + 양옆 고정창)
    for uu: Float in [-2.0, -1.0, 0, 1.0, 2.0] { box(3, uu - 0.05, uu + 0.05, 0.02, 0.14, y0, y0 + 2.1) }
    box(3, -2.0, 2.0, 0.02, 0.14, y0 + 2.04, y0 + 2.14)
    // 둥근 돌기둥 둘 (u ±2.3, 지름 0.46, 유리 앞 0.6 m, 바닥부터 윗 테두리까지): 사진 기둥 그늘이 둥글게 번짐
    for s: Float in [-1, 1] {
      let cc = W3(s * 2.3, 0.6, 0), r: Float = 0.23, sgN = 20
      for i in 0..<sgN {
        let a0 = Float(i) / Float(sgN) * 2 * .pi, a1 = Float(i + 1) / Float(sgN) * 2 * .pi
        let d0 = SIMD3<Float>(cos(a0), 0, sin(a0)), d1 = SIMD3<Float>(cos(a1), 0, sin(a1))
        let p0 = SIMD3(cc.x, y0, cc.z) + d0 * r, p1 = SIMD3(cc.x, y0, cc.z) + d1 * r
        let up = SIMD3<Float>(0, H, 0)
        P[0] += [p0, p0 + up, p1 + up, p0, p1 + up, p1]; N[0] += [d0, d0, d1, d0, d1, d1]
      }
    }
    // 박공 차양: 흰 간판 띠 (밑 2.74, 두께 0.42, 깊이 1.8), 그 위 삼각 박공 (꼭대기 5.28, 폭 5.3)
    let cw: Float = 2.65, cd: Float = 1.8, yb0 = y0 + 2.74, yb1 = y0 + 3.16, yap = y0 + 5.28
    box(1, -cw, cw, 0, cd, yb0, yb1)
    let bl = W3(-cw, cd, yb1), br = W3(cw, cd, yb1), ap = W3(0, cd, yap)
    let blb = W3(-cw, 0, yb1), brb = W3(cw, 0, yb1), apb = W3(0, 0, yap)
    P[0] += [bl, br, ap]; N[0] += Array(repeating: SIMD3(n.x, 0, n.y), count: 3)   // 앞 삼각면
    quad(0, bl, ap, apb, blb); quad(0, ap, br, brb, apb)                         // 지붕 두 면
    // 처마 돌림띠 (박공 앞 가장자리 0.12 두께) — 사진: 삼각 둘레에 밝은 테
    let e = SIMD3<Float>(n.x, 0, n.y) * 0.1
    for (a, b) in [(bl, ap), (ap, br)] {
      let up = SIMD3<Float>(0, 0.14, 0)
      quad(0, a + e, b + e, b + e + up, a + e + up); quad(0, a + e + up, b + e + up, b + up, a + up); quad(0, a, b, b + e, a + e)
    }
    // 앞 낮은 단 (사진: 문 앞 회색 판석 단, 폭 약 12 m, 깊이 3 m): 윗면 = 문 바닥, 밑은 땅 속까지
    // 12-02 (pano11739 az15, B20): 단 깊이 3 m -> 1.3 m. 사진에서 단 앞 끝 띠가 렌더의 약 0.4 배 높이 (문 밑 ~ 단 끝 화소 5 대 12, 같은 시점) = 깊이 비 어림. 3 m 단이 장애인 칸 파란 칠 자리를 덮었음
    let dep: Float = 1.3
    var gl = Float.infinity; for uu: Float in [-6, 0, 6] { for ww: Float in [0.5, dep] { gl = min(gl, gnd(uu, ww)) } }
    if y0 - gl > 0.04 { box(0, -6, 6, -0.1, dep, gl - 0.2, y0) }
    var mats = [Material]()
    var st = Material(); st.baseColor = SIMD4(0.56, 0.55, 0.52, 1); st.rough = 0.6; st.texBase = tex.index("granite"); mats.append(st)
    var sg = Material(); sg.baseColor = SIMD4(0.78, 0.78, 0.76, 1); sg.rough = 0.5; mats.append(sg)
    var mu = Material(); mu.baseColor = SIMD4(0.28, 0.29, 0.3, 1); mu.metal = 0.6; mu.rough = 0.4; mats.append(mu)
    var ss = Material(); ss.baseColor = SIMD4(0.62, 0.62, 0.6, 1); ss.metal = 1; ss.rough = 0.25; ss.texBase = tex.index("metal"); mats.append(ss)
    var flat = [SIMD3<Float>](), fn = [SIMD3<Float>](), groups = [(start: Int, count: Int, mat: Int)]()
    for g in 0..<4 where !P[g].isEmpty { groups.append((flat.count, P[g].count, g)); flat += P[g]; fn += N[g] }
    let geo = B.addGeo(positions: flat, normals: fn, indices: (0..<UInt32(flat.count)).map { $0 }, groups: groups)
    B.objs.append(ObjRec(geo: geo, xforms: [matrix_identity_float4x4], tints: [], mats: mats, name: "portico 302"))
  }
}
