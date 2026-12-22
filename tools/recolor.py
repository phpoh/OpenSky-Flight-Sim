import sys, os, glob
import numpy as np
from PIL import Image

def recolor(path, out_path=None, strength=1.0):
    im = Image.open(path).convert('RGBA')
    a = np.asarray(im).astype(np.float32) / 255.0
    r, g, b, al = a[...,0], a[...,1], a[...,2], a[...,3]
    mx = np.maximum(np.maximum(r, g), b); mn = np.minimum(np.minimum(r, g), b)
    d = mx - mn
    v = mx
    s = np.where(mx > 1e-5, d / np.maximum(mx, 1e-5), 0.0)
    # hue in [0,1)
    h = np.zeros_like(mx)
    m = d > 1e-5
    rm = m & (mx == r); gm = m & (mx == g) & ~rm; bm = m & ~rm & ~gm
    h[rm] = ((g[rm] - b[rm]) / d[rm]) % 6.0
    h[gm] = (b[gm] - r[gm]) / d[gm] + 2.0
    h[bm] = (r[bm] - g[bm]) / d[bm] + 4.0
    h = h / 6.0
    # warm tan/brown range: hue 0.02..0.135, moderate saturation -> desaturate toward cool-neutral grey
    warm = (h > 0.015) & (h < 0.14) & (s > 0.06) & (s < 0.72)
    w = np.where(warm, strength, 0.0)
    target_s = s * (1.0 - w) + s * 0.10 * w
    # slight cool shift & value lift for dark panels
    target_v = v * (1.0 + 0.04 * w)
    # rebuild rgb from hsv (keep hue, new s, v)
    c = target_v * target_s
    hp = h * 6.0
    x = c * (1.0 - np.abs(hp % 2.0 - 1.0))
    z = np.zeros_like(h)
    rr = np.zeros_like(h); gg = np.zeros_like(h); bb = np.zeros_like(h)
    i = np.floor(hp).astype(int) % 6
    for k, (cr, cg, cb) in enumerate([(c,x,z),(x,c,z),(z,c,x),(z,x,c),(x,z,c),(c,z,x)]):
        mk = i == k
        rr[mk] = cr[mk]; gg[mk] = cg[mk]; bb[mk] = cb[mk]
    m2 = target_v - c
    rr += m2; gg += m2; bb += m2
    out = np.stack([rr, gg, bb, al], axis=-1)
    out = np.clip(out * 255.0 + 0.5, 0, 255).astype(np.uint8)
    res = Image.fromarray(out, 'RGBA')
    if out_path:
        res.save(out_path)
    return res

if __name__ == '__main__':
    d = sys.argv[1]
    targets = ['fd1.png','fd2.png','flightdeck01.png','flightdeck.png','APpanel_1.png','APpanel.png','OHpanel.png','OHpanel_2.png','ForwardLeftPanel.png','SideWall_1.png','TopSidePanel.png','MidSidePanel.png','MidSidePanel_Base.png','Trim.png','Glareshield_Btns.png','gear-ctl.png','EFISctl.png','atc-wx.png','audio-pnl.png','seat.png','lettering.png']
    if len(sys.argv) > 2 and sys.argv[2] == 'preview':
        sheet = Image.new('RGB',(1640,840),(40,40,40))
        xs=ys=0
        for n in targets[:12]:
            p = os.path.join(d, n)
            if not os.path.exists(p): continue
            r = recolor(p)
            bg = Image.new('RGBA', r.size, (60,60,60,255)); bg.alpha_composite(r)
            t = bg.convert('RGB'); t.thumbnail((400,260))
            if xs + t.width > 1640: xs = 0; ys += 270
            sheet.paste(t,(xs,ys)); xs += t.width+6
        sheet.save('/private/tmp/opencode/recolor_preview.png')
        print('preview saved')
    else:
        for n in targets:
            p = os.path.join(d, n)
            if os.path.exists(p):
                recolor(p, p)
                print('recolored', n)
