# 캠퍼스 땅 타일 읽기 (sites/310 live site/campus): 묶음마다 (cls, mat, 삼각형 N x 3 x 3)
import json, struct, numpy as np
D = '/Users/haechan/Downloads/CG/sites/310/live/site/campus'
def load(box=None):
    J = json.load(open(D + '/index.json')); out = []
    for t in J['tiles']:
        bx = t['box']
        if box and (bx[2] < box[0] or bx[0] > box[2] or bx[3] < box[1] or bx[1] > box[3]): continue
        b = open(D + '/' + t['id'], 'rb').read(); hl = struct.unpack('<I', b[:4])[0]
        H = json.loads(b[4:4 + hl]); b0 = 4 + hl
        for g in H['groups']:
            nv, ni, off = g['nv'], g['ni'], g['off']
            P = np.frombuffer(b, np.float32, nv * 3, b0 + off).reshape(-1, 3)
            I = np.frombuffer(b, np.uint32, ni, b0 + off + nv * 12) if ni else np.arange(nv)
            out.append((g['cls'], g['mat'], P[I.reshape(-1, 3)]))
    return out
