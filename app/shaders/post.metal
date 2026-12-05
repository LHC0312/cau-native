// 화면 출력: AgX 톤 (Sobotka), 비네팅, sRGB 부호화. 입력은 사전 노출된 HDR.

inline float3 agxContrast(float3 x) { float3 x2 = x * x, x4 = x2 * x2; return 15.5f * x4 * x2 - 40.14f * x4 * x + 31.96f * x4 - 6.868f * x2 * x + 0.4298f * x2 + 0.1191f * x - 0.00232f; }
inline float3 agx(float3 v) {
  const float3x3 m = float3x3(float3(0.842479062253094f, 0.0423282422610123f, 0.0423756549057051f),
                              float3(0.0784335999999992f, 0.878468636469772f, 0.0784336f),
                              float3(0.0792237451477643f, 0.0791661274605434f, 0.879142973793104f));
  const float mn = -12.47393f, mx = 4.026069f;
  v = m * max(v, 1e-10f); v = clamp(log2(v), mn, mx); v = (v - mn) / (mx - mn); return agxContrast(v);
}
inline float3 agxEotf(float3 v) {
  const float3x3 im = float3x3(float3(1.19687900512017f, -0.0528968517574562f, -0.0529716355144438f),
                               float3(-0.0980208811401368f, 1.15190312990417f, -0.0980434501171241f),
                               float3(-0.0990297440797205f, -0.0989611768448433f, 1.15107367264116f));
  return saturate(im * v);   // 결과는 표시용 (감마 2.2 부호 상태)
}
inline float3 agxLook(float3 v, float sat, float3 slope, float3 power) {
  float l = dot(v, float3(0.2126f, 0.7152f, 0.0722f)); v = pow(max(v * slope, 0.0f), power); return l + sat * (v - l);
}

struct PostU { uint2 inSize; uint2 outSize; float vignette; float sat; float contrast; float grain; uint frame; uint pad0; uint pad1; uint pad2; };

kernel void present(texture2d<float> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], texture2d<float> src2 [[texture(2)]], constant PostU &P [[buffer(0)]], device const float4 *ill [[buffer(1)]], uint2 gid [[thread_position_in_grid]]) {
  if (gid.x >= P.outSize.x || gid.y >= P.outSize.y) return;
  constexpr sampler s(filter::linear, address::clamp_to_edge);
  float2 uv = (float2(gid) + 0.5f) / float2(P.outSize);
  float3 c = src.sample(s, uv).rgb;
  if (P.pad1 != 0u) c = mix(c, src2.sample(s, uv).rgb, as_type<float>(P.pad1));   // 12-03: 멈춘 뒤 노이즈 제거 화면 -> 누적으로 천천히
  // 화이트 밸런스 (카메라 자동 WB 처럼 조명색을 중립으로, 80 %): von Kries, 선형 RGB
  if (P.pad0 == 1u) { dst.write(float4(sqrt(saturate(c / 16.0f)), 1), gid); return; }   // 측정용 선형 출력 (CAU_LIN=1)
  if (P.pad2 != 0u && P.pad1 == 0u) {   // 12-05 밤: 시간 확대 뒤 대비 적응 선명화 (AMD FidelityFX RCAS 식, MIT). 이웃 4 개의 최소 / 최대로 넘침 없는 만큼만, 압축 공간 x/(1+x) 에서 잼
    float2 t = 1.0f / float2(src.get_width(), src.get_height());
    float3 cb = src.sample(s, uv + float2(0, -t.y)).rgb, cd = src.sample(s, uv + float2(-t.x, 0)).rgb, cf = src.sample(s, uv + float2(t.x, 0)).rgb, ch = src.sample(s, uv + float2(0, t.y)).rgb;
    auto tm = [](float3 x) { x = max(x, 0.0f); return x / (1 + x); };
    float3 b = tm(cb), d = tm(cd), e = tm(c), f = tm(cf), h = tm(ch);
    float3 mn4 = min(min(b, d), min(f, h)), mx4 = max(max(b, d), max(f, h));
    float3 hitMin = mn4 / max(4 * mx4, 1e-5f), hitMax = (1 - mx4) / min(4 * mn4 - 4, -1e-5f);
    float3 lobeC = max(-hitMin, hitMax); float lobe = max(-0.1875f, min(max(lobeC.r, max(lobeC.g, lobeC.b)), 0.0f)) * as_type<float>(P.pad2);
    float3 o = (lobe * (b + d + f + h) + e) / (4 * lobe + 1);
    o = min(o, 0.999f); c = o / (1 - o);
  }
  float3 I = max(ill[0].rgb, float3(1e-6f)); float3 wb = luminance(I) / I; c *= mix(float3(1.0f), wb, 0.8f);
  // 렌즈 비네팅 (cos^4 근사의 약한 형태)
  float2 d = (uv - 0.5f) * float2(float(P.outSize.x) / float(P.outSize.y), 1.0f);
  c *= mix(1.0f, pow(saturate(1.0f - dot(d, d) * 0.35f), 2.0f), P.vignette);
  float3 a = agx(c);
  a = agxLook(a, P.sat, float3(1.0f), float3(P.contrast));
  float3 o = agxEotf(a);   // 감마 2.2 부호값 → 그대로 8비트 화면에
  if (P.grain > 0) { uint h = pcg(gid.x * 1973u + gid.y * 9277u + P.frame * 26699u); o += (float(h & 1023u) / 1023.0f - 0.5f) * P.grain; }
  dst.write(float4(saturate(o), 1), gid);
}

// 측광: 16x16 묶음마다 log2 휘도 합 (사전 노출 값). CPU 가 합쳐 EV 를 정함 (중앙 18 % 기준, 가운데 가중)
kernel void meter(texture2d<float> src [[texture(0)]], device float2 *partials [[buffer(0)]], uint2 gid [[thread_position_in_grid]], uint2 tg [[threadgroup_position_in_grid]], uint2 tgs [[threadgroups_per_grid]], uint li [[thread_index_in_threadgroup]]) {
  threadgroup float2 sh[256];
  float2 v = 0;
  uint w = src.get_width(), h = src.get_height();
  if (gid.x < w && gid.y < h) {
    float l = luminance(src.read(gid).rgb);
    float2 uv = (float2(gid) + 0.5f) / float2(w, h) - 0.5f; float wgt = exp(-dot(uv, uv) * 4.0f);  // 가운데 가중 측광
    if (isfinite(l)) v = float2(log2(max(l, 1e-5f)) * wgt, wgt);
  }
  sh[li] = v; threadgroup_barrier(mem_flags::mem_threadgroup);
  for (uint s = 128; s > 0; s >>= 1) { if (li < s) sh[li] += sh[li + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }
  if (li == 0) partials[tg.y * tgs.x + tg.x] = sh[0];
}
