class_name SurfaceStage
extends RefCounted

## SURFACE STAGE — the TRUE 3D RA2 surface war builder (spec 2026-12-12 §8,
## lane SURFACE-3D). Extracted verbatim from world_controller.gd's old
## top-down else-branch so WorldController stays a thin hybrid boot:
##
##   ABOVE GROUND = this stage (terrain 200×200 + MegaKit/KayKit scatter +
##   fauna + ground collision) under the RTS camera;
##   BELOW GROUND = the 2.5D cutaway vault (UndergroundView), which the
##   hybrid boot BURIES below the terrain (CUTAWAY_BURY).
##
## The stage builder takes the WorldController (untyped `wc` — class-cache
## ordering law, same as cutaway/dig_grid) and writes its nodes into the
## controller's own fields (terrain_mesh, heightmap, ground_collision,
## directional_light, environment), so the controller's get_height_at and
## friends keep working unchanged.
##
## Also owns the HYBRID LIGHTING LAW: exactly ONE environment + ONE sun +
## ONE fill serve BOTH stages. The sun keeps UndergroundView's toon-band
## rotation (-28°, 18°) — the cutaway's ink/turf trick — and lights the
## terrain's StandardMaterial3D toon equally. The old surface (−45, 30)
## sun rotation and the buried stage's private env+sun both retire here.

# --- hybrid single-rig consts ----------------------------------------------
const SUN_ROT := Vector3(-28.0, 18.0, 0.0)   # the cutaway toon-band sun (UndergroundView law)
const SUN_ENERGY := 1.9   # one rig serves terrain + vault (1.35 left the mountains grey; the cutaway toon bands survive 1.9)
const SUN_COLOR := Color(1.0, 0.95, 0.85)   # warm dusk sun (the DirectionalLight default was flat white)
const FILL_ROT := Vector3(45.0, -30.0, 0.0)  # the old surface fill light
const FILL_COLOR := Color(0.3, 0.4, 0.5)
const FILL_ENERGY := 0.5
const AMBIENT_COLOR := Color(0.80, 0.76, 0.70)  # UndergroundView's ambient — serves the buried room
const AMBIENT_ENERGY := 0.85
const SKY_TOP := Color(0.4, 0.5, 0.7)
const SKY_HORIZON := Color(0.55, 0.6, 0.7)
# 12-12 far-shading fix: the slate ground hemisphere was the "grey mountains"
# in the shots (measured rgb(84,96,111) ≈ ground_horizon × 1.2 — a cool slate
# the warm ground albedo can never render blue-dominant under a warm sun).
# The fallback procedural sky now reads as warm dusk haze at the horizon.
const SKY_GROUND_BOTTOM := Color(0.16, 0.13, 0.09)
const SKY_GROUND_HORIZON := Color(0.42, 0.33, 0.22)
const SKY_SUN_ANGLE_MAX := 30.0
const BG_ENERGY := 1.2

# --- sky modes (ITEM 2, polish lane 12-12) ----------------------------------
# Default mode = SUNSET: the banked PolyHaven sunset_meadow HDRI (owner pick,
# diary 12-12 (8): "sunset_meadow_path HDRI = the dusk battlefield sky"). Its
# panorama carries real warm content BELOW the horizon, so the field beyond
# the 200 m map reads as dusk meadow, not the old slate-grey band.
# Toggle law: key N (chosen over piggybacking G — G is world_controller's
# camera toggle and that file belongs to another lane). The listener node is
# installed by setup_single_rig; state lives on the node, no RNG anywhere.
const SUNSET_SKY_PATH := "res://assets/polyhaven/sky_sunset_meadow_2k.hdr"
const NIGHT_SKY_PATH := "res://assets/polyhaven/sky_rogland_night_2k.hdr"
# Night: the sun goes LOW-AND-DIM in place (rotation stays the cutaway
# toon-band law), cooler moonlight; ambient drops to a faint cool wash.
const NIGHT_SUN_ENERGY := 0.5
const NIGHT_SUN_COLOR := Color(0.62, 0.72, 1.0)
const NIGHT_AMBIENT_COLOR := Color(0.38, 0.44, 0.60)
const NIGHT_AMBIENT_ENERGY := 0.35
const NIGHT_BG_ENERGY := 1.0

