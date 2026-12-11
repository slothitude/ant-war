extends SceneTree

## M1 Benchmark — headless simulation throughput.
## Runs the kernel for ~10 sim-seconds (200 ticks @ 20 Hz) with the M1 ant
## population (40 ants, mixed species/castes), issuing periodic move orders
## like a playing session would, and prints avg/min FPS-equivalent
## (ticks per second — how many sim ticks fit in one wall second).
## Run: godot --headless --path . --script res://tests/bench_m1.gd

const ANT_COUNT := 40
const TICK_RATE := 20.0
const BENCH_SECONDS := 10.0
const TICK := 1.0 / TICK_RATE
const WINDOW_TICKS := 20   # min-FPS window = 1 sim-second

func _initialize() -> void:
	seed(1337)

	var sim := AntSimulation.new()
	sim.tick_rate = TICK_RATE
	sim.world_bounds = Rect2(-100, -100, 200, 200)
	root.add_child(sim)

	var species_list := [AntState.Species.FIRE, AntState.Species.CARPENTER, AntState.Species.LEAF_CUTTER, AntState.Species.ARMY]
	for i in range(ANT_COUNT):
		var caste := AntState.Caste.WORKER if (i % 4) != 3 else AntState.Caste.SOLDIER
		sim.spawn_ant(species_list[i % species_list.size()], caste,
			Vector3(randf_range(-20, 20), 0, randf_range(-20, 20)), 1)

	var total_ticks := int(BENCH_SECONDS / TICK)
	var tick_ms: PackedFloat64Array = []
	var start_us := Time.get_ticks_usec()

	for t in range(total_ticks):
		# Keep the sim busy like the game: every sim-second, a quarter of
		# the colony gets a fresh move order.
		if t % int(TICK_RATE) == 0:
			for ant in sim.get_living_ants():
				if randf() < 0.25:
					sim.order_move(ant.id, Vector3(randf_range(-40, 40), 0, randf_range(-40, 40)))
		var t0 := Time.get_ticks_usec()
		sim._simulation_tick(TICK)
		tick_ms.append(float(Time.get_ticks_usec() - t0) / 1000.0)

	var wall_s := float(Time.get_ticks_usec() - start_us) / 1000000.0

	var avg_tps := float(total_ticks) / maxf(wall_s, 0.000001)
	var min_tps := INF
	var max_tick_ms := 0.0
	for w in range(0, tick_ms.size(), WINDOW_TICKS):
		var window_s := 0.0
		for ms in tick_ms.slice(w, w + WINDOW_TICKS):
			window_s += ms / 1000.0
			max_tick_ms = maxf(max_tick_ms, ms)
		if window_s > 0.0:
			min_tps = minf(min_tps, float(tick_ms.slice(w, w + WINDOW_TICKS).size()) / window_s)

	var avg_tick_ms := 0.0
	for ms in tick_ms:
		avg_tick_ms += ms
	avg_tick_ms /= float(tick_ms.size())

	print("=== ANT WAR M1 BENCHMARK ===")
	print("ants: %d (living %d)  ticks: %d  (%.1f sim-seconds @ %.0f Hz)" % [
		sim.get_ant_count(), sim.get_living_count(), total_ticks, BENCH_SECONDS, TICK_RATE])
	print("wall time: %.3f s" % wall_s)
	print("tick cost ms: avg %.3f  max %.3f" % [avg_tick_ms, max_tick_ms])
	print("FPS-equivalent (ticks/s): avg %.0f  min %.0f" % [avg_tps, min_tps])
	quit(0)

func _ready() -> void:
	pass
