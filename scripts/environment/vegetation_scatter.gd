class_name VegetationScatter
extends Node3D
## Seed-based procedural layout of grass, çaşır plants, dry remnants, mushrooms, rocks and debris,
## plus livestock dung along the animal trail with a mushroom flush around older dung.
## Uses terrain slope, surface weights (lush/dry/soil/gravel) and plant clusters.
## Instances are grouped into regional MultiMeshInstance3D cells with distance visibility ranges.
## The layout is SYNTHETIC — not an ecological prediction.

signal scatter_done(stats: Dictionary)

@export var terrain_path: NodePath
@export var registry_path: NodePath
@export var seed := 1907
@export var legacy_terrain_cover := true
@export var cell_size := 25.0
## Generate in _ready. Main.tscn turns this off and calls begin() after the map window.
@export var auto_generate := true
@export_group("Zones")
## 0 keeps the original map-wide layout; otherwise çaşır grows in this many seeded patches.
@export_range(0, 10) var zone_count := 0
@export_range(5.0, 24.0, 0.5) var zone_radius := 9.0
## Scales every mushroom chance (root crowns, dung, meadow strays) in zone mode.
@export_range(0.1, 2.0, 0.05) var mushroom_rarity := 0.6
@export_group("Density")
@export var grass_density_detail := 5.0   # tufts / m² inside the detailed test zone
@export var grass_density_outer := 1.6   # tufts / m² elsewhere
@export var detail_half := 60.0           # half-size of the detailed test area (100 x 100 m + margin)
@export var cluster_density := 1.0 / 450.0  # çaşır clusters / m² (detail zone x3)
@export_range(0.0, 0.03, 0.001) var casir_bloom_density := 0.007
## Fraction of eligible mushroom placements shown and annotated.
@export_range(0.0, 1.0, 0.05) var mushroom_density := 0.50
## Colony attempts per m² for the non-target grassland species (OtherMushrooms); 0 disables them.
## Each attempt is kept with the species' habitat suitability (moisture / nitrogen / vegetation).
@export_range(0.0, 0.01, 0.0001) var other_mushroom_density := 0.0015
@export_group("Distances")
@export var grass_near_range := 32.0
@export var grass_far_range := 110.0
@export var grass_shadows := false

const PLANTS := {
	"casir_young_rosette": {"w": 0.30, "range": 160.0},
	"casir_flowering": {"w": 0.24, "range": 260.0},
	"casir_fruiting": {"w": 0.14, "range": 260.0},
	"casir_dry_stalk": {"w": 0.20, "range": 220.0},
	"casir_dry_root_remnant": {"w": 0.12, "range": 90.0},
}
const MUSHROOMS := {  # base cap diameter (cm) of the model at scale 1
	"mushroom_young": {"w": 0.25, "cap_cm": 4.4},
	"mushroom_adult": {"w": 0.30, "cap_cm": 9.6},
	"mushroom_old": {"w": 0.15, "cap_cm": 15.0},
	"mushroom_irregular": {"w": 0.15, "cap_cm": 8.4},
	"mushroom_cluster": {"w": 0.15, "cap_cm": 10.0},
}
const MUSHROOM_HIGHLIGHT_COLORS := {
	"mushroom_young": Color("#69eb5c"),
	"mushroom_adult": Color("#36d9ff"),
	"mushroom_old": Color("#ffb340"),
	"mushroom_irregular": Color("#ec62ff"),
	"mushroom_cluster": Color("#ff5378"),
}
const GRASS_NEAR := {  # mesh -> weight
	"grass_medium_01_tall_a_LOD0": 0.22, "grass_medium_01_tall_b_LOD0": 0.2, "grass_medium_01_tall_c_LOD0": 0.18,
	"grass_medium_02_a": 0.18, "grass_medium_01_small_b_LOD0": 0.12, "grass_medium_02_c": 0.06,
	"grass_medium_01_mid_b_LOD0": 0.04,
}
const GRASS_FAR := ["grass_medium_01_tall_a_LOD0", "grass_medium_02_a"]
const Dung := preload("res://scripts/environment/dung_meshes.gd")
const ROCK_TINT := Color(0.72, 0.68, 0.62)
## Livestock dung: weight, visibility range, chance it has fruited mushrooms around it, mushrooms min/max.
## (Synthetic association: older dung + manured, trampled soil -> more fruiting. Not an ecological model.)
const DUNG := {
	"cow_dry": {"w": 0.42, "range": 45.0, "p_mush": 0.8, "n": [2, 7]},
	"cow_fresh": {"w": 0.23, "range": 45.0, "p_mush": 0.2, "n": [1, 2]},
	"pellets": {"w": 0.35, "range": 25.0, "p_mush": 0.45, "n": [1, 4]},
}
const ROCKS := {  # name -> [weight, visibility range, sink fraction]
	"rock_4": [0.55, 35.0, 0.35], "rock_0": [0.25, 90.0, 0.3], "rock_1": [0.12, 180.0, 0.3],
	"rock_2": [0.06, 400.0, 0.3], "rock_3": [0.02, 600.0, 0.3],
}

var terrain: Terrain
var data: TerrainData
var registry: AnnotationRegistry
var noise := FastNoiseLite.new()
var noise2 := FastNoiseLite.new()
var meshes := {}         # name -> Mesh
var grass_materials := {} # name -> ShaderMaterial
# buckets[group_key][cell_key] = Array[[Transform3D, Color]]
var buckets := {}
var group_cfg := {}       # group_key -> {mesh, range_begin, range_end, shadows, material, custom}
var mushroom_pts: Array[Vector3] = []
var other_mushroom_pts: Array[Vector3] = []
var habitat_range := {}  # signal -> [p05, p95] over this map, so preferences are relative to the terrain
# Full candidate layout keeps the vegetation and terrain details stable across densities.
var mushroom_sites: Array[Vector3] = []
var mushroom_density_rng := RandomNumberGenerator.new()
var dung_hash := {}  # Vector2i(0.5 m cell) -> [[centre Vector3, radius]] keeps grass off the pats
var mushrooms_highlighted := false
var mushroom_highlight_materials: Dictionary[String, StandardMaterial3D] = {}
var stats := {}
var zones: Array[Dictionary] = []
var zone_plants: PackedInt32Array = []
var zone_mushrooms: PackedInt32Array = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seed="):
			seed = int(arg.get_slice("=", 1))
	terrain = get_node(terrain_path)
	registry = get_node_or_null(registry_path)
	if auto_generate:
		begin()