# --- living-ground law (GROUND lane 12-13) ----------------------------------
# The field measured as dry sand: the grass_ground bake is tan (mean
# rgb(110,96,62) — red OVER green), the whole map sits in one hue, and the
# height/slope story (valley floor → meadow → crest rock) was invisible.
# Fix = per-vertex BIOME TINT from height + slope, mottled by a moss-jitter
# noise. Ramp anchors are MEASURED on the shipped field (seed 1337, res 512):
# height p10/p50/p90 = -2.0 / 0.0 / +2.0 m; slope dot(N,UP) p50 = 0.97
# (14 deg) with the steepest 5% of cells at >= 27 deg.
const VALLEY_H := -0.6     # below: lush valley floor (p10 depth is -2 m)
const DRY_H := 0.4         # lush -> dry-meadow crossover
const ROCK_H := 1.1        # above: exposed crest rock (p90 = +2 m)
const VALLEY_TINT := Color(0.55, 0.88, 0.50)   # green-dominant (g/r ~ 1.6): the only way the dry-tan bake rgb(110,96,62) flips to a grass read when multiplied
const SLOPE_TINT := Color(0.58, 0.64, 0.36)    # dry meadow, olive-leaning
const ROCK_TINT := Color(0.45, 0.42, 0.40)     # grey-brown cliff face
const ROCK_SLOPE_DOT := 0.82  # dot(N,UP) where rock mixing starts (~35 deg)
const ROCK_SLOPE_FULL := 0.62 # fully rock below this (~52 deg)
# MOSS JITTER: warm/cool per-vertex mottling so the flat tan breaks into
# organic patches (a second, large-scale layer over the tiled turf).
const MOSS_JITTER_FREQ := 0.08    # ~12 m patch wavelength
const MOSS_JITTER_AMOUNT := 0.55
const MOSS_WARM := Color(0.72, 0.70, 0.32)   # sun-bleached dry grass
const MOSS_COOL := Color(0.38, 0.58, 0.40)   # damp shaded moss
const MOSS_JITTER_SEED := 911  # offset from wc.seed; a SEPARATE sampler so wc.noise (the height law) is never touched
# CONTOUR-BANDING kills, each measured against the .tmp-shots diag frames:
const NORMAL_MOIRE_FLOOR := 0.50    # grass normal map at 1.0 moires into ripple rings at grazing angles (diagA vs diagB: no-normal removes them; 0.4 still read textured in d2C)
const SHADOW_MAX_DISTANCE := 150.0  # 300 m shadow range = 7.3 cm texels over 4096 = contour-line acne on near-flat ground (diagA vs diagD: shadows-off erases the isolines); the RTS sightline ends ~120 m


# ------------------------------------------------------------- terrain ----

