class_name AnnotationRegistry
extends Node
## Data-generation / test layer ONLY. Holds per-instance class metadata
## (mushroom / plant ids, variants, transforms) produced by the procedural scatter,
## so a later ML phase can project boxes or masks from an RGB SubViewport camera.
## The simulation itself never reads this; delete the node and nothing else changes.
## NOTE: the distribution is synthetic, not an ecological prediction.

const CLASS_IDS := {
	"mushroom": 0,
	"plant": 1,
	"dung": 2,
	"tree": 3,
	"other_mushroom": 4,  # non-target species; YOLO index is OtherMushrooms.YOLO_CLASS_ID (1)
}

var entries: Array[Dictionary] = []


func clear() -> void:
	entries.clear()


## Drop the given classes but keep the rest (e.g. trees registered by the forest), renumbering ids.
func clear_classes(classes: Array) -> void:
	entries = entries.filter(func(e: Dictionary) -> bool: return not classes.has(e["class"]))
	for i in entries.size():
		entries[i].id = i


func add(cls: String, variant: String, xform: Transform3D, extra := {}) -> int:
	var id := entries.size()
	var e := {
		"id": id,
		"class": cls,
		"class_id": CLASS_IDS.get(cls, -1),
		"variant": variant,
		"position": [xform.origin.x, xform.origin.y, xform.origin.z],
		"basis_scale": xform.basis.get_scale().x,
		"yaw_deg": rad_to_deg(xform.basis.get_euler().y),
	}
	e.merge(extra)
	entries.append(e)
	return id


func count(cls: String) -> int:
	return entries.filter(func(e): return e["class"] == cls).size()


func in_radius(cls: String, center: Vector3, radius: float) -> Array:
	var r2 := radius * radius
	return entries.filter(func(e):
		if e["class"] != cls:
			return false
		var p := Vector3(e.position[0], e.position[1], e.position[2])
		return p.distance_squared_to(center) <= r2)


func save_json(path := "user://annotations.json") -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"note": "synthetic procedural layout, not ecological data", "entries": entries}, "  "))
	return ProjectSettings.globalize_path(path)
