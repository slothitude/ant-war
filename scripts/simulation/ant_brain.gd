extends RefCounted
class_name AntBrain

## AntBrain — a brain_v0 neural net that scores decision-gate candidates
## (spec docs/superpowers/specs/2026-12-12-agent-battle-arena-spec.md sec 1+2,
## milestone N2). Pure data + math: no Godot node dependencies, runs headless.
##
## brain_v0 JSON:
##   format "brain_v0" · name · role in {worker, soldier, queen}
##   inputs[]  — net input names; length must equal layers[0]
##   layers[]  — per-layer widths; last must equal outputs.size()
##   hidden_activation relu|tanh · output_activation softmax (the v0 score law)
##   outputs[] — a subset of the sim's closed-enum candidate names
##   weights   — {l0..lN}, row-major [in][out] float matrices
##   biases    — {l0..lN}, one float per column
##
## THE SCORING SEAM (spec sec 2): gates build closed-enum candidate dicts
## (e.g. Combat.build_threat_candidates -> {IGNORE: 0.0, ENGAGE: 2.4, ...}).
## score() runs features -> MLP -> softmax and the softmax value of a
## candidate's NAME becomes that candidate's score; candidates the net does
## not output keep their floor score. Sub-floor keeps the previous task — the
## sim's candidate law stays authoritative (a brain may only RANK candidates
## the gate built; it can never invent an illegal task).
##
## stock_score(candidates) is the identity: today's hand-written confidence
## laws ARE the stock brain. Deterministic by law: no randomness, no time.

const FORMAT_ID: String = "brain_v0"
const ROLES: Array[String] = ["worker", "soldier", "queen"]
const HIDDEN_ACTIVATIONS: Array[String] = ["relu", "tanh"]
const OUTPUT_ACTIVATION: String = "softmax"  # v0: softmax value -> score

# The closed-enum candidate names the sim's gates build (AntState.Task +
# Combat.ThreatDecision). A brain's outputs must be a subset of these.
const TASK_NAMES: Array[String] = [
	"IDLE", "MOVE", "FORAGE", "BUILD", "ATTACK", "DEFEND", "NURSE", "DIG",
]
const THREAT_NAMES: Array[String] = ["IGNORE", "ENGAGE", "RETREAT", "ALARM"]

var source_path: String = ""
var brain_name: String = ""
var role: String = "worker"
var inputs: Array[String] = []
var layers: Array[int] = []
var hidden_activation: String = "relu"
var output_activation: String = OUTPUT_ACTIVATION
var outputs: Array[String] = []
var weights: Array = []  # weights[i]: layers[i] rows of layers[i+1] floats
var biases: Array = []   # biases[i]: layers[i+1] floats


## Load + validate a brain_v0 file. push_error + null on any bad file —
## a broken brain must never silently become the stock brain.
static func from_json_file(path: String) -> AntBrain:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("AntBrain: cannot open brain file %s (error %d)" % [
			path, FileAccess.get_open_error()])
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed == null or not (parsed is Dictionary):
		push_error("AntBrain: %s is not a JSON object" % path)
		return null
	# Self-load by path, not by the class_name identifier: a fresh script is
	# not in the project's global class cache until an editor scan runs, and
	# headless script runs never scan — referencing "AntBrain" as an
	# expression would fail to compile there (same reason world_controller
	# loads colony_ai.gd by path).
	var brain = load("res://scripts/simulation/ant_brain.gd").from_dict(parsed)
	if brain == null:
		return null  # from_dict already pushed the specific error
	brain.source_path = path
	return brain