func begin() -> void:
	if terrain.data.heights.is_empty():
		await terrain.terrain_ready
	data = terrain.data
	var t0 := Time.get_ticks_msec()
	_load_meshes()
	zones = FieldZones.plan(data, seed, zone_count, zone_radius) if zone_count > 0 else ([] as Array[Dictionary])
	zone_plants.resize(zones.size())
	zone_mushrooms.resize(zones.size())
	zone_plants.fill(0)
	zone_mushrooms.fill(0)
	generate()
	if not zones.is_empty():
		var summary := []
		for z in zones:
			summary.append({"name": z.name, "plants": zone_plants[z.index], "mushrooms": zone_mushrooms[z.index],
				"center": [snappedf(z.center.x, 0.1), snappedf(z.center.y, 0.1)]})
		stats["zones"] = summary
	stats["generation_ms"] = Time.get_ticks_msec() - t0
	print("[scatter] ", stats)
	scatter_done.emit(stats)


func set_mushrooms_highlighted(enabled: bool) -> void:
	mushrooms_highlighted = enabled
	for group: String in MUSHROOM_HIGHLIGHT_COLORS:
		var holder := get_node_or_null(group)
		if holder == null:
			continue
		var material: Material = group_cfg[group].get("material")
		if enabled:
			if not mushroom_highlight_materials.has(group):
				var color: Color = MUSHROOM_HIGHLIGHT_COLORS[group]
				var highlight := StandardMaterial3D.new()
				highlight.albedo_color = color
				highlight.roughness = 0.9
				highlight.emission_enabled = true
				highlight.emission = color
				highlight.emission_energy_multiplier = 0.4
				mushroom_highlight_materials[group] = highlight
			material = mushroom_highlight_materials[group]
		for batch: MultiMeshInstance3D in holder.get_children():
			batch.material_override = material


# ------------------------------------------------------------------ assets
func _first_mesh(path: String, node_name := "") -> Mesh:
	var inst: Node = (load(path) as PackedScene).instantiate()
	var found: Mesh = null
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		if node_name == "" or String(mi.name) == node_name:
			found = (mi as MeshInstance3D).mesh
			break
	inst.free()
	return found


func _load_meshes() -> void:
	for n in PLANTS:
		var asset: String = "casir_flowering_yellow" if n == "casir_flowering" else n
		meshes[n] = _tune_foliage(_first_mesh("res://assets/plants/%s.glb" % asset))
	for n in MUSHROOMS:
		meshes[n] = _first_mesh("res://assets/mushrooms/%s.glb" % n)
	for m: Array in OtherMushrooms.models():
		meshes[OtherMushrooms.group_key(m[0], m[1])] = _first_mesh(OtherMushrooms.model_path(m[0], m[1]))
	var rocks: Node = (load("res://assets/terrain/rocks.glb") as PackedScene).instantiate()
	for mi in rocks.find_children("*", "MeshInstance3D", true, false):
		meshes[String(mi.name)] = mi.mesh
		var rm := (mi.mesh as Mesh).surface_get_material(0) as StandardMaterial3D
		if rm:
			rm.albedo_color = ROCK_TINT  # match the terrain shader's rock_tint so scattered rocks sit in the ground
	rocks.free()
	meshes["dung_cow_dry"] = Dung.cow_pat(false, 3)
	meshes["dung_cow_fresh"] = Dung.cow_pat(true, 5)
	meshes["dung_pellets"] = Dung.pellets(9)
	if not legacy_terrain_cover:
		return
	var br: Node = (load("res://assets/plants/dry_branches.glb") as PackedScene).instantiate()
	for mi in br.find_children("*", "MeshInstance3D", true, false):
		meshes[String(mi.name)] = mi.mesh
	br.free()
	var gr: Node = (load("res://assets/plants/grass_tufts.glb") as PackedScene).instantiate()
	var shader: Shader = load("res://shaders/grass.gdshader")
	for mi in gr.find_children("*", "MeshInstance3D", true, false):
		var m: Mesh = mi.mesh
		var name := String(mi.name)
		meshes[name] = m
		var src := m.surface_get_material(0) as StandardMaterial3D
		var key := "grass_medium_02" if name.begins_with("grass_medium_02") else "grass_medium_01"
		if not grass_materials.has(key):
			var sm := ShaderMaterial.new()
			sm.shader = shader
			sm.set_shader_parameter("albedo_green", src.albedo_texture)
			sm.set_shader_parameter("albedo_dry", load("res://assets/plants/textures/%s_dry_diff_1k.jpg" % key))
			sm.set_shader_parameter("alpha_tex", load("res://assets/plants/textures/%s_alpha_1k.jpg" % key))
			sm.set_shader_parameter("normal_tex", src.normal_texture)
			sm.set_shader_parameter("rough_tex", src.roughness_texture)
			grass_materials[key] = sm
		grass_materials[name] = grass_materials[key]
	gr.free()


## Leaf/umbel cards: keep alpha-scissor, add soft back-lighting so thin leaves read as translucent.
func _tune_foliage(mesh: Mesh) -> Mesh:
	for s in mesh.get_surface_count():
		var m := mesh.surface_get_material(s) as StandardMaterial3D
		if m == null:
			continue
		if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.3
			m.alpha_antialiasing_mode = BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.backlight_enabled = true
			m.backlight = Color(0.25, 0.3, 0.12)
	return mesh


# ------------------------------------------------------------------ helpers
func _pick(rng: RandomNumberGenerator, table: Dictionary, key := "w") -> String:
	var tot := 0.0
	for k in table:
		tot += table[k][key] if table[k] is Dictionary else (table[k][0] if table[k] is Array else table[k])
	var r := rng.randf() * tot
	for k in table:
		var w: float = table[k][key] if table[k] is Dictionary else (table[k][0] if table[k] is Array else table[k])
		r -= w
		if r <= 0.0:
			return k
	return table.keys()[0]


