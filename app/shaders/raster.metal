// 12-04 래스터 길 (사용자 "그냥 저정도로 가벼워야해 / 레스터용으로도 해봐"): 광선 추적 없이 보통 게임처럼 그림
//  1) 가시성 버퍼 (Burns & Hunt 2013): 삼각형마다 (인스턴스, 묶음, 삼각형 번호) 만 래스터로 씀 -> 화소마다 한 번만 셰이딩
//  2) 셰이딩: 같은 화소 광선으로 그 삼각형과 교차해 무게 중심을 구하고 경로 추적과 같은 재질 함수 (surfaceCore) 를 부름 -> 재질 / 질감 / 절차 무늬가 같음
//  3) 빛: 해 = 그림자 지도 (캐스케이드, PCF), 하늘 = 하늘빛 SH (L2) x 구운 하늘 가림 프로브 (경로 추적 엔진으로 구움, 시각과 무관),
//     가려진 쪽 = 가린 면 알베도 x 그 면 조도 (어림), 정반사 = 하늘 x 가림, 유리 / 물 = 한 겹 합성. 대기 원근은 경로 추적과 같은 함수
//  4) MetalFX 시간 확대 (M1 부터 됨)

struct RScene {   // Scene (pathtrace.metal) 과 같은 이름: surfaceCore 템플릿이 이 둘을 받음 (광선 추적 구조 없음)
  device const InstData *insts;
  device const SubMesh *subs;
  device const Material *mats;
  device const uint *indices;
  device const packed_float3 *pos;
  device const VAttr *attrs;
  device const TexSet *texsets;
  device const Lamp *lamps;
  device const Material *classMats;
  texture2d<uint> classMap;
  texture2d<float> tintMap;
  float2 nightWin;
  int season;
  uint perf;
};

// MTLAccelerationStructureInstanceDescriptor 와 같은 배치 (World.swift raws, 64 바이트): 물체 -> 세계 4x3 (열 4 개)
struct RInst { packed_float3 c0, c1, c2, c3; uint options, mask, ift, asIndex; };

struct VisOut { float4 pos [[position]]; uint inst [[flat]]; };
struct VisPass { float4x4 vp; };

vertex VisOut visVS(uint vid [[vertex_id]], uint iid [[instance_id]], device const packed_float3 *P [[buffer(0)]], device const RInst *R [[buffer(1)]],
                    device const uint *list [[buffer(2)]], constant VisPass &V [[buffer(3)]]) {
  uint gi = list[iid]; RInst r = R[gi]; float3 p = float3(P[vid]);
  float3 w = float3(r.c0) * p.x + float3(r.c1) * p.y + float3(r.c2) * p.z + float3(r.c3);
  VisOut o; o.pos = V.vp * float4(w, 1); o.inst = gi; return o;
}
// 가시성: x = 인스턴스 (18 비트) | 표 자리 아래 14 비트, y = 그리기 안 삼각형 (24 비트) | 표 자리 위 8 비트
fragment uint2 visFS(VisOut in [[stage_in]], uint prim [[primitive_id]], constant uint &tab [[buffer(0)]]) {
  return uint2(in.inst | ((tab & 0x3FFFu) << 18), (prim & 0xFFFFFFu) | ((tab >> 14) << 24));
}
// 그림자 지도: 깊이만
vertex float4 shadowVS(uint vid [[vertex_id]], uint iid [[instance_id]], device const packed_float3 *P [[buffer(0)]], device const RInst *R [[buffer(1)]],
                       device const uint *list [[buffer(2)]], constant VisPass &V [[buffer(3)]]) {
  uint gi = list[iid]; RInst r = R[gi]; float3 p = float3(P[vid]);
  float3 w = float3(r.c0) * p.x + float3(r.c1) * p.y + float3(r.c2) * p.z + float3(r.c3);
  return V.vp * float4(w, 1);
}

// 셰이딩 상수 (Swift RShade 와 1:1)
struct RShade {
  float4x4 shadowVP[4];
  float4 shadowInfo[4];   // x = 텍셀 (m), y = 깊이 치우침, z = 쓸 수 있음 (1), w = 반지름 (m)
  float4 probeOrigin;     // x0, z0, 간격 (m), 층 수
  uint4 probeDims;        // nx, nz, nl, 있음
  float4 probeLevels[3];  // 층 높이 (땅 위 m) 12 개
  float4 tune;            // x = 가린 면 해 몫 배율 (해 받는 몫은 그림자 지도로 잼), y = 가린 면 하늘 몫, z = 캐스케이드 수, w = 하늘 가림 끔 (1)
  float4 tune2;           // x = 정반사 가림 세기, y = 그림자 PCF 반경 (텍셀), z = SSR 켬, w = GTAO 켬
  float4x4 vpJ;           // 지터 넣은 보기-투영 (깊이 버퍼가 이것으로 그려짐)
  float4x4 invVpJ;
  float4x4 view;
  float4 projP;           // x = P00, y = P11, z = near, w = GTAO 반지름 (m)
};

// 깊이 버퍼 화소 -> 세계 / 보기 공간 자리 (역 Z 무한 투영)
inline float3 depthWorld(constant RShade &R, float2 uv, float d) { float4 w = R.invVpJ * float4(uv.x * 2 - 1, 1 - uv.y * 2, d, 1); return w.xyz / w.w; }

