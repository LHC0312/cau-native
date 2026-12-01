// 물리 대기 (Hillaire 2020, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique")
// 투과 LUT 256x64, 다중 산란 LUT 32x32, 하늘 보기 LUT 192x108. 단위 km.
// 에어로졸 (Mie) 은 서울 가시거리에 맞춰 배율 (Uniforms.atmo.w) 로 키운다.

struct AtmoParams {
  float Rg, Rt;
  float3 rayS; float rayH;
  float mieS, mieA, mieH, mieG;
  float3 ozA;
};
inline AtmoParams atmoParams(float aerosol) {
  AtmoParams p;
  p.Rg = 6360.0f; p.Rt = 6460.0f;
  p.rayS = float3(5.802f, 13.558f, 33.1f) * 1e-3f; p.rayH = 8.0f;
  p.mieS = 3.996e-3f * aerosol; p.mieA = 0.444e-3f * aerosol; p.mieH = 1.2f; p.mieG = 0.8f;   // Hillaire 2020: Mie 산란 3.996e-3, 소멸 4.440e-3 -> 흡수 0.444e-3 (11-18 밤 고침: 4.40e-3 로 읽어 흡수 10 배, 단일 산란 알베도 0.48 -> 0.9. 하늘 하얀 산란 몫이 빠져 그늘이 파랗고 해 받는 면도 차가웠음)
  p.ozA = float3(0.650f, 1.881f, 0.085f) * 1e-3f;
  return p;
}
struct Medium { float3 scatR; float scatM; float3 ext; };
inline Medium medium(AtmoParams p, float h) {
  Medium m; float dr = exp(-h / p.rayH), dm = exp(-h / p.mieH), doz = max(0.0f, 1.0f - abs(h - 25.0f) / 15.0f);
  m.scatR = p.rayS * dr; m.scatM = p.mieS * dm;
  m.ext = m.scatR + (p.mieS + p.mieA) * dm + p.ozA * doz;
  return m;
}
inline float raySphere(float3 o, float3 d, float r) {   // 가장 가까운 양의 교차, 없으면 -1
  float b = dot(o, d), c = dot(o, o) - r * r, D = b * b - c; if (D < 0) return -1.0f;
  float s = sqrt(D), t0 = -b - s, t1 = -b + s; return t0 > 0 ? t0 : (t1 > 0 ? t1 : -1.0f);
}
inline float phaseR(float c) { return 3.0f / (16.0f * PI) * (1.0f + c * c); }
inline float phaseM(float c, float g) { float g2 = g * g; return 3.0f / (8.0f * PI) * ((1.0f - g2) * (1.0f + c * c)) / ((2.0f + g2) * pow(1.0f + g2 - 2.0f * g * c, 1.5f)); }

// 투과 LUT 좌표 (Bruneton 매핑)
inline float2 transUV(AtmoParams p, float r, float mu) {
  float H = sqrt(p.Rt * p.Rt - p.Rg * p.Rg), rho = sqrt(max(0.0f, r * r - p.Rg * p.Rg));
  float disc = r * r * (mu * mu - 1.0f) + p.Rt * p.Rt, d = max(0.0f, -r * mu + sqrt(max(0.0f, disc)));
  float dmin = p.Rt - r, dmax = rho + H;
  return float2((d - dmin) / (dmax - dmin), rho / H);
}
inline void transRMu(AtmoParams p, float2 uv, thread float &r, thread float &mu) {
  float H = sqrt(p.Rt * p.Rt - p.Rg * p.Rg), rho = H * uv.y; r = sqrt(rho * rho + p.Rg * p.Rg);
  float dmin = p.Rt - r, dmax = rho + H, d = dmin + uv.x * (dmax - dmin);
  mu = d == 0 ? 1.0f : (H * H - rho * rho - d * d) / (2.0f * r * d); mu = clamp(mu, -1.0f, 1.0f);
}

