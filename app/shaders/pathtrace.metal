// 실시간 경로 추적 (하드웨어 광선 추적). 한 픽셀 1 경로 / 프레임.
// 출력: 잡음 색 + MetalFX 노이즈 제거기 안내 버퍼 (깊이, 움직임, 법선, 확산 / 정반사 알베도, 거칠기)
// 누적 모드 (정지 화면, 촬영): accum 에 평균.

typedef intersector<triangle_data, instancing, world_space_data> Isect;
typedef Isect::result_type Hit;

struct TexSet { float4 mean; float4 params; texture2d<float> albedo; texture2d<float> normal; texture2d<float> rough; uint2 pad; };  // params: x 타일 m, y 평균 거칠기, z 법선 세기

struct Scene {
  instance_acceleration_structure accel;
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
  float2 nightWin;   // x = 창 불빛 비율 (0 이면 낮), y = 휘도
  int season;        // 0 여름, 1 가을
  uint perf;         // CAU_PERF (시험 깃발)
};
template <typename SC> inline bool U_night_on(const thread SC &S) { return S.nightWin.x > 0; }
template <typename SC> inline int U_season(const thread SC &S) { return S.season; }

struct Surf {
  float3 p, ng, n, base, emis; float rough, metal, opacity; uint flags; float ior, transmission; float2 uv; uint kind; float3 ftint; float coatR;
};

// Wächter & Binder 2019, Ray Tracing Gems 6장: 자기 교차를 피하는 원점 밀기
inline float3 offsetRay(float3 p, float3 n) {
  const float origin = 1.0f / 32.0f, fscale = 1.0f / 65536.0f, iscale = 256.0f;
  int3 of = int3(iscale * n);
  float3 pi = float3(as_type<float>(as_type<int>(p.x) + ((p.x < 0) ? -of.x : of.x)),
                     as_type<float>(as_type<int>(p.y) + ((p.y < 0) ? -of.y : of.y)),
                     as_type<float>(as_type<int>(p.z) + ((p.z < 0) ? -of.z : of.z)));
  return float3(abs(p.x) < origin ? p.x + fscale * n.x : pi.x, abs(p.y) < origin ? p.y + fscale * n.y : pi.y, abs(p.z) < origin ? p.z + fscale * n.z : pi.z);
}

// 세계 공간 삼면 투영 질감. 잰 평균색 x (질감 / 질감 평균), 거칠기도 비로. 법선은 화이트아웃 섞기 (Golus 2017)
inline void applyTex(device const TexSet &T, thread Surf &s, float cone) {
  float tile = T.params.x; float3 p = s.p / tile;
  float3 w = pow(abs(s.ng), float3(4.0f)); w /= max(w.x + w.y + w.z, 1e-6f);
  float lod = max(0.0f, log2(max(cone, 1e-6f) / tile * float(T.albedo.get_width())));
  constexpr sampler sm(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(1));
  float3 c = 0, n = s.n; float r = 0; float3 acc = 0; float st = T.params.z;
  if (w.x > 0.02f) { float2 uv = p.zy; c += T.albedo.sample(sm, uv, level(lod)).rgb * w.x; r += T.rough.sample(sm, uv, level(lod)).r * w.x;
    float3 t = T.normal.sample(sm, uv, level(lod)).xyz * 2 - 1; t.xy *= st; float3 q = float3(t.xy + n.zy, abs(t.z) * n.x); acc += q.zyx * w.x; }
  if (w.y > 0.02f) { float2 uv = p.xz; c += T.albedo.sample(sm, uv, level(lod)).rgb * w.y; r += T.rough.sample(sm, uv, level(lod)).r * w.y;
    float3 t = T.normal.sample(sm, uv, level(lod)).xyz * 2 - 1; t.xy *= st; float3 q = float3(t.xy + n.xz, abs(t.z) * n.y); acc += q.xzy * w.y; }
  if (w.z > 0.02f) { float2 uv = p.xy; c += T.albedo.sample(sm, uv, level(lod)).rgb * w.z; r += T.rough.sample(sm, uv, level(lod)).r * w.z;
    float3 t = T.normal.sample(sm, uv, level(lod)).xyz * 2 - 1; t.xy *= st; float3 q = float3(t.xy + n.xy, abs(t.z) * n.z); acc += q * w.z; }
  float ws = (w.x > 0.02f ? w.x : 0) + (w.y > 0.02f ? w.y : 0) + (w.z > 0.02f ? w.z : 0);
  c /= max(ws, 1e-4f); r /= max(ws, 1e-4f);
  float3 ratio = clamp(c / max(T.mean.rgb, float3(0.01f)), 0.0f, 3.0f);
  { float rl = dot(ratio, float3(0.2126f, 0.7152f, 0.0722f)); ratio = max(rl + (ratio - rl) * T.params.w, 0.0f); }   // 색조 결 줄이기 (materials.json chroma): 이끼 / 흙이 섞인 질감은 채널마다 나누면 회색 흙이 보라 / 분홍 반점으로 떴음 (11-19 점검)
  s.base = saturate(s.base * ratio);
  s.rough = clamp(s.rough * r / T.params.y, 0.03f, 1.0f);
  float3 nn = normalize(acc); if (dot(nn, s.ng) > 0.05f && all(isfinite(nn))) s.n = nn;
}

