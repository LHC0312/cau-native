# 포장 / 차도 / 광장 묶음 가장자리 꼭짓점이 안쪽 이웃보다 0.4 m 넘게 낮은 것 (가장자리가 벽 밑 땅을 집어 이빨처럼 꺼짐) 세기
import sys, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import tiles, numpy as np, collections
G = tiles.load()
flat = {'paving', 'road', 'plaza', 'drive'}
cnt = collections.Counter(); where = []
for cls, mat, T in G:
    if cls not in flat: continue
    K = np.round(T[:, :, [0, 2]] * 100).astype(np.int64)
    ec = collections.Counter()
    for ti in range(len(T)):
        for e in range(3):
            a, b = tuple(K[ti, e]), tuple(K[ti, (e + 1) % 3]); ec[(min(a, b), max(a, b))] += 1
    bnd = set()
    for (a, b), c in ec.items():
        if c == 1: bnd.add(a); bnd.add(b)
    nb = collections.defaultdict(list); yv = {}
    for ti in range(len(T)):
        for k in range(3):
            key = tuple(K[ti, k]); yv[key] = T[ti, k, 1]
            for j in range(3):
                if j != k: nb[key].append(T[ti, j, 1])
    for key in bnd:
        y = yv[key]; hi = [h for h in nb[key] if h > y + 0.3]
        if hi and max(nb[key]) - y > 0.4: cnt[(cls, mat)] += 1; where.append((key[0] / 100, key[1] / 100, y, float(np.median(hi))))
print(cnt.most_common(20), len(where))
for w in where[:8]: print(np.round(w, 2).tolist())