// --- GTAO (Jimenez 2016, XeGTAO 식): 화면 공간 가까운 가림 (반지름 R m). 프레임마다 조각 방향 2 개를 돌려 시간 확대가 평균 ---
kernel void gtao(constant Uniforms &U [[buffer(0)]], constant RShade &R [[buffer(13)]], depth2d<float, access::read> D [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
  uint2 sz = uint2(D.get_width(), D.get_height()); if (gid.x >= sz.x || gid.y >= sz.y) return;
  float d0 = D.read(gid); if (d0 <= 0) { out.write(float4(1), gid); return; }
  float2 px = 1.0f / float2(sz); float2 uv0 = (float2(gid) + 0.5f) * px;
  float3 P = (R.view * float4(depthWorld(R, uv0, d0), 1)).xyz;
  // 깊이로 법선 (가까운 쪽 이웃)
  auto vp = [&](int2 o) { uint2 q = uint2(clamp(int2(gid) + o, int2(0), int2(sz) - 1)); float d = D.read(q); return (R.view * float4(depthWorld(R, (float2(q) + 0.5f) * px, max(d, 1e-7f)), 1)).xyz; };
  float3 dxp = vp(int2(1, 0)) - P, dxn = P - vp(int2(-1, 0)), dyp = vp(int2(0, 1)) - P, dyn = P - vp(int2(0, -1));
  float3 dx = abs(dxp.z) < abs(dxn.z) ? dxp : dxn, dy = abs(dyp.z) < abs(dyn.z) ? dyp : dyn;
  float3 N = normalize(cross(dy, dx)); float3 V = normalize(-P); if (dot(N, V) < 0) N = -N;
  float rad = R.projP.w; float radPx = rad * R.projP.y * 0.5f * float(sz.y) / max(-P.z, 1e-3f);
  if (radPx < 1.5f) { out.write(float4(1), gid); return; }
  radPx = min(radPx, 96.0f);
  uint h = pcg(gid.x * 7349u + gid.y * 1973u + U.frame * 2654435761u); float nz = float(h & 1023u) / 1023.0f, nz2 = float((h >> 10) & 1023u) / 1023.0f;
  const int NS = 2, ST = 6; float vis = 0;
  for (int sl = 0; sl < NS; sl++) {
    float phi = (float(sl) + nz) * PI / float(NS); float2 dir = float2(cos(phi), sin(phi));
    float3 d3 = vp(int2(round(dir * 2.0f))) - P; float3 od = normalize(d3 - V * dot(d3, V) + 1e-6f);   // 조각 평면 안 화면 방향 (보기 공간)
    float3 axis = normalize(cross(od, V)); float3 pn = N - axis * dot(N, axis); float pl = length(pn);
    float cosN = saturate(dot(pn / max(pl, 1e-4f), V)); float n = (dot(od, pn) >= 0 ? 1.0f : -1.0f) * acos(cosN);
    float hc[2] = { -1, -1 };
    for (int sd = 0; sd < 2; sd++) {
      float sg = sd == 0 ? 1.0f : -1.0f;
      for (int k = 0; k < ST; k++) {
        float t = (float(k) + nz2) / float(ST); t = t * t; float2 o = dir * sg * (1.0f + t * radPx);
        float2 uv = uv0 + o * px; if (any(uv < 0) || any(uv > 1)) break;
        uint2 q = uint2(uv * float2(sz)); float d = D.read(q); if (d <= 0) continue;
        float3 S = (R.view * float4(depthWorld(R, uv, d), 1)).xyz - P; float l = length(S);
        float c = dot(S / max(l, 1e-4f), V); float fall = saturate((l - rad * 0.6f) / (rad * 0.4f));
        hc[sd] = max(hc[sd], mix(c, -1.0f, fall));
      }
    }
    float h1 = n + min(acos(hc[0]) - n, PI / 2), h0 = n + max(-acos(hc[1]) - n, -PI / 2);
    vis += pl * 0.25f * ((cosN + 2 * h0 * sin(n) - cos(2 * h0 - n)) + (cosN + 2 * h1 * sin(n) - cos(2 * h1 - n)));
  }
  out.write(float4(saturate(vis / float(NS))), gid);
}

// --- 화면 공간 반사 (SSR): 세계 공간으로 광선을 늘려 가며 깊이 버퍼와 비교, 맞으면 앞 프레임 색 (움직임 되돌려) ---
inline float4 ssrTrace(constant RShade &R, constant Uniforms &U, depth2d<float, access::read> D, texture2d<float> prevC, float3 p, float3 r, float dith) {
  if (R.tune2.z < 0.5f) return 0;
  uint2 sz = uint2(D.get_width(), D.get_height());
  float t = 0.25f + 0.25f * dith, tp = 0; float3 hp = 0; bool hit = false;
  for (int k = 0; k < 24; k++) {
    float4 c = R.vpJ * float4(p + r * t, 1); if (c.w <= 0.05f) break;
    float2 uv = float2(c.x / c.w * 0.5f + 0.5f, 0.5f - c.y / c.w * 0.5f); if (any(uv < 0) || any(uv > 1)) break;
    float sd = D.read(uint2(uv * float2(sz))); float sl = sd > 0 ? R.projP.z / sd : 1e9f;
    if (sl < c.w - 0.03f && c.w - sl < max(0.6f, c.w * 0.04f)) {   // 광선이 면 뒤 (두께 안)
      float a = tp, b = t;
      for (int j = 0; j < 5; j++) { float m = (a + b) * 0.5f; float4 cm = R.vpJ * float4(p + r * m, 1); float2 um = float2(cm.x / cm.w * 0.5f + 0.5f, 0.5f - cm.y / cm.w * 0.5f); float s2 = D.read(uint2(saturate(um) * float2(sz - 1))); if (s2 > 0 && R.projP.z / s2 < cm.w) b = m; else a = m; }
      hp = p + r * b; hit = true; break;
    }
    tp = t; t = t * 1.28f + 0.1f;
  }
  if (!hit) return 0;
  float4 pc = U.prevViewProj * float4(hp, 1); float2 uv = float2(pc.x / pc.w * 0.5f + 0.5f, 0.5f - pc.y / pc.w * 0.5f);
  if (pc.w <= 0 || any(uv < 0) || any(uv > 1)) return 0;
  float2 e = min(uv, 1 - uv); float fade = saturate(min(e.x, e.y) * 12.0f) * saturate(1.5f - dot(r, normalize(hp - U.camPos.xyz)) * 0.5f);
  constexpr sampler ls(filter::linear, address::clamp_to_edge);
  return float4(prevC.sample(ls, uv).rgb, fade);
}

// 하늘빛 SH (L2, 9 x rgb) + 수평면 해 조도 + 수평면 하늘 조도. 해가 바뀔 때 GPU 가 다시 셈 (skySH 커널)
struct SkyAmb { float4 sh[9]; float4 sunH; float4 skyH; };

inline void shBasis(float3 d, thread float *Y) {
  Y[0] = 0.282095f; Y[1] = 0.488603f * d.y; Y[2] = 0.488603f * d.z; Y[3] = 0.488603f * d.x;
  Y[4] = 1.092548f * d.x * d.y; Y[5] = 1.092548f * d.y * d.z; Y[6] = 0.315392f * (3 * d.z * d.z - 1); Y[7] = 1.092548f * d.x * d.z; Y[8] = 0.546274f * (d.x * d.x - d.y * d.y);
}
// 코사인 합성곱 조도 (Ramamoorthi & Hanrahan 2001)
inline float3 shIrradiance(device const SkyAmb &A, float3 n) {
  float Y[9]; shBasis(n, Y); const float a[9] = { PI, 2 * PI / 3, 2 * PI / 3, 2 * PI / 3, PI / 4, PI / 4, PI / 4, PI / 4, PI / 4 };
  float3 e = 0; for (int i = 0; i < 9; i++) e += A.sh[i].rgb * (a[i] * Y[i]);
  return max(e, 0.0f);
}

inline float3 skyColor(constant Uniforms &U, texture2d<float> transLUT, texture2d<float> skyLUT, float3 rd, float jit, int N, bool sunDisk);
// 하늘 조도 큐브: 칸 법선 n 마다 위 반구 (y > 0) 하늘빛을 코사인 표본 256 방향으로 적분 (해 원반 뺌, SH 처럼 해 둘레 밝은 곳이 퍼지지 않음)
inline float3 cubeDir(uint3 g, uint size) {
  float2 uv = (float2(g.xy) + 0.5f) / float(size) * 2 - 1; float u = uv.x, v = -uv.y;
  switch (g.z) { case 0: return normalize(float3(1, v, -u)); case 1: return normalize(float3(-1, v, u)); case 2: return normalize(float3(u, 1, -v)); case 3: return normalize(float3(u, -1, v)); case 4: return normalize(float3(u, v, 1)); default: return normalize(float3(-u, v, -1)); }
}
kernel void skyIrradiance(constant Uniforms &U [[buffer(0)]], texturecube<float, access::write> out [[texture(0)]], texture2d<float> transLUT [[texture(1)]], texture2d<float> skyLUT [[texture(2)]], uint3 g [[thread_position_in_grid]]) {
  if (g.x >= 16 || g.y >= 16) return;
  float3 n = cubeDir(g, 16); float3 t, b; basis(n, t, b); float3 sunD = U.sunDir.xyz;
  float3 E = 0;
  for (int k = 0; k < 256; k++) {
    float u1 = (float(k) + 0.5f) / 256.0f, ph = float(k) * 2.39996323f; float r = sqrt(u1);
    float3 d = t * (r * cos(ph)) + b * (r * sin(ph)) + n * sqrt(1 - u1);
    if (d.y <= 0) continue;
    float4 cl = cloudLayer(U, transLUT, skyLUT, d, sunD, 0.5f, 4);
    E += (skyRadiance(skyLUT, d, sunD) * cl.w + cl.rgb) * U.sunIllum.rgb + float3(0.012f, 0.008f, 0.0055f) * (0.3f + 0.7f * saturate(1 - d.y)) * U.sunIllum.w;
  }
  out.write(float4(E * (PI / 256.0f), 1), uint2(g.xy), g.z);
}

// 하늘빛 큐브 (64x64x6, 해 원반 뺌): 매끈한 면 / 유리 / 물 반사용. 화소마다 구름층을 계산하던 것 (M1 셰이딩 2.9 ms) 대신
kernel void skyRadCube(constant Uniforms &U [[buffer(0)]], texturecube<float, access::write> out [[texture(0)]], texture2d<float> transLUT [[texture(1)]], texture2d<float> skyLUT [[texture(2)]], uint3 g [[thread_position_in_grid]]) {
  if (g.x >= 64 || g.y >= 64) return;
  float3 d = cubeDir(g, 64); float3 dd = d; if (dd.y < 0.01f) { dd.y = 0.01f; dd = normalize(dd); }   // 땅 아래는 지평선 빛 (반사 쪽에서 가림이 맡음)
  out.write(float4(skyColor(U, transLUT, skyLUT, dd, 0.5f, 8, false), 1), uint2(g.xy), g.z);
}

// 하늘빛 SH 투영: 한 스레드 묶음 128, 방향 2048 (피보나치 구). 아래 반구 = 0 (땅 / 가린 면은 따로)
kernel void skySH(constant Uniforms &U [[buffer(0)]], device SkyAmb &out [[buffer(1)]], texture2d<float> transLUT [[texture(0)]], texture2d<float> skyLUT [[texture(2)]],
                  uint li [[thread_index_in_threadgroup]]) {
  threadgroup float4 acc[128][10];
  float3 sunD = U.sunDir.xyz;
  float4 a[10]; for (int i = 0; i < 10; i++) a[i] = 0;
  for (uint k = li; k < 2048u; k += 128u) {
    float z = 1 - 2 * (float(k) + 0.5f) / 2048.0f, r = sqrt(max(0.0f, 1 - z * z)), ph = float(k) * 2.39996323f;
    float3 d = float3(r * cos(ph), z, r * sin(ph));   // y 위
    if (d.y <= 0) continue;
    float4 cl = cloudLayer(U, transLUT, skyLUT, d, sunD, 0.5f, 8);
    float3 L = (skyRadiance(skyLUT, d, sunD) * cl.w + cl.rgb) * U.sunIllum.rgb;
    L += float3(0.012f, 0.008f, 0.0055f) * (0.3f + 0.7f * saturate(1 - d.y)) * U.sunIllum.w;   // 경로 추적과 같은 도시 밤하늘 연광
    float Y[9]; shBasis(d, Y);
    for (int i = 0; i < 9; i++) a[i].rgb += L * Y[i];
    a[9].rgb += L * d.y;   // 수평면 하늘 조도
  }
  for (int i = 0; i < 10; i++) acc[li][i] = a[i];
  threadgroup_barrier(mem_flags::mem_threadgroup);
  for (uint s = 64; s > 0; s >>= 1) { if (li < s) for (int i = 0; i < 10; i++) acc[li][i] += acc[li + s][i]; threadgroup_barrier(mem_flags::mem_threadgroup); }
  if (li == 0) {
    float w = 4 * PI / 2048.0f;
    for (int i = 0; i < 9; i++) out.sh[i] = float4(acc[0][i].rgb * w, 0);
    out.skyH = float4(acc[0][9].rgb * w, 0);
    float3 sunE = sampleTrans(transLUT, atmoParams(U.atmo.w), atmoParams(U.atmo.w).Rg + U.atmo.z, sunD.y) * U.sunIllum.rgb;
    out.sunH = float4(sunE * max(sunD.y, 0.0f) * cloudShadow(U, U.camPos.xyz, sunD), 0);
  }
}

// --- 그림자 지도 (캐스케이드 4, 텍셀 경계에 붙인 카메라 둘레 상자, 정사영) ---
inline float sunShadow(constant RShade &R, depth2d_array<float> SM, float3 p, float3 ng, float3 sunD, float ditherA) {
  constexpr sampler cs(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
  int nc = int(R.tune.z);
  for (int c = 0; c < nc; c++) {
    if (R.shadowInfo[c].z < 0.5f) continue;
    float tx = R.shadowInfo[c].x;
    float3 q = p + ng * (tx * 1.5f) + sunD * (tx * 0.5f);   // 법선 밀기 (텍셀 크기 비례)
    float4 cp = R.shadowVP[c] * float4(q, 1);
    float2 uv = cp.xy * float2(0.5f, -0.5f) + 0.5f;
    float e = max(abs(cp.x), abs(cp.y));
    if (e > 0.97f || cp.z <= 0 || cp.z >= 1) continue;
    float z = cp.z - R.shadowInfo[c].y;
    float2 ts = 1.0f / float2(SM.get_width(), SM.get_height());
    // 회전한 8 탭 포아송 (화소마다 돌림) + 하드웨어 2x2 비교 거르기
    const float2 pd[8] = { float2(-0.613f, 0.617f), float2(0.170f, -0.040f), float2(-0.299f, 0.791f), float2(0.645f, 0.493f), float2(-0.651f, 0.718f), float2(0.421f, 0.027f), float2(-0.817f, -0.271f), float2(-0.705f, -0.668f) };
    float ca = cos(ditherA), sa = sin(ditherA); float rad = R.tune2.y;
    float s = 0;
    for (int k = 0; k < 4; k++) { float2 o = float2(pd[k * 2].x * ca - pd[k * 2].y * sa, pd[k * 2].x * sa + pd[k * 2].y * ca) * rad; s += SM.sample_compare(cs, uv + o * ts, uint(c), z); }   // 4 탭 (화소마다 돌림, 시간 확대가 평균)
    float sh = s / 4.0f;
    if (e > 0.85f && c + 1 < nc) {   // 다음 캐스케이드와 섞기 (경계 띠)
      float4 cp2 = R.shadowVP[c + 1] * float4(p + ng * (R.shadowInfo[c + 1].x * 1.5f), 1); float2 uv2 = cp2.xy * float2(0.5f, -0.5f) + 0.5f;
      float s2 = SM.sample_compare(cs, uv2, uint(c + 1), cp2.z - R.shadowInfo[c + 1].y);
      sh = mix(sh, s2, (e - 0.85f) / 0.12f);
    }
    return sh;
  }
  return 1;
}

// 그림자 한 탭 (둘레 해 받는 몫 어림용, 하드웨어 2x2 거르기만)
inline float sunShadow1(constant RShade &R, depth2d_array<float> SM, float3 p) {
  constexpr sampler cs(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
  int nc = int(R.tune.z);
  for (int c = 1; c < nc; c++) {   // 캐스케이드 1 부터 (넓게)
    if (R.shadowInfo[c].z < 0.5f) continue;
    float4 cp = R.shadowVP[c] * float4(p, 1); if (max(abs(cp.x), abs(cp.y)) > 0.97f || cp.z <= 0 || cp.z >= 1) continue;
    return SM.sample_compare(cs, cp.xy * float2(0.5f, -0.5f) + 0.5f, uint(c), cp.z - R.shadowInfo[c].y * 2);
  }
  return 1;
}

// --- 하늘 가림 프로브 (cau bakeprobes 가 경로 추적 엔진으로 구움): 칸마다 축 6 방향 코사인 가중 열림 (ambient cube) + 가린 면 평균 알베도 / 쓸 수 있음 ---
struct ProbeS { float c[6]; float oa[6]; float3 alb; float w; };
inline float probeLevelOf(constant RShade &R, float h) {   // 땅 위 높이 -> 층 (소수)
  int nl = int(R.probeDims.z);
  float prev = R.probeLevels[0][0]; if (h <= prev) return 0;
  for (int k = 1; k < nl; k++) { float y = R.probeLevels[k >> 2][k & 3]; if (h <= y) return float(k - 1) + (h - prev) / (y - prev); prev = y; }
  return float(nl - 1);
}
inline ProbeS probeSample(constant RShade &R, texture3d<float> PV, texture3d<float> PV2, texture3d<float> PV3, texture3d<float> PA, texture2d<float> PB, float3 p, float3 n) {
  ProbeS o; for (int a = 0; a < 6; a++) { o.c[a] = a == 3 ? 0.0f : (a == 2 ? 1.0f : 0.5f); o.oa[a] = 0.15f; } o.alb = float3(0.15f); o.w = 0;   // 없음 = 평평한 열린 땅
  if (R.probeDims.w == 0u) return o;
  float3 q = p + n * 0.4f;   // 법선 쪽으로 밀어 벽 속 / 뒤 칸을 덜 봄
  float2 g = (q.xz - R.probeOrigin.xy) / R.probeOrigin.z;
  int nx = int(R.probeDims.x), nz = int(R.probeDims.y), nl = int(R.probeDims.z);
  if (g.x < 0 || g.y < 0 || g.x > float(nx - 1) || g.y > float(nz - 1)) return o;
  int2 i0 = int2(floor(g)); float2 f = g - float2(i0);
  float acc[6] = {0, 0, 0, 0, 0, 0}, oacc[6] = {0, 0, 0, 0, 0, 0}; float3 aacc = 0; float wsum = 0;
  for (int dz = 0; dz < 2; dz++) for (int dx = 0; dx < 2; dx++) {
    int ix = min(i0.x + dx, nx - 1), iz = min(i0.y + dz, nz - 1);
    float base = PB.read(uint2(ix, iz)).r;
    if (q.y < base - 0.3f) continue;   // 기둥 바닥이 이 점보다 높음 (건물 지붕 / 높은 단 위 기둥): 그 칸들은 이 점과 다른 곳 (벽 앞 점이 지붕 위 열린 칸을 섞어 밝았음)
    float lv = probeLevelOf(R, q.y - base); int l0 = int(floor(lv)); float fl = lv - float(l0);
    float wxz = (dx ? f.x : 1 - f.x) * (dz ? f.y : 1 - f.y);
    for (int dl = 0; dl < 2; dl++) {
      int l = min(l0 + dl, nl - 1); float w = wxz * (dl ? fl : 1 - fl);
      if (w <= 1e-4f) continue;
      float4 a = PA.read(uint3(ix, iz, l));
      float lh = R.probeLevels[l >> 2][l & 3];   // 칸 자리 쪽이 면 뒤면 줄임 (DDGI 식 법선 가중, 부드럽게)
      float3 pp = float3(R.probeOrigin.x + float(ix) * R.probeOrigin.z, base + lh, R.probeOrigin.y + float(iz) * R.probeOrigin.z);
      float3 dv = pp - p; float dl2 = length(dv); float side = dl2 > 1e-3f ? dot(dv / dl2, n) : 1.0f;
      w *= a.a * (0.05f + 0.95f * saturate((side + 1) * 0.5f) * saturate((side + 1) * 0.5f));
      float4 v = PV.read(uint3(ix, iz, l)), v2 = PV2.read(uint3(ix, iz, l)), v3 = PV3.read(uint3(ix, iz, l));
      acc[0] += v.x * w; acc[1] += v.y * w; acc[2] += v.z * w; acc[3] += v.w * w; acc[4] += v2.x * w; acc[5] += v2.y * w;
      oacc[0] += v3.x * w; oacc[1] += v3.y * w; oacc[2] += v3.z * w; oacc[3] += v3.w * w; oacc[4] += v2.z * w; oacc[5] += v2.w * w; aacc += a.rgb * w; wsum += w;
    }
  }
  if (wsum < 1e-4f) return o;
  for (int a = 0; a < 6; a++) { o.c[a] = acc[a] / wsum; o.oa[a] = oacc[a] / wsum * 0.5f; } o.alb = aacc / wsum; o.w = 1; return o;
}
// 코사인 가중 열림 (0..1): 축 값을 법선 제곱으로 섞음 (Half-Life 2 ambient cube 식)
inline float occAlb(const thread ProbeS &P, float3 n) { float3 n2 = n * n; return n2.x * (n.x >= 0 ? P.oa[0] : P.oa[1]) + n2.y * (n.y >= 0 ? P.oa[2] : P.oa[3]) + n2.z * (n.z >= 0 ? P.oa[4] : P.oa[5]); }   // 법선 반구 안 가린 면 알베도 (휘도)
inline float visCos(const thread ProbeS &P, float3 n) { float3 n2 = n * n; return saturate(n2.x * (n.x >= 0 ? P.c[0] : P.c[1]) + n2.y * (n.y >= 0 ? P.c[2] : P.c[3]) + n2.z * (n.z >= 0 ? P.c[4] : P.c[5])); }

// 하늘 방향 빛 (경로 추적 첫 광선과 같음: 하늘 + 구름 + 해 원반)
inline float3 skyColor(constant Uniforms &U, texture2d<float> transLUT, texture2d<float> skyLUT, float3 rd, float jit, int N, bool sunDisk) {
  float3 sunD = U.sunDir.xyz; float cosSunR = cos(U.sunDir.w);
  float3 sky = skyRadiance(skyLUT, rd, sunD) * U.sunIllum.rgb;
  float4 cl = cloudLayer(U, transLUT, skyLUT, rd, sunD, jit, N); sky = sky * cl.w + cl.rgb * U.sunIllum.rgb;
  sky += float3(0.012f, 0.008f, 0.0055f) * (0.3f + 0.7f * saturate(1 - rd.y)) * U.sunIllum.w;
  if (sunDisk && dot(rd, sunD) > cosSunR) {
    float sunOmega = 2 * PI * (1 - cosSunR); float3 sunL = sunRadianceScale(U, transLUT, sunD) / sunOmega;
    float mu = sqrt(saturate(1 - pow(acos(saturate(dot(rd, sunD))) / U.sunDir.w, 2.0f)));
    sky += sunL * pow(float3(mu), float3(0.48f, 0.41f, 0.32f)) * 1.17f * cl.w;
  }
  return sky;
}

// 가시성 한 화소 -> 맞은 점 (화소 광선과 삼각형 교차로 무게 중심)
inline bool visHit(const thread RScene &S, device const RInst *raws, device const uint *tab, uint2 v, float3 ro, float3 rd, thread HitRec &h) {
  if (v.x == 0xFFFFFFFFu) return false;
  h.inst = v.x & 0x3FFFFu; uint t = (v.x >> 18) | ((v.y >> 24) << 14); uint prim = v.y & 0xFFFFFFu;
  // 표: [개수, (시작 삼각형, 묶음) ...] 에서 시작 <= prim 인 마지막 줄 (이분 찾기)
  uint n = tab[t], lo = 0, hi = n - 1;
  while (lo < hi) { uint mid = (lo + hi + 1) >> 1; if (tab[t + 1 + mid * 2] <= prim) lo = mid; else hi = mid - 1; }
  h.sub = tab[t + 2 + lo * 2]; h.prim = prim - tab[t + 1 + lo * 2];
  RInst r = raws[h.inst]; h.M = float4x3(float3(r.c0), float3(r.c1), float3(r.c2), float3(r.c3));
  SubMesh sm = S.subs[h.sub]; uint base = sm.indexOffset + h.prim * 3;
  float3 p0 = h.M * float4(float3(S.pos[S.indices[base] + sm.vertexBase]), 1), p1 = h.M * float4(float3(S.pos[S.indices[base + 1] + sm.vertexBase]), 1), p2 = h.M * float4(float3(S.pos[S.indices[base + 2] + sm.vertexBase]), 1);
  // 뮐러-트룸보어 (평행이어도 무게 중심은 평면 사영으로)
  float3 e1 = p1 - p0, e2 = p2 - p0, pv = cross(rd, e2); float det = dot(e1, pv);
  if (abs(det) < 1e-12f) { h.bc = float2(1.0f / 3); h.dist = length((p0 + p1 + p2) / 3 - ro); return true; }
  float inv = 1 / det; float3 tv = ro - p0; float u = dot(tv, pv) * inv; float3 qv = cross(tv, e1); float w = dot(rd, qv) * inv;
  h.dist = max(dot(e2, qv) * inv, 1e-3f);
  // 화소 가운데가 삼각형 밖이면 (가장자리 화소) 안쪽으로 묶음
  u = saturate(u); w = saturate(w); if (u + w > 1) { float s = u + w; u /= s; w /= s; }
  h.bc = float2(u, w);
  return true;
}

kernel void rasterShade(uint2 gid [[thread_position_in_grid]],
                        constant Uniforms &U [[buffer(0)]],
                        device const InstData *insts [[buffer(2)]], device const SubMesh *subs [[buffer(3)]], device const Material *mats [[buffer(4)]],
                        device const uint *indices [[buffer(5)]], device const packed_float3 *pos [[buffer(6)]], device const VAttr *attrs [[buffer(7)]],
                        device const TexSet *texsets [[buffer(8)]], device const Material *classMats [[buffer(9)]], device const Lamp *lamps [[buffer(11)]],
                        device const RInst *raws [[buffer(12)]], constant RShade &R [[buffer(13)]], device const SkyAmb &A [[buffer(14)]], device const uint *tab [[buffer(15)]],
                        texture2d<float> transLUT [[texture(0)]], texture2d<float> msLUT [[texture(1)]], texture2d<float> skyLUT [[texture(2)]],
                        texture2d<float, access::write> outColor [[texture(3)]], texture2d<float, access::write> outMotion [[texture(5)]],
                        texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]],
                        texture2d<uint, access::read> vis [[texture(13)]], texture2d<uint, access::read> gvis [[texture(15)]],
                        depth2d_array<float> shadowMap [[texture(16)]], texture3d<float> probeV [[texture(17)]], texture3d<float> probeA [[texture(18)]], texture2d<float> probeB [[texture(19)]], texture3d<float> probeV2 [[texture(20)]], texture3d<float> probeV3 [[texture(21)]], texturecube<float> skyIrr [[texture(22)]],
                        depth2d<float, access::read> depthT [[texture(23)]], texture2d<float> prevC [[texture(24)]], texture2d<float> aoT [[texture(25)]], texturecube<float> skyRad [[texture(26)]]) {
  if (gid.x >= U.size.x || gid.y >= U.size.y) return;
  RScene S{insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, U.night.x > 0 ? float2(U.night.z, U.night.w) : float2(0), int(U.camUp.w), (U.flags >> 8)};
  float2 ndc = ((float2(gid) + 0.5f + U.jitter) / float2(U.size)) * 2 - 1; ndc.y = -ndc.y;
  float3 rd = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w));
  float3 ro = U.camPos.xyz;
  float3 sunD = U.sunDir.xyz;
  float3 sunE = sunRadianceScale(U, transLUT, sunD);
  float pixAngle = 2 * U.camPos.w / float(U.size.y);
  uint hh = pcg(gid.x * 1973u + gid.y * 9277u + U.frame * 26699u); float dith = float(hh & 1023u) / 1023.0f;

  float3 L = 0; float3 gP = ro + rd * 1e5f; float primT = -1;
  HitRec h;
  bool hit = visHit(S, raws, tab, vis.read(gid).xy, ro, rd, h);
  if (!hit) {
    L = skyColor(U, transLUT, skyLUT, rd, dith, 24, true);
  } else {
    uint pf = U.flags >> 8;   // 시험 깃발 (CAU_PERF / rtcap --rcfg): 256 질감 끔, 512 대기 원근 끔, 2048 프로브 끔, 4096 둘레 해 몫 끔, 8192 정반사 하늘 끔
    Surf s = surfaceCore(S, h, ro, rd, (pf & 256u) ? -1.0f : h.dist * pixAngle, float2(-1));
    gP = s.p; primT = h.dist;
    uint dbgm = (U.flags >> 4) & 15u;
    if (dbgm == 11u || dbgm == 12u || dbgm == 13u) { s.base = 1; s.metal = 0; s.rough = 1; s.ftint = 0; s.emis = 0; s.flags &= ~(F_LEAF | F_COAT | F_WINDOW); s.kind = 0; }   // 측정: 첫 면 = 흰 확산 (경로 추적 dbg 11 / 12 와 같음)
    float3 v = -rd; float NoV = max(dot(s.n, v), 1e-4f);
    Lobe lb = lobe(s, NoV);
    // 해
    float sh = 0;
    if (sunD.y > -0.02f) {
      float3 nsh = dot(s.ng, sunD) > 0 ? s.ng : -s.ng;
      sh = sunShadow(R, shadowMap, s.p, nsh, sunD, dith * 6.2832f) * cloudShadow(U, s.p, sunD);
      if (dbgm != 12u && dbgm != 13u) L += evalBRDF(s, lb, v, sunD) * sunE * sh;
    }
    // 하늘 / 되비침 (프로브 가림)
    ProbeS pr; if (pf & 2048u) { for (int a = 0; a < 6; a++) { pr.c[a] = 0.5f; pr.oa[a] = 0.15f; } pr.alb = 0.15f; pr.w = 0; } else pr = probeSample(R, probeV, probeV2, probeV3, probeA, probeB, s.p, s.n);
    if (R.tune.w > 0.5f) { pr.w = 0; }   // 시험: 가림 끔 (열린 땅)
    // 가린 면 (둘레 땅 / 벽 / 잎) 이 해를 받는 몫: 법선 쪽 (조금 아래로 기운) 1.5 / 4 / 8 m 세 점의 그림자 지도 값 (화소마다 흔들어 시간 확대가 평균)
    float fsun = 0;
    { float3 dirO = normalize(s.n + float3(0, -0.6f, 0) * (1 - abs(s.n.y))); float3 t1, b1; basis(dirO, t1, b1);
      const float rr[3] = { 1.5f, 4.0f, 8.0f };
      for (int k = 0; k < ((pf & 4096u) ? 0 : 3); k++) { float a = (dith + float(k) * 0.333f) * 6.2832f; float3 qp = s.p + dirO * rr[k] + (t1 * cos(a) + b1 * sin(a)) * (rr[k] * 0.5f); fsun += sunShadow1(R, shadowMap, qp); }
      fsun = (pf & 4096u) ? 0.5f : fsun / 3.0f; }
    float3 occT = pr.alb / max(luminance(pr.alb), 1e-3f);   // 가린 면 색조 (평균 색 / 휘도)
    float3 occL = A.sunH.rgb * fsun * R.tune.x * (dbgm == 13u ? 0.0f : 1.0f) + A.skyH.rgb * R.tune.y;   // 가린 면이 받는 조도 (해 받는 몫 x 수평 해 조도 + 하늘 몫)
    float3 occE = occT * occL * 0.15f;   // 반사 쪽 (정반사 가림) 용 평균
    auto indirect = [&](float3 n) {
      float vc = pr.w > 0 ? visCos(pr, n) : (1 + n.y) * 0.5f;
      float ref = max((1 + n.y) * 0.5f, 0.05f);   // 평평한 땅의 열림 (하늘 조도 큐브는 위 반구만 담음)
      constexpr sampler cs(filter::linear);
      return skyIrr.sample(cs, n).rgb * saturate(vc / ref) + occT * occL * occAlb(pr, n) * (1 - vc);
    };
    float ao = R.tune2.w > 0.5f ? aoT.read(gid).r : 1.0f;   // GTAO (가까운 가림)
    float3 Ed = indirect(s.n) * ao;
    float3 kd = (1 - F_Schlick(lb.f0, NoV));
    L += lb.diff * Ed * kd / PI;
    if (lb.pT > 0) L += lb.trans * indirect(-s.n) * ao * kd / PI;
    // 정반사: 하늘 (+ 땅 반사) x 방향 가림
    {
      float3 r = reflect(rd, s.n); float3 rr = r; if (rr.y < 0.01f) rr.y = 0.01f; rr = normalize(rr);
      constexpr sampler cs2(filter::linear);
      float3 Ls = r.y > 0 ? ((s.rough > 0.45f || (pf & 8192u)) ? skyIrr.sample(cs2, r).rgb / PI : skyRad.sample(cs2, rr).rgb) : occE / PI;   // 거친 면: 조도 큐브 (흐린 하늘빛, 싸게)
      float so = pr.w > 0 ? mix(1.0f, saturate(visCos(pr, r) / max((1 + r.y) * 0.5f, 0.05f)), R.tune2.x) : 1.0f;
      if (r.y > 0) Ls = mix(occE / PI, Ls, so);
      so = saturate(pow(NoV + ao, exp2(-16.0f * s.rough - 1.0f)) - 1 + ao); Ls *= so;   // GTAO 정반사 가림 (Lagarde 2014)
      if (s.rough < 0.35f) { float4 sr = ssrTrace(R, U, depthT, prevC, s.p + s.ng * 0.02f, r, dith); Ls = mix(Ls, sr.rgb, sr.a * saturate((0.35f - s.rough) / 0.15f)); }   // 매끈한 면: 화면 공간 반사
      float3 spec = envBRDF(lb.f0, s.rough, NoV);
      if (s.flags & F_COAT) spec += F_Schlick(float3(0.04f), NoV);
      L += spec * Ls;
    }
    L += s.emis * U.sunIllum.w;
    { uint dbg = (U.flags >> 4) & 15u;   // 측정용 (CAU_DBG + CAU_LIN): 10 하늘 열림 (위 / 법선), 11 해 그림자, 12 프로브 무게, 13 간접 조도 / 직접
      if (dbg == 10u) L = float3(pr.w > 0 ? visCos(pr, s.n) : -1, pr.w > 0 ? visCos(pr, float3(0, 1, 0)) : -1, fsun) * 16;
      if (dbg == 14u) { float vc = pr.w > 0 ? visCos(pr, s.n) : (1 + s.n.y) * 0.5f; float ref = max((1 + s.n.y) * 0.5f, 0.05f); constexpr sampler cs(filter::linear); L = float3(luminance(skyIrr.sample(cs, s.n).rgb) * saturate(vc / ref), luminance(occL) * occAlb(pr, s.n) * (1 - vc), vc) / float3(max(luminance(sunE), 1e-4f), max(luminance(sunE), 1e-4f), 1) * 16; }
      if (dbg == 15u) L = float3(fsun, occAlb(pr, s.n) * 2, luminance(A.skyH.rgb) / max(luminance(sunE), 1e-4f)) * 16;
    }
    // 밤 등 (그림자 없음)
    int nlamp = int(U.night.y);
    if (U.night.x > 0) for (int i = 0; i < nlamp; i++) {
      Lamp Lm = lamps[i]; float3 d = Lm.posFlux.xyz - s.p; float d2 = max(dot(d, d), 0.04f); if (d2 > 2500) continue;
      float3 Ld = d * rsqrt(d2); float down = max(Ld.y, 0.0f);
      float I = Lm.posFlux.w * (0.7f * down / PI + 0.3f / (4 * PI));
      L += evalBRDF(s, lb, v, Ld) * Lm.colRad.rgb * (I / d2) * U.sunIllum.w;
    }
    // 유리 / 물 한 겹 (불투명 면 앞)
    HitRec g;
    if (visHit(S, raws, tab, gvis.read(gid).xy, ro, rd, g) && g.dist < h.dist + 1e-3f) {
      Surf gs = surfaceCore(S, g, ro, rd, g.dist * pixAngle, float2(-1));
      primT = g.dist;
      float c = saturate(dot(gs.n, v));
      float3 r = reflect(rd, gs.n); float3 rr = r; if (rr.y < 0.01f) rr.y = 0.01f; rr = normalize(rr);
      ProbeS gp = probeSample(R, probeV, probeV2, probeV3, probeA, probeB, gs.p, gs.n);
      float so = gp.w > 0 ? mix(1.0f, saturate(visCos(gp, r) / max((1 + r.y) * 0.5f, 0.05f)), R.tune2.x) : 1.0f;
      constexpr sampler cs3(filter::linear);
      float3 Lr = r.y > 0 ? mix(occE / PI, skyRad.sample(cs3, rr).rgb, so) : occE / PI;
      { float4 sr = ssrTrace(R, U, depthT, prevC, gs.p + gs.ng * 0.02f, r, dith); Lr = mix(Lr, sr.rgb, sr.a); }   // 물 / 유리: 화면 공간 반사 (나무 / 건물이 비침)
      if (gs.flags & F_WATER) {
        float Rf = F_Dielectric(c, 1.0f / 1.333f);
        float dw = max(h.dist - g.dist, 0.0f); float3 st = WSIG_A + WSIG_S, Tr = exp(-st * dw);
        float shw = sunShadow(R, shadowMap, gs.p, float3(0, 1, 0), sunD, dith * 6.2832f) * cloudShadow(U, gs.p, sunD);
        float3 wE = sunE * max(sunD.y, 0.0f) * shw + shIrradiance(A, float3(0, 1, 0));
        float3 Lt = L * Tr + (1 - Tr) * (WSIG_S / st) * wE * (1.0f / (4 * PI));
        L = Rf * Lr + (1 - Rf) * Lt;
      } else if ((gs.flags & F_GLASS) && !(gs.kind == 11 && fract(dot(gs.p.xz, normalize(float2(-gs.ng.z, gs.ng.x))) / 0.11f) >= 0.16f)) {
        float Rf = F_Dielectric(c, 1.0f / 1.5f); Rf = 2 * Rf / (1 + Rf);
        L = Rf * Lr + (1 - Rf) * L * mix(float3(1), gs.base, 0.6f);
      }
      gP = gs.p;
    }
  }
  // 대기 원근 (첫 면까지)
  if (U.params.z > 0 && primT > 0 && !((U.flags >> 8) & 512u)) {
    AtmoParams AP = atmoParams(U.atmo.w);
    float3 o = float3(0, AP.Rg + U.atmo.z, 0), tr;
    float3 ins = integrateScatter(AP, transLUT, msLUT, o, rd, primT * 1e-3f, sunD, 8, tr) * U.sunIllum.rgb;
    L = L * tr + ins;
  }
  L = min(L, float3(64.0f)); if (any(isnan(L)) || any(isinf(L))) L = 0;
  outColor.write(float4(L, 1), gid);
  float4 cc = U.viewProj * float4(gP, 1), pc = U.prevViewProj * float4(gP, 1);
  if (!hit) { cc = U.viewProj * float4(rd * 1e5f + ro, 1); pc = U.prevViewProj * float4(rd * 1e5f + ro, 1); }
  float2 mv = (pc.xy / pc.w - cc.xy / cc.w) * float2(0.5f, -0.5f) * float2(U.size);
  outMotion.write(float4(mv, 0, 0), gid);
}