// 대용 수관 막힘 확률: 밖에서 들어오면 평균 현 전체 (transmission 칸), 안에서 (잎에서) 나가면 지나온 거리만큼 (ior 칸 = 평균 현 길이)
inline float proxyBlock(const thread Scene &S, const thread Hit &h, float3 rd, Material m) {
  InstData inst = S.insts[h.instance_id]; SubMesh sm = S.subs[inst.subBase + h.geometry_id];
  uint base = sm.indexOffset + h.primitive_id * 3; float4x3 M = h.object_to_world_transform;
  float3 p0 = M * float4(float3(S.pos[S.indices[base] + sm.vertexBase]), 1), p1 = M * float4(float3(S.pos[S.indices[base + 1] + sm.vertexBase]), 1), p2 = M * float4(float3(S.pos[S.indices[base + 2] + sm.vertexBase]), 1);
  bool exiting = dot(cross(p1 - p0, p2 - p0), rd) > 0;   // 구 삼각형은 바깥쪽 반시계
  if (!exiting) return m.transmission;
  float tau = -log(max(1.0f - m.transmission, 1e-3f));
  return 1.0f - exp(-tau * h.distance / max(m.ior, 0.1f));
}
// 12-04 래스터 길: 맞은 점 정보를 광선 추적 결과 (Hit) 대신 이 구조로 받아 경로 추적 / 래스터 (가시성 버퍼) 가 같은 재질 함수를 씀
struct HitRec { uint inst; uint sub; uint prim; float2 bc; float4x3 M; float dist; };
template <typename SC> inline Surf surfaceCore(const thread SC &S, const thread HitRec &h, float3 ro, float3 rd, float cone, float2 jit);
inline Surf surface(const thread Scene &S, const thread Hit &h, float3 ro, float3 rd, float cone, float2 jit) {
  HitRec r{h.instance_id, S.insts[h.instance_id].subBase + h.geometry_id, h.primitive_id, h.triangle_barycentric_coord, h.object_to_world_transform, h.distance};
  return surfaceCore(S, r, ro, rd, cone, jit);
}
template <typename SC> inline Surf surfaceCore(const thread SC &S, const thread HitRec &h, float3 ro, float3 rd, float cone, float2 jit) {
  Surf s; s.coatR = 0.035f;
  InstData inst = S.insts[h.inst];
  SubMesh sm = S.subs[h.sub];
  uint base = sm.indexOffset + h.prim * 3;
  uint i0 = S.indices[base] + sm.vertexBase, i1 = S.indices[base + 1] + sm.vertexBase, i2 = S.indices[base + 2] + sm.vertexBase;
  float2 bc = h.bc; float w0 = 1 - bc.x - bc.y;
  float4x3 M = h.M;
  float3 p0 = M * float4(float3(S.pos[i0]), 1), p1 = M * float4(float3(S.pos[i1]), 1), p2 = M * float4(float3(S.pos[i2]), 1);
  s.p = ro + rd * h.dist;
  float3 ng = cross(p1 - p0, p2 - p0); float lg = length(ng); ng = lg > 0 ? ng / lg : -rd;
  VAttr a0 = S.attrs[i0], a1 = S.attrs[i1], a2 = S.attrs[i2];
  float3 c0 = M[0], c1 = M[1], c2 = M[2];
  float3x3 Nm = float3x3(cross(c1, c2), cross(c2, c0), cross(c0, c1));   // 수반 행렬 = 역전치 x det
  float3 nObj = octDecode(a0.nrm) * w0 + octDecode(a1.nrm) * bc.x + octDecode(a2.nrm) * bc.y;
  float3 n = (sm.flags & 1u) ? normalize(Nm * nObj) : ng;
  if (determinant(float3x3(c0, c1, c2)) < 0) n = -n;
  if (dot(ng, rd) > 0) ng = -ng;            // 앞면 쪽으로
  if (dot(n, ng) < 0) n = -n;
  // 꺾인 보간 법선이 시선 뒤로 가지 않게
  float nv = dot(n, -rd); if (nv < 0.02f) n = normalize(n + ng * (0.02f - nv) * 2.0f);
  s.ng = ng; s.n = n;
  s.uv = a0.uv * w0 + a1.uv * bc.x + a2.uv * bc.y;
  Material m = S.mats[inst.matBase + sm.matSlot];
  if (m.flags & F_TERRAIN) {   // 바닥 분류 지도 (0.25 m, lite seg.png). 표본마다 ±0.2 m 흔들어 경계를 섞음
    if (jit.x < 0) { uint hh = pcg(uint(int(floor(s.p.x / 0.03f)) * 73856093) ^ uint(int(floor(s.p.z / 0.03f)) * 19349663)); jit = float2(float(hh & 1023u), float((hh >> 10) & 1023u)) / 1023.0f; }   // 12-03 실시간: 표본마다 새 난수면 경계가 프레임마다 끓음 -> 3 cm 세계 칸 해시 (땅에 붙은 고른 섞임)
    float2 q = (s.p.xz + (jit - 0.5f) * 0.4f - float2(-560.0f, -230.0f)) / 0.25f;
    uint cls = 0; if (q.x >= 0 && q.y >= 0 && q.x < float(S.classMap.get_width()) && q.y < float(S.classMap.get_height())) cls = S.classMap.read(uint2(q)).r;
    m = S.classMats[min(cls, 7u)];
    if (cls == 2) {   // 보도: S-Map 색도 (r/g, b/g, 4 m 칸) 를 밝기 그대로 두고 적용 + 절차 블록
      constexpr sampler ts(filter::linear, address::clamp_to_edge);
      float4 t = S.tintMap.sample(ts, (s.p.xz - float2(-560.0f, -230.0f)) / float2(840.0f, 910.0f));
      if (t.a > 0.5f) { float3 ch = float3(t.r / 0.498f, 1.0f, t.b / 0.498f); float l = luminance(m.baseColor.rgb); m.baseColor.rgb = ch * (l / luminance(ch)); }
      m.kind = 1;
    }
  }
  if (S.perf & 128u) m.kind = 0;   // 시험 128: 절차 재질 끔 (비용 재기)
  float3 col = m.baseColor.rgb;
  if (m.flags & F_VCOL) col *= unpackCol(a0.col) * w0 + unpackCol(a1.col) * bc.x + unpackCol(a2.col) * bc.y;
  if ((inst.flags & 2u) && (m.flags & F_LEAF) && U_season(S) > 0) { float3 tc = unpackCol(inst.tint); col = tc * (luminance(col) / max(luminance(tc), 1e-3f)) * 1.6f; }   // 가을 잎색 (밝기 유지, 단풍은 조금 밝음)
  else if (inst.flags & 1u) col *= unpackCol(inst.tint);
  if ((inst.flags & 4u) && (m.flags & (F_LEAF | F_PROXY)) && U_season(S) == 0) col *= float3(float((inst.flags >> 8) & 255u), float((inst.flags >> 16) & 255u), float((inst.flags >> 24) & 255u)) * (1.0f / 127.5f);   // 여름 잎색 배율 (나무마다 수종 / 개체 차, Forest 11-20)
  s.rough = m.rough; s.metal = m.metal;
  if (m.flags & F_VRM) {
    s.rough = (float(a0.rough) * w0 + float(a1.rough) * bc.x + float(a2.rough) * bc.y) / 65535.0f;
    s.metal = (float(a0.metal) * w0 + float(a1.metal) * bc.x + float(a2.metal) * bc.y) / 65535.0f;
  }
  s.base = saturate(col); s.ftint = float3(1); if ((m.flags & F_WINDOW) && m.emissive.a == 0 && any(m.emissive.rgb > 0)) s.ftint = m.emissive.rgb;   /* 창 반사 색조 (코팅 유리, emissive.rgb, a = 0) */
  s.emis = (m.flags & 0x400u) ? float3(0) : m.emissive.rgb * m.emissive.a; s.opacity = m.baseColor.a; s.flags = m.flags; s.ior = m.ior; s.transmission = m.transmission; s.kind = m.kind;
  s.rough = clamp(s.rough, 0.02f, 1.0f);
  if (m.flags & F_WATER) {   // 잔물결 진폭 WAVE_A (아래 정의)
    const float WAVE_A = 0.0000075f;   // 11-18 밤: pano11838 사진은 거의 거울 (비친 107 / 나무 가장자리 흔들림 1~2 px @ 1280 px, 화각 45 = 0.035~0.07°, 반사 방향 = 기울기 x 2 -> 최대 기울기 0.02~0.035°). 옛 0.0003 은 다섯 물결 합 최대 약 1.8° 로 반사가 가로 줄로 깨졌음 -> 1/40 (최대 약 0.045°)
    // 잔물결: 여러 방향 사인 합 (바람 약함, 진폭 / 파장 어림)
    float2 q = s.p.xz; float2 g = 0;
    const float2 dirs[5] = { float2(1, 0.2), float2(-0.4, 1), float2(0.7, -0.7), float2(-1, -0.3), float2(0.2, -1) };
    const float wl[5] = { 0.9f, 0.55f, 0.37f, 0.23f, 0.15f };
    for (int k = 0; k < 5; k++) { float2 d = normalize(dirs[k]); float kk = 2 * PI / wl[k]; float ph = dot(d, q) * kk + float(k) * 1.7f; g += d * cos(ph + float(k * k) * 0.37f * sin(dot(q, float2(0.13f, -0.21f)) + float(k))) * kk * WAVE_A; }
    s.n = normalize(float3(-g.x, 1, -g.y)); if (dot(s.n, s.ng) < 0) s.n = s.ng;
  }
  if (m.kind == 17) {   // 연못 바닥 막판석 (11-20, 사진 pano11838 az90: 손바닥 ~ 1 m 크기 모난 판석 + 밝은 회색 줄눈 3~5 cm, 판석마다 밝기 / 누런 기 다름, 물때 얼룩)
    float2 q = s.p.xz / 0.7f, ci = floor(q); float d1 = 9, d2 = 9; uint hb = 0; float2 o1 = 0;
    for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
      float2 c = ci + float2(dx, dy); uint hh = pcg(uint(int(c.x) * 73856093) ^ uint(int(c.y) * 19349663) ^ 0x5bd1e995u);
      float2 o = c + 0.1f + 0.8f * float2(float(hh & 255u), float((hh >> 8) & 255u)) / 255.0f;
      float d = length(q - o); if (d < d1) { d2 = d1; d1 = d; hb = hh; o1 = o; } else if (d < d2) d2 = d;
    }
    float e = (d2 - d1) * 0.7f * 0.5f;   // 경계까지 대략 거리 (m)
    float r1 = float((hb >> 16) & 255u) / 255.0f, r2 = float((hb >> 24) & 255u) / 255.0f;
    float3 stone = s.base * (0.7f + 0.6f * r1) * mix(float3(1), float3(1.1f, 1.02f, 0.82f), r2);
    //  1 차 (짝 w3): 고른 밝은 줄눈 그물이 그림처럼 보임 -> 줄눈은 판석보다 조금 밝은 정도 + 굵기 0.5~2 cm 흔들림, 판석 안 얼룩 (사진: 줄 틈이 곳곳에서 흐려지고 판석마다 무늬)
    float nz = sin(s.p.x * 7.1f + sin(s.p.z * 5.3f) * 2.0f) * sin(s.p.z * 6.7f + s.p.x * 1.9f);
    stone *= 0.85f + 0.3f * (0.5f + 0.5f * nz) * (0.6f + 0.4f * r2);
    float3 mortar = mix(stone, float3(0.26f, 0.25f, 0.21f), 0.55f);
    float wq = 0.005f + 0.015f * (0.5f + 0.5f * sin(s.p.x * 3.3f + s.p.z * 2.1f + float(hb & 63u)));
    float mo = smoothstep(wq + 0.006f, wq, e) * (0.55f + 0.45f * r1);
    float sl = 0.5f + 0.5f * sin(s.p.x * 0.9f + 1.3f * sin(s.p.z * 0.7f)) * sin(s.p.z * 1.1f + 0.8f);   // 물때 (조류 막) 얼룩
    s.base = mix(stone, mortar, mo) * mix(float3(1), float3(0.75f, 0.8f, 0.45f), 0.5f * sl);
  }
  if (m.kind == 18) {   // 마른 막판석 길 (11-21, 사진 pano11838 az270 / az180: 0.4~0.8 m 모난 판석, 판석마다 밝기 / 누런 기 다름, 줄눈 2~6 cm 에 이끼 / 풀, 가장자리 판석 일부는 이끼가 덮음)
    float2 q = s.p.xz / 0.55f, ci = floor(q); float d1 = 9, d2 = 9; uint hb = 0;
    for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
      float2 c = ci + float2(dx, dy); uint hh = pcg(uint(int(c.x) * 73856093) ^ uint(int(c.y) * 19349663) ^ 0x2c1b3c6du);
      float2 o = c + 0.15f + 0.7f * float2(float(hh & 255u), float((hh >> 8) & 255u)) / 255.0f;
      float d = length(q - o); if (d < d1) { d2 = d1; d1 = d; hb = hh; } else if (d < d2) d2 = d;
    }
    float e = (d2 - d1) * 0.55f * 0.5f;   // 경계까지 대략 거리 (m)
    float r1 = float((hb >> 16) & 255u) / 255.0f, r2 = float((hb >> 24) & 255u) / 255.0f;
    float3 stone = s.base * (0.72f + 0.5f * r1) * mix(float3(1), float3(1.06f, 1.0f, 0.86f), r2);
    float nz = sin(s.p.x * 9.1f + sin(s.p.z * 6.3f) * 2.0f) * sin(s.p.z * 8.7f + s.p.x * 2.3f);
    stone *= 0.88f + 0.24f * (0.5f + 0.5f * nz);
    // 줄눈: 폭 2~6 cm 흔들림, 이끼 / 풀 (짙은 올리브) 와 흙
    float wq = 0.02f + 0.04f * (0.5f + 0.5f * sin(s.p.x * 2.7f + s.p.z * 1.9f + float(hb & 63u)));
    float jt = smoothstep(wq + 0.01f, wq, e);
    float mb = 0.5f + 0.5f * sin(s.p.x * 1.7f + 2.1f * sin(s.p.z * 1.3f)) * sin(s.p.z * 2.3f + 0.6f);   // 이끼 많은 곳
    float3 moss = mix(float3(0.035f, 0.045f, 0.018f), float3(0.06f, 0.075f, 0.03f), r2);
    float3 soil = float3(0.06f, 0.052f, 0.04f);
    float3 joint = mix(soil, moss, saturate(0.35f + 0.65f * mb));
    // 판석 위 이끼 얼룩 (줄눈 가까이 번짐)
    float onStone = smoothstep(0.12f, 0.0f, e) * mb * 0.6f;
    s.base = mix(mix(stone, moss, onStone), joint, jt);
    s.rough = mix(0.8f, 0.95f, jt);
    if (jt > 0.5f) { float3 g = float3(sin(s.p.x * 40.0f), 0, cos(s.p.z * 37.0f)) * 0.15f; s.n = normalize(s.n + g); }
  }
  if (m.kind == 2) {   // 청동 비늘: 3D 세포 잡음 (크기 6 cm) 의 가장 가까운 점 쪽 기울기로 법선 요철
    float3 q = s.p / 0.06f, ci = floor(q); float d1 = 9, d2 = 9; float3 best = 0;
    for (int dz = -1; dz <= 1; dz++) for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
      float3 c = ci + float3(dx, dy, dz); uint hh = pcg(uint(int(c.x) * 73856093) ^ uint(int(c.y) * 19349663) ^ uint(int(c.z) * 83492791));
      float3 o = c + float3(float(hh & 255u), float((hh >> 8) & 255u), float((hh >> 16) & 255u)) / 255.0f;
      float d = length(q - o); if (d < d1) { d2 = d1; d1 = d; best = o; } else if (d < d2) d2 = d;
    }
    float3 g = normalize(q - best); float edge = saturate((d2 - d1) * 4.0f);
    s.n = normalize(s.n + (g - s.n * dot(g, s.n)) * 0.28f);
    s.base *= mix(0.55f, 1.15f, edge); s.rough = mix(0.7f, s.rough, edge);   // 비늘 틈은 어둡고 거침
  }
  if ((m.flags & 0x400u) && U_night_on(S)) s.emis = m.emissive.rgb * m.emissive.a;   // 등 머리: 밤에만
  if ((m.flags & F_WINDOW) && U_night_on(S)) { uint hh = pcg(uint(int(floor(s.p.x / 1.3f)) * 7919) ^ uint(int(floor(s.p.y / 2.9f)) * 104729) ^ uint(int(floor(s.p.z / 1.3f)) * 3571));
    if (float(hh & 1023u) / 1023.0f < S.nightWin.x) { float2 f = fract(float2(dot(s.p.xz, float2(0.77f, 0.63f)) / 1.3f, s.p.y / 2.9f)); float inside = 0.55f + 0.45f * f.y * (1 - abs(f.x - 0.5f));   // 칸 안 밝기 흔들림 (천장 쪽 밝음)
      s.emis = float3(1.0f, 0.78f, 0.55f) * S.nightWin.y * inside * (0.4f + 0.8f * float((hh >> 10) & 255u) / 255.0f); } }
  if (m.kind == 3 && abs(s.ng.y) < 0.3) {   // 캠퍼스 밖 건물 절차 창 격자 (규칙 값, 가정): 칸 3 m, 층고 m.ior, 창 폭 60 %, 높이 1.5 m
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = dot(s.p.xz, t2);
    float y0 = float(m.texRM) / 100.0f - 100.0f, fl = max(m.ior, 2.5f), y = s.p.y - y0;
    float fu = fract(u / 3.0f), fv = fract(y / fl);
    bool shop = (m.flags & 0x100u) && y > 0.15f && y < 3.4f;
    // 11-18 밤: 창 폭 60 % -> 75 % (사진 pano11764 az54 의 203: 칸 폭 2/3 넘는 2 짝 창), 높이 층의 0.30~0.80, 짙은 알루미늄 틀 6 cm + 가운데 세로살 (어림)
    bool win = shop ? (fract(u / 6.0f) > 0.04f) : (y > 0.6f && fu > 0.125f && fu < 0.875f && fv > 0.30f && fv < 0.80f);
    float fw = 0.06f / 3.0f, fh = 0.06f / fl;
    bool frame = !shop && win && (fu < 0.125f + fw || fu > 0.875f - fw || fv < 0.30f + fh || fv > 0.80f - fh || abs(fu - 0.5f) < fw * 0.6f);
    if (frame) { s.base = float3(0.09f, 0.095f, 0.10f); s.rough = 0.35f; s.metal = 0.6f; m.texBase = 0; }
    else if (win) {
      uint hh = pcg(uint(int(floor(u / 3.0f)) * 7919) ^ uint(int(floor(y / fl)) * 104729) ^ uint(m.texRM));
      float v = 0.5f + float(hh & 255u) / 255.0f;
      s.base = float3(0.035f, 0.04f, 0.045f) * v; s.rough = 0.03f; s.metal = 0; m.texBase = 0;
      if (U_night_on(S) && float((hh >> 8) & 1023u) / 1023.0f < S.nightWin.x) s.emis = float3(1.0f, 0.78f, 0.55f) * S.nightWin.y * v;
    } else if (fv > 0.8f && fv < 0.84f && !shop && y > 0.6f) { s.base *= 0.75f; }   // 창턱 그늘 띠
  }
  if (m.kind == 4) {   // 먼 땅 (맵 밖, 건물 없음): OSM 숲 폴리곤 (꼭짓점 색) 또는 경사 > 약 11° 면 숲 수관, 아니면 시가지 / 맨땅 (규칙 값, 가정)
    float mask = s.base.g;   // 1 = OSM 숲
    float n1 = vnoise(s.p.xz / 400.0f), n2 = vnoise(s.p.xz / 60.0f + 7.0f), n3 = vnoise(s.p.xz / 6.0f + 3.0f), n4 = vnoise(s.p.xz / 6.0f + 11.0f);
    float forest = saturate(max(mask, (0.98f - s.ng.y) * 40.0f) + (n1 - 0.5f) * 0.15f);   // OSM 숲 또는 경사 11° 넘음 (11-19: 해발 / 6° 규칙은 서울 비탈 아파트 단지까지 숲으로 덮어 되돌림, 드론 B16)
    float3 urban = mix(float3(0.13f, 0.125f, 0.12f), float3(0.2f, 0.18f, 0.16f), n2) * (0.8f + 0.4f * n1);
    float3 wood = mix(float3(0.016f, 0.034f, 0.010f), float3(0.024f, 0.046f, 0.014f), n2) * (0.8f + 0.4f * n3);   // 11-19: 드론 B12 언덕 / 해 받는 옥상 사진 0.18 vs 렌더 0.24, 색 R/G 0.54 B/G 0.85 (렌더 0.78 / 1.08) -> 어둡고 더 초록 (어림)
    s.base = mix(urban, wood, forest); s.rough = 0.95f;
    if (forest > 0.5f) {   // 수관: 6 m 덩이 요철 + 덩이 사이 그늘 (어두운 틈)
      float cr = vnoise(s.p.xz / 5.0f + 5.0f); s.base *= mix(0.6f, 1.05f, smoothstep(0.25f, 0.7f, cr));
      s.ftint = float3(0.2f);   // 수관 덩이 속 그늘이 비스듬한 하늘 반사를 가림: 매끈한 면 F0 0.04 그대로면 먼 비탈이 하늘빛으로 밝고 파랬음 (알베도 1.5 배 낮춰도 0.228 그대로, 11-19)
      s.n = normalize(s.n + float3(n3 - 0.5f, 0, n4 - 0.5f) * 1.2f);
    }
  }
  if (m.kind == 5) {   // 축구장 (FIELD 잰 값): 인조 잔디 + 깎은 띠 8 m + 흰 선 0.11 m
    float2 q = s.p.xz; const float W = 0.055f;
    float d = 1e9f;
    auto seg = [&](float2 a, float2 b) { float2 e = b - a; float t = saturate(dot(q - a, e) / dot(e, e)); return length(q - (a + e * t)); };
    float X0 = -187.55f, X1 = -148.65f, Z0 = 315.6f, Z1 = 380.65f;
    d = min(d, seg(float2(X0, Z0), float2(X1, Z0))); d = min(d, seg(float2(X0, Z1), float2(X1, Z1)));
    d = min(d, seg(float2(X0, Z0), float2(X0, Z1))); d = min(d, seg(float2(X1, Z0), float2(X1, Z1)));
    d = min(d, seg(float2(X0, 348.2f), float2(X1, 348.2f)));
    d = min(d, abs(length(q - float2(-168.2f, 348.14f)) - 5.71f));
    for (int k = 0; k < 2; k++) {
      float zg = k == 0 ? Z0 : Z1, zp = k == 0 ? 325.9f : 370.5f, zb = k == 0 ? 318.86f : 377.45f;
      d = min(d, seg(float2(-180.72f, zg), float2(-180.72f, zp))); d = min(d, seg(float2(-155.43f, zg), float2(-155.43f, zp))); d = min(d, seg(float2(-180.72f, zp), float2(-155.43f, zp)));
      d = min(d, seg(float2(-173.8f, zg), float2(-173.8f, zb))); d = min(d, seg(float2(-162.35f, zg), float2(-162.35f, zb))); d = min(d, seg(float2(-173.8f, zb), float2(-162.35f, zb)));
      float zs = k == 0 ? 324.4f : 371.7f; d = min(d, max(0.0f, length(q - float2(-168.07f, zs)) - 0.11f + W));
      d = min(d, abs(length(q - float2(X0, zg)) - 1.0f) + (k == 0 ? 0.0f : 0.0f)); d = min(d, abs(length(q - float2(X1, zg)) - 1.0f));
    }
    float band = 1.0f + 0.06f * cos(2 * PI * (q.y - 351.5f) / 8.0f);
    float n = vnoise(q * 40.0f);
    s.base = float3(0.02f, 0.075f, 0.026f) * band * (0.85f + 0.3f * n);
    if (d < W && q.x > X0 - 0.2f && q.x < X1 + 0.2f && q.y > Z0 - 1.2f && q.y < Z1 + 1.2f) { s.base = float3(0.72f, 0.72f, 0.7f) * (0.9f + 0.2f * n); }
    s.n = normalize(s.n + float3(vnoise(q * 90.0f) - 0.5f, 0, vnoise(q * 90.0f + 5.0f) - 0.5f) * 0.25f);   // 잔디 올 결
  }
  if (m.kind == 1) {   // 보도블록 200 x 100 mm 엇갈림 쌓기, 줄눈 4 mm, 모서리 경사 5 mm (규칙 값, 어림)
    float2 q = s.p.xz / float2(0.2f, 0.1f); float row = floor(q.y); q.x += fmod(abs(row), 2.0f) * 0.5f;
    float2 cell = floor(q), f = fract(q);
    float2 dm = min(f, 1 - f) * float2(0.2f, 0.1f);
    uint hsh = pcg(uint(int(cell.x) * 73856093) ^ uint(int(cell.y) * 19349663));
    float r1 = float(hsh & 1023u) / 1023.0f, r2 = float((hsh >> 10) & 1023u) / 1023.0f;
    s.base *= 0.82f + 0.36f * r1; s.base *= float3(1.0f + (r2 - 0.5f) * 0.12f, 1.0f, 1.0f - (r2 - 0.5f) * 0.12f);
    float e = min(dm.x, dm.y);
    if (e < 0.002f) { s.base *= 0.45f; s.rough = 0.95f; }
    else if (e < 0.007f) { float2 g = dm.x < dm.y ? float2((f.x < 0.5f ? -1.0f : 1.0f), 0) : float2(0, (f.y < 0.5f ? -1.0f : 1.0f)); s.n = normalize(s.n + float3(g.x, 0, g.y) * 0.35f * (1 - (e - 0.002f) / 0.005f)); }
  }
  if (m.kind == 6 || m.kind == 7) {   // 캠퍼스 줄무늬 포장 (땅 세션 GROUND.stripe_z*): 띠 방향 각 th, 주기 P, 밝은 띠 폭 LW. 6 = 블록 띠, 7 = z08 벽돌 바둑판 (GROUND.brick_mosaic)
    float th = m.emissive.z, P = m.ior, LW = m.transmission;
    float2 d = s.p.xz - m.emissive.xy;
    float v = -d.x * sin(th) + d.y * cos(th), al = d.x * cos(th) + d.y * sin(th);
    float3 Lc = m.baseColor.rgb, Dc = Lc * m.metal;
    s.metal = 0; s.transmission = 0; s.ior = 1.5;
    float jd = 1e9; uint hsh;
    if (m.kind == 6) {   // 블록: 정문형 (P > 4) 0.6 x 0.3 판석, 그 밖 0.208 블록 (SCAN.units.paver), 줄마다 반 칸 어긋남, 색은 블록 가운데 줄로
      // 11-25 (땅 세션 지적, 사진 pano11742 p165 가까이 2~6 m): 블록은 정사각이 아니라 약 0.1 x 0.2 직사각, 긴 변이 띠 방향, 줄마다 반 칸 엇갈림 (잼, 사진 확대). 0.208 = 긴 변
      float RH = P > 4 ? LW / max(1.0f, round(LW / 0.3f)) : 0.104f, RW = P > 4 ? 2 * RH : 0.208f;
      float row = floor(v / RH), u = al / RW + fmod(abs(row), 2.0f) * 0.5f, cl = floor(u);
      float tq = (row + 0.5f) * RH, ph = tq - P * floor(tq / P);
      float fu = fract(u), fv = fract(v / RH); jd = min(min(fu, 1 - fu) * RW, min(fv, 1 - fv) * RH);
      hsh = pcg(uint(int(cl) * 73856093) ^ uint(int(row) * 19349663));
      s.base = ph < LW ? Lc : Dc;
      if (P <= 4) {
        // 짙은 띠 안 더 짙은 블록 덩이 (사진: 3~4 블록 x 2~3 줄 덩이가 띠 안에 섞임, 어림 1/6, 밝기 0.8)
        uint hc6 = pcg(uint(int(floor(cl / 3.0f)) * 2654435761u) ^ uint(int(floor(row / 2.0f)) * 40503u));
        if (ph >= LW && (hc6 % 6u) == 0u) s.base *= 0.8f;
        // 줄눈 모서리 둥글림: 블록 가장자리 5 mm 가 줄눈 쪽으로 기움 (가까이서 결이 그늘로 읽힘)
        float eu = min(fu, 1 - fu) * RW, ev = min(fv, 1 - fv) * RH;
        if (jd > 0.002f && jd < 0.007f) {
          float2 aD = float2(cos(th), sin(th)), vD = float2(-sin(th), cos(th));
          float2 g = eu < ev ? aD * (fu < 0.5f ? -1.0f : 1.0f) : vD * (fv < 0.5f ? -1.0f : 1.0f);
          s.n = normalize(s.n + float3(g.x, 0, g.y) * 0.35f * (1 - (jd - 0.002f) / 0.005f));
        }
      }
    } else {             // 바둑판 칸 0.78 m (칸 가장자리가 띠와 나란함: 11-18 밤 사진 정사 o11739 에서 칸 가장자리 ∥ 점자 블록 줄 / 회색 띠, GROUND.brick_mosaic 줄눈 축 29.7° ≈ 띠 27.9°. 전에는 띠에 45° 로 돌려 띠 가장자리가 톱니였음), 칸 가운데가 밝은 띠 (폭 2.2) 면 흰 / 분홍 엇갈림, 아니면 회색 벽돌. 칸마다 벽돌 0.26 x 0.13 방향이 엇갈림
      const float Sq = 0.78f;
      float ca = al, cb = v, ia = floor(ca / Sq), ib = floor(cb / Sq);
      float odd = fract((ia + ib) * 0.5f) * 2.0f, cv = (ib + 0.5f) * Sq;
      // 길 방향 회색 띠: 사진 (pano11739 땅에 편 그림, 땅 세션 + 하늘 세션 11-18 밤) 의 회색 띠 가운데 v -4.9 / 2.9 / 10.8 (boul 틀) = 칸 줄 -7 / 3 / 13 -> 10 칸 (7.8 m) 마다 1 칸.
      // 자료 주기 3.2 (S-Map 25 cm) 는 사진에서 안 보여 kind 7 은 칸 줄 자리로 둠 (어림: 띠 셋, fc302 틀 자리는 못 잼). 자료 P / light_w 는 kind 7 에서 안 씀
      float ibm = ib - 10.0f * floor(ib / 10.0f); bool inL = fabs(ibm - 3.0f) > 0.5f; (void)cv;
      // 가로 방향 회색 띠: 사진 정사 (pano11739, 0.78 격자) 에서 길을 가로지르는 회색 줄이 1 칸 폭, 6 칸 (4.68 m) 마다 (boul 틀 칸 번호 35 / 41 / 47 = 6k + 5, 잼)
      float iam = ia - 6.0f * floor(ia / 6.0f); bool crossG = iam > 4.5f;
      uint hc = pcg(uint(int(ia) * 2654435761u) ^ uint(int(ib) * 40503u)); float hr = float(hc & 1023u) / 1023.0f;
      // 칸 색: 크림 / 분홍 바둑판에 연회색 12 %, 짙은 회색 6 % 섞임 (사진 정사 눈대중, 어림)
      // 칸 색 (11-18 밤, 사진 정사 pano11739 칸 264 개를 색도 + 밝기로 k-평균 4 무리, 그늘 칸 무리 뺌, 잼): 크림 밝기 0.71 R/G 1.17 B/G 0.78, 분홍 0.62 (크림의 0.87) 1.31 / 0.74,
      // 회색 0.48 (띠 자리 칸이 반, 크림의 0.6~0.67; 땅 세션 회색 / 밝은 0.51~0.64) 1.18 / 0.78. 밝기는 자료 흰 0.45 에 맞추고 색도 / 비는 사진 값. 회색 띠 = 크림의 0.6
      // 2 차: 같은 시점 짝 포장 R/G p10 / p90 이 사진 1.09 / 1.41, 렌더 1.10 / 1.24 (분홍 / 크림 구분 약함) -> 크림 R/G 1.12 B/G 0.82, 분홍 1.42 / 0.68 로 벌림 (표시값 분포 맞춤, 어림)
      const float3 CREAM = float3(0.498f, 0.444f, 0.364f), PINK = float3(0.519f, 0.366f, 0.249f), GBAND = float3(0.311f, 0.264f, 0.206f), LGREY = float3(0.40f, 0.345f, 0.27f);
      float3 chk = hr > 0.96f ? GBAND : (hr > 0.88f ? LGREY : (odd > 0.5f ? PINK : CREAM));   // 칸 안 회색 섞임 4 % / 8 % (어림)
      s.base = (inL && !crossG) ? chk : GBAND;
      float bu = (odd > 0.5f ? cb : ca) / 0.26f, bv = (odd > 0.5f ? ca : cb) / 0.13f; float br = floor(bv); bu += fmod(abs(br), 2.0f) * 0.5f;
      float fu = fract(bu), fv = fract(bv); jd = min(min(fu, 1 - fu) * 0.26f, min(fv, 1 - fv) * 0.13f);
      hsh = pcg(uint(int(floor(bu)) * 73856093) ^ uint(int(br) * 19349663) ^ hc);
    }
    float r1 = float(hsh & 1023u) / 1023.0f;
    if (m.kind == 7) { float r2 = float((hsh >> 10) & 1023u) / 1023.0f; s.base *= (0.86f + 0.28f * r1) * (1.0f + 0.08f * (r2 - 0.5f) * float3(1, 0, -1)); }   // 벽돌 낱장 차: 사진 정사 칸 안 5 cm 밝기 std/mean 0.22 (줄눈 / 때 / 칸 경계 포함, 잼). 낱장 0.15 로 두니 칸 (분홍 / 크림) 차를 덮어 0.08 로 (어림)
    else if (P <= 4) { float r2 = float((hsh >> 10) & 1023u) / 1023.0f; (void)r2; s.base *= 0.877f + 0.246f * r1; }   // 블록 낱장 ±12 % = std/mean 0.071, 색조 섞음 없음 (11-25 땅 세션: pano11764 땅 정사 밝은 블록 std/mean 0.071, 한 가지 따뜻한 회베이지, 잼)
    else s.base *= 0.94f + 0.12f * r1;
    if (m.kind == 6 && P <= 4 && jd < 0.002f) { s.base *= 0.5f; s.rough = 0.95f; }   // 짙은 줄눈 4 mm (사진 가까이: 줄눈이 또렷이 검음)
    else if (jd < 0.0015f) { s.base *= 0.75f; s.rough = 0.95f; }   // 줄눈 3 mm (SCAN.units.joint_w, joint_dark)
  }
  if (m.kind == 10 && s.ng.y < -0.8f) {   // 310 처마 밑 천장 ('stone' 아래 보는 면): 사진 pano11765 확대 = 밝은 베이지 판 약 1 m 격자 (어림)
    float2 q = fract(s.p.xz / 1.0f); uint hh = pcg(uint(int(floor(s.p.x)) * 73856093) ^ uint(int(floor(s.p.z)) * 19349663));
    s.base = float3(0.27f, 0.27f, 0.26f) * (0.94f + 0.12f * float(hh & 255u) / 255.0f);   // 2 차: 같은 시점 천장 / 아래 그늘 돌벽 사진 1.05, 0.52 베이지로 렌더 2.09 (아래 붉은 바닥 되비침으로 붉게) -> 0.27 회색 (잼)
    if (min(min(q.x, 1 - q.x), min(q.y, 1 - q.y)) < 0.006f) s.base *= 0.6f;
    m.texBase = 0; s.rough = 0.8f;
  }
  if (m.kind == 13 && abs(s.ng.y) < 0.3f && abs(s.ng.z) > 0.7f && s.p.z > 443.5f && s.p.y > 54.53f && s.p.y < 57.2f) {   // 12-02: 돌 띠 위 = 열린 발코니 / 필로티 그늘 (사진 pano11757 az175: 난간 뒤 어두운 빈 곳), 짙은 무광
    s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.035f, 0.035f, 0.034f); s.rough = 0.9f; s.metal = 0; m.texBase = 0;
  } else
  if (m.kind == 13 && abs(s.ng.y) < 0.3f && abs(s.ng.z) > 0.7f && s.p.z > 443.5f && s.p.y > 52.35f && s.p.y <= 54.53f) {   // 12-02: 높이 = 사진 az175 화소를 면 (z 444.1) 에 교차 (52.35 / 54.53 잼), 법선 조건 abs (전엔 ng.z < -0.7 이라 안 걸려 띠가 유리로 보였음)   // 기숙사 입구 (경사로 끝, 북쪽 면): 사진 pano11757 az166 = 유리문 (경사로 위 49.9 에서 약 2.8 m) 위 밝은 돌 띠 약 2.2 m (308 표지), 어림
    s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.55f, 0.53f, 0.49f); s.rough = 0.7f; s.metal = 0; m.texBase = 0;
    if (fract((s.p.y - 52.7f) / 0.55f) < 0.02f) s.base *= 0.7f;   // 판 줄눈
  } else if (m.kind == 13 && abs(s.ng.y) < 0.3f && abs(s.ng.z) > 0.7f && s.p.z > 443.5f && s.p.y > 49.5f && s.p.y <= 52.35f) {   // 12-02: 308 유리문 줄 (사진 az175: 밝은 은회색 문틀, 문 폭 약 1.25 m, 위 가로대 51.65, 어림)
    float u = (s.p.x + 187.0f) / 1.25f, du = min(fract(u), 1 - fract(u)) * 1.25f;
    if (du < 0.05f || abs(s.p.y - 51.65f) < 0.04f || s.p.y > 52.27f) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.40f, 0.41f, 0.42f); s.metal = 0.6f; s.rough = 0.35f; m.texBase = 0; }
  } else if (m.kind == 13) m.kind = 12;
  if ((m.kind == 14 && abs(s.ng.y) < 0.3f && s.p.y > 74.5f) || (m.kind == 15 && abs(s.ng.y) < 0.3f)) {   // 310 위 둥근 유리 띠 (findings b310 11-12: 띠 75.18~82.82, 셰이더 살 L2.glass_band.mullion 0.8475 m, 층 슬래브 78.78~79.54; 드론 B10_000548 = 촘촘한 세로살 + 가운데 어두운 띠)
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = fract(dot(s.p.xz, t2) / 0.8475f);
    bool slab = m.kind == 14 && s.p.y > 78.78f && s.p.y < 79.54f, mull = min(u, 1 - u) * 0.8475f < 0.035f, tr = abs(s.p.y - 77.0f) < 0.03f || abs(s.p.y - 81.2f) < 0.03f; if (m.kind == 15) tr = false;
    float uf = fract(dot(s.p.xz, t2) / 2.84f); bool fin = (m.kind == 15) && min(uf, 1 - uf) * 2.84f < 0.17f;   // 위 띠 (kind 14) 지느러미는 형상 (Precise band fins)   // 굵은 세로 지느러미 2.84 m 마다 (형상 frame 28 개 간격, 드론에서 짙은 굵은 살)
    s.ftint = float3(1.0f); s.base = float3(0.09f, 0.10f, 0.11f);   // 띠 유리는 맑은 유리 (반사 F0 0.04, 코팅 아님): 드론 사진에서 비친 건물보다 실내 (밝은 천장) 가 보임
    if (slab) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.20f, 0.21f, 0.22f); s.rough = 0.5f; s.metal = 0.3f; }
    else if (fin) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.42f, 0.42f, 0.40f); s.rough = 0.6f; s.metal = 0; float e = min(uf, 1 - uf) * 2.84f / 0.16f; s.n = normalize(s.n + float3(t2.x, 0, t2.y) * (uf < 0.5f ? 0.6f : -0.6f) * (1 - e)); }   // 2 차: 드론 B16_000814 확대 = 밝은 회색 돌 지느러미 (튀어나옴), 옆면 법선 기울임
    else if (mull || tr) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.30f, 0.31f, 0.32f); s.rough = 0.35f; s.metal = 0.7f; }
  }
  if (m.kind == 16 && abs(s.ng.y) < 0.3f) {   // 204 유리탑: 층 3.9 m 마다 흰 가로 띠 0.25 m, 세로살 1.5 m (밝은 회색 6 cm), 유리 반사 청록 (드론 사진 눈대중, 어림)
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = fract(dot(s.p.xz, t2) / 1.5f), v = fract((s.p.y - 39.4f) / 3.9f);
    s.ftint = float3(0.85f, 1.0f, 0.95f) * 1.6f;
    if (v < 0.065f) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.62f, 0.64f, 0.63f); s.rough = 0.5f; s.metal = 0; }
    else if (min(u, 1 - u) * 1.5f < 0.03f) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.45f, 0.47f, 0.47f); s.rough = 0.4f; s.metal = 0.5f; }
  }
  if (m.kind == 12 && abs(s.ng.y) < 0.3f) {   // 정밀 모형 유리벽 창틀 격자 (cglass / lowglass / greenglass / wglass: 모형에 틀이 없음). 세로 1.25 m, 가로 2.95 m, 틀 6 cm 짙은 금속 (사진 pano11765 굽은 유리 눈대중, 어림)
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = dot(s.p.xz, t2) / 1.25f, v = (s.p.y - 48.0f) / 2.95f;
    float du = min(fract(u), 1 - fract(u)) * 1.25f, dv = min(fract(v), 1 - fract(v)) * 2.95f;
    if (min(du, dv) < 0.03f) { s.flags &= ~F_WINDOW; s.ftint = float3(1); s.base = float3(0.11f, 0.115f, 0.12f); s.metal = 0.5f; s.rough = 0.4f; }
  }
  if (m.kind == 10 && s.p.y < 55.2f && abs(s.ng.y) < 0.3f) {   // 2 차: 310 아래층 전체 (세 파노 겉보기 알베도 11757 0.15 / 11765 0.145 / 11764 0.12, 잼)   // 310 북쪽 낮은 덩어리 아래 짙은 돌판 (사진 정사: 위 화강의 0.31 배 -> 알베도 약 0.15, R/G 1.05 B/G 0.85, 판 약 1.2 x 0.52 m, 줄마다 반 칸, 줄눈 8 mm, 어림)
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = dot(s.p.xz, t2), v = s.p.y - 47.9f;
    float row = floor(v / 0.52f), uu = u / 1.2f + 0.5f * fmod(abs(row), 2.0f), col = floor(uu);
    uint hh = pcg(uint(int(col) * 73856093) ^ uint(int(row) * 19349663)); float r1 = float(hh & 1023u) / 1023.0f;
    s.base = float3(0.155f, 0.148f, 0.126f) * (0.9f + 0.2f * r1);
    float ju = min(fract(uu), 1 - fract(uu)) * 1.2f, jv = min(fract(v / 0.52f), 1 - fract(v / 0.52f)) * 0.52f;
    if (min(ju, jv) < 0.004f) s.base *= 0.55f;
    m.texBase = 0; s.rough = 0.7f;
  }
  if (m.kind == 9) {   // 잔디블록 (어림): 0.25 m 칸 콘크리트 격자 + 풀 구멍. 2 차 (사진 pano11757: 풀이 격자를 덮은 곳 / 마른 갈색 자리가 3~6 m 얼룩으로 섞이고 멀리선 격자가 거의 안 보임)
    auto vn = [](float2 p) { float2 i0 = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
      auto hv = [](float2 q) { return float(pcg(uint(int(q.x) * 73856093) ^ uint(int(q.y) * 19349663)) & 65535u) / 65535.0f; };
      return mix(mix(hv(i0), hv(i0 + float2(1, 0)), f.x), mix(hv(i0 + float2(0, 1)), hv(i0 + float2(1, 1)), f.x), f.y); };
    float big = vn(s.p.xz / 4.0f) * 0.65f + vn(s.p.xz / 1.3f) * 0.35f;   // 0..1
    float grassCover = smoothstep(0.35f, 0.75f, big);                    // 풀이 격자 위까지 덮은 정도
    float dry = smoothstep(0.55f, 0.2f, vn(s.p.xz / 5.5f + 17.0f));     // 마른 갈색 자리
    float2 q = fract(s.p.xz / 0.25f); bool hole = q.x > 0.18f && q.x < 0.82f && q.y > 0.18f && q.y < 0.82f;
    uint hh = pcg(uint(int(floor(s.p.x / 0.25f)) * 73856093) ^ uint(int(floor(s.p.z / 0.25f)) * 19349663)); float r1 = float(hh & 1023u) / 1023.0f;
    float3 grass = mix(float3(0.05f, 0.085f, 0.03f), float3(0.10f, 0.085f, 0.05f), dry) * (0.7f + 0.6f * r1);
    float3 conc = float3(0.15f, 0.148f, 0.138f) * (0.9f + 0.2f * r1);
    s.base = hole ? grass : mix(conc, grass, grassCover * 0.85f);
    s.rough = 0.9f;
  }
  if (m.kind == 8 && abs(s.ng.y) < 0.3f) {   // 204 도서관 세로 핀 막 (11-18 밤 2 차, 사진 B22_001184 확대: 흰 판 2.62 m = 90 px 축척으로 핀 간격 약 0.15 m, 핀은 위아래로 끊기지 않음, 약 1.7 m 마다 가는 가로줄 — 어림)
    // 12-04 얼레이싱 (사용자 "도서관 좀 얼레이싱도"): 핀 0.14 m 가 화소 (80 m 에서 약 0.1 m) 와 비슷해 움직이면 물결 / 깜빡임 -> 화소 발자국 (광선 원뿔 폭 / 비스듬함) 으로 상자 거르기:
    //  핀 덮임 = 주기 사각파의 적분 차 / 발자국 (해석적), 핀색 / 가로 띠도 발자국이 크면 평균으로. 가까이 (발자국 << 핀) 는 옛 그림 그대로
    float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = dot(s.p.xz, t2) / 0.14f; float cell = floor(u);   // 핀 간격 0.14 m: 같은 화면 띠 FFT 주된 주기 사진 4.1 px, 0.2 m 렌더 6.1 px (잼) -> 0.2 x 4.1 / 6.1
    float fp = cone > 0 && !(S.perf & 1024u) ? cone : 0.0f;   // 화소 발자국 (m). cone < 0 (질감 생략 길) = 거르기 없음, 시험 1024 = 옛 (안 거름)
    float2 rh = rd.xz / max(length(rd.xz), 1e-4f); float cosH = max(abs(dot(rh, normalize(s.ng.xz))), 0.15f);   // 면을 비스듬히 볼수록 면 위 가로 발자국이 길어짐
    float fu = fp / cosH / 0.14f, fv = fp / max(sqrt(1 - rd.y * rd.y), 0.15f);   // 발자국: 핀 주기 단위 (가로), m (세로)
    uint hf = pcg(uint(int(cell)) * 2246822519u);   // 핀마다 하나 (높이로 안 바뀜)
    float wfin = 0.45f + 0.15f * float(hf & 255u) / 255.0f;   // 3 차: 사진 띠 대비 (열 평균 std/mean 0.81, 틈 p10 0.013 / 핀 p90 0.58) 에 맞춰 덮임 45~60 %, 핀 밝게, 틈 어둡게
    // 가로 띠 (3 cm): 흰 판 (b204panel) 줄의 위 / 아래 높이마다 (사용자 11-18 밤 "가로선은 흰색 판의 위아래마다"). 판 줄 = 모형 꼭짓점 높이 27.98-30.60 / 31.73-34.35 / 35.48-38.10 (잼, render.json)
    const float TY[6] = { 27.98f, 30.60f, 31.73f, 34.35f, 35.48f, 38.10f };
    float tcov = 0; for (int k = 0; k < 6; k++) { float d = s.p.y - TY[k], hw = max(fv, 1e-4f) * 0.5f; tcov = max(tcov, saturate((min(d + 0.03f, hw) - max(d - 0.03f, -hw)) / (2 * hw))); }   // 띠 (반폭 3 cm) 와 발자국 상자가 겹친 몫
    float sh = 0.35f * (float((hf >> 24) & 255u) / 255.0f - 0.5f);   // 핀 자리 흔들기 (사진 간격 불규칙)
    float x = u - sh; float fcov;
    if (fu < 0.02f) fcov = fract(x) < wfin ? 1.0f : 0.0f;   // 가까이: 옛 그대로
    else { float h = min(fu, 4.0f) * 0.5f; auto I = [&](float y) { return floor(y) * wfin + min(fract(y), wfin); }; fcov = saturate((I(x + h) - I(x - h)) / (2 * h)); }   // 주기 사각파 상자 거르기 (이 핀의 덮임 / 흔들기로 어림)
    float far = smoothstep(0.5f, 1.5f, fu);   // 발자국이 핀 주기 넘으면 핀마다 색 차 / 모서리 기울기도 평균으로
    float r2 = float((hf >> 8) & 255u) / 255.0f, r3 = float((hf >> 16) & 255u) / 255.0f;
    float3 finC = mix((r2 < 0.6f ? float3(0.74f, 0.85f, 0.79f) : float3(0.58f, 0.67f, 0.62f)) * (0.92f + 0.16f * r3), float3(0.676f, 0.778f, 0.722f), far);   // B/G 0.93: 드론 (흐림) 1.0~1.07, 눈높이 해 받는 pano11764 az70 0.83 의 가운데   // 핀 색: 사진 면 색도 R/G 0.86 B/G 1.0, 밝기 흔들림 작게. 먼 평균 = 0.6 / 0.4 섞음
    if (fcov > 0 || tcov > 0) {   // 층: 틈 유리 -> 핀 (fcov) -> 가로 띠 (tcov)
      s.base = mix(mix(s.base, finC, fcov), float3(0.45f, 0.50f, 0.52f), tcov); s.rough = mix(s.rough, 0.4f, max(fcov, tcov)); s.metal = 0;
      if (tcov < 0.5f && fcov > 0.99f && fu < 0.3f) { float fo = fract(x); float e = min(fo, wfin - fo) / wfin; s.n = normalize(s.n + float3(t2.x, 0, t2.y) * (fo < wfin * 0.5f ? -0.25f : 0.25f) * (1 - saturate(e * 6)) * (1 - saturate(fu / 0.3f))); }   // 핀 모서리 둥긂 (가까이만)
    }
  }
  if (m.texBase > 0 && cone >= 0 && m.kind != 7) applyTex(S.texsets[m.texBase - 1], s, cone);   // kind 7 (벽돌 바둑판) 은 절차 벽돌이 결을 맡음: 판 질감 (concrete_slab) 의 판 이음매가 벽돌 위에 가로줄로 덧그려졌음   // cone < 0 = 질감 생략 (잰 평균색 그대로)
  return s;
}

