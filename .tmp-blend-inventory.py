# Temp: READ-ONLY inventory of EverythingLibrary_Animals_002.blend
# Run: blender --background --python .tmp-blend-inventory.py -- <path>
# NEVER saves the .blend.
import bpy
import sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
path = argv[0] if argv else r"C:\Users\aaron\Desktop\ants\assets\animals\EverythingLibrary_Animals_002.blend"

# Open without saving anything; use a fresh data block read
bpy.ops.wm.open_mainfile(filepath=path)

print("=== BLEND FILE:", path)
print("objects:", len(bpy.data.objects))
meshes = [o for o in bpy.data.objects if o.type == "MESH"]
armatures = [o for o in bpy.data.objects if o.type == "ARMATURE"]
print("mesh objects:", len(meshes), "armatures:", len(armatures))
print("mesh data:", len(bpy.data.meshes), "materials:", len(bpy.data.materials), "actions:", len(bpy.data.actions))

print("\n=== ALL OBJECTS (name, type) ===")
for o in bpy.data.objects:
    extra = ""
    if o.type == "MESH" and o.data:
        v = len(o.data.vertices) if o.data.vertices else 0
        extra = " verts=%d" % v
    print("%-40s %-10s%s" % (o.name, o.type, extra))

print("\n=== COLLECTIONS ===")
for c in bpy.data.collections:
    print(c.name, "->", len(c.objects), "objects")