## The old world_controller._generate_terrain body, verbatim (GSCL fixes
## included): heightmap + ArrayMesh heightfield + toon soil material +
## ground trimesh collision. Fills wc.heightmap for wc.get_height_at.
static func generate_terrain(wc) -> void:
	var st = SurfaceTool.new()
	var arr_mesh = ArrayMesh.new()

	var vertices: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	var normals: Array[Vector3] = []
	var colors: Array[Color] = []
	var indices: Array[int] = []

	wc.heightmap.resize(wc.terrain_resolution * wc.terrain_resolution)

	# MOSS JITTER sampler — lives ONLY here; wc.noise stays the untouched
	# height law (the detail-noise block below mutates its frequency
	# in-place, so anything sharing the sampler would inherit that).
	var moss := FastNoiseLite.new()
	moss.seed = wc.seed + MOSS_JITTER_SEED
	moss.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	moss.frequency = MOSS_JITTER_FREQ

	# Generate heightmap
	# GSCL fix 12-11: terrain_size.x / terrain_resolution was int/int = 0 in
	# GDScript — every vertex sampled noise at (0,0) and the "hills" were a
	# flat plane. Force float division.
	var cell_x: float = float(wc.terrain_size.x) / wc.terrain_resolution
	var cell_z: float = float(wc.terrain_size.y) / wc.terrain_resolution
	for z in range(wc.terrain_resolution):
		for x in range(wc.terrain_resolution):
			var wx = (x - wc.terrain_resolution / 2.0) * cell_x
			var wz = (z - wc.terrain_resolution / 2.0) * cell_z

			# Base terrain
			var h = wc.noise.get_noise_2d(wx, wz) * 3.0

			# Detail noise
			wc.noise.frequency = 0.1
			h += wc.noise.get_noise_2d(wx, wz) * 0.5
			wc.noise.frequency = 0.02

			# Erosion-like feature
			var ridge = abs(wc.noise.get_noise_2d(wx * 0.5, wz * 0.5)) * 1.0
			h += ridge

			wc.heightmap[z * wc.terrain_resolution + x] = h

			vertices.append(Vector3(wx, h, wz))
			# 12-12 fix: int/int division collapsed every UV to (0,0) — the
			# whole terrain sampled ONE soil texel (a dark blotch) and went
			# near-black. Force float division.
			uvs.append(Vector2(float(x) / wc.terrain_resolution,
				float(z) / wc.terrain_resolution))

	# Calculate normals — 12-12 fix: proper heightfield normals, central
	# differences on the heightmap, Y weighted by cell size.
	normals.resize(vertices.size())
	for z in range(wc.terrain_resolution):
		for x in range(wc.terrain_resolution):
			var idx = z * wc.terrain_resolution + x
			var xl: float = wc.heightmap[z * wc.terrain_resolution + max(x - 1, 0)]
			var xr: float = wc.heightmap[z * wc.terrain_resolution + min(x + 1, wc.terrain_resolution - 1)]
			var zu: float = wc.heightmap[max(z - 1, 0) * wc.terrain_resolution + x]
			var zd: float = wc.heightmap[min(z + 1, wc.terrain_resolution - 1) * wc.terrain_resolution + x]
			normals[idx] = Vector3(xl - xr, 2.0 * cell_x, zu - zd).normalized()

	# BIOME VERTEX TINT (living-ground law, GROUND lane 12-13): the albedo
	# bake is dry tan (mean rgb(110,96,62), red over green), so height/slope
	# story carried no hue. Per-vertex COLOR: valley floors go lush green,
	# the mid field dry meadow, crests and steep faces rock grey-brown,
	# mottled by the moss jitter so the flat wash breaks into patches.
	# Heights + normals are already final here; the tint reads both.
	colors.resize(vertices.size())
	for z in range(wc.terrain_resolution):
		for x in range(wc.terrain_resolution):
			var idx: int = z * wc.terrain_resolution + x
			var wx: float = (x - wc.terrain_resolution / 2.0) * cell_x
			var wz: float = (z - wc.terrain_resolution / 2.0) * cell_z
			var slope_dot: float = normals[idx].dot(Vector3.UP)
			var jitter: float = moss.get_noise_2d(wx, wz)
			colors[idx] = _biome_tint(wc.heightmap[idx], slope_dot, jitter)

	# Generate indices (triangles) — 12-12 fix: Godot front faces are
	# CLOCKWISE; the old a,c,b winding made every triangle back-facing.
	for gz in range(wc.terrain_resolution - 1):
		for gx in range(wc.terrain_resolution - 1):
			var a = gz * wc.terrain_resolution + gx
			var b = gz * wc.terrain_resolution + gx + 1
			var c = (gz + 1) * wc.terrain_resolution + gx
			var d = (gz + 1) * wc.terrain_resolution + gx + 1

			indices.append(a)
			indices.append(b)
			indices.append(c)

			indices.append(b)
			indices.append(d)
			indices.append(c)

	# Use integer constants for ArrayMesh (RenderingServer constants not
	# always exposed)
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(vertices)
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(uvs)
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(normals)
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray(colors)
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(indices)
	arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	wc.terrain_mesh.mesh = arr_mesh
	print("[terrain] surfaces=", arr_mesh.get_surface_count(),
		" aabb=", arr_mesh.get_aabb(),
		" verts=", vertices.size(), " tris=", indices.size() / 3,
		" colored=", colors.size() == vertices.size(),
		" vis=", wc.terrain_mesh.is_visible_in_tree())

	# GROUND LAW (polish lane 12-12 fix): the banked polyhaven
	# grass_diff_2k.png turned out to be a GRASS-CARD ATLAS (blades on black,
	# billboard texture) — tiling it read as a black/white crazy quilt at any
	# scale. The real ground set is the blender-scenes grass_ground bake
	# (seamless mossy turf): albedo + GL normal, world-space triplanar over
	# the heightfield needs no mesh UVs; the normal map keeps slope depth.
	# (The old warm-tint toon soil assign that used to precede this was DEAD
	# — gmat overwrote it on the next line; retired after the diagnosis.)
	var gmat := StandardMaterial3D.new()
	var gdiff := Image.load_from_file(
		"res://assets/blender-scenes/grass_ground/textures/grass_ground_diff_1k.jpg")
	if gdiff != null:
		gdiff.generate_mipmaps()
		gmat.albedo_texture = ImageTexture.create_from_image(gdiff)
	else:
		gmat.albedo_color = Color(0.43, 0.38, 0.24)  # turf-missing fallback (the bake's own average)
	var gnor := Image.load_from_file(
		"res://assets/blender-scenes/grass_ground/textures/grass_ground_nor_gl_1k.exr")
	if gnor != null:
		gnor.generate_mipmaps()
		gmat.normal_enabled = true
		gmat.normal_texture = ImageTexture.create_from_image(gnor)
	gmat.roughness = 1.0
	gmat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	gmat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	# 12-13 living-ground fix: the per-vertex biome tint multiplies the turf
	# albedo — this is the switch that turns the dry tan into meadow/rock.
	gmat.vertex_color_use_as_albedo = true
	# 12-13 contour fix: the turf normal at full strength moires into ripple
	# rings at grazing angles (the far field's "topographic" banding measured
	# in the diag frames). 0.55 keeps slope depth without the rings.
	gmat.normal_scale = NORMAL_MOIRE_FLOOR
	# 12-12 far-shading fix: uv 48 tiled the 2k grass every 1/48 m ≈ 2.1 cm —
	# ~9,600 repeats across the 200 m map. The 2048-px mip chain (11 levels)
	# is exhausted by ~50 m of camera distance, so the GPU clamps far ground
	# to the 1×1 average texel: flat wash, no shading (the diary's deferred
	# "texture shimmer / grain aliasing" was the same over-tiling). uv 2 =
	# one grass tile per 0.5 m — a natural grass-carpet read up close, and
	# the far edge (100 m) still samples mip 10 of 11 (texel ≈ 0.24 mm),
	# so REAL texels survive to the horizon under the anisotropic filter.
	gmat.uv1_scale = Vector3(0.4, 0.4, 0.4)  # GROUND_TILE: one 2.5 m repeat — uv 2 magnified the tile into bilinear blur (owner: "antialiasing"; uv 48 shimmered)
	gmat.uv1_triplanar = true
	gmat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	wc.terrain_mesh.material_override = gmat

	# Collision
	var collision_shape = CollisionShape3D.new()
	var concave_polygon = ConcavePolygonShape3D.new()
	# GSCL fix 12-11: ConcavePolygonShape3D takes a flat triangle list
	var faces = PackedVector3Array()
	for idx in indices:
		faces.append(vertices[idx])
	concave_polygon.set_faces(faces)  # GSCL fix 12-11: 4.7 setter
	collision_shape.shape = concave_polygon
	wc.ground_collision.add_child(collision_shape)