// --- GGX ---
inline float D_GGX(float NoH, float a) { float a2 = a * a; float d = NoH * NoH * (a2 - 1) + 1; return a2 / (PI * d * d); }
inline float L_GGX(float NoX, float a) { float a2 = a * a; return 0.5f * (sqrt(a2 + (1 - a2) * NoX * NoX) / max(NoX, 1e-5f) - 1); }  // Smith Lambda
inline float G1(float NoX, float a) { return 1 / (1 + L_GGX(NoX, a)); }
inline float G2(float NoL, float NoV, float a) { return 1 / (1 + L_GGX(NoL, a) + L_GGX(NoV, a)); }
inline float3 F_Schlick(float3 f0, float c) { float t = pow(1 - saturate(c), 5.0f); return f0 + (1 - f0) * t; }
// 연못 물 (11-20 맑은 연못, 짝 r49 pano11838): 1/m. 흡수 = 녹조 / 황색 물질 낀 얕은 연못 (파랑 > 빨강 > 초록, 문헌 범위 안 어림), 산란 = 떠다니는 알갱이 (녹황 알베도)
//  사진: 0.3~0.5 m 밑 막판석이 또렷 + 물 전체가 녹황 -> 흡수 위주, 산란 작게. 값은 같은 시점 물 화소 색 / 밝기로 맞춤 (README 11-20)
constant float3 WSIG_A = float3(1.1f, 1.0f, 2.0f);
constant float3 WSIG_S = float3(0.06f, 0.08f, 0.04f);
inline float F_Dielectric(float cosi, float eta) {  // eta = n1/n2
  float s2 = eta * eta * (1 - cosi * cosi); if (s2 >= 1) return 1;
  float ct = sqrt(1 - s2), rs = (eta * cosi - ct) / (eta * cosi + ct), rp = (cosi - eta * ct) / (cosi + eta * ct); return 0.5f * (rs * rs + rp * rp);
}
// Dupuy & Benyoub 2023 구면 모자 VNDF 표본 (국소 좌표, z = 법선)
inline float3 sampleVNDF(float3 wi, float a, float2 u) {
  float3 ws = normalize(float3(wi.xy * a, wi.z));
  float phi = 2 * PI * u.x, z = (1 - u.y) * (1 + ws.z) - ws.z, st = sqrt(saturate(1 - z * z));
  float3 h = float3(st * cos(phi), st * sin(phi), z) + ws;
  return normalize(float3(h.xy * a, max(h.z, 1e-6f)));
}
// 정반사 알베도 근사 (Karis 2014, 모바일 근사) — 안내 버퍼용
inline float3 envBRDF(float3 f0, float r, float NoV) {
  const float4 c0 = float4(-1, -0.0275f, -0.572f, 0.022f), c1 = float4(1, 0.0425f, 1.04f, -0.04f);
  float4 rr = r * c0 + c1; float a004 = min(rr.x * rr.x, exp2(-9.28f * NoV)) * rr.x + rr.y; float2 AB = float2(-1.04f, 1.04f) * a004 + rr.zw;
  return f0 * AB.x + AB.y;
}

