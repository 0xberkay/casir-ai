extends RefCounted
## Procedural tree meshes (deterministic per species + variant), 3 LODs each:
##   LOD0  full branch tubes + many small twig cards + a few clump cards   (near)
##   LOD1  trunk + main limbs, fewer large clump cards                      (mid)
##   LOD2  low-sided trunk + a handful of crown-sized clump cards           (far)
## Species (Erzurum-plausible, representative forms — not botanical reconstructions):
##   pine        Pinus sylvestris (sarıçam), mature: clear lower bole, orange upper bark, rounded-flat crown
##   pine_young  young plantation sarıçam: conical, whorled to the ground
##   poplar      Populus nigra 'Italica' (servi kavak): narrow columnar crown, steep branches
##   willow      Salix alba (ak söğüt): 2-3 leaning stems, broad rounded crown
##   juniper     Juniperus (ardıç): multi-stem shrub mound
## Surfaces: 0 = bark (COLOR.r = upper-bark blend, COLOR.g = wind weight), 1 = foliage cards
## (UV: atlas left half = twig card, right half = clump card; normals bent away from the crown axis).

const TWIG := Rect2(0.0, 0.0, 0.5, 1.0)
const CLUMP := Rect2(0.5, 0.0, 0.5, 1.0)
const BARK_TILE_V := 1.6  # metres of trunk per bark texture repeat

var rng := RandomNumberGenerator.new()
var height := 1.0
# skeleton
var branches: Array = []   # {pts: PackedVector3Array, radii: PackedFloat32Array, level: int, foliage: bool}
var clusters: Array = []   # {pos: Vector3, r: float, dir: Vector3}
var crown_mode := "axis"   # how foliage normals are bent: "axis" (cylindrical) or "sphere"
var crown_center := Vector3.ZERO
var upper_bark_from := 1e9  # height where the second (upper) bark texture starts blending in
var upper_bark_to := 1e9


static func species_info(species: String) -> Dictionary:
	match species:
		"pine":
			return {"variants": 3, "taxon": "Pinus sylvestris (sarıçam), olgun", "bark": ["pine_lower", "pine_upper"], "foliage": "pine"}
		"pine_young":
			return {"variants": 2, "taxon": "Pinus sylvestris (sarıçam), genç", "bark": ["pine_lower", "pine_upper"], "foliage": "pine"}
		"poplar":
			return {"variants": 3, "taxon": "Populus (kavak), beyaz kabuklu servi formu", "bark": ["poplar_lower", "poplar"], "foliage": "poplar"}
		"willow":
			return {"variants": 2, "taxon": "Salix alba (ak söğüt)", "bark": ["willow", "willow"], "foliage": "willow"}
		"juniper":
			return {"variants": 3, "taxon": "Juniperus sp. (ardıç)", "bark": ["willow", "willow"], "foliage": "juniper"}
	return {}


## Returns {"lods": [ArrayMesh x3], "height": float, "trunk_radius": float, "crown_radius": float}
func build(species: String, variant: int, bark_mat: Material, leaf_mat: Material) -> Dictionary:
	rng.seed = hash([species, variant, "tree"])
	branches.clear()
	clusters.clear()
	match species:
		"pine": _pine(false)
		"pine_young": _pine(true)
		"poplar": _poplar()
		"willow": _willow()
		"juniper": _juniper()
	var lods: Array[ArrayMesh] = []
	for lod in 3:
		lods.append(_emit(lod, bark_mat, leaf_mat))
	var crown_r := 0.0
	for c in clusters:
		crown_r = maxf(crown_r, Vector2(c.pos.x, c.pos.z).length() + c.r)
	return {"lods": lods, "height": height, "trunk_radius": branches[0].radii[0] if not branches.is_empty() else 0.1, "crown_radius": crown_r}


# ------------------------------------------------------------------ skeletons
func _add_branch(pts: PackedVector3Array, radii: PackedFloat32Array, level: int, foliage := true) -> void:
	branches.append({"pts": pts, "radii": radii, "level": level, "foliage": foliage})


func _trunk(h: float, r0: float, wobble: float, lean: Vector3, segs: int) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var radii := PackedFloat32Array()
	var ph := rng.randf() * TAU
	for i in segs + 1:
		var t := float(i) / segs
		var y := t * h
		var off := Vector3(sin(t * 5.0 + ph), 0.0, cos(t * 4.3 + ph * 1.7)) * wobble * t + lean * t * t
		pts.append(Vector3(off.x, y, off.z))
		var r := r0 * pow(1.0 - t * 0.97, 0.85) + 0.012
		r *= 1.0 + 0.55 * exp(-y * 2.6)  # root flare
		radii.append(r)
	_add_branch(pts, radii, 0, false)
	return pts


