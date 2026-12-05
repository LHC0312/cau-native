// 셰이더 구조체와 1:1 (app/shaders/common.h). 크기는 시작할 때 검사한다.
import simd
import Metal

struct Uniforms {
  var viewProj = matrix_identity_float4x4
  var prevViewProj = matrix_identity_float4x4
  var camPos = SIMD4<Float>(0, 0, 0, 0)
  var camRight = SIMD4<Float>(1, 0, 0, 1)
  var camUp = SIMD4<Float>(0, 1, 0, 0)
  var camFwd = SIMD4<Float>(0, 0, -1, 0)
  var sunDir = SIMD4<Float>(0, 1, 0, 0.00465)
  var sunIllum = SIMD4<Float>(1, 1, 1, 1)
  var atmo = SIMD4<Float>(6360, 6460, 0.05, 1)
  var params = SIMD4<Float>(0.15, 4, 1, 0)
  var clouds = SIMD4<Float>(0.35, 3.0, 7.0, 0)
  var night = SIMD4<Float>(0, 0, 0.4, 30)
  var jitter = SIMD2<Float>(0, 0)
  var size = SIMD2<UInt32>(0, 0)
  var frame: UInt32 = 0
  var accumIndex: UInt32 = 0
  var flags: UInt32 = 0
  var instanceCount: UInt32 = 0
  var extra = SIMD4<Float>(1, 0, 0, 0)   // x = 첫 면 질감 원뿔 배율 (렌더 / 출력)
}

struct SubMesh { var indexOffset: UInt32; var vertexBase: UInt32; var matSlot: UInt32; var flags: UInt32 }
struct InstData { var subBase: UInt32; var matBase: UInt32; var flags: UInt32; var tint: UInt32 }

struct Material {
  var baseColor = SIMD4<Float>(0.5, 0.5, 0.5, 1)
  var emissive = SIMD4<Float>(0, 0, 0, 0)
  var rough: Float = 0.8
  var metal: Float = 0
  var ior: Float = 1.5
  var transmission: Float = 0
  var flags: UInt32 = 0
  var texBase: UInt32 = 0
  var texRM: UInt32 = 0
  var kind: UInt32 = 0
}
enum MatFlag { static let vcol: UInt32 = 1, vrm: UInt32 = 2, double: UInt32 = 4, glass: UInt32 = 8, water: UInt32 = 16, leaf: UInt32 = 32, terrain: UInt32 = 64 }

struct VAttr { var nrm: UInt32; var pad: UInt32 = 0; var uv: SIMD2<Float>; var col: UInt32; var rough: UInt16; var metal: UInt16 }

struct PostU { var inSize = SIMD2<UInt32>(0, 0); var outSize = SIMD2<UInt32>(0, 0); var vignette: Float = 0.6; var sat: Float = 1.25; var contrast: Float = 1.12; var grain: Float = 0.004; var frame: UInt32 = 0; var p0: UInt32 = 0; var p1: UInt32 = 0; var p2: UInt32 = 0 }

// MTLAccelerationStructureInstanceDescriptor 와 같은 배치 (64 바이트)
struct RawInstance { var m: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float); var options: UInt32; var mask: UInt32; var iftOffset: UInt32; var asIndex: UInt32 }

func checkLayouts() {
  precondition(MemoryLayout<Uniforms>.stride == 336, "Uniforms \(MemoryLayout<Uniforms>.stride)")
  precondition(MemoryLayout<LampGPU>.stride == 32)
  precondition(MemoryLayout<Material>.stride == 64, "Material")
  precondition(MemoryLayout<VAttr>.stride == 24, "VAttr \(MemoryLayout<VAttr>.stride)")
  precondition(MemoryLayout<RawInstance>.stride == MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride, "RawInstance")
  precondition(MemoryLayout<PostU>.stride == 48, "PostU \(MemoryLayout<PostU>.stride)")
  precondition(MemoryLayout<TexSetGPU>.stride == 64, "TexSetGPU \(MemoryLayout<TexSetGPU>.stride)")
  precondition(MemoryLayout<RShade>.stride == 656, "RShade \(MemoryLayout<RShade>.stride)")
}

