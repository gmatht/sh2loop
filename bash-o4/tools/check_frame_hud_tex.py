#!/usr/bin/env python3
import sys

def load_ppm(path):
    with open(path, 'rb') as f:
        hdr = f.readline()
        parts = hdr.split()
        if len(parts) == 4:
            w, h = int(parts[1]), int(parts[2])
        else:
            w, h = map(int, f.readline().split())
            f.readline()
        data = f.read()
    return w, h, data

def px(data, w, x, y):
    i = (y * w + x) * 3
    return tuple(data[i:i + 3])

def near(c, t, tol=35):
    return abs(c[0]-t[0]) <= tol and abs(c[1]-t[1]) <= tol and abs(c[2]-t[2]) <= tol

def check(path):
    w, h, data = load_ppm(path)
    # HUD text is drawn in fixed colour bands (score yellow, HP green, ART blue,
    # FPS/labels grey, LIC orange). Count pixels that match those HUD colours in
    # the HUD rows (top status row ~6-14% from top, bottom instruction row ~90-99%).
    hud_colors = [
        (242, 217, 76),   # SCORE / score digits
        (89, 229, 102),   # HP
        (153, 191, 242),  # ART
        (178, 178, 178),  # FPS label
        (140, 242, 242),  # W
        (115, 217, 217),  # A
        (242, 153, 76),   # LIC
        (217, 217, 217),  # instructions
    ]
    hud_hits = 0
    for y in list(range(int(h*0.04), int(h*0.16))) + list(range(int(h*0.88), int(h*0.99))):
        for x in range(0, w):
            p = px(data, w, x, y)
            for t in hud_colors:
                if near(p, t):
                    hud_hits += 1
                    break
    hud_ok = hud_hits > 40

    vertical_only = []
    best = None
    for y0 in range(h // 4, 3 * h // 4, 10):
        for x0 in range(w // 6, 5 * w // 6, 10):
            uniq = set()
            dxchg = 0
            dychg = 0
            for y in range(y0, min(y0 + 40, h - 1)):
                for x in range(x0, min(x0 + 40, w - 1)):
                    p = px(data, w, x, y)
                    uniq.add(p)
                    if p != px(data, w, x + 1, y):
                        dxchg += 1
                    if p != px(data, w, x, y + 1):
                        dychg += 1
            if len(uniq) >= 10 and dxchg > 50 and dychg == 0:
                vertical_only.append((x0, y0, len(uniq), dxchg, dychg))
            if best is None or (len(uniq), dychg) > (best[0], best[2]):
                best = (len(uniq), dxchg, dychg, x0, y0)

    tex_ok = best is not None and best[0] >= 20 and best[1] > 20 and best[2] > 20
    ok = hud_ok and tex_ok and not vertical_only
    print(f'{path}: hud_colour_hits={hud_hits} hud_ok={hud_ok}')
    print(f'  best_patch uniq={best[0]} dxchg={best[1]} dychg={best[2]} at x={best[3]} y={best[4]} tex_ok={tex_ok}')
    print(f'  vertical_only_textured_patches={len(vertical_only)}')
    for v in vertical_only[:5]:
        print(f'    {v}')
    print(f'  RESULT={"PASS" if ok else "FAIL"}')
    return 0 if ok else 1

if __name__ == '__main__':
    sys.exit(check(sys.argv[1]))