## Validate a brain_v0 dictionary and build the net from it. push_error + null
## on any malformed shape (spec sec 1 laws enforced here, once).
static func from_dict(data: Dictionary) -> AntBrain:
	var format: String = str(data.get("format", ""))
	if format == "":
		push_error("AntBrain: missing \"format\"")
		return null
	if format != FORMAT_ID:
		push_error("AntBrain: unsupported format \"%s\" (want \"%s\")" % [format, FORMAT_ID])
		return null
	var role: String = str(data.get("role", ""))
	if role == "":
		push_error("AntBrain: missing \"role\"")
		return null
	if not ROLES.has(role):
		push_error("AntBrain: bad role \"%s\" (want one of %s)" % [role, ", ".join(ROLES)])
		return null

	var raw_inputs: Variant = data.get("inputs", [])
	if not (raw_inputs is Array) or (raw_inputs as Array).is_empty():
		push_error("AntBrain: missing/empty \"inputs\"")
		return null
	var input_list: Array[String] = []
	for item in raw_inputs:
		input_list.append(str(item))

	var raw_layers: Variant = data.get("layers", [])
	if not (raw_layers is Array) or (raw_layers as Array).size() < 2:
		push_error("AntBrain: \"layers\" must list at least input and output widths")
		return null
	var layer_list: Array[int] = []
	for item in raw_layers:
		var width := _as_int(item)
		if width < 1:
			push_error("AntBrain: bad layer width %s" % str(item))
			return null
		layer_list.append(width)
	if layer_list[0] != input_list.size():
		push_error("AntBrain: layers[0]=%d does not match %d inputs" % [
			layer_list[0], input_list.size()])
		return null

	var hidden: String = str(data.get("hidden_activation", "relu")).to_lower()
	if not HIDDEN_ACTIVATIONS.has(hidden):
		push_error("AntBrain: hidden_activation \"%s\" not in {relu, tanh}" % hidden)
		return null
	var out_act: String = str(data.get("output_activation", OUTPUT_ACTIVATION)).to_lower()
	if out_act != OUTPUT_ACTIVATION:
		push_error("AntBrain: v0 requires output_activation \"%s\" (got \"%s\")" % [
			OUTPUT_ACTIVATION, out_act])
		return null

	var raw_outputs: Variant = data.get("outputs", [])
	if not (raw_outputs is Array) or (raw_outputs as Array).is_empty():
		push_error("AntBrain: missing/empty \"outputs\"")
		return null
	var output_list: Array[String] = []
	for item in raw_outputs:
		var nm := str(item).to_upper()
		if not TASK_NAMES.has(nm) and not THREAT_NAMES.has(nm):
			# Spec sec 1: outputs are ALWAYS a subset of the closed-enum list —
			# a brain may only rank candidates the gates build.
			push_error("AntBrain: output \"%s\" is not a closed-enum candidate name" % str(item))
			return null
		output_list.append(nm)
	if layer_list[layer_list.size() - 1] != output_list.size():
		push_error("AntBrain: last layer width %d does not match %d outputs" % [
			layer_list[layer_list.size() - 1], output_list.size()])
		return null

	var raw_weights: Variant = data.get("weights", {})
	var raw_biases: Variant = data.get("biases", {})
	if not (raw_weights is Dictionary) or not (raw_biases is Dictionary):
		push_error("AntBrain: \"weights\" and \"biases\" must be objects keyed l0..lN")
		return null
	var weight_layers: Array = []
	var bias_layers: Array = []
	for i in range(layer_list.size() - 1):
		var key := "l%d" % i
		var rows: Variant = (raw_weights as Dictionary).get(key, null)
		var cols: Variant = (raw_biases as Dictionary).get(key, null)
		if rows == null:
			push_error("AntBrain: weights missing \"%s\"" % key)
			return null
		if cols == null:
			push_error("AntBrain: biases missing \"%s\"" % key)
			return null
		if not (rows is Array) or (rows as Array).size() != layer_list[i]:
			push_error("AntBrain: weights %s must have %d rows" % [key, layer_list[i]])
			return null
		if not (cols is Array) or (cols as Array).size() != layer_list[i + 1]:
			push_error("AntBrain: biases %s must have %d entries" % [key, layer_list[i + 1]])
			return null
		var matrix: Array = []
		for row in rows:
			if not (row is Array) or (row as Array).size() != layer_list[i + 1]:
				push_error("AntBrain: weights %s rows must be width %d" % [
					key, layer_list[i + 1]])
				return null
			var packed := PackedFloat64Array()
			for v in row:
				if not _is_number(v):
					push_error("AntBrain: weights %s holds a non-numeric entry" % key)
					return null
				packed.append(float(v))
			matrix.append(packed)
		weight_layers.append(matrix)
		var bias := PackedFloat64Array()
		for v in cols:
			if not _is_number(v):
				push_error("AntBrain: biases %s holds a non-numeric entry" % key)
				return null
			bias.append(float(v))
		bias_layers.append(bias)

	var brain = load("res://scripts/simulation/ant_brain.gd").new()
	brain.brain_name = str(data.get("name", ""))
	brain.role = role
	brain.inputs = input_list
	brain.layers = layer_list
	brain.hidden_activation = hidden
	brain.output_activation = out_act
	brain.outputs = output_list
	brain.weights = weight_layers
	brain.biases = bias_layers
	return brain


## THE STOCK BRAIN (the identity seam, spec sec 2): today's hand-written
## confidence laws, passed straight through. The gate keeps its own scores.
static func stock_score(candidates: Dictionary) -> Dictionary:
	return candidates


