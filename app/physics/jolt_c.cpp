// 12-06 Jolt Physics C 다리 (jolt_c.h). Jolt 5.7.0 (MIT, Jorrit Rouwe, third_party/jolt/LICENSE)
#include "jolt_c.h"
#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemSingleThreaded.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/StreamWrapper.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/Shape/ScaledShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/ShapeFilter.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyFilter.h>
#include <Jolt/Physics/Character/CharacterVirtual.h>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <unordered_set>
#include <unordered_map>

using namespace JPH;

namespace {
namespace Layers { constexpr ObjectLayer NON_MOVING = 0, MOVING = 1, NUM = 2; }
namespace BPL { constexpr BroadPhaseLayer NON_MOVING(0), MOVING(1); constexpr uint NUM = 2; }

struct OLPair final : ObjectLayerPairFilter {
  bool ShouldCollide(ObjectLayer a, ObjectLayer b) const override { return a == Layers::MOVING || b == Layers::MOVING; }
};
struct BPInterface final : BroadPhaseLayerInterface {
  uint GetNumBroadPhaseLayers() const override { return BPL::NUM; }
  BroadPhaseLayer GetBroadPhaseLayer(ObjectLayer l) const override { return l == Layers::NON_MOVING ? BPL::NON_MOVING : BPL::MOVING; }
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
  const char *GetBroadPhaseLayerName(BroadPhaseLayer l) const override { return l == BPL::NON_MOVING ? "static" : "moving"; }
#endif
};
struct OVBP final : ObjectVsBroadPhaseLayerFilter {
  bool ShouldCollide(ObjectLayer l, BroadPhaseLayer b) const override { return l == Layers::NON_MOVING ? b == BPL::MOVING : true; }
};

bool gInit = false;
void globalInit() {
  if (gInit) return;
  RegisterDefaultAllocator();
  Factory::sInstance = new Factory();
  RegisterTypes();
  gInit = true;
}
// 캠퍼스 메시는 면 방향이 섞여 있음 (렌더는 양면) -> 시뮬 충돌도 양면 (Jolt 기본은 뒷면 무시: 일부 판석 / 타일에서 물체가 빠졌음)
void collideTwoSided(const Body &b1, const Body &b2, Mat44Arg t1, Mat44Arg t2, CollideShapeSettings &s, CollideShapeCollector &c, const ShapeFilter &f) {
  s.mBackFaceMode = EBackFaceMode::CollideWithBackFaces;
  PhysicsSystem::sDefaultSimCollideBodyVsBody(b1, b2, t1, t2, s, c, f);
}
const uint32_t kCacheMagic = 0x4850434a;   // "JCPH"
const uint32_t kCacheVersion = 1;
}

struct JPWorld {
  BPInterface bpi; OVBP ovbp; OLPair olp;
  PhysicsSystem phys;
  TempAllocatorImpl *temp = nullptr;
  JobSystem *jobs = nullptr;
  std::vector<RefConst<Shape>> shapes;          // 실제 Jolt 형상
  std::vector<std::vector<int>> handles;        // 손잡이 -> 형상 번호들 (큰 메시는 여럿)
  std::vector<BodyID> pendingStatic;
  Ref<CharacterVirtual> ch;
  std::string err;
  int dyn = 0;
};

static inline Vec3 v3(const float *p) { return Vec3(p[0], p[1], p[2]); }
static inline Quat q4(const float *q) { Quat r(q[0], q[1], q[2], q[3]); return r.IsNormalized(1e-3f) ? r.Normalized() : Quat::sIdentity(); }

