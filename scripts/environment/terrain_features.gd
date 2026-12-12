class_name TerrainFeatures
extends RefCounted
## Applies hand-placed terrain features from assets/terrain/features.json to a loaded TerrainData:
##   * relief: stronger height contrast between areas (global gain + named hills / basins)
##   * rocky areas (taşlık): exposed bedrock slabs + gravel, small relief bumps, boulder fields
##   * a stream (dere): channel carved into the heightmap along a meandering valley line,
##     wet banks, gravel bed, riparian grass, plus a water-surface ribbon mesh.
##   * tree stands (çamlık, kavaklık, ardıçlık) + stream-side poplar rows / willows: positions are
##     planned here (so litter, collision and understorey clearance agree); meshes come from Forest.
##   * animal trails (hayvan patikası): narrow trampled bare-soil paths, slightly sunken,
##     rasterised into a high-res wear mask (TRAIL_RES px/m) for the shader and the scatter.
## Heights are edited in place, so collision, raycasts, camera clamp and scatter all agree.
## Deterministic (fixed noise seeds). Layout is SYNTHETIC — not a surveyed watercourse.

const PATH := "res://assets/terrain/features.json"
const FAR := 1e6

var cfg: Dictionary
var data: TerrainData

# stream centreline, resampled every STEP metres
const STEP := 0.5
var line: PackedVector2Array = []
var line_s: PackedFloat32Array = []      # distance along stream (m)
var line_hw: PackedFloat32Array = []     # water half-width (m)
var line_ws: PackedFloat32Array = []     # water surface height (m)
var line_taper: PackedFloat32Array = []  # 0 at the ends (spring / map edge), 1 elsewhere
var length := 0.0

# animal trails: [{"name", "line": PackedVector2Array, "hw": PackedFloat32Array}]
const TRAIL_RES := 4
const TreeBuilder := preload("res://scripts/environment/tree_builder.gd")
## Approximate footprint per species for planning (mesh builder decides the exact shape):
## [crown radius m, trunk clearance radius m, min distance to water edge m]
const TREE_FOOT := {
	"pine": [3.0, 0.45, 3.5], "pine_young": [1.3, 0.2, 3.0], "poplar": [1.9, 0.45, 1.8],
	"willow": [4.6, 0.9, 0.6], "juniper": [1.0, 0.8, 2.0],
}
var trees: Array = []      # {sp, v, pos: Vector3, yaw, s, area}
var tree_grid := {}        # Vector2i(4 m) -> [[Vector2 pos, clearance radius]]
var trails: Array = []

var noise := FastNoiseLite.new()
# working copies (writing into another object's packed array copies it on every write)
var hts: PackedFloat32Array
var surf: PackedByteArray
var feat: PackedByteArray
var edited: PackedByteArray
var s_edge: PackedFloat32Array
var s_ws: PackedFloat32Array
var trail_mask: PackedByteArray


func load_config() -> bool:
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_warning("features.json missing — terrain features skipped")
		return false
	cfg = JSON.parse_string(f.get_as_text())
	return cfg != null


## Edits data.heights / data.surface and fills data.feature / data.stream_edge / data.stream_ws.
func apply(d: TerrainData) -> void:
	data = d
	var n := data.width * data.depth
	hts = data.heights
	surf = data.surface
	feat = PackedByteArray()
	feat.resize(n * 4)
	edited = PackedByteArray()
	edited.resize(n)
	s_edge = PackedFloat32Array()
	s_edge.resize(n)
	s_edge.fill(FAR)
	s_ws = PackedFloat32Array()
	s_ws.resize(n)
	noise.seed = 4242
	noise.frequency = 0.08
	noise.fractal_octaves = 3
	if cfg.has("relief"):
		_apply_relief(cfg.relief)
	for area in cfg.get("rocky_areas", []):
		_apply_rocky(area)
	data.heights = hts  # stream levels are sampled from the rock-edited heights
	if cfg.has("stream"):
		_build_stream_line(cfg.stream)
		_apply_stream(cfg.stream)
	data.stream_edge = s_edge  # trails query distance to the stream
	trail_mask = PackedByteArray()
	trail_mask.resize(data.width * TRAIL_RES * data.depth * TRAIL_RES)
	for tr in cfg.get("trails", []):
		_apply_trail(tr)
	data.heights = hts  # trees sample final heights / normals
	_plan_trees()
	data.heights = hts
	data.surface = surf
	data.feature = feat
	data.height_edited = edited
	data.stream_edge = s_edge
	data.stream_ws = s_ws
	data.trail = trail_mask
	data.trees = trees
	data.tree_grid = tree_grid
	data.trail_res = TRAIL_RES