## The seam score (spec sec 2). `candidates` is the gate's closed-enum dict
## {candidate_key: floor_score}; `features` is
##   {"ant":  AntState-like Dictionary of floats (one MLP pass over it),
##    "cand": {candidate_key: feature Dictionary}  — context, unused by the
##            v0 one-pass softmax law,
##    "cand_names": {candidate_key: NAME} — the gate's own labels; the sim
##            always supplies these so name mapping is never ambiguous}.
## Each candidate whose NAME appears in `outputs` takes its softmax value;
## the rest keep their floor score. Returns {candidate_key: score}, same shape.
func score(candidates: Dictionary, features: Dictionary) -> Dictionary:
	if candidates.is_empty():
		return {}
	var probs := _forward_softmax(features)
	var scores: Dictionary = {}
	for key in candidates:
		var idx := output_index(key, features)
		scores[key] = probs[idx] if idx >= 0 else float(candidates[key])
	return scores


## Index of a candidate in the net's outputs (matched by NAME), or -1 when
## the net does not speak this candidate (it keeps its floor score).
func output_index(key: Variant, features: Dictionary) -> int:
	var nm := _candidate_name(key, features)
	if nm == "":
		return -1
	return outputs.find(nm)


## Name resolution order: features["cand_names"] (the gate's own labels —
## the sim path), then a String candidate key itself, then the threat-decision
## names, then the task names. NOTE: candidate keys 0..3 exist in BOTH
## AntState.Task and Combat.ThreatDecision, so an unlabelled candidate dict is
## inherently ambiguous when a net outputs names from both spaces; the sim
## always labels (build_threat_features), and a first-match-that-speaks rule
## keeps hand use deterministic.
func _candidate_name(key: Variant, features: Dictionary) -> String:
	var labels: Variant = features.get("cand_names", {})
	if labels is Dictionary and (labels as Dictionary).has(key):
		return str((labels as Dictionary)[key]).to_upper()
	if key is String:
		return (key as String).to_upper()
	if key is int:
		var threat_name: String = str(Combat.DECISION_NAMES.get(key, "")).to_upper()
		if outputs.has(threat_name):
			return threat_name
		if key >= 0 and key < AntState.Task.size():
			return AntState.Task.keys()[key]
	return ""


## One deterministic forward pass over features["ant"] -> softmax over outputs.
func _forward_softmax(features: Dictionary) -> PackedFloat64Array:
	var probs := PackedFloat64Array()
	probs.resize(outputs.size())
	if weights.is_empty():
		return probs  # unvalidated hand-built net: all zeros, floors kept
	var h: Array = []
	var src: Variant = features.get("ant", {})
	for nm in inputs:
		h.append(_feature_value(src, nm))
	for i in weights.size():
		var z: Array = []
		z.resize(layers[i + 1])
		var matrix: Array = weights[i]
		for j in layers[i + 1]:
			var acc: float = float(biases[i][j])
			for k in layers[i]:
				acc += float(h[k]) * float(matrix[k][j])
			z[j] = acc
		if i == weights.size() - 1:
			h = _softmax(z)  # output layer: softmax per spec sec 1
		else:
			h = _activate_hidden(z)
	for i in probs.size():
		probs[i] = float(h[i]) if i < h.size() else 0.0
	return probs


## Read one input by name off an AntState-like Dictionary (or a real AntState,
## duck-typed). Missing / non-numeric entries read 0.0 — nets written to the
## spec's example input list run even where a channel does not exist yet.
static func _feature_value(src: Variant, nm: String) -> float:
	if src == null:
		return 0.0
	var v: Variant = null
	if src is Dictionary:
		v = (src as Dictionary).get(nm, null)
	else:
		v = src.get(nm)  # AntState-like object
	if v is float:
		return v
	if v is int:
		return float(v)
	if v is bool:
		return 1.0 if v else 0.0
	return 0.0


func _activate_hidden(z: Array) -> Array:
	var out: Array = []
	out.resize(z.size())
	for i in z.size():
		var v := float(z[i])
		match hidden_activation:
			"tanh":
				out[i] = tanh(v)
			_:
				out[i] = maxf(0.0, v)  # relu
	return out


## Numerically stable softmax (max-subtracted; deterministic pure float math).
static func _softmax(z: Array) -> Array:
	var out: Array = []
	out.resize(z.size())
	var top := -INF
	for v in z:
		top = maxf(top, float(v))
	var total := 0.0
	for i in z.size():
		var e := exp(float(z[i]) - top)
		out[i] = e
		total += e
	if total <= 0.0:
		out.fill(1.0 / maxf(float(z.size()), 1.0))
		return out
	for i in out.size():
		out[i] = float(out[i]) / total
	return out


static func _is_number(v: Variant) -> bool:
	return v is float or v is int


## Layer widths may arrive as JSON ints or whole floats (JSON.parse_string is
## liberal); anything non-integral is invalid -> 0 (fails the >= 1 check).
static func _as_int(v: Variant) -> int:
	if v is int:
		return v
	if v is float and absf(v - roundf(v)) < 1e-9:
		return int(roundf(v))
	return 0
