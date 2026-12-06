// 12-06 가려짐 자르기 (사용자 "건물 뒤에 가려진 물체를 아예 안 그리는 것 (occlusion culling) ... 이런건 중요하니깐 하자").
//  CryEngine 3 의 '덮개 버퍼' 식: 앞 장 깊이를 8x8 칸마다 가장 먼 값으로 줄여 (GPU, coverageReduce) CPU 가 다음 장에 읽고,
//  지금 카메라로 다시 투영 (겹치면 먼 쪽, 빈 칸 = 모름 -> 안 자름) 한 뒤 피라미드 (칸 묶음의 가장 먼 값) 로 만들어
//  인스턴스 구 / 칸 상자가 그 안 모든 가리개보다 멀면 자름. 가리개를 따로 만들지 않음 (그린 불투명 면이 다 가리개: 건물 / 땅 / 생울타리).
//  보수적: 칸의 가장 먼 깊이 + 0.5 m 여유, 가까운 면을 넘는 구 / 화면 밖 / 자료 없음 = 그림. 큰 그림자 / 경로 추적에는 안 씀. CAU_OCC=0 = 끔
import Foundation
import Metal
import simd

final class CoverageBuffer {
  let tile = 8
  var w = 0, h = 0
  var slots: [(buf: MTLBuffer, vp: simd_float4x4, ready: Bool, frame: Int)] = []
  var writeIdx = 0
  let lock = NSLock()
  // 지금 장 (다시 투영한 것)
  var cur = [Float](), pyr: [[Float]] = [], pw: [Int] = [], ph: [Int] = []
  var flat = UnsafeMutablePointer<Float>.allocate(capacity: 1), flatCap = 1, lvOff = [Int](), nLv = 0   // 피라미드를 한 줄로 (시험마다 배열 복사 / 경계 검사 없게)
  var curVP = matrix_identity_float4x4, curView = matrix_identity_float4x4, near: Float = 0.05, valid = false
  var p00: Float = 1, p11: Float = 1
  var stats = (tested: 0, culled: 0)
  var prepMs = 0.0   // 다시 투영 + 피라미드 CPU 시간
  static let enabled = ProcessInfo.processInfo.environment["CAU_OCC"] != "0"
  var on = CoverageBuffer.enabled   // rcfg occ0 = 이 묶음만 끔

  func resize(device: MTLDevice, render: SIMD2<Int>) {
    w = (render.x + tile - 1) / tile; h = (render.y + tile - 1) / tile
    slots = (0..<3).map { _ in (device.makeBuffer(length: w * h * 4, options: .storageModeShared)!, matrix_identity_float4x4, false, 0) }
    valid = false
  }
  /// GPU 줄이기를 이 장 명령 버퍼에 넣을 칸 (vp = 이 장 깊이를 그린 지터 투영)
  func beginWrite(vp: simd_float4x4, frame: Int) -> (MTLBuffer, Int) {
    lock.lock(); defer { lock.unlock() }
    let i = writeIdx; writeIdx = (writeIdx + 1) % slots.count
    slots[i].ready = false; slots[i].vp = vp; slots[i].frame = frame
    return (slots[i].buf, i)
  }
  func markReady(_ i: Int) { lock.lock(); slots[i].ready = true; lock.unlock() }