# ------------------------------------------------------------------ helpers
func _idx(i: int, j: int) -> int:
	return j * data.width + i


func _world(i: int, j: int) -> Vector2:
	return data.origin + Vector2(i, j) * data.spacing


func _cell_range(c: Vector2, r: float) -> Rect2i:
	var i0 := clampi(floori((c.x - r - data.origin.x) / data.spacing), 0, data.width - 1)
	var j0 := clampi(floori((c.y - r - data.origin.y) / data.spacing), 0, data.depth - 1)
	var i1 := clampi(ceili((c.x + r - data.origin.x) / data.spacing), 0, data.width - 1)
	var j1 := clampi(ceili((c.y + r - data.origin.y) / data.spacing), 0, data.depth - 1)
	return Rect2i(i0, j0, i1 - i0 + 1, j1 - j0 + 1)


func _set_surface(k: int, w: Vector4, amount: float) -> void:
	var o := k * 4
	var cur := Vector4(surf[o], surf[o + 1], surf[o + 2], surf[o + 3]) / 255.0
	var r := cur.lerp(w, clampf(amount, 0.0, 1.0))
	surf[o] = int(clampf(r.x, 0.0, 1.0) * 255.0)
	surf[o + 1] = int(clampf(r.y, 0.0, 1.0) * 255.0)
	surf[o + 2] = int(clampf(r.z, 0.0, 1.0) * 255.0)
	surf[o + 3] = int(clampf(r.w, 0.0, 1.0) * 255.0)


func _feat_max(k: int, ch: int, v: float) -> void:
	var o := k * 4 + ch
	feat[o] = maxi(feat[o], int(clampf(v, 0.0, 1.0) * 255.0))


# ------------------------------------------------------------------ rocky areas
## Mask value 0..1 of one rocky area (noisy, lobed outline).
func rocky_mask(area: Dictionary, p: Vector2) -> float:
	var c := Vector2(area.center_xz[0], area.center_xz[1])
	var r: float = area.radius_m
	var d := p.distance_to(c)
	var edge := noise.get_noise_2d(p.x * 0.6 + 300.0, p.y * 0.6) * 0.45 * r
	return smoothstep(r, r * 0.45, d + edge)


func _apply_rocky(area: Dictionary) -> void:
	var c := Vector2(area.center_xz[0], area.center_xz[1])
	var r: float = area.radius_m
	var rect := _cell_range(c, r * 1.6)
	for j in range(rect.position.y, rect.end.y):
		for i in range(rect.position.x, rect.end.x):
			var p := _world(i, j)
			var m := rocky_mask(area, p)
			if m <= 0.0:
				continue
			var k := _idx(i, j)
			# patchy bedrock slabs with gravel/soil between them
			var slab_n := noise.get_noise_2d(p.x * 1.4, p.y * 1.4) * 0.5 + 0.5
			var slab := smoothstep(0.5, 0.7, slab_n + m * 0.12) * m * float(area.outcrop)
			_feat_max(k, 0, slab)
			_set_surface(k, Vector4(0.0, 0.15, 0.2, 0.65), m * 0.95)
			# low relief: slabs stand proud of the gravel a little
			var bump := (slab * 0.8 + (noise.get_noise_2d(p.x * 3.1, p.y * 3.1) * 0.5 + 0.5) * 0.25 * m) * float(area.relief_m)
			hts[k] += bump
			edited[k] = 1


# ------------------------------------------------------------------ stream
func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


