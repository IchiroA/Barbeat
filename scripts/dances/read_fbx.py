# Reads the joints out of motion capture files, in Blender:
#   Blender -b --factory-startup -P scripts/dances/read_fbx.py -- out_folder a.fbx b.fbx ...
# Writes one .npz each: joint positions (meters; x = the dancer's right, y up, z forward), 30 a second.
import bpy, sys, os
import numpy as np
from mathutils import Vector

out, files = sys.argv[sys.argv.index("--") + 1], sys.argv[sys.argv.index("--") + 2:]
JOINTS = ["Hips", "Spine1", "Neck", "Head", "LeftArm", "LeftForeArm", "LeftHand", "RightArm", "RightForeArm", "RightHand",
          "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase"]
ours = lambda v: (-v.x, v.z, -v.y)
for f in files:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=f)
    for o in [o for o in bpy.data.objects if o.type == "MESH"]: bpy.data.objects.remove(o)
    rig = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    first, last = (int(v) for v in rig.animation_data.action.frame_range)
    # Which way the head bone's own axes point when standing straight.
    rest = (rig.matrix_world @ rig.data.bones["Head"].matrix_local).to_3x3().normalized().inverted()
    ahead, up = rest @ Vector((0, -1, 0)), rest @ Vector((0, 0, 1))
    stand = np.array([ours(rig.matrix_world @ rig.data.bones[j].head_local) for j in JOINTS])
    P, G, U = [], [], []
    for n in range(first, last + 1):
        bpy.context.scene.frame_set(n)
        m = rig.matrix_world
        P.append([ours(m @ rig.pose.bones[j].head) for j in JOINTS])
        h = (m @ rig.pose.bones["Head"].matrix).to_3x3().normalized()
        G.append(ours(h @ ahead)); U.append(ours(h @ up))
    name = os.path.splitext(os.path.basename(f))[0]
    np.savez(os.path.join(out, name + ".npz"), joints=JOINTS, pos=np.array(P), gaze=np.array(G), up=np.array(U), stand=stand,
             fps=bpy.context.scene.render.fps)
    print("READ", name, len(P))