extern "C" {

JPWorld *jp_create(int maxBodies, int threads) {
  globalInit();
  auto *w = new JPWorld();
  w->temp = new TempAllocatorImpl(16 << 20);
  if (threads <= 0) w->jobs = new JobSystemSingleThreaded(cMaxPhysicsJobs);
  else w->jobs = new JobSystemThreadPool(cMaxPhysicsJobs, cMaxPhysicsBarriers, threads);
  w->phys.Init((uint)std::max(maxBodies, 1024), 0, 65536, 10240, w->bpi, w->ovbp, w->olp);
  w->phys.SetGravity(Vec3(0, -9.81f, 0));
  w->phys.SetSimCollideBodyVsBody(collideTwoSided);
  return w;
}

void jp_destroy(JPWorld *w) {
  if (!w) return;
  w->ch = nullptr;
  BodyInterface &bi = w->phys.GetBodyInterface();
  BodyIDVector ids; w->phys.GetBodies(ids);
  if (!ids.empty()) { bi.RemoveBodies(ids.data(), (int)ids.size()); bi.DestroyBodies(ids.data(), (int)ids.size()); }
  w->shapes.clear(); w->handles.clear();
  delete w->jobs; delete w->temp;
  delete w;
}

const char *jp_last_error(JPWorld *w) { return w ? w->err.c_str() : ""; }

// 큰 메시: 실패하면 (부분 형상 ID 비트 모자람 등) 삼각형 중심을 가장 긴 축 가운데로 나눠 둘로 (재귀)
static void buildMesh(JPWorld *w, const float *pos, const uint32_t *tri, std::vector<int> &ids, std::vector<int> &out, int depth) {
  if (ids.empty()) return;
  if (ids.size() <= (1u << 20) || depth > 12) {
    VertexList V; IndexedTriangleList T; T.reserve(ids.size());
    std::vector<int> remap; remap.reserve(ids.size() * 3);
    std::unordered_map<uint32_t, uint32_t> m; m.reserve(ids.size() * 2);
    for (int t : ids) {
      uint32_t k[3];
      for (int j = 0; j < 3; j++) {
        uint32_t v = tri[t * 3 + j];
        auto it = m.find(v);
        if (it == m.end()) { uint32_t n = (uint32_t)V.size(); m.emplace(v, n); V.push_back(Float3(pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2])); k[j] = n; } else k[j] = it->second;
      }
      T.push_back(IndexedTriangle(k[0], k[1], k[2], 0));
    }
    MeshShapeSettings s(std::move(V), std::move(T));
    auto r = s.Create();
    if (!r.HasError()) { out.push_back((int)w->shapes.size()); w->shapes.push_back(r.Get()); return; }
    std::string e = r.GetError().c_str();
    if (e.find("Need triangles") != std::string::npos) return;   // 다 퇴화 삼각형
    if (ids.size() < 64) { w->err = e; return; }
  }
  // 나누기
  float lo[3] = {1e30f, 1e30f, 1e30f}, hi[3] = {-1e30f, -1e30f, -1e30f};
  auto cen = [&](int t, int a) { return (pos[tri[t * 3] * 3 + a] + pos[tri[t * 3 + 1] * 3 + a] + pos[tri[t * 3 + 2] * 3 + a]) / 3; };
  for (int t : ids) for (int a = 0; a < 3; a++) { float c = cen(t, a); lo[a] = std::min(lo[a], c); hi[a] = std::max(hi[a], c); }
  int ax = 0; for (int a = 1; a < 3; a++) if (hi[a] - lo[a] > hi[ax] - lo[ax]) ax = a;
  size_t mid = ids.size() / 2;
  std::nth_element(ids.begin(), ids.begin() + mid, ids.end(), [&](int x, int y) { return cen(x, ax) < cen(y, ax); });
  std::vector<int> A(ids.begin(), ids.begin() + mid), B(ids.begin() + mid, ids.end());
  std::vector<int>().swap(ids);
  buildMesh(w, pos, tri, A, out, depth + 1);
  buildMesh(w, pos, tri, B, out, depth + 1);
}

int jp_shape_mesh(JPWorld *w, const float *pos, int nVerts, const uint32_t *tris, int nTris) {
  if (nTris <= 0 || nVerts <= 0) { w->handles.push_back({}); return (int)w->handles.size() - 1; }
  std::vector<int> ids(nTris); for (int i = 0; i < nTris; i++) ids[i] = i;
  std::vector<int> out;
  buildMesh(w, pos, tris, ids, out, 0);
  w->handles.push_back(out);   /* 비어도 손잡이는 만듦 (형상 표 차례 = 부른 차례, 구운 형상과 맞춤) */
  return (int)w->handles.size() - 1;
}