struct Lobe { float3 f0, diff, trans; float a, pSpec, pT, aC, pC; };
inline Lobe lobe(const thread Surf &s, float NoV) {
  Lobe l; l.f0 = mix(float3(0.04f) * s.ftint, s.base, s.metal); l.diff = s.base * (1 - s.metal); l.a = s.rough * s.rough;
  float ls = luminance(envBRDF(l.f0, s.rough, NoV)), ld = luminance(l.diff);
  l.pSpec = clamp(ls / max(ls + ld, 1e-4f), 0.08f, 0.95f);
  l.trans = 0; l.pT = 0; l.aC = 0; l.pC = 0;
  if (s.flags & F_COAT) {   // 투명 코팅: 표본 확률 = 코팅 프레넬 몫
    float fc = F_Schlick(float3(0.04f), NoV).x; l.aC = s.coatR * s.coatR;
    l.pC = clamp(fc / max(fc + (ls + ld) * (1 - fc), 1e-4f), 0.1f, 0.9f); l.pSpec *= (1 - l.pC);
  }
  if (s.flags & F_LEAF) {   // 잎: 뒷면 확산 투과 (투과색은 반사보다 노랗고 밝음, 어림)
    l.trans = s.base * float3(1.1f, 1.15f, 0.6f);
    float lt = luminance(l.trans); l.pT = clamp(lt / max(lt + ld + ls, 1e-4f), 0.1f, 0.6f); l.pSpec *= (1 - l.pT);
  }
  return l;
}
// BRDF x cos (월드 방향)
inline float3 evalBRDF(const thread Surf &s, const thread Lobe &l, float3 v, float3 L) {
  float NoL = dot(s.n, L), NoV = max(dot(s.n, v), 1e-4f);
  if (NoL <= 0 || dot(s.ng, L) <= 0) { return (l.pT > 0 && dot(s.ng, L) < 0) ? l.trans * (max(-NoL, 0.0f) / PI) * (1 - F_Schlick(l.f0, NoV)) : float3(0); }
  float3 H = normalize(v + L); float NoH = saturate(dot(s.n, H)), VoH = saturate(dot(v, H));
  float3 F = F_Schlick(l.f0, VoH);
  float3 spec = F * (D_GGX(NoH, l.a) * G2(NoL, NoV, l.a) / (4 * NoV));   // 이미 x NoL
  float3 diff = l.diff * (1 - F_Schlick(l.f0, NoV)) * (NoL / PI);
  if (l.pC > 0) {   // 코팅 정반사 + 아래 층은 코팅을 두 번 지나며 (1 - F) 씩 줄어듦
    float fv = F_Schlick(float3(0.04f), NoV).x, fl = F_Schlick(float3(0.04f), NoL).x, fh = F_Schlick(float3(0.04f), VoH).x;
    return (spec + diff) * ((1 - fv) * (1 - fl)) + fh * D_GGX(NoH, l.aC) * G2(NoL, NoV, l.aC) / (4 * NoV);
  }
  return spec + diff;
}
inline float pdfBRDF(const thread Surf &s, const thread Lobe &l, float3 v, float3 L) {
  float NoL = dot(s.n, L), NoV = max(dot(s.n, v), 1e-4f); if (NoL <= 0) return l.pT * max(-NoL, 0.0f) / PI;
  float3 H = normalize(v + L); float NoH = saturate(dot(s.n, H));
  float ps = G1(NoV, l.a) * D_GGX(NoH, l.a) / (4 * NoV);
  float pc = l.pC > 0 ? l.pC * G1(NoV, l.aC) * D_GGX(NoH, l.aC) / (4 * NoV) : 0.0f;
  return pc + l.pSpec * ps + (1 - l.pC - l.pSpec - l.pT) * NoL / PI;
}

