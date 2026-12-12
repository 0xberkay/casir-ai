class_name WorldSettings
extends RefCounted
## Map generation settings chosen in the start-up window. Static values survive
## `reload_current_scene()`, and the last choice is saved to user://world_settings.cfg.

const PATH := "user://world_settings.cfg"
const RARITY := {"Çok nadir": 0.35, "Nadir": 0.6, "Orta": 1.0, "Bol": 1.6}

static var configured := false   # true once the window was confirmed in this run
static var seed := 1907
static var zone_count := 4
static var zone_radius := 9.0
static var rarity := "Nadir"
static var eco_density := 1.0
static var auto_survey := false
static var targeted := true      # sweep only around çaşır stands seen from above
static var loaded := false


static func load_saved() -> void:
	if loaded:
		return
	loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	seed = int(cfg.get_value("map", "seed", seed))
	zone_count = int(cfg.get_value("map", "zone_count", zone_count))
	zone_radius = float(cfg.get_value("map", "zone_radius", zone_radius))
	rarity = String(cfg.get_value("map", "rarity", rarity))
	if not RARITY.has(rarity):
		rarity = "Nadir"
	eco_density = float(cfg.get_value("map", "eco_density", eco_density))
	auto_survey = bool(cfg.get_value("map", "auto_survey", auto_survey))
	targeted = bool(cfg.get_value("map", "targeted", targeted))


static func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("map", "seed", seed)
	cfg.set_value("map", "zone_count", zone_count)
	cfg.set_value("map", "zone_radius", zone_radius)
	cfg.set_value("map", "rarity", rarity)
	cfg.set_value("map", "eco_density", eco_density)
	cfg.set_value("map", "auto_survey", auto_survey)
	cfg.set_value("map", "targeted", targeted)
	cfg.save(PATH)


static func rarity_factor() -> float:
	return RARITY.get(rarity, 0.6)