int jp_shape_hull(JPWorld *w, const float *pts, int n) {
  if (n < 4) return -1;
  Array<Vec3> P;
  if (n <= 512) { for (int i = 0; i < n; i++) P.push_back(Vec3(pts[i * 3], pts[i * 3 + 1], pts[i * 3 + 2])); }
  else {   // 점이 많으면 방향 162 개의 끝점만 (볼록 껍질은 그대로에 가까움)
    std::unordered_set<int> keep;
    const int K = 162; const float ga = 3.14159265f * (3 - std::sqrt(5.0f));
    for (int k = 0; k < K; k++) {
      float y = 1 - 2 * (k + 0.5f) / K, r = std::sqrt(std::max(0.f, 1 - y * y)), a = ga * k;
      float d[3] = {r * std::cos(a), y, r * std::sin(a)}; int best = 0; float bv = -1e30f;
      for (int i = 0; i < n; i++) { float v = pts[i * 3] * d[0] + pts[i * 3 + 1] * d[1] + pts[i * 3 + 2] * d[2]; if (v > bv) { bv = v; best = i; } }
      keep.insert(best);
    }
    for (int i : keep) P.push_back(Vec3(pts[i * 3], pts[i * 3 + 1], pts[i * 3 + 2]));
  }
  ConvexHullShapeSettings s(P, 0.02f);
  auto r = s.Create();
  if (r.HasError()) { w->err = r.GetError().c_str(); return -1; }
  w->shapes.push_back(r.Get()); w->handles.push_back({(int)w->shapes.size() - 1});
  return (int)w->handles.size() - 1;
}

int jp_shape_box(JPWorld *w, float hx, float hy, float hz) {
  float cr = std::min(0.02f, std::min(hx, std::min(hy, hz)) * 0.5f);
  w->shapes.push_back(new BoxShape(Vec3(hx, hy, hz), cr)); w->handles.push_back({(int)w->shapes.size() - 1});
  return (int)w->handles.size() - 1;
}

int jp_shape_count(JPWorld *w) { return (int)w->handles.size(); }

size_t jp_shapes_bytes(JPWorld *w) {
  size_t b = 0; for (auto &s : w->shapes) b += s->GetStats().mSizeBytes; return b;
}

int jp_shapes_save(JPWorld *w, const char *path, const char *key) {
  std::string tmp = std::string(path) + ".tmp";
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    if (!f) { w->err = "열 수 없음"; return 0; }
    StreamOutWrapper o(f);
    uint32_t klen = (uint32_t)strlen(key);
    o.Write(kCacheMagic); o.Write(kCacheVersion); o.Write(klen); o.WriteBytes(key, klen);
    uint32_t ns = (uint32_t)w->shapes.size(); o.Write(ns);
    Shape::ShapeToIDMap sm; Shape::MaterialToIDMap mm;
    for (auto &s : w->shapes) s->SaveWithChildren(o, sm, mm);
    uint32_t nh = (uint32_t)w->handles.size(); o.Write(nh);
    for (auto &h : w->handles) { uint32_t c = (uint32_t)h.size(); o.Write(c); for (int i : h) { uint32_t x = (uint32_t)i; o.Write(x); } }
    if (o.IsFailed()) { w->err = "쓰기 실패"; return 0; }
  }
  return std::rename(tmp.c_str(), path) == 0 ? 1 : 0;
}

int jp_shapes_load(JPWorld *w, const char *path, const char *key) {
  std::ifstream f(path, std::ios::binary);
  if (!f) return -1;
  StreamInWrapper in(f);
  uint32_t mg = 0, ver = 0, klen = 0; in.Read(mg); in.Read(ver); in.Read(klen);
  if (in.IsFailed() || mg != kCacheMagic || ver != kCacheVersion || klen > 4096) return -1;
  std::string k(klen, '\0'); in.ReadBytes(k.data(), klen);
  if (k != key) return -1;
  uint32_t ns = 0; in.Read(ns);
  size_t base = w->shapes.size(), hbase = w->handles.size();
  Shape::IDToShapeMap sm; Shape::IDToMaterialMap mm;
  for (uint32_t i = 0; i < ns; i++) {
    auto r = Shape::sRestoreWithChildren(in, sm, mm);
    if (r.HasError() || in.IsFailed()) { w->err = r.HasError() ? r.GetError().c_str() : "읽기 실패"; w->shapes.resize(base); return -1; }
    w->shapes.push_back(r.Get());
  }
  uint32_t nh = 0; in.Read(nh);
  for (uint32_t i = 0; i < nh && !in.IsFailed(); i++) {
    uint32_t c = 0; in.Read(c); std::vector<int> h(c);
    for (uint32_t j = 0; j < c; j++) { uint32_t x = 0; in.Read(x); h[j] = (int)(base + x); }
    w->handles.push_back(h);
  }
  if (in.IsFailed()) { w->shapes.resize(base); w->handles.resize(hbase); w->err = "읽기 실패 (손잡이)"; return -1; }
  return (int)nh;
}