func _ground_xform(x: float, z: float, yaw: float, scale: float, align: float, sink := 0.0) -> Transform3D:
	var y := data.get_height(x, z)
	var up := Vector3.UP.lerp(data.get_normal(x, z), align).normalized()
	var b := Basis(Vector3.UP, yaw)
	var q := Quaternion(Vector3.UP, up)
	b = Basis(q) * b
	b = b.scaled(Vector3(scale, scale, scale))
	return Transform3D(b, Vector3(x, y - sink, z))


func _add(group: String, cell: Vector2i, xf: Transform3D, custom := Color(0, 0, 0, 0)) -> void:
	if not buckets.has(group):
		buckets[group] = {}
	var cells: Dictionary = buckets[group]
	if not cells.has(cell):
		cells[cell] = []
	cells[cell].append([xf, custom])
	stats[group] = stats.get(group, 0) + 1


func _cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori((x - data.origin.x) / cell_size), floori((z - data.origin.y) / cell_size))


func _in_detail(x: float, z: float) -> bool:
	return absf(x) <= detail_half and absf(z) <= detail_half


func _rockiness(x: float, z: float) -> float:
	return maxf(smoothstep(26.0, 36.0, data.get_slope_deg(x, z)), data.get_feature(x, z).x)


## 0 in the stream (and a thin margin), 1 on dry ground.
func _dry(x: float, z: float, margin := 0.15) -> float:
	return smoothstep(-0.1, margin, data.get_stream_edge(x, z))


# ------------------------------------------------------------------ generation
func generate() -> void:
	mushroom_density_rng.seed = hash([seed, "mushroom density"])
	noise.seed = seed
	noise.frequency = 0.09
	noise.fractal_octaves = 3
	noise2.seed = seed + 17
	noise2.frequency = 0.012
	if registry:
		registry.clear_classes(["plant", "mushroom", "dung", OtherMushrooms.REGISTRY_CLASS])
	_configure_groups()
	if zones.is_empty():
		_scatter_plants_and_mushrooms()
	else:
		_scatter_zone_plants()
	_scatter_trail_dung()
	if legacy_terrain_cover:
		_scatter_grass()
		_scatter_rocks_debris()
	_scatter_feature_rocks()
	_scatter_spring_blooms()
	_scatter_other_mushrooms()
	_build_multimeshes()
	if mushrooms_highlighted:
		set_mushrooms_highlighted(true)


func _configure_groups() -> void:
	for n in PLANTS:
		group_cfg[n] = {"mesh": n, "begin": 0.0, "end": PLANTS[n].range, "shadows": true}
	for n in MUSHROOMS:
		group_cfg[n] = {"mesh": n, "begin": 0.0, "end": 55.0 if n == "mushroom_cluster" else 45.0, "shadows": true}
	for m: Array in OtherMushrooms.models():
		var key := OtherMushrooms.group_key(m[0], m[1])
		group_cfg[key] = {"mesh": key, "begin": 0.0, "end": 45.0, "shadows": true}
	for n in (GRASS_NEAR.keys() if legacy_terrain_cover else []):
		group_cfg["g_near_" + n] = {"mesh": n, "begin": 0.0, "end": grass_near_range, "shadows": grass_shadows,
			"material": grass_materials[n], "custom": true}
	for n in (GRASS_FAR if legacy_terrain_cover else []):
		group_cfg["g_far_" + n] = {"mesh": n, "begin": grass_near_range - 4.0, "end": grass_far_range, "shadows": false,
			"material": grass_materials[n], "custom": true}
	for n in ROCKS:
		group_cfg[n] = {"mesh": n, "begin": 0.0, "end": ROCKS[n][1], "shadows": ROCKS[n][1] > 40.0}
	for n in DUNG:
		group_cfg["dung_" + n] = {"mesh": "dung_" + n, "begin": 0.0, "end": DUNG[n].range, "shadows": n != "pellets"}
	for n in ["dry_branches_medium_01_a", "dry_branches_medium_01_b"]:
		group_cfg[n] = {"mesh": n, "begin": 0.0, "end": 60.0, "shadows": true}


func _scatter_plants_and_mushrooms() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "plants"])
	var s := data.size_m()
	var area := s.x * s.y
	var n_try := int(area * cluster_density * 2.0)
	var clusters := 0
	for c in n_try:
		var cx := data.origin.x + rng.randf() * s.x
		var cz := data.origin.y + rng.randf() * s.y
		var w := data.get_surface(cx, cz)
		var suit := (w.x + w.y) * (1.0 - _rockiness(cx, cz)) * (0.6 + 0.8 * (noise2.get_noise_2d(cx, cz) * 0.5 + 0.5))
		if _in_detail(cx, cz):
			suit *= 3.0
		if rng.randf() > suit * 0.5:
			continue
		clusters += 1
		var n_pl := rng.randi_range(2, 9)
		var spread := rng.randf_range(1.0, 4.5)
		for k in n_pl:
			var px := cx + rng.randfn(0.0, spread)
			var pz := cz + rng.randfn(0.0, spread)
			if not data.contains(px, pz) or _rockiness(px, pz) > 0.5 or data.in_water(px, pz, 0.4) or data.get_trail(px, pz) > 0.3:
				continue
			if not data.tree_free(px, pz, 0.4) or rng.randf() < data.get_litter(px, pz) * 0.8:
				continue
			var variant := _pick(rng, PLANTS)
			var sc := rng.randf_range(0.8, 1.2)
			var xf := _ground_xform(px, pz, rng.randf() * TAU, sc, 0.25, 0.02)
			_add(variant, _cell_of(px, pz), xf)
			if registry:
				registry.add("plant", variant, xf, {"representative": "Prangos/Ferula (çaşır)"})
			# mushrooms around dead/old root crowns (synthetic association)
			var p_m := 0.75 if variant == "casir_dry_root_remnant" else (0.45 if variant == "casir_dry_stalk" else 0.08)
			if rng.randf() < p_m:
				for m in rng.randi_range(1, 4):
					var a := rng.randf() * TAU
					var r := rng.randf_range(0.15, 1.1)
					_place_mushroom(rng, px + cos(a) * r, pz + sin(a) * r)
	stats["clusters"] = clusters
	# a few isolated mushrooms in meadow (scale-free background)
	for i in int(area * 0.0015):
		var x := data.origin.x + rng.randf() * s.x
		var z := data.origin.y + rng.randf() * s.y
		if data.get_surface(x, z).x > 0.4 and rng.randf() < 0.5:
			_place_mushroom(rng, x, z)


