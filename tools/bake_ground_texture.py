# Bake the ANT WAR ground texture in Blender (headless).
# Run:
#   "C:/Program Files/Blender Foundation/Blender 5.0/blender.exe" ^
#     --background --factory-startup --python tools/bake_ground_texture.py
#
# Builds a soil material (FBM noise -> color ramp + Voronoi grain), bakes it
# through Cycles (CPU) to a single 2048x2048 PNG that maps 1:1 over the whole
# terrain in Godot (UV 0..1 across the map — unique detail, no tiling seams).

import os
import bpy

OUT_DIR = r"C:\Users\aaron\Desktop\ants\assets\ground"
OUT_PATH = os.path.join(OUT_DIR, "ground_soil.png")
SIZE = 2048
SAMPLES = 16

os.makedirs(OUT_DIR, exist_ok=True)

# --- fresh scene -----------------------------------------------------------
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = SAMPLES
scene.cycles.use_denoising = False

# --- ground plane (UV 0..1 across the whole image) -------------------------
bpy.ops.mesh.primitive_plane_add(size=2)
plane = bpy.context.active_object
plane.name = "GroundBakePlane"

# --- soil material ---------------------------------------------------------
mat = bpy.data.materials.new("SoilBake")
mat.use_nodes = True
nt = mat.node_tree
nt.nodes.clear()
out = nt.nodes.new("ShaderNodeOutputMaterial")

# UV-driven coordinates
uv = nt.nodes.new("ShaderNodeUVMap")

# Large-scale patchiness: FBM noise (mid-frequency so patches stay small)
big = nt.nodes.new("ShaderNodeTexNoise")
big.inputs["Scale"].default_value = 7.0
big.inputs["Detail"].default_value = 8.0
big.inputs["Roughness"].default_value = 0.62

# Main soil tone ramp: dark humus -> loam -> dry sand
ramp = nt.nodes.new("ShaderNodeValToRGB")
ramp.color_ramp.interpolation = 'B_SPLINE'
ramp.color_ramp.elements[0].position = 0.28
ramp.color_ramp.elements[0].color = (0.086, 0.062, 0.043, 1.0)   # humus
e1 = ramp.color_ramp.elements.new(0.55)
e1.color = (0.212, 0.161, 0.106, 1.0)                            # loam
e2 = ramp.color_ramp.elements.new(0.82)
e2.color = (0.451, 0.376, 0.251, 1.0)                            # dry sand

# Fine grain: tight voronoi darkening + slight bright speckle
grain = nt.nodes.new("ShaderNodeTexVoronoi")
grain.inputs["Scale"].default_value = 480.0
grain.feature = 'F1'
grain.distance = 'EUCLIDEAN'

grain_dark = nt.nodes.new("ShaderNodeMixRGB")
grain_dark.blend_type = 'MULTIPLY'
grain_dark.inputs["Fac"].default_value = 0.45

speck = nt.nodes.new("ShaderNodeTexNoise")
speck.inputs["Scale"].default_value = 750.0
speck.inputs["Detail"].default_value = 5.0
speck.inputs["Roughness"].default_value = 0.72

speck_add = nt.nodes.new("ShaderNodeMixRGB")
speck_add.blend_type = 'ADD'
speck_add.inputs["Fac"].default_value = 0.1

# Emission = the color we bake (diffuse color, no lighting dependence)
emit = nt.nodes.new("ShaderNodeEmission")

nt.links.new(uv.outputs["UV"], big.inputs["Vector"])
nt.links.new(uv.outputs["UV"], grain.inputs["Vector"])
nt.links.new(uv.outputs["UV"], speck.inputs["Vector"])
nt.links.new(big.outputs["Fac"], ramp.inputs["Fac"])
nt.links.new(ramp.outputs["Color"], grain_dark.inputs["Color1"])
nt.links.new(grain.outputs["Color"], grain_dark.inputs["Color2"])
nt.links.new(grain_dark.outputs["Color"], speck_add.inputs["Color1"])
nt.links.new(speck.outputs["Color"], speck_add.inputs["Color2"])
nt.links.new(speck_add.outputs["Color"], emit.inputs["Color"])
nt.links.new(emit.outputs["Emission"], out.inputs["Surface"])
plane.data.materials.append(mat)

# --- bake target image ------------------------------------------------------
img = bpy.data.images.new("SoilBakeImg", SIZE, SIZE, alpha=False)
node = nt.nodes.new("ShaderNodeTexImage")
node.image = img
node.select = True
nt.nodes.active = node

# --- bake (EMIT: bake the material's own color, no lights needed) ----------
bpy.ops.object.select_all(action='DESELECT')
plane.select_set(True)
bpy.context.view_layer.objects.active = plane
bpy.ops.object.bake(type='EMIT', use_selected_to_active=False)

img.filepath_raw = OUT_PATH
img.file_format = 'PNG'
img.save()
print("BAKED ->", OUT_PATH)
