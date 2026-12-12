extends RefCounted
## Finds çaşır stands in the drone's straight-down overview frame so the low sweep only covers
## the ground around them. Çaşır leaves are a pale, cool green that stands out from the brown and
## olive steppe floor, so a green-excess colour index on a 512 px copy of the frame is enough here:
##   2G - R - B > 2 * GREEN_EXCESS  and  G - R > GREEN_OVER_RED
## Thresholds were tuned against the annotation registry on two seeds (tests/capture_overviews.gd):
## with MIN_HOT 3 and a 2 m buffer every zone mushroom stayed inside the sweep while the swept
## area dropped to about 55 % of the zone. Mushrooms grow within ~1 m of a crown, the buffer
## covers dry stalks and root crowns, which are not green.

const FRAME := 1024
const FOV := 70.0
const MIN_ALTITUDE := 9.0
const MAX_ALTITUDE := 32.0
const ANALYSIS := 512
const GREEN_EXCESS := 30
const GREEN_OVER_RED := 8
const MIN_HOT := 3            # green pixels (at 512 px) a 0.5 m cell needs to count as çaşır
const CELL := 0.5
const BUFFER := 2.0
const MIN_CELLS := 3          # fewer çaşır cells than this: sweep the whole zone instead
const REGION := 1.12          # same sweep boundary as the full-zone rows


## Straight-down camera above the zone center, high enough to see the whole sweep area.
## Image up = north (-z), image right = +x.
static func overview_pose(zone: Dictionary, data: TerrainData) -> Transform3D:
	var c: Vector2 = zone.center
	return Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(c.x, data.get_height(c.x, c.y) + overview_altitude(zone), c.y))


static func overview_altitude(zone: Dictionary) -> float:
	var half := float(zone.radius) * maxf(float(zone.stretch), 1.0) * 1.2
	return clampf(half / tan(deg_to_rad(FOV * 0.5)) * 1.08, MIN_ALTITUDE, MAX_ALTITUDE)


static func cell_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.y / CELL))


## frame: overview image taken from `eye` (straight down, north up, FOV degrees).
## Returns {"mask": {Vector2i: true} cells to sweep, "hot": çaşır cells, "stands": clump count,
##          "area_m2": sweep area, "zone_area_m2": full sweep area, "fallback": bool}.
## When `overlay` is given, çaşır pixels are painted on it (same size as frame).
static func detect(frame: Image, eye: Vector3, zone: Dictionary, data: TerrainData, overlay: Image = null, predicted: Image = null) -> Dictionary:
	var pixels := PackedByteArray()
	if predicted != null:
		var mask := predicted.duplicate() as Image
		mask.convert(Image.FORMAT_L8)
		mask.resize(ANALYSIS, ANALYSIS, Image.INTERPOLATE_NEAREST)
		pixels = mask.get_data()
	else:
		pixels = _classify_green(frame)
	var half_px := ANALYSIS * 0.5
	var tan_half := tan(deg_to_rad(FOV * 0.5))
	var c: Vector2 = zone.center
	var reach := float(zone.radius) * maxf(float(zone.stretch), 1.0) * 1.3
	var lo := cell_of(c - Vector2.ONE * reach)
	var hi := cell_of(c + Vector2.ONE * reach)
	var hot := {}
	var region := {}
	for j in range(lo.y, hi.y + 1):
		for i in range(lo.x, hi.x + 1):
			var p := Vector2(i + 0.5, j + 0.5) * CELL
			if FieldZones.distance(zone, p) > REGION:
				continue
			region[Vector2i(i, j)] = true
			var depth := eye.y - data.get_height(p.x, p.y)
			if depth <= 0.5:
				continue
			var k := half_px / (tan_half * depth)
			var x0 := int(half_px + (i * CELL - eye.x) * k)
			var x1 := maxi(int(half_px + ((i + 1) * CELL - eye.x) * k), x0 + 1)
			var y0 := int(half_px + (j * CELL - eye.z) * k)
			var y1 := maxi(int(half_px + ((j + 1) * CELL - eye.z) * k), y0 + 1)
			if x0 < 0 or y0 < 0 or x1 > ANALYSIS or y1 > ANALYSIS:
				continue
			var count := 0
			for y in range(y0, y1):
				var row := y * ANALYSIS
				for x in range(x0, x1):
					if pixels[row + x] > 0:
						count += 1
						if overlay:
							var s := float(overlay.get_width()) / ANALYSIS
							overlay.fill_rect(Rect2i(int(x * s), int(y * s), ceili(s), ceili(s)), Color("#ff3fd2"))
			if count >= MIN_HOT:
				hot[Vector2i(i, j)] = true
	var result := {"hot": hot.size(), "zone_area_m2": region.size() * CELL * CELL, "stands": _clumps(hot)}
	if hot.size() < MIN_CELLS:
		result.merge({"mask": {}, "area_m2": result.zone_area_m2, "fallback": true})
		return result
	var mask := {}
	var r := ceili(BUFFER / CELL)
	for cell: Vector2i in hot:
		for dj in range(-r, r + 1):
			for di in range(-r, r + 1):
				var q := cell + Vector2i(di, dj)
				if di * di + dj * dj <= r * r and region.has(q):
					mask[q] = true
	result.merge({"mask": mask, "area_m2": mask.size() * CELL * CELL, "fallback": false})
	return result


static func _classify_green(frame: Image) -> PackedByteArray:
	var img := frame.duplicate() as Image
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	if img.get_size() != Vector2i(ANALYSIS * 2, ANALYSIS * 2):
		img.resize(ANALYSIS * 2, ANALYSIS * 2, Image.INTERPOLATE_BILINEAR)
	# Mip level 1 is a 2 x 2 box average, matching the 512 px tuning data.
	img.generate_mipmaps()
	var bytes := img.get_data().slice(img.get_mipmap_offset(1), img.get_mipmap_offset(2))
	var mask := PackedByteArray()
	mask.resize(ANALYSIS * ANALYSIS)
	for i in mask.size():
		var offset := i * 3
		var r := bytes[offset]
		var g := bytes[offset + 1]
		var b := bytes[offset + 2]
		if 2 * g - r - b > 2 * GREEN_EXCESS and g - r > GREEN_OVER_RED:
			mask[i] = 255
	return mask


## Clumps = groups of çaşır cells less than ~1.5 m apart.
static func _clumps(hot: Dictionary) -> int:
	var seen := {}
	var clumps := 0
	for start: Vector2i in hot:
		if seen.has(start):
			continue
		clumps += 1
		var stack: Array[Vector2i] = [start]
		seen[start] = true
		while not stack.is_empty():
			var cell: Vector2i = stack.pop_back()
			for dj in range(-3, 4):
				for di in range(-3, 4):
					var q := cell + Vector2i(di, dj)
					if hot.has(q) and not seen.has(q):
						seen[q] = true
						stack.append(q)
	return clumps