## Meandering Catmull-Rom through control points, resampled every STEP metres.
func _spline(points: Array, amp: float, wl: float, nseed: int) -> PackedVector2Array:
	var ctrl: Array[Vector2] = []
	for q in points:
		var v := Vector2(q[0], q[1])
		if not ctrl.is_empty():
			# densify so the meander has enough points to wiggle at its wavelength
			var n := ceili(ctrl[-1].distance_to(v) / (wl * 0.35))
			var prev := ctrl[-1]
			for t in range(1, n):
				ctrl.append(prev.lerp(v, float(t) / n))
		ctrl.append(v)
	# meander: offset interior control points sideways with a smooth 1D noise along the path
	var mn := FastNoiseLite.new()
	mn.seed = nseed
	mn.frequency = 1.0 / wl
	var acc := 0.0
	var bent: Array[Vector2] = [ctrl[0]]
	for k in range(1, ctrl.size() - 1):
		acc += ctrl[k].distance_to(ctrl[k - 1])
		var tang := (ctrl[k + 1] - ctrl[k - 1]).normalized()
		var nrm := Vector2(-tang.y, tang.x)
		var fade := clampf(acc / 20.0, 0.0, 1.0)
		bent.append(ctrl[k] + nrm * mn.get_noise_1d(acc) * amp * 1.8 * fade)
	bent.append(ctrl[-1])
	# Catmull-Rom, then resample at uniform STEP
	var dense: Array[Vector2] = []
	for k in bent.size() - 1:
		var p0 := bent[maxi(k - 1, 0)]
		var p3 := bent[mini(k + 2, bent.size() - 1)]
		for t in 16:
			dense.append(_catmull(p0, bent[k], bent[k + 1], p3, t / 16.0))
	dense.append(bent[-1])
	var out := PackedVector2Array([dense[0]])
	var carry := 0.0
	for k in range(1, dense.size()):
		var a := dense[k - 1]
		var b := dense[k]
		var seg := a.distance_to(b)
		var pos := STEP - carry
		while pos <= seg:
			out.append(a.lerp(b, pos / seg))
			pos += STEP
		carry = seg - (pos - STEP)
	return out


func _build_stream_line(sc: Dictionary) -> void:
	line = _spline(sc.control_points_xz, sc.get("meander_amplitude_m", 0.0), sc.get("meander_wavelength_m", 30.0), 77)
	var mn := FastNoiseLite.new()
	mn.seed = 77
	mn.frequency = 1.0 / float(sc.get("meander_wavelength_m", 30.0))
	line_s.clear()
	for k in line.size():
		line_s.append(k * STEP)
	length = line_s[-1]
	# widths, water level (monotonic downstream), end tapers
	var hw0: float = sc.half_width_start_m
	var hw1: float = sc.half_width_end_m
	var below: float = sc.water_below_ground_m
	var raw := PackedFloat32Array()
	for p in line:
		raw.append(data.get_height(p.x, p.y))
	var win := int(6.0 / STEP)
	line_hw.clear()
	line_ws.clear()
	line_taper.clear()
	var prev := INF
	for k in line.size():
		var sm := 0.0
		var cnt := 0
		for q in range(maxi(k - win, 0), mini(k + win + 1, line.size())):
			sm += raw[q]
			cnt += 1
		var g := sm / cnt
		var ws := minf(g - below, prev - 0.001)
		prev = ws
		line_ws.append(ws)
		var u := line_s[k] / length
		line_hw.append(lerpf(hw0, hw1, u) * (0.85 + 0.3 * (mn.get_noise_1d(line_s[k] * 2.3 + 50.0) * 0.5 + 0.5)))
		# fade in below the spring, fade out before the map edge (keeps the edge row = backdrop seam)
		line_taper.append(smoothstep(0.0, 6.0, line_s[k]) * smoothstep(0.0, 14.0, length - line_s[k]))