func _point_on(pts: PackedVector3Array, y: float) -> Vector3:
	for i in range(1, pts.size()):
		if pts[i].y >= y:
			var a := pts[i - 1]
			var b := pts[i]
			return a.lerp(b, (y - a.y) / maxf(b.y - a.y, 1e-4))
	return pts[-1]


## Curved limb: start, horizontal direction az, elevation angle, length; droop bends it down, curl up at the tip.
func _limb(start: Vector3, dir: Vector3, length: float, r0: float, droop: float, curl: float, segs := 4) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var radii := PackedFloat32Array()
	for k in segs + 1:
		var t := float(k) / segs
		var p := start + dir * length * t + Vector3.DOWN * droop * length * t * t + Vector3.UP * curl * length * t * t * t
		pts.append(p)
		radii.append(maxf(r0 * (1.0 - t * 0.85), 0.006))
	return pts


func _clusters_along(pts: PackedVector3Array, from: float, to: float, n: int, r_min: float, r_max: float, lift := 0.0) -> void:
	for i in n:
		var t := lerpf(from, to, (i + rng.randf_range(0.2, 0.8)) / n) if n > 1 else to
		var f := t * (pts.size() - 1)
		var k := mini(int(f), pts.size() - 2)
		var p := pts[k].lerp(pts[k + 1], f - k)
		var d := (pts[k + 1] - pts[k]).normalized()
		clusters.append({"pos": p + Vector3.UP * lift + Vector3(rng.randf_range(-0.1, 0.1), rng.randf_range(-0.05, 0.1), rng.randf_range(-0.1, 0.1)),
			"r": rng.randf_range(r_min, r_max), "dir": d})