# ------------------------------------------------------- biome tint ramp --

## One terrain vertex's biome tint: height band (valley lush -> dry meadow ->
## crest rock) crossed with slope (rock on steep faces), mottled by the moss
## jitter (jitter > 0 warms toward sun-bleached grass, < 0 cools toward damp
## moss). Heights are the SHIPPED height law — this only colors it.
## Static + documented so tests/test_ground.gd can pin the ramp law directly.
static func _biome_tint(h: float, slope_dot: float, jitter: float) -> Color:
	var ground := VALLEY_TINT.lerp(SLOPE_TINT,
		smoothstep(VALLEY_H, DRY_H, h))
	ground = ground.lerp(ROCK_TINT, smoothstep(DRY_H, ROCK_H, h))
	# Steep faces expose rock regardless of altitude: slope_dot falls as the
	# face steepens, so the ramp runs from FULL (cliff) down to DOT (start).
	var rock_by_slope := 1.0 - smoothstep(ROCK_SLOPE_FULL, ROCK_SLOPE_DOT,
		slope_dot)
	# Rock doesn't mottle — stone doesn't grow grass. Jitter the living
	# ground, then blend the rock over it.
	if jitter > 0.0:
		ground = ground.lerp(MOSS_WARM, jitter * MOSS_JITTER_AMOUNT)
	elif jitter < 0.0:
		ground = ground.lerp(MOSS_COOL, -jitter * MOSS_JITTER_AMOUNT)
	return ground.lerp(ROCK_TINT, rock_by_slope)