func _apply_stream(sc: Dictionary) -> void:
	var depth: float = sc.depth_m
	var bank: float = sc.bank_slope
	var rip: float = sc.riparian_width_m
	var reach := 4.5 + rip
	var n := data.width * data.depth
	var best_d := PackedFloat32Array()
	best_d.resize(n)
	best_d.fill(FAR)
	var best_k := PackedInt32Array()
	best_k.resize(n)
	for k in line.size():
		var rect := _cell_range(line[k], line_hw[k] + reach)
		for j in range(rect.position.y, rect.end.y):
			for i in range(rect.position.x, rect.end.x):
				var idx := _idx(i, j)
				var d := _world(i, j).distance_to(line[k])
				if d < best_d[idx]:
					best_d[idx] = d
					best_k[idx] = k
	for idx in n:
		var d := best_d[idx]
		if d >= FAR:
			continue
		var k := best_k[idx]
		var hw := line_hw[k]
		var ws := line_ws[k]
		var tp := line_taper[k]
		var e := d - hw  # signed distance to the water edge (<0 = in water)
		if d > hw + reach:
			continue
		s_edge[idx] = e
		s_ws[idx] = ws
		var orig := hts[idx]
		var dep := depth * (0.8 + 0.4 * hw / maxf(line_hw[-1], 0.01))
		var target: float
		if e < 0.0:
			target = (ws - dep) + dep * pow(d / hw, 2.0)
		else:
			target = ws + 0.1 + bank * e
		var h := minf(orig, target)
		if e >= 0.0 and orig < ws + 0.1:
			# low ground beside the channel: small natural levee so water never floats over the bank
			h = lerpf(ws + 0.1, orig, smoothstep(1.0, 4.0, e))
		h = lerpf(orig, h, tp)
		if absf(h - orig) > 0.001:
			hts[idx] = h
			edited[idx] = 1
		# surfaces: gravel bed, muddy wet banks, lusher grass strip
		if e < 0.4:
			_set_surface(idx, Vector4(0.0, 0.0, 0.25, 0.75), tp)
		elif e < 2.2:
			_set_surface(idx, Vector4(0.35, 0.0, 0.45, 0.2), smoothstep(2.2, 0.4, e) * tp)
		else:
			var g := smoothstep(rip, 2.2, e) * 0.75 * tp
			_set_surface(idx, Vector4(1.0, 0.1, 0.05, 0.0), g)
		_feat_max(idx, 1, smoothstep(2.5, -0.2, e) * tp)        # G wet
		_feat_max(idx, 2, smoothstep(0.25, -0.25, e) * tp)       # B under water
		# bank outcrops where the channel cut deep
		var cut := orig - h
		if e > -0.2 and e < 2.0 and cut > 0.6:
			_feat_max(idx, 0, smoothstep(0.6, 1.4, cut) * 0.7)


## Water surface ribbon following the centreline (UV.x across 0..1, UV.y = metres downstream).
## COLOR.a carries the end fade.
func build_water_mesh() -> ArrayMesh:
	if line.size() < 2:
		return null
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var across := 6
	var stride := 2  # every 1 m
	var rows := 0
	for k in range(0, line.size(), stride):
		var a := line[maxi(k - stride, 0)]
		var b := line[mini(k + stride, line.size() - 1)]
		var tang := (b - a).normalized()
		var nrm := Vector2(-tang.y, tang.x)
		var half := line_hw[k] + 0.45
		var fade := smoothstep(0.0, 4.0, line_s[k]) * smoothstep(0.0, 10.0, length - line_s[k])
		for c in across + 1:
			var u := float(c) / across
			var p := line[k] + nrm * lerpf(-half, half, u)
			st.set_uv(Vector2(u, line_s[k]))
			st.set_uv2(Vector2(half * 2.0, 0.0))
			st.set_color(Color(1, 1, 1, fade))
			st.set_normal(Vector3.UP)
			st.add_vertex(Vector3(p.x, line_ws[k], p.y))
		rows += 1
	for r in rows - 1:
		for c in across:
			var i0 := r * (across + 1) + c
			var i1 := i0 + 1
			var i2 := i0 + across + 1
			var i3 := i2 + 1
			st.add_index(i0); st.add_index(i1); st.add_index(i2)
			st.add_index(i1); st.add_index(i3); st.add_index(i2)
	st.generate_tangents()
	return st.commit()