func _zone_index(x: float, z: float) -> int:
	if zones.is_empty():
		return -1
	var hit := FieldZones.weight_at(zones, Vector2(x, z))
	return hit.index if hit.weight > 0.25 else -1


func _casir_site_ok(px: float, pz: float) -> bool:
	return data.contains(px, pz) and _rockiness(px, pz) <= 0.5 and not data.in_water(px, pz, 0.4) \
		and data.get_trail(px, pz) <= 0.3 and data.tree_free(px, pz, 0.4)


## Zone layout: dense çaşır patches, a few stray plants elsewhere, mushrooms only here and there.
## Older patches hold more dry stalks and root crowns, which is where most mushrooms appear.
func _scatter_zone_plants() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "zone plants"])
	var clusters := 0
	for zone: Dictionary in zones:
		var age: float = zone.age
		var table := {
			"casir_young_rosette": {"w": lerpf(0.42, 0.12, age)},
			"casir_flowering": {"w": lerpf(0.32, 0.14, age)},
			"casir_fruiting": {"w": 0.14},
			"casir_dry_stalk": {"w": lerpf(0.08, 0.32, age)},
			"casir_dry_root_remnant": {"w": lerpf(0.04, 0.24, age)},
		}
		var box := FieldZones.bounds(zone)
		# patchy stands: dense clumps with bare ground between them
		var wanted := int(FieldZones.area_m2(zone) / 28.0)
		var tries := 0
		var made := 0
		while made < wanted and tries < wanted * 12:
			tries += 1
			var c := box.position + box.size * Vector2(rng.randf(), rng.randf())
			var w := FieldZones.weight(zone, c)
			if rng.randf() > w * smoothstep(-0.15, 0.25, noise.get_noise_2dv(c + Vector2(37.0, -11.0) * float(zone.index + 1))):
				continue
			made += 1
			for k in rng.randi_range(7, 15):
				var p := c + Vector2(rng.randfn(0.0, 1.2), rng.randfn(0.0, 1.2))
				if FieldZones.weight(zone, p) < 0.08 or not _casir_site_ok(p.x, p.y):
					continue
				_place_casir(rng, p, _pick(rng, table), zone.index)
		clusters += made
	# a few stray plants between the patches
	var s := data.size_m()
	for i in int(s.x * s.y / 9000.0):
		var c := data.origin + s * Vector2(rng.randf(), rng.randf())
		var w := data.get_surface(c.x, c.y)
		if FieldZones.weight_at(zones, c).weight > 0.0 or rng.randf() > (w.x + w.y) * 0.7:
			continue
		for k in rng.randi_range(1, 3):
			var p := c + Vector2(rng.randfn(0.0, 1.2), rng.randfn(0.0, 1.2))
			if _casir_site_ok(p.x, p.y):
				_place_casir(rng, p, _pick(rng, PLANTS), -1)
	stats["clusters"] = clusters
	# very rare lone meadow mushrooms
	for i in int(s.x * s.y * 0.0015 * 0.12 * mushroom_rarity):
		var x := data.origin.x + rng.randf() * s.x
		var z := data.origin.y + rng.randf() * s.y
		if data.get_surface(x, z).x > 0.4 and rng.randf() < 0.5:
			_place_mushroom(rng, x, z)


func _place_casir(rng: RandomNumberGenerator, p: Vector2, variant: String, zone: int) -> void:
	if rng.randf() < data.get_litter(p.x, p.y) * 0.8:
		return
	var xf := _ground_xform(p.x, p.y, rng.randf() * TAU, rng.randf_range(0.8, 1.2), 0.25, 0.02)
	_add(variant, _cell_of(p.x, p.y), xf)
	if zone >= 0:
		zone_plants[zone] += 1
	if registry:
		registry.add("plant", variant, xf, {"representative": "Prangos/Ferula (çaşır)", "zone": zone})
	var p_m := 0.75 if variant == "casir_dry_root_remnant" else (0.45 if variant == "casir_dry_stalk" else 0.05)
	if rng.randf() < p_m * 0.5 * mushroom_rarity:
		for m in rng.randi_range(1, 3):
			var a := rng.randf() * TAU
			var r := rng.randf_range(0.15, 1.0)
			_place_mushroom(rng, p.x + cos(a) * r, p.y + sin(a) * r)


## Add flowering plants after the original plants and mushrooms are registered.
## An independent seed keeps the legacy plant and mushroom transforms stable.
func _scatter_spring_blooms() -> void:
	if casir_bloom_density <= 0.0:
		return
	const VARIANT := "casir_flowering"
	const SPACING := 0.82
	var blocked := {}
	for p in mushroom_sites:
		_mark_bloom_clearance(blocked, Vector2(p.x, p.z))
	for kind: String in PLANTS:
		for batch: Array in buckets.get(kind, {}).values():
			for item: Array in batch:
				var xf: Transform3D = item[0]
				_mark_bloom_clearance(blocked, Vector2(xf.origin.x, xf.origin.z))

	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "spring umbel clusters"])
	var extent := data.size_m()
	for i in int(extent.x * extent.y * casir_bloom_density):
		var center := data.origin + extent * Vector2(rng.randf(), rng.randf())
		var soil := data.get_surface(center.x, center.y)
		var patch := smoothstep(-0.4, 0.52, noise2.get_noise_2dv(center))
		var suitability := (soil.x + 0.63 * soil.y) * (0.33 + patch * 0.67)
		if not zones.is_empty():
			suitability *= 0.03 + 1.8 * FieldZones.weight_at(zones, center).weight
		if rng.randf() > suitability * (1.58 if _in_detail(center.x, center.y) else 0.91):
			continue
		var radius := rng.randf_range(1.1, 3.7)
		for j in rng.randi_range(2, 6):
			var at := center + Vector2.from_angle(rng.randf() * TAU) * radius * sqrt(rng.randf())
			if not data.contains(at.x, at.y) or data.in_water(at.x, at.y, 0.45):
				continue
			if _rockiness(at.x, at.y) > 0.48 or data.get_trail(at.x, at.y) > 0.20:
				continue
			if _bloom_clearance_occupied(blocked, at, SPACING):
				continue
			_mark_bloom_clearance(blocked, at)
			var xf := _ground_xform(at.x, at.y, rng.randf() * TAU, rng.randf_range(0.75, 1.23), 0.25, 0.018)
			_add(VARIANT, _cell_of(at.x, at.y), xf)
			if registry:
				registry.add("plant", VARIANT, xf, {"representative": "Prangos/Ferula (çaşır)", "extra_spring_bloom": true})
			stats["casir_extra_bloom"] = stats.get("casir_extra_bloom", 0) + 1


