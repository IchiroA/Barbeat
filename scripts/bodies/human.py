# Shapes and dresses MakeHuman bodies (CC0 assets: base mesh, targets, clothes, hair), with plain numpy.
import gzip, json, os, re
import numpy as np

class Human:
    """One adult body: `shape` is [(target file name, amount)]. Meters; x = the body's right, y up, z forward; feet at 0."""
    def __init__(self, folder, shape):
        self.folder = folder
        v, vt, faces, eyes, groups, group = [], [], [], [], {}, None
        uv = np.zeros((20000, 2))
        for line in open(os.path.join(folder, "base.obj")):
            p = line.split()
            if not p: continue
            if p[0] == "v": v.append([float(x) for x in p[1:4]])
            elif p[0] == "vt": vt.append([float(x) for x in p[1:3]])
            elif p[0] == "g": group = p[1]; groups.setdefault(group, set())
            elif p[0] == "f":
                f = [int(x.split("/")[0]) - 1 for x in p[1:]]
                groups[group].update(f)
                if group == "body": faces.append(f)
                if group in ("helper-l-eye", "helper-r-eye"): eyes.append(f)
                if group == "body":
                    for x in p[1:]:
                        c = x.split("/")
                        if len(c) > 1 and c[1]: uv[int(c[0]) - 1] = vt[int(c[1]) - 1]
        v = np.array(v)
        for name, amount in shape:
            for line in gzip.open(os.path.join(folder, name + ".target.gz"), "rt"):
                p = line.split()
                if len(p) == 4 and p[0].isdigit(): v[int(p[0])] += amount * np.array([float(x) for x in p[1:]])
        self.raw = v                      # MakeHuman's own units and axes, which clothes are fitted in
        self.faces, self.eyes, self.uv = faces, eyes, uv[:len(v)]
        body = sorted(groups["body"])
        self.floor = v[body, 1].min()
        self.tall = (v[body, 1].max() - self.floor) / 10
        self.joint = {g[6:]: self.ours(v[sorted(i)].mean(0)) for g, i in groups.items() if g.startswith("joint-")}
        w = json.load(open(os.path.join(folder, "weights.game_engine.json")))["weights"]
        self.bones = list(w)
        self.weights = np.zeros((len(v), len(w)), np.float32)
        for b, name in enumerate(w):
            for i, x in w[name]: self.weights[i, b] = x
    def ours(self, v):
        v = np.asarray(v, float)
        return np.stack([-v[..., 0], v[..., 1] - self.floor, v[..., 2]], -1) / 10

    def wear(self, path):
        """Fits a .mhclo to this body. Gives its vertices, faces, uvs (one per vertex), weights, and the body's now hidden vertices."""
        size, rows, hidden, mode, obj = {}, [], set(), None, None
        for line in open(path, errors="ignore"):
            p = line.split()
            if not p or p[0][0] == "#": continue
            if p[0] in ("x_scale", "y_scale", "z_scale"): size[p[0][0]] = (int(p[1]), int(p[2]), float(p[3]))
            elif p[0] == "obj_file": obj = p[1]
            elif p[0] == "verts": mode = "verts"
            elif p[0] == "delete_verts": mode = "delete"
            elif re.match(r"^-?[\d.]", p[0]):
                if mode == "verts": rows.append([float(x) for x in p] if len(p) >= 9 else [float(p[0])] * 3 + [1, 0, 0, 0, 0, 0])
                elif mode == "delete":
                    t = " ".join(p).replace(" - ", "-").split()
                    for x in t:
                        a, _, b = x.partition("-"); hidden.update(range(int(a), int(b or a) + 1))
            elif p[0] not in ("material", "vertexboneweights_file"): mode = None
        r = np.array(rows); i = r[:, :3].astype(int); b = r[:, 3:6]; off = r[:, 6:9]
        s = np.array([abs(self.raw[size[a][0], k] - self.raw[size[a][1], k]) / size[a][2] if a in size else 1 for k, a in enumerate("xyz")])
        v = (self.raw[i] * b[..., None]).sum(1) + off * s
        w = np.clip((self.weights[i] * b[..., None]).sum(1), 0, None)
        faces, vt, uv = [], [], np.zeros((len(v), 2))
        for line in open(os.path.join(os.path.dirname(path), obj), errors="ignore"):
            p = line.split()
            if not p: continue
            if p[0] == "vt": vt.append([float(x) for x in p[1:3]])
            elif p[0] == "f":
                c = [x.split("/") for x in p[1:]]
                faces.append([int(x[0]) - 1 for x in c])
                for x in c:
                    if len(x) > 1 and x[1]: uv[int(x[0]) - 1] = vt[int(x[1]) - 1]
        return self.ours(v), faces, uv, w, hidden

def shape(sex, african=0, asian=0, muscle="average", weight="average"):
    c = 1 - african - asian
    s = [(f"{r}-{sex}-young", a) for r, a in (("african", african), ("asian", asian), ("caucasian", c)) if a > 0]
    return s + [(f"universal-{sex}-young-{muscle}muscle-{weight}weight", 1),
                (f"{sex}-young-{muscle}muscle-{weight}weight-idealproportions", 0.6)]
