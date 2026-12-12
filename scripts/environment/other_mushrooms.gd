class_name OtherMushrooms
extends RefCounted
## Non-target grassland mushrooms that share the pasture with çaşır mantarı.
## Built in Blender by blender/scripts/10_other_mushrooms.py -> assets/mushrooms/other/*.glb.
## All of them are labelled as one YOLO class, "other_mushroom" (index 1); çaşır stays "mushroom" (0).
##
## Habitat preferences (0..1, Gaussian tolerance) from field-guide ecology, mapped onto the
## synthetic terrain signals in habitat(). The layout is SYNTHETIC, not an ecological prediction.
##   moisture   : soil wetness (stream proximity + lush turf)
##   nitrogen   : nutrient enrichment (livestock trails, dung, bare manured soil)
##   vegetation : grass cover density around the point

const REGISTRY_CLASS := "other_mushroom"
const YOLO_CLASS := "other_mushroom"
const YOLO_CLASS_ID := 1
const DIR := "res://assets/mushrooms/other/%s_%s.glb"

const SPECIES := {
	"melanoleuca_cognata": {
		"name": "Melanoleuca cognata",
		# spring cavalier: nutrient-rich grassland and pasture edges, troops of a few
		"moisture": [0.5, 0.3], "nitrogen": [0.65, 0.3], "vegetation": [0.6, 0.35],
		"abundance": 0.9, "group": [1, 4], "spread": 0.45, "ring": false,
		"variants": {"young": 0.25, "mature": 0.35, "aged": 0.22, "damaged": 0.18},
		"cap_cm": {"young": 4.2, "mature": 7.9, "aged": 10.2, "damaged": 8.1},
	},
	"lycoperdon_pratense": {
		"name": "Lycoperdon pratense",
		# meadow puffball: short, grazed, well-drained turf
		"moisture": [0.35, 0.3], "nitrogen": [0.4, 0.35], "vegetation": [0.4, 0.3],
		"abundance": 1.2, "group": [1, 6], "spread": 0.6, "ring": false,
		"variants": {"young": 0.3, "mature": 0.45, "aged": 0.25},
		"cap_cm": {"young": 2.5, "mature": 3.6, "aged": 4.0},
	},
	"entoloma_sericeum": {
		"name": "Entoloma sericeum",
		# silky pinkgill: unimproved, nutrient-poor, moist grassland
		"moisture": [0.6, 0.25], "nitrogen": [0.15, 0.2], "vegetation": [0.7, 0.3],
		"abundance": 1.0, "group": [1, 5], "spread": 0.35, "ring": false,
		"variants": {"young": 0.25, "mature": 0.35, "aged": 0.25, "damaged": 0.15},
		"cap_cm": {"young": 2.1, "mature": 3.6, "aged": 4.6, "damaged": 3.4},
	},
	"hygrocybe_conica": {
		"name": "Hygrocybe conica",
		# blackening waxcap: damp, unfertilised old grassland; solitary or a few
		"moisture": [0.75, 0.22], "nitrogen": [0.12, 0.2], "vegetation": [0.65, 0.3],
		"abundance": 1.5, "group": [1, 3], "spread": 0.3, "ring": false,
		"variants": {"young": 0.25, "mature": 0.35, "aged": 0.25, "damaged": 0.15},
		"cap_cm": {"young": 2.6, "mature": 4.2, "aged": 4.5, "damaged": 3.6},
	},
	"clitocybe_rivulosa": {
		"name": "Clitocybe rivulosa",
		# fool's funnel: grazed grassland and lawns, in rings or arcs
		"moisture": [0.5, 0.3], "nitrogen": [0.45, 0.3], "vegetation": [0.5, 0.3],
		"abundance": 1.0, "group": [5, 14], "spread": 1.6, "ring": true,
		"variants": {"young": 0.25, "mature": 0.35, "aged": 0.25, "damaged": 0.15},
		"cap_cm": {"young": 2.0, "mature": 3.6, "aged": 4.9, "damaged": 3.8},
	},
}


static func group_key(species: String, variant: String) -> String:
	return "om_%s_%s" % [species, variant]


static func model_path(species: String, variant: String) -> String:
	return DIR % [species, variant]


## Every [species, variant] pair, in a stable order.
static func models() -> Array:
	var out := []
	for species: String in SPECIES:
		for variant: String in SPECIES[species].variants:
			out.append([species, variant])
	return out


static func _pref(value: float, pref: Array) -> float:
	var d := (value - float(pref[0])) / float(pref[1])
	return exp(-0.5 * d * d)


## 0..1 suitability of one species for the given habitat signals.
static func suitability(species: String, h: Dictionary) -> float:
	var sp: Dictionary = SPECIES[species]
	return _pref(h.moisture, sp.moisture) * _pref(h.nitrogen, sp.nitrogen) * _pref(h.vegetation, sp.vegetation)


static func pick_variant(rng: RandomNumberGenerator, species: String) -> String:
	var table: Dictionary = SPECIES[species].variants
	var r := rng.randf()
	for v: String in table:
		r -= float(table[v])
		if r <= 0.0:
			return v
	return table.keys()[-1]


## Metadata carried by every placed instance (AnnotationRegistry extra fields).
static func metadata(species: String, variant: String, instance_id: String, scale: float) -> Dictionary:
	return {
		"species_id": species,
		"species_name": SPECIES[species].name,
		"instance_id": instance_id,
		"model_variant": variant,
		"yolo_class": YOLO_CLASS,
		"yolo_class_id": YOLO_CLASS_ID,
		"cap_diameter_cm_approx": snappedf(float(SPECIES[species].cap_cm[variant]) * scale, 0.1),
	}
