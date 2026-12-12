extends RefCounted
class_name ColonyMap

## ColonyMap — THE QUEEN'S PERMANENT MAP (spec sec 12, milestone P4)
##
## The chem field is EPHEMERAL news (PheromoneField's 30-second law: nothing
## outlives 30 s of silence). This file is what the news is FOR: when relayed
## scent reaches the queen, the colony COMMITS the decoded address to its
## permanent map — kind (food/foe/dig/rally), the §11 lat/long or x/y address,
## the discovery tick — and the map OUTLIVES the scent. Foragers and soldiers
## navigate from THIS map (the wiring of who calls it is the coordinator's).
##
## THE LOOP (owner canon): scout paints -> relay carries -> queen archives ->
## the colony navigates to the archived address -> traffic renews the scent
## -> the news is now infrastructure.
##
## THE §11 ADDRESS PROTOCOL (the wild-type dialect, decoded here):
##   FOOD %  -> coordinate 1  LONGITUDE (world x, across `world`)
##   SCOUT % -> coordinate 2  LATITUDE  (world z, down `world`)
##   ENEMY % -> FRIEND-OR-FOE flag (a quantized percent at/over MAP_FOE_PCT_MIN)
##   HOME %  -> NAME/DESCRIPTION bands: FOOD | FOE | DIG | RALLY (25% bands)
## The alphabet is the quantized percent step MAP_PCT_STEP (~2-5% per spec).
##
## DUPLICATED LAW, ON PURPOSE: this decode re-implements the §11 wild-type
## protocol locally (the lane contract: chemotaxis.gd belongs to another
## lane's build). The chemotaxis lane has since landed
## scripts/simulation/chemotaxis.gd with decode_address()/decode_label() —
## its dialect reads FRACTIONS (0..1) with a 5% quant step and foe strictly
## over 50%; THIS archive law reads RAW FIELD STRENGTHS (0..PHER_MAX) with a
## 4% alphabet and foe at/over 20%. Both are legal wild-type readings of
## spec sec 11 ("every species makes this up for itself"); the acceptance
## tests pin each law separately. The coordinator decides at merge whether
## the colony's archive adopts the chemotaxis reader — until then the
## numbers here must not be silently re-tuned.
##
## DETERMINISM: pure math, no RNG, no wall clock — the same field state, queen
## position, world rect and tick always produce a bit-identical map, and
## Dictionary iteration (insertion order) keeps the merge scan stable.

enum Kind { FOOD, FOE, DIG, RALLY }  # the §11 HOME description bands (also the entry buckets)

const KIND_FOOD := 0
const KIND_FOE := 1
const KIND_DIG := 2
const KIND_RALLY := 3

const MAP_MERGE_RADIUS := 6.0   # metres — same bucket + address inside this merges (confirmations++)
const QUEEN_SENSE_R := 4.0      # metres — how far around herself the queen can hear the news
const COMMIT_MIN := 1.0         # HOME-channel strength a food/dig address must carry to be archived
const MAP_PCT_STEP := 4.0       # the alphabet: quantized percent steps (spec sec 11, consts ~2-5%)
const MAP_FOE_PCT_MIN := 20.0   # ENEMY percent at/over this reads as the FRIEND-OR-FOE flag
const HOME_BAND_PCT := 25.0     # four equal HOME bands -> the four Kind descriptions
const MAP_STRENGTH_FLOOR := 0.001  # a committed entry never ranks at literal zero strength
const MAP_SCORE_EPS := 1e-9     # nearest() tie window
const MAP_FORGET_TICKS := 36000 # the archive's forgetting horizon: NONE (the map is permanent)

# THE QUEEN'S EAR: nine deterministic sample points (centre + the 4 cardinals
# + the 4 diagonals) at HALF the sense radius. On the field's default 2 m
# grid that pitch (2 m cardinals, 2.83 m diagonals, all inside QUEEN_SENSE_R)
# covers exactly her own cell and the 8 cells around her — the block she can
# hear. Offsets are unit vectors; commit() scales them by QUEEN_SENSE_R.
const QUEEN_SAMPLES: Array = [
	Vector3(0.0, 0.0, 0.0),
	Vector3(0.5, 0.0, 0.0), Vector3(-0.5, 0.0, 0.0),
	Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, -0.5),
	Vector3(0.5, 0.0, 0.5), Vector3(-0.5, 0.0, 0.5),
	Vector3(0.5, 0.0, -0.5), Vector3(-0.5, 0.0, -0.5),
]