func _mark_bloom_clearance(grid: Dictionary, at: Vector2) -> void:
	var key := Vector2i(floori(at.x), floori(at.y))
	if not grid.has(key):
		grid[key] = PackedVector2Array()
	var points: PackedVector2Array = grid[key]
	points.append(at)
	grid[key] = points


func _bloom_clearance_occupied(grid: Dictionary, at: Vector2, spacing: float) -> bool:
	var key := Vector2i(floori(at.x), floori(at.y))
	for y in range(-1, 2):
		for x in range(-1, 2):
			if not grid.has(key + Vector2i(x, y)):
				continue
			for p: Vector2 in grid[key + Vector2i(x, y)]:
				if at.distance_squared_to(p) < spacing * spacing:
					return true
	return false


func _place_mushroom(rng: RandomNumberGenerator, x: float, z: float, extra := {}) -> void:
	if not data.contains(x, z) or data.in_water(x, z, 0.3) or not data.tree_free(x, z, 0.15):
		return
	var v := _pick(rng, MUSHROOMS)
	var sc := rng.randf_range(0.8, 1.25)
	var xf := _ground_xform(x, z, rng.randf() * TAU, sc, 0.7, 0.004)
	mushroom_sites.append(xf.origin)
	var presence := mushroom_density_rng.randf()
	if mushroom_density <= 0.0 or (mushroom_density < 1.0 and presence >= mushroom_density):
		return
	_add(v, _cell_of(x, z), xf)
	mushroom_pts.append(xf.origin)
	var zone := _zone_index(x, z)
	if zone >= 0:
		zone_mushrooms[zone] += 1
	if registry:
		var meta := {"cap_diameter_cm_approx": snappedf(MUSHROOMS[v].cap_cm * sc, 0.1)}
		if not zones.is_empty():
			meta["zone"] = zone
		meta.merge(extra)
		registry.add("mushroom", v.trim_prefix("mushroom_"), xf, meta)
	if extra.has("near_dung"):
		stats["dung_mushrooms"] = stats.get("dung_mushrooms", 0) + 1


# ------------------------------------------------------------------ other (non-target) mushrooms
## Habitat signals in 0..1 used by OtherMushrooms.suitability(), rescaled to this map's 5-95 % range.
## manure: Vector2i(4 m cell) -> dung count.
func _habitat(x: float, z: float, manure: Dictionary) -> Dictionary:
	var raw := _habitat_raw(x, z, manure)
	if habitat_range.is_empty():
		return raw
	for k: String in raw:
		var r: Array = habitat_range[k]
		raw[k] = clampf((raw[k] - r[0]) / maxf(r[1] - r[0], 0.001), 0.0, 1.0)
	return raw


func _calibrate_habitat(rng: RandomNumberGenerator, manure: Dictionary) -> void:
	habitat_range.clear()
	var samples := {}
	var s := data.size_m()
	for i in 3000:
		var c := data.origin + s * Vector2(rng.randf(), rng.randf())
		if data.in_water(c.x, c.y, 0.3) or _rockiness(c.x, c.y) > 0.5:
			continue
		var h := _habitat_raw(c.x, c.y, manure)
		for k: String in h:
			if not samples.has(k):
				samples[k] = PackedFloat32Array()
			samples[k].append(h[k])
	for k: String in samples:
		var v: PackedFloat32Array = samples[k]
		v.sort()
		habitat_range[k] = [v[int(v.size() * 0.05)], v[int(v.size() * 0.95)]]
	stats["habitat_range"] = habitat_range


func _habitat_raw(x: float, z: float, manure: Dictionary) -> Dictionary:
	var w := data.get_surface(x, z)  # lush, dry, bare soil, gravel
	var lush := w.x / maxf(w.x + w.y, 0.01)
	var wet := smoothstep(30.0, 2.0, data.get_stream_edge(x, z))
	var n2 := noise2.get_noise_2d(x * 1.7, z * 1.7)
	var moisture := clampf(0.55 * wet + 0.4 * lush + 0.15 * n2, 0.0, 1.0)
	var dung := 0
	var c := Vector2i(floori(x / 4.0), floori(z / 4.0))
	for dj in range(-1, 2):
		for di in range(-1, 2):
			dung += int(manure.get(c + Vector2i(di, dj), 0))
	var nitrogen := clampf(0.3 * w.z + 0.45 * minf(dung / 3.0, 1.0) + 0.3 * smoothstep(0.0, 0.5, data.get_trail(x, z))
		+ 0.1 * noise.get_noise_2d(z * 0.3, x * 0.3), 0.0, 1.0)
	return {"moisture": moisture, "nitrogen": nitrogen, "vegetation": _grass_prob(x, z)}


func _other_site_ok(x: float, z: float, taken: Dictionary) -> bool:
	if not data.contains(x, z) or data.in_water(x, z, 0.3) or not data.tree_free(x, z, 0.15):
		return false
	if _rockiness(x, z) > 0.5 or data.get_trail(x, z) > 0.6 or _on_dung(x, z):
		return false
	var key := Vector2i(floori(x * 8.0), floori(z * 8.0))
	for dj in range(-1, 2):
		for di in range(-1, 2):
			for p: Vector2 in taken.get(key + Vector2i(di, dj), []):
				if p.distance_squared_to(Vector2(x, z)) < 0.07 * 0.07:
					return false
	return true


