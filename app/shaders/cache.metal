// 세계 공간 해시 빛 캐시 (SHaRC 계열, NVIDIA 2023 의 생각을 따름): 칸 = 위치 양자화 (카메라 거리에 따라 커짐) + 법선 6 방향.
// 값 = 간접 조도 (해 직접광 뺌) 의 합 / 표본 수. 갱신 패스가 쌓고, 본 렌더의 둘째 표면이 읽음.
struct CacheEntry { atomic_uint check; atomic_uint n; atomic_float r; atomic_float g; atomic_float b; atomic_uint frame; };
#define CACHE_BITS 22u
#define CACHE_MASK ((1u << CACHE_BITS) - 1u)

inline uint3 cacheCell(float3 p, float3 n, float3 cam, thread uint &lvlOut) {
  float d = length(p - cam);
  float lv = clamp(floor(log2(max(d * 0.025f, 0.125f) / 0.125f)), 0.0f, 6.0f);   // 칸 0.125 m x 2^lv (거리 40 m 에서 약 1 m)
  float sz = 0.125f * exp2(lv); lvlOut = uint(lv);
  int3 q = int3(floor(p / sz));
  return uint3(q + int3(1 << 20));
}
inline uint normBucket(float3 n) { float3 a = abs(n); return a.x > a.y && a.x > a.z ? (n.x > 0 ? 0u : 1u) : a.y > a.z ? (n.y > 0 ? 2u : 3u) : (n.z > 0 ? 4u : 5u); }
inline uint2 cacheKey(float3 p, float3 n, float3 cam) {
  uint lv; uint3 c = cacheCell(p, n, cam, lv); uint nb = normBucket(n);
  uint h1 = pcg(c.x ^ pcg(c.y ^ pcg(c.z ^ pcg(lv * 8u + nb))));
  uint h2 = pcg(h1 ^ 0x9E3779B9u ^ (c.x * 31u + c.y * 17u + c.z * 7u + lv * 3u + nb)) | 1u;
  return uint2(h1 & CACHE_MASK, h2);
}
inline float3 cacheQuery(device CacheEntry *C, float3 p, float3 n, float3 cam, thread bool &found) {
  uint2 k = cacheKey(p, n, cam); found = false;
  for (uint i = 0; i < 6; i++) {
    uint idx = (k.x + i) & CACHE_MASK; uint c = atomic_load_explicit(&C[idx].check, memory_order_relaxed);
    if (c == k.y) { uint nn = atomic_load_explicit(&C[idx].n, memory_order_relaxed); if (nn == 0) return 0;
      found = true; return float3(atomic_load_explicit(&C[idx].r, memory_order_relaxed), atomic_load_explicit(&C[idx].g, memory_order_relaxed), atomic_load_explicit(&C[idx].b, memory_order_relaxed)) / float(nn); }
    if (c == 0) return 0;
  }
  return 0;
}
inline void cacheAdd(device CacheEntry *C, float3 p, float3 n, float3 cam, float3 E, uint frame) {
  uint2 k = cacheKey(p, n, cam);
  for (uint i = 0; i < 6; i++) {
    uint idx = (k.x + i) & CACHE_MASK; uint expect = 0;
    bool won = atomic_compare_exchange_weak_explicit(&C[idx].check, &expect, k.y, memory_order_relaxed, memory_order_relaxed);
    if (won || expect == k.y) {
      atomic_fetch_add_explicit(&C[idx].r, E.x, memory_order_relaxed); atomic_fetch_add_explicit(&C[idx].g, E.y, memory_order_relaxed); atomic_fetch_add_explicit(&C[idx].b, E.z, memory_order_relaxed);
      atomic_fetch_add_explicit(&C[idx].n, 1u, memory_order_relaxed); atomic_store_explicit(&C[idx].frame, frame, memory_order_relaxed); return;
    }
  }
}
// 정리: 표본 수가 상한을 넘으면 비율대로 줄임 (이동 평균), 120 프레임 안 쓰인 칸은 비움
kernel void cacheResolve(device CacheEntry *C [[buffer(0)]], constant uint &frame [[buffer(1)]], uint i0 [[thread_position_in_grid]]) {
  uint i = i0 * 4u + (frame & 3u);   // 프레임마다 표의 1/4 만
  if (i > CACHE_MASK) return;
  uint c = atomic_load_explicit(&C[i].check, memory_order_relaxed); if (c == 0) return;
  uint f = atomic_load_explicit(&C[i].frame, memory_order_relaxed);
  if (frame - f > 240u) { atomic_store_explicit(&C[i].check, 0u, memory_order_relaxed); atomic_store_explicit(&C[i].n, 0u, memory_order_relaxed);
    atomic_store_explicit(&C[i].r, 0.0f, memory_order_relaxed); atomic_store_explicit(&C[i].g, 0.0f, memory_order_relaxed); atomic_store_explicit(&C[i].b, 0.0f, memory_order_relaxed); return; }
  uint n = atomic_load_explicit(&C[i].n, memory_order_relaxed);
  const uint NMAX = 48u;
  if (n > NMAX) { float s = float(NMAX) / float(n);
    atomic_store_explicit(&C[i].r, atomic_load_explicit(&C[i].r, memory_order_relaxed) * s, memory_order_relaxed);
    atomic_store_explicit(&C[i].g, atomic_load_explicit(&C[i].g, memory_order_relaxed) * s, memory_order_relaxed);
    atomic_store_explicit(&C[i].b, atomic_load_explicit(&C[i].b, memory_order_relaxed) * s, memory_order_relaxed);
    atomic_store_explicit(&C[i].n, NMAX, memory_order_relaxed); }
}
