# Dresses everyone for the Club:  python3 scripts/bodies/dress.py base_folder assets_folder parts_folder
# Writes one .npz per outfit and per hairstyle, in units of the body's height. `reduce.py` thins them out and packs them.
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(__file__))
from human import *
from PIL import Image

BASE, PACK, OUT = sys.argv[1:4]
SKIN, TOP, BOTTOM, SHOES, HAIR, EYES = range(6)
# name, sex, clothes, shoes, tank top, body
OUTFITS = [
    ("tee_jeans", "female", "female_casualsuit01", "shoes06", False, dict()),
    ("tank_jeans", "female", "female_casualsuit01", "shoes02", True, dict(asian=0.8)),
    ("tee_shorts", "female", "female_casualsuit02", "shoes05", False, dict(african=0.8)),
    ("tank_shorts", "female", "female_casualsuit02", "shoes06", True, dict(asian=0.3, weight="min")),
    ("shirt_skirt", "female", "female_elegantsuit01", "shoes04", False, dict(asian=0.4)),
    ("crop_leggings", "female", "female_sportsuit01", "shoes05", False, dict(african=0.4, muscle="max")),
    ("long_jeans", "male", "male_casualsuit02", "shoes06", False, dict(asian=0.7)),
    ("shirt_jeans", "male", "male_casualsuit03", "shoes04", False, dict()),
    ("tee_jeans_m", "male", "male_casualsuit04", "shoes05", False, dict(african=0.8)),
    ("tank_jeans_m", "male", "male_casualsuit04", "shoes02", True, dict(muscle="max")),
    ("jacket_jeans", "male", "male_casualsuit05", "shoes04", False, dict(asian=0.2, african=0.2)),
    ("overalls", "male", "male_worksuit01", "shoes02", False, dict(weight="min")),
]
HAIRS = [("bob01", "female"), ("bob02", "female"), ("braid01", "female"), ("long01", "female"), ("ponytail01", "female"),
         ("afro01", "male"), ("short01", "male"), ("short02", "male"), ("short03", "male"), ("short04", "male")]
SIMPLE = ["pelvis", "belly", "chest", "neck", "head", "armL", "armR", "armL2", "armR2", "foreL", "foreR", "handL", "handR",
          "thighL", "thighR", "thighL2", "thighR2", "shinL", "shinR", "footL", "footR"]