kernel void atmoTransmittance(texture2d<float, access::write> out [[texture(0)]], constant Uniforms &U [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
  AtmoParams p = atmoParams(U.atmo.w);
  float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());
  float r, mu; transRMu(p, uv, r, mu);
  float3 o = float3(0, r, 0), d = float3(sqrt(1 - mu * mu), mu, 0);
  float t = raySphere(o, d, p.Rt); float3 od = 0; const int N = 64;
  for (int i = 0; i < N; i++) { float s = (i + 0.5f) / N * t; float h = length(o + d * s) - p.Rg; od += medium(p, h).ext * (t / N); }
  out.write(float4(exp(-od), 1), gid);
}

inline float3 sampleTrans(texture2d<float> T, AtmoParams p, float r, float mu) {
  constexpr sampler s(filter::linear, address::clamp_to_edge);
  return T.sample(s, transUV(p, r, mu)).rgb;
}

// 다중 산란 LUT (Hillaire 5.5절): 등방 2차 이상 산란 근사
kernel void atmoMultiScatter(texture2d<float, access::write> out [[texture(0)]], texture2d<float> T [[texture(1)]], constant Uniforms &U [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
  AtmoParams p = atmoParams(U.atmo.w);
  float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());
  float cosSun = uv.x * 2 - 1, h = mix(0.0f, p.Rt - p.Rg, uv.y);
  float3 o = float3(0, p.Rg + h + 1e-3f, 0), sun = float3(sqrt(max(0.0f, 1 - cosSun * cosSun)), cosSun, 0);
  float3 L2 = 0, F = 0; const int SQ = 8; float alb = U.params.x;
  for (int a = 0; a < SQ; a++) for (int b = 0; b < SQ; b++) {
    float th = PI * (a + 0.5f) / SQ, ph = acos(1 - 2 * (b + 0.5f) / SQ);
    float3 d = float3(cos(th) * sin(ph), cos(ph), sin(th) * sin(ph));
    float tg = raySphere(o, d, p.Rg), tt = raySphere(o, d, p.Rt); float tmax = tg > 0 ? tg : tt;
    const int N = 20; float3 lum = 0, fms = 0, thr = 1; float dt = tmax / N;
    for (int i = 0; i < N; i++) {
      float3 x = o + d * (i + 0.5f) * dt; float r = length(x), hh = r - p.Rg; Medium m = medium(p, hh);
      float3 tr = exp(-m.ext * dt), sc = m.scatR + m.scatM;
      float muS = dot(x / r, sun); float3 ts = sampleTrans(T, p, r, muS);
      float3 S = ts * sc * (1.0f / (4 * PI));
      lum += thr * (S - S * tr) / max(m.ext, 1e-7f); fms += thr * (sc - sc * tr) / max(m.ext, 1e-7f); thr *= tr;
    }
    if (tg > 0) { float3 x = o + d * tg; float r = length(x); float muS = dot(x / r, sun); lum += thr * sampleTrans(T, p, r, muS) * saturate(muS) * alb / PI; }
    L2 += lum / (SQ * SQ); F += fms / (SQ * SQ);
  }
  out.write(float4(L2 / (1 - F), 1), gid);
}

inline float3 sampleMS(texture2d<float> M, AtmoParams p, float h, float cosSun) {
  constexpr sampler s(filter::linear, address::clamp_to_edge);
  return M.sample(s, float2(cosSun * 0.5f + 0.5f, h / (p.Rt - p.Rg))).rgb;
}

// 한 점에서 한 방향으로 대기 안 산란 적분 (하늘 보기 LUT, 대기 원근 공용). tmax km.
inline float3 integrateScatter(AtmoParams p, texture2d<float> T, texture2d<float> M, float3 o, float3 d, float tmax, float3 sun, int N, thread float3 &transOut) {
  float cs = dot(d, sun), pr = phaseR(cs), pm = phaseM(cs, p.mieG);
  float3 L = 0, thr = 1; float dt = tmax / N;
  for (int i = 0; i < N; i++) {
    float3 x = o + d * (i + 0.5f) * dt; float r = length(x), h = max(0.0f, r - p.Rg); Medium m = medium(p, h);
    float muS = dot(x / r, sun); float3 ts = sampleTrans(T, p, r, muS);
    float gs = raySphere(x, sun, p.Rg) > 0 ? 0.0f : 1.0f;   // 땅 그림자
    float3 S = (m.scatR * pr + m.scatM * pm) * ts * gs + (m.scatR + m.scatM) * sampleMS(M, p, h, muS);
    float3 tr = exp(-m.ext * dt);
    L += thr * (S - S * tr) / max(m.ext, 1e-7f); thr *= tr;
  }
  transOut = thr; return L;
}

