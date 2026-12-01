# 정밀 건물 (310 / 204 / 208 / 기숙사) 재질 값: sites/310 spec/params.json 의 잰 선형 알베도 (근거 k / src 그대로) → native/data/precise/mats.json
# 형상 원본: sites/310/live/site/v2/render_bin.txt (base64 float32 삼각형 목록) + render.json groups. 엔진이 직접 읽음.
import json, os
S = os.path.expanduser('~/Downloads/CG/sites/310/live/site')
P = json.load(open(S + '/spec/params.json')); groups = json.load(open(S + '/v2/render.json'))['groups']
mats = sorted(set(g['mat'] for g in groups)); out = {}
def walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k in mats and k not in out and isinstance(v, dict):
                a = v.get('albedo', v)
                if isinstance(a, dict) and isinstance(a.get('v'), list) and len(a['v']) == 3:
                    out[k] = dict(albedo=a['v'], k=a.get('k'), src=(a.get('src') or '')[:200])
                    for rk in ('rough', 'roughness'):
                        if isinstance(v.get(rk), dict) and isinstance(v[rk].get('v'), (int, float)): out[k]['rough'] = v[rk]['v']
            walk(v)
walk(P)
json.dump(dict(note='spec/params.json 에서 뽑은 정밀 재질 값 (선형 알베도). 없는 이름은 엔진 기본값 (가정)', mats=out, missing=[m for m in mats if m not in out]), open(os.path.expanduser('~/Downloads/CG/native/data/precise/mats.json'), 'w'), ensure_ascii=False, indent=1)
print(len(out), 'missing', [m for m in mats if m not in out])
