# Thins the dressed bodies to three levels of detail and packs them, in Blender:
#   Blender -b --factory-startup -P scripts/bodies/reduce.py -- parts_folder Resources/Bodies.bin [preview.png]
import bpy, sys, os, glob, struct, zlib
import numpy as np
from mathutils import kdtree

args = sys.argv[sys.argv.index("--") + 1:]
# Triangles for the whole person at each level: (clothed body, hair).
LEVELS = [(9000, 2400), (2300, 500), (620, 130)]
bpy.ops.wm.read_factory_settings(use_empty=True)

def thin(v, t, share, weld=False):
    if share >= 1: return v, t
    if weld:
        _, one, back = np.unique(np.round(v, 4), axis=0, return_index=True, return_inverse=True)
        v, t = v[one], back.reshape(-1)[t]; t = t[(t[:, 0] != t[:, 1]) & (t[:, 1] != t[:, 2]) & (t[:, 0] != t[:, 2])]
    m = bpy.data.meshes.new("m"); m.from_pydata(v.tolist(), [], t.tolist())
    o = bpy.data.objects.new("m", m); bpy.context.scene.collection.objects.link(o)
    d = o.modifiers.new("d", "DECIMATE"); d.ratio = share
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
    e.calc_loop_triangles()
    a = np.array([x.co[:] for x in e.vertices]), np.array([x.vertices[:] for x in e.loop_triangles])
    o.to_mesh_clear(); bpy.data.objects.remove(o); bpy.data.meshes.remove(m)
    return a
def normals(v, t):
    # Welded by position, so seams in the texture don't show in the light.
    _, same = np.unique(np.round(v, 5), axis=0, return_inverse=True); same = same.reshape(-1)
    f = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]); n = np.zeros((same.max() + 1, 3))
    for k in range(3): np.add.at(n, same[t[:, k]], f)
    n = n[same]; return n / np.maximum(1e-9, np.linalg.norm(n, axis=1, keepdims=True))

out, shown = [], []
for f in sorted(glob.glob(os.path.join(args[0], "*.npz"))):
    d = np.load(f); name = os.path.basename(f)[:-4]; hair = name.startswith("hair")
    parts = [{k: d[f"{i}_{k}"] for k in ("v", "t", "uv", "w", "shade", "alpha", "mat")} | {"name": str(n)} for i, n in enumerate(d["names"])]
    levels = []
    for body, hairs in LEVELS:
        # Skin gets more than its share up close: faces and hands need it.
        keen = {"skin": 1.0, "eyes": 0.25, "top": 1.3, "bottom": 1.1, "shoes": 0.45, "hair": 1.0}
        want = hairs if hair else body
        total = sum(len(p["t"]) * keen[p["name"]] for p in parts)
        V, T, base = [], [], 0
        for p in parts:
            share = min(1, want * keen[p["name"]] / total)
            if p["name"] == "eyes" and body < 2000: continue
            v, t = thin(p["v"], p["t"], share, weld=body < 5000)
            tree = kdtree.KDTree(len(p["v"]))
            for i, x in enumerate(p["v"]): tree.insert(x, i)
            tree.balance()
            near = np.array([tree.find(x)[1] for x in v])
            n = normals(v, t)
            # Outward: away from the middle of the part's nearest bone line would be fussy; the source winding is right.
            w = p["w"][near]; top4 = np.argsort(-w, 1)[:, :4]; q = np.take_along_axis(w, top4, 1); q /= q.sum(1, keepdims=True)
            qi = np.round(q * 255).astype(int); qi[:, 0] += 255 - qi.sum(1)
            row = np.zeros(len(v), dtype=[("p", "<i2", 3), ("mat", "u1"), ("shade", "u1"), ("n", "i1", 3), ("alpha", "u1"), ("b", "u1", 4), ("w", "u1", 4), ("uv", "<u2", 2)])
            row["p"] = np.round(v * 25000).clip(-32767, 32767); row["n"] = np.round(-n * 127); row["mat"] = p["mat"]
            row["shade"] = np.clip(p["shade"][near] * 127, 0, 255); row["alpha"] = np.clip(p["alpha"][near] * 255, 0, 255)
            row["b"] = top4; row["w"] = qi; row["uv"] = np.round((p["uv"][near] % 1.0001).clip(0, 1) * 65535)
            V.append(row); T.append(t + base); base += len(v)
        levels.append((np.concatenate(V), np.concatenate(T).astype("<u2")))
    print("PACK", name, [(len(v), len(t)) for v, t in levels])
    b = name.encode().ljust(32, b"\0") + d["joints"].astype("<f4").tobytes()
    # Hair: how see-through it is, 512 x 512. Then the shapes.
    if hair: b += (d["see"] // 16 * 17).astype("u1").tobytes()
    for v, t in levels: b += struct.pack("<II", len(v), t.size) + v.tobytes() + t.tobytes()
    out.append(b); shown.append((name, levels))
raw = struct.pack("<4sII", b"BBB1", len(out), len(LEVELS)) + b"".join(out)
z = zlib.compressobj(9, zlib.DEFLATED, -15); data = z.compress(raw) + z.flush()
open(args[1], "wb").write(data); print("PACK total", len(raw) // 1024, "KB, packed", len(data) // 1024, "KB")

if len(args) > 2:
    colors = np.array([[.75, .55, .45], [.25, .3, .6], [.15, .16, .2], [.6, .6, .62], [.2, .12, .08], [.95, .95, .95]])
    def show(v, t, at):
        m = bpy.data.meshes.new("s"); p = v["p"] / 25000.0
        m.from_pydata(np.stack([-p[:, 0] + at[0], -p[:, 2] + at[2], p[:, 1] + at[1]], 1).tolist(), [], t.reshape(-1, 3).tolist())
        m.polygons.foreach_set("use_smooth", [True] * len(m.polygons))
        c = m.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
        for i, x in enumerate(np.c_[colors[v["mat"]] * (v["shade"][:, None] / 127), np.ones(len(v))]): c.data[i].color = x
        bpy.context.scene.collection.objects.link(bpy.data.objects.new("s", m))
    bodies = [s for s in shown if s[0].startswith("outfit")]; hairs = [s for s in shown if s[0].startswith("hair")]
    women = [h for h in hairs if h[0][5:] in ("bob01", "bob02", "braid01", "long01", "ponytail01")]; men = [h for h in hairs if h not in women]
    for i, (n, l) in enumerate(bodies):
        x = (i % 6) * 0.62; y = -(i // 6) * 1.12
        man = n.endswith("_m") or any(k in n for k in ("long_", "shirt_jeans", "jacket", "overalls"))
        h = (men if man else women)[i % 5]
        show(*l[0], (x, y, 0)); show(*h[1][0], (x, y, 0))
    n, l = bodies[0]
    for k in (1, 2): show(*l[k], (3.72, -(k - 1) * 1.12, 0)); show(*women[3][1][k], (3.72, -(k - 1) * 1.12, 0))
    s = bpy.context.scene; c = bpy.data.cameras.new("c"); o = bpy.data.objects.new("c", c); s.collection.objects.link(o)
    c.type = "ORTHO"; c.ortho_scale = 4.4; o.location = (1.86, -6, -0.05); o.rotation_euler = (np.pi / 2, 0, 0); s.camera = o
    s.render.engine = "BLENDER_WORKBENCH"; s.display.shading.light = "STUDIO"; s.display.shading.color_type = "VERTEX"
    s.render.resolution_x = 1900; s.render.resolution_y = 1020; s.render.filepath = args[2]; bpy.ops.render.render(write_still=True)
