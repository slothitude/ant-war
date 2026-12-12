extends SceneTree

## LIVING GROUND tests (GROUND lane 12-13). Headless-safe:
##   godot --headless --path . --script res://tests/test_ground.gd
## Expected output: GROUND TESTS: PASS
##
## Pins the living-ground law on the terrain heightfield:
##   - BIOME TINT LAW: every terrain vertex carries a COLOR; valley floors
##     are green-dominant, the mid field dry meadow, crests AND steep faces
##     rock grey-brown; the moss jitter mottles but never leaves [0,1].
##   - HEIGHT LAW UNTOUCHED: the tint colors the SHIPPED height recipe — the
##     heightmap still matches a direct recompute, and wc.noise (the shared
##     height sampler) keeps its resting frequency after the moss sampler
##     has run.
##   - MATERIAL LAW: vertex_color_use_as_albedo is ON (the tint reaches the
##     shader), the turf triplanar + GL normal stay wired (no regression of
##     the 12-12 ground law), the normal map sits at the moire floor.
##   - SHADOW LAW: the sun's shadow range is the acne-fix distance.
##   - DETERMINISM: same seed -> byte-identical colors (no RNG in the tint).
##
## Boot-law tests use LIGHT scene construction at terrain_resolution 16 (the
## same shape as test_surface3d.gd's make_light_boot; GLTF scatter excluded).

const WCScript := preload("res://scripts/world/world_controller.gd")
const SurfaceStageScript := preload("res://scripts/presentation/surface_stage.gd")

var test_count: int = 0
var passed_count: int = 0
var failed_tests: Array[String] = []


func _initialize() -> void:
	# Headless SceneTree scripts enter _initialize BEFORE the root window is
	# in a tree (repo law) — run on the first idle frame.
	call_deferred("_run_suite")


func _run_suite() -> void:
	run_tests()


func run_tests() -> void:
	print("=== ANT WAR GROUND (LIVING GROUND) TESTS ===")

	test_biome_ramp_law()
	test_biome_jitter_law()
	test_biome_tint_stays_in_range()
	test_height_law_untouched()
	test_noise_sampler_resting_state()
	test_mesh_carries_vertex_colors()
	test_valley_green_exists_on_field()
	test_material_law()
	test_shadow_distance_law()
	test_determinism()

	print("\n=== RESULTS ===")
	print("Tests run: " + str(test_count))
	print("Passed: " + str(passed_count))
	print("Failed: " + str(failed_tests.size()))

	if failed_tests.size() == 0:
		print("GROUND TESTS: PASS")
		quit(0)
	else:
		for ft in failed_tests:
			print("FAIL: " + ft)
		print("GROUND TESTS: FAIL")
		quit(1)


func assert_true(condition: bool, test_name: String, message: String = "") -> void:
	test_count += 1
	if condition:
		passed_count += 1
		print("[PASS] " + test_name)
	else:
		failed_tests.append(test_name + ": " + message)
		print("[FAIL] " + test_name + " - " + message)


func assert_near(actual: float, expected: float, tol: float,
		test_name: String) -> void:
	assert_true(absf(actual - expected) <= tol, test_name,
		"Expected ~" + str(expected) + ", got " + str(actual))


func assert_equal(actual: Variant, expected: Variant, test_name: String) -> void:
	assert_true(actual == expected, test_name,
		"Expected " + str(expected) + ", got " + str(actual))


func assert_color_near(actual: Color, expected: Color, tol: float,
		test_name: String) -> void:
	assert_true(absf(actual.r - expected.r) <= tol \
		and absf(actual.g - expected.g) <= tol \
		and absf(actual.b - expected.b) <= tol, test_name,
		"Expected ~%s, got %s" % [expected, actual])


# ------------------------------------------------------- biome tint ramp --