// 하늘 보기 LUT: 가로 = 방위 (해 기준), 세로 = 고도 (지평선 근처 촘촘)
kernel void atmoSkyView(texture2d<float, access::write> out [[texture(0)]], texture2d<float> T [[texture(1)]], texture2d<float> M [[texture(2)]], constant Uniforms &U [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
  AtmoParams p = atmoParams(U.atmo.w);
  float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());
  float r = p.Rg + U.atmo.z; float3 o = float3(0, r, 0);
  float horizon = -acos(clamp(p.Rg / r, -1.0f, 1.0f)) * 0.0f; // 카메라가 낮아 지평선 내림각 무시
  float v = uv.y < 0.5f ? -(1 - uv.y * 2) * (1 - uv.y * 2) : (uv.y * 2 - 1) * (uv.y * 2 - 1);
  float el = v * PI * 0.5f + horizon, az = (uv.x * 2 - 1) * PI;
  float3 sun = float3(0, U.sunDir.y, sqrt(max(0.0f, 1 - U.sunDir.y * U.sunDir.y)));
  float3 d = float3(cos(el) * sin(az), sin(el), cos(el) * cos(az));
  float tg = raySphere(o, d, p.Rg), tt = raySphere(o, d, p.Rt); float tmax = tg > 0 ? tg : tt;
  float3 tr; float3 L = integrateScatter(p, T, M, o, d, tmax, sun, 40, tr);
  out.write(float4(L, 1), gid);
}

// 방향 d (월드, y 위) 의 하늘 빛 (해 원반 뺌). 하늘 보기 LUT 를 해 방위 기준으로 읽음
inline float3 skyRadiance(texture2d<float> SV, float3 d, float3 sunDir) {
  constexpr sampler s(filter::linear, address::clamp_to_edge, s_address::repeat);
  float el = asin(clamp(d.y, -1.0f, 1.0f));
  float2 sh = normalize(float2(sunDir.x, sunDir.z) + 1e-6f), dh = float2(d.x, d.z);
  float az = atan2(sh.x * dh.y - sh.y * dh.x, dot(sh, dh));
  float v = el / (PI * 0.5f); float vy = v < 0 ? 0.5f - sqrt(-v) * 0.5f : 0.5f + sqrt(v) * 0.5f;
  return SV.sample(s, float2(az / (2 * PI) + 0.5f, vy)).rgb;
}

