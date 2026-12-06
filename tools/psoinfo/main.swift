// 12-06 셰이더만 컴파일해 커널마다 최대 스레드 / 묶음 (레지스터 부담의 간접 지표, 정적 레지스터 칩 M1/M2 에서 의미) 을 찍음. 세계를 안 지어 가벼움
//  쓰기: psoinfo <shaders 폴더> [커널 이름 ...]
import Foundation
import Metal
let a = CommandLine.arguments
let dir = URL(fileURLWithPath: a.count > 1 ? a[1] : "app/shaders")
let dev = MTLCreateSystemDefaultDevice()!
var src = ""
for f in ["common.h", "atmosphere.metal", "cache.metal", "pathtrace.metal", "raster.metal", "post.metal"] {
  var s = try! String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
  if f != "common.h" { s = s.replacingOccurrences(of: "#include \"common.h\"", with: "") }
  src += s.replacingOccurrences(of: "#pragma once", with: "") + "\n"
}
let opt = MTLCompileOptions(); opt.mathMode = .fast; opt.languageVersion = .version3_2
let t0 = Date(); let lib = try! dev.makeLibrary(source: src, options: opt)
print("\(dev.name) 컴파일 \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
let names = a.count > 2 ? Array(a[2...]) : ["rasterShade", "rasterGlass", "gtao", "impBake"]
for n in names {
  // 함수 상수: 0 = 유리 층, 1 = 측정 출력, 2.. = 이후 나눔 (있으면 모든 조합 중 몇 개)
  let fn = lib.makeFunction(name: n)!
  let consts = fn.functionConstantsDictionary.values.sorted { $0.index < $1.index }
  let combos: [[Bool]] = consts.isEmpty ? [[]] : (0..<(1 << consts.count)).map { m in consts.indices.map { m & (1 << $0) != 0 } }
  for c in combos {
    let fc = MTLFunctionConstantValues()
    for (k, v) in c.enumerated() { var b = v; fc.setConstantValue(&b, type: .bool, index: consts[k].index) }
    guard let f = try? lib.makeFunction(name: n, constantValues: fc), let p = try? dev.makeComputePipelineState(function: f) else { continue }
    print(String(format: "%@ %@: 최대 스레드 %d, SIMD %d", n, c.isEmpty ? "" : consts.enumerated().map { "\($0.element.name)=\(c[$0.offset] ? 1 : 0)" }.joined(separator: " "), p.maxTotalThreadsPerThreadgroup, p.threadExecutionWidth))
  }
}
