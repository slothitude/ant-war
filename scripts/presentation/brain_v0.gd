extends RefCounted
class_name BrainV0

## brain_v0 loader — the PRESENTATION-side loader for the NN Simulator view
## (spec 2026-12-12 §1, lane SCOPE). Loads + validates a brain_v0 JSON into
## plain GDScript arrays; null + push_error on any violation (the view never
## draws garbage — no silent partial loads).
##
## SELF-CONTAINED on purpose: this lane owns the VIEW, not the sim's scoring
## seam. scripts/simulation/ant_brain.gd is deliberately NOT referenced —
## another lane may own that name and may build its own loader.
##
## v0 shape (spec §1):
##   format "brain_v0" · name · role worker|soldier|queen
##   inputs [feature names] · layers [in, h.., out]
##   hidden_activation relu|tanh|softmax · output_activation softmax
##   outputs [task names] · weights {l0: rows x cols, ...} · biases {l0: [...]}
##
## Validation law: STRUCTURE only. The candidate law ("outputs are always a
## subset of the role's closed task enum — a brain may only RANK candidates
## the gate built") is enforced by the SIM at the scoring seam, which can
## never invent an illegal task; a name the seam does not build simply never
## matches. So output_activation IS pinned to softmax here (outputs are a
## softmax-ranked distribution per spec §1), but the enum subset check is
## the seam's job, not this loader's.

const FORMAT_ID := "brain_v0"
const ROLES := ["worker", "soldier", "queen"]
const ACTIVATIONS := ["relu", "tanh", "softmax"]   # spec §1 activation set


## Parse + validate a brain_v0 Dictionary (already JSON-decoded). Returns the
## normalized brain as plain arrays — weights/biases flattened to indexed
## Arrays in layer-gap order (gap l = "l<l>") — or null on any violation.
func parse(data: Variant) -> Variant:
	if not (data is Dictionary):
		return _err("brain must be a Dictionary (got %s)" % type_string(typeof(data)))
	var d: Dictionary = data
	if String(d.get("format", "")) != FORMAT_ID:
		return _err("format must be \"%s\" (got \"%s\")"
			% [FORMAT_ID, str(d.get("format"))])
	var name := String(d.get("name", ""))
	if name.is_empty():
		return _err("name is required")
	var role := String(d.get("role", ""))
	if not ROLES.has(role):
		return _err("role must be one of %s (got \"%s\")" % [str(ROLES), role])
	var inputs = _string_list(d.get("inputs"), "inputs")
	if inputs == null:
		return null
	var outputs = _string_list(d.get("outputs"), "outputs")
	if outputs == null:
		return null
	var layers = _int_list(d.get("layers"), "layers")
	if layers == null:
		return null
	if int(layers.size()) < 2:
		return _err("layers needs at least [in, out] (got %s)" % str(layers))
	if int(layers[0]) != int(inputs.size()):
		return _err("layers[0] (%d) must equal the inputs count (%d)"
			% [int(layers[0]), int(inputs.size())])
	if int(layers[layers.size() - 1]) != int(outputs.size()):
		return _err("last layer (%d) must equal the outputs count (%d)"
			% [int(layers[layers.size() - 1]), int(outputs.size())])
	var hid := String(d.get("hidden_activation", ""))
	if not ACTIVATIONS.has(hid):
		return _err("hidden_activation must be one of %s (got \"%s\")"
			% [str(ACTIVATIONS), hid])
	var out_act := String(d.get("output_activation", ""))
	if out_act != "softmax":
		return _err("output_activation must be softmax (outputs are a "
			+ "softmax-ranked candidate distribution): got \"%s\"" % out_act)
	# weights/biases: one matrix/vector per layer gap. TWO accepted shapes —
	# the raw JSON form keyed l0..l{gaps-1}, and the normalized Array form
	# this loader itself returns (so a parse product re-parses cleanly).
	var n_gaps := int(layers.size()) - 1
	var weights: Array = []
	var w_ok = _gap_tensors(d.get("weights"), n_gaps)
	if w_ok == null:
		return _err("weights must be an object keyed l0..l%d or an Array of "
			+ "%d matrices" % [n_gaps - 1, n_gaps])
	for l in range(n_gaps):
		var mat = _matrix(w_ok[l], "weights.l%d" % l,
			int(layers[l]), int(layers[l + 1]))
		if mat == null:
			return null
		weights.append(mat)
	var biases: Array = []
	var b_ok = _gap_tensors(d.get("biases"), n_gaps)
	if b_ok == null:
		return _err("biases must be an object keyed l0..l%d or an Array of "
			+ "%d vectors" % [n_gaps - 1, n_gaps])
	for l in range(n_gaps):
		var vec = _float_list(b_ok[l], "biases.l%d" % l, int(layers[l + 1]))
		if vec == null:
			return null
		biases.append(vec)
	return {
		"format": FORMAT_ID,
		"name": name,
		"role": role,
		"inputs": inputs,
		"layers": layers,
		"hidden_activation": hid,
		"output_activation": out_act,
		"outputs": outputs,
		"weights": weights,
		"biases": biases,
	}


