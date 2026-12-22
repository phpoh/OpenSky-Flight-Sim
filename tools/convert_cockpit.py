#!/usr/bin/env python3
"""FlightGear 777 flightdeck (AC3D) -> Godot OBJ/MTL 转换器.
用法: python3 convert_cockpit.py <fg777/Models dir> <out dir> [--winding ac|flip] [--skip-screws] [--frame godot|raw]
"""
import sys, os, re, math, shutil, json
import numpy as np

WIND = "ac"
SKIP_SCREWS = False

# ---------- AC3D parser ----------
def parse_ac(path):
    mats = []
    objs = []
    with open(path, 'r', encoding='utf-8', errors='ignore') as f:
        lines = f.read().splitlines()
    i = 0
    n = len(lines)
    cur = None
    while i < n:
        l = lines[i].strip()
        if not l:
            i += 1; continue
        if l.startswith('MATERIAL'):
            # MATERIAL "name" rgb r g b  amb a a a  emis e e e  spec s s s  shi x  trans t
            name = l.split('"')[1] if '"' in l else l.split()[1]
            def nums(key, count):
                m = re.search(key + r'\s+((?:-?[\d.eE+-]+\s*){' + str(count) + r'})', l)
                return [float(x) for x in m.group(1).split()] if m else [0.0] * count
            mat = {
                'name': name,
                'rgb': nums('rgb', 3),
                'amb': nums('amb', 3),
                'emis': nums('emis', 3),
                'spec': nums('spec', 3),
                'shi': nums('shi', 1)[0],
                'trans': nums('trans', 1)[0],
            }
            mats.append(mat)
        elif l.startswith('OBJECT'):
            cur = {'name': '', 'loc': np.zeros(3), 'rot': None, 'tex': None, 'texrep': None, 'verts': [], 'surfs': [], 'kids': 0, 'depth': 0}
            objs.append(cur)
        elif cur is not None and l.startswith('name ') and not cur['name']:
            cur['name'] = l.split('"')[1] if '"' in l else l.split(None, 1)[1]
        elif cur is not None and l.startswith('loc '):
            cur['loc'] = np.array([float(x) for x in l.split()[1:4]])
        elif cur is not None and l.startswith('rot '):
            cur['rot'] = np.array([float(x) for x in l.split()[1:10]]).reshape(3, 3)
        elif cur is not None and l.startswith('texture ') and cur['tex'] is None:
            cur['tex'] = l.split('"')[1]
        elif cur is not None and l.startswith('texrep '):
            cur['texrep'] = [float(x) for x in l.split()[1:3]]
        elif l.startswith('numvert '):
            nv = int(l.split()[1])
            vs = []
            for k in range(nv):
                parts = lines[i + 1 + k].split()
                vs.append([float(parts[0]), float(parts[1]), float(parts[2])])
            cur['verts'] = np.array(vs, dtype=np.float64) if vs else np.zeros((0, 3))
            i += nv
        elif l.startswith('numsurf '):
            ns = int(l.split()[1])
            j = i + 1
            surfs = []
            for k in range(ns):
                # SURF line
                surf_line = lines[j]; j += 1
                mat_idx = 0
                while j < n and not lines[j].startswith('mat '):
                    j += 1
                if j < n:
                    mat_idx = int(lines[j].split()[1]); j += 1
                while j < n and not lines[j].startswith('refs '):
                    j += 1
                nrefs = int(lines[j].split()[1]); j += 1
                refs = []
                for r in range(nrefs):
                    p = lines[j + r].split()
                    refs.append((int(p[0]), float(p[1]), float(p[2])))
                j += nrefs
                surfs.append((mat_idx, refs))
            cur['surfs'] = surfs
            i = j - 1
        elif l == 'kids 0':
            pass
        i += 1
    return mats, objs

# ---------- transforms ----------
def ac_to_fg(p):
    # p: (...,3) in AC frame (x, y_up, z_lat)  -> FG model frame (x_aft, y_right, z_up)
    out = np.empty_like(p)
    out[..., 0] = p[..., 0]
    out[..., 1] = -p[..., 2]
    out[..., 2] = p[..., 1]
    return out