# ------------------------------------------------------------------ animal trails
func _apply_trail(tc: Dictionary) -> void:
	var tl := _spline(tc.control_points_xz, tc.get("meander_amplitude_m", 1.0), tc.get("meander_wavelength_m", 12.0), int(tc.get("seed", 5)))
	var hw0: float = tc.get("half_width_m", 0.35)
	var sink: float = tc.get("sink_m", 0.06)
	var wn := FastNoiseLite.new()
	wn.seed = int(tc.get("seed", 5)) + 1
	wn.frequency = 0.07
	var hw := PackedFloat32Array()
	for k in tl.size():
		# wider where animals bunch up (e.g. the stream crossing), narrow elsewhere
		var near_water := smoothstep(14.0, 2.0, data.get_stream_edge(tl[k].x, tl[k].y))
		hw.append(hw0 * (0.75 + 0.5 * (wn.get_noise_1d(k * STEP) * 0.5 + 0.5)) * (1.0 + near_water * 1.6))
	trails.append({"name": tc.get("name", "patika"), "line": tl, "hw": hw})
	# high-res wear mask
	var tw := data.width * TRAIL_RES
	var td := data.depth * TRAIL_RES
	var px0 := data.origin - Vector2(0.5, 0.5) * data.spacing  # world position of trail texel (0,0) corner
	var texel := data.spacing / TRAIL_RES
	for k in tl.size():
		var p := tl[k]
		var r := hw[k] + 0.4
		var a0 := clampi(floori((p.x - r - px0.x) / texel), 0, tw - 1)
		var a1 := clampi(ceili((p.x + r - px0.x) / texel), 0, tw - 1)
		var b0 := clampi(floori((p.y - r - px0.y) / texel), 0, td - 1)
		var b1 := clampi(ceili((p.y + r - px0.y) / texel), 0, td - 1)
		for b in range(b0, b1 + 1):
			for a in range(a0, a1 + 1):
				var c := px0 + Vector2(a + 0.5, b + 0.5) * texel
				var d := c.distance_to(p)
				var wear := smoothstep(hw[k] + 0.3, hw[k] * 0.35, d)
				var o := b * tw + a
				var v := int(wear * 255.0)
				if v > trail_mask[o]:
					trail_mask[o] = v
	# slight sunken tread on the 1 m heightmap (not inside the stream channel)
	var best := PackedFloat32Array()
	best.resize(data.width * data.depth)
	best.fill(FAR)
	var bhw := PackedFloat32Array()
	bhw.resize(data.width * data.depth)
	for k in tl.size():
		var rect := _cell_range(tl[k], hw[k] + 1.5)
		for j in range(rect.position.y, rect.end.y):
			for i in range(rect.position.x, rect.end.x):
				var idx := _idx(i, j)
				var d := _world(i, j).distance_to(tl[k])
				if d < best[idx]:
					best[idx] = d
					bhw[idx] = hw[k]
	for idx in best.size():
		if best[idx] >= FAR or s_edge[idx] < 2.0:
			continue
		var t := smoothstep(bhw[idx] + 1.5, bhw[idx] * 0.5, best[idx])
		if t > 0.0:
			hts[idx] -= sink * t
			edited[idx] = 1
			# trampled, drier grass along the margins (bare soil itself comes from the trail mask)
			_set_surface(idx, Vector4(0.1, 0.6, 0.3, 0.0), t * 0.5)


# ------------------------------------------------------------------ relief
## Smooth noisy ellipse weight 0..1 (cosine bell) for a relief area.
func relief_weight(area: Dictionary, p: Vector2) -> float:
	var c := Vector2(area.center_xz[0], area.center_xz[1])
	var q := (p - c).rotated(-deg_to_rad(float(area.get("rotation_deg", 0.0))))
	var r := Vector2(area.radii_m[0], area.radii_m[1])
	var d := Vector2(q.x / r.x, q.y / r.y).length()
	d += noise.get_noise_2d(p.x * 0.25 + 900.0, p.y * 0.25) * 0.22
	if d >= 1.0:
		return 0.0
	return 0.5 + 0.5 * cos(PI * maxf(d, 0.0))