  /// 지금 카메라로 다시 투영 + 피라미드. view / proj = 지터 없는 지금 장
  func prepare(view: simd_float4x4, proj: simd_float4x4, near: Float) {
    valid = false; stats = (0, 0); let t0 = Date(); defer { prepMs = Date().timeIntervalSince(t0) * 1000 }
    guard on, w > 0 else { return }
    lock.lock(); let best = slots.indices.filter { slots[$0].ready }.max(by: { slots[$0].frame < slots[$1].frame }); let s = best.map { slots[$0] }; lock.unlock()
    guard let s else { return }
    curView = view; curVP = proj * view; self.near = near; p00 = proj.columns.0.x; p11 = proj.columns.1.y
    let inv = s.vp.inverse
    cur = [Float](repeating: 0, count: w * h)   // 0 = 가장 멂 (역 Z) = 모름
    let src = s.buf.contents().assumingMemoryBound(to: Float.self)
    let fw = Float(w), fh = Float(h), vp = curVP
    for j in 0..<h { for i in 0..<w {
      let d = src[j * w + i]; if d <= 0 { continue }   // 하늘 / 모름
      let ndc = SIMD4<Float>((Float(i) + 0.5) / fw * 2 - 1, 1 - (Float(j) + 0.5) / fh * 2, d, 1)
      var wp = inv * ndc; wp /= wp.w
      let c = vp * SIMD4(wp.x, wp.y, wp.z, 1); if c.w <= near { continue }
      let x = Int((c.x / c.w * 0.5 + 0.5) * fw), y = Int((0.5 - c.y / c.w * 0.5) * fh)
      guard x >= 0, y >= 0, x < w, y < h else { continue }
      let nd = near / c.w   // 역 Z 무한 투영 깊이 = near / 보기 거리
      let k = y * w + x
      cur[k] = cur[k] == 0 ? nd : min(cur[k], nd)   // 겹치면 먼 쪽 (보수적)
    } }
    // 피라미드: 2x2 칸의 가장 먼 값 (0 = 모름 이 하나라도 있으면 0)
    pyr = [cur]; pw = [w]; ph = [h]
    while pw.last! > 1 || ph.last! > 1 {
      let a = pyr.last!, aw = pw.last!, ah = ph.last!, bw = (aw + 1) / 2, bh = (ah + 1) / 2
      var b = [Float](repeating: 0, count: bw * bh)
      for y in 0..<bh { for x in 0..<bw {
        var m = Float.greatestFiniteMagnitude
        for dy in 0..<2 { for dx in 0..<2 { let xx = min(x * 2 + dx, aw - 1), yy = min(y * 2 + dy, ah - 1); m = min(m, a[yy * aw + xx]) } }
        b[y * bw + x] = m
      } }
      pyr.append(b); pw.append(bw); ph.append(bh)
    }
    let total = pyr.reduce(0) { $0 + $1.count }
    if total > flatCap { flat.deallocate(); flat = .allocate(capacity: total); flatCap = total }
    lvOff = []; var o = 0
    for L in pyr { lvOff.append(o); L.withUnsafeBufferPointer { (flat + o).update(from: $0.baseAddress!, count: L.count) }; o += L.count }
    nLv = pyr.count
    valid = true
  }

  /// 구 (가운데 xyz, 반지름 w) 가 가리개 뒤에 다 숨었나
  @inline(__always) func occluded(_ s: SIMD4<Float>) -> Bool {
    guard valid else { return false }
    stats.tested += 1
    let c = curVP * SIMD4(s.x, s.y, s.z, 1); let z = c.w   // 원근 투영: clip w = 보기 거리 (행렬 곱 한 번)
    let zn = z - s.w - 0.5   // 가장 가까운 점 + 여유
    if zn <= near * 4 { return false }
    let cx = c.x / c.w, cy = c.y / c.w
    let rx = s.w * p00 / zn, ry = s.w * p11 / zn
    var x0 = (cx - rx) * 0.5 + 0.5, x1 = (cx + rx) * 0.5 + 0.5, y0 = 0.5 - (cy + ry) * 0.5, y1 = 0.5 - (cy - ry) * 0.5
    if x0 < 0 || y0 < 0 || x1 > 1 || y1 > 1 { return false }   // 화면 끝에 걸치면 그림 (밖 자료 없음)
    x0 *= Float(w); x1 *= Float(w); y0 *= Float(h); y1 *= Float(h)
    let span = max(x1 - x0, y1 - y0, 1)
    var lv = 0; var sp = span; while sp > 1 && lv < nLv - 1 { sp *= 0.5; lv += 1 }   // ceil(log2(span))
    let inv = 1 / Float(1 << lv), lw = pw[lv], lh = ph[lv], L = flat + lvOff[lv]
    let ix0 = max(0, Int(x0 * inv)), ix1 = min(lw - 1, Int(x1 * inv)), iy0 = max(0, Int(y0 * inv)), iy1 = min(lh - 1, Int(y1 * inv))
    var far = Float.greatestFiniteMagnitude
    var y = iy0; while y <= iy1 { var x = ix0; while x <= ix1 { far = min(far, L[y * lw + x]); x += 1 }; y += 1 }
    if far <= 0 { return false }   // 모름 / 하늘
    let dObj = near / zn
    if dObj < far { stats.culled += 1; return true }
    return false
  }
}