func _mark_taken(taken: Dictionary, x: float, z: float) -> void:
	var key := Vector2i(floori(x * 8.0), floori(z * 8.0))
	if not taken.has(key):
		taken[key] = []
	taken[key].append(Vector2(x, z))


## Five non-target species (YOLO "other_mushroom") placed by habitat suitability, after every
## other layer so the çaşır plants, mushrooms, dung, rocks and blooms keep their seeded layout.
func _scatter_other_mushrooms() -> void:
	if other_mushroom_density <= 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "other mushrooms"])
	var manure := {}
	for kind: String in DUNG:
		for batch: Array in buckets.get("dung_" + kind, {}).values():
			for item: Array in batch:
				var o: Vector3 = (item[0] as Transform3D).origin
				var c := Vector2i(floori(o.x / 4.0), floori(o.z / 4.0))
				manure[c] = int(manure.get(c, 0)) + 1
	_calibrate_habitat(rng, manure)
	var taken := {}
	for p in mushroom_sites:  # keep clear of çaşır mushrooms
		_mark_taken(taken, p.x, p.z)
	var abundance := {}
	for species: String in OtherMushrooms.SPECIES:
		abundance[species] = {"w": OtherMushrooms.SPECIES[species].abundance}
	var counts := {}
	var s := data.size_m()
	for i in int(s.x * s.y * other_mushroom_density):
		var species := _pick(rng, abundance)
		var c := data.origin + s * Vector2(rng.randf(), rng.randf())
		if not _other_site_ok(c.x, c.y, taken):
			continue
		var h := _habitat(c.x, c.y, manure)
		if rng.randf() > OtherMushrooms.suitability(species, h):
			continue
		var sp: Dictionary = OtherMushrooms.SPECIES[species]
		var n := rng.randi_range(sp.group[0], sp.group[1])
		var ring_r: float = float(sp.spread) * rng.randf_range(0.6, 1.4)
		var arc0 := rng.randf() * TAU
		var arc := rng.randf_range(0.35, 1.0) * TAU
		for k in n:
			var at := c
			if sp.ring:  # fairy ring / arc around c
				var a := arc0 + arc * (float(k) + rng.randf_range(-0.3, 0.3)) / maxf(n, 1)
				at = c + Vector2.from_angle(a) * ring_r * rng.randf_range(0.93, 1.07)
			elif k > 0:
				at = c + Vector2(rng.randfn(0.0, sp.spread * 0.5), rng.randfn(0.0, sp.spread * 0.5))
			if not _other_site_ok(at.x, at.y, taken):
				continue
			_place_other_mushroom(rng, species, at, h, counts)
			_mark_taken(taken, at.x, at.y)
	stats["other_mushrooms"] = other_mushroom_pts.size()
	stats["other_mushroom_species"] = counts


func _place_other_mushroom(rng: RandomNumberGenerator, species: String, at: Vector2, h: Dictionary, counts: Dictionary) -> void:
	var variant := OtherMushrooms.pick_variant(rng, species)
	var sc := rng.randf_range(0.85, 1.15)
	var sink := 0.003 if species == "lycoperdon_pratense" else 0.004
	var xf := _ground_xform(at.x, at.y, rng.randf() * TAU, sc, 0.7, sink)
	_add(OtherMushrooms.group_key(species, variant), _cell_of(at.x, at.y), xf)
	other_mushroom_pts.append(xf.origin)
	counts[species] = int(counts.get(species, 0)) + 1
	if registry:
		var meta := OtherMushrooms.metadata(species, variant, "%s_%05d" % [species, counts[species]], sc)
		meta["habitat"] = {"moisture": snappedf(h.moisture, 0.01), "nitrogen": snappedf(h.nitrogen, 0.01),
			"vegetation": snappedf(h.vegetation, 0.01)}
		if not zones.is_empty():
			meta["zone"] = _zone_index(at.x, at.y)
		registry.add(OtherMushrooms.REGISTRY_CLASS, variant, xf, meta)


func _grass_prob(x: float, z: float) -> float:
	var w := data.get_surface(x, z)
	var base := w.x * 1.0 + w.y * 0.85 + w.z * 0.06 + w.w * 0.2
	var clump := smoothstep(-0.35, 0.45, noise.get_noise_2d(x, z))
	# lusher, denser strip along the stream banks (but nothing in the water)
	var edge := data.get_stream_edge(x, z)
	if edge < 8.0:
		clump = maxf(clump, smoothstep(8.0, 1.0, edge) * 0.8)
	var tread := (1.0 - data.get_trail(x, z) * 0.93) * (1.0 - data.get_litter(x, z) * 0.8)
	return clampf(base * clump * (1.0 - _rockiness(x, z)) * _dry(x, z) * tread, 0.0, 1.0)


func _grass_custom(rng: RandomNumberGenerator, x: float, z: float) -> Color:
	var w := data.get_surface(x, z)
	var dry := clampf(w.y / maxf(w.x + w.y, 0.01) + rng.randf_range(-0.25, 0.25) + noise2.get_noise_2d(x * 3.0, z * 3.0) * 0.3, 0.0, 1.0)
	return Color(dry, rng.randf(), rng.randf() * 0.5, rng.randf())


