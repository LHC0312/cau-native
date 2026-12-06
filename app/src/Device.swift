// 12-06 기기별 세팅 + 지원 표시 (사용자 "m1 m2 m3등 기종별로 세팅이 달라지는거야?. 지원하는지 여부도 표시되고?" -> "둘 다 해")
//  옛: 하드웨어 광선 추적 (Apple9 = M3 이상) 있나 없나 두 갈래뿐, GPU 코어 수 / 메모리는 안 봄 (M2 Max 도 8 GB M1 처럼 시작).
//  이제: 칩 / GPU 코어 / 메모리 / 지원 (HW 광선 추적, MetalFX 시간 확대, 프레임 보간) 을 읽어 점수 -> 단계 -> 처음 렌더러와 화질.
//  점수 = GPU 코어 x 세대 계수 / 8 (M1 8 코어 = 1). 재본 기기 두 대만 기준:
//    M1 8 코어 8 GB (사용자 시험 맥북): 래스터 2560 출력 47.5 ms, 1080p 26.7 ms (12-06 속도 되찾기), 2560 에서 스왑 여유 23 ~ 221 MB 까지 떨어짐
//    M4 Pro 20 코어 24 GB (작업 맥): 래스터 2560 출력 약 8 ms, 경로 추적 게임 프레임 15.4 ms (60 Hz 맞춤, 물리 세션 12-06)
//    -> M1 대비 래스터 프레임 약 4.4 배 = 20 코어 x 계수 1.75 / 8. M2 / M3 계수는 재지 못한 어림 (사이 값)
import Foundation
import Metal
import MetalFX
import IOKit

struct DeviceProfile {
  let chip: String, gpuName: String, gpuCores: Int, memGB: Double, workingSetGB: Double
  let hwRT: Bool, metalFXUpscale: Bool, frameInterp: Bool
  let gen: Int            // 1 = M1, 2 = M2 ... (0 = 모름)
  let score: Double       // M1 8 코어 = 1
  let tier: Int           // 0 가벼움, 1 보통, 2 높음
  let recommendRaster: Bool
  let guessed: Bool       // 재 본 기기 (M1 8 GB, M4 Pro) 와 다른 단계 = 어림
  static var current: DeviceProfile!

  static let genFactor: [Int: Double] = [1: 1.0, 2: 1.15, 3: 1.45, 4: 1.75, 5: 1.9]   // M1 / M4 만 잼, 2 / 3 / 5 는 어림