def picture(path, uv, size=1024, blur=1):
    """Brightness of a texture at each uv (0...1), a little blurred, and its alpha."""
    im = Image.open(path).convert("RGBA").resize((size // blur, size // blur), Image.BOX)
    a = np.asarray(im, np.float32) / 255; n = a.shape[0]
    x, y = np.clip((uv[:, 0] % 1) * n, 0, n - 1).astype(int), np.clip((1 - uv[:, 1] % 1) * n, 0, n - 1).astype(int)
    c = a[y, x]
    return c[:, :3] @ [0.3, 0.59, 0.11], c[:, 3]

def bones(h, v, w):
    """MakeHuman's game bones to Barbeat's 21. Upper arms and thighs are split along their length, so a twist spreads out."""
    o = np.zeros((len(v), len(SIMPLE)), np.float32); I = SIMPLE.index
    for b, name in enumerate(h.bones):
        x = w[:, b]; n = name.lower(); s = "L" if n.endswith("_l") else "R"
        if n == "spine_01": o[:, I("belly")] += x
        elif n == "spine_02": o[:, I("belly")] += 0.45 * x; o[:, I("chest")] += 0.55 * x
        elif n == "spine_03" or n.startswith("clavicle"): o[:, I("chest")] += x
        elif n == "neck_01": o[:, I("neck")] += x
        elif n == "head": o[:, I("head")] += x
        elif n.startswith("upperarm") or n.startswith("thigh"):
            arm = n.startswith("upperarm"); j = lambda k: h.joint[f"{s.lower()}-{k}"]
            a, b2 = (j("shoulder"), j("elbow")) if arm else (j("upper-leg"), j("knee"))
            t = np.clip(((v - a) @ (b2 - a)) / ((b2 - a) @ (b2 - a)), 0, 1); t = t * t * (3 - 2 * t)
            k = ("arm" if arm else "thigh") + s
            o[:, I(k)] += x * (1 - t); o[:, I(k + "2")] += x * t
        elif n.startswith("lowerarm"): o[:, I("fore" + s)] += x
        elif n.startswith("calf"): o[:, I("shin" + s)] += x
        elif n.startswith("foot") or n.startswith("ball"): o[:, I("foot" + s)] += x
        elif n in ("pelvis", "root"): o[:, I("pelvis")] += x
        else: o[:, I("hand" + s)] += x
    return o / np.maximum(1e-6, o.sum(1, keepdims=True))

def islands(n, faces):
    up = list(range(n))
    def find(i):
        while up[i] != i: up[i] = up[up[i]]; i = up[i]
        return i
    for f in faces:
        for x in f[1:]: up[find(x)] = find(f[0])
    return np.array([find(i) for i in range(n)])

def cut(v, faces, uv, w, value):
    """Keeps the side where `value` < 0, cutting faces along a clean line."""
    v, uv, w, val = list(v), list(uv), list(w), list(value); made, out = {}, []
    def between(a, b):
        k = (min(a, b), max(a, b))
        if k not in made:
            t = val[k[0]] / (val[k[0]] - val[k[1]]); made[k] = len(v)
            for x in (v, uv, w): x.append(x[k[0]] * (1 - t) + x[k[1]] * t)
            val.append(0.0)
        return made[k]
    for f in faces:
        g = []
        for a, b in zip(f, f[1:] + f[:1]):
            if val[a] < 0: g.append(a)
            if (val[a] < 0) != (val[b] < 0): g.append(between(a, b))
        if len(g) > 2: out.append(g)
    return np.array(v), out, np.array(uv), np.array(w)

def turn(axis, angle):
    x, y, z = axis; k = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + np.sin(angle) * k + (1 - np.cos(angle)) * k @ k

def relax(h, v, w):
    """Curls the fingers, which MakeHuman spreads out straight."""
    v = v.copy()
    for s in "lr":
        J = lambda f, k: h.joint[f"{s}-finger-{f}-{k}"]
        wrist = h.joint[f"{s}-hand"]
        across = J(5, 1) - J(2, 1); across /= np.linalg.norm(across)
        along = J(3, 1) - wrist
        palm = np.cross(across, along); palm /= np.linalg.norm(palm)
        if palm @ (J(1, 4) - wrist) < 0: palm = -palm
        for f, name in ((2, "index"), (3, "middle"), (4, "ring"), (5, "pinky")):
            M = np.eye(4); moves = []
            for k, bend in ((1, 0.22 + 0.05 * f), (2, 0.42 + 0.05 * f), (3, 0.3)):
                a = J(f, k); d = J(f, k + 1) - a; axis = np.cross(d, palm); axis /= np.linalg.norm(axis)
                R = np.eye(4); R[:3, :3] = turn(axis, bend); R[:3, 3] = a - R[:3, :3] @ a
                M = M @ R; moves.append(M.copy())
            shift = np.zeros_like(v)
            for k, m in enumerate(moves):
                b = w[:, h.bones.index(f"{name}_0{k + 1}_{s}")][:, None]
                shift += b * (v @ m[:3, :3].T + m[:3, 3] - v)
            v += shift
    return v

def joints(h):
    J, H = h.joint, h.tall
    hips = (J["l-upper-leg"] + J["r-upper-leg"]) / 2; neck = J["neck"]
    head = J["head"] + np.array([0, 0.05, 0.012]) * H
    waist = hips * 0.58 + neck * 0.42 + np.array([0, 0, -0.008]) * H
    p = [hips, waist, neck, head]
    for a in ("shoulder", "elbow", "hand", "upper-leg", "knee", "ankle"): p += [J["l-" + a], J["r-" + a]]
    p += [J["l-foot-1"], J["r-foot-1"]]
    return np.array(p) / H

def save(name, h, parts, see=None):
    out = dict(joints=joints(h), names=np.array([k for k, *_ in parts]))
    for i, (k, mat, v, faces, uv, w, shade, alpha) in enumerate(parts):
        used = np.unique(np.concatenate([np.array(f) for f in faces])); new = np.full(len(v), -1); new[used] = np.arange(len(used))
        tri = np.array([[new[f[0]], new[f[j]], new[f[j + 1]]] for f in faces for j in range(1, len(f) - 1)])
        for key, x in dict(v=v[used] / h.tall, t=tri, uv=uv[used], w=bones(h, v[used], w[used]), shade=shade[used], alpha=alpha[used], mat=np.array(mat)).items():
            out[f"{i}_{key}"] = x
    if see is not None: out["see"] = see
    np.savez(os.path.join(OUT, name + ".npz"), **out)
    print(name, [(k, len(out[f"{i}_t"])) for i, (k, *_) in enumerate(parts)])

ones = lambda n: np.ones(n, np.float32)
for name, sex, suit, shoe, tank, look in OUTFITS:
    look = dict(look); h = Human(BASE, shape(sex, **look)); parts = []
    v = h.ours(h.raw)
    cv, cf, cuv, cw, hidden = h.wear(f"{PACK}/clothes/{suit}/{suit}.mhclo")
    arm = [i for i, n in enumerate(h.bones) if n.startswith(("upperarm", "lowerarm"))]
    if tank:
        # Cut the sleeves off, and show the arms they covered.
        cv, cf, cuv, cw = cut(cv, cf, cuv, cw, cw[:, arm].sum(1) - 0.5)
        hidden = {i for i in hidden if h.weights[i, arm].sum() < 0.22}
    ao, _ = picture(f"{PACK}/clothes/{suit}/{suit}_ao.png", cuv, blur=4)
    dye, _ = picture(f"{PACK}/clothes/{suit}/{suit}_diffuse.png", cuv, blur=16)
    isle = islands(len(cv), cf); body_mid = h.joint["l-upper-leg"][1]
    where = {}
    for i in np.unique([isle[f[0]] for f in cf]):
        y = cv[isle == i, 1]; w = cw[isle == i].mean(0)
        leg = sum(w[b] for b, n in enumerate(h.bones) if n.startswith(("thigh", "calf")) or n == "pelvis")
        where[i] = leg > 0.5 or (y.min() < body_mid * 0.75)
    groups = {TOP: [f for f in cf if not where[isle[f[0]]]], BOTTOM: [f for f in cf if where[isle[f[0]]]]}
    sv, sf, suv, sw, shid = h.wear(f"{PACK}/clothes/{shoe}/{shoe}.mhclo")
    hidden |= shid
    # Ankle socks: longer ones poke through tight jeans.
    if "skirt" not in name and "shorts" not in name: sv, sf, suv, sw = cut(sv, sf, suv, sw, sv[:, 1] - 0.055 * h.tall)
    skin, _ = picture(f"{PACK}/skins/young_caucasian_{sex}/" + next(x for x in os.listdir(f"{PACK}/skins/young_caucasian_{sex}") if "diffuse" in x and x.endswith(".png")), h.uv, blur=2)
    seen = [f for f in h.faces if not any(i in hidden for i in f)]
    parts.append(("skin", SKIN, relax(h, v, h.weights), seen, h.uv, h.weights, np.clip(skin / np.median(skin[8000:12000]), 0.3, 1.4), ones(len(v))))
    parts.append(("eyes", EYES, v, h.eyes, h.uv, h.weights, ones(len(v)), ones(len(v))))
    for m, fs in groups.items():
        if not fs: continue
        ids = np.unique(np.concatenate(fs)); d = dye / max(0.05, np.median(dye[ids]))
        amount = 0.8 if m == BOTTOM else 0.0         # jeans keep their fades; tops lose their logos
        parts.append(("top" if m == TOP else "bottom", m, cv, fs, cuv, cw, np.clip(ao * (1 - amount + amount * d), 0.25, 1.5), ones(len(cv))))
    lum, _ = picture(f"{PACK}/clothes/{shoe}/{shoe}_diffuse.png", suv, blur=8)
    parts.append(("shoes", SHOES, sv, sf, suv, sw, np.clip(lum / max(0.05, np.median(lum)), 0.4, 2), ones(len(sv))))
    save("outfit_" + name, h, parts)
for name, sex in HAIRS:
    h = Human(BASE, shape(sex))
    v, f, uv, w, _ = h.wear(f"{PACK}/hair/{name}/{name}.mhclo")
    tex = next(x for x in sorted(os.listdir(f"{PACK}/hair/{name}")) if "diffuse" in x and x.endswith(".png"))
    lum, alpha = picture(f"{PACK}/hair/{name}/{tex}", uv, blur=8)
    # Some volume, so it clears every shape of head.
    middle = h.joint["head"] + np.array([0, 0.05, 0.012]) * h.tall
    out = v - middle; far = np.linalg.norm(out, axis=1, keepdims=True)
    v = v + out / far * h.tall * 0.0065 * (1.6 if name in ("ponytail01", "braid01", "short02", "short03") else 1)
    save("hair_" + name, h, [("hair", HAIR, v, f, uv, w, np.clip(lum / max(0.04, np.median(lum)), 0.5, 1.8), alpha)],
         see=np.asarray(Image.open(f"{PACK}/hair/{name}/{tex}").convert("RGBA").getchannel("A").resize((512, 512), Image.BOX)))
    print("   see-through:", tex, "alpha at vertices", np.round(np.percentile(alpha, [5, 50, 95]), 2))