## Ramp anchors are EXACT at the band boundaries with a flat slope and no
## jitter, so the constants are pinned without duplicating the ramp math.
func test_biome_ramp_law() -> void:
	# Flat-slope dot comfortably above ROCK_SLOPE_DOT -> no rock by slope.
	var flat := SurfaceStageScript.ROCK_SLOPE_DOT + 0.05
	# Valley floor (h at/below VALLEY_H) is the lush green tint itself.
	assert_color_near(
		SurfaceStageScript._biome_tint(SurfaceStageScript.VALLEY_H, flat, 0.0),
		SurfaceStageScript.VALLEY_TINT, 0.001, "test_valley_tint_is_lush_green")
	# And it is actually GREEN: green dominates red and blue.
	var v: Color = SurfaceStageScript.VALLEY_TINT
	assert_true(v.g > v.r and v.g > v.b, "test_valley_tint_green_dominant",
		str(v))
	# Mid-band boundary is the dry meadow tint.
	assert_color_near(
		SurfaceStageScript._biome_tint(SurfaceStageScript.DRY_H, flat, 0.0),
		SurfaceStageScript.SLOPE_TINT, 0.001, "test_mid_band_is_dry_meadow")
	# Crest height is fully rock.
	assert_color_near(
		SurfaceStageScript._biome_tint(SurfaceStageScript.ROCK_H, flat, 0.0),
		SurfaceStageScript.ROCK_TINT, 0.001, "test_crest_height_is_rock")
	# Green drains as the land rises: g is strictly decreasing across bands.
	var g_low: float = SurfaceStageScript._biome_tint(
		SurfaceStageScript.VALLEY_H, flat, 0.0).g
	var g_mid: float = SurfaceStageScript._biome_tint(
		SurfaceStageScript.DRY_H, flat, 0.0).g
	var g_high: float = SurfaceStageScript._biome_tint(
		SurfaceStageScript.ROCK_H, flat, 0.0).g
	assert_true(g_low > g_mid and g_mid > g_high,
		"test_green_drains_with_height",
		"g %s -> %s -> %s" % [g_low, g_mid, g_high])


func test_biome_jitter_law() -> void:
	var flat := SurfaceStageScript.ROCK_SLOPE_DOT + 0.05
	# Jitter cases ride DRY_H, where the base band tint is EXACTLY
	# SLOPE_TINT (the height ramp's crossover anchor).
	var band_h: float = SurfaceStageScript.DRY_H
	# Full jitter never reaches the anchor colors: mottled, not repainted.
	var warm: Color = SurfaceStageScript._biome_tint(band_h, flat, 1.0)
	var cool: Color = SurfaceStageScript._biome_tint(band_h, flat, -1.0)
	assert_color_near(warm,
		SurfaceStageScript.SLOPE_TINT.lerp(SurfaceStageScript.MOSS_WARM,
			SurfaceStageScript.MOSS_JITTER_AMOUNT), 0.001,
		"test_warm_jitter_pulls_toward_moss_warm")
	assert_color_near(cool,
		SurfaceStageScript.SLOPE_TINT.lerp(SurfaceStageScript.MOSS_COOL,
			SurfaceStageScript.MOSS_JITTER_AMOUNT), 0.001,
		"test_cool_jitter_pulls_toward_moss_cool")
	assert_true(warm != cool, "test_jitter_opposites_differ")
	# Jitter is anchored: 0 returns the band tint unchanged (no bias drift).
	var back: Color = SurfaceStageScript._biome_tint(band_h, flat, 0.0)
	assert_color_near(back, SurfaceStageScript.SLOPE_TINT, 0.001,
		"test_zero_jitter_is_the_band_tint")
	# ROCK is not mottled: a full-cliff slope returns the rock tint for any
	# jitter (stone doesn't grow grass).
	assert_color_near(
		SurfaceStageScript._biome_tint(band_h,
			SurfaceStageScript.ROCK_SLOPE_FULL - 0.01, 1.0),
		SurfaceStageScript.ROCK_TINT, 0.001, "test_rock_ignores_jitter")
	# Steep face exposes rock regardless of altitude.
	assert_color_near(
		SurfaceStageScript._biome_tint(band_h,
			SurfaceStageScript.ROCK_SLOPE_FULL - 0.01, 0.0),
		SurfaceStageScript.ROCK_TINT, 0.001,
		"test_steep_face_is_rock_at_any_height")


func test_biome_tint_stays_in_range() -> void:
	# The whole ramp surface (height x slope x jitter corners) stays within
	# the [0,1] RGBA box a vertex color stream can carry.
	var ok := true
	var bad := ""
	for h in [-3.0, -0.6, 0.0, 0.4, 0.8, 1.1, 3.5]:
		for dot in [0.3, 0.62, 0.72, 0.82, 1.0]:
			for j in [-1.0, -0.3, 0.0, 0.3, 1.0]:
				var c: Color = SurfaceStageScript._biome_tint(h, dot, j)
				if c.r < 0.0 or c.r > 1.0 or c.g < 0.0 or c.g > 1.0 \
						or c.b < 0.0 or c.b > 1.0 or c.a != 1.0:
					ok = false
					bad = "h=%s dot=%s j=%s -> %s" % [h, dot, j, c]
	assert_true(ok, "test_tint_stays_in_byte_range", bad)


