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
  float4 reflC;           // 12-06 반사 큐브: xyz = 가운데, w = 씀
  float4 tune3;           // x = 잎 그림자 법선 밀기 (텍셀 배수), y = 잎 깊이 치우침 배수, z = 그림자 깊이 치우침 (m), w = 하드웨어 기울기 치우침 상한 (텍셀)
};

// 깊이 버퍼 화소 -> 세계 / 보기 공간 자리 (역 Z 무한 투영)
inline float3 depthWorld(constant RShade &R, float2 uv, float d) { float4 w = R.invVpJ * float4(uv.x * 2 - 1, 1 - uv.y * 2, d, 1); return w.xyz / w.w; }

// --- GTAO (Jimenez 2016, XeGTAO 식): 화면 공간 가까운 가림 (반지름 R m). 프레임마다 조각 방향 2 개를 돌려 시간 확대가 평균 ---
kernel void gtao(constant Uniforms &U [[buffer(0)]], constant RShade &R [[buffer(13)]], depth2d<float, access::read> D [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 oid [[thread_position_in_grid]]) {
  // 12-05 밤: 출력이 반 해상도면 출력 칸 q 는 깊이 화소 2q 에서 잼 (셰이딩이 깊이 맞춰 키움). 반 해상도로 M1 1.9 ms 를 약 1/4 로
  uint2 sz = uint2(D.get_width(), D.get_height()); if (oid.x >= out.get_width() || oid.y >= out.get_height()) return;
  uint sc = sz.x > out.get_width() ? 2u : 1u; uint2 gid = min(oid * sc, sz - 1);
  float d0 = D.read(gid); if (d0 <= 0) { out.write(float4(1), oid); return; }
  float2 px = 1.0f / float2(sz); float2 uv0 = (float2(gid) + 0.5f) * px;
  float3 P = (R.view * float4(depthWorld(R, uv0, d0), 1)).xyz;
  // 깊이로 법선 (가까운 쪽 이웃)
  auto vp = [&](int2 o) { uint2 q = uint2(clamp(int2(gid) + o, int2(0), int2(sz) - 1)); float d = D.read(q); return (R.view * float4(depthWorld(R, (float2(q) + 0.5f) * px, max(d, 1e-7f)), 1)).xyz; };
  float3 dxp = vp(int2(1, 0)) - P, dxn = P - vp(int2(-1, 0)), dyp = vp(int2(0, 1)) - P, dyn = P - vp(int2(0, -1));
  float3 dx = abs(dxp.z) < abs(dxn.z) ? dxp : dxn, dy = abs(dyp.z) < abs(dyn.z) ? dyp : dyn;
  float3 N = normalize(cross(dy, dx)); float3 V = normalize(-P); if (dot(N, V) < 0) N = -N;
  float rad = R.projP.w; float radPx = rad * R.projP.y * 0.5f * float(sz.y) / max(-P.z, 1e-3f);
  if (radPx < 1.5f) { out.write(float4(1), oid); return; }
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
  out.write(float4(saturate(vis / float(NS))), oid);
}

// --- 화면 공간 반사 (SSR): 세계 공간으로 광선을 늘려 가며 깊이 버퍼와 비교, 맞으면 앞 프레임 색 (움직임 되돌려) ---
inline float4 ssrTrace(constant RShade &R, constant Uniforms &U, depth2d<float, access::read> D, texture2d<float> prevC, float3 p, float3 r, float dith) {
  if (R.tune2.z < 0.5f) return 0;
  uint2 sz = uint2(D.get_width(), D.get_height());
  float t = 0.25f + 0.25f * dith, tp = 0; float3 hp = 0; bool hit = false;
  const float4 c0 = R.vpJ * float4(p, 1), cr = R.vpJ * float4(r, 0);   // 12-05 밤: 곧은 광선 위 점은 클립 좌표에서도 곧음 -> 걸음마다 행렬 곱 대신 곱셈-덧셈 하나 (결과 같음)
  auto behind = [&](float tt, thread float &gap) {   // 광선 점이 깊이 버퍼 면 뒤인가 (gap = 광선 거리 - 면 거리)
    float4 c = c0 + cr * tt; if (c.w <= 0.05f) { gap = -1; return false; }
    float2 uv = float2(c.x / c.w * 0.5f + 0.5f, 0.5f - c.y / c.w * 0.5f); if (any(uv < 0) || any(uv > 1)) { gap = -2; return false; }
    float sd = D.read(uint2(uv * float2(sz))); float sl = sd > 0 ? R.projP.z / sd : 1e9f; gap = c.w - sl; return gap > 0.03f; };
  // 12-05: 걸음이 커서 나무를 건너뛰면 '면 뒤 깊음' 으로 버렸음 (물 화소 SSR 맞음 20 %) -> 앞 -> 뒤로 바뀐 걸음마다 이분 찾기로 경계를 찾고 그 자리 두께를 봄
  for (int k = 0; k < 28; k++) {
    float gap; bool b = behind(t, gap);
    if (gap == -1 || gap == -2) break;
    if (b) {
      float a = tp, bb = t;
      for (int j = 0; j < 6; j++) { float m = (a + bb) * 0.5f; float g2; if (behind(m, g2)) bb = m; else a = m; }
      float g3; behind(bb, g3); float4 cb = c0 + cr * bb;
      if (g3 < max(0.35f, cb.w * 0.025f)) { hp = p + r * bb; hit = true; break; }   // 얇은 경계 = 맞음, 아니면 물체 뒤를 지나감 -> 계속
    }
    tp = t; t = t * 1.25f + 0.08f;
  }
  if (!hit) return 0;
  float4 pc = U.prevViewProj * float4(hp, 1); float2 uv = float2(pc.x / pc.w * 0.5f + 0.5f, 0.5f - pc.y / pc.w * 0.5f);
  if (pc.w <= 0 || any(uv < 0) || any(uv > 1)) return 0;
  float2 e = min(uv, 1 - uv); float fade = saturate(min(e.x, e.y) * 12.0f) * saturate(1.5f - dot(r, normalize(hp - U.camPos.xyz)) * 0.5f);
  constexpr sampler ls(filter::linear, address::clamp_to_edge);
  return float4(prevC.sample(ls, uv).rgb, fade);
}

// --- 12-06 반사 큐브 (카메라 자리, 한 장에 한 면) + 거리 큐브: 반사 광선을 따라 걸으며 큐브 가운데에서 본 그 방향 거리와 비교 (Szirmay-Kalos et al. 2005 거리 임포스터),
//  넘는 곳을 할선으로 다듬어 그 점 방향의 색. 못 맞히면 (하늘 / 먼 것) 광선 방향 그대로. 두께 시험: 크게 넘으면 가린 것 뒤를 지나는 것으로 보고 계속 ---
kernel void reflDistK(constant RShade &R [[buffer(13)]], depth2d<float, access::read> D [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
  uint2 sz = uint2(D.get_width(), D.get_height()); if (gid.x >= sz.x || gid.y >= sz.y) return;
  float d = D.read(gid); float dist = 60000.0f;
  if (d > 0) { float2 uv = (float2(gid) + 0.5f) / float2(sz); dist = min(length(depthWorld(R, uv, d) - R.reflC.xyz), 60000.0f); }
  out.write(float4(dist), gid);
}
constant bool kGlassLayer [[function_constant(0)]];   // 12-05 밤: 시험 / 나눔용 (유리 / 물 층 코드를 빼고 컴파일)
constant bool kReflBilin0 [[function_constant(2)]];   // 12-06 반사 거리 쌍선형 (CAU_REFLBILIN=0 = 가장 가까운 텍셀)
constant float kReflJit0 [[function_constant(3)]];  // 12-06 반사 색 조회 흔들기 세기 (텍셀, 0 = 끔)
constant bool kReflBilin = is_function_constant_defined(kReflBilin0) ? kReflBilin0 : true;
constant float kReflJit = is_function_constant_defined(kReflJit0) ? kReflJit0 : 1.0f;
constant int kReflIter0 [[function_constant(4)]];
constant int kReflIter = is_function_constant_defined(kReflIter0) ? kReflIter0 : 12;   // 12-06 할선 횟수 (CAU_REFLITER)
// 거리 읽기: 이어진 면은 쌍선형 (가장 가까운 텍셀이면 맞은 거리가 계단으로 움직여 비친 건물 가장자리가 계단짐), 앞 / 뒤 경계 (네 텍셀 차가 큼) 는 섞지 않고 가까운 쪽
inline float reflDistAt(texturecube<float> Dc, float3 d) {
  constexpr sampler ls(filter::linear, address::clamp_to_edge); constexpr sampler ns(filter::nearest, address::clamp_to_edge);
  if (!kReflBilin) return Dc.sample(ns, d).r;
  float4 g = Dc.gather(ns, d); float mn = min(min(g.x, g.y), min(g.z, g.w)), mx = max(max(g.x, g.y), max(g.z, g.w));
  return mx - mn > 0.08f * mn + 0.25f ? mn : Dc.sample(ls, d).r;
}
// jit: 화소 / 장마다 다른 -0.5~0.5 (텍셀 단위) -> 색 조회를 텍셀 안에서 흔들어 MetalFX 가 장 사이로 모아 128² 계단을 풀게 함
inline float4 reflCubeTrace(constant RShade &R, texturecube<float> C, texturecube<float> Dc, float3 p, float3 r, float rough, float2 jit) {
  constexpr sampler ls(filter::linear, mip_filter::linear, address::clamp_to_edge);
  float3 c = R.reflC.xyz; float lod = clamp(rough * 14.0f, 0.0f, 6.0f);
  float tx = 2.0f / float(C.get_width());   // 큐브 텍셀 각 (가운데)
  auto jd = [&](float3 d) { float3 u, v; basis(normalize(d), u, v); return d + (u * jit.x + v * jit.y) * (tx * length(d)); };
  float tPrev = 0, fPrev = -1, tLast = 0;
  float t = 0.35f;
  for (int k = 0; k < 14; k++) {
    float3 x = p + r * t, d = x - c; float l = length(d); float fv = l - reflDistAt(Dc, d);
    if (fv > 0) {
      if (fv < (t - tLast) + 0.5f) {   // 이번 걸음 안에서 면을 넘음 = 맞음 -> 할선으로 다듬음 (더 크게 넘으면 큐브 가운데에서 보이는 앞 물체 뒤를 지나는 것)
        float a = tPrev, b = t, fa = fPrev, fb = fv;
        // 할선 (Illinois: 한쪽만 계속 바뀌면 다른 쪽 값을 반으로) 12 번 (유리 영역 ꟻLIP 2 번 0.263, 6 번 0.259, 12 번 0.250). 두 번이면 걸음 칸 (최대 0.6 t) 안에서 덜 수렴해 유리판마다 비친 높이가 어긋났음
        int side = 0;
        for (int j = 0; j < kReflIter; j++) { float m = b - fb * (b - a) / (fb - fa); float3 dm = p + r * m - c; float fm = length(dm) - reflDistAt(Dc, dm);
          if (fm > 0) { b = m; fb = fm; if (side == 1) fa *= 0.5f; side = 1; } else { a = m; fa = fm; if (side == -1) fb *= 0.5f; side = -1; } }
        return float4(C.sample(ls, jd(p + r * b - c), level(lod)).rgb, 1);
      }
    } else { tPrev = t; fPrev = fv; }
    tLast = t; t *= 1.6f;
  }
  // 못 맞힘: 끝점 (약 160 m) 방향을 큐브 가운데에서 봐도 멀리 트였으면 그 색 (하늘 / 먼 것), 앞 물체에 가렸으면 큐브에 없는 정보 -> 쓰지 않음 (하늘 큐브 / SSR 그대로)
  float3 de = p + r * tLast - c; float le = length(de);
  if (reflDistAt(Dc, de) > 0.6f * le) return float4(C.sample(ls, jd(de), level(lod)).rgb, 1);
  return 0;
}

// 하늘빛 SH (L2, 9 x rgb) + 수평면 해 조도 + 수평면 하늘 조도. 해가 바뀔 때 GPU 가 다시 셈 (skySH 커널)
struct SkyAmb { float4 sh[9]; float4 sunH; float4 skyH; float4 M[36]; };   // M[a * 6 + b] = 하늘빛 x 가림 꽃잎 b x 코사인 축 a (skyAmbM, 12-05)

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

// 12-05: 방향 있는 하늘 가림 표 (6 x 6). M_ab = ∫ L(ω) B_b(ω) max(0, a·ω) dω, B_b = max(0, b·ω)² (ambient cube 꽃잎, 합 = 1).
//  프로브 축 열림 c_a = (1/π)∫ V max(0, a·ω) 를 꽃잎 무게 v 로 풀면 (rasterShade) 가린 쪽 하늘빛을 그쪽 몫으로 뺌: 해 둘레 / 지평선이 밝은 낮은 해에서
//  건물이 가린 밝은 하늘을 평균으로 빼던 것 (해 진 뒤 그늘 거리 벽 / 차가 경로 추적의 1.6~1.8 배, 덜 파람) 을 고침. 고른 하늘이면 옛 식 (vc / ref) 과 같음
constant float3 AX6[6] = { float3(1, 0, 0), float3(-1, 0, 0), float3(0, 1, 0), float3(0, -1, 0), float3(0, 0, 1), float3(0, 0, -1) };
kernel void skyAmbM(device SkyAmb &out [[buffer(1)]], texturecube<float> skyRad [[texture(0)]], uint t [[thread_index_in_threadgroup]]) {
  if (t >= 36u) return;
  uint a = t / 6u, b = t % 6u; constexpr sampler cs(filter::linear);
  float3 acc = 0;
  for (uint k = 0; k < 1024u; k++) {
    float z = (float(k) + 0.5f) / 1024.0f, r = sqrt(max(0.0f, 1 - z * z)), ph = float(k) * 2.39996323f;
    float3 d = float3(r * cos(ph), z, r * sin(ph));   // 위 반구 고르게
    float bb = max(0.0f, dot(d, AX6[b])), ca = max(0.0f, dot(d, AX6[a]));
    if (bb * ca <= 0) continue;
    acc += skyRad.sample(cs, d).rgb * (bb * bb * ca);
  }
  out.M[t] = float4(acc * (2 * PI / 1024.0f), 0);
}
// 12-05 밤: 대기 원근 froxel LUT. (x, y) = 화면 방향 32 x 32, z = 거리 32 칸 (d = (k+1)/32)^2 x 32 km). 칸마다 integrateScatter 8 걸음 (화소마다 하던 것과 같은 식)
constant float AP_DMAX = 32.0f; constant float AP_N = 32.0f;
kernel void apLUT(constant Uniforms &U [[buffer(0)]], texture2d<float> transLUT [[texture(0)]], texture2d<float> msLUT [[texture(1)]],
                  texture3d<float, access::write> outI [[texture(2)]], texture3d<float, access::write> outT [[texture(3)]], uint3 g [[thread_position_in_grid]]) {
  if (g.x >= 32 || g.y >= 32 || g.z >= 32) return;
  float2 ndc = ((float2(g.xy) + 0.5f) / 32.0f) * 2 - 1; ndc.y = -ndc.y;
  float3 rd = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w));
  AtmoParams AP = atmoParams(U.atmo.w); float3 o = float3(0, AP.Rg + U.atmo.z, 0), tr;
  float w = (float(g.z) + 1) / AP_N;
  float3 ins = integrateScatter(AP, transLUT, msLUT, o, rd, w * w * AP_DMAX, U.sunDir.xyz, 8, tr) * U.sunIllum.rgb;
  outI.write(float4(ins, 1), g); outT.write(float4(tr, 1), g);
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
inline float sunShadow(constant RShade &R, depth2d_array<float> SM, float3 p, float3 ng, float3 sunD, float ditherA, float3 push = float3(1.5f, 0.5f, 1.0f)) {
  constexpr sampler cs(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
  int nc = int(R.tune.z);
  for (int c = 0; c < nc; c++) {
    if (R.shadowInfo[c].z < 0.5f) continue;
    float tx = R.shadowInfo[c].x;
    float3 q = p + ng * (tx * push.x) + sunD * (tx * push.y);   // 법선 밀기 (텍셀 크기 비례)
    float4 cp = R.shadowVP[c] * float4(q, 1);
    float2 uv = cp.xy * float2(0.5f, -0.5f) + 0.5f;
    float e = max(abs(cp.x), abs(cp.y));
    if (e > 0.97f || cp.z <= 0 || cp.z >= 1) continue;
    float z = cp.z - R.shadowInfo[c].y * push.z;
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

// 12-06 화면 공간 해 그림자 (Bend Studio, SIGGRAPH 2023 의 단순판): 잎 화소에서 해 쪽으로 2 m 를 8 걸음, 깊이 버퍼에 앞에 있는 면 (두께 0.5 m 안) 이 있으면 그림자.
//  중간~먼 수관은 그림자 지도 텍셀 (캐스케이드 1 = 5.5 cm, 2 = 21 cm) 이 잎보다 굵어 수관 속 잎이 해를 너무 받음 (연못 수관 선형 1.35 배)
inline float leafSSS(constant RShade &R, depth2d<float, access::read> D, float3 p, float3 sunD, float dith) {
  uint2 sz = uint2(D.get_width(), D.get_height());
  float4 c0 = R.vpJ * float4(p, 1), cs = R.vpJ * float4(sunD, 0);
  for (int k = 0; k < 8; k++) {
    float t = (float(k) + dith) * 0.25f;
    float4 c = c0 + cs * t; if (c.w <= 0.05f) break;
    float2 uv = float2(c.x / c.w * 0.5f + 0.5f, 0.5f - c.y / c.w * 0.5f); if (any(uv < 0) || any(uv > 1)) break;
    float sd = D.read(uint2(uv * float2(sz))); if (sd <= 0) continue;
    float gap = c.w - R.projP.z / sd;   // 광선 점이 깊이 면보다 얼마나 뒤
    if (gap > 0.02f + 0.004f * c.w && gap < 0.5f) return 0;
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
struct ProbeS { float c[6]; float oa[6]; float os[6]; float3 alb; float w; float cb[6]; float wb; float nUsed; float2 tr; };   // tr = 위 / 옆 가린 면 잎 투과 알베도 (12-05)
inline float probeLevelOf(constant RShade &R, float h) {   // 땅 위 높이 -> 층 (소수)
  int nl = int(R.probeDims.z);
  float prev = R.probeLevels[0][0]; if (h <= prev) return 0;
  for (int k = 1; k < nl; k++) { float y = R.probeLevels[k >> 2][k & 3]; if (h <= y) return float(k - 1) + (h - prev) / (y - prev); prev = y; }
  return float(nl - 1);
}
inline ProbeS probeSample(constant RShade &R, texture3d<uint> K1, texture3d<uint> K2, texture2d<float> PB, float3 p, float3 n) {
  ProbeS o; for (int a = 0; a < 6; a++) { o.c[a] = a == 3 ? 0.0f : (a == 2 ? 1.0f : 0.5f); o.oa[a] = 0.15f; o.os[a] = 0; } o.alb = float3(0.15f); o.w = 0; o.tr = 0;   // 없음 = 평평한 열린 땅
  if (R.probeDims.w == 0u) return o;
  float3 q = p + n * 0.4f;   // 법선 쪽으로 밀어 벽 속 / 뒤 칸을 덜 봄
  float2 g = (q.xz - R.probeOrigin.xy) / R.probeOrigin.z;
  int nx = int(R.probeDims.x), nz = int(R.probeDims.y), nl = int(R.probeDims.z);
  if (g.x < 0 || g.y < 0 || g.x > float(nx - 1) || g.y > float(nz - 1)) return o;
  int2 i0 = int2(floor(g)); float2 f = g - float2(i0);
  float acc[6] = {0, 0, 0, 0, 0, 0}, oacc[6] = {0, 0, 0, 0, 0, 0}, sacc[6] = {0, 0, 0, 0, 0, 0}; float3 aacc = 0; float wsum = 0; float2 tacc = 0; o.wb = 0; o.nUsed = 0; for (int a = 0; a < 6; a++) o.cb[a] = 0;
  for (int dz = 0; dz < 2; dz++) for (int dx = 0; dx < 2; dx++) {
    int ix = min(i0.x + dx, nx - 1), iz = min(i0.y + dz, nz - 1);
    float base = PB.read(uint2(ix, iz)).r;
    if (q.y < base - 0.3f) continue;   // 기둥 바닥이 이 점보다 높음 (건물 지붕 / 높은 단 위 기둥): 그 칸들은 이 점과 다른 곳 (벽 앞 점이 지붕 위 열린 칸을 섞어 밝았음)
    float lv = probeLevelOf(R, q.y - base); int l0 = int(floor(lv)); float fl = lv - float(l0);
    float wxz = (dx ? f.x : 1 - f.x) * (dz ? f.y : 1 - f.y);
    for (int dl = 0; dl < 2; dl++) {
      int l = min(l0 + dl, nl - 1); float w = wxz * (dl ? fl : 1 - fl);
      if (w <= 1e-4f) continue;
      uint4 k1 = K1.read(uint3(ix, iz, l)); uint2 k2 = K2.read(uint3(ix, iz, l)).xy;   // 12-05 밤: 칸 하나 = 두 번 읽기 (전엔 rgba8 여섯 장)
      float4 a = unpack_unorm4x8_to_float(k2.y);
      float lh = R.probeLevels[l >> 2][l & 3];   // 칸 자리 쪽이 면 뒤면 줄임 (DDGI 식 법선 가중, 부드럽게)
      float3 pp = float3(R.probeOrigin.x + float(ix) * R.probeOrigin.z, base + lh, R.probeOrigin.y + float(iz) * R.probeOrigin.z);
      float3 dv = pp - p; float dl2 = length(dv); float side = dl2 > 1e-3f ? dot(dv / dl2, n) : 1.0f;
      w *= a.a * (0.05f + 0.95f * saturate((side + 1) * 0.5f) * saturate((side + 1) * 0.5f));
      float4 v = unpack_unorm4x8_to_float(k1.x), v2 = unpack_unorm4x8_to_float(k1.y), v3 = unpack_unorm4x8_to_float(k1.z);
      if (w > o.wb) { o.wb = w; o.cb[0] = v.x; o.cb[1] = v.y; o.cb[2] = v.z; o.cb[3] = v.w; o.cb[4] = v2.x; o.cb[5] = v2.y; }
      o.nUsed += 1;
      acc[0] += v.x * w; acc[1] += v.y * w; acc[2] += v.z * w; acc[3] += v.w * w; acc[4] += v2.x * w; acc[5] += v2.y * w;
      oacc[0] += v3.x * w; oacc[1] += v3.y * w; oacc[2] += v3.z * w; oacc[3] += v3.w * w; oacc[4] += v2.z * w; oacc[5] += v2.w * w; aacc += a.rgb * w; wsum += w;
      float4 v4 = unpack_unorm4x8_to_float(k1.w); float4 v5 = unpack_unorm4x8_to_float(k2.x);
      sacc[0] += v4.x * w; sacc[1] += v4.y * w; sacc[2] += v4.z * w; sacc[3] += v4.w * w; sacc[4] += v5.x * w; sacc[5] += v5.y * w; tacc += v5.zw * w;
    }
  }
  if (wsum < 1e-4f) return o;
  for (int a = 0; a < 6; a++) { o.c[a] = acc[a] / wsum; o.oa[a] = oacc[a] / wsum * 0.5f; o.os[a] = sacc[a] / wsum * 0.5f; } o.alb = aacc / wsum; o.w = 1; o.tr = tacc / wsum * 0.5f; return o;
}
// 프로브 기둥 바닥 높이 (땅 높이, 2 m 쌍선형). 격자 밖이면 fallback
inline float groundH(constant RShade &R, texture2d<float> PB, float2 xz, float fallback) {
  if (R.probeDims.w == 0u) return fallback;
  float2 g = (xz - R.probeOrigin.xy) / R.probeOrigin.z; int nx = int(R.probeDims.x), nz = int(R.probeDims.y);
  if (g.x < 0 || g.y < 0 || g.x > float(nx - 1) || g.y > float(nz - 1)) return fallback;
  constexpr sampler ls(filter::linear, address::clamp_to_edge, coord::normalized);   // 12-05 밤: 하드웨어 쌍선형 한 번 (전엔 네 번 읽어 섞음, 값 같음)
  return PB.sample(ls, (g + 0.5f) / float2(nx, nz)).r;
}
// 코사인 가중 열림 (0..1): 축 값을 법선 제곱으로 섞음 (Half-Life 2 ambient cube 식)
inline float occAlb(const thread ProbeS &P, float3 n) { float3 n2 = n * n; return n2.x * (n.x >= 0 ? P.oa[0] : P.oa[1]) + n2.y * (n.y >= 0 ? P.oa[2] : P.oa[3]) + n2.z * (n.z >= 0 ? P.oa[4] : P.oa[5]); }   // 법선 반구 안 가린 면 알베도 (휘도)
inline float occSide(const thread ProbeS &P, float3 n) { float3 n2 = n * n; return n2.x * (n.x >= 0 ? P.os[0] : P.os[1]) + n2.y * (n.y >= 0 ? P.os[2] : P.os[3]) + n2.z * (n.z >= 0 ? P.os[4] : P.os[5]); }   // 세운 / 아래 보는 가린 면 알베도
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

// --- 12-05 먼 나무 임포스터 (반구 팔면체, Brucks 식): 원형마다 8x8 방향에서 정사영으로 구운 알베도 / 법선 (같은 재질 함수), 칸 64², 지도 512² ---
constant int IMP_N = 8, IMP_C = 64;
inline float2 hemiOctEnc(float3 d) { d.y = max(d.y, 0.0f); float3 q = d / max(abs(d.x) + abs(d.y) + abs(d.z), 1e-6f); return float2(q.x + q.z, q.x - q.z) * 0.5f + 0.5f; }
inline float3 hemiOctDec(float2 uv) { float2 p = uv * 2 - 1; float qx = (p.x + p.y) * 0.5f, qz = (p.x - p.y) * 0.5f; return normalize(float3(qx, 1 - abs(qx) - abs(qz), qz)); }
inline float3 impCellDir(int i, int j) { return hemiOctDec((float2(i, j) + 0.5f) / float(IMP_N)); }
inline void impFrame(float3 dv, thread float3 &xv, thread float3 &yv) { float3 up0 = abs(dv.y) > 0.99f ? float3(0, 0, 1) : float3(0, 1, 0); xv = normalize(cross(up0, dv)); yv = cross(dv, xv); }   // lookTo 와 같은 축 (z = dv)
struct ImpPass { float4x4 vp; float4 camPos; float4 dirL; };   // camPos.w = 1: 정사영 (그림자, 보는 쪽 = dirL)
struct ImpDraw { float4 cr; uint slot; uint pad0, pad1, pad2; };   // 원형 공간 가운데 + 반지름
struct ImpOut { float4 pos [[position]]; float2 uv; uint inst [[flat]]; uint cell [[flat]]; uint slot [[flat]]; };
vertex ImpOut impVS(uint vid [[vertex_id]], uint iid [[instance_id]], device const RInst *R [[buffer(1)]], device const uint *list [[buffer(2)]], constant ImpPass &P [[buffer(3)]], constant ImpDraw &D [[buffer(4)]]) {
  uint gi = list[iid]; RInst r = R[gi];
  float3x3 M = float3x3(float3(r.c0), float3(r.c1), float3(r.c2)); float3 T = float3(r.c3);
  float3 W = M * D.cr.xyz + T; float sc = max(length(float3(r.c0)), max(length(float3(r.c1)), length(float3(r.c2)))); float hs = D.cr.w * sc;
  float3 toCam = P.camPos.w > 0.5f ? P.dirL.xyz : normalize(P.camPos.xyz - W);
  float3 rt = abs(toCam.y) > 0.99f ? float3(1, 0, 0) : normalize(cross(float3(0, 1, 0), toCam)); float3 up = cross(toCam, rt);
  const float2 q[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
  float3 Pw = W + (rt * q[vid].x + up * q[vid].y) * hs;
  float3x3 Mi = transpose(float3x3(cross(M[1], M[2]), cross(M[2], M[0]), cross(M[0], M[1]))) / determinant(M);   // 역행렬
  float3 dl = normalize(Mi * toCam); float2 e = hemiOctEnc(dl); int2 cij = clamp(int2(e * float(IMP_N)), int2(0), int2(IMP_N - 1));
  float3 dv = impCellDir(cij.x, cij.y), xv, yv; impFrame(dv, xv, yv);
  float3 Pl = Mi * (Pw - T) - D.cr.xyz;
  ImpOut o; o.pos = P.vp * float4(Pw, 1); o.uv = float2(dot(Pl, xv), dot(Pl, yv)) / D.cr.w; o.inst = gi; o.cell = uint(cij.y * IMP_N + cij.x); o.slot = D.slot; return o;
}
inline bool impTexel(ImpOut in, thread uint2 &tx) {
  if (any(abs(in.uv) > 1)) return false;
  uint ci = in.cell % uint(IMP_N), cj = in.cell / uint(IMP_N);
  float2 f = float2(in.uv.x * 0.5f + 0.5f, 0.5f - in.uv.y * 0.5f);
  tx = uint2(ci * IMP_C, cj * IMP_C) + min(uint2(f * float(IMP_C)), uint2(IMP_C - 1)); return true;
}
fragment uint2 impFS(ImpOut in [[stage_in]], texture2d_array<float> A [[texture(0)]]) {
  uint2 tx; if (!impTexel(in, tx) || A.read(tx, in.slot).a < 0.5f) discard_fragment();
  return uint2(in.inst | (0x3FFFu << 18), (0xFFu << 24) | (in.slot << 18) | (tx.y << 9) | tx.x);
}
fragment void impShadowFS(ImpOut in [[stage_in]], texture2d_array<float> A [[texture(0)]]) {
  uint2 tx; if (!impTexel(in, tx) || A.read(tx, in.slot).a < 0.5f) discard_fragment();
}
// 굽기: 정사영 가시성 (impVis) -> 텍셀마다 같은 재질 함수로 알베도 / 법선 (원형 공간)
kernel void impBake(uint2 gid [[thread_position_in_grid]], constant Uniforms &U [[buffer(0)]],
                    device const InstData *insts [[buffer(2)]], device const SubMesh *subs [[buffer(3)]], device const Material *mats [[buffer(4)]],
                    device const uint *indices [[buffer(5)]], device const packed_float3 *pos [[buffer(6)]], device const VAttr *attrs [[buffer(7)]],
                    device const TexSet *texsets [[buffer(8)]], device const Material *classMats [[buffer(9)]], device const Lamp *lamps [[buffer(11)]],
                    device const RInst *raws [[buffer(12)]], constant float4 &cr [[buffer(13)]], device const uint *tab [[buffer(15)]], constant uint &slot [[buffer(16)]],
                    texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]], texture2d<uint, access::read> vis [[texture(13)]],
                    texture2d_array<float, access::write> outA [[texture(0)]], texture2d_array<float, access::write> outN [[texture(1)]]) {
  if (gid.x >= uint(IMP_N * IMP_C) || gid.y >= uint(IMP_N * IMP_C)) return;
  RScene S{insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, float2(0), 0, 0u};
  int ci = int(gid.x) / IMP_C, cj = int(gid.y) / IMP_C; float2 f = (float2(gid % uint(IMP_C)) + 0.5f) / float(IMP_C);
  float3 dv = impCellDir(ci, cj), xv, yv; impFrame(dv, xv, yv);
  float2 nd = float2(f.x * 2 - 1, 1 - f.y * 2);
  float3 ro = cr.xyz + dv * (2 * cr.w) + (xv * nd.x + yv * nd.y) * cr.w, rd = -dv;
  HitRec h;
  if (!visHit(S, raws, tab, vis.read(gid).xy, ro, rd, h)) { outA.write(float4(0), gid, slot); outN.write(float4(0.5f, 0.5f, 0.5f, 0), gid, slot); return; }
  Surf s = surfaceCore(S, h, ro, rd, cr.w * 2 / float(IMP_C), float2(-1));
  float3 n = dot(s.n, rd) > 0 ? -s.n : s.n;
  outA.write(float4(s.base, 1), gid, slot);
  outN.write(float4(n * 0.5f + 0.5f, (s.flags & F_LEAF) ? 1.0f : 0.0f), gid, slot);
}

   // 12-05 밤: 시험 / 나눔용 (유리 / 물 층 코드를 빼고 컴파일)
constant bool kDebugOut [[function_constant(1)]];   // 측정 출력 (CAU_DBG) 코드
kernel void rasterShade(uint2 gid [[thread_position_in_grid]],
                        constant Uniforms &U [[buffer(0)]],
                        device const InstData *insts [[buffer(2)]], device const SubMesh *subs [[buffer(3)]], device const Material *mats [[buffer(4)]],
                        device const uint *indices [[buffer(5)]], device const packed_float3 *pos [[buffer(6)]], device const VAttr *attrs [[buffer(7)]],
                        device const TexSet *texsets [[buffer(8)]], device const Material *classMats [[buffer(9)]], device const Lamp *lamps [[buffer(11)]],
                        device const RInst *raws [[buffer(12)]], constant RShade &R [[buffer(13)]], device const SkyAmb &A [[buffer(14)]], device const uint *tab [[buffer(15)]], device const XfInst *prevXf [[buffer(16)]],
                        texture2d<float> transLUT [[texture(0)]], texture2d<float> msLUT [[texture(1)]], texture2d<float> skyLUT [[texture(2)]],
                        texture2d<float, access::write> outColor [[texture(3)]], texture2d<float, access::write> outMotion [[texture(5)]],
                        texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]],
                        texture2d<uint, access::read> vis [[texture(13)]], texture2d<uint, access::read> gvis [[texture(15)]],
                        depth2d_array<float> shadowMap [[texture(16)]], texture3d<float> probeV [[texture(17)]], texture3d<float> probeA [[texture(18)]], texture2d<float> probeB [[texture(19)]], texture3d<float> probeV2 [[texture(20)]], texture3d<float> probeV3 [[texture(21)]], texturecube<float> skyIrr [[texture(22)]],
                        depth2d<float, access::read> depthT [[texture(23)]], texture2d<float> prevC [[texture(24)]], texture2d<float> aoT [[texture(25)]], texturecube<float> skyRad [[texture(26)]], texture3d<float> probeV4 [[texture(27)]], texture3d<float> probeV5 [[texture(28)]],
                        texture2d_array<float> impA [[texture(29)]], texture2d_array<float> impN [[texture(30)]], texture3d<float> apIns [[texture(4)]], texture3d<float> apTr [[texture(6)]], texture3d<uint> probeK1 [[texture(7)]], texture3d<uint> probeK2 [[texture(8)]], texture2d<float, access::write> outAux [[texture(9)]],
                        texturecube<float> reflCube [[texture(10)]], texturecube<float> reflDist [[texture(14)]]) {
  if (gid.x >= U.size.x || gid.y >= U.size.y) return;
  RScene S{insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, U.night.x > 0 ? float2(U.night.z, U.night.w) : float2(0), int(U.camUp.w), (U.flags >> 8)};
  float2 ndc = ((float2(gid) + 0.5f + U.jitter) / float2(U.size)) * 2 - 1; ndc.y = -ndc.y;
  float3 rd = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w));
  float3 ro = U.camPos.xyz;
  float3 sunD = U.sunDir.xyz;
  float3 sunE = sunRadianceScale(U, transLUT, sunD);
  float pixAngle = 2 * U.camPos.w / float(U.size.y) * U.extra.x;   // 질감 원뿔: 출력 해상도 기준 (12-05 밤)
  uint hh = pcg(gid.x * 1973u + gid.y * 9277u + U.frame * 26699u); float dith = float(hh & 1023u) / 1023.0f;

  float3 L = 0; float3 gP = ro + rd * 1e5f; float primT = -1; int gInst = -1;   // 움직임 벡터용 첫 면 인스턴스 (임포스터 / 유리 / 물 = -1)
  HitRec h;
  uint2 vv = vis.read(gid).xy;
  bool imp = (vv.x >> 18) == 0x3FFFu && (vv.y >> 24) == 0xFFu && vv.x != 0xFFFFFFFFu;   // 먼 나무 임포스터 화소
  bool hit = imp || visHit(S, raws, tab, vv, ro, rd, h);
  // 12-05 밤: 물 굴절. 시선을 물 면에서 꺾어 (n 1.333) 바닥과 만나는 점을 화면에 사영해 그 화소의 가시성 버퍼로 다시 맞힘 -> 그 면을 셰이딩.
  //  곧은 시선은 비스듬히 볼 때 바닥을 깊이의 6 배 멀리서 만나 (꺾이면 1.1 배) 판석이 작고 흐리게 보였음 (경로 추적은 가까운 바닥이 또렷). 시험 8388608 = 끔
  float3 ro0 = ro, rd0 = rd; bool refrOK = false; float coneD = 0; HitRec gw; bool glassF = false;
  //  12-05 밤: 유리 / 물 층은 따로 (rasterGlass). 여기선 앞에 유리 / 물이 있는지 + 물이면 굴절 바닥만 (재질 깃발만 읽고 물 면은 수평 법선: 연못 잔물결 진폭 7.5e-6)
  if (kGlassLayer && hit && !imp && visHit(S, raws, tab, gvis.read(gid).xy, ro, rd, gw) && gw.dist < h.dist + 1e-3f) {
    glassF = true;
    uint mf = S.mats[S.insts[gw.inst].matBase + S.subs[gw.sub].matSlot].flags;
    if ((mf & F_WATER) && !((U.flags >> 8) & 8388608u)) {
      float3 wp = ro + rd * gw.dist; float3 tr = refract(rd, float3(0, 1, 0), 1.0f / 1.333f);
      float yf = ro.y + rd.y * h.dist;   // 곧은 시선이 맞은 바닥 높이 (바닥을 그 높이의 수평면으로 어림)
      if (tr.y < -0.02f && wp.y > yf) {
        float3 pfl = wp + tr * ((wp.y - yf) / -tr.y);
        float4 cq = R.vpJ * float4(pfl, 1);
        if (cq.w > 0.05f) {
          float2 uq = float2(cq.x / cq.w * 0.5f + 0.5f, 0.5f - cq.y / cq.w * 0.5f);
          if (all(uq > 0) && all(uq < 1)) {
            uint2 v2 = vis.read(uint2(uq * float2(U.size))).xy; HitRec h2;
            bool imp2 = (v2.x >> 18) == 0x3FFFu && (v2.y >> 24) == 0xFFu && v2.x != 0xFFFFFFFFu;
            float tExp = length(pfl - wp);
            if (!imp2 && visHit(S, raws, tab, v2, wp, tr, h2) && h2.dist > 0 && abs(h2.dist - tExp) < max(0.25f, 0.5f * tExp) && (-tr.y * h2.dist) > 0.005f) { coneD = gw.dist; h = h2; ro = wp; rd = tr; refrOK = true; }
          }
        }
      }
    }
  }
  if (!hit) {
    L = skyColor(U, transLUT, skyLUT, rd, dith, 24, true);
  } else {
    uint pf = U.flags >> 8;
    Surf s;
    if (imp) {   // 임포스터: 깊이로 자리, 지도에서 알베도 / 법선 (원형 공간 -> 세계), 잎이면 잎 재질
      uint inst = vv.x & 0x3FFFFu, slot = (vv.y >> 18) & 63u; uint2 tx = uint2(vv.y & 511u, (vv.y >> 9) & 511u);
      float d = depthT.read(gid); float3 P = depthWorld(R, (float2(gid) + 0.5f) / float2(U.size), max(d, 1e-7f));
      float4 al = impA.read(tx, slot), nl = impN.read(tx, slot);
      if (al.a < 0.5f) { al = 0; for (int k = 0; k < 4; k++) { uint2 q = uint2(clamp(int2(tx) + int2(k & 1 ? 1 : -1, k & 2 ? 1 : -1), int2(0), int2(511))); float4 a2 = impA.read(q, slot); if (a2.a > 0.5f) { al = a2; nl = impN.read(q, slot); break; } } }   // 가장자리 화소 (그리기 땐 덮였는데 이 텍셀은 비었음) -> 이웃
      RInst ri = raws[inst]; float3 c0 = float3(ri.c0), c1 = float3(ri.c1), c2 = float3(ri.c2);
      float3 n = normalize(float3x3(cross(c1, c2), cross(c2, c0), cross(c0, c1)) * (nl.xyz * 2 - 1)); if (dot(n, -rd) < 0 && nl.w < 0.5f) n = -n;
      InstData inD = insts[inst]; bool leaf = nl.w > 0.5f; float3 col = al.rgb;
      if ((inD.flags & 2u) && leaf && U_season(S) > 0) { float3 tc = unpackCol(inD.tint); col = tc * (luminance(col) / max(luminance(tc), 1e-3f)) * 1.6f; }
      else if (inD.flags & 1u) col *= unpackCol(inD.tint);
      if ((inD.flags & 4u) && leaf && U_season(S) == 0) col *= float3(float((inD.flags >> 8) & 255u), float((inD.flags >> 16) & 255u), float((inD.flags >> 24) & 255u)) * (1.0f / 127.5f);
      s.p = P; s.ng = n; s.n = n; s.base = saturate(col); s.emis = 0; s.rough = leaf ? 0.45f : 0.85f; s.metal = 0; s.opacity = 1; s.flags = leaf ? (F_LEAF | F_DOUBLE) : 0u;
      s.ior = 1.5f; s.transmission = 0; s.uv = 0; s.kind = 0; s.ftint = 1; s.coatR = 0.035f;
      h.dist = length(P - ro);
    } else
    // 시험 깃발 (CAU_PERF / rtcap --rcfg): 256 질감 끔, 512 대기 원근 끔, 2048 프로브 끔, 4096 둘레 해 몫 끔, 8192 정반사 하늘 끔, 16384 주변 정반사 끔
    //  12-05 밤: 32768 첫 면 정반사 끔 (경로 추적 dbg 10 과 짝), 65536 잎 투과 끔, 131072 해 투과 끔 (65536 / 131072 는 경로 추적도 같은 뜻), 262144 하늘 투과 끔, 1048576 방향 없는 하늘 가림 (옛 식), 64 옛 대기 원근 (화소마다), 128 SSR 다 쏨, 2097152 가린 잎 투과 빛 끔. 측정 CAU_DBG 6 잎 / 해 받음, 7 / 8 주변 정반사 성분
    s = surfaceCore(S, h, ro, rd, (pf & 256u) ? -1.0f : (h.dist + coneD) * pixAngle, float2(-1));
    gP = s.p; primT = h.dist; gInst = imp ? int(vv.x & 0x3FFFFu) : int(h.inst);
    if (pf & 65536u) s.flags &= ~F_LEAF;   /* 12-05 시험 65536: 잎 투과 끔 (경로 추적과 짝) */
    if ((pf & 32768u) && !(s.flags & (F_WINDOW | F_GLASS | F_WATER)) && s.metal < 0.5f) { s.ftint = 0; s.flags &= ~F_COAT; }   /* 12-05 시험 32768: 첫 면 정반사 끔 (경로 추적 dbg 10 과 짝) */
    uint dbgm = (U.flags >> 4) & 15u;
    if (dbgm == 11u || dbgm == 12u || dbgm == 13u) { s.base = 1; s.metal = 0; s.rough = 1; s.ftint = 0; s.emis = 0; s.flags &= ~(F_LEAF | F_COAT | F_WINDOW); s.kind = 0; }   // 측정: 첫 면 = 흰 확산 (경로 추적 dbg 11 / 12 와 같음)
    float3 v = -rd; float NoV = max(dot(s.n, v), 1e-4f);
    Lobe lb = lobe(s, NoV);
    // 해
    float sh = 0;
    if (sunD.y > -0.02f) {
      float3 nsh = dot(s.ng, sunD) > 0 ? s.ng : -s.ng;
      sh = sunShadow(R, shadowMap, s.p, nsh, sunD, dith * 6.2832f, (s.flags & F_LEAF) ? float3(R.tune3.x, 0.25f, R.tune3.y) : float3(1.5f, 0.5f, 1.0f)) * cloudShadow(U, s.p, sunD);
      if ((s.flags & F_LEAF) && sh > 0.02f && !(pf & 1024u)) sh *= leafSSS(R, depthT, s.p + s.ng * 0.02f, sunD, dith);   // 12-06 잎 화면 공간 해 그림자 (시험 1024 = 끔)
      if (dbgm != 12u && dbgm != 13u && !((pf & 131072u) && dot(s.ng, sunD) < 0)) L += evalBRDF(s, lb, v, sunD) * sunE * sh;   /* 시험 131072: 해 투과 끔 */
    }
    // 하늘 / 되비침 (프로브 가림)
    ProbeS pr; if (pf & 2048u) { for (int a = 0; a < 6; a++) { pr.c[a] = 0.5f; pr.oa[a] = 0.15f; } pr.alb = 0.15f; pr.w = 0; } else pr = probeSample(R, probeK1, probeK2, probeB, s.p, s.n);
    if (R.tune.w > 0.5f) { pr.w = 0; }   // 시험: 가림 끔 (열린 땅)
    // 가린 면 (둘레 땅 / 벽 / 잎) 이 해를 받는 몫: 법선 쪽 (조금 아래로 기운) 1.5 / 4 / 8 m 세 점의 그림자 지도 값 (화소마다 흔들어 시간 확대가 평균)
    float fsun = 0;
    { // 위를 보는 면: 법선 쪽 공중 점 (위 가린 면 = 잎 / 처마가 해를 받나), 옆 / 아래를 보는 면: 법선 쪽 땅 위 점 (프로브 기둥 바닥 높이 + 5 cm)
      //  (12-05: 아래로 기운 점이 땅속에 들어가 그늘로 읽혀 차 옆면 되비침이 0.37 배였음)
      bool upN = s.n.y > 0.7f; float2 hn = length(s.n.xz) > 1e-3f ? normalize(s.n.xz) : float2(1, 0);
      float3 t1, b1; basis(s.n, t1, b1);
      const float rr[3] = { 1.5f, 4.0f, 8.0f };
      // 12-05 밤: 화소마다 흔든 3 점 (시간 확대가 평균하길 기대) 은 MetalFX 가 다 못 지워 벽 / 차 옆면에 자글거리는 알갱이로 남았음 (문짝 알갱이 5.2 -> 3.4).
      //  둘레 해 몫은 화면에서 천천히 바뀌는 값이라 고정 6 점 (황금각) 으로 잼: 이웃 화소가 거의 같은 점을 봐 매끈하고 장마다 같음. 시험 4194304 = 옛 흔들기 3 점
      bool oldF = (pf & 4194304u) != 0; int nf = (pf & 4096u) ? 0 : (oldF ? 3 : 6);
      for (int k = 0; k < nf; k++) {
        float a = oldF ? (dith + float(k) * 0.333f) * 6.2832f : (float(k) * 0.618034f + 0.1f) * 6.2832f; float rk = rr[k % 3]; float3 qp;
        if (upN) qp = s.p + s.n * rk + (t1 * cos(a) + b1 * sin(a)) * (rk * 0.5f);
        else { float2 xz = s.p.xz + hn * rk + float2(cos(a), sin(a)) * (rk * 0.5f); qp = float3(xz.x, groundH(R, probeB, xz, s.p.y - 1.0f) + 0.05f, xz.y); }
        fsun += sunShadow1(R, shadowMap, qp);
      }
      fsun = (pf & 4096u) ? 0.5f : fsun / float(nf); }
    float3 occT = pr.alb / max(luminance(pr.alb), 1e-3f);   // 가린 면 색조 (평균 색 / 휘도)
    float3 occTl = occT * float3(1.1f, 1.15f, 0.6f); occTl /= max(luminance(occTl), 1e-3f);   // 잎 투과 색조 (경로 추적 lobe 투과색)
    float sk = dbgm == 13u ? 0.0f : 1.0f;
    float3 occL = A.sunH.rgb * fsun * R.tune.x * sk + A.skyH.rgb * R.tune.y;   // 위를 보는 가린 면이 받는 조도 (해 받는 몫 x 수평 해 조도 + 하늘 몫)
    // 세운 가린 면: 해 조도 = 수직 해 조도의 방위 평균 (cos 고도 / pi, 해 쪽 / 반대쪽 벽을 고르게 섞은 값) x 해 받는 몫, 하늘은 수평의 절반 (세운 면 열림 어림)
    float3 occLs = (sunE * sqrt(saturate(1 - sunD.y * sunD.y)) / PI) * fsun * R.tune.x * sk + A.skyH.rgb * R.tune.y * 0.5f;
    float3 occE = occT * occL * 0.15f;   // 반사 쪽 (정반사 가림) 용 평균
    auto indirect = [&](float3 n) {
      float vc = pr.w > 0 ? visCos(pr, n) : (1 + n.y) * 0.5f;
      float ref = max((1 + n.y) * 0.5f, 0.05f);   // 평평한 땅의 열림 (하늘 조도 큐브는 위 반구만 담음)
      constexpr sampler cs(filter::linear);
      float3 skyV = float3(saturate(vc / ref));
      if (pr.w > 0 && !(pf & 1048576u)) {   // 방향 있는 하늘 가림 (skyAmbM). 시험 1048576 = 옛 식
        float m = (pr.c[0] + pr.c[1] + pr.c[2] + pr.c[3] + pr.c[4] + pr.c[5]) / 6;
        float v[6];
        for (int k = 0; k < 3; k++) { float o = (pr.c[2 * k] - pr.c[2 * k + 1]) * 0.5f, e = (pr.c[2 * k] + pr.c[2 * k + 1]) * 0.5f - m; v[2 * k] = m + 2 * o + 4 * e; v[2 * k + 1] = m - 2 * o + 4 * e; }   // K^-1 c (K = 0.5 I + 0.125 수직 이웃)
        const float vo[6] = { 0.5f, 0.5f, 1.5f, -0.5f, 0.5f, 0.5f };   // 평평한 열린 땅을 같은 식으로 푼 꽃잎 무게
        uint ax[3] = { n.x >= 0 ? 0u : 1u, n.y >= 0 ? 2u : 3u, n.z >= 0 ? 4u : 5u }; float3 n2 = n * n;
        float3 num = 0, den = 0;
        for (int k = 0; k < 3; k++) { float3 es = 0, eo = 0; for (int j = 0; j < 6; j++) { float3 Mj = A.M[ax[k] * 6 + j].rgb; es += Mj * v[j]; eo += Mj * vo[j]; } num += n2[k] * es; den += n2[k] * eo; }
        if (luminance(den) > 1e-7f) skyV = clamp(num / max(den, float3(1e-7f)), 0.0f, 1.0f);   // 채널마다 (가린 쪽이 해 둘레 노을이면 남은 하늘빛이 더 파람)
      }
      float trn = (pf & 2097152u) ? 0.0f : (n.y > 0 ? n.y * n.y * pr.tr.x : 0.0f) + (n.x * n.x + n.z * n.z) * pr.tr.y;   // 잎 투과로 비쳐 오는 몫 (시험 2097152 = 끔)
      return skyIrr.sample(cs, n).rgb * skyV + (occT * (occL * occAlb(pr, n) + occLs * occSide(pr, n)) + occTl * occL * trn) * (1 - vc);
    };
    float3 dbgSpec = float3(-1);
    float ao = 1.0f;   // GTAO (가까운 가림). 반 해상도면 깊이 맞춘 쌍선형으로 키움 (깊이가 다른 칸은 무게를 줄여 가장자리 번짐 없게)
    if (R.tune2.w > 0.5f) {
      if (aoT.get_width() == depthT.get_width()) ao = aoT.read(gid).r;
      else {
        float zp = R.projP.z / max(depthT.read(gid), 1e-7f); float2 hp = float2(gid) * 0.5f; int2 b0 = int2(floor(hp)); float2 f = hp - float2(b0);
        int2 hm = int2(aoT.get_width(), aoT.get_height()) - 1; float sw = 0, sa = 0, best = 1e9, bestA = 1;
        for (int k = 0; k < 4; k++) { int2 o = int2(k & 1, k >> 1); int2 q = clamp(b0 + o, int2(0), hm);
          float zq = R.projP.z / max(depthT.read(uint2(min(q * 2, int2(depthT.get_width(), depthT.get_height()) - 1))), 1e-7f);
          float dz = abs(zq - zp) / max(zp, 1e-3f); float a = aoT.read(uint2(q)).r;
          float w = (o.x ? f.x : 1 - f.x) * (o.y ? f.y : 1 - f.y) / (1 + dz * dz * 2500);   // 깊이 2 % 차이면 무게 절반
          sw += w; sa += w * a; if (dz < best) { best = dz; bestA = a; } }
        ao = sw > 1e-3f ? sa / sw : bestA;
      }
    }
    float3 Ed = indirect(s.n) * ao;
    float3 kd = (1 - F_Schlick(lb.f0, NoV));
    L += lb.diff * Ed * kd / PI;
    if (lb.pT > 0 && !(pf & 262144u)) L += lb.trans * indirect(-s.n) * ao * kd / PI;   /* 시험 262144: 하늘 투과 끔 */
    // 정반사: 하늘 (+ 땅 반사) x 방향 가림
    {
      float3 r = reflect(rd, s.n); float3 rr = r; if (rr.y < 0.01f) rr.y = 0.01f; rr = normalize(rr);
      constexpr sampler cs2(filter::linear);
      float3 Ls = r.y > 0 ? ((s.rough > 0.45f || (pf & 8192u)) ? skyIrr.sample(cs2, r).rgb / PI : skyRad.sample(cs2, rr).rgb) : occE / PI;   // 거친 면: 조도 큐브 (흐린 하늘빛, 싸게)
      float so = pr.w > 0 ? mix(1.0f, saturate(visCos(pr, r) / max((1 + r.y) * 0.5f, 0.05f)), R.tune2.x) : 1.0f;
      if (r.y > 0) Ls = mix(occE / PI, Ls, so);
      float vcn = pr.w > 0 ? saturate(visCos(pr, s.n) / max((1 + s.n.y) * 0.5f, 0.05f)) * ao : ao;   // 12-05: 프로브 법선 쪽 열림 x GTAO 로 정반사 가림 (Lagarde 2014). GTAO 만 쓰면 수관 / 창 정반사가 경로 추적보다 0.24 밝았음
      so = saturate(pow(NoV + vcn, exp2(-16.0f * s.rough - 1.0f)) - 1 + vcn); Ls *= so;
      float3 spec = envBRDF(lb.f0, s.rough, NoV);
      if (s.flags & F_COAT) spec += F_Schlick(float3(0.04f), NoV);
      float wS = saturate((0.35f - s.rough) / 0.15f);
      if (R.reflC.w > 0.5f && s.rough < 0.35f && luminance(spec) * wS > 0.02f) {   // 12-06 반사 큐브 (SSR 이 못 맞힌 곳 = 화면 밖). 가림은 큐브 안 실제 형상이 맡고 GTAO 몫만 곱함. CAU_REFLN=0 = 끔
        float soA = saturate(pow(NoV + ao, exp2(-16.0f * s.rough - 1.0f)) - 1 + ao);
        float4 rc = reflCubeTrace(R, reflCube, reflDist, s.p + s.ng * 0.02f, r, s.rough, (float2(float((hh >> 10) & 1023u), float((hh >> 20) & 1023u)) / 1023.0f - 0.5f) * kReflJit); Ls = mix(Ls, rc.rgb * soA, wS * rc.a);
      }
      if (s.rough < 0.35f && (luminance(spec) * wS > 0.02f || ((U.flags >> 8) & 128u))) { float4 sr = ssrTrace(R, U, depthT, prevC, s.p + s.ng * 0.02f, r, dith); Ls = mix(Ls, sr.rgb, sr.a * wS); }   // 매끈한 면: 화면 공간 반사. 12-05 밤: 반사 몫 (정반사 알베도 x 섞는 몫) 이 2 % 밑이면 안 쏨 (M1 SSR 4.1 ms 의 대부분이 거의 안 보이는 화소). 시험 128 = 다 쏨
      if (!(pf & 16384u)) L += spec * Ls;
      { uint dg = (U.flags >> 4) & 15u; if (dg == 7u || dg == 8u) dbgSpec = dg == 7u ? float3(luminance(spec), so, s.rough) : float3(luminance(Ls / max(so, 1e-4f)), luminance(spec * Ls), luminance(Ed) * luminance(lb.diff) / PI); }   /* 12-05 측정 7 / 8: 주변 정반사 성분 */   // 시험 16384: 주변 정반사 끔
    }
    L += s.emis * U.sunIllum.w;
    if (kDebugOut) { uint dbg = (U.flags >> 4) & 15u;   // 측정용 (CAU_DBG + CAU_LIN): 10 하늘 열림 (위 / 법선), 11 해 그림자, 12 프로브 무게, 13 간접 조도 / 직접
      if (dbg == 7u || dbg == 8u) L = dbgSpec * 16;
      if (dbg == 6u) L = float3(0, (s.flags & F_LEAF) ? 0.5f : 0.0f, sh * 0.5f);   /* 12-05 측정 6: 해 받음 (경로 추적 dbg 1 + 시험 524288 과 짝) */
      if (dbg == 10u) L = float3(pr.w > 0 ? visCos(pr, s.n) : -1, pr.w > 0 ? visCos(pr, float3(0, 1, 0)) : -1, fsun) * 16;
      if (dbg == 14u) { float vc = pr.w > 0 ? visCos(pr, s.n) : (1 + s.n.y) * 0.5f; float ref = max((1 + s.n.y) * 0.5f, 0.05f); constexpr sampler cs(filter::linear); L = float3(luminance(skyIrr.sample(cs, s.n).rgb) * saturate(vc / ref), luminance(occL) * occAlb(pr, s.n) * (1 - vc), vc) / float3(max(luminance(sunE), 1e-4f), max(luminance(sunE), 1e-4f), 1) * 16; }
      if (dbg == 9u) { ProbeS q = pr; for (int a = 0; a < 6; a++) q.c[a] = pr.cb[a]; L = float3(visCos(q, s.n), visCos(pr, s.n), pr.nUsed / 8) * 16; }   // 측정: 가장 무거운 칸 하나 / 섞은 값 / 쓴 칸 수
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
    if (glassF) {   // 유리 / 물 층 몫은 rasterGlass 가 마저 함: 여기선 바닥 (또는 유리 뒤) 빛, 물 면 자리 (움직임 / 대기 원근), 물속 길 / 깊이만 남김
      primT = gw.dist; gP = ro0 + rd0 * gw.dist; gInst = -1;
      outAux.write(float4(refrOK ? h.dist : -1.0f, max(gP.y - (ro.y + rd.y * h.dist), 0.0f), 0, 0), gid);
    }
  }
  // 대기 원근 (첫 면까지)
  if (U.params.z > 0 && primT > 0 && !glassF && !((U.flags >> 8) & 512u)) {
    if ((U.flags >> 8) & 64u) {   // 시험 64: 옛 식 (화소마다 8 걸음)
      AtmoParams AP = atmoParams(U.atmo.w);
      float3 o = float3(0, AP.Rg + U.atmo.z, 0), tr;
      float3 ins = integrateScatter(AP, transLUT, msLUT, o, rd0, primT * 1e-3f, sunD, 8, tr) * U.sunIllum.rgb;
      L = L * tr + ins;
    } else {   // 12-05 밤: 대기 원근 LUT (apLUT, Hillaire 2020 식 froxel 32x32x32) 한 번 읽기. 화소마다 8 걸음 적분이 M1 셰이딩 1.4 ms 였음
      constexpr sampler ls(filter::linear, address::clamp_to_edge);
      float w = sqrt(saturate(primT * 1e-3f / AP_DMAX)); float2 uv = (float2(gid) + 0.5f + U.jitter) / float2(U.size);
      float z = max(w - 0.5f / AP_N, 0.5f / AP_N);
      float3 ins = apIns.sample(ls, float3(uv, z)).rgb, tr = apTr.sample(ls, float3(uv, z)).rgb;
      if (w < 1.0f / AP_N) { float k = w * AP_N; ins *= k; tr = mix(float3(1), tr, k); }
      L = L * tr + ins;
    }
  }
  L = min(L, float3(64.0f)); if (any(isnan(L)) || any(isinf(L))) L = 0;
  outColor.write(float4(L, 1), gid);
  float4 cc = U.viewProj * float4(gP, 1), pc = U.prevViewProj * float4(prevWorldPos((device const XfInst *)raws, prevXf, gInst, gP), 1);
  if (!hit) { cc = U.viewProj * float4(rd * 1e5f + ro, 1); pc = U.prevViewProj * float4(rd * 1e5f + ro, 1); }
  float2 mv = (pc.xy / pc.w - cc.xy / cc.w) * float2(0.5f, -0.5f) * float2(U.size);
  outMotion.write(float4(mv, 0, 0), gid);
}

// 12-05 밤: 유리 / 물 한 겹 (rasterShade 뒤). 큰 셰이딩 커널에서 떼어 냄: 이 코드가 있기만 해도 모든 화소의 레지스터가 늘어 M1 셰이딩이 15 % 느렸음 (물 없는 tw6 17.0 -> 14.4 ms).
//  유리 / 물이 없는 화소는 첫 줄에서 끝남. rasterShade 가 바닥 (굴절) / 유리 뒤 빛을 color 에, 물속 길 / 깊이를 aux 에 써 둠. 대기 원근은 여기서 (물 면까지)
kernel void rasterGlass(uint2 gid [[thread_position_in_grid]],
                        constant Uniforms &U [[buffer(0)]],
                        device const InstData *insts [[buffer(2)]], device const SubMesh *subs [[buffer(3)]], device const Material *mats [[buffer(4)]],
                        device const uint *indices [[buffer(5)]], device const packed_float3 *pos [[buffer(6)]], device const VAttr *attrs [[buffer(7)]],
                        device const TexSet *texsets [[buffer(8)]], device const Material *classMats [[buffer(9)]], device const Lamp *lamps [[buffer(11)]],
                        device const RInst *raws [[buffer(12)]], constant RShade &R [[buffer(13)]], device const SkyAmb &A [[buffer(14)]], device const uint *tab [[buffer(15)]],
                        texture2d<float> transLUT [[texture(0)]], texture2d<float> msLUT [[texture(1)]],
                        texture2d<float, access::read_write> color [[texture(3)]], texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]],
                        texture2d<uint, access::read> gvis [[texture(15)]], depth2d_array<float> shadowMap [[texture(16)]], texture2d<float> probeB [[texture(19)]],
                        depth2d<float, access::read> depthT [[texture(23)]], texture2d<float> prevC [[texture(24)]], texturecube<float> skyRad [[texture(26)]],
                        texture3d<float> apIns [[texture(4)]], texture3d<float> apTr [[texture(6)]], texture3d<uint> probeK1 [[texture(7)]], texture3d<uint> probeK2 [[texture(8)]],
                        texture2d<float, access::read> aux [[texture(9)]], texturecube<float> reflCube [[texture(10)]], texturecube<float> reflDist [[texture(14)]]) {
  if (gid.x >= U.size.x || gid.y >= U.size.y) return;
  uint2 gv = gvis.read(gid).xy; if (gv.x == 0xFFFFFFFFu) return;
  RScene S{insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, U.night.x > 0 ? float2(U.night.z, U.night.w) : float2(0), int(U.camUp.w), (U.flags >> 8)};
  float2 ndc = ((float2(gid) + 0.5f + U.jitter) / float2(U.size)) * 2 - 1; ndc.y = -ndc.y;
  float3 rd0 = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w)), ro0 = U.camPos.xyz;
  HitRec g; if (!visHit(S, raws, tab, gv, ro0, rd0, g)) return;
  float dd = depthT.read(gid); float dOp = dd > 0 ? (R.projP.z / dd) / max(dot(rd0, U.camFwd.xyz), 1e-3f) : 1e30f;   // 불투명 면까지 거리 (깊이 버퍼, 역 Z)
  if (!(g.dist < dOp + 1e-3f)) return;
  float pixAngle = 2 * U.camPos.w / float(U.size.y) * U.extra.x;
  uint hh = pcg(gid.x * 1973u + gid.y * 9277u + U.frame * 26699u); float dith = float(hh & 1023u) / 1023.0f;
  float3 sunD = U.sunDir.xyz, sunE = sunRadianceScale(U, transLUT, sunD);
  Surf gs = surfaceCore(S, g, ro0, rd0, g.dist * pixAngle, float2(-1));
  float3 L = color.read(gid).rgb;
  float c = saturate(dot(gs.n, -rd0));
  float3 r = reflect(rd0, gs.n); float3 rr = r; if (rr.y < 0.01f) rr.y = 0.01f; rr = normalize(rr);
  ProbeS gp = probeSample(R, probeK1, probeK2, probeB, gs.p, gs.n);
  float3 occT = gp.alb / max(luminance(gp.alb), 1e-3f);
  float3 occE = occT * (A.sunH.rgb * 0.5f * R.tune.x + A.skyH.rgb * R.tune.y) * 0.15f;   // 가린 쪽 반사 (어림: 둘레 해 몫 0.5)
  float so = gp.w > 0 ? mix(1.0f, saturate(visCos(gp, r) / max((1 + r.y) * 0.5f, 0.05f)), R.tune2.x) : 1.0f;
  constexpr sampler cs3(filter::linear);
  float3 Lr = r.y > 0 ? mix(occE / PI, skyRad.sample(cs3, rr).rgb, so) : occE / PI;
  if (R.reflC.w > 0.5f) { float4 rc = reflCubeTrace(R, reflCube, reflDist, gs.p + gs.ng * 0.02f, r, gs.rough, (float2(float((hh >> 10) & 1023u), float((hh >> 20) & 1023u)) / 1023.0f - 0.5f) * kReflJit); Lr = mix(Lr, rc.rgb, rc.a); }   // 12-06 반사 큐브 (CAU_REFLN=0 = 끔)
  float RfE = (gs.flags & F_WATER) ? F_Dielectric(c, 1.0f / 1.333f) : 1.0f;   // 물은 반사 몫 (프레넬) 이 2 % 밑이면 SSR 안 쏨. 시험 128 = 다 쏨
  float4 sr = (RfE > 0.02f || ((U.flags >> 8) & 128u)) ? ssrTrace(R, U, depthT, prevC, gs.p + gs.ng * 0.02f, r, dith) : float4(0); Lr = mix(Lr, sr.rgb, sr.a);
  if (((U.flags >> 4) & 15u) == 10u) { color.write(float4(float3(sr.a, (gs.flags & F_WATER) ? 1.0f : 0.0f, F_Dielectric(c, 1.0f / 1.333f)) * 16, 1), gid); return; }   // 측정: SSR 맞음 / 물 / 프레넬
  if (gs.flags & F_WATER) {
    float Rf = F_Dielectric(c, 1.0f / 1.333f);
    float4 ax = aux.read(gid); float depthW = ax.y;
    float sinT = sqrt(saturate(1 - c * c)) / 1.333f, cosT = sqrt(saturate(1 - sinT * sinT));
    float dw = ax.x >= 0 ? ax.x : depthW / max(cosT, 0.2f); float3 st = WSIG_A + WSIG_S, Tr = exp(-st * dw);   // 굴절로 맞혔으면 꺾인 길 그대로
    L *= exp(-st * depthW * 1.15f);   // 바닥에 닿기 전 물속 (해 / 하늘 평균 길 어림 1.15 x 깊이)
    float shw = sunShadow(R, shadowMap, gs.p, float3(0, 1, 0), sunD, dith * 6.2832f) * cloudShadow(U, gs.p, sunD);
    float3 wE = sunE * max(sunD.y, 0.0f) * shw + shIrradiance(A, float3(0, 1, 0));
    float3 Lt0f = L * Tr;
    float3 Lt = L * Tr + (1 - Tr) * (WSIG_S / st) * wE * (1.0f / (4 * PI));
    L = Rf * Lr + (1 - Rf) * Lt;
    if (((U.flags >> 4) & 15u) == 5u) { color.write(float4(float3(luminance(Rf * Lr), luminance((1 - Rf) * Lt0f), luminance((1 - Rf) * (Lt - Lt0f))) * 4, 1), gid); return; }   // 측정 5: 물 반사 / 바닥 / 물속 산란
  } else if ((gs.flags & F_GLASS) && !(gs.kind == 11 && fract(dot(gs.p.xz, normalize(float2(-gs.ng.z, gs.ng.x))) / 0.11f) >= 0.16f)) {
    float Rf = F_Dielectric(c, 1.0f / 1.5f); Rf = 2 * Rf / (1 + Rf);
    L = Rf * Lr + (1 - Rf) * L * mix(float3(1), gs.base, 0.6f);
  }
  float primT = g.dist;
  if (U.params.z > 0 && !((U.flags >> 8) & 512u)) {
    if ((U.flags >> 8) & 64u) {
      AtmoParams AP = atmoParams(U.atmo.w); float3 o = float3(0, AP.Rg + U.atmo.z, 0), tr;
      float3 ins = integrateScatter(AP, transLUT, msLUT, o, rd0, primT * 1e-3f, sunD, 8, tr) * U.sunIllum.rgb; L = L * tr + ins;
    } else {
      constexpr sampler ls(filter::linear, address::clamp_to_edge);
      float w = sqrt(saturate(primT * 1e-3f / AP_DMAX)); float2 uv = (float2(gid) + 0.5f + U.jitter) / float2(U.size);
      float z = max(w - 0.5f / AP_N, 0.5f / AP_N);
      float3 ins = apIns.sample(ls, float3(uv, z)).rgb, tr = apTr.sample(ls, float3(uv, z)).rgb;
      if (w < 1.0f / AP_N) { float k = w * AP_N; ins *= k; tr = mix(float3(1), tr, k); }
      L = L * tr + ins;
    }
  }
  L = min(L, float3(64.0f)); if (any(isnan(L)) || any(isinf(L))) L = 0;
  color.write(float4(L, 1), gid);
}

// 12-06 가려짐 자르기 (Occlusion.swift): 깊이 (역 Z) 를 8x8 칸마다 가장 먼 값 (최솟값) 으로 줄여 공유 버퍼에. 하늘 = 0
kernel void coverageReduce(depth2d<float, access::read> D [[texture(0)]], device float *out [[buffer(0)]], constant uint2 &dim [[buffer(1)]], uint2 g [[thread_position_in_grid]]) {
  if (g.x >= dim.x || g.y >= dim.y) return;
  uint W = D.get_width(), H = D.get_height(); float m = 1e30f;
  for (uint y = g.y * 8; y < min(g.y * 8 + 8, H); y++) for (uint x = g.x * 8; x < min(g.x * 8 + 8, W); x++) m = min(m, D.read(uint2(x, y)));
  out[g.y * dim.x + g.x] = m > 1e29f ? 0.0f : m;
}
