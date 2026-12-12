class_name Forest
extends Node3D
## Draws the trees/shrubs planned by TerrainFeatures (data.trees): procedural meshes from
## tree_builder.gd, 3 LODs as regional MultiMeshInstance3D cells with visibility-range crossfade,
## trunk colliders (layer 2, like the ecosystem boulders) and "tree" entries in the annotation registry.
## Synthetic layout — çamlık / kavaklık / ardıçlık are visual stand-ins, not forest inventory data.

@export var terrain_path: NodePath = ^"../Terrain"
@export var registry_path: NodePath = ^"../AnnotationRegistry"
@export var cell_size := 50.0
@export var shadows := true
@export_range(0.5, 2.0, 0.05) var lod_distance_scale := 1.0

const TreeBuilder := preload("res://scripts/environment/tree_builder.gd")
const TEX := "res://assets/trees/textures/"
const BARK_SHADER := preload("res://shaders/tree_bark.gdshader")
const LEAF_SHADER := preload("res://shaders/tree_foliage.gdshader")
## LOD distance bands (m): [lod0 end, lod1 end, lod2 end]
const RANGES := {
	"pine": [45.0, 190.0, 1400.0], "pine_young": [38.0, 140.0, 700.0], "poplar": [50.0, 210.0, 1400.0],
	"willow": [45.0, 180.0, 1000.0], "juniper": [32.0, 110.0, 450.0],
}
const FOLIAGE_LOOK := {  # tint, tint_var, backlight, roughness
	"pine": [Color(0.92, 1.0, 0.94), Color(0.82, 0.92, 0.78), Color(0.14, 0.2, 0.1), 0.7],
	"poplar": [Color(0.96, 1.0, 0.96), Color(1.18, 1.22, 1.16), Color(0.34, 0.44, 0.16), 0.58],  # silvery leaf undersides
	"willow": [Color(1.0, 1.0, 1.0), Color(1.08, 1.1, 1.12), Color(0.3, 0.36, 0.2), 0.68],
	"juniper": [Color(0.95, 1.0, 1.0), Color(0.84, 0.9, 0.96), Color(0.12, 0.16, 0.12), 0.75],
}
const BARK_TINT := {"pine": Color(1, 1, 1), "pine_young": Color(1, 1, 1), "poplar": Color(1, 1, 1),
	"willow": Color(1.45, 1.38, 1.3), "juniper": Color(1.2, 0.98, 0.85)}

var data: TerrainData
var registry: AnnotationRegistry
var protos := {}   # "sp:v" -> {lods, height, trunk_radius, crown_radius}
var stats := {}


func _ready() -> void:
	var terrain: Terrain = get_node(terrain_path)
	registry = get_node_or_null(registry_path)
	if terrain.data.heights.is_empty():
		await terrain.terrain_ready
	data = terrain.data
	build()


func _bark_mat(sp: String) -> ShaderMaterial:
	var kinds: Array = TreeBuilder.species_info(sp).bark
	var m := ShaderMaterial.new()
	m.shader = BARK_SHADER
	m.set_shader_parameter("albedo_lower", load(TEX + "bark_%s_albedo.png" % kinds[0]))
	m.set_shader_parameter("normal_lower", load(TEX + "bark_%s_normal.png" % kinds[0]))
	m.set_shader_parameter("albedo_upper", load(TEX + "bark_%s_albedo.png" % kinds[1]))
	m.set_shader_parameter("normal_upper", load(TEX + "bark_%s_normal.png" % kinds[1]))
	m.set_shader_parameter("tint", BARK_TINT[sp])
	return m


func _leaf_mat(sp: String) -> ShaderMaterial:
	var fol: String = TreeBuilder.species_info(sp).foliage
	var look: Array = FOLIAGE_LOOK[fol]
	var m := ShaderMaterial.new()
	m.shader = LEAF_SHADER
	m.set_shader_parameter("leaf_atlas", load(TEX + "foliage_%s.png" % fol))
	m.set_shader_parameter("tint", Vector3(look[0].r, look[0].g, look[0].b))
	m.set_shader_parameter("tint_var", Vector3(look[1].r, look[1].g, look[1].b))
	m.set_shader_parameter("backlight_color", Vector3(look[2].r, look[2].g, look[2].b))
	m.set_shader_parameter("roughness", look[3])
	return m