// --- 수학 ---
func octEncode(_ n0: SIMD3<Float>) -> UInt32 {
  var n = n0 / max(abs(n0.x) + abs(n0.y) + abs(n0.z), 1e-20)
  if n.z < 0 { let x = n.x, y = n.y; n.x = (1 - abs(y)) * (x >= 0 ? 1 : -1); n.y = (1 - abs(x)) * (y >= 0 ? 1 : -1) }
  let u = UInt32(max(0, min(65535, ((n.x * 0.5 + 0.5) * 65535).rounded())))
  let v = UInt32(max(0, min(65535, ((n.y * 0.5 + 0.5) * 65535).rounded())))
  return u | (v << 16)
}
func linearToSrgb8(_ c: Float) -> UInt32 {
  let x = max(0, min(1, c)); let s = x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055
  return UInt32((s * 255).rounded())
}
func packColor(_ c: SIMD3<Float>) -> UInt32 { linearToSrgb8(c.x) | (linearToSrgb8(c.y) << 8) | (linearToSrgb8(c.z) << 16) | (255 << 24) }

// 역 Z 무한 원근 (Metal 깊이 0..1, 가까울수록 1)
func perspectiveReversedInfinite(fovY: Float, aspect: Float, near: Float) -> simd_float4x4 {
  let f = 1 / tan(fovY / 2)
  return simd_float4x4(columns: (SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, near, 0)))
}
func lookTo(eye: SIMD3<Float>, fwd: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
  let z = -normalize(fwd), x = normalize(cross(up, z)), y = cross(z, x)
  return simd_float4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0), SIMD4(-dot(x, eye), -dot(y, eye), -dot(z, eye), 1)))
}
func halton(_ i: Int, _ b: Int) -> Float { var f: Float = 1, r: Float = 0, i = i; while i > 0 { f /= Float(b); r += f * Float(i % b); i /= b }; return r }

// --- 해 위치 (NOAA 근사). 위경도: 중앙대 서울캠퍼스 ---
let CAU_LAT = 37.5045, CAU_LON = 126.9570
// 날짜 / 시각 (KST) → 월드 해 방향 (y 위, 북 = -z, 동 = +x: 사이트 __setCam 규약)
func sunDirection(year: Int, month: Int, day: Int, hourKST: Double, lat: Double = CAU_LAT, lon: Double = CAU_LON) -> (dir: SIMD3<Float>, alt: Double, az: Double) {
  var dc = DateComponents(); dc.year = year; dc.month = month; dc.day = day; dc.hour = 0
  let cal = Calendar(identifier: .gregorian)
  let doy = Double(cal.ordinality(of: .day, in: .year, for: cal.date(from: dc)!) ?? 1)
  let utc = hourKST - 9
  let g = 2 * Double.pi / 365 * (doy - 1 + (utc - 12) / 24)
  let eqt = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
  let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
  let tst = utc * 60 + eqt + 4 * lon
  let ha = (tst / 4 - 180) * Double.pi / 180
  let la = lat * Double.pi / 180
  let cz = sin(la) * sin(decl) + cos(la) * cos(decl) * cos(ha)
  let zen = acos(max(-1, min(1, cz)))
  let az = atan2(sin(ha), cos(ha) * sin(la) - tan(decl) * cos(la)) + Double.pi   // 북에서 동쪽으로
  let alt = Double.pi / 2 - zen
  let d = SIMD3<Float>(Float(cos(alt) * sin(az)), Float(sin(alt)), Float(-cos(alt) * cos(az)))
  return (d, alt * 180 / Double.pi, az * 180 / Double.pi)
}

struct LampGPU { var posFlux: SIMD4<Float>; var colRad: SIMD4<Float> }
enum MatFlagX { static let window: UInt32 = 0x200, coat: UInt32 = 0x2000 }   // coat = 차 칠 투명 코팅 (12-02, common.h F_COAT)