func _scatter_grass() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "grass"])
	# spatial hash of mushrooms -> keep caps mostly visible, partially covered
	var mh := {}
	for p in mushroom_sites:
		mh[Vector2i(floori(p.x * 4.0), floori(p.z * 4.0))] = p
	var s := data.size_m()
	var cells_x := ceili(s.x / cell_size)
	var cells_z := ceili(s.y / cell_size)
	for cj in cells_z:
		for ci in cells_x:
			var x0 := data.origin.x + ci * cell_size
			var z0 := data.origin.y + cj * cell_size
			var cx := x0 + cell_size * 0.5
			var cz := z0 + cell_size * 0.5
			var dens := grass_density_detail if _in_detail(cx, cz) else grass_density_outer
			var n := int(cell_size * cell_size * dens)
			for k in n:
				var x := x0 + rng.randf() * cell_size
				var z := z0 + rng.randf() * cell_size
				if not data.contains(x, z):
					continue
				var p := _grass_prob(x, z)
				if rng.randf() > p:
					continue
				if _on_dung(x, z):
					continue
				var key := Vector2i(floori(x * 4.0), floori(z * 4.0))
				if mh.has(key) and Vector2(x, z).distance_to(Vector2(mh[key].x, mh[key].z)) < 0.07:
					continue
				var mesh := _pick(rng, GRASS_NEAR, "")
				var sc := rng.randf_range(1.0, 2.0)
				var xf := _ground_xform(x, z, rng.randf() * TAU, sc, 0.6, 0.01)
				var cust := _grass_custom(rng, x, z)
				_add("g_near_" + mesh, Vector2i(ci, cj), xf, cust)
				if rng.randf() < 0.12:
					var fm: String = GRASS_FAR[rng.randi() % GRASS_FAR.size()]
					_add("g_far_" + fm, Vector2i(ci, cj), xf.scaled_local(Vector3(1.5, 1.2, 1.5)), cust)
	# deliberate partial cover: tufts right next to ~40 % of mushrooms
	for p in mushroom_sites:
		if rng.randf() < 0.4:
			var a := rng.randf() * TAU
			var r := rng.randf_range(0.06, 0.16)
			var x := p.x + cos(a) * r
			var z := p.z + sin(a) * r
			var mesh: String = ["grass_medium_01_tall_a_LOD0", "grass_medium_01_tall_b_LOD0", "grass_medium_02_a"][rng.randi() % 3]
			_add("g_near_" + mesh, _cell_of(x, z), _ground_xform(x, z, rng.randf() * TAU, rng.randf_range(1.0, 1.5), 0.6, 0.01), _grass_custom(rng, x, z))


func _scatter_rocks_debris() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "rocks"])
	var s := data.size_m()
	var n := int(s.x * s.y * 0.03)
	for i in n:
		var x := data.origin.x + rng.randf() * s.x
		var z := data.origin.y + rng.randf() * s.y
		var w := data.get_surface(x, z)
		var p := 0.08 + w.w * 1.4 + w.z * 0.25 + _rockiness(x, z) * 1.6
		if rng.randf() > p * 0.35:
			continue
		var name := _pick(rng, ROCKS, "")
		var sc := rng.randf_range(0.6, 1.6)
		# rocks: random tumble + partial burial
		var xf := _ground_xform(x, z, rng.randf() * TAU, sc, 0.8, 0.0)
		xf.basis = xf.basis * Basis(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), rng.randf_range(0.0, 0.35))
		var size_m := {"rock_4": 0.06, "rock_0": 0.12, "rock_1": 0.25, "rock_2": 0.45, "rock_3": 0.9}[name] as float
		xf.origin.y -= size_m * sc * ROCKS[name][2]
		_add(name, _cell_of(x, z), xf)
	# dry branch debris, more around plant clusters
	for i in int(s.x * s.y * 0.0012):
		var x := data.origin.x + rng.randf() * s.x
		var z := data.origin.y + rng.randf() * s.y
		var b := "dry_branches_medium_01_a" if rng.randf() < 0.5 else "dry_branches_medium_01_b"
		if data.in_water(x, z, 0.3):
			continue
		var xf := _ground_xform(x, z, rng.randf() * TAU, rng.randf_range(0.5, 0.9), 0.9, 0.01)
		_add(b, _cell_of(x, z), xf)


func _build_multimeshes() -> void:
	var mmi_count := 0
	for group in buckets:
		var cfg: Dictionary = group_cfg[group]
		var mesh: Mesh = meshes.get(cfg.mesh)
		if mesh == null:
			push_warning("missing mesh " + str(cfg.mesh))
			continue
		var holder := Node3D.new()
		holder.name = group
		add_child(holder)
		for cell in buckets[group]:
			var items: Array = buckets[group][cell]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = cfg.get("custom", false)
			mm.mesh = mesh
			mm.instance_count = items.size()
			for i in items.size():
				mm.set_instance_transform(i, items[i][0])
				if mm.use_custom_data:
					mm.set_instance_custom_data(i, items[i][1])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "c%d_%d" % [cell.x, cell.y]
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cfg.shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_begin = cfg.begin
			mmi.visibility_range_end = cfg.end
			mmi.visibility_range_end_margin = 6.0
			mmi.visibility_range_begin_margin = 4.0 if cfg.begin > 0.0 else 0.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			if cfg.has("material"):
				mmi.material_override = cfg.material
			holder.add_child(mmi)
			mmi_count += 1
	stats["multimesh_nodes"] = mmi_count
	stats["mushrooms"] = mushroom_pts.size()


## y_stretch > 1 makes the (rather flat) rock meshes chunkier for boulders/outcrop blocks.
func _place_rock(rng: RandomNumberGenerator, name: String, x: float, z: float, sc: float, tilt := 0.35, y_stretch := 1.0) -> void:
	if not data.tree_free(x, z, 0.1):
		return
	var xf := _ground_xform(x, z, rng.randf() * TAU, sc, 0.8, 0.0)
	xf.basis = xf.basis * Basis(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), rng.randf_range(0.0, tilt))
	xf.basis = xf.basis * Basis.from_scale(Vector3(1.0, y_stretch, 1.0))
	var h: float = (meshes[name] as Mesh).get_aabb().size.y
	xf.origin.y -= h * sc * y_stretch * ROCKS[name][2]
	_add(name, _cell_of(x, z), xf)