func _pine(young: bool) -> void:
	crown_mode = "axis"
	if young:
		height = rng.randf_range(3.2, 6.5)
	else:
		height = rng.randf_range(14.0, 18.5)
	var r0: float = (0.05 + height * 0.0135) if young else rng.randf_range(0.2, 0.27)
	var wob: float = 0.05 if young else 0.18
	var lean_k: float = 0.2 if young else 1.0
	var segs: int = 6 if young else 14
	var trunk := _trunk(height, r0, wob, Vector3(rng.randf_range(-0.3, 0.3), 0, rng.randf_range(-0.3, 0.3)) * lean_k, segs)
	var crown_base: float = height * (0.06 if young else rng.randf_range(0.5, 0.62))
	upper_bark_from = height * (0.05 if young else 0.38) as float
	upper_bark_to = height * (0.3 if young else 0.62) as float
	var y := crown_base
	var whorl := 0
	var step: float = 0.42 if young else rng.randf_range(0.55, 0.7)
	var l_max: float = (height * 0.32) if young else rng.randf_range(2.6, 3.4)
	while y < height - 0.35:
		var t := (y - crown_base) / maxf(height - crown_base, 0.1)
		var prof: float
		if young:
			prof = pow(1.0 - t, 0.95)
		else:
			prof = pow(1.0 - t, 0.6) * (0.55 + 0.45 * smoothstep(0.0, 0.3, t))
		var n := rng.randi_range(3, 5)
		var a0 := rng.randf() * TAU
		var base := _point_on(trunk, y)
		var tr_arr: PackedFloat32Array = branches[0].radii
		var tr: float = tr_arr[clampi(int(y / height * (tr_arr.size() - 1)), 0, tr_arr.size() - 1)]
		for b in n:
			var az := a0 + TAU * b / n + rng.randf_range(-0.35, 0.35)
			var elev := deg_to_rad(lerpf(8.0 if young else -4.0, 42.0, t) + rng.randf_range(-8.0, 8.0))
			var dir := Vector3(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
			var length := maxf(l_max * prof * rng.randf_range(0.7, 1.2), 0.25)
			var dead := not young and t < 0.12 and rng.randf() < 0.35
			var droop: float = 0.06 if young else 0.16
			var pts := _limb(base + Vector3(cos(az), 0, sin(az)) * tr * 0.6, dir, length, maxf(0.012, tr * 0.32 * minf(length / 2.5, 1.0)), droop, 0.1)
			var radii := PackedFloat32Array()
			for k in pts.size():
				radii.append(maxf(tr * 0.32 * minf(length / 2.5, 1.0) * (1.0 - 0.85 * k / (pts.size() - 1)), 0.006))
			_add_branch(pts, radii, 1, not dead)
			if not dead:
				var nc: int = (1 + int(length / 0.6)) if young else (2 + int(length / 1.1))
				if young:
					_clusters_along(pts, 0.3, 1.0, nc, 0.3, 0.45, 0.05)
				else:
					_clusters_along(pts, 0.5, 1.0, nc, 0.5, 0.78, 0.12)
		y += step * rng.randf_range(0.85, 1.15)
		whorl += 1
	# leader
	var top := trunk[-1]
	clusters.append({"pos": top + Vector3.UP * 0.15, "r": (0.35 if young else 0.65) as float, "dir": Vector3.UP})
	if not young:
		clusters.append({"pos": top + Vector3(0.4, -0.5, 0.2), "r": 0.6, "dir": Vector3(0.5, 0.8, 0.2).normalized()})
		# dead branch stubs on the clear bole
		for i in rng.randi_range(6, 12):
			var sy := rng.randf_range(2.0, crown_base)
			var az := rng.randf() * TAU
			var b := _point_on(trunk, sy)
			var d := Vector3(cos(az), rng.randf_range(-0.2, 0.15), sin(az)).normalized()
			var l := rng.randf_range(0.2, 0.7)
			_add_branch(PackedVector3Array([b, b + d * l]), PackedFloat32Array([0.025, 0.008]), 2, false)


func _poplar() -> void:
	crown_mode = "axis"
	height = rng.randf_range(18.0, 24.0)
	var trunk := _trunk(height * 0.9, rng.randf_range(0.24, 0.32), 0.12, Vector3(rng.randf_range(-0.25, 0.25), 0, rng.randf_range(-0.25, 0.25)), 14)
	var crown_base := rng.randf_range(3.5, 5.5)  # pruned village poplars: clear white bole
	var r_max := rng.randf_range(1.5, 2.1)
	var y := crown_base
	while y < height * 0.86:
		var t := (y - crown_base) / (height - crown_base)
		for b in rng.randi_range(2, 3):
			var az := rng.randf() * TAU
			var base := _point_on(trunk, y)
			var tip_t := minf(t + rng.randf_range(0.12, 0.2), 1.0)
			var reach := r_max * pow(sin(PI * clampf(tip_t * 0.95 + 0.04, 0.0, 1.0)), 0.55) * (1.0 - 0.3 * tip_t)
			var rise := (tip_t - t) * (height - crown_base)
			var dir := Vector3(cos(az) * reach, rise, sin(az) * reach)
			var length := dir.length()
			var pts := _limb(base, dir.normalized(), length, 0.06 * minf(length / 3.0, 1.2), -0.02, 0.0, 3)
			var radii := PackedFloat32Array()
			for k in pts.size():
				radii.append(maxf(0.055 * (1.0 - 0.8 * k / 3.0), 0.008))
			_add_branch(pts, radii, 1)
			_clusters_along(pts, 0.3, 1.0, 3, 0.55, 0.85, 0.0)
		y += rng.randf_range(0.45, 0.65)
	var top := trunk[-1]
	for i in 4:
		clusters.append({"pos": top + Vector3(rng.randf_range(-0.3, 0.3), 0.6 + i * 0.6, rng.randf_range(-0.3, 0.3)), "r": 0.6 - i * 0.08, "dir": Vector3.UP})
	# dark fissured foot, white bark with black diamonds above
	upper_bark_from = 0.5
	upper_bark_to = rng.randf_range(1.6, 2.4)


func _willow() -> void:
	crown_mode = "sphere"
	height = rng.randf_range(9.0, 12.5)
	crown_center = Vector3(0, height * 0.62, 0)
	var crown_r := Vector3(height * 0.45, height * 0.36, height * 0.45)
	var stems := rng.randi_range(2, 3)
	var a0 := rng.randf() * TAU
	for s in stems:
		var az := a0 + TAU * s / stems + rng.randf_range(-0.4, 0.4)
		var lean := Vector3(cos(az), 0, sin(az)) * rng.randf_range(0.6, 1.3)
		var sh := rng.randf_range(2.4, 3.4)
		var pts := PackedVector3Array()
		var radii := PackedFloat32Array()
		var r0 := rng.randf_range(0.16, 0.24)
		for i in 5:
			var t := i / 4.0
			pts.append(Vector3(lean.x * t, sh * t, lean.z * t) + Vector3(cos(az), 0, sin(az)) * 0.12)
			radii.append(r0 * (1.0 - 0.25 * t) * (1.0 + 0.5 * exp(-sh * t * 2.5)))
		_add_branch(pts, radii, 0, false)
		# scaffold limbs from the stem top toward the crown shell
		var top := pts[-1]
		for l in rng.randi_range(3, 4):
			var aa := az + rng.randf_range(-1.2, 1.2)
			var target := crown_center + Vector3(cos(aa) * crown_r.x * rng.randf_range(0.5, 0.85), rng.randf_range(-0.1, 0.55) * crown_r.y, sin(aa) * crown_r.z * rng.randf_range(0.5, 0.85))
			var dir := target - top
			var limb := _limb(top, dir.normalized(), dir.length(), r0 * 0.55, 0.05, 0.0, 4)
			var lr := PackedFloat32Array()
			for k in limb.size():
				lr.append(maxf(r0 * 0.55 * (1.0 - 0.7 * k / 4.0), 0.02))
			_add_branch(limb, lr, 1, false)
			# twiggy secondary branches out to the shell, drooping at the ends
			for c in rng.randi_range(4, 6):
				var f := rng.randf_range(0.4, 1.0)
				var start := limb[int(f * 4.0)]
				var ab := aa + rng.randf_range(-0.9, 0.9)
				var shell := crown_center + Vector3(cos(ab) * crown_r.x, rng.randf_range(-0.35, 0.8) * crown_r.y, sin(ab) * crown_r.z) * rng.randf_range(0.92, 1.05)
				var d2 := shell - start
				var tw := _limb(start, d2.normalized(), d2.length(), 0.035, 0.22, 0.0, 3)
				var twr := PackedFloat32Array()
				for k in tw.size():
					twr.append(maxf(0.03 * (1.0 - 0.8 * k / 3.0), 0.006))
				_add_branch(tw, twr, 2)
				_clusters_along(tw, 0.35, 1.0, 4, 0.75, 1.05, -0.1)
	upper_bark_from = 1e9


func _juniper() -> void:
	crown_mode = "sphere"
	height = rng.randf_range(1.3, 2.6)
	crown_center = Vector3(0, height * 0.45, 0)
	var stems := rng.randi_range(4, 7)
	for s in stems:
		var az := rng.randf() * TAU
		var elev := deg_to_rad(rng.randf_range(40.0, 75.0))
		var dir := Vector3(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
		var length := height * rng.randf_range(0.75, 1.1) / maxf(sin(elev), 0.5)
		var pts := _limb(Vector3(cos(az), 0, sin(az)) * 0.05, dir, length, 0.035, 0.12, 0.05, 3)
		var radii := PackedFloat32Array()
		for k in pts.size():
			radii.append(maxf(0.035 * (1.0 - 0.75 * k / 3.0), 0.006))
		_add_branch(pts, radii, 1)
		_clusters_along(pts, 0.15, 1.0, 6, 0.3, 0.48, 0.0)
	upper_bark_from = 1e9


# ------------------------------------------------------------------ emit
func _emit(lod: int, bark_mat: Material, leaf_mat: Material) -> ArrayMesh:
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SurfaceTool.new()
	leaf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lr := RandomNumberGenerator.new()
	lr.seed = rng.seed + lod * 101
	for b in branches:
		var lvl: int = b.level
		if lod == 1 and lvl >= 2:
			continue
		if lod == 2 and lvl >= 1:
			continue
		if lod >= 1 and lvl == 1 and b.radii[0] < 0.07:
			continue
		var sides: int = [[10, 4, 3], [6, 3, 3], [4, 3, 3]][lod][mini(lvl, 2)]
		_tube(bark, b.pts, b.radii, sides, lod)
	match lod:
		0:
			for c in clusters:
				var n: int = 5 if crown_mode == "axis" else 6
				for i in n:
					var d: Vector3 = (c.dir + Vector3(lr.randf_range(-0.9, 0.9), lr.randf_range(-0.5, 0.7), lr.randf_range(-0.9, 0.9))).normalized()
					var base: Vector3 = c.pos + Vector3(lr.randf_range(-0.5, 0.5), lr.randf_range(-0.35, 0.35), lr.randf_range(-0.5, 0.5)) * c.r
					_card(leaf, base, d, c.r * lr.randf_range(0.95, 1.3), TWIG, lr, true)
				_card(leaf, c.pos, c.dir, c.r * 1.7, CLUMP, lr, false)
		1:
			for c in clusters:
				for i in (2 if lr.randf() < 0.3 else 1):
					var d: Vector3 = (c.dir + Vector3(lr.randf_range(-0.6, 0.6), lr.randf_range(-0.3, 0.6), lr.randf_range(-0.6, 0.6))).normalized()
					_card(leaf, c.pos, d, c.r * 2.1, CLUMP, lr, false)
		2:
			var i := 0
			for c in clusters:
				i += 1
				if i % 3 != 0:
					continue
				_card(leaf, c.pos, c.dir, c.r * 3.4, CLUMP, lr, false)
	var mesh := ArrayMesh.new()
	if _vcount(bark) > 0:
		bark.set_material(bark_mat)
		bark.generate_tangents()
		bark.commit(mesh)
	if _vcount(leaf) > 0:
		leaf.set_material(leaf_mat)
		leaf.commit(mesh)
	_counts.clear()
	return mesh


func _bark_r(y: float) -> float:
	return smoothstep(upper_bark_from, upper_bark_to, y)


func _sway(p: Vector3) -> float:
	return clampf(p.y / maxf(height, 0.5), 0.0, 1.0) * (0.5 + 0.5 * clampf(Vector2(p.x, p.z).length() / 3.0, 0.0, 1.0))


func _tube(st: SurfaceTool, pts: PackedVector3Array, radii: PackedFloat32Array, sides: int, lod: int) -> void:
	var base := _vcount(st)
	var vacc := 0.0
	var ring_count := pts.size()
	var prev_n := Vector3.ZERO
	for i in ring_count:
		var t := (pts[mini(i + 1, ring_count - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var ref := Vector3.UP if absf(t.y) < 0.95 else Vector3.RIGHT
		var n1 := t.cross(ref).normalized()
		if prev_n != Vector3.ZERO:
			n1 = (prev_n - t * prev_n.dot(t)).normalized()  # parallel transport, no twisting
		prev_n = n1
		var n2 := t.cross(n1).normalized()
		if i > 0:
			vacc += pts[i].distance_to(pts[i - 1])
		for k in sides + 1:
			var a := TAU * k / sides
			var dir := n1 * cos(a) + n2 * sin(a)
			st.set_normal(dir)
			st.set_uv(Vector2(float(k) / sides * maxf(1.0, round(radii[i] * TAU / 0.35)), vacc / BARK_TILE_V))
			st.set_color(Color(_bark_r(pts[i].y), _sway(pts[i]), 0.0, 1.0))
			st.add_vertex(pts[i] + dir * radii[i])
	for i in ring_count - 1:
		for k in sides:
			var a := base + i * (sides + 1) + k
			var b := a + sides + 1
			st.add_index(a); st.add_index(b); st.add_index(a + 1)
			st.add_index(a + 1); st.add_index(b); st.add_index(b + 1)
	_vadd(st, (sides + 1) * ring_count)


# SurfaceTool has no vertex counter we can read cheaply -> track it ourselves
var _counts := {}
func _vcount(st: SurfaceTool) -> int:
	return _counts.get(st.get_instance_id(), 0)
func _vadd(st: SurfaceTool, n: int) -> void:
	_counts[st.get_instance_id()] = _vcount(st) + n


func _crown_normal(p: Vector3) -> Vector3:
	var c := crown_center if crown_mode == "sphere" else Vector3(0, p.y - 0.4, 0)
	var n := p - c
	return n.normalized() if n.length() > 0.01 else Vector3.UP


## Alpha card. twig=true: base attached at `at`, grows along `up`; else centred clump.
func _card(st: SurfaceTool, at: Vector3, up: Vector3, size: float, uv: Rect2, lr: RandomNumberGenerator, twig: bool) -> void:
	var side := up.cross(Vector3(lr.randf_range(-1, 1), lr.randf_range(-1, 1), lr.randf_range(-1, 1)).normalized())
	if side.length() < 0.05:
		side = up.cross(Vector3.RIGHT)
	side = side.normalized()
	var face := side.cross(up).normalized()
	var h := size
	var w := size
	var o := at - up * (h * 0.12 if twig else h * 0.5)
	var corners := [o - side * w * 0.5, o + side * w * 0.5, o + side * w * 0.5 + up * h, o - side * w * 0.5 + up * h]
	var uvs := [Vector2(uv.position.x, uv.end.y), Vector2(uv.end.x, uv.end.y), Vector2(uv.end.x, uv.position.y), uv.position]
	var base := _vcount(st)
	for i in 4:
		var p: Vector3 = corners[i]
		st.set_normal((face * 0.25 + _crown_normal(p) * 0.75).normalized())
		st.set_uv(uvs[i])
		st.set_color(Color(lr.randf(), _sway(p), lr.randf(), 1.0))  # r: per-card tint, g: wind, b: phase
		st.add_vertex(p)
	st.add_index(base); st.add_index(base + 1); st.add_index(base + 2)
	st.add_index(base); st.add_index(base + 2); st.add_index(base + 3)
	_vadd(st, 4)