inline float powerH(float a, float b) { return a * a / max(a * a + b * b, 1e-20f); }

inline float3 sunRadianceScale(constant Uniforms &U, texture2d<float> T, float3 dir) {
  AtmoParams p = atmoParams(U.atmo.w);
  return sampleTrans(T, p, p.Rg + U.atmo.z, dir.y) * U.sunIllum.rgb;   // 땅 위 해 조도 (사전 노출됨)
}

// 그림자 광선: 불투명 (마스크 1) 은 아무 교차나 찾으면 끝 (빠름). 유리 인스턴스 (마스크 2) 만 가장 가까운 교차로 따라가며 프레넬 손실 + 색
inline float3 shadowTrans(const thread Scene &S, float3 o, float3 d, float tmax, thread Isect &I, thread Isect &IA) {
  ray r0(o, d, 0.0f, tmax);
  if (IA.intersect(r0, S.accel, M_SHADOW).type != intersection_type::none) return 0;
  float3 T = 1;
  for (int k = 0; k < 4; k++) {
    ray r(o, d, 0.0f, tmax); Hit h = I.intersect(r, S.accel, 0x02u);
    if (h.type == intersection_type::none) return T;
    InstData inst = S.insts[h.instance_id]; SubMesh sm = S.subs[inst.subBase + h.geometry_id]; Material m = S.mats[inst.matBase + sm.matSlot];
    if (m.flags & F_WATER) {   // 물 면: 밑에서 위로 지나면 (바닥 -> 해) 물속 길 흡수 + 프레넬 (굴절로 꺾이는 방향은 무시, 곧은 그림자 광선 근사)
      if (d.y > 0) { float R = F_Dielectric(saturate(d.y), 1.333f); T *= (1 - R) * exp(-(WSIG_A + WSIG_S * 0.3f) * h.distance); }
      o = o + d * (h.distance + 1e-3f); tmax -= h.distance + 1e-3f; if (tmax <= 0 || luminance(T) < 1e-3f) return T; continue;
    }
    if (!(m.flags & F_GLASS)) return 0;
    if (m.kind == 11) { T *= 0.84f; o = o + d * (h.distance + 1e-3f); tmax -= h.distance + 1e-3f; if (tmax <= 0) return T; continue; }   // 세로살 난간: 살 16 %
    float R = F_Dielectric(0.6f, 1.0f / 1.5f); R = 2 * R / (1 + R);
    T *= (1 - R) * mix(float3(1), m.baseColor.rgb, m.transmission > 0 ? 0.3f : 0.6f);
    o = o + d * (h.distance + 1e-3f); tmax -= h.distance + 1e-3f; if (tmax <= 0 || luminance(T) < 1e-3f) return T;
  }
  return T;
}

// 확산 점의 해 직접 조도 (원뿔 표본 1 개)
inline float3 sunIrradiance(const thread Scene &S, float3 p, float3 n, float3 sunD, float cosSunR, float3 sunE, thread Rng &rng, thread Isect &IS, thread Isect &IA) {
  float3 t, bb; basis(sunD, t, bb);
  float u1 = rng.next(), u2 = rng.next(); float ct = 1 - u1 * (1 - cosSunR), st = sqrt(1 - ct * ct), ph = 2 * PI * u2;
  float3 Ld = normalize(t * (st * cos(ph)) + bb * (st * sin(ph)) + sunD * ct);
  float c = dot(n, Ld); if (c <= 0) return 0;
  return sunE * c * shadowTrans(S, offsetRay(p, n), Ld, 2e5f, IS, IA);
}


// 등 NEE: 59 개 남짓을 (광속 / 거리²) 비례로 하나 고름. 배광 = 아래 코사인 반구 70 % + 고르게 30 % (가정). 결과 = 조도 기여 x BRDF / 선택 확률
inline float3 lampNEE(constant Uniforms &U, const thread Scene &S, const thread Surf &s, const thread Lobe &lb, float3 v, thread Rng &rng, thread Isect &IS, thread Isect &IA) {
  int n = int(U.night.y); if (n <= 0 || U.night.x <= 0) return 0;
  float wsum = 0; for (int i = 0; i < n; i++) { float3 d = S.lamps[i].posFlux.xyz - s.p; wsum += S.lamps[i].posFlux.w / max(dot(d, d), 1.0f); }
  if (wsum <= 0) return 0;
  float u = rng.next() * wsum, acc = 0; int k = n - 1;
  for (int i = 0; i < n; i++) { float3 d = S.lamps[i].posFlux.xyz - s.p; acc += S.lamps[i].posFlux.w / max(dot(d, d), 1.0f); if (u <= acc) { k = i; break; } }
  Lamp L = S.lamps[k]; float3 d = L.posFlux.xyz - s.p; float dist2 = max(dot(d, d), 0.04f), dist = sqrt(dist2); float3 Ld = d / dist;
  float pk = (L.posFlux.w / max(dist2, 1.0f)) / wsum;
  float3 f = evalBRDF(s, lb, v, Ld); if (all(f <= 0)) return 0;
  float down = max(-Ld.y, 0.0f) * -1.0f; down = max(Ld.y, 0.0f);   // 등에서 점으로 가는 방향의 아래 성분 (= Ld 가 위를 보면 점은 등 아래)
  float I = L.posFlux.w * (0.7f * down / PI + 0.3f / (4 * PI));   // cd
  float3 o = dot(Ld, s.ng) > 0 ? offsetRay(s.p, s.ng) : offsetRay(s.p, -s.ng);
  float3 tr = shadowTrans(S, o, Ld, dist - L.colRad.w - 0.05f, IS, IA);
  return f * tr * L.colRad.rgb * (I / dist2) * U.sunIllum.w / pk;
}