func build() -> void:
	var t0 := Time.get_ticks_msec()
	var builder := TreeBuilder.new()
	var mats := {}
	# group instances: key "sp:v" -> cell -> [Transform3D]
	var groups := {}
	for t in data.trees:
		var key := "%s:%d" % [t.sp, t.v]
		if not protos.has(key):
			if not mats.has(t.sp):
				mats[t.sp] = [_bark_mat(t.sp), _leaf_mat(t.sp)]
			protos[key] = builder.build(t.sp, t.v, mats[t.sp][0], mats[t.sp][1])
		var xf := Transform3D(Basis(Vector3.UP, t.yaw).scaled(Vector3.ONE * t.s), t.pos - Vector3(0, 0.12 * t.s, 0))
		var cell := Vector2i(floori(t.pos.x / cell_size), floori(t.pos.z / cell_size))
		if not groups.has(key):
			groups[key] = {}
		if not groups[key].has(cell):
			groups[key][cell] = []
		groups[key][cell].append(xf)
		stats[t.sp] = stats.get(t.sp, 0) + 1
		var proto: Dictionary = protos[key]
		if registry:
			registry.add("tree", t.sp, xf, {"taxon": TreeBuilder.species_info(t.sp).taxon, "stand": t.area,
				"height_m_approx": snappedf(proto.height * t.s, 0.1), "crown_radius_m_approx": snappedf(proto.crown_radius * t.s, 0.1)})
	var nodes := 0
	for key in groups:
		var sp: String = key.get_slice(":", 0)
		var rg: Array = RANGES[sp]
		var holder := Node3D.new()
		holder.name = key.replace(":", "_")
		add_child(holder)
		for cell in groups[key]:
			var items: Array = groups[key][cell]
			for lod in 3:
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.mesh = protos[key].lods[lod]
				mm.instance_count = items.size()
				for i in items.size():
					mm.set_instance_transform(i, items[i])
				var mmi := MultiMeshInstance3D.new()
				mmi.name = "c%d_%d_lod%d" % [cell.x, cell.y, lod]
				mmi.multimesh = mm
				mmi.visibility_range_begin = 0.0 if lod == 0 else float(rg[lod - 1]) * lod_distance_scale
				mmi.visibility_range_end = float(rg[lod]) * lod_distance_scale
				mmi.visibility_range_begin_margin = 0.0 if lod == 0 else 6.0
				mmi.visibility_range_end_margin = 6.0
				mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				holder.add_child(mmi)
				nodes += 1
	_build_colliders()
	stats["trees_total"] = data.trees.size()
	stats["prototypes"] = protos.size()
	stats["multimesh_nodes"] = nodes
	stats["generation_ms"] = Time.get_ticks_msec() - t0
	print("[forest] ", stats)


func _build_colliders() -> void:
	var body := StaticBody3D.new()
	body.name = "TreeColliders"
	body.collision_layer = 2
	body.collision_mask = 0
	add_child(body)
	var shapes := {}
	for t in data.trees:
		if t.sp == "juniper":
			continue
		var proto: Dictionary = protos["%s:%d" % [t.sp, t.v]]
		var r := snappedf(float(proto.trunk_radius) * t.s * 0.8, 0.05)
		var h := 3.0
		var key := "%.2f" % r
		if not shapes.has(key):
			var cyl := CylinderShape3D.new()
			cyl.radius = maxf(r, 0.08)
			cyl.height = h
			shapes[key] = cyl
		var cs := CollisionShape3D.new()
		cs.shape = shapes[key]
		cs.position = t.pos + Vector3(0, h * 0.5, 0)
		body.add_child(cs)
	stats["colliders"] = body.get_child_count()