## Load a brain_v0 JSON file from disk (res:// or user:// — agents "drop
## brain files in a folder"). Null + push_error on unreadable/invalid JSON.
func load_from_file(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _err("cannot open %s (%s)" % [path, str(FileAccess.get_open_error())])
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed == null:
		return _err("not valid JSON: %s" % path)
	return parse(parsed)


# --------------------------------------------------------------- helpers ----

## Accepts the raw keyed form {l0: ..., l1: ...} or the flattened Array form
## this loader returns ([tensor0, tensor1, ...]); returns the gap-ordered
## Array, or null when the shape fits neither.
func _gap_tensors(v: Variant, n_gaps: int) -> Variant:
	if v is Array:
		if (v as Array).size() != n_gaps:
			return null
		return v
	if v is Dictionary:
		var out: Array = []
		for l in range(n_gaps):
			if not (v as Dictionary).has("l%d" % l):
				return null
			out.append((v as Dictionary)["l%d" % l])
		return out
	return null


func _err(msg: String):
	push_error("brain_v0: " + msg)
	return null


## A non-empty array of unique, non-empty names.
func _string_list(v: Variant, label: String) -> Variant:
	if not (v is Array) or (v as Array).is_empty():
		return _err("%s must be a non-empty array of names" % label)
	var out: Array = []
	for item in (v as Array):
		var s := String(item)
		if s.is_empty() or out.has(s):
			return _err("%s names must be unique and non-empty (bad: \"%s\")"
				% [label, s])
		out.append(s)
	return out


## A non-empty array of positive layer widths.
func _int_list(v: Variant, label: String) -> Variant:
	if not (v is Array) or (v as Array).is_empty():
		return _err("%s must be a non-empty array of widths" % label)
	var out: Array = []
	for item in (v as Array):
		if not (item is int or item is float):
			return _err("%s widths must be numbers (bad: %s)" % [label, str(item)])
		var n := int(item)
		if n <= 0:
			return _err("%s widths must be > 0 (got %d)" % [label, n])
		out.append(n)
	return out


## An array of exactly `expected` plain floats.
func _float_list(v: Variant, label: String, expected: int) -> Variant:
	if not (v is Array):
		return _err("%s must be an array of %d floats" % [label, expected])
	var arr: Array = v
	if arr.size() != expected:
		return _err("%s needs %d values, got %d" % [label, expected, arr.size()])
	var out: Array = []
	for item in arr:
		if not (item is int or item is float):
			return _err("%s values must be plain floats (bad: %s)" % [label, str(item)])
		out.append(float(item))
	return out


## A rows x cols float matrix.
func _matrix(v: Variant, label: String, rows: int, cols: int) -> Variant:
	if not (v is Array):
		return _err("%s must be a %dx%d float matrix" % [label, rows, cols])
	var arr: Array = v
	if arr.size() != rows:
		return _err("%s needs %d rows, got %d" % [label, rows, arr.size()])
	var out: Array = []
	for r in range(rows):
		var row = _float_list(arr[r], "%s row %d" % [label, r], cols)
		if row == null:
			return null
		out.append(row)
	return out
