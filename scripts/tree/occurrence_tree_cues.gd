extends Node3D
## D8 (Tree T3, R3): what an occurrence tree draws in the WORLD, a child of its window.
##   * The hover light: the laser on a row lights its part(s) with a faint overlay (a see-through copy of each mesh, slightly grown). Light only: it is not the selection
##     (which owns `material_overlay`), it never moves anything, and it goes when the laser leaves the row. At most MAX_LIT parts are lit, so a row over a large
##     sub-assembly costs a bounded amount.
##   * The leader line: on a tree selection whose part is out of view or far (occurrence_tree_items.gd needs_leader), a thin line from the row's edge to the part,
##     fading out over LEADER_SECONDS.
##   * Frame's comfort pulse: the view's edges close for a moment while Frame moves you (the session's comfort vignette, as session_navigation.gd's jump).
## How they look and whether they are comfortable is the owner's to judge on a headset; tests check that they are made, aimed and gone in time.

const Vignette := preload("res://scripts/session/comfort_vignette.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const RoomClip := preload("res://scripts/room/room_clip.gd")
const LightShader := preload("res://shaders/tree_light_clip.gdshader") ## (clipped like the part: the section plane, the sketch window, the room walls)

const MAX_LIT := 64
const LIGHT_COLOUR := Color(0.55, 0.85, 1.0, 0.28)
const LEADER_SECONDS := 2.0
const LEADER_COLOUR := Color(1.0, 0.9, 0.35, 0.9)
const PULSE_SECONDS := 0.35

var _light_material: ShaderMaterial
var _lit: Dictionary = {} ## channel -> {part -> its overlay node}
var _leader: MeshInstance3D
var _leader_material: StandardMaterial3D
var _leader_left := 0.0
var _vignette: MeshInstance3D
var _pulse := 0.0
var leader_count := 0 ## how many leader lines were drawn (tests read it)
var leader_ends: Array = [] ## the last one's [from, to] (tests read it)


func _init() -> void:
	name = "TreeCues"
	_light_material = ShaderMaterial.new()
	_light_material.shader = LightShader
	_light_material.set_shader_parameter("colour", LIGHT_COLOUR)
	_light_material.render_priority = 2
	_leader_material = StandardMaterial3D.new()
	_leader_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_leader_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_leader_material.albedo_color = LEADER_COLOUR
	_leader_material.no_depth_test = true # (the line is a pointer: it shows through what stands in front of the part)
	_leader_material.render_priority = 10


# --- the light (the hover's, and a selected pattern row's) ------------------------------------------------------------------------------------------------------

func light(nodes: Array, channel: String = "hover") -> void:
	## Lights exactly these parts on `channel` (the first MAX_LIT of them); [] puts that channel's light out. "hover" is the laser on a row; "select" a selected pattern
	## row's copies: a hover over another row does not put out what is selected.
	var lit: Dictionary = _lit.get(channel, {})
	_lit[channel] = lit
	var wanted := {}
	for n in nodes:
		if wanted.size() >= MAX_LIT:
			break
		if is_instance_valid(n) and n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			wanted[n] = true
	for part in lit.keys():
		if not wanted.has(part):
			_drop_light(lit, part, channel)
	for part in wanted:
		if lit.has(part) and is_instance_valid(lit[part]):
			continue
		var overlay := MeshInstance3D.new()
		overlay.name = "TreeLight_" + channel
		overlay.set_meta("highlight_kind", "tree_" + channel) # (room_clip.gd sync_children keeps its room slot with the part's)
		overlay.mesh = (part as MeshInstance3D).mesh
		overlay.material_override = _material_for(part)
		overlay.set_meta("window_clip_adopted", part.has_meta("window_clip"))
		overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		(part as Node).add_child(overlay)
		RoomClip.sync_node(part, overlay)
		lit[part] = overlay
		WorldSketches.light(part, "tree_" + channel, LIGHT_COLOUR)


func _material_for(part: Node) -> ShaderMaterial:
	## A part on the design table while a sketch is open is clipped to the sketch window too (as face_highlight.gd's _for_part).
	if not bool(part.get_meta("window_clip", false)):
		return _light_material
	var m := _light_material.duplicate() as ShaderMaterial
	m.set_shader_parameter("window_clip", true)
	return m


func lit_nodes(channel: String = "hover") -> Array:
	return (_lit.get(channel, {}) as Dictionary).keys().filter(func(p) -> bool: return is_instance_valid(p))


func clear_light() -> void:
	for channel in _lit:
		var lit: Dictionary = _lit[channel]
		for part in lit.keys():
			_drop_light(lit, part, channel)


func _drop_light(lit: Dictionary, part, channel: String) -> void:
	var overlay = lit.get(part)
	lit.erase(part)
	if is_instance_valid(part):
		WorldSketches.light(part, "tree_" + channel, null)
	if is_instance_valid(overlay):
		if is_instance_valid(part) and (overlay as Node).get_parent() == part:
			(part as Node).remove_child(overlay)
		(overlay as Node).queue_free()


# --- the leader line ---------------------------------------------------------------------------------------------------------------------------------------

func show_leader(from: Vector3, to: Vector3) -> void:
	## A thin line from `from` (the row's edge) to `to` (the part), for LEADER_SECONDS, fading.
	if _leader == null or not is_instance_valid(_leader):
		_leader = MeshInstance3D.new()
		_leader.name = "TreeLeaderLine"
		_leader.top_level = true
		_leader.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_leader.material_override = _leader_material
		add_child(_leader)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_add_vertex(from)
	mesh.surface_add_vertex(to)
	mesh.surface_end()
	_leader.mesh = mesh
	_leader.global_transform = Transform3D.IDENTITY
	_leader.visible = true
	_leader_material.albedo_color = LEADER_COLOUR
	_leader_left = LEADER_SECONDS
	leader_count += 1
	leader_ends = [from, to]


func leader_visible() -> bool:
	return _leader != null and is_instance_valid(_leader) and _leader.visible


func hide_leader() -> void:
	_leader_left = 0.0
	if _leader != null and is_instance_valid(_leader):
		_leader.visible = false


# --- Frame's comfort pulse ---------------------------------------------------------------------------------------------------------------------------------

func pulse_vignette(camera: Node3D) -> void:
	if camera == null or not is_instance_valid(camera):
		return
	if _vignette == null or not is_instance_valid(_vignette):
		_vignette = Vignette.new()
		camera.add_child(_vignette)
	_pulse = 1.0
	_vignette.strength = 1.0


func vignette_strength() -> float:
	return _vignette.strength if _vignette != null and is_instance_valid(_vignette) else 0.0


func advance(delta: float) -> void:
	## One frame of fading (the leader line and the pulse); _process calls it, tests call it with a chosen delta.
	if _leader_left > 0.0:
		_leader_left -= delta
		if _leader_left <= 0.0:
			hide_leader()
		else:
			var c := LEADER_COLOUR
			c.a = LEADER_COLOUR.a * clampf(_leader_left / (LEADER_SECONDS * 0.5), 0.0, 1.0) # (full for the first second, then fading)
			_leader_material.albedo_color = c
	if _pulse > 0.0:
		_pulse = maxf(0.0, _pulse - delta / PULSE_SECONDS)
		if _vignette != null and is_instance_valid(_vignette):
			_vignette.strength = _pulse


func _process(delta: float) -> void:
	if _leader_left > 0.0 or _pulse > 0.0:
		advance(delta)


func _exit_tree() -> void:
	clear_light()
	if _vignette != null and is_instance_valid(_vignette):
		_vignette.queue_free()
	_vignette = null
