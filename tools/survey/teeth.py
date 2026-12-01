# 평평한 면 분류 (포장 / 차도 / 광장 ...) 의 "이빨": 둘레 삼각형이 모두 가파르고 이웃보다 0.25 m 넘게 낮은 꼭짓점 세기
import sys, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import tiles, numpy as np, collections
G = tiles.load()
flat = {'paving', 'road', 'plaza', 'drive', 'lawn', 'forest', 'planting'}
cnt = collections.Counter(); where = []
for cls, mat, T in G:
    if cls not in flat: continue
    n = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]); ny = np.abs(n[:, 1]) / (np.linalg.norm(n, axis=1) + 1e-12)
    steep = ny < 0.7
    inc = collections.defaultdict(list)
    for ti in range(len(T)):
        for k in range(3): inc[(round(T[ti, k, 0] * 100), round(T[ti, k, 2] * 100))].append((ti, k))
    for key, L in inc.items():
        if not all(steep[ti] for ti, _ in L): continue
        y = T[L[0][0], L[0][1], 1]
        others = [T[ti, j, 1] for ti, k in L for j in range(3) if j != k]
        if y < np.median(others) - 0.25: cnt[(cls, mat)] += 1; where.append((key[0] / 100, key[1] / 100))
print(cnt.most_common(20)); print(len(where))
w = np.array(where); print(np.round(w[np.random.default_rng(0).choice(len(w), min(10, len(w)), replace=False)], 1).tolist())