// --- 얇은 구름층 (새털 / 높층구름 쪽: 한국 하늘은 뭉게구름보다 옅은 층과 줄무늬, 연무) ---
inline float vnoise(float2 p) {
  float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
  auto h = [](float2 q) { return float(pcg(uint(int(q.x) * 73856093) ^ uint(int(q.y) * 19349663)) & 65535u) / 65535.0f; };
  return mix(mix(h(i), h(i + float2(1, 0)), f.x), mix(h(i + float2(0, 1)), h(i + float2(1, 1)), f.x), f.y);
}
inline float fbm(float2 p) { float a = 0.5f, s = 0; for (int k = 0; k < 6; k++) { s += a * vnoise(p); p = float2(p.x * 1.9f - p.y * 0.6f, p.x * 0.6f + p.y * 1.9f) + 13.1f; a *= 0.5f; } return s; }
inline float fbm4(float2 p) { float a = 0.5f, s = 0; for (int k = 0; k < 4; k++) { s += a * vnoise(p); p = float2(p.x * 2.03f - p.y * 0.5f, p.x * 0.5f + p.y * 2.03f) + 7.7f; a *= 0.5f; } return s / 0.9375f; }
// 구름 광학 두께 (점 xz km). 바람 방향으로 3 배 늘임 + 도메인 비틀림
inline float cloudTau(constant Uniforms &U, float2 xz) {
  float cov = U.clouds.x; if (cov <= 0.001f) return 0;
  float2 q = xz + float2(U.clouds.w, 0.3f * U.clouds.w);
  float2 st = float2(q.x * 0.18f, q.y * 0.55f);
  float2 w = float2(fbm(st * 0.7f + 3.0f), fbm(st * 0.7f + 9.0f));
  float n = fbm4(st + w * 1.6f) * 0.9375f + 0.023f;   // + 0.023 = 빠진 두 옥타브의 평균 몫 (덮임 그대로)   // 11-18 밤: 6 -> 4 옥타브 (늘인 축에 수직으로 6 옥타브면 80 m 결이 나와 지평 쪽에서 바늘 줄)
  n += (vnoise(q * 0.9f + 5.0f) - 0.5f) * 0.10f;   // 늘이지 않은 잔 결 (뭉친 새털)
  float d = saturate((n - (1.0f - cov) * 0.62f - 0.12f) * 3.0f);
  return d * d * U.clouds.y;
}
// 하늘 광선의 구름: (산란 빛, 투과율). 산란 = 해 (구름 높이 투과) x 위상 (HG 두 개) + 하늘 주변광
inline float4 cirrusLayer(constant Uniforms &U, texture2d<float> T, texture2d<float> SV, float3 rd, float3 sunD) {
  if (rd.y < 0.02f || U.clouds.x <= 0.001f) return float4(0, 0, 0, 1);
  float H = U.clouds.z - U.atmo.z; float t = H / rd.y;   // km
  float2 xz = U.camPos.xz * 1e-3f + rd.xz * t;
  // 화소 발자국 걸러 내기 (11-18 밤): 지평 가까이 화소 하나가 구름 판에서 시선 방향으로 t x pa / rd.y 만큼 늘어나 덮는데 잡음을 한 점만 읽어
  // 바늘 같은 가는 줄이 생겼음 (드론 B22 짝). 발자국 길이만큼 시선 방향으로 4 점 평균 (화소 각 pa = 세로 tan / 세로 화소)
  float pa = 2 * U.camPos.w / float(max(U.size.y, 1u)), foot = t * pa / max(rd.y, 0.02f), side = t * pa;
  float2 rdir = normalize(rd.xz + 1e-6f), sdir = float2(-rdir.y, rdir.x);
  float ct = 0;
  for (int k = 0; k < 4; k++) { float o = (float(k) + 0.5f) / 4.0f - 0.5f; ct += cloudTau(U, xz + rdir * (o * foot * 1.5f) + sdir * ((k & 1) ? 0.5f : -0.5f) * side); }
  float tau = ct * 0.25f / max(rd.y, 0.08f) * 0.35f;
  if (tau <= 1e-4f) return float4(0, 0, 0, 1);
  float Tr = exp(-tau);
  AtmoParams p = atmoParams(U.atmo.w);
  float3 sunAt = sampleTrans(T, p, p.Rg + U.clouds.z, sunD.y);
  float c = dot(rd, sunD);
  float hg1 = (1 - 0.64f) / (4 * PI * pow(1 + 0.64f - 1.6f * c, 1.5f)), hg2 = (1 - 0.09f) / (4 * PI * pow(1 + 0.09f + 0.6f * c, 1.5f));
  float ph = mix(hg2, hg1, 0.7f);
  float3 amb = skyRadiance(SV, float3(0, 1, 0), sunD) * 2.2f;
  float3 S = (sunAt * ph * 1.8f + amb) * (1 - Tr);
  // 먼 새털의 대기 원근 (적운과 같은 식): 구름까지 광선 소멸의 절반으로 하늘 쪽에 섞음. 전에는 40 km 밖 구름도 연무 없이 또렷했음
  float ta = sampleTrans(T, p, p.Rg + U.atmo.z, rd.y).g;   // 카메라 -> 대기 밖 투과 (구름 높이 7 km 위 대기는 얇아 구름까지 투과로 씀). 땅 높이 소멸을 전 구간에 걸면 지나치게 지워졌음
  return float4(S * ta, 1 - (1 - Tr) * ta);
}