# ------------------------------------------------------------- scatter ----

## The old world_controller._scatter_nature body, verbatim: MegaKit/KayKit
## forest-floor dressing via NatureLoader (runtime GLTF, toon + ink).
static func scatter_nature(wc) -> void:
	const MK := NatureLoader.MEGAKIT
	const KK := NatureLoader.KAYKIT
	var nature_root := Node3D.new()
	nature_root.name = "Nature"
	wc.add_child(nature_root)
	var rng := RandomNumberGenerator.new()
	rng.seed = wc.seed
	# (palette, count, h_min, h_max, keep_out_radius)
	var plan := [
		[[MK + "CommonTree_2.gltf", MK + "CommonTree_3.gltf",
			MK + "CommonTree_5.gltf", KK + "Tree_1_A_Color1.gltf",
			KK + "Tree_2_B_Color1.gltf"], 18, 8.0, 14.0, 22.0, true],
		[[MK + "TwistedTree_3.gltf", MK + "TwistedTree_1.gltf"],
			2, 12.0, 18.0, 38.0, true],
		[[MK + "DeadTree_1.gltf", MK + "DeadTree_2.gltf"], 5, 9.0, 15.0, 26.0, true],
		[[MK + "Bush_Common_Flowers.gltf", MK + "Bush_Common.gltf"],
			26, 1.6, 3.4, 12.0, true],
		[[KK + "Bush_1_A_Color1.gltf", KK + "Bush_2_C_Color1.gltf",
			KK + "Bush_4_A_Color1.gltf"], 18, 0.9, 2.2, 10.0, true],
		[[MK + "Grass_Common_Tall.gltf", MK + "Grass_Wispy_Tall.gltf"],
			90, 1.4, 3.2, 0.0],
		[[MK + "Fern_1.gltf"], 8, 2.0, 3.6, 14.0, true],
		[[MK + "Mushroom_Common.gltf", MK + "Mushroom_Laetiporus.gltf"],
			16, 0.5, 1.6, 6.0],
		[[MK + "Rock_Medium_1.gltf", MK + "Rock_Medium_2.gltf",
			MK + "Rock_Medium_3.gltf"], 12, 1.2, 3.6, 16.0],
		[[KK + "Rock_3_A_Color1.gltf", KK + "Rock_3_B_Color1.gltf",
			KK + "Rock_1_A_Color1.gltf"], 10, 0.8, 2.4, 12.0],
		[[MK + "Pebble_Round_1.gltf", MK + "Pebble_Round_2.gltf",
			MK + "Pebble_Round_3.gltf"], 44, 0.3, 0.9, 3.0],
	]
	var half: float = wc.terrain_size.x * 0.5 - 6.0
	for entry in plan:
		var pal: Array = entry[0]
		var count: int = entry[1]
		var h_min: float = entry[2]
		var h_max: float = entry[3]
		var keep_out: float = entry[4]
		var soft: bool = entry.size() > 5 and entry[5]   # foliage rows: soft shading, no slate bands
		for i in range(count):
			var path: String = pal[rng.randi_range(0, pal.size() - 1)]
			var pos := Vector3.ZERO
			for _try in range(20):
				pos = Vector3(rng.randf_range(-half, half), 0.0,
					rng.randf_range(-half, half))
				if pos.length() >= keep_out:
					break
			pos.y = wc.get_height_at(pos)
			NatureLoader.spawn(nature_root, path, pos,
				rng.randf_range(h_min, h_max), rng.randf_range(0.0, 360.0),
				true, soft)


# --------------------------------------------------------------- fauna ----

## Terrain fauna (the old inline FaunaField block): creatures scattered over
## the heightfield, feet on wc.get_height_at.
static func add_terrain_fauna(wc) -> void:
	var fauna := FaunaField.new()
	fauna.name = "Fauna"
	wc.add_child(fauna)
	fauna.setup(func(x: float, z: float) -> float:
		return wc.get_height_at(Vector3(x, 0.0, z)), wc.seed + 7)


# ------------------------------------------------- legacy lighting pair ---

