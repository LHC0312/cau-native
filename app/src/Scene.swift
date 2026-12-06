// 12-06 P1 토대 3 단계 (가): 움직이는 인스턴스 (docs/ARCHITECTURE.md "GPU Scene 하나를 두 렌더러가 공유").
//  문이 열리고 물건을 옮기면 인스턴스 변환을 바꿈 -> 래스터 (xfBuf, 자르기 구), 광선 구조 (TLAS: 경로 추적은 전부, 래스터는 충돌용) 가 같이 바뀜.
//  TLAS 는 그 장에 한 번 다시 지음 (바뀐 장만). 래스터 그림자 지도 / 경로 추적 누적은 렌더러가 바뀐 장에 새로 함.
//  한계 (지금): 한 덩이로 칸을 나눈 큰 형상 (땅 / 건물) 은 못 움직임 (칸 경계가 고정). 구운 하늘 가림 프로브는 안 바뀜 (작은 물체는 괜찮음, 문은 실내 포털이 맡음)
import Foundation
import Metal
import simd

extension World {
  /// 인스턴스 i 의 물체 -> 세계 변환을 바꿈 (다음 장부터 보임)
  func setTransform(_ i: Int, _ M: simd_float4x4) {
    guard i >= 0, i < instanceCount else { return }
    for d in dependents[i] ?? [] { setTransform(d, M) }   // 딸린 인스턴스 (대용 수관 등)
    let c = M.columns
    let m = (c.0.x, c.0.y, c.0.z, c.1.x, c.1.y, c.1.z, c.2.x, c.2.y, c.2.z, c.3.x, c.3.y, c.3.z)
    if let xb = xfBuf {
      let p = xb.contents().assumingMemoryBound(to: RawInstance.self)
      if !movedThis.contains(i), let pb = prevXfBuf { pb.contents().assumingMemoryBound(to: RawInstance.self)[i].m = p[i].m; movedThis.insert(i) }   // 앞 장 변환 = 이 장에 처음 바꾸기 전 값
      p[i].m = m
    }
    if i < instToTL.count, instToTL[i] >= 0, let tb = tlInstBuf { let p = tb.contents().assumingMemoryBound(to: RawInstance.self); p[Int(instToTL[i])].m = m }
    if i < instXf.count { instXf[i] = M }
    if let rm = rmeta, let (o, k) = rm.objOf(instance: i), o.chunks.isEmpty {   // 래스터 자르기 구
      let w = M * SIMD4(o.protoC, 1)
      let s = max(length(SIMD3(c.0.x, c.0.y, c.0.z)), max(length(SIMD3(c.1.x, c.1.y, c.1.z)), length(SIMD3(c.2.x, c.2.y, c.2.z))))
      o.sph[k] = SIMD4(w.x, w.y, w.z, o.protoR * s); if k < o.scale.count { o.scale[k] = s }
      if k < o.clOf.count { o.refitCluster(Int(o.clOf[k])) }   // 12-06 무리 구
    }
    dynamicDirty = true
  }
  /// 바뀐 장이면 TLAS 를 다시 지음. 돌려준 값 = 이 장에 바뀌었나 (렌더러가 그림자 / 누적을 새로 함)
  @discardableResult func encodeDynamic(_ cb: MTLCommandBuffer) -> Bool {
    // 앞 장에 움직였다 이번 장엔 멈춘 인스턴스: 앞 장 변환 = 지금 (움직임 벡터 0). 그리고 장 경계
    if let xb = xfBuf, let pb = prevXfBuf {
      let p = xb.contents().assumingMemoryBound(to: RawInstance.self), q = pb.contents().assumingMemoryBound(to: RawInstance.self)
      for i in movedLast where !movedThis.contains(i) { q[i].m = p[i].m }
    }
    movedLast = movedThis; movedThis.removeAll(keepingCapacity: true)
    guard dynamicDirty, let td = tlDesc, let t = tlas else { return false }
    dynamicDirty = false
    dynRebuilds += 1; if ProcessInfo.processInfo.environment["CAU_DYNLOG"] == "1" { log("TLAS 다시 지음 \(dynRebuilds) (인스턴스 \(td.instanceCount))") }
    if tlScratch == nil || tlScratch!.length < device.accelerationStructureSizes(descriptor: td).buildScratchBufferSize {
      tlScratch = device.makeBuffer(length: max(device.accelerationStructureSizes(descriptor: td).buildScratchBufferSize, 256), options: .storageModePrivate) }
    let enc = cb.makeAccelerationStructureCommandEncoder()!
    enc.build(accelerationStructure: t, descriptor: td, scratchBuffer: tlScratch!, scratchBufferOffset: 0)
    enc.endEncoding()
    return true
  }
}

extension RasterMeta {
  /// 인스턴스 번호 -> (래스터 물체, 그 안 차례)
  func objOf(instance i: Int) -> (RObj, Int)? {
    for o in objs where i >= o.first && i < o.first + o.count { return (o, i - o.first) }
    return nil
  }
}
