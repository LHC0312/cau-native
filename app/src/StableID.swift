// 12-06 P1 토대 2 단계: 안정 ID (docs/ARCHITECTURE.md). 놓인 인스턴스마다 생성 결과에서 정해지는 64 비트 ID.
//  ID = 해시 (물체 이름, 자리 (cm 로 반올림)) + 같은 이름 / 같은 자리가 겹치면 차례 번호. 짓는 차례 (배열 순서) 와 무관해서
//  생성기가 다른 물체를 더하거나 빼도 나머지 ID 는 그대로. 상호작용 (시선 광선 -> 인스턴스 -> ID), 저장 (ID -> 바뀐 상태), 디버그의 기준.
//  사람이 읽는 이름: "<물체 이름>#<ID 앞 8 자리>"
import Foundation
import simd

enum StableID {
  /// FNV-1a 64 (빠르고 플랫폼 / 실행마다 같음: Swift Hasher 는 실행마다 씨앗이 바뀌어 쓰면 안 됨)
  static func fnv(_ bytes: UnsafeRawBufferPointer, _ h0: UInt64 = 0xcbf29ce484222325) -> UInt64 {
    var h = h0; for b in bytes { h ^= UInt64(b); h = h &* 0x100000001b3 }; return h
  }
  static func make(name: String, pos p: SIMD3<Float>, dup: Int) -> UInt64 {
    var h = Array(name.utf8).withUnsafeBytes { fnv($0) }
    var q = SIMD4<Int32>(Int32((p.x * 100).rounded()), Int32((p.y * 100).rounded()), Int32((p.z * 100).rounded()), Int32(dup))
    h = withUnsafeBytes(of: &q) { fnv($0, h) }
    return h == 0 ? 1 : h   // 0 = 없음
  }
  static func label(_ name: String, _ id: UInt64) -> String { name + "#" + String(format: "%08llx", id >> 32) }
}

extension World {
  /// upload 뒤에 부름: 인스턴스 순서 (GPU 인스턴스 버퍼와 같음) 대로 ID 를 매김
  func assignStableIDs(_ B: MeshBuilder, objFirst: [Int]) {
    let t0 = Date()
    instIDs = [UInt64](repeating: 0, count: instanceCount); instObj = [Int32](repeating: -1, count: instanceCount)
    idToInst.removeAll(keepingCapacity: true); idToInst.reserveCapacity(instanceCount)
    objNames = B.objs.map { $0.name }
    var seen = [UInt64: Int](); var dups = 0
    for (oi, o) in B.objs.enumerated() {
      for (k, M) in o.xforms.enumerated() {
        let gi = objFirst[oi] + k; guard gi < instanceCount else { continue }
        let p = SIMD3(M.columns.3.x, M.columns.3.y, M.columns.3.z)
        let base = StableID.make(name: o.name, pos: p, dup: 0)
        let n = seen[base, default: 0]; seen[base] = n + 1
        let id = n == 0 ? base : StableID.make(name: o.name, pos: p, dup: n)
        if n > 0 { dups += 1 }
        instIDs[gi] = id; instObj[gi] = Int32(oi); idToInst[id] = gi
      }
    }
    // 딸린 인스턴스: "<무엇>proxy|<이름>" 물체 (경로 추적 대용 수관 / 차) 는 <이름> 물체와 변환 목록이 같은 차례 -> 같이 움직임 (Scene.swift)
    dependents.removeAll()
    var byName = [String: Int](); for (oi, o) in B.objs.enumerated() where byName[o.name] == nil { byName[o.name] = oi }
    for (oi, o) in B.objs.enumerated() {
      guard let r = o.name.range(of: "proxy|"), let bi = byName[String(o.name[r.upperBound...])], B.objs[bi].xforms.count == o.xforms.count else { continue }
      for k in 0..<o.xforms.count { dependents[objFirst[bi] + k, default: []].append(objFirst[oi] + k) }
    }
    log(String(format: "안정 ID: 인스턴스 %d, 같은 자리 겹침 %d, %.2f s", idToInst.count, dups, Date().timeIntervalSince(t0)))
  }
  func instance(of id: UInt64) -> Int? { idToInst[id] }
  func label(ofInstance i: Int) -> String { guard i >= 0, i < instIDs.count, instObj[i] >= 0 else { return "?" }; return StableID.label(objNames[Int(instObj[i])], instIDs[i]) }
}