## The old top-down sun (guard retained: the cutaway stage owns env+lights
## in pure-cutaway mode, and the hybrid boot calls setup_single_rig instead).
static func setup_lighting(wc) -> void:
	if wc.CUTAWAY:
		return
	wc.directional_light.light_color = Color(1.0, 0.95, 0.85)
	wc.directional_light.light_energy = 2.5
	wc.directional_light.light_size = 0.1
	wc.directional_light.shadow_enabled = true
	wc.directional_light.directional_shadow_max_distance = 300.0
	wc.directional_light.shadow_normal_bias = 0.1
	wc.directional_light.shadow_bias = 0.01
	wc.directional_light.rotation_degrees = Vector3(-45, 30, 0)

	# Ambient fill light
	var fill_light = DirectionalLight3D.new()
	fill_light.light_color = Color(0.3, 0.4, 0.5)
	fill_light.light_energy = 0.5
	fill_light.rotation_degrees = Vector3(45, -30, 0)
	fill_light.shadow_enabled = false
	wc.add_child(fill_light)


## The old top-down sky environment (same guard as setup_lighting).
static func setup_environment(wc) -> void:
	if wc.CUTAWAY:
		return
	var env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky = Sky.new()
	var sky_mat = ProceduralSkyMaterial.new()  # GSCL fix 12-11: Sky.mode is Godot-3 API
	sky_mat.sky_top_color = SKY_TOP
	sky_mat.sky_horizon_color = SKY_HORIZON
	sky_mat.ground_bottom_color = SKY_GROUND_BOTTOM
	sky_mat.ground_horizon_color = SKY_GROUND_HORIZON
	sky_mat.sun_angle_max = SKY_SUN_ANGLE_MAX
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_energy_multiplier = BG_ENERGY

	# Fog: XIII look wants crisp ink lines — fog off.
	env.fog_enabled = false

	wc.environment.environment = env


# ------------------------------------------------- hybrid single rig ------

## THE HYBRID LIGHTING LAW (spec 2026-12-12 §8, SURFACE-3D): exactly ONE
## environment + ONE sun + ONE fill for the whole scene, serving both the
## terrain war and the buried vault. The sun keeps UndergroundView's
## (-28°, 18°) toon-band rotation and energy — the cutaway's ink/turf
## reading depends on it — and the terrain toon bands under it equally.
## The environment is the surface sky (the RA2 headline needs horizon +
## sun disc) carrying the cutaway's warm ambient color, so the buried room
## keeps its ambient wash. The buried stage's private env+sun are stripped
## by the controller (_strip_stage_rig) before this runs.
static func setup_single_rig(wc) -> void:
	if wc.directional_light == null:
		wc.directional_light = DirectionalLight3D.new()
		wc.directional_light.name = "DirectionalLight"
		wc.add_child(wc.directional_light)
	var sun: DirectionalLight3D = wc.directional_light
	sun.rotation_degrees = SUN_ROT
	sun.light_energy = SUN_ENERGY
	sun.light_color = SUN_COLOR
	sun.shadow_enabled = true
	# 12-13 contour fix: 300 m of shadow range spread 4096 depth texels over
	# 7.3 cm each — near-flat ground then self-shadows in thin contour lines
	# (measured: shadows-off erases the far field's isoline banding, diagA vs
	# diagD). 150 m halves the texel; the RTS sightline ends ~120 m and the
	# buried vault sits < 100 m from a surface camera, so nothing loses shade.
	sun.directional_shadow_max_distance = SHADOW_MAX_DISTANCE
	sun.shadow_normal_bias = 0.1
	sun.shadow_bias = 0.01
	sun.visible = true

	# One ambient fill (direction-only lights are global; it serves both
	# stages wherever the camera looks).
	var fill_light = DirectionalLight3D.new()
	fill_light.light_color = FILL_COLOR
	fill_light.light_energy = FILL_ENERGY
	fill_light.rotation_degrees = FILL_ROT
	fill_light.shadow_enabled = false
	wc.add_child(fill_light)

	if wc.environment == null:
		wc.environment = WorldEnvironment.new()
		wc.environment.name = "WorldEnvironment"
		wc.add_child(wc.environment)
	var env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = _sunset_sky()   # default mode = the banked dusk HDRI
	env.background_energy_multiplier = BG_ENERGY
	env.fog_enabled = false
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = AMBIENT_COLOR
	env.ambient_light_energy = AMBIENT_ENERGY
	wc.environment.environment = env

	# NIGHT MODE TOGGLE (key N): the stage installs its own input node —
	# world_controller's _input owns G (camera) and belongs to another lane.
	if wc.find_child("SkyModeToggle", false, false) == null:
		var listener := SkyModeToggle.new()
		listener.name = "SkyModeToggle"
		listener.wc = wc
		wc.add_child(listener)


