class_name FieldZones
extends RefCounted
## Seed-based çaşır zones. Çaşır plants grow in a few dense, irregular patches;
## mushrooms appear only here and there inside them (mostly around old root crowns).
## Each zone is an ellipse {center, radius, stretch, angle, age, name}. The layout is
## SYNTHETIC — a test field for the drone, not an ecological prediction.

const MARGIN := 45.0
const FIRST_ZONE_HALF := 40.0  # first zone sits near the start area so it is visible at launch
const DIRECTIONS := ["Doğu", "Güneydoğu", "Güney", "Güneybatı", "Batı", "Kuzeybatı", "Kuzey", "Kuzeydoğu"]


## Picks `count` well-separated zones on dry, open, gentle ground.
static func plan(data: TerrainData, seed_value: int, count: int, radius: float) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed_value, "casir zones"])
	var zones: Array[Dictionary] = []
	var extent := data.size_m()
	var attempts := 0
	while zones.size() < count and attempts < 1400:
		attempts += 1
		var center: Vector2
		if zones.is_empty() and attempts < 500:
			center = Vector2(rng.randf_range(-FIRST_ZONE_HALF, FIRST_ZONE_HALF), rng.randf_range(-FIRST_ZONE_HALF, FIRST_ZONE_HALF))
		else:
			center = data.origin + Vector2(MARGIN, MARGIN) + (extent - Vector2.ONE * MARGIN * 2.0) * Vector2(rng.randf(), rng.randf())
		var r := radius * rng.randf_range(0.8, 1.2)
		var gap := 1.0 if attempts < 900 else 0.75  # relax spacing if the map is crowded
		var too_close := false
		for other in zones:
			if center.distance_to(other.center) < (r + float(other.radius)) * 1.6 * gap + 6.0:
				too_close = true
				break
		if too_close or suitability(data, center, r) < 0.62 or trees_near(data, center, r * 1.6 * 1.15 + 2.0) > 0:
			continue
		zones.append({
			"center": center, "radius": r, "stretch": rng.randf_range(1.0, 1.6), "angle": rng.randf() * PI,
			"age": rng.randf(), "noise_seed": rng.randi(), "name": "",
		})
	# number zones from the top of the map (north, -z) down so the survey progresses section by section
	zones.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.center.y < b.center.y)
	for i in zones.size():
		zones[i].index = i
		zones[i].name = "Bölge %d · %s" % [i + 1, describe(data, zones[i])]
	return zones


## "Kuzeydoğu yamacı", "Merkez düzlüğü" ... from the position (map -z is north) and slope.
static func describe(data: TerrainData, zone: Dictionary) -> String:
	var c: Vector2 = zone.center
	var from_mid := c - (data.origin + data.size_m() * 0.5)
	var where := "Merkez"
	if from_mid.length() > 60.0:
		where = DIRECTIONS[posmod(roundi(from_mid.angle() / (PI / 4.0)), 8)]
	var slope := data.get_slope_deg(c.x, c.y)
	var land := "yamacı" if slope > 9.0 else ("eteği" if slope > 4.0 else "düzlüğü")
	return "%s %s" % [where, land]


## Trees and shrubs whose base lies within `reach` of p (uses the 4 m tree grid).
static func trees_near(data: TerrainData, p: Vector2, reach: float) -> int:
	if data.tree_grid.is_empty():
		return 0
	var count := 0
	var lo := Vector2i(floori((p.x - reach) / 4.0), floori((p.y - reach) / 4.0))
	var hi := Vector2i(floori((p.x + reach) / 4.0), floori((p.y + reach) / 4.0))
	for j in range(lo.y, hi.y + 1):
		for i in range(lo.x, hi.x + 1):
			for t in data.tree_grid.get(Vector2i(i, j), []):
				if p.distance_to(t[0]) < reach + float(t[1]):
					count += 1
	return count


## Share (0..1) of sample points in the disk that can carry çaşır.
static func suitability(data: TerrainData, center: Vector2, r: float) -> float:
	var good := 0
	var total := 0
	for ring in [0.0, 0.45, 0.85]:
		var n := 1 if ring == 0.0 else 8
		for k in n:
			var p: Vector2 = center + Vector2.from_angle(TAU * k / n + ring) * r * ring
			total += 1
			if not data.contains(p.x, p.y) or data.in_water(p.x, p.y, 2.0) or not data.tree_free(p.x, p.y, 1.5):
				continue
			var s := data.get_surface(p.x, p.y)
			if s.x + s.y < 0.45 or data.get_slope_deg(p.x, p.y) > 22.0 or data.get_feature(p.x, p.y).x > 0.3:
				continue
			if data.get_trail(p.x, p.y) > 0.3 or data.get_litter(p.x, p.y) > 0.3:
				continue
			good += 1
	return float(good) / total


## Normalized elliptic distance: 0 at the center, 1 on the nominal edge.
static func distance(zone: Dictionary, p: Vector2) -> float:
	var c: Vector2 = zone.center
	var local := (p - c).rotated(-float(zone.angle))
	local.x /= float(zone.stretch)
	return local.length() / float(zone.radius)


## Membership 0..1 with a soft, slightly ragged border.
static func weight(zone: Dictionary, p: Vector2) -> float:
	var d := distance(zone, p)
	if d > 1.35:
		return 0.0
	var c: Vector2 = zone.center
	var a := (p - c).angle() + float(int(zone.noise_seed) % 97)
	var ragged := 0.12 * sin(a * 3.0) + 0.07 * sin(a * 5.0 + 1.3)
	return 1.0 - smoothstep(0.55, 1.05, d + ragged)


static func weight_at(zones: Array, p: Vector2) -> Dictionary:
	var best := {"weight": 0.0, "index": -1}
	for zone: Dictionary in zones:
		var w := weight(zone, p)
		if w > best.weight:
			best = {"weight": w, "index": zone.index}
	return best


static func bounds(zone: Dictionary) -> Rect2:
	var half := float(zone.radius) * maxf(float(zone.stretch), 1.0) * 1.3
	var c: Vector2 = zone.center
	return Rect2(c - Vector2.ONE * half, Vector2.ONE * half * 2.0)


static func area_m2(zone: Dictionary) -> float:
	return PI * float(zone.radius) * float(zone.radius) * float(zone.stretch)
