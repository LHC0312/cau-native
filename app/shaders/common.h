// 공용 정의: Swift 쪽 구조체와 1:1 (app/src/Types.swift)
#pragma once
#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

struct Uniforms {
  float4x4 viewProj;      // 흔들림 없음 (움직임 벡터 / 깊이용)
  float4x4 prevViewProj;
  float4 camPos;          // xyz, w = 세로 tan(fov/2)
  float4 camRight;        // xyz, w = 가로 / 세로
  float4 camUp;
  float4 camFwd;
  float4 sunDir;          // xyz = 해 쪽 단위 벡터, w = 해 각반지름 (rad)
  float4 sunIllum;        // rgb = 대기 밖 해 조도 x 노출, w = 노출 (사전 노출 배율)
  float4 atmo;            // x = 땅 반지름 km, y = 대기 위 km, z = 카메라 고도 km (해수면 위), w = 에어로졸 배율
  float4 params;          // x = 지면 알베도, y = 최대 튐 수, z = 대기 원근 켬, w = 표고 기준 (월드 y=0 의 해발 m)
  float4 clouds;          // x = 덮임 0..1, y = 광학 두께 최대, z = 높이 km, w = 바람 밀림 (km, 시간)
  float4 night;           // x = 등 켬 (0/1), y = 등 수, z = 창 불빛 비율, w = 창 휘도 cd/m2
  float2 jitter;          // 픽셀 단위 (-0.5..0.5)
  uint2 size;             // 렌더 해상도
  uint frame;
  uint accumIndex;        // 누적 모드: 지금까지 쌓은 장 수
  uint flags;             // bit0 = 누적 모드, bit1 = 안내 버퍼 씀
  uint instanceCount;
  float4 extra;           // x = 첫 면 질감 원뿔 배율 = 렌더 / 출력 해상도 (시간 확대 mip 치우침 log2(렌더 / 출력), 12-05 밤), yzw = 남김
};

struct SubMesh { uint indexOffset; uint vertexBase; uint matSlot; uint flags; };
struct InstData { uint subBase; uint matBase; uint flags; uint tint; };  // flags bit0 = tint (sRGB8) 곱함

// 재질 (Swift Material 과 같음, 64 바이트)
struct Material {
  float4 baseColor;   // rgb 선형, a = 불투명도
  float4 emissive;    // rgb, a = 세기
  float rough; float metal; float ior; float transmission;
  uint flags;         // bit0 꼭짓점 색, bit1 꼭짓점 거칠기/금속, bit2 양면, bit3 얇은 유리, bit4 물, bit5 잎(반투과)
  uint texBase; uint texRM; uint kind;
};

// 꼭짓점 속성 (20 바이트)
struct VAttr { uint nrm; uint pad; float2 uv; uint col; ushort rough; ushort metal; };  // 24 바이트. nrm = 16:16 oct, SubMesh.flags bit0 = 법선 있음

#define F_VCOL 1u
#define F_VRM 2u
#define F_DOUBLE 4u
#define F_GLASS 8u
#define F_WATER 16u
#define F_LEAF 32u
#define F_TERRAIN 64u
#define F_WINDOW 0x200u
#define F_COAT 0x2000u   // 12-02 차 칠: 투명 코팅 (유전체 F0 0.04, 거칠기 Surf.coatR) 아래 칠 (안료 확산 + 금속 조각 = metal / rough). NIST 금속 회색 칠 측정 = 4 % 프레넬 거울 + 27 % 방향성 확산
#define F_PROXY 0x800u   // 간접광 대용 수관 (transmission = 막힘 확률)
// 인스턴스 마스크: 1 불투명, 2 유리, 4 대용 수관, 8 진짜 나무 (대용이 있을 때)
#define M_VIEW 0x0Bu      // 첫 광선 / 정반사 / 누적: 진짜 나무
#define M_INDIRECT 0x07u  // 실시간 캐시 모드 확산 둘째 광선: 대용 수관
#define M_SHADOW 0x09u
struct Lamp { float4 posFlux; float4 colRad; };   // 머리 위치 + 광속 lm, 색 (휘도 1 로 맞춤) + 머리 반지름

constant float PI = 3.14159265358979f;

// --- 무작위 (PCG) ---
inline uint pcg(uint v) { uint s = v * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
struct Rng { uint s; float next() { s = pcg(s); return float(s) * (1.0f / 4294967296.0f); } };

inline float3 octDecode(uint p) {
  float2 e = float2(float(p & 0xffffu), float(p >> 16)) / 65535.0f * 2.0f - 1.0f;
  float3 n = float3(e.x, e.y, 1.0f - abs(e.x) - abs(e.y));
  float t = saturate(-n.z); n.x += n.x >= 0 ? -t : t; n.y += n.y >= 0 ? -t : t;
  return normalize(n);
}
inline float3 srgbToLinear(float3 c) { return select(pow((c + 0.055f) / 1.055f, 2.4f), c / 12.92f, c <= 0.04045f); }
inline float3 unpackCol(uint c) { return srgbToLinear(float3(float(c & 255u), float((c >> 8) & 255u), float((c >> 16) & 255u)) / 255.0f); }

inline void basis(float3 n, thread float3 &t, thread float3 &b) {
  float s = n.z >= 0 ? 1.0f : -1.0f; float a = -1.0f / (s + n.z); float bb = n.x * n.y * a;
  t = float3(1.0f + s * n.x * n.x * a, s * bb, -s * n.x); b = float3(bb, s + n.y * n.y * a, -n.y);
}
inline float luminance(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