# ---------------------------------------------------- height law intact --

## The tint colors the heightfield; it must never REWRITE it. Recompute the
## shipped noise recipe at a few sample vertices and compare.
func test_height_law_untouched() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var res: int = wc.terrain_resolution
	var cell_x: float = float(wc.terrain_size.x) / res
	var cell_z: float = float(wc.terrain_size.y) / res
	# A fresh sampler driven exactly like the build loop (including the
	# detail-noise frequency mutation) is the height law's reference twin.
	var ref := FastNoiseLite.new()
	ref.seed = 1337
	ref.noise_type = FastNoiseLite.TYPE_SIMPLEX
	ref.frequency = 0.02
	ref.fractal_type = FastNoiseLite.FRACTAL_FBM
	ref.fractal_octaves = 4
	ref.fractal_lacunarity = 2.0
	ref.fractal_gain = 0.5
	var ok := true
	var bad := ""
	for probe in [[3, 3], [8, 5], [2, 12], [13, 9]]:
		var x: int = probe[0]
		var z: int = probe[1]
		var wx: float = (x - res / 2.0) * cell_x
		var wz: float = (z - res / 2.0) * cell_z
		var h: float = ref.get_noise_2d(wx, wz) * 3.0
		ref.frequency = 0.1
		h += ref.get_noise_2d(wx, wz) * 0.5
		ref.frequency = 0.02
		h += absf(ref.get_noise_2d(wx * 0.5, wz * 0.5)) * 1.0
		var built: float = wc.heightmap[z * res + x]
		if absf(built - h) > 0.0001:
			ok = false
			bad = "at (%d,%d) built %s vs law %s" % [x, z, built, h]
	assert_true(ok, "test_heightmap_matches_shipped_noise_law", bad)
	assert_near(wc.get_height_at(Vector3(0.0, 0.0, 0.0)),
		wc.heightmap[(res / 2) * res + (res / 2)], 0.01,
		"test_get_height_at_still_reads_heightmap")
	rig["boot"].free()


func test_noise_sampler_resting_state() -> void:
	# The moss tint uses its OWN sampler; the shared wc.noise must end the
	# build at its resting frequency (the height law's config), or anything
	# sampling it afterwards inherits a mutation.
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	assert_near(wc.noise.frequency, 0.02, 0.0001,
		"test_wc_noise_frequency_rests_at_height_law")
	assert_equal(wc.noise.fractal_octaves, 4, "test_wc_noise_octaves_untouched")
	rig["boot"].free()


# ------------------------------------------------------- mesh + material --

func test_mesh_carries_vertex_colors() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var arrays: Array = wc.terrain_mesh.mesh.surface_get_arrays(0)
	var colors_v: Variant = arrays[Mesh.ARRAY_COLOR]
	assert_true(colors_v != null, "test_mesh_has_color_array")
	if colors_v == null:
		rig["boot"].free()
		return
	var colors: PackedColorArray = colors_v
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	assert_equal(colors.size(), verts.size(),
		"test_color_count_matches_vertex_count")
	var in_range := true
	for c in colors:
		if c.r < 0.0 or c.r > 1.0 or c.g < 0.0 or c.g > 1.0 \
				or c.b < 0.0 or c.b > 1.0:
			in_range = false
			break
	assert_true(in_range, "test_mesh_colors_in_byte_range")
	# The field must actually VARY (the flat single-hue wash is the bug).
	var distinct := 0
	var first: Color = colors[0]
	for c in colors:
		if absf(c.r - first.r) > 0.01 or absf(c.g - first.g) > 0.01:
			distinct += 1
			if distinct >= 2:
				break
	assert_true(distinct >= 2, "test_mesh_colors_vary_across_field")
	rig["boot"].free()