def fg_to_godot(p):
    # FG model frame (x aft, y right, z up) -> Godot plane-local (x right, y up, z aft)
    out = np.empty_like(p)
    out[..., 0] = p[..., 1]
    out[..., 1] = p[..., 2]
    out[..., 2] = p[..., 0]
    return out

def rot_fg(pitch_deg=0.0, heading_deg=0.0, roll_deg=0.0):
    # rotation matrix in FG frame (x aft, y right, z up); pitch+ = nose up
    R = np.eye(3)
    if pitch_deg:
        t = math.radians(pitch_deg)
        c, s = math.cos(t), math.sin(t)
        Rp = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
        R = Rp @ R
    if heading_deg:
        t = math.radians(heading_deg)
        c, s = math.cos(t), math.sin(t)
        Rh = np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])
        R = Rh @ R
    if roll_deg:
        t = math.radians(roll_deg)
        c, s = math.cos(t), math.sin(t)
        Rr = np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
        R = Rr @ R
    return R

# ---------- composition ----------
MODELS = 'Models'

def collect(models_dir, out_dir, frame='godot'):
    # Submodels from flightdeck.xml (+ chosen instrument shells)
    subs = [
        # (ac path rel to Models, dict(offsets), name prefix)
        ('flightdeck.ac', {}, 'fd'),
        ('pedestal.ac', {'x': -1.288, 'y': 0.017, 'z': -0.388}, 'ped'),
        ('OHpanel.ac', {'x': -1.281, 'y': -0.007, 'z': 1.190, 'pitch': 63.0}, 'oh'),
        ('APpanel.ac', {'x': -1.824, 'y': -0.050, 'z': 0.575, 'pitch': -10.0}, 'ap'),
        ('Panel3.ac', {'x': -1.7839, 'y': -0.3562, 'z': 0.2434, 'pitch': -44.0}, 'p3'),
        ('Instruments/EFIS/efis-ctl.ac', {'x': -1.824, 'y': -0.361, 'z': 0.575, 'pitch': -10.0}, 'efis1'),
        ('Instruments/EFIS/efis-ctl.ac', {'x': -1.824, 'y': 0.366, 'z': 0.575, 'pitch': -10.0}, 'efis2'),
        ('L_MidSidePanel_Base.ac', {'x': -1.84, 'y': -0.706, 'z': 0.385, 'pitch': -10.0}, 'mspl'),
        ('R_MidSidePanel_Base.ac', {'x': -1.84, 'y': 0.740, 'z': 0.385, 'pitch': -10.0}, 'mspr'),
        ('Instruments/clock.ac', {'x': -1.838, 'y': -0.706, 'z': 0.417, 'pitch': -10.0}, 'clkl'),
        ('Instruments/clock.ac', {'x': -1.838, 'y': 0.740, 'z': 0.417, 'pitch': -10.0}, 'clkr'),
        ('Instruments/stby-ai.ac', {'x': -1.853, 'y': -0.147, 'z': 0.465, 'pitch': -10.0}, 'sai'),
        ('Instruments/stby-asi.ac', {'x': -1.837, 'y': -0.147, 'z': 0.371, 'pitch': -10.0}, 'sasi'),
        ('Instruments/stby-alt.ac', {'x': -1.82, 'y': -0.147, 'z': 0.277, 'pitch': -10.0}, 'salt'),
        ('gear-ctl.ac', {'x': -1.836, 'y': 0.182, 'z': 0.369, 'pitch': -10.0}, 'gear'),
        # 5 个显示器边框（来自 panel.xml；屏幕本体由游戏内动态 SubViewport 渲染）
        ('Instruments/PFD/PFD_L.ac', {'x': -1.84, 'y': -0.539, 'z': 0.384, 'pitch': -10.0}, 'dpfd1', ['bezel']),
        ('Instruments/ND/ND_L.ac', {'x': -1.84, 'y': -0.314, 'z': 0.384, 'pitch': -10.0}, 'dnd1', ['bezel']),
        ('Instruments/UEICAS/eicas.ac', {'x': -1.84, 'y': 0.017, 'z': 0.383, 'pitch': -10.0}, 'deng', ['bezel']),
        ('Instruments/ND/ND_R.ac', {'x': -1.84, 'y': 0.346, 'z': 0.384, 'pitch': -10.0}, 'dnd2', ['bezel']),
        ('Instruments/PFD/PFD_R.ac', {'x': -1.84, 'y': 0.572, 'z': 0.384, 'pitch': -10.0}, 'dpfd2', ['bezel']),
    ]

    os.makedirs(os.path.join(out_dir, 'textures'), exist_ok=True)
    groups = {}   # (tex_out_name, mat_key) -> dict(verts[], uvs[], vn[], faces[])
    mat_info = {}
    tex_map = {}
    stats = {}
    all_pts = []
    obj_bounds = {}

    for sub in subs:
        rel, off, pref = sub[0], sub[1], sub[2]
        only = sub[3] if len(sub) > 3 else None
        path = os.path.join(models_dir, rel)
        if not os.path.exists(path):
            print('MISSING', path); continue
        mats, objs = parse_ac(path)
        R = rot_fg(off.get('pitch', 0.0), off.get('heading', 0.0), off.get('roll', 0.0))
        T = np.array([off.get('x', 0.0), off.get('y', 0.0), off.get('z', 0.0)])
        fg2g = None
        def xform(v_ac):
            v_fg = ac_to_fg(v_ac)
            v_fg = v_fg @ R.T + T
            if frame == 'godot':
                return fg_to_godot(v_fg)
            return v_fg
        tri_count = 0
        for o in objs:
            v = o['verts']
            if v is None or len(v) == 0 or not o['surfs']:
                continue
            if SKIP_SCREWS and 'screw' in o['name'].lower():
                continue
            if pref == 'fd' and o['name'] in ('Yoke', 'Yoke.001', 'Yokeshaft'):
                continue   # 空客没有驾驶盘，改为游戏内程序化的左右侧杆（见 plane.gd）
            if only is not None and not any(s in o['name'].lower() for s in only):
                continue
            # nested transform of object itself
            vo = v
            if o['rot'] is not None:
                vo = v @ o['rot'].T
            vo = vo + o['loc']
            w = xform(vo)
            all_pts.append(w)
            key_name = pref + ':' + o['name']
            obj_bounds.setdefault(key_name, [w.min(axis=0), w.max(axis=0)])
            tex = o['tex']
            if tex:
                base = os.path.basename(tex)
                src = os.path.normpath(os.path.join(os.path.dirname(path), tex))
                if not os.path.exists(src):
                    # try Models root or Instruments root
                    alt = os.path.join(models_dir, base)
                    src = alt if os.path.exists(alt) else src
                if os.path.exists(src):
                    if base not in tex_map:
                        # avoid collision
                        out_base = base
                        k = 1
                        while out_base in tex_map.values():
                            out_base = base.rsplit('.', 1)[0] + '_%d.' % k + base.rsplit('.', 1)[1]
                            k += 1
                        shutil.copyfile(src, os.path.join(out_dir, 'textures', out_base))
                        tex_map[base] = out_base
                    tex_out = tex_map[base]
                else:
                    tex_out = None
            else:
                tex_out = None
            for mi, refs in o['surfs']:
                if len(refs) < 3:
                    continue
                m = mats[mi] if mi < len(mats) else {'name': 'mat%d' % mi, 'rgb': [0.7, 0.7, 0.7], 'emis': [0, 0, 0], 'shi': 0, 'trans': 0, 'spec': [0, 0, 0], 'amb': [0, 0, 0]}
                mname = (tex_out or 'notex') + '__' + m['name']
                mat_info[mname] = {
                    'tex': tex_out, 'rgb': m['rgb'], 'emis': m['emis'], 'shi': m['shi'],
                    'trans': m['trans'], 'spec': m['spec'],
                }
                g = groups.setdefault(mname, {'v': [], 'vt': [], 'vn': [], 'f': []})
                # build local vertices for refs
                idx_map = {}
                face_idx = []
                pts = []
                for (vi, u, v) in refs:
                    if vi < 0 or vi >= len(w):
                        continue
                    if vi not in idx_map:
                        idx_map[vi] = len(g['v'])
                        g['v'].append(w[vi])
                        g['vt'].append((u, v))
                    face_idx.append(idx_map[vi] + 1)
                    pts.append(w[vi])
                if len(face_idx) < 3:
                    continue
                pts = np.array(pts)
                # geometric normal (right-hand rule in output space)
                nrm = np.zeros(3)
                for i in range(len(pts) - 1):
                    nrm += np.cross(pts[i] - pts[0], pts[i + 1] - pts[0])
                ln = np.linalg.norm(nrm)
                nrm = nrm / ln if ln > 1e-12 else np.array([0.0, 1.0, 0.0])
                g['vn'].append(nrm)
                nidx = len(g['vn'])
                # fan triangulation
                for i in range(1, len(face_idx) - 1):
                    tri = [face_idx[0], face_idx[i], face_idx[i + 1]]
                    if WIND == 'flip':
                        tri = [tri[0], tri[2], tri[1]]
                    g['f'].append((tri, nidx))
                    tri_count += 1
        stats[rel] = tri_count
        print('loaded', rel, 'tris', tri_count)

    # ---------- write OBJ/MTL ----------
    obj_path = os.path.join(out_dir, 'cockpit.obj')
    mtl_path = os.path.join(out_dir, 'cockpit.mtl')
    with open(mtl_path, 'w') as fm:
        fm.write('# FG777 cockpit materials\n')
        for mname, m in mat_info.items():
            fm.write('newmtl %s\n' % mname)
            kd = m['rgb'] if m['tex'] is None else [1.0, 1.0, 1.0]
            fm.write('Kd %.4f %.4f %.4f\n' % tuple(kd))
            ks = m['spec']
            fm.write('Ks %.4f %.4f %.4f\n' % tuple(ks))
            fm.write('Ns %.2f\n' % max(1.0, min(900.0, m['shi'] * 8.0)))
            if m['tex']:
                fm.write('map_Kd textures/%s\n' % m['tex'])
            if m['trans'] > 0.05 or any(c > 0.05 for c in m['emis']) or m['shi'] > 10:
                pass
            fm.write('\n')
    with open(obj_path, 'w') as fo:
        fo.write('mtllib cockpit.mtl\n')
        voff = 1; toff = 1; noff = 1
        for mname, g in groups.items():
            if not g['f']:
                continue
            fo.write('o %s\n' % re.sub(r'[^A-Za-z0-9_]', '_', mname))
            for v in g['v']:
                fo.write('v %.5f %.5f %.5f\n' % (v[0], v[1], v[2]))
            for uv in g['vt']:
                fo.write('vt %.5f %.5f\n' % (uv[0], uv[1]))
            for n in g['vn']:
                fo.write('vn %.5f %.5f %.5f\n' % (n[0], n[1], n[2]))
            fo.write('usemtl %s\n' % mname)
            for tri, ni in g['f']:
                fo.write('f %d/%d/%d %d/%d/%d %d/%d/%d\n' % (
                    tri[0] + voff - 1, tri[0] + toff - 1, ni + noff - 1,
                    tri[1] + voff - 1, tri[1] + toff - 1, ni + noff - 1,
                    tri[2] + voff - 1, tri[2] + toff - 1, ni + noff - 1))
            voff += len(g['v']); toff += len(g['vt']); noff += len(g['vn'])
    with open(os.path.join(out_dir, 'cockpit_materials.json'), 'w') as fj:
        json.dump(mat_info, fj, indent=1)
    pts = np.concatenate(all_pts)
    print('TOTAL tris', sum(stats.values()), 'bounds min', pts.min(axis=0).round(2), 'max', pts.max(axis=0).round(2))
    with open(os.path.join(out_dir, 'cockpit_bounds.json'), 'w') as fj:
        json.dump({k: [list(map(float, v[0].round(3))), list(map(float, v[1].round(3)))] for k, v in obj_bounds.items()}, fj, indent=1)
    return obj_bounds

if __name__ == '__main__':
    models_dir = sys.argv[1]
    out_dir = sys.argv[2]
    args = sys.argv[3:]
    for a in args:
        if a.startswith('--winding='):
            WIND = a.split('=')[1]
        if a == '--skip-screws':
            SKIP_SCREWS = True
    collect(models_dir, out_dir)