// 12-06 움직이는 인스턴스의 움직임 벡터: 첫 면 인스턴스의 앞 장 변환으로 그 점의 앞 장 자리 (MetalFX 가 움직이는 물체를 끌지 않게). 변환이 같으면 그대로
struct XfInst { packed_float3 c0, c1, c2, c3; uint o0, o1, o2, o3; };
inline float3 prevWorldPos(device const XfInst *cur, device const XfInst *prv, int i, float3 p) {
  if (i < 0) return p;
  XfInst a = cur[i], b = prv[i];
  if (all(float3(a.c3) == float3(b.c3)) && all(float3(a.c0) == float3(b.c0)) && all(float3(a.c1) == float3(b.c1)) && all(float3(a.c2) == float3(b.c2))) return p;
  float3 x = float3(a.c0), y = float3(a.c1), z = float3(a.c2);   // 열 = 축
  float3 r0 = cross(y, z), r1 = cross(z, x), r2 = cross(x, y); float det = dot(x, r0);
  if (abs(det) < 1e-12f) return p;
  float3 q = p - float3(a.c3); float3 l = float3(dot(r0, q), dot(r1, q), dot(r2, q)) / det;   // 역행렬 (수반 행렬 / 행렬식)
  return float3(b.c0) * l.x + float3(b.c1) * l.y + float3(b.c2) * l.z + float3(b.c3);
}
kernel void pathTrace(uint2 gid [[thread_position_in_grid]],
                      constant Uniforms &U [[buffer(0)]],
                      instance_acceleration_structure accel [[buffer(1)]],
                      device const InstData *insts [[buffer(2)]],
                      device const SubMesh *subs [[buffer(3)]],
                      device const Material *mats [[buffer(4)]],
                      device const uint *indices [[buffer(5)]],
                      device const packed_float3 *pos [[buffer(6)]],
                      device const VAttr *attrs [[buffer(7)]],
                      device const TexSet *texsets [[buffer(8)]],
                      device const Material *classMats [[buffer(9)]],
                      texture2d<uint> classMap [[texture(11)]],
                      texture2d<float> tintMap [[texture(12)]],
                      device CacheEntry *cache [[buffer(10)]],
                      device const Lamp *lamps [[buffer(11)]],
                      device const XfInst *curXf [[buffer(12)]], device const XfInst *prevXf [[buffer(13)]],
                      texture2d<float> transLUT [[texture(0)]],
                      texture2d<float> msLUT [[texture(1)]],
                      texture2d<float> skyLUT [[texture(2)]],
                      texture2d<float, access::write> outColor [[texture(3)]],
                      texture2d<float, access::write> outDepth [[texture(4)]],
                      texture2d<float, access::write> outMotion [[texture(5)]],
                      texture2d<float, access::write> outNormal [[texture(6)]],
                      texture2d<float, access::write> outDiff [[texture(7)]],
                      texture2d<float, access::write> outSpec [[texture(8)]],
                      texture2d<float, access::write> outRough [[texture(9)]],
                      texture2d<float, access::read_write> accum [[texture(10)]]) {
  if (gid.x >= U.size.x || gid.y >= U.size.y) return;
  Scene S{accel, insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, U.night.x > 0 ? float2(U.night.z, U.night.w) : float2(0), int(U.camUp.w), (U.flags >> 8)};
  Rng rng{pcg(gid.x + gid.y * 65536u) ^ pcg(U.frame * 9781u + 1u)};
  bool accumMode = (U.flags & 1u) != 0;
  float2 jit = accumMode ? float2(rng.next(), rng.next()) - 0.5f : U.jitter;
  float2 ndc = ((float2(gid) + 0.5f + jit) / float2(U.size)) * 2 - 1; ndc.y = -ndc.y;
  float3 rd = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w));
  float3 ro = U.camPos.xyz;
  float3 sunD = U.sunDir.xyz; float cosSunR = cos(U.sunDir.w);
  float sunOmega = 2 * PI * (1 - cosSunR);
  float3 sunE = sunRadianceScale(U, transLUT, sunD);
  float3 sunL = sunE / sunOmega;
  AtmoParams AP = atmoParams(U.atmo.w);

  Isect I; I.assume_geometry_type(geometry_type::triangle); I.force_opacity(forced_opacity::opaque); I.accept_any_intersection(false);
  Isect IS; IS.assume_geometry_type(geometry_type::triangle); IS.force_opacity(forced_opacity::opaque); IS.accept_any_intersection(false);
  Isect IA; IA.assume_geometry_type(geometry_type::triangle); IA.force_opacity(forced_opacity::opaque); IA.accept_any_intersection(true);

  float3 L = 0, thr = 1;
  float lastPdf = 0; bool lastDelta = true;   // 첫 광선은 해 원반을 그대로 봄
  int maxB = int(U.params.y);
  // 안내 버퍼 (첫 표면)
  float gDepth = 0; float3 gN = -rd, gDiff = 0, gSpec = 0, gP = ro + rd * 1e5f; float gRough = 1; bool gSet = false; int gInst = -1;
  float primT = -1; float3 primDir = rd;
  float pathRough = 0;
  int proxyPass = 0;
  bool wIn = false; float3 wE = 0;   // 물속 길 (연못): 들어갈 때 물 면 조도 (해 + 하늘)
  const float CLAMP_IND = ((U.flags >> 8) & 16u) ? 1e9f : 12.0f;   // 간접 휘도 상한 (CAU_PERF 16 = 끔, 시험)
  bool prevSpec = true;   // 앞 튐이 정반사 표본 (첫 광선은 참)
  float pixAngle = 2 * U.camPos.w / float(U.size.y), coneW = 0, spread = pixAngle;   // 광선 원뿔 (질감 mip)   // 경로 거칠기 완화 (확산 튐 뒤 정반사를 무디게: 반딧불 / 실시간 잡음 억제)

  for (int b = 0; b <= maxB; b++) {
    ray r(ro, rd, 0.0f, 2e5f);
    Hit h = I.intersect(r, accel, (b == 0 || lastDelta || !(U.flags & 4u)) ? M_VIEW : M_INDIRECT);
    if (wIn) {   // 물속 구간: 투과 exp(-σt d) + 홑산란 (등방, 물 면 조도 E / 4π x 알베도)
      float dd = h.type == intersection_type::none ? 30.0f : h.distance; float3 st = WSIG_A + WSIG_S, Tr = exp(-st * dd);
      L += thr * (1 - Tr) * (WSIG_S / st) * wE * (1.0f / (4 * PI)); thr *= Tr;
    }
    if (h.type == intersection_type::none) {
      if (((U.flags >> 4) & 15u) == 14u) { L = thr * (b == 0 ? 1.0f : (rd.y > 0 ? 1.0f : 0.0f)); break; }   // 12-04 측정: 고른 하늘 1 (위 반구) + 가림만 -> 흰 첫 면은 코사인 가중 열림
      if (((U.flags >> 4) & 15u) == 1u || ((U.flags >> 4) & 15u) == 4u || ((U.flags >> 4) & 15u) == 5u || ((U.flags >> 4) & 15u) == 6u || ((U.flags >> 4) & 15u) == 8u) { L = b == 0 && ((U.flags >> 4) & 15u) == 1u ? float3(0, 2, 0) : float3(0); break; }
      float3 sky = skyRadiance(skyLUT, rd, sunD) * U.sunIllum.rgb;
      float4 cl = cloudLayer(U, transLUT, skyLUT, rd, sunD, rng.next(), b == 0 ? 24 : 8); sky = sky * cl.w + cl.rgb * U.sunIllum.rgb;
      sky += float3(0.012f, 0.008f, 0.0055f) * (0.3f + 0.7f * saturate(1 - rd.y)) * U.sunIllum.w;   // 서울 도시 밤하늘 연광 (cd/m2, 어림)
      if (dot(rd, sunD) > cosSunR && ((U.flags >> 4) & 15u) != 13u) {
        float w = lastDelta ? 1.0f : powerH(lastPdf, 1.0f / sunOmega);
        // 해 원반 가장자리 어두움 (Neckel & Labs 근사)
        float mu = sqrt(saturate(1 - pow(acos(saturate(dot(rd, sunD))) / U.sunDir.w, 2.0f)));
        float3 limb = pow(float3(mu), float3(0.48f, 0.41f, 0.32f)) * 1.17f;
        sky += sunL * limb * w * cl.w;
      }
      float3 c = thr * sky; if (b > 1) c *= min(1.0f, CLAMP_IND / max(luminance(c), 1e-6f)); L += c;
      break;
    }
    coneW += spread * h.distance * (b == 0 ? U.extra.x : 1.0f);   // 첫 면: 출력 해상도 기준 질감 (12-05 밤)
    float2 sj = float2(rng.next(), rng.next()); if (!accumMode && !((U.flags >> 8) & 16u)) sj = float2(-1);   // 실시간 = 세계 해시 (CAU_PERF 16 = 옛 방식)
    Surf s = surface(S, h, ro, rd, (((U.flags >> 8) & 1u) && b >= 1 && (U.flags & 4u)) || ((U.flags >> 8) & 256u) ? -1.0f : coneW, sj);   // 시험 256: 질감 끔
    s.rough = max(s.rough, pathRough); s.coatR = max(s.coatR, pathRough);
    { uint dbg = (U.flags >> 4) & 15u;   // 측정용 (CAU_DBG)
      if (dbg == 1u) {   // 갈래 가림판 (CAU_LIN 로 읽음): R 창/유리 8, 수평 2, 수직 0.5 / G 잎 8 / B 해 받음 8 / 하늘 = (0, 2, 0)
        float3 o3 = 0; float3 vv = -rd;
        o3.x = (s.flags & (F_WINDOW | F_GLASS)) ? 8.0f : (abs(s.ng.y) > 0.8f ? 2.0f : (abs(s.ng.y) < 0.3f ? 0.5f : 0.0f));
        o3.y = (s.flags & F_LEAF) ? 8.0f : 0.0f;
        float3 nn = dot(s.ng, vv) < 0 ? -s.ng : s.ng;
        if ((U.flags >> 8) & 524288u) nn = dot(s.ng, sunD) > 0 ? s.ng : -s.ng;   /* 12-05 시험: 해 쪽 면에서 잼 (래스터 dbg 6 과 짝) */
        if (dot(nn, sunD) > 0.05f && luminance(shadowTrans(S, offsetRay(s.p, nn), sunD, 2e5f, IS, IA)) > 0.5f) o3.z = 8.0f;
        L = o3; primT = -1; break;
      }
      if (dbg == 9u) { L = fract((s.p - U.camPos.xyz) / 2.0f) * 16.0f; primT = -1; break; }   // 첫 면 자리 끝자리 (2 m 주기, 12-02 tools/survey/pos.sh 가 dbg 8 과 합쳐 1 cm 로 읽음)
      if (dbg == 8u) { L = saturate((s.p - U.camPos.xyz) / 120.0f + 0.5f) * 16.0f; primT = -1; break; }   // 첫 면 자리 (카메라 기준 ±60 m, CAU_LIN 로 읽음)
      if (dbg == 5u || dbg == 6u || dbg == 7u) { uint id = dbg == 7u ? h.geometry_id : (dbg == 6u ? (h.instance_id >> 12) : h.instance_id); L = float3(float(id & 15u), float((id >> 4) & 15u), float((id >> 8) & 15u)) * (1.0f / 15.0f) * 16.0f; primT = -1; break; }   // 인스턴스 번호 (12 비트, CAU_LIN 로 읽음)
      if (dbg == 4u) { float3 nn = dot(s.ng, rd) > 0 ? -s.ng : s.ng; L = (nn * 0.5f + 0.5f) * 8.0f; primT = -1; break; }   // 첫 면 기하 법선 (카메라 쪽)
      if (dbg == 14u && b > 0) { break; }   // 측정 14: 무엇에 맞으면 0
      if (dbg == 15u) {   // 측정 15: 이 점에서 바로 굽는 식 (마스크 9, 유리 열림) 코사인 열림: R / G / B = 법선으로 1 / 2 / 0.4 m 민 점
        float3 nn = s.n; float acc[3] = {0, 0, 0};
        for (int k = 0; k < 64; k++) {
          float u1 = (float(k) + rng.next()) / 64.0f, ph = 2 * PI * rng.next(); float rr = sqrt(u1);
          for (int m = 0; m < 3; m++) {
            float3 nb = m == 2 ? (dot(s.ng, nn) > 0 ? s.ng : -s.ng) : nn; float3 T, Bv; basis(nb, T, Bv);
            float3 d = T * (rr * cos(ph)) + Bv * (rr * sin(ph)) + nb * sqrt(1 - u1);
            float3 o = s.p + nn * (m == 0 ? 1.0f : (m == 1 ? 2.0f : 0.4f)); nb = nn;   // 12-05: R = 1 m, G = 2 m, B = 0.4 m 밀기 (칸 거리 영향)
            if (d.y > 0 && I.intersect(ray(o, d, 0.0f, 2e5f), accel, 0x09u).type == intersection_type::none) acc[m] += 1;
          }
        }
        L = float3(acc[0], acc[1], acc[2]) / 64.0f; primT = -1; break;
      }
      if (b == 0 && (dbg == 11u || dbg == 12u || dbg == 13u || dbg == 14u)) { s.base = 1; s.metal = 0; s.rough = 1; s.ftint = 0; s.emis = 0; s.flags &= ~(F_LEAF | F_COAT | F_WINDOW | F_GLASS | F_WATER | F_PROXY); s.kind = 0; }   // 12-04 래스터 맞추기: 첫 면 = 흰 확산 (조도 / pi), 12 = 첫 면 해 직접 뺌 (간접만)
      if (b == 0 && ((U.flags >> 8) & 65536u)) s.flags &= ~F_LEAF;   /* 12-05 시험 65536: 첫 면 잎 투과 끔 (래스터와 짝) */
      if (b == 0 && dbg == 10u && !(s.flags & (F_WINDOW | F_GLASS | F_WATER)) && s.metal < 0.5f) { s.ftint = 0; s.flags &= ~F_COAT; }   /* 12-05 측정 10: 첫 면 정반사 끔 (유전체만, 창 / 유리 / 물 / 금속 빼고) -> 래스터 CAU_PERF 32768 과 짝 */
      if (b == 0 && (s.flags & F_WINDOW) && dbg == 2u) s.base = 0;          // 창: 반사만
      if (b == 0 && (s.flags & F_WINDOW) && dbg == 3u) s.ftint = 0;         // 창: 실내만
    }
    float3 v = -rd;
    if (b == 0) primT = h.distance;
    if ((s.flags & F_PROXY) && proxyPass < 2 && rng.next() >= proxyBlock(S, h, rd, S.mats[S.insts[h.instance_id].matBase + S.subs[S.insts[h.instance_id].subBase + h.geometry_id].matSlot])) { proxyPass++; ro = s.p + rd * 0.02f; b--; continue; }   // 대용 수관: 막힘 확률로 통과 (튐 수 안 셈)
    // 얇은 유리: 반사 또는 그대로 통과 (굴절 없음, 두 면 합산 반사율)
    if (s.kind == 11 && (s.flags & F_GLASS)) {   // 세로살 난간: 살이면 불투명 금속으로 칠, 아니면 그대로 통과
      float2 t2 = normalize(float2(-s.ng.z, s.ng.x)); float u = fract(dot(s.p.xz, t2) / 0.11f);
      if (u < 0.16f) { s.flags &= ~F_GLASS; } else { ro = s.p + rd * 0.003f; b--; if (++proxyPass > 6) break; continue; }
    }
    if (s.flags & F_WATER) {   // 물 면 = 유전체 (n 1.333): 프레넬 반사 또는 굴절. 위에서 들어가면 물속 (wIn), 밑에서 나가면 공기
      bool above = rd.y < 0; float eta = above ? 1.0f / 1.333f : 1.333f;
      float c = saturate(dot(s.n, v)); float R = F_Dielectric(c, eta);
      if (!gSet) { gSet = true; gDepth = 0.05f / max(dot(s.p - U.camPos.xyz, U.camFwd.xyz), 0.05f); gN = s.n; gDiff = 0; gSpec = float3(R); gRough = 0.02f; gP = s.p; }
      float3 t = refract(rd, s.n, eta);
      if (rng.next() < R || all(t == 0)) { rd = reflect(rd, s.n); ro = offsetRay(s.p, s.ng); }
      else {
        rd = t; ro = offsetRay(s.p, -s.ng); wIn = above;
        if (above) { float3 up = float3(0, 1, 0); wE = sunIrradiance(S, s.p, up, sunD, cosSunR, sunE, rng, IS, IA) * cloudShadow(U, s.p, sunD) + skyRadiance(skyLUT, up, sunD) * U.sunIllum.rgb * PI; }
      }
      lastDelta = true; continue;
    }
    if (s.flags & F_GLASS) {
      float c = saturate(dot(s.n, v)); float R = F_Dielectric(c, 1.0f / 1.5f); R = 2 * R / (1 + R);
      if (!gSet) { gSet = true; gDepth = 0.05f / max(dot(s.p - U.camPos.xyz, U.camFwd.xyz), 0.05f); gN = s.n; gDiff = 0; gSpec = float3(R); gRough = 0.02f; gP = s.p; }
      if (rng.next() < R) { rd = reflect(rd, s.n); ro = offsetRay(s.p, s.ng); }
      else { thr *= mix(float3(1), s.base, 0.6f) ; ro = offsetRay(s.p, -s.ng); }
      lastDelta = true; continue;
    }
    float NoV = max(dot(s.n, v), 1e-4f);
    Lobe lb = lobe(s, NoV);
    if (!gSet) {
      gSet = true; gDepth = 0.05f / max(dot(s.p - U.camPos.xyz, U.camFwd.xyz), 0.05f); gN = s.n;
      gDiff = lb.diff; gSpec = envBRDF(lb.f0, s.rough, NoV); gRough = s.rough; gP = s.p; gInst = int(h.instance_id);
    }
    if (!(s.flags & 0x400u) || b == 0 || lastDelta) { float3 c = thr * s.emis * U.sunIllum.w; if (b > 0) c *= min(1.0f, CLAMP_IND / max(luminance(c), 1e-6f)); L += c; }   // 등 머리는 NEE 가 맡으므로 확산 튐 뒤에는 안 셈 (이중 계산 / 반딧불 방지)
    float3 po = offsetRay(s.p, s.ng);
    bool specHit = prevSpec && ((s.flags & (F_WINDOW | F_COAT)) || s.metal > 0.5f || s.rough < 0.1f);   // 앞 튐이 정반사 표본일 때만 (비용: 확산 광선이 맞은 유리까지 이으면 11764 +3.8 ms)   // 정반사 위주 표면은 캐시 (확산값) 로 끊지 않고 한 번 더 감 (11-18 밤: 금속 세로살에 비친 유리 -> 하늘이 빠져 실시간이 기준의 0.5~0.6)
    if ((U.flags & 4u) && b >= 1 && !(specHit && b < maxB && !((U.flags >> 8) & 8u))) {   // 빛 캐시 (해 직접 + 간접 전체 조도): 둘째 표면은 그림자 광선 없이 캐시만. CAU_PERF 8 = 옛 방식
      bool fnd; float3 E = cacheQuery(cache, s.p, s.ng, U.camPos.xyz, fnd);
      float3 Eb = E; if (lb.pT > 0 && !((U.flags >> 8) & 4u)) { bool fb; float3 q = cacheQuery(cache, s.p, -s.ng, U.camPos.xyz, fb); if (fb) Eb = q; }   // 잎 투과 = 뒷면 칸 조도 (11-18 밤: 같은 쪽 조도로 세어 해 받는 뒷면 빛이 빠졌음. pano11739 실시간 / 256 spp 기준 수관 0.69 -> 0.76, 바닥 0.995 그대로)
      L += thr * (lb.diff * E + lb.trans * Eb) * (1 - F_Schlick(lb.f0, NoV)) / PI;
      break;
    }
    // 해 NEE (원뿔 표본)
    {
      float3 t, bb; basis(sunD, t, bb);
      float u1 = rng.next(), u2 = rng.next(); float ct = 1 - u1 * (1 - cosSunR), st = sqrt(1 - ct * ct), ph = 2 * PI * u2;
      float3 Ld = normalize(t * (st * cos(ph)) + bb * (st * sin(ph)) + sunD * ct);
      float3 f = evalBRDF(s, lb, v, Ld);
      if (any(f > 0)) {
        if ((b == 0 && ((U.flags >> 4) & 15u) == 12u) || ((U.flags >> 4) & 15u) >= 13u) f = 0;
        if (b == 0 && ((U.flags >> 8) & 131072u) && dot(Ld, s.ng) < 0) f = 0;   /* 12-05 시험 131072: 첫 면 해 투과 끔 (래스터와 짝) */   // 측정: 12 첫 면 해 직접 뺌, 13 해 전부 뺌 (하늘빛만)
        float3 tr = (S.perf & 32u) ? float3(1) : shadowTrans(S, dot(Ld, s.ng) > 0 ? po : offsetRay(s.p, -s.ng), Ld, 2e5f, IS, IA);   // 시험 32: 해 그림자 광선 끔 (비용 재기)
        if (any(tr > 0)) { float pl = 1.0f / sunOmega, pb = pdfBRDF(s, lb, v, Ld); float3 c = thr * f * tr * sunL * cloudShadow(U, s.p, sunD) * (powerH(pl, pb) / pl); if (b > 0) c *= min(1.0f, CLAMP_IND / max(luminance(c), 1e-6f)); L += c; }
      }
    }
    { float3 c = thr * lampNEE(U, S, s, lb, v, rng, IS, IA); if (b > 0) c *= min(1.0f, CLAMP_IND / max(luminance(c), 1e-6f)); L += c; }
    if (b == maxB) break;
    // 다음 방향: BRDF 표본
    float3 T, B; basis(s.n, T, B);
    float3 vl = float3(dot(v, T), dot(v, B), dot(v, s.n));
    float3 Ldir; float u0 = rng.next(); float2 u = float2(rng.next(), rng.next());
    bool coatS = u0 < lb.pC; if (!coatS) u0 -= lb.pC;
    prevSpec = coatS || u0 < lb.pSpec;
    if (coatS) { float3 m = sampleVNDF(vl, lb.aC, u); float3 l = reflect(-vl, m); Ldir = T * l.x + B * l.y + s.n * l.z; pathRough = max(pathRough, s.coatR * 0.8f); spread += s.coatR * s.coatR * 0.5f; }
    else if (u0 < lb.pSpec) { float3 m = sampleVNDF(vl, lb.a, u); float3 l = reflect(-vl, m); Ldir = T * l.x + B * l.y + s.n * l.z; pathRough = max(pathRough, s.rough * 0.8f); spread += s.rough * s.rough * 0.5f; }
    else { float rr = sqrt(u.x), ph = 2 * PI * u.y; float3 l = float3(rr * cos(ph), rr * sin(ph), sqrt(max(0.0f, 1 - u.x)));
      if (u0 < lb.pSpec + lb.pT) l.z = -l.z;   // 잎 투과: 뒷면 반구
      Ldir = T * l.x + B * l.y + s.n * l.z; pathRough = max(pathRough, 0.45f); spread = max(spread, 0.25f); }
    float pdf = pdfBRDF(s, lb, v, Ldir);
    float3 f = evalBRDF(s, lb, v, Ldir);
    if (pdf <= 1e-6f || all(f <= 0)) break;
    thr *= f / pdf;
    lastPdf = pdf; lastDelta = coatS ? lb.aC < 0.002f : lb.a < 0.002f;
    // 러시안 룰렛
    if (b >= 2) { float q = clamp(max(thr.x, max(thr.y, thr.z)), 0.05f, 0.95f); if (rng.next() > q) break; thr /= q; }
    ro = dot(Ldir, s.ng) > 0 ? po : offsetRay(s.p, -s.ng); rd = Ldir;
  }

  // 대기 원근 (첫 구간만). 하늘은 LUT 에 이미 들어 있음
  if (U.params.z > 0 && primT > 0 && !((U.flags >> 8) & 512u)) {   // 시험 512: 대기 원근 끔
    float tkm = primT * 1e-3f; float3 o = float3(0, AP.Rg + U.atmo.z, 0), tr;
    float3 ins = integrateScatter(AP, transLUT, msLUT, o, primDir, tkm, sunD, 8, tr) * U.sunIllum.rgb;
    // 첫 표면의 빛만 투과로 줄이면 좋지만 경로 전체가 한 덩이라 전체에 적용 (첫 구간이 지배적)
    L = L * tr + ins;
  }
  L = min(L, float3(64.0f));   // 반딧불 자르기 (사전 노출 값 기준)
  if (any(isnan(L)) || any(isinf(L))) L = 0;

  if (accumMode) {
    float4 prev = U.accumIndex == 0 ? float4(0) : accum.read(gid);
    float4 acc = prev + float4(L, 1); accum.write(acc, gid);
    outColor.write(float4(acc.rgb / acc.w, 1), gid);
  } else {
    outColor.write(float4(L, 1), gid);
  }
  if (U.flags & 2u) {
    float4 cc = U.viewProj * float4(gP, 1), pc = U.prevViewProj * float4(prevWorldPos(curXf, prevXf, gInst, gP), 1);
    if (!gSet) { cc = U.viewProj * float4(rd * 1e5f + U.camPos.xyz, 1); pc = U.prevViewProj * float4(rd * 1e5f + U.camPos.xyz, 1); }
    float2 cu = cc.xy / cc.w, pu = pc.xy / pc.w;
    float2 mv = (pu - cu) * float2(0.5f, -0.5f) * float2(U.size);
    outDepth.write(float4(gDepth), gid);
    outMotion.write(float4(mv, 0, 0), gid);
    outNormal.write(float4(gN, 0), gid);
    outDiff.write(float4(gDiff, 1), gid);
    outSpec.write(float4(gSpec, 1), gid);
    outRough.write(float4(gRough), gid);
  }
}

