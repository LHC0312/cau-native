/* 12-06 Jolt Physics (MIT, third_party/jolt) 를 Swift 에서 부르는 작은 C 다리.
   세계 하나 (JPWorld) 에 형상 표 (손잡이 = 번호), 정적 / 동적 몸체, 캐릭터 (CharacterVirtual) 하나.
   좌표: 미터, y 위 (엔진 세계 틀 그대로). 사원수 = x y z w. 몸체 번호 = Jolt BodyID (32 비트), 없음 = 0xffffffff */
#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct JPWorld JPWorld;

JPWorld *jp_create(int maxBodies, int threads);
void jp_destroy(JPWorld *w);
const char *jp_last_error(JPWorld *w);

/* 형상 손잡이 (몸체 여럿으로 나뉠 수 있음: 큰 메시는 공간으로 나눔) */
int jp_shape_mesh(JPWorld *w, const float *pos, int nVerts, const uint32_t *tris, int nTris);   /* 늘 손잡이를 돌려줌 (실패 / 빈 것이면 몸체 0 개) */
int jp_shape_hull(JPWorld *w, const float *pts, int n);
int jp_shape_box(JPWorld *w, float hx, float hy, float hz);
int jp_shape_count(JPWorld *w);
/* 형상 표 전체를 파일로 (열쇠 = 충돌 형상 내용 해시). 읽기: 열쇠가 다르거나 없으면 -1, 맞으면 손잡이 수 */
int jp_shapes_save(JPWorld *w, const char *path, const char *key);
int jp_shapes_load(JPWorld *w, const char *path, const char *key);
size_t jp_shapes_bytes(JPWorld *w);   /* 형상 메모리 어림 (Jolt GetStats) */

/* 정적 몸체: 모았다가 flush 에서 한 번에 넣고 넓은 단계 최적화 */
int jp_static_add(JPWorld *w, int shape, const float pos[3], const float quat[4], const float scale[3], uint64_t user);
void jp_static_flush(JPWorld *w);
/* 동적 몸체: 손잡이의 첫 형상 */
uint32_t jp_dynamic_add(JPWorld *w, int shape, const float pos[3], const float quat[4], float mass, float friction, float restitution, uint64_t user);
void jp_body_get(JPWorld *w, uint32_t id, float pos[3], float quat[4]);
void jp_body_set(JPWorld *w, uint32_t id, const float pos[3], const float quat[4]);   /* 순간 이동 + 속도 0 + 깨움 */
void jp_body_impulse(JPWorld *w, uint32_t id, const float imp[3]);
int jp_body_active(JPWorld *w, uint32_t id);
int jp_body_count(JPWorld *w);

void jp_step(JPWorld *w, float dt);
/* 광선: 맞으면 1, *dist = 거리, *user = 몸체 user (안정 ID) */
int jp_raycast(JPWorld *w, const float o[3], const float dir[3], float maxDist, float *dist, uint64_t *user);

/* 캐릭터: 발 = 캡슐 바닥. height = 전체 키 */
void jp_char_create(JPWorld *w, float radius, float height, const float foot[3], float maxSlopeDeg, float stepUp, float mass, float strength);
void jp_char_set(JPWorld *w, const float foot[3]);
/* 한 틱: 바라는 수평 속도 (vx, vz), jumpV > 0 이면 땅에 있을 때 뜀. 돌려줌: 0 땅 / 1 가파른 땅 / 2 받침 없음 / 3 공중 */
int jp_char_step(JPWorld *w, float dt, float vx, float vz, float jumpV, float foot[3], float vel[3]);
uint64_t jp_char_ground_user(JPWorld *w);

#ifdef __cplusplus
}
#endif
