extends Node

# --- CONFIGURATION ---
var persistence_enabled: bool = true
const SAVE_PATH = "user://evo_genetics.save"
const SAVE_VERSION = 2

# --- STATE ---
var gene_pools: Dictionary = {} 
var wave: int = 1
var registered_brains: Array[EvoBrain] = []

# Backing field
var _player_patterns: Array[float] = [0.2, 0.5, 0.3, 0.1]

var player_patterns: Array[float]:
	get:
		return _player_patterns
	set(value):
		# 1. Force Type Safety & Padding
		var safe_arr: Array[float] = []
		safe_arr.resize(4)
		safe_arr.fill(0.0)
		
		for i in range(min(value.size(), 4)):
			var val = value[i]
			# Coerce to float if number, else 0.0
			if val is float or val is int:
				var f = float(val)
				# Guard INF / NaN
				if is_nan(f) or is_inf(f):
					safe_arr[i] = 0.0
				else:
					safe_arr[i] = f
			else:
				safe_arr[i] = 0.0
		
		_player_patterns = safe_arr

func _ready():
	if persistence_enabled:
		load_gene_pools()
	else:
		print("EvoAI: Persistence disabled. Fresh start.")

func register_brain(brain: EvoBrain):
	if is_instance_valid(brain) and not registered_brains.has(brain):
		registered_brains.append(brain)

func end_wave():
	print("EvoAI: Ending Wave %d..." % wave)
	
	# 1. GARBAGE COLLECTION
	var living_brains: Array[EvoBrain] = []
	for b in registered_brains:
		if is_instance_valid(b):
			living_brains.append(b)
	registered_brains = living_brains
	
	if registered_brains.is_empty():
		print("EvoAI: No bots alive. Wave ended without evolution.")
		return

	# 2. GROUP BY SPECIES
	var species_groups: Dictionary = {}
	for brain in registered_brains:
		var s_id = brain.species_id
		if not species_groups.has(s_id):
			species_groups[s_id] = []
		species_groups[s_id].append(brain)

	# 3. EVOLVE EACH SPECIES
	for s_id in species_groups:
		_process_species_evolution(s_id, species_groups[s_id])
	
	# 4. PERSISTENCE
	if persistence_enabled:
		save_gene_pools()
	
	wave += 1
	registered_brains.clear()

func _process_species_evolution(s_id: String, brains: Array):
	if brains.is_empty(): return

	# Sort by fitness
	brains.sort_custom(func(a, b): 
		return a.get_regulation_score() > b.get_regulation_score()
	)
	
	# Keep Top 40% (Minimum 1)
	var survivor_count = max(1, int(brains.size() * 0.4))
	var survivors = brains.slice(0, survivor_count)
	
	var best = survivors[0].get_regulation_score()
	print("EvoAI: Species '%s' evolved. Best Fitness: %.2f" % [s_id, best])
	
	gene_pools[s_id] = _average_genomes(survivors)

# --- GENETICS MATH ---

func _average_genomes(brains: Array) -> Dictionary:
	var avg = get_default_genome()
	
	avg["aggression"] = 0.0
	avg["caution"] = 0.0
	avg["peek_delay"] = 0.0
	avg["response_weights"] = [0.0, 0.0, 0.0, 0.0]
	
	var valid_count = 0.0
	
	for b in brains:
		# Runtime check: Ensure bot genome is valid before breeding
		if not is_genome_valid(b.s):
			continue
			
		avg["aggression"] += b.s["aggression"]
		avg["caution"] += b.s["caution"]
		avg["peek_delay"] += b.s["peek_delay"]
		
		var w_arr = b.s["response_weights"]
		for i in range(4):
			avg["response_weights"][i] += w_arr[i]
		
		valid_count += 1.0
	
	if valid_count > 0.0:
		avg["aggression"] /= valid_count
		avg["caution"] /= valid_count
		avg["peek_delay"] /= valid_count
		for i in range(4):
			avg["response_weights"][i] /= valid_count
		
	return avg

func get_default_genome() -> Dictionary:
	return {
		"response_weights": [0.0, 0.0, 0.0, 0.0],
		"aggression": randf_range(0.5, 1.5),
		"caution": randf_range(0.5, 1.5),
		"peek_delay": randf_range(0.2, 0.8)
	}

func get_genome_for_species(s_id: String) -> Dictionary:
	if gene_pools.has(s_id):
		return gene_pools[s_id].duplicate(true)
	return get_default_genome()

# --- VALIDATION & PERSISTENCE ---

func save_gene_pools():
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		var data = {"v": SAVE_VERSION, "data": gene_pools}
		file.store_string(JSON.stringify(data))

func load_gene_pools():
	if not FileAccess.file_exists(SAVE_PATH): return

	var file = FileAccess.open(SAVE_PATH, FileAccess.READ)
	var json = JSON.new()
	var err = json.parse(file.get_as_text())
	
	if err != OK:
		push_error("EvoAI: Save file corrupted. Starting fresh.")
		return

	var result = json.data
	if not result is Dictionary or not result.has("v") or result["v"] != SAVE_VERSION:
		push_warning("EvoAI: Save version mismatch. Starting fresh.")
		return
		
	var loaded_pools = result.get("data", {})
	if not loaded_pools is Dictionary: return

	for s_id in loaded_pools:
		var raw_g = loaded_pools[s_id]
		if is_genome_valid(raw_g):
			# Sanitize: Convert any Ints to Floats immediately
			gene_pools[s_id] = _sanitize_genome_types(raw_g)
		else:
			push_warning("EvoAI: Corrupt data for species '%s'. Resetting." % s_id)

func is_genome_valid(g) -> bool:
	if not g is Dictionary: return false
	
	# Check keys exist and are numbers (int or float allowed from JSON)
	if not _is_number(g.get("aggression")): return false
	if not _is_number(g.get("caution")): return false
	if not _is_number(g.get("peek_delay")): return false
	
	var arr = g.get("response_weights")
	if not arr is Array or arr.size() != 4: return false
	
	for val in arr:
		if not _is_number(val): return false
		
	return true

func _is_number(val) -> bool:
	if val is float: return is_finite(val)
	if val is int: return true
	return false

func _sanitize_genome_types(g: Dictionary) -> Dictionary:
	# Convert logic to strict floats for runtime safety
	var clean = g.duplicate(true)
	clean["aggression"] = float(clean["aggression"])
	clean["caution"] = float(clean["caution"])
	clean["peek_delay"] = float(clean["peek_delay"])
	for i in range(4):
		clean["response_weights"][i] = float(clean["response_weights"][i])
	return clean