// 게임용 광선 질의 (발밑 땅, 앞 벽). rays[i] = 원점 + tmax, dirs[i] = 방향. 결과 = 거리 (없으면 -1)
kernel void probe(device const float4 *rays [[buffer(0)]], device const float4 *dirs [[buffer(1)]], device float *out [[buffer(2)]],
                  instance_acceleration_structure accel [[buffer(3)]], constant uint &n [[buffer(4)]], uint i [[thread_position_in_grid]]) {
  if (i >= n) return;
  intersector<triangle_data, instancing> I; I.assume_geometry_type(geometry_type::triangle); I.force_opacity(forced_opacity::opaque);
  ray r(rays[i].xyz, dirs[i].xyz, 0.0f, rays[i].w);
  auto h = I.intersect(r, accel, M_VIEW);
  out[i] = h.type == intersection_type::none ? -1.0f : h.distance;
}

// 빛 캐시 갱신: 4x4 칸마다 한 픽셀 첫 표면에서 코사인 표본 2 단. 각 점의 간접 조도 = pi x (다음 점이 내보내는 빛: 다음 점 해 직접 + 캐시 간접) — 다음 점 캐시를 읽으므로 튐이 이어짐
kernel void cacheUpdate(uint2 gid [[thread_position_in_grid]], constant Uniforms &U [[buffer(0)]], instance_acceleration_structure accel [[buffer(1)]],
                        device const InstData *insts [[buffer(2)]], device const SubMesh *subs [[buffer(3)]], device const Material *mats [[buffer(4)]],
                        device const uint *indices [[buffer(5)]], device const packed_float3 *pos [[buffer(6)]], device const VAttr *attrs [[buffer(7)]],
                        device const TexSet *texsets [[buffer(8)]], device const Material *classMats [[buffer(9)]], device CacheEntry *cache [[buffer(10)]],
                        texture2d<float> transLUT [[texture(0)]], texture2d<float> msLUT [[texture(1)]], texture2d<float> skyLUT [[texture(2)]],
                        texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]], device const Lamp *lamps [[buffer(11)]]) {
  uint2 tiles = (U.size + 3u) / 4u; if (gid.x >= tiles.x || gid.y >= tiles.y) return;
  if ((U.flags & (1u << 30)) && (((gid.x >> 3) + (gid.y >> 3) + U.frame) & 1u) != 0u) return;   // 12-03: 8x8 묶음 반만 갱신 (프레임마다 엇갈림; 스레드마다 엇갈리면 SIMD 가 그대로 기다려 이득 없음)   // 12-03 선택지: 반 칸만 갱신 (프레임마다 엇갈림)
  Scene S{accel, insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, U.night.x > 0 ? float2(U.night.z, U.night.w) : float2(0), int(U.camUp.w), (U.flags >> 8)};
  Rng rng{pcg(gid.x * 9176u + gid.y * 65537u) ^ pcg(U.frame * 7919u + 3u)};
  uint2 px = min(gid * 4u + uint2(rng.next() * 4, rng.next() * 4), U.size - 1u);
  float2 ndc = ((float2(px) + 0.5f) / float2(U.size)) * 2 - 1; ndc.y = -ndc.y;
  float3 rd = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.camPos.w * U.camRight.w) + U.camUp.xyz * (ndc.y * U.camPos.w)), ro = U.camPos.xyz;
  float3 sunD = U.sunDir.xyz; float cosSunR = cos(U.sunDir.w); float3 sunE = sunRadianceScale(U, transLUT, sunD);
  Isect I; I.assume_geometry_type(geometry_type::triangle); I.force_opacity(forced_opacity::opaque); I.accept_any_intersection(false);
  Isect IS; IS.assume_geometry_type(geometry_type::triangle); IS.force_opacity(forced_opacity::opaque); IS.accept_any_intersection(false);
  Isect IA; IA.assume_geometry_type(geometry_type::triangle); IA.force_opacity(forced_opacity::opaque); IA.accept_any_intersection(true);
  float pixAngle = 2 * U.camPos.w / float(U.size.y);
  Hit h = I.intersect(ray(ro, rd, 0.0f, 2e5f), accel, M_VIEW);
  if (h.type == intersection_type::none) return;
  Surf s0 = surface(S, h, ro, rd, h.distance * pixAngle, float2(rng.next(), rng.next()));
  float3 p = s0.p, n = s0.ng;
  for (int k = 0; k < 2; k++) {
    float3 T, Bv; basis(n, T, Bv); float2 u = float2(rng.next(), rng.next());
    float rr = sqrt(u.x), ph = 2 * PI * u.y; float3 l = float3(rr * cos(ph), rr * sin(ph), sqrt(max(0.0f, 1 - u.x)));
    float3 d = normalize(T * l.x + Bv * l.y + n * l.z);
    float3 o = offsetRay(p, n);
    float3 Es0 = sunIrradiance(S, p, n, sunD, cosSunR, sunE, rng, IS, IA) * cloudShadow(U, p, sunD);
    { Surf sd; sd.p = p; sd.n = n; sd.ng = n; sd.base = float3(1); sd.ftint = float3(1); sd.metal = 0; sd.rough = 1; sd.flags = 0; Lobe lw = lobe(sd, 1.0f); lw.f0 = 0; lw.pSpec = 0; Es0 += lampNEE(U, S, sd, lw, n, rng, IS, IA) * PI; }   // 등 조도 (흰 확산 BRDF = 1/pi 를 되돌림)   // 이 점의 해 직접 조도
    Hit h2 = I.intersect(ray(o, d, 0.0f, 2e5f), accel, M_INDIRECT);
    for (int q = 0; q < 2 && h2.type != intersection_type::none; q++) {   // 대용 수관: 막힘 확률로 통과
      InstData qi = S.insts[h2.instance_id]; Material qm = S.mats[qi.matBase + S.subs[qi.subBase + h2.geometry_id].matSlot];
      if (!(qm.flags & F_PROXY) || rng.next() < proxyBlock(S, h2, d, qm)) break;
      o = o + d * (h2.distance + 0.02f); h2 = I.intersect(ray(o, d, 0.0f, 2e5f), accel, M_INDIRECT);
    }
    float3 Lin;
    if (h2.type == intersection_type::none) { float4 cl = cloudLayer(U, transLUT, skyLUT, d, sunD); Lin = (skyRadiance(skyLUT, d, sunD) * cl.w + cl.rgb) * U.sunIllum.rgb; cacheAdd(cache, p, n, U.camPos.xyz, min(Lin * PI + Es0, float3(400.0f)), U.frame); return; }
    Surf s1 = surface(S, h2, o, d, 1.0f, float2(rng.next(), rng.next()));
    if (s1.flags & (F_GLASS | F_WATER)) { return; }
    float3 diff = s1.base * (1 - s1.metal);
    float3 n1 = s1.ng; if (dot(n1, d) > 0) n1 = -n1;
    bool fnd; float3 Et = cacheQuery(cache, s1.p, n1, U.camPos.xyz, fnd);
    if (!fnd) Et = sunIrradiance(S, s1.p, n1, sunD, cosSunR, sunE, rng, IS, IA) * cloudShadow(U, s1.p, sunD);   // 캐시가 아직 비면 직접만
    Lin = s1.emis * U.sunIllum.w + diff / PI * Et;
    if ((s1.flags & F_LEAF) && !((U.flags >> 8) & 4u)) {   // 잎 투과: 뒷면 조도 (CAU_PERF 4 = 끔, 비교용)
      bool fb; float3 Eb = cacheQuery(cache, s1.p, -n1, U.camPos.xyz, fb);
      if (!fb) Eb = sunIrradiance(S, s1.p, -n1, sunD, cosSunR, sunE, rng, IS, IA) * cloudShadow(U, s1.p, sunD);   // 뒷면 칸이 없으면 뒷면 해 직접
      Lin += s1.base * float3(1.1f, 1.15f, 0.6f) / PI * Eb;
    }
    cacheAdd(cache, p, n, U.camPos.xyz, min(Lin * PI + Es0, float3(400.0f)), U.frame);
    p = s1.p; n = s1.ng; if (dot(n, d) > 0) n = -n;
  }
}