func _apply_relief(rc: Dictionary) -> void:
	var gain: float = rc.get("gain", 1.0)
	var taper: float = rc.get("edge_taper_m", 40.0)
	var mean := 0.0
	for h in hts:
		mean += h
	mean /= hts.size()
	var areas: Array = rc.get("areas", [])
	var size := data.size_m()
	for j in data.depth:
		for i in data.width:
			var p := _world(i, j)
			var edge := minf(minf(p.x - data.origin.x, data.origin.x + size.x - p.x), minf(p.y - data.origin.y, data.origin.y + size.y - p.y))
			var t := smoothstep(0.0, taper, edge)
			if t <= 0.0:
				continue
			var k := _idx(i, j)
			var h := hts[k]
			var add := (h - mean) * (gain - 1.0)
			for a in areas:
				var w := relief_weight(a, p)
				if w > 0.0:
					add += float(a.height_m) * w
			hts[k] = h + add * t
			edited[k] = 1


# ------------------------------------------------------------------ trees
func _trail_near(p: Vector2, r: float) -> bool:
	for o in [Vector2.ZERO, Vector2(r, 0), Vector2(-r, 0), Vector2(0, r), Vector2(0, -r)]:
		var q: Vector2 = p + o
		var tw := data.width * TRAIL_RES
		var a := clampi(int(floor((q.x - data.origin.x + 0.5 * data.spacing) / data.spacing * TRAIL_RES)), 0, tw - 1)
		var b := clampi(int(floor((q.y - data.origin.y + 0.5 * data.spacing) / data.spacing * TRAIL_RES)), 0, data.depth * TRAIL_RES - 1)
		if trail_mask[b * tw + a] > 38:
			return true
	return false


func _tree_clear(p: Vector2, r: float) -> bool:
	var key := Vector2i(floori(p.x / 4.0), floori(p.y / 4.0))
	for dj in range(-2, 3):
		for di in range(-2, 3):
			for t in tree_grid.get(key + Vector2i(di, dj), []):
				if p.distance_to(t[0]) < r + t[1]:
					return false
	return true


func _try_tree(rng: RandomNumberGenerator, sp: String, p: Vector2, area: String, min_gap: float) -> bool:
	if not data.contains(p.x, p.y):
		return false
	var foot: Array = TREE_FOOT[sp]
	if data.get_stream_edge(p.x, p.y) < foot[2]:
		return false
	if _trail_near(p, 1.2 if sp != "juniper" else 0.8):
		return false
	var i := clampi(int(round((p.x - data.origin.x) / data.spacing)), 0, data.width - 1)
	var j := clampi(int(round((p.y - data.origin.y) / data.spacing)), 0, data.depth - 1)
	if sp != "juniper" and feat[_idx(i, j) * 4] > 115:
		return false
	if data.get_slope_deg(p.x, p.y) > (38.0 if sp == "juniper" else 33.0):
		return false
	if not _tree_clear(p, min_gap):
		return false
	var nv: int = TreeBuilder.species_info(sp).variants
	var sc := rng.randf_range(0.85, 1.15)
	if sp == "juniper":
		sc = rng.randf_range(0.7, 1.3)
	trees.append({"sp": sp, "v": rng.randi() % nv, "pos": Vector3(p.x, data.get_height(p.x, p.y), p.y),
		"yaw": rng.randf() * TAU, "s": sc, "area": area})
	var key := Vector2i(floori(p.x / 4.0), floori(p.y / 4.0))
	if not tree_grid.has(key):
		tree_grid[key] = []
	tree_grid[key].append([p, float(foot[1]) * sc])
	return true