## THE ARCHIVE LAW: sample the field around the queen, decode each read as a
## §11 address, and commit every decoded address the archive law accepts.
##
## map shape: a Dictionary keyed by ROUNDED ADDRESS ("kind:qx:qz" — the entry's
## bucket plus its address quantized to the merge grid). Values are entries:
##   { kind: int, pos: Vector2 (decoded world coords), discovered_tick: int,
##     confirmations: int, foe: bool, strength: float }
## plus, if counter-intel ever strikes it: { lost: bool, lost_tick: int }.
## Returns the same map Dictionary (pass it back next commit).
##
## THE COMMIT GATE: an address is archived when its FRIEND-OR-FOE flag reads
## foe (the colony records danger whoever strong the description is), OR when
## its HOME description band is FOOD or DIG with raw strength over COMMIT_MIN.
## RALLY and unflagged FOE-band addresses are news without a commit law yet.
static func commit(map: Dictionary, queen_pos: Vector3, field, world: Rect2, commit_tick: int) -> Dictionary:
	if field == null:
		return map  # no field, no news — the archive stays as it is
	var pher_max: float = float(field.PHER_MAX)
	var heard: Dictionary = {}  # this commit's one-hearing ledger (see _commit_one)
	for s in range(QUEEN_SAMPLES.size()):
		var offset: Vector3 = QUEEN_SAMPLES[s] * QUEEN_SENSE_R
		var chem: Dictionary = field.read(queen_pos + offset)
		var decoded: Dictionary = decode_read(chem, pher_max, world)
		var kind: int = int(decoded["kind"])
		var foe: bool = bool(decoded["foe"])
		var home_strength: float = float(decoded["home_strength"])
		if not foe and not ((kind == Kind.FOOD or kind == Kind.DIG) and home_strength > COMMIT_MIN):
			continue  # below the archive law — the queen does not keep it
		_commit_one(map, heard, decoded["pos"], kind, foe, home_strength, commit_tick)
	return map

## One address into the map: merge into the nearest same-bucket entry inside
## MAP_MERGE_RADIUS (confirmations++, the discovery point and tick stay FIRST
## hear, the foe flag ORs — evidence is never un-seen, strength refreshes to
## the latest news), else open a new entry under its rounded-address key.
## THE QUEEN HEARD IT ONCE: every sample of one commit() call shares that one
## hearing — `heard` (keyed by map key, held only inside that call) makes
## confirmations count commit CALLS (separate news arrivals), not samples.
static func _commit_one(map: Dictionary, heard: Dictionary, addr: Vector2, kind: int,
		foe: bool, home_strength: float, commit_tick: int) -> void:
	for key in map:
		var entry: Dictionary = map[key]
		if int(entry["kind"]) != kind:
			continue  # buckets never mix: food does not become dig by standing near it
		if Vector2(entry["pos"]).distance_to(addr) > MAP_MERGE_RADIUS:
			continue
		if not heard.has(key):
			entry["confirmations"] = int(entry["confirmations"]) + 1
			heard[key] = true
		entry["foe"] = bool(entry["foe"]) or foe
		entry["strength"] = home_strength
		return
	# No earful nearby: a fresh page in the atlas.
	var key := "%d:%d:%d" % [kind, roundi(addr.x / MAP_MERGE_RADIUS), roundi(addr.y / MAP_MERGE_RADIUS)]
	map[key] = {
		"kind": kind,
		"pos": addr,
		"discovered_tick": commit_tick,
		"confirmations": 1,
		"foe": foe,
		"strength": home_strength,
	}
	heard[key] = true