// 카메라 화이트 밸런스용 조명색: 수평면 조도 = 해 (대기 투과) x sin(고도) + 하늘 반구 (64 방향 코사인 가중). 결과 rgb (사전 노출)
kernel void illuminant(constant Uniforms &U [[buffer(0)]], device float4 *out [[buffer(1)]], texture2d<float> transLUT [[texture(0)]], texture2d<float> skyLUT [[texture(2)]], uint i [[thread_position_in_grid]]) {
  if (i > 0) return;
  float3 sunD = U.sunDir.xyz; float3 E = sunRadianceScale(U, transLUT, sunD) * max(sunD.y, 0.0f);
  float3 sky = 0;
  for (int a = 0; a < 8; a++) for (int b = 0; b < 8; b++) {
    float u = (a + 0.5f) / 8, v = (b + 0.5f) / 8; float r = sqrt(u), ph = 2 * PI * v;
    float3 d = float3(r * cos(ph), sqrt(1 - u), r * sin(ph));
    sky += skyRadiance(skyLUT, d, sunD);
  }
  E += sky / 64.0f * PI * U.sunIllum.rgb;
  out[0] = float4(E, 1);
}

// 12-04 래스터 길용 하늘 가림 프로브 굽기 (cau bakeprobes, 하드웨어 광선 추적 기기에서 한 번): 칸마다 방향 256 개 (피보나치 구, 칸마다 돌림)
//  빗나감 = 하늘 열림 -> 축 6 방향 (+x -x +y -y +z -z) 코사인 가중 열림 (ambient cube: 땅 / 벽처럼 축 법선은 정확, L1 SH 는 나무 밑처럼 옆만 트인 곳의 위쪽 열림을 크게 어림했음)
//  맞음 = 가린 면 알베도 평균 (재질 함수 그대로), 양면이 아닌 면을 가까이 뒤에서 맞으면 칸이 물체 속 -> 쓸 수 없음. 유리 (마스크 2) 는 열린 것으로, 진짜 나무 잎 (마스크 8) 은 가림
kernel void bakeProbes(uint i [[thread_position_in_grid]], constant uint &n [[buffer(0)]], device const float4 *pts [[buffer(1)]], device uchar4 *outV [[buffer(2)]], device uchar4 *outA [[buffer(3)]],
                       instance_acceleration_structure accel [[buffer(4)]], device const InstData *insts [[buffer(5)]], device const SubMesh *subs [[buffer(6)]], device const Material *mats [[buffer(7)]],
                       device const uint *indices [[buffer(8)]], device const packed_float3 *pos [[buffer(9)]], device const VAttr *attrs [[buffer(10)]], device const TexSet *texsets [[buffer(11)]],
                       device const Material *classMats [[buffer(12)]], device const Lamp *lamps [[buffer(13)]], texture2d<uint> classMap [[texture(11)]], texture2d<float> tintMap [[texture(12)]],
                       device uchar4 *outV2 [[buffer(14)]], device uchar4 *outV3 [[buffer(15)]], device uchar4 *outV4 [[buffer(16)]], device uchar4 *outV5 [[buffer(17)]]) {
  if (i >= n) return;
  Scene S{accel, insts, subs, mats, indices, pos, attrs, texsets, lamps, classMats, classMap, tintMap, float2(0), 0, 0u};
  Isect I; I.assume_geometry_type(geometry_type::triangle); I.force_opacity(forced_opacity::opaque); I.accept_any_intersection(false);
  float3 p = pts[i].xyz;
  const int N = 256;
  float cv[6] = {0, 0, 0, 0, 0, 0}, cw[6] = {0, 0, 0, 0, 0, 0}, ca[6] = {0, 0, 0, 0, 0, 0}, cs[6] = {0, 0, 0, 0, 0, 0}, co[6] = {0, 0, 0, 0, 0, 0}; float3 alb = 0; float nh = 0, back = 0; float ct[6] = {0, 0, 0, 0, 0, 0};   /* 12-05: 잎 투과 알베도 (코사인 가중) */
  Rng rng{pcg(i * 7919u + 17u)};
  float3 ax = normalize(float3(rng.next() - 0.5f, rng.next() - 0.5f, rng.next() - 0.5f) + 1e-4f); float ang = rng.next() * 2 * PI;
  for (int k = 0; k < N; k++) {
    float z = 1 - 2 * (float(k) + 0.5f) / float(N), r = sqrt(max(0.0f, 1 - z * z)), ph = float(k) * 2.39996323f;
    float3 d0 = float3(r * cos(ph), z, r * sin(ph));
    float3 d = d0 * cos(ang) + cross(ax, d0) * sin(ang) + ax * dot(ax, d0) * (1 - cos(ang));   // 로드리게스 회전
    float wv[6] = { max(d.x, 0.0f), max(-d.x, 0.0f), max(d.y, 0.0f), max(-d.y, 0.0f), max(d.z, 0.0f), max(-d.z, 0.0f) };
    for (int a = 0; a < 6; a++) cw[a] += wv[a];
    // 12-05: 유리 마스크 (2) 도 맞힘. 캠퍼스 땅 타일처럼 재질 목록에 물이 섞인 물체는 통째로 마스크 2 라, 마스크 9 로 굽던 판은 땅을 뚫고 아래 반구가 열려 벽이 밝았음
    //  -> 맞은 면이 진짜 유리 / 물이면 지나감 (네 번까지)
    float3 o = p; Hit h; Surf s; bool open = false;
    for (int pass = 0; ; pass++) {
      h = I.intersect(ray(o, d, 0.0f, 2e5f), accel, 0x0Bu);
      if (h.type == intersection_type::none) { open = true; break; }
      s = surface(S, h, o, d, h.distance * 0.01f, float2(-1));
      if (!(s.flags & (F_GLASS | F_WATER)) || pass >= 3) break;
      o = s.p + d * 0.01f;
    }
    if (open) { for (int a = 0; a < 6; a++) cv[a] += wv[a]; continue; }
    bool dbl = (s.flags & (F_DOUBLE | F_LEAF)) != 0;
    InstData ins = insts[h.instance_id]; SubMesh sm = subs[ins.subBase + h.geometry_id]; uint base = sm.indexOffset + h.primitive_id * 3;
    float4x3 M = h.object_to_world_transform;
    float3 p0 = M * float4(float3(pos[indices[base] + sm.vertexBase]), 1), p1 = M * float4(float3(pos[indices[base + 1] + sm.vertexBase]), 1), p2 = M * float4(float3(pos[indices[base + 2] + sm.vertexBase]), 1);
    float3 ng = cross(p1 - p0, p2 - p0); if (determinant(float3x3(M[0], M[1], M[2])) < 0) ng = -ng;
    float3 nf = normalize(ng); if (dot(nf, d) > 0) nf = -nf;   // 광선 쪽 (보이는 쪽) 법선
    if (!dbl && dot(ng, d) > 0 && h.distance < 3.0f) back += 1;   // 가까운 뒷면 = 물체 속
    float3 ab = s.base * (1 - s.metal);
    alb += ab; nh += 1;
    bool upF = nf.y > 0.5f;   // 12-05: 위를 보는 가린 면 (땅 / 지붕: 수평 해 조도) 과 세운 / 아래 보는 면 (벽 / 잎 밑: 해를 덜 받음) 을 나눔 — 길 위쪽 가린 면을 땅처럼 셈해 열린 길 되비침이 6 배였음
    for (int a = 0; a < 6; a++) { if (upF) ca[a] += wv[a] * luminance(ab); else cs[a] += wv[a] * luminance(ab) * saturate(1.0f + 2.0f * nf.y); co[a] += wv[a]; }
    if (s.flags & F_LEAF) { float lt = luminance(s.base * float3(1.1f, 1.15f, 0.6f)); for (int a = 0; a < 6; a++) ct[a] += wv[a] * lt; }   /* 12-05: 가린 면이 잎이면 뒤쪽 빛이 비쳐 옴 (경로 추적 lobe 와 같은 투과색). 밑에서 본 수관이 밝음 */   // 아래 보는 면은 0 쪽으로   // 축 반구 안 가린 면 알베도 (코사인 가중): 벽 앞 칸은 벽 자신도 맞으므로 구 전체 평균은 벽에 되비침을 크게 셈
  }
  float bf = back / float(N);
  float valid = saturate(1 - (bf - 0.08f) / 0.17f);
  float c[6]; for (int a = 0; a < 6; a++) c[a] = cw[a] > 0 ? cv[a] / cw[a] : 1;
  auto q = [](float x) { return uchar(saturate(x) * 255 + 0.5f); };
  outV[i] = uchar4(q(c[0]), q(c[1]), q(c[2]), q(c[3]));
  float oa[6], os[6]; for (int a = 0; a < 6; a++) { oa[a] = co[a] > 0 ? ca[a] / co[a] : 0.15f; os[a] = co[a] > 0 ? cs[a] / co[a] : 0.0f; }
  outV2[i] = uchar4(q(c[4]), q(c[5]), q(oa[4] * 2), q(oa[5] * 2));   // 알베도 x 2 (0..0.5)
  outV3[i] = uchar4(q(oa[0] * 2), q(oa[1] * 2), q(oa[2] * 2), q(oa[3] * 2));
  outV4[i] = uchar4(q(os[0] * 2), q(os[1] * 2), q(os[2] * 2), q(os[3] * 2));
  float tUp = co[2] > 0 ? ct[2] / co[2] : 0, tSide = (co[0] + co[1] + co[4] + co[5]) > 0 ? (ct[0] + ct[1] + ct[4] + ct[5]) / (co[0] + co[1] + co[4] + co[5]) : 0;
  outV5[i] = uchar4(q(os[4] * 2), q(os[5] * 2), q(tUp * 2), q(tSide * 2));   // zw = 위 / 옆 가린 면의 잎 투과 알베도 x 2 (12-05)
  float3 a = nh > 0 ? alb / nh : float3(0.15f);
  outA[i] = uchar4(q(a.x), q(a.y), q(a.z), q(valid));
}