int jp_static_add(JPWorld *w, int shape, const float pos[3], const float quat[4], const float scale[3], uint64_t user) {
  if (shape < 0 || shape >= (int)w->handles.size()) return 0;
  BodyInterface &bi = w->phys.GetBodyInterfaceNoLock();
  Vec3 s = v3(scale); bool unit = s.IsClose(Vec3::sReplicate(1), 1e-8f);
  int n = 0;
  for (int si : w->handles[shape]) {
    RefConst<Shape> sh = w->shapes[si];
    if (!unit) sh = new ScaledShape(sh, s);
    BodyCreationSettings bs(sh, RVec3(v3(pos)), q4(quat), EMotionType::Static, Layers::NON_MOVING);
    bs.mUserData = user;
    Body *b = bi.CreateBody(bs);
    if (!b) { w->err = "몸체 수 한도"; break; }
    w->pendingStatic.push_back(b->GetID()); n++;
  }
  return n;
}

void jp_static_flush(JPWorld *w) {
  if (w->pendingStatic.empty()) return;
  BodyInterface &bi = w->phys.GetBodyInterfaceNoLock();
  auto st = bi.AddBodiesPrepare(w->pendingStatic.data(), (int)w->pendingStatic.size());
  bi.AddBodiesFinalize(w->pendingStatic.data(), (int)w->pendingStatic.size(), st, EActivation::DontActivate);
  w->pendingStatic.clear();
  w->phys.OptimizeBroadPhase();
}

uint32_t jp_dynamic_add(JPWorld *w, int shape, const float pos[3], const float quat[4], float mass, float friction, float restitution, uint64_t user) {
  if (shape < 0 || shape >= (int)w->handles.size() || w->handles[shape].empty()) return 0xffffffffu;
  BodyCreationSettings bs(w->shapes[w->handles[shape][0]], RVec3(v3(pos)), q4(quat), EMotionType::Dynamic, Layers::MOVING);
  bs.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
  bs.mMassPropertiesOverride.mMass = mass;
  bs.mFriction = friction; bs.mRestitution = restitution; bs.mUserData = user;
  bs.mAllowSleeping = true;
  bs.mMotionQuality = EMotionQuality::LinearCast;   /* 얇은 판 / 다리를 빠르게 지나치지 않게 (연속 충돌) */
  BodyID id = w->phys.GetBodyInterface().CreateAndAddBody(bs, EActivation::Activate);
  if (id.IsInvalid()) return 0xffffffffu;
  w->dyn++;
  return id.GetIndexAndSequenceNumber();
}

void jp_body_get(JPWorld *w, uint32_t id, float pos[3], float quat[4]) {
  RVec3 p; Quat q; w->phys.GetBodyInterface().GetPositionAndRotation(BodyID(id), p, q);
  pos[0] = (float)p.GetX(); pos[1] = (float)p.GetY(); pos[2] = (float)p.GetZ();
  quat[0] = q.GetX(); quat[1] = q.GetY(); quat[2] = q.GetZ(); quat[3] = q.GetW();
}

void jp_body_set(JPWorld *w, uint32_t id, const float pos[3], const float quat[4]) {
  BodyInterface &bi = w->phys.GetBodyInterface();
  bi.SetPositionAndRotation(BodyID(id), RVec3(v3(pos)), q4(quat), EActivation::Activate);
  bi.SetLinearAndAngularVelocity(BodyID(id), Vec3::sZero(), Vec3::sZero());
}

void jp_body_impulse(JPWorld *w, uint32_t id, const float imp[3]) { w->phys.GetBodyInterface().AddImpulse(BodyID(id), v3(imp)); }
int jp_body_active(JPWorld *w, uint32_t id) { return w->phys.GetBodyInterface().IsActive(BodyID(id)) ? 1 : 0; }
int jp_body_count(JPWorld *w) { return (int)w->phys.GetNumBodies(); }

void jp_step(JPWorld *w, float dt) {
  if (w->dyn > 0 || w->ch) w->phys.Update(dt, 1, w->temp, w->jobs);
}