## Rocky areas (taşlık): boulder field + scree; stream (dere): pebble bed and bank stones.
func _scatter_feature_rocks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "feature_rocks"])
	var feats := data.features
	if feats == null:
		return
	const BOULDERS := {"rock_3": 0.18, "rock_2": 0.42, "rock_1": 0.4}
	const SCREE := {"rock_4": 0.55, "rock_0": 0.35, "rock_1": 0.1}
	var n_boulder := 0
	for area in feats.cfg.get("rocky_areas", []):
		var c := Vector2(area.center_xz[0], area.center_xz[1])
		var r: float = area.radius_m * 1.4
		var box := 4.0 * r * r
		# large boulders, loosely clustered
		for i in int(box * float(area.boulder_density)):
			var x := c.x + rng.randf_range(-r, r)
			var z := c.y + rng.randf_range(-r, r)
			var m := feats.rocky_mask(area, Vector2(x, z))
			if m <= 0.05 or rng.randf() > m * (0.5 + 0.5 * (noise.get_noise_2d(x * 2.0, z * 2.0) * 0.5 + 0.5)):
				continue
			var name := _pick(rng, BOULDERS, "")
			var sc := rng.randf_range(0.8, 1.7) if name != "rock_3" else rng.randf_range(0.55, 1.3)
			_place_rock(rng, name, x, z, sc, 0.6, rng.randf_range(1.3, 2.4))
			n_boulder += 1
		# scree / gravel stones between the slabs
		for i in int(box * 1.0):
			var x := c.x + rng.randf_range(-r, r)
			var z := c.y + rng.randf_range(-r, r)
			if rng.randf() > feats.rocky_mask(area, Vector2(x, z)) * 0.8:
				continue
			_place_rock(rng, _pick(rng, SCREE, ""), x, z, rng.randf_range(0.6, 1.6))
	stats["rocky_boulders"] = n_boulder
	# stream bed pebbles (visible through the water) and stones on the banks
	var n_peb := 0
	for k in range(0, feats.line.size(), 2):
		var p: Vector2 = feats.line[k]
		var hw: float = feats.line_hw[k]
		var tang := (feats.line[mini(k + 1, feats.line.size() - 1)] - feats.line[maxi(k - 1, 0)]).normalized()
		var nrm := Vector2(-tang.y, tang.x)
		for i in 3:
			var off := rng.randf_range(-hw * 1.05, hw * 1.05)
			var q := p + nrm * off + tang * rng.randf_range(-0.5, 0.5)
			if not data.contains(q.x, q.y):
				continue
			_place_rock(rng, _pick(rng, SCREE, ""), q.x, q.y, rng.randf_range(0.6, 1.5), 0.6)
			n_peb += 1
		if rng.randf() < 0.12:
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var q2 := p + nrm * side * (hw + rng.randf_range(-0.3, 1.2))
			if data.contains(q2.x, q2.y):
				_place_rock(rng, "rock_2" if rng.randf() < 0.6 else "rock_1", q2.x, q2.y, rng.randf_range(0.6, 1.3), 0.5, rng.randf_range(1.2, 2.0))
	stats["stream_stones"] = n_peb


# ------------------------------------------------------------------ animal trail dung
func _on_dung(x: float, z: float) -> bool:
	var key := Vector2i(floori(x * 2.0), floori(z * 2.0))
	if not dung_hash.has(key):
		return false
	for d in dung_hash[key]:
		if Vector2(x, z).distance_to(Vector2(d[0].x, d[0].z)) < d[1]:
			return true
	return false


func _place_dung(rng: RandomNumberGenerator, x: float, z: float, trail_name: String) -> void:
	if not data.contains(x, z) or data.in_water(x, z, 0.35) or _rockiness(x, z) > 0.6 or _on_dung(x, z) or not data.tree_free(x, z, 0.4):
		return
	var v := _pick(rng, DUNG)
	var sc: float = rng.randf_range(0.8, 1.35) if v != "pellets" else rng.randf_range(0.8, 1.3)
	var xf := _ground_xform(x, z, rng.randf() * TAU, sc, 1.0, 0.004)
	_add("dung_" + v, _cell_of(x, z), xf)
	var radius: float = (Dung.PAT_RADIUS * 1.25 if v != "pellets" else 0.07) * sc
	var key := Vector2i(floori(x * 2.0), floori(z * 2.0))
	for dj in range(-1, 2):
		for di in range(-1, 2):
			var k2 := key + Vector2i(di, dj)
			if not dung_hash.has(k2):
				dung_hash[k2] = []
			dung_hash[k2].append([xf.origin, radius])
	var did := -1
	if registry:
		did = registry.add("dung", v, xf, {"trail": trail_name, "radius_m_approx": snappedf(radius, 0.01)})
	# mushroom flush around (mostly older) dung: a ring just outside the pat + a few further out
	var cfg: Dictionary = DUNG[v]
	if rng.randf() < cfg.p_mush * (mushroom_rarity if not zones.is_empty() else 1.0):
		var n := rng.randi_range(cfg.n[0], cfg.n[1])
		var a0 := rng.randf() * TAU
		for m in n:
			var a := a0 + TAU * m / n + rng.randf_range(-0.5, 0.5)
			var r: float = radius + (rng.randf_range(0.03, 0.25) if rng.randf() < 0.7 else rng.randf_range(0.25, 1.0))
			_place_mushroom(rng, x + cos(a) * r, z + sin(a) * r, {"near_dung": did})


## Dung along each trail (denser where animals linger near the water), some strays beside it.
func _scatter_trail_dung() -> void:
	var feats := data.features
	if feats == null or feats.trails.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "dung"])
	var cfgs: Array = feats.cfg.get("trails", [])
	var n_dung := 0
	for ti in feats.trails.size():
		var tr: Dictionary = feats.trails[ti]
		var tc: Dictionary = cfgs[ti]
		var line: PackedVector2Array = tr.line
		var hw: PackedFloat32Array = tr.hw
		var per_m := float(tc.get("dung_per_100m", 8.0)) / 100.0
		var mult := float(tc.get("dung_near_water_mult", 3.0))
		for k in range(0, line.size(), 2):  # every metre
			var p := line[k]
			var near_w := smoothstep(20.0, 3.0, data.get_stream_edge(p.x, p.y))
			if rng.randf() > per_m * (1.0 + near_w * (mult - 1.0)):
				continue
			var tang := (line[mini(k + 1, line.size() - 1)] - line[maxi(k - 1, 0)]).normalized()
			var nrm := Vector2(-tang.y, tang.x)
			var q := p + nrm * rng.randfn(0.0, hw[k] * 1.3) + tang * rng.randf_range(-0.5, 0.5)
			_place_dung(rng, q.x, q.y, tr.name)
			if rng.randf() < 0.3:  # grazing strays off the tread
				var q2 := p + nrm * rng.randfn(0.0, 5.0) + tang * rng.randfn(0.0, 3.0)
				_place_dung(rng, q2.x, q2.y, tr.name)
	for g in DUNG:
		n_dung += stats.get("dung_" + g, 0)
	stats["dung"] = n_dung
