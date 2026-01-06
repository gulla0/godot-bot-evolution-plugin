@tool
extends Node
class_name EvoBrain

# --- CONFIGURATION ---
@export var species_id: String = "default" 
# Clamped at runtime use
@export var decision_rate: int = 6 
@export var debug_label: Label3D 

# --- SIGNALS ---
signal action_selected(action_id: int)

# --- INTERNAL STATE ---
var s: Dictionary = {}
var memory: Array[Array] = []
var regulation_buffer: Array[float] = []
var tick_counter: int = 0
var mutation_timer: float = 0.0
var current_action: int = 0

func _ready():
	if Engine.is_editor_hint(): return
	
	await get_tree().process_frame
	EvoManager.register_brain(self)
	
	# 1. Inherit
	s = EvoManager.get_genome_for_species(species_id)
	
	# 2. Validate (Self-Correction)
	if not EvoManager.is_genome_valid(s):
		push_warning("EvoBrain: Inherited invalid genome for species '%s'. Resetting." % species_id)
		s = EvoManager.get_default_genome()
	
	# 3. Mutate
	_mutate_slightly(s)

func _process(delta: float):
	if Engine.is_editor_hint(): return
	
	tick_counter += 1
	mutation_timer += delta
	
	var rate = max(1, decision_rate)
	
	if tick_counter % max(1, 60 / rate) == 0:
		if get_parent().has_method("get_evo_inputs"):
			var x: Array[float] = get_parent().get_evo_inputs()
			
			if not _inputs_are_valid(x):
				x = [0.0, 0.0, 0.0, 0.0]

			memory.append(x)
			if memory.size() > 60: memory.pop_front()
			
			current_action = _decide_action(x)
			action_selected.emit(current_action)
			
			if is_instance_valid(debug_label):
				var acts = ["PATROL", "CHASE", "FLANK_L", "FLANK_R", "PEEK", "ENGAGE", "RETREAT", "RELOAD"]
				var txt = acts[current_action] if current_action < acts.size() else "WAIT"
				debug_label.text = "%s\nAGG:%.1f" % [txt, s["aggression"]]
		else:
			push_warning("EvoBrain: Parent missing 'get_evo_inputs()' method!")

	var health = 100.0
	if get_parent().get("health"): health = get_parent().health
	
	if mutation_timer > randf_range(10.0, 20.0) or health < 25.0:
		mutation_timer = 0.0
		_attempt_mutation()

# --- LOGIC CORE ---

func _inputs_are_valid(x: Array[float]) -> bool:
	if x.is_empty(): return false
	for val in x:
		if is_nan(val) or is_inf(val): return false
	return true

func _decide_action(x: Array[float]) -> int:
	var scores: Array[float] = [0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
	
	var vis = x[0] if x.size() > 0 else 0.0
	var dist = x[1] if x.size() > 1 else 0.5
	var patterns = EvoManager.player_patterns
	
	scores[1] += s["aggression"] * (1.0 - dist)
	scores[5] += s["aggression"] * vis
	scores[6] += s["caution"] * (1.0 - vis)
	
	var peek_bonus = 0.8 if vis > 0.3 else 0.2
	scores[4] += (1.0 - s["peek_delay"]) * peek_bonus
	
	for i in range(4):
		var target = 2 + (i % 4)
		scores[target] += s["response_weights"][i] * patterns[i]

	var max_score = -1e10
	for i in range(scores.size()):
		if is_nan(scores[i]) or is_inf(scores[i]): 
			scores[i] = -10.0
		else:
			scores[i] = clampf(scores[i], -50.0, 50.0)
		
		if scores[i] > max_score: max_score = scores[i]
	
	var total = 0.0
	var exp_scores: Array[float] = []
	
	for val in scores:
		var e_val = exp(val - max_score)
		exp_scores.append(e_val)
		total += e_val
	
	if total <= 0.0 or is_nan(total):
		return 0 
		
	var roll = randf() * total
	var cum = 0.0
	for i in range(scores.size()):
		cum += exp_scores[i]
		if roll <= cum: return i
		
	return 0

func _attempt_mutation():
	var new_s = s.duplicate(true)
	new_s["aggression"] += randf_range(-0.15, 0.15)
	new_s["caution"] += randf_range(-0.15, 0.15)
	new_s["peek_delay"] += randf_range(-0.05, 0.05)
	
	new_s["aggression"] = clampf(new_s["aggression"], 0.0, 3.0)
	new_s["caution"] = clampf(new_s["caution"], 0.0, 3.0)
	new_s["peek_delay"] = clampf(new_s["peek_delay"], 0.1, 1.5)
	
	var risk = (new_s["aggression"] * 0.6) - (new_s["caution"] * 0.4)
	if risk < 0.6: 
		s = new_s

func _mutate_slightly(genome: Dictionary):
	genome["aggression"] += randf_range(-0.1, 0.1)
	genome["caution"] += randf_range(-0.1, 0.1)

func reward_action(value: float):
	if is_nan(value) or is_inf(value): return
	regulation_buffer.append(value)
	if regulation_buffer.size() > 40:
		regulation_buffer.pop_front()

func get_regulation_score() -> float:
	if regulation_buffer.is_empty(): return 0.0
	var sum = 0.0
	for val in regulation_buffer: sum += val
	return sum / float(regulation_buffer.size())