int jp_raycast(JPWorld *w, const float o[3], const float dir[3], float maxDist, float *dist, uint64_t *user) {
  RRayCast ray{RVec3(v3(o)), v3(dir).Normalized() * maxDist};
  RayCastResult hit;
  IgnoreSingleBodyFilter self(w->ch ? w->ch->GetInnerBodyID() : BodyID());
  if (!w->phys.GetNarrowPhaseQuery().CastRay(ray, hit, {}, {}, self)) return 0;
  if (dist) *dist = hit.mFraction * maxDist;
  if (user) *user = w->phys.GetBodyInterface().GetUserData(hit.mBodyID);
  return 1;
}

void jp_char_create(JPWorld *w, float radius, float height, const float foot[3], float maxSlopeDeg, float stepUp, float mass, float strength) {
  float half = std::max(0.01f, (height - 2 * radius) * 0.5f);
  RefConst<Shape> caps = RotatedTranslatedShapeSettings(Vec3(0, half + radius, 0), Quat::sIdentity(), new CapsuleShape(half, radius)).Create().Get();
  CharacterVirtualSettings s;
  s.mShape = caps;
  s.mMaxSlopeAngle = DegreesToRadians(maxSlopeDeg);
  s.mSupportingVolume = Plane(Vec3::sAxisY(), -radius);   // 아래 반구로 닿는 면만 받침
  s.mMass = mass; s.mMaxStrength = strength;
  s.mCharacterPadding = 0.02f; s.mPenetrationRecoverySpeed = 1.0f; s.mPredictiveContactDistance = 0.1f;
  s.mEnhancedInternalEdgeRemoval = true;   // 타일 / 조각 땅의 안쪽 모서리에 걸리지 않게
  s.mInnerBodyShape = caps; s.mInnerBodyLayer = Layers::MOVING;   // 동적 몸체가 캐릭터에 부딪힘
  w->ch = new CharacterVirtual(&s, RVec3(v3(foot)), Quat::sIdentity(), 0, &w->phys);
  (void)stepUp;
}

void jp_char_set(JPWorld *w, const float foot[3]) {
  if (!w->ch) return;
  w->ch->SetPosition(RVec3(v3(foot))); w->ch->SetLinearVelocity(Vec3::sZero());
  w->ch->RefreshContacts(w->phys.GetDefaultBroadPhaseLayerFilter(Layers::MOVING), w->phys.GetDefaultLayerFilter(Layers::MOVING), {}, {}, *w->temp);
}

int jp_char_step(JPWorld *w, float dt, float vx, float vz, float jumpV, float foot[3], float vel[3]) {
  CharacterVirtual *c = w->ch.GetPtr();
  if (!c) return 3;
  c->UpdateGroundVelocity();
  Vec3 up = Vec3::sAxisY(), g = w->phys.GetGravity();
  Vec3 cur = c->GetLinearVelocity(), curV = up * cur.Dot(up), gv = c->GetGroundVelocity();
  Vec3 nv;
  bool towardGround = (curV.GetY() - gv.GetY()) < 0.1f;
  if (c->GetGroundState() == CharacterBase::EGroundState::OnGround && towardGround) { nv = gv; if (jumpV > 0) nv += up * jumpV; }
  else nv = curV;
  nv += g * dt + Vec3(vx, 0, vz);
  c->SetLinearVelocity(nv);
  CharacterVirtual::ExtendedUpdateSettings eu;
  eu.mStickToFloorStepDown = Vec3(0, -0.5f, 0);
  eu.mWalkStairsStepUp = Vec3(0, 0.4f, 0);
  c->ExtendedUpdate(dt, g, eu, w->phys.GetDefaultBroadPhaseLayerFilter(Layers::MOVING), w->phys.GetDefaultLayerFilter(Layers::MOVING), {}, {}, *w->temp);
  RVec3 p = c->GetPosition(); Vec3 v = c->GetLinearVelocity();
  foot[0] = (float)p.GetX(); foot[1] = (float)p.GetY(); foot[2] = (float)p.GetZ();
  vel[0] = v.GetX(); vel[1] = v.GetY(); vel[2] = v.GetZ();
  switch (c->GetGroundState()) {
    case CharacterBase::EGroundState::OnGround: return 0;
    case CharacterBase::EGroundState::OnSteepGround: return 1;
    case CharacterBase::EGroundState::NotSupported: return 2;
    default: return 3;
  }
}

uint64_t jp_char_ground_user(JPWorld *w) {
  if (!w->ch || w->ch->GetGroundBodyID().IsInvalid()) return 0;
  return w->phys.GetBodyInterface().GetUserData(w->ch->GetGroundBodyID());
}

}  // extern "C"