func test_valley_green_exists_on_field() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	# The field's deepest floor (p10 ≈ -2 m, well under VALLEY_H) must have
	# produced green-dominant vertices: the grass READ is the point.
	var arrays: Array = wc.terrain_mesh.mesh.surface_get_arrays(0)
	var colors_v: Variant = arrays[Mesh.ARRAY_COLOR]
	assert_true(colors_v != null, "test_field_colors_present")
	if colors_v == null:
		rig["boot"].free()
		return
	var colors: PackedColorArray = colors_v
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var green_found := false
	for i in range(colors.size()):
		if verts[i].y <= SurfaceStageScript.VALLEY_H and colors[i].g > colors[i].r:
			green_found = true
			break
	assert_true(green_found, "test_a_valley_vertex_reads_green")
	# And crest vertices read rock: grey-brown, r >= g.
	var rock_found := false
	for i in range(colors.size()):
		if verts[i].y >= SurfaceStageScript.ROCK_H \
				and colors[i].r >= colors[i].g \
				and colors[i].b >= colors[i].g - 0.05:
			rock_found = true
			break
	assert_true(rock_found, "test_a_crest_vertex_reads_rock")
	rig["boot"].free()


func test_material_law() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	var gmat: StandardMaterial3D = wc.terrain_mesh.material_override
	assert_true(gmat != null, "test_terrain_material_exists")
	if gmat == null:
		rig["boot"].free()
		return
	assert_true(gmat.vertex_color_use_as_albedo,
		"test_vertex_color_reaches_albedo")
	assert_true(gmat.uv1_triplanar, "test_turf_triplanar_stays_wired")
	assert_true(gmat.normal_enabled, "test_gl_normal_map_stays_wired")
	assert_near(gmat.normal_scale, SurfaceStageScript.NORMAL_MOIRE_FLOOR,
		0.001, "test_normal_scale_at_moire_floor")
	assert_true(gmat.albedo_texture != null,
		"test_grass_ground_diffuse_still_loaded")
	assert_true(gmat.texture_filter
		== BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
		"test_anisotropic_filter_stays_on")
	rig["boot"].free()


func test_shadow_distance_law() -> void:
	var rig: Dictionary = make_light_boot()
	var wc = rig["wc"]
	assert_near(wc.directional_light.directional_shadow_max_distance,
		SurfaceStageScript.SHADOW_MAX_DISTANCE, 0.001,
		"test_sun_shadow_range_is_acne_fix_distance")
	rig["boot"].free()


func test_determinism() -> void:
	# Same seed twice -> byte-identical vertex colors (no RNG in the tint;
	# the moss sampler is seed-derived).
	var rig_a: Dictionary = make_light_boot()
	var colors_a: PackedColorArray = rig_a["wc"].terrain_mesh.mesh \
		.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	rig_a["boot"].free()
	var rig_b: Dictionary = make_light_boot()
	var colors_b: PackedColorArray = rig_b["wc"].terrain_mesh.mesh \
		.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	rig_b["boot"].free()
	assert_equal(colors_a.size(), colors_b.size(),
		"test_determinism_same_color_count")
	var same := colors_a.size() == colors_b.size()
	if same:
		for i in range(colors_a.size()):
			if colors_a[i] != colors_b[i]:
				same = false
				break
	assert_true(same, "test_determinism_identical_colors")


# ------------------------------------------------------------- rig --------

## Light boot at terrain_resolution 16 (test_surface3d.gd shape): the
## controller + its stage targets + the noise rig, no GLTF scatter.
func make_light_boot() -> Dictionary:
	var boot := Node3D.new()
	boot.name = "GroundBoot"
	root.add_child(boot)

	var wc = WCScript.new()
	wc.name = "WorldController"
	boot.add_child(wc)

	var terrain_mesh := MeshInstance3D.new()
	terrain_mesh.name = "TerrainMesh"
	boot.add_child(terrain_mesh)
	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight"
	boot.add_child(sun)
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	boot.add_child(we)
	var ground := StaticBody3D.new()
	ground.name = "GroundCollision"
	boot.add_child(ground)

	wc.terrain_mesh = terrain_mesh
	wc.directional_light = sun
	wc.environment = we
	wc.ground_collision = ground
	# The noise rig lives in WC._initialize (which the light boot skips) —
	# replicate it so the heightfield builder has its sampler.
	var terrain_noise := FastNoiseLite.new()
	terrain_noise.seed = 1337
	terrain_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	terrain_noise.frequency = 0.02
	terrain_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	terrain_noise.fractal_octaves = 4
	terrain_noise.fractal_lacunarity = 2.0
	terrain_noise.fractal_gain = 0.5
	wc.noise = terrain_noise
	wc.terrain_size = Vector2i(200, 200)
	wc.terrain_resolution = 16

	SurfaceStageScript.generate_terrain(wc)
	SurfaceStageScript.setup_single_rig(wc)
	return {"boot": boot, "wc": wc}
