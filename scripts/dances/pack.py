# Fits the joints from read_fbx.py to Barbeat's dancers and packs them:  python3 scripts/dances/pack.py joints_folder Licensed/Dances.bin
# See DanceClip in ClubMoves.swift for what the channels mean.
import sys, glob, os, struct, zlib
import numpy as np

KINDS = {"chill": 0, "convo": 1, "low": 2, "medium": 3, "hands": 4, "high": 5, "free": 6}
def kind(name):
    n = name.lower()
    for word, k in [("convo", "convo"), ("chill_medium", "low"), ("medium_low", "low"), ("chill", "chill"), ("hands", "hands"),
                    ("freestyle", "free"), ("medium_hi", "high"), ("medium", "medium")]:
        if word in n: return KINDS["medium" if n.startswith("dnc_party_jam_16") else k]
    return KINDS["medium"]
PER_BEAT = 15            # frames; the recordings are 120 BPM at 30 frames a second
UPPER, FORE, HIP, NECK, SHOULDER, DROP, ANKLE = 0.148, 0.145, 0.53, 0.32, 0.108, 0.05, 0.042     # Skeleton's proportions

def smooth(x, s, wind=0.0):
    """Gaussian over a loop; `wind` is how much x gains each time round."""
    n = len(x); r = int(4 * s) + 1; k = np.exp(-0.5 * (np.arange(-r, r + 1) / s) ** 2); k /= k.sum()
    i = np.arange(n)[:, None] + np.arange(-r, r + 1)[None]
    w = np.floor_divide(i, n) * wind
    v = x[i % n]
    return (v * k.reshape(1, -1, *[1] * (x.ndim - 1))).sum(1) + (w * k).sum(1).reshape(-1, *[1] * (x.ndim - 1)) if wind else (v * k.reshape(1, -1, *[1] * (x.ndim - 1))).sum(1)
unit = lambda v: v / np.maximum(1e-6, np.linalg.norm(v, axis=-1, keepdims=True))
def spin(v, a):
    c, s = np.cos(a), np.sin(a)
    return np.stack([v[..., 0] * c + v[..., 2] * s, v[..., 1], v[..., 2] * c - v[..., 0] * s], -1)
Y = np.array([0, 1.0, 0])