## THE §11 DECODE — the wild-type address protocol, duplicated here (see the
## header). chem is the field's 4-vector read keyed by the PheromoneField
## Channel ordinals (0 FOOD / 1 ENEMY / 2 HOME / 3 SCOUT, the spec's roles).
## Returns { pos: Vector2, kind: int, foe: bool, home_strength: float }.
static func decode_read(chem: Dictionary, pher_max: float, world: Rect2) -> Dictionary:
	var pct_food := _quantized_pct(float(chem.get(0, 0.0)), pher_max)
	var pct_scout := _quantized_pct(float(chem.get(3, 0.0)), pher_max)
	var pct_home := _quantized_pct(float(chem.get(2, 0.0)), pher_max)
	var pct_enemy := _quantized_pct(float(chem.get(1, 0.0)), pher_max)
	# Coordinates: the quantized percent IS the normalized address across the
	# world rect (FOOD = longitude/x, SCOUT = latitude/z — spec sec 11).
	var pos := Vector2(
		world.position.x + pct_food / 100.0 * world.size.x,
		world.position.y + pct_scout / 100.0 * world.size.y)
	# Description: four equal HOME bands in enum order FOOD | FOE | DIG | RALLY.
	var kind: int = clampi(floori(pct_home / HOME_BAND_PCT), 0, 3)
	# FRIEND-OR-FOE: the ENEMY percent is the flag, at/over the quantized floor.
	var foe: bool = pct_enemy >= MAP_FOE_PCT_MIN
	return {
		"pos": pos,
		"kind": kind,
		"foe": foe,
		"home_strength": float(chem.get(2, 0.0)),
	}

## One channel's raw strength -> the quantized alphabet percent (band centre).
static func _quantized_pct(strength: float, pher_max: float) -> float:
	var raw: float = clampf(strength / maxf(pher_max, 0.001) * 100.0, 0.0, 100.0)
	var steps: int = floori(raw / MAP_PCT_STEP)
	return clampf((float(steps) + 0.5) * MAP_PCT_STEP, 0.0, 100.0)

## THE NAVIGATION READ: the entry of `kind` the colony should walk to — the
## strongest-and-nearest by the wild-type score
##   score = confirmations * strength / (1 + distance in metres)
## (a well-confirmed address nearby beats a bare whisper far away). Ties
## (inside MAP_SCORE_EPS) fall to the EARLIER discovery — first news wins.
## Counter-intel: entries marked lost are skipped (struck from navigation,
## kept in the atlas). No match -> {} (the caller keeps its stock behavior).
static func nearest(map: Dictionary, kind: int, from: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_score := -INF
	for key in map:
		var entry: Dictionary = map[key]
		if int(entry["kind"]) != kind or bool(entry.get("lost", false)):
			continue
		var dist: float = Vector2(entry["pos"]).distance_to(Vector2(from.x, from.z))
		var score: float = float(entry["confirmations"]) \
				* maxf(float(entry["strength"]), MAP_STRENGTH_FLOOR) / (1.0 + dist)
		var earlier: bool = best.is_empty() \
				or int(entry["discovered_tick"]) < int(best["discovered_tick"])
		if score > best_score + MAP_SCORE_EPS:
			best = entry
			best_score = score
		elif score >= best_score - MAP_SCORE_EPS and earlier:
			best = entry
			best_score = maxf(best_score, score)
	return best

## THE PERMANENCE LAW: a deliberate no-op. The queen's map does NOT forget —
## scent death (the field's 30-second expiry) never erases an archived
## address; MAP_FORGET_TICKS is kept so a future soft-fade law can slot in
## without changing the call. Returns the map unchanged.
static func stale_prune(map: Dictionary, _tick_now: int, _forget_ticks: int = MAP_FORGET_TICKS) -> Dictionary:
	return map

## COUNTER-INTEL SEAM (for the espionage war of spec sec 11): stamp an entry
## as lost — poisoned, destroyed, or disproven. The atlas RETAINS it (the map
## is permanent, losses included) but navigation stops aiming there. Callers
## hold the entry reference they got from nearest()/commit(); the stamp lands
## on the stored dict itself.
static func mark_lost(entry: Dictionary, lost_tick: int) -> void:
	entry["lost"] = true
	entry["lost_tick"] = lost_tick