# --------------------------------------------------------------- sky modes --

static var _sunset_sky_res: Sky = null
static var _sunset_sky_tried := false
static var _night_sky_res: Sky = null
static var _night_sky_tried := false

## The default SUNSET mode: the banked sunset_meadow panorama (owner pick).
## Falls back to the procedural dusk sky if the HDRI is missing from a build.
static func _sunset_sky() -> Sky:
	if not _sunset_sky_tried:
		_sunset_sky_tried = true
		_sunset_sky_res = _panorama_sky(SUNSET_SKY_PATH)
	return _sunset_sky_res

## The NIGHT mode: the banked rogland_clear_night panorama (banked 12-12 (8),
## owner: "rogland_clear_night HDRI banked for a night mode").
static func _night_sky() -> Sky:
	if not _night_sky_tried:
		_night_sky_tried = true
		_night_sky_res = _panorama_sky(NIGHT_SKY_PATH)
	return _night_sky_res

## Panorama from a banked HDRI, or the procedural dusk sky when the HDR is
## missing from a build (warned once — BG_SKY is never left empty).
## The five PolyHaven files ship as keep-mode raws (owner export law,
## diary 12-12 (8): importer="keep"), so import-pipeline load() can never
## resolve them — read the raw bytes instead. Image.load_from_file IS
## pck-aware for keep-shipped files (the same law as the grass material in
## generate_terrain and the soil-volume loader).
static func _panorama_sky(hdr_path: String) -> Sky:
	var img := Image.load_from_file(hdr_path)
	if img == null:
		push_warning("SurfaceStage: sky HDRI failed to load: " + hdr_path
			+ " — falling back to the procedural dusk sky")
		return _procedural_sky()
	var sky := Sky.new()
	var mat := PanoramaSkyMaterial.new()
	mat.panorama = ImageTexture.create_from_image(img)
	sky.sky_material = mat
	return sky

## The retired default, kept as the load fallback (ground hemisphere now
## warm-tinted — see the SKY_GROUND_* consts above).
static func _procedural_sky() -> Sky:
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = SKY_TOP
	sky_mat.sky_horizon_color = SKY_HORIZON
	sky_mat.ground_bottom_color = SKY_GROUND_BOTTOM
	sky_mat.ground_horizon_color = SKY_GROUND_HORIZON
	sky_mat.sun_angle_max = SKY_SUN_ANGLE_MAX
	sky.sky_material = sky_mat
	return sky

## THE NIGHT LAW: flip the one rig's sky + sun + ambient between the sunset
## default and the night HDRI. The sun keeps its cutaway toon-band ROTATION
## in both modes — only energy/color move. TRADE (documented per spec): the
## buried cutaway room reads the SAME sun and ambient (one-rig law, no
## private vault lights), so night dims and cools the vault with the
## surface — the two worlds dusk together, which is the honest reading.
static func set_night_mode(wc, night: bool) -> void:
	if wc.environment == null or wc.environment.environment == null \
			or wc.directional_light == null:
		return
	var env: Environment = wc.environment.environment
	var sun: DirectionalLight3D = wc.directional_light
	if night:
		env.sky = _night_sky()
		sun.light_energy = NIGHT_SUN_ENERGY
		sun.light_color = NIGHT_SUN_COLOR
		env.ambient_light_color = NIGHT_AMBIENT_COLOR
		env.ambient_light_energy = NIGHT_AMBIENT_ENERGY
		env.background_energy_multiplier = NIGHT_BG_ENERGY
	else:
		env.sky = _sunset_sky()
		sun.light_energy = SUN_ENERGY
		sun.light_color = SUN_COLOR
		env.ambient_light_color = AMBIENT_COLOR
		env.ambient_light_energy = AMBIENT_ENERGY
		env.background_energy_multiplier = BG_ENERGY


class SkyModeToggle:
	extends Node
	## Key N: sunset <-> night (surface sky modes, polish lane 12-12).
	## Lives under the WorldController; the mode bit lives here, no RNG.
	var wc: Node
	var night := false   # default mode is sunset

	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and not event.echo \
				and event.keycode == KEY_N:
			night = not night
			SurfaceStage.set_night_mode(wc, night)