  static func detect(_ device: MTLDevice) -> DeviceProfile {
    let chip = sysctlString("machdep.cpu.brand_string") ?? device.name
    let cores = gpuCoreCount() ?? 8
    let mem = Double(ProcessInfo.processInfo.physicalMemory) / 1073741824
    return classify(chip: chip, gpuName: device.name, cores: cores, mem: mem, workingSet: Double(device.recommendedMaxWorkingSetSize) / 1e9, hwRT: device.supportsFamily(.apple9),
                    upscale: MTLFXTemporalScalerDescriptor.supportsDevice(device), interp: MTLFXFrameInterpolatorDescriptor.supportsDevice(device))
  }
  static func classify(chip: String, gpuName: String, cores: Int, mem: Double, workingSet: Double, hwRT: Bool, upscale: Bool, interp: Bool) -> DeviceProfile {
    let gen = chip.range(of: #"M(\d+)"#, options: .regularExpression).flatMap { Int(chip[$0].dropFirst()) } ?? 0
    let score = Double(cores) * (genFactor[gen] ?? 1.0) / 8
    var tier = score < 1.6 ? 0 : (score < 3.2 ? 1 : 2)
    if mem < 12 { tier = 0 }   // 8 GB: M1 8 GB 가 2560 에서 스왑 여유 수십 MB 까지 감 (재 봄) -> 코어와 상관없이 가벼움
    let raster = !(hwRT && tier == 2 && mem >= 16)   // 경로 추적 권장 = M4 Pro 급 이상 (재 봄). M3 / M4 기본 칩은 래스터 권장 (어림)
    let measured = (gen == 1 && cores <= 8 && mem < 12) || (gen == 4 && cores == 20 && mem >= 16)
    return DeviceProfile(chip: chip, gpuName: gpuName, gpuCores: cores, memGB: mem, workingSetGB: workingSet, hwRT: hwRT, metalFXUpscale: upscale, frameInterp: interp,
                         gen: gen, score: score, tier: tier, recommendRaster: raster, guessed: !measured)
  }

  /// 처음 (저장한 화질이 없을 때) 렌더 배율 / 출력 배율 / 자동 배율 상한. 둘 다 창 화소 (Retina) 에 곱함 (GameView.drawableSize)
  func startScales(raster: Bool) -> (render: Float, display: Float, maxS: Float) {
    if raster {
      switch tier {
      case 0: return (0.375, 0.67, 0.5)   // M1 8 GB. 배율은 둘 다 창 화소 기준: 2560 창 -> 렌더 960x600, 출력 1715x1072 (12-06 1080p 와 같은 렌더 크기). 전 기본 렌더 0.5 / 출력 1 = 렌더 1280x800
      case 1: return (0.5, 1, 0.67)      // 어림 (M1 Pro / M2 Pro 급, 재지 못함)
      default: return (0.67, 1, 0.85)    // M4 Pro: 2560 출력 렌더 0.5 가 약 8 ms -> 0.67 에서 시작
      }
    }
    if !hwRT { return (0.25, 0.5, 0.35) }   // 소프트웨어 광선 추적 (옛 값 그대로)
    return tier == 2 ? (0.5, 1, 0.5) : (0.333, 0.67, 0.5)   // HW 광선 추적: 큰 칩은 옛 기본, 작은 칩은 한 단 낮게 (어림)
  }

  var tierName: String { ["가벼움", "보통", "높음"][tier] }
  var menuDevice: String { String(format: "%@ · GPU %d 코어 · 메모리 %.0f GB", chip, gpuCores, memGB) }
  var menuTier: String { "\(tierName)" + (guessed ? " (어림: 같은 급 기기로 재 보지 못함)" : " (이 급 기기로 재 봄)") }
  var menuSupport: String { "HW 광선 추적 \(hwRT ? "됨" : "안 됨") · MetalFX 확대 \(metalFXUpscale ? "됨" : "안 됨") · 프레임 보간 \(frameInterp ? "됨" : "안 됨")" }
  var summary: String {
    String(format: "%@ · GPU %d 코어 · 메모리 %.0f GB · 단계 %@%@", chip, gpuCores, memGB, tierName, guessed ? " (어림: 같은 급 기기로 재 보지 못함)" : " (재 본 기기)")
  }
  func logLine() -> String {
    String(format: "기기: %@, GPU %d 코어, 메모리 %.0f GB (GPU 한도 %.1f GB), 점수 %.2f -> 단계 %@%@, HW 광선 추적 %@, MetalFX 시간 확대 %@, 프레임 보간 %@, 권장 렌더러 %@",
           chip, gpuCores, memGB, workingSetGB, score, tierName, guessed ? " (어림)" : "", hwRT ? "됨" : "안 됨", metalFXUpscale ? "됨" : "안 됨", frameInterp ? "됨" : "안 됨", recommendRaster ? "래스터" : "경로 추적")
  }

  static func sysctlString(_ name: String) -> String? {
    var n = 0; guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 0 else { return nil }
    var b = [CChar](repeating: 0, count: n); guard sysctlbyname(name, &b, &n, nil, 0) == 0 else { return nil }
    return String(cString: b)
  }
  static func gpuCoreCount() -> Int? {   // IORegistry AGXAccelerator "gpu-core-count"
    let match = IOServiceMatching("AGXAccelerator"); var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(it) }
    var found: Int?
    while found == nil {
      let s = IOIteratorNext(it); if s == 0 { break }
      found = IORegistryEntryCreateCFProperty(s, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
      IOObjectRelease(s)
    }
    return found
  }
}