// --- 낮은 갠날 적운 (11-18 밤): VR 사진 pano11764 (덮임 약 10~20 %, 납작한 밑면, 흰 윗면 / 옅은 회색 밑면) / pano11739 (많음). 11765 / 11838 은 맑음.
// 2.5D: 덮임 함수 = 덩이 높이장 (밑면 CU_BASE km 위로 0..CU_TOP km 돔). 광선은 판 사이를 걸음 (지터) 으로 지남. 덮임 = U.camFwd.w (0 이면 비용 0)
// 소멸 45 /km (LWC 0.3 g/m3, 반지름 10 um: 3 LWC / (2 rho r), 어림). 해 쪽 깊이는 위로 빠져나가는 길이 (옆 빠짐 무시), 다중 산란 = 옥타브 셋 (Wrenninge 2013 식, 계수 어림)
constant float CU_BASE = 1.5f, CU_TOP = 0.9f, CU_SIG = 45.0f;
inline float vnoise3(float3 p) {
  float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
  auto h = [](float3 q) { return float(pcg(uint(int(q.x) * 73856093) ^ uint(int(q.y) * 19349663) ^ uint(int(q.z) * 83492791)) & 65535u) / 65535.0f; };
  float a0 = mix(mix(h(i), h(i + float3(1, 0, 0)), f.x), mix(h(i + float3(0, 1, 0)), h(i + float3(1, 1, 0)), f.x), f.y);
  float a1 = mix(mix(h(i + float3(0, 0, 1)), h(i + float3(1, 0, 1)), f.x), mix(h(i + float3(0, 1, 1)), h(i + float3(1, 1, 1)), f.x), f.y);
  return mix(a0, a1, f.z);
}
inline float cuHeight(constant Uniforms &U, float2 xz, float y = 0.3f) {   // km, 0 = 구름 없음. y = 밑면 위 높이 (잔 결이 높이에 따라 바뀜 → 옆면이 기둥처럼 안 보임)
  float cov = U.camFwd.w;
  float2 q = xz + float2(U.clouds.w * 1.3f, 0.2f * U.clouds.w) + float2(37.0f, 11.0f);
  float big = fbm4(q * 0.55f);
  float3 w = float3(q.x, y * 1.4f, q.y) * 3.3f;   // 잔 결 (꽃양배추) 은 3D: 옆면이 세로 기둥 결로 번지지 않게
  float fine = vnoise3(w) * 0.55f + vnoise3(w * 2.3f + 3.1f) * 0.3f + vnoise(q * 17.0f) * 0.15f;
  float m = big * 0.78f + fine * 0.22f;
  float d = saturate((m - (0.66f - 0.30f * cov)) * 7.0f);   // 문턱: 덮임 0.15 -> 하늘 약 15 % (numpy 같은 잡음으로 어림)
  return CU_TOP * sqrt(d) * (0.55f + 0.45f * big);
}
inline float4 cumulusLayer(constant Uniforms &U, texture2d<float> T, texture2d<float> SV, float3 rd, float3 sunD, float jit, int N) {
  if (U.camFwd.w <= 0.001f || rd.y < 0.015f) return float4(0, 0, 0, 1);
  float h0 = CU_BASE - U.atmo.z, t0 = h0 / rd.y, t1 = (h0 + CU_TOP) / rd.y;   // km
  if (t0 > 80.0f) return float4(0, 0, 0, 1);
  AtmoParams p = atmoParams(U.atmo.w);
  float3 sunAt = sampleTrans(T, p, p.Rg + CU_BASE, sunD.y);
  float c = dot(rd, sunD);
  float hg1 = (1 - 0.64f) / (4 * PI * pow(1 + 0.64f - 1.6f * c, 1.5f)), hg2 = (1 - 0.04f) / (4 * PI * pow(1 + 0.04f + 0.4f * c, 1.5f));
  float3 skyUp = skyRadiance(SV, float3(0, 1, 0), sunD), skyHz = skyRadiance(SV, normalize(float3(-sunD.x, 0.15f, -sunD.z)), sunD);
  float3 gnd = sunAt * max(sunD.y, 0.0f) * U.params.x / PI + skyUp * U.params.x;   // 땅 되비침 (밑면)
  float dt = (t1 - t0) / float(N); float3 S = 0; float Tr = 1;
  float2 cxz = U.camPos.xz * 1e-3f;
  for (int i = 0; i < N; i++) {
    float t = t0 + (float(i) + jit) * dt; float3 x = float3(cxz.x, 0, cxz.y) + rd * t;
    float y = rd.y * t - h0;   // 밑면 위 높이 km
    float hh = cuHeight(U, float2(x.x, x.z), y); if (y >= hh || y < 0) continue;
    float dens = saturate((hh - y) / 0.05f) * saturate(y / 0.03f);   // 가장자리 / 밑면 50 m / 30 m 안에서 옅어짐
    // 해 쪽 구름 속 길이: 해 방향으로 네 걸음 (0.04 / 0.12 / 0.3 / 0.65 km) 덩이 안인지 봄 → 옆 / 밑면이 그늘짐
    float od = 0, sp = 0;
    for (int k = 0; k < 4; k++) {
      float sl = k == 0 ? 0.04f : (k == 1 ? 0.12f : (k == 2 ? 0.3f : 0.65f)), seg = sl - sp; sp = sl;
      float3 xs = x + sunD * sl; float ys = y + sunD.y * sl;
      if (ys > 0) od += CU_SIG * seg * saturate((cuHeight(U, float2(xs.x, xs.z), ys) - ys) / 0.05f);
    }
    float3 sunS = sunAt * (exp(-od) * mix(hg2, hg1, 0.6f) + 0.30f * exp(-od * 0.12f) * mix(hg2, hg1, 0.3f) + 0.12f * exp(-od * 0.025f) * hg2);
    float hf = saturate(y / max(hh, 1e-3f));
    float3 amb = mix(skyHz * 0.5f + gnd * 0.5f, skyUp, hf);   // 두꺼운 구름 속 주변광 = 둘레 평균 휘도: 밑면은 옆 하늘 + 땅, 윗면은 위 하늘 (어림)
    float3 Sp = sunS + amb;
    float e = exp(-CU_SIG * dens * dt);   // dt = 광선 길이 km
    S += Tr * Sp * (1 - e); Tr *= e;
    if (Tr < 0.02f) { Tr = 0; break; }
  }
  // 먼 구름의 대기 원근: 구름까지 광선의 소멸 (가시거리 몫 절반 = 구름 높이 연무가 옅음, 어림) 으로 하늘 쪽으로 섞음
  float3 tz = sampleTrans(T, p, p.Rg + U.atmo.z, rd.y), tc = sampleTrans(T, p, p.Rg + CU_BASE, rd.y); float ta = tz.g / max(tc.g, 1e-3f);   // 카메라 -> 구름 밑면 투과 = (카메라 -> 대기 밖) / (구름 -> 대기 밖)
  return float4(S * ta, 1 - (1 - Tr) * ta);
}
// 하늘 광선의 구름 전체: 새털 (위) 를 적운 (아래) 이 가림. N = 적운 걸음 수
inline float4 cloudLayer(constant Uniforms &U, texture2d<float> T, texture2d<float> SV, float3 rd, float3 sunD, float jit = 0.5f, int N = 24) {
  float4 ci = cirrusLayer(U, T, SV, rd, sunD);
  float4 cu = cumulusLayer(U, T, SV, rd, sunD, jit, N);
  return float4(ci.rgb * cu.w + cu.rgb, ci.w * cu.w);
}
// 땅 점 p (m) 에서 해 쪽 구름 투과율 (구름 그림자)
inline float cloudShadow(constant Uniforms &U, float3 p, float3 sunD) {
  if ((U.clouds.x <= 0.001f && U.camFwd.w <= 0.001f) || sunD.y < 0.02f) return 1;
  float t = (U.clouds.z - p.y * 1e-3f) / sunD.y; float2 xz = p.xz * 1e-3f + sunD.xz * t;
  float sh = exp(-cloudTau(U, xz) * 0.35f / max(sunD.y, 0.08f) * 0.6f);
  if (U.camFwd.w > 0.001f) {   // 적운 그림자: 해 광선이 판 가운데 높이를 지나는 점의 덩이 두께 (직달 거의 0, 다중 산란 몫 조금)
    float tc = (CU_BASE + CU_TOP * 0.35f - p.y * 1e-3f) / sunD.y; float hh = cuHeight(U, p.xz * 1e-3f + sunD.xz * tc);
    sh *= mix(1.0f, 0.06f, 1 - exp(-hh * 25.0f));
  }
  return sh;
}