out = []
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.npz"))):
    d = np.load(f); J = list(d["joints"]); name = os.path.basename(f)[:-4]
    n = len(d["pos"]) - 1; beats = n / PER_BEAT
    p, rest = d["pos"][:n], d["stand"]
    j, r0 = (lambda s: p[:, J.index(s)]), (lambda s: rest[J.index(s)])
    # Turn the loop so the body is lowest just after each beat.
    y = p[:, 0, 1] - p[:, 0, 1].mean()
    low = (-np.angle(-np.mean(y * np.exp(-2j * np.pi * np.arange(n) / PER_BEAT))) / (2 * np.pi)) % 1
    if low > 0.6: low -= 1
    p = np.roll(p, -int(round((low - 0.04) * PER_BEAT)), axis=0)
    gaze, up = (np.roll(d[k][:n], -int(round((low - 0.04) * PER_BEAT)), axis=0) for k in ("gaze", "up"))

    across = lambda a, b: j(b) - j(a)
    yaw = lambda v: np.arctan2(-v[:, 2], v[:, 0])
    hipR, chestR = unit(across("LeftUpLeg", "RightUpLeg")), unit(across("LeftArm", "RightArm"))
    py = np.unwrap(yaw(hipR)); wind = np.round((py[-1] + (yaw(hipR[:1])[0] - py[-1] + np.pi) % (2 * np.pi) - np.pi - py[0]) / (2 * np.pi)) * 2 * np.pi
    turn = smooth(py, 8, wind)
    turn -= np.round(np.median(turn) / (2 * np.pi)) * 2 * np.pi if wind else np.median(turn)
    face = turn + (np.median(py - smooth(py, 8, wind)))
    base = np.median(smooth(py, 8, wind) - turn)
    near = lambda a: (a + np.pi) % (2 * np.pi) - np.pi
    local = lambda v: spin(v, -(turn))
    # Everything in the frame that turns with them. (`base`: the way they faced on the day.)
    q = spin(p, np.full((n, 1), -base)); P = lambda s: q[:, J.index(s)]
    mid = (P("LeftUpLeg") + P("RightUpLeg")) / 2
    path = smooth(mid * [1, 0, 1], 12); path -= path.mean(0)
    reach = np.linalg.norm(path, axis=1, keepdims=True)
    keep = 0.22 * np.tanh(reach / 0.22) / np.maximum(1e-6, reach)       # wander about 20 cm, no more
    shift = -(mid * [1, 0, 1]).mean(0) - path * (1 - keep)
    mid0 = (r0("LeftUpLeg") + r0("RightUpLeg")) / 2; ankle = r0("LeftFoot")[1]
    k = (HIP - ANKLE) / (mid0[1] - ankle)
    ground = lambda v: local((v + shift - Y * ankle) * k) + Y * ANKLE
    hips = ground(mid)
    kn = NECK / (r0("Neck")[1] - mid0[1])
    neck = local((P("Neck") - mid) * kn); neck[:, 2] += 0.01 - (r0("Neck") - mid0)[2] * kn
    t = (r0("Spine1")[1] - mid0[1]) / (r0("Neck")[1] - mid0[1])
    waist = local((P("Spine1") - mid * (1 - t) - P("Neck") * t) * kn)
    waist[:, 2] -= ((r0("Spine1") - mid0 * (1 - t) - r0("Neck") * t) * kn)[2] + 0.008
    gz, uq = local(spin(gaze, np.full(n, -base))), local(spin(up, np.full(n, -base)))
    skull = lambda h, a, b: h + b * 0.09 + a * 0.02
    head0 = skull(r0("Head"), np.array([0, 0, 1.0]), Y) - r0("Neck"); kh = 0.113 / head0[1]
    head = (local(P("Head") - P("Neck")) + uq * 0.09 + gz * 0.02) * kh; head[:, 2] += 0.015 - head0[2] * kh
    pelvis, shoulders = near(yaw(hipR) - base - turn), near(yaw(chestR) - base - turn)
    tiltH, tiltC = np.arcsin(np.clip(hipR[:, 1], -1, 1)), np.arcsin(np.clip(chestR[:, 1], -1, 1))
    chest = np.stack([np.cos(shoulders) * np.cos(tiltC), np.sin(tiltC), -np.sin(shoulders) * np.cos(tiltC)], -1)
    hipL = np.stack([np.cos(pelvis) * np.cos(tiltH), np.sin(tiltH), -np.sin(pelvis) * np.cos(tiltH)], -1)
    def bend(a, m, b):       # which way a joint points, steady even when the limb is nearly straight
        ax = unit(b - a); o = (m - a) - ax * np.sum((m - a) * ax, -1, keepdims=True)
        return unit(smooth(o, 1.5))
    ch = {}
    for side, s in (("Left", -1), ("Right", 1)):
        sh, el, ha = (local(P(side + x)) for x in ("Arm", "ForeArm", "Hand"))
        ch[side] = (hips + neck + s * chest * SHOULDER - Y * DROP + unit(el - sh) * UPPER + unit(ha - el) * FORE, bend(sh, el, ha),
                    ground(P(side + "Foot")), bend(*(local(P(side + x)) for x in ("UpLeg", "Leg", "Foot"))),
                    unit(local(P(side + "ToeBase") - P(side + "Foot")) + Y * (ankle - r0(side + "ToeBase")[1])))
    L, R = ch["Left"], ch["Right"]
    c = np.concatenate([hips, neck, head, L[0], R[0], L[2], R[2], L[1], R[1], L[3], R[3], L[4], R[4], unit(gz), waist,
                        np.stack([shoulders, pelvis, turn, tiltC, tiltH], -1)], -1).astype(np.float32)
    lo, span = c.min(0), np.maximum(1e-6, np.ptp(c, axis=0))
    ints = np.round((c - lo) / span * 65535).astype("<u2")
    out.append(struct.pack("<IIIf", kind(name), n, c.shape[1], float(wind)) + struct.pack("<f", beats) + lo.astype("<f4").tobytes()
               + span.astype("<f4").tobytes() + ints.T.tobytes())
    step = np.linalg.norm(np.diff(c[:, :21], axis=0), axis=1).max()
    slide = lambda F: 100 * 1.75 * 30 * np.median(np.linalg.norm(np.diff(F, axis=0)[F[1:, 1] < ANKLE + 0.015][:, [0, 2]], axis=1))
    print(f"{name[14:]:18} kind {kind(name)} beats {beats:.0f} lag {low:.2f} wind {wind / 2 / np.pi:.0f} biggest step {step:.3f} feet y {L[2][:,1].min():.3f} {R[2][:,1].min():.3f} hips {hips[:,1].min():.2f}-{hips[:,1].max():.2f} hand top {max(L[0][:,1].max(),R[0][:,1].max()):.2f} planted slide {slide(L[2]):.0f} cm/s facing {np.degrees(np.percentile(turn,[5,95])).round()}")
raw = struct.pack("<4sI", b"BBD1", len(out)) + b"".join(out)
z = zlib.compressobj(9, zlib.DEFLATED, -15)
data = z.compress(raw) + z.flush()
open(sys.argv[2], "wb").write(data)
print(len(out), "dances,", len(data) // 1024, "KB")