## Noisy rotated ellipse mask 0..1 with a soft edge.
func stand_mask(area: Dictionary, p: Vector2) -> float:
	var c := Vector2(area.center_xz[0], area.center_xz[1])
	var q := (p - c).rotated(-deg_to_rad(float(area.get("rotation_deg", 0.0))))
	var d := Vector2(q.x / float(area.radii_m[0]), q.y / float(area.radii_m[1])).length()
	d += noise.get_noise_2d(p.x * 0.5 + 400.0, p.y * 0.5 - 200.0) * 0.3
	return smoothstep(1.0, 0.7, d)


func _plan_trees() -> void:
	trees.clear()
	tree_grid.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7311
	for area in cfg.get("forests", []):
		var sp: String = area.species
		var sp_m: float = area.spacing_m
		var rot := deg_to_rad(float(area.get("row_angle_deg", area.get("rotation_deg", 0.0))))
		var ext := maxf(area.radii_m[0], area.radii_m[1]) * 1.35
		var n := ceili(ext / sp_m)
		var c := Vector2(area.center_xz[0], area.center_xz[1])
		var jit: float = area.get("jitter", 0.3)
		var fill: float = area.get("fill", 1.0)
		for gj in range(-n, n + 1):
			for gi in range(-n, n + 1):
				var q := Vector2(gi, gj) * sp_m + Vector2(rng.randf_range(-jit, jit), rng.randf_range(-jit, jit)) * sp_m
				var p := c + q.rotated(rot)
				var m := stand_mask(area, p)
				if m <= 0.0 or rng.randf() > pow(m, 0.6) * fill:
					continue
				var s2 := sp
				if sp == "pine" and rng.randf() < float(area.get("young_fraction", 0.0)) + (1.0 - m) * 0.5:
					s2 = "pine_young"
				_try_tree(rng, s2, p, area.name, sp_m * 0.45)
	var st: Dictionary = cfg.get("stream_trees", {})
	if st.has("poplar_rows") and line.size() > 2:
		var pr: Dictionary = st.poplar_rows
		var k0 := int(float(pr.s_from_m) / STEP)
		var k1 := mini(int(float(pr.s_to_m) / STEP), line.size() - 2)
		var kstep := maxi(1, int(float(pr.spacing_m) / STEP))
		for side in [-1.0, 1.0]:
			for k in range(k0, k1, kstep):
				if rng.randf() < float(pr.gap_probability):
					continue
				var tang := (line[k + 1] - line[maxi(k - 1, 0)]).normalized()
				var nrm := Vector2(-tang.y, tang.x)
				var p: Vector2 = line[k] + nrm * side * (line_hw[k] + float(pr.offset_m) + rng.randf_range(-0.4, 0.4))
				_try_tree(rng, "poplar", p, "dere_kavak_sirasi", 2.4)
	var per_m: float = float(st.get("willows_per_100m", 0.0)) / 100.0
	for k in range(int(20.0 / STEP), line.size() - int(15.0 / STEP), int(1.0 / STEP)):
		if rng.randf() > per_m:
			continue
		var tang := (line[mini(k + 1, line.size() - 1)] - line[maxi(k - 1, 0)]).normalized()
		var nrm := Vector2(-tang.y, tang.x)
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var p: Vector2 = line[k] + nrm * side * (line_hw[k] + rng.randf_range(1.0, 2.6))
		_try_tree(rng, "willow", p, "dere_sogut", 4.0)
	# ground litter under crowns (feature A): needles under pines, leaf litter elsewhere
	var litter_by_area := {}
	for area in cfg.get("forests", []):
		litter_by_area[area.name] = float(area.get("litter", 0.5))
	for t in trees:
		var foot: Array = TREE_FOOT[t.sp]
		var lit: float = litter_by_area.get(t.area, 0.4)
		var rad: float = float(foot[0]) * t.s * 1.15
		var c := Vector2(t.pos.x, t.pos.z)
		var rect := _cell_range(c, rad)
		for j in range(rect.position.y, rect.end.y):
			for i in range(rect.position.x, rect.end.x):
				var d := _world(i, j).distance_to(c)
				if d < rad:
					_feat_max(_idx(i, j), 3, lit * (1.0 - pow(d / rad, 2.0)))
