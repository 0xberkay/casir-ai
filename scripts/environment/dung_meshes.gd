class_name DungMeshes
extends RefCounted
## Procedural livestock dung meshes for the animal trail (hayvan patikası):
##   cow_fresh  – dark, glossy cow pat (~30 cm at scale 1)
##   cow_dry    – pale, matte, crusted old cow pat (the kind that fruits mushrooms)
##   pellets    – small pile of sheep/goat pellets (~1 cm each)
## Low-poly (pat ≈ 400 tris, pile ≈ 900 tris); vertex colours carry mottling.

const PAT_RADIUS := 0.15  # metres at scale 1


static func _mat(albedo: Color, rough: float, spec := 0.5) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.vertex_color_use_as_albedo = true
	m.roughness = rough
	m.metallic_specular = spec
	return m


## Lumpy disc with concentric slump ripples and an irregular outline.
static func cow_pat(fresh: bool, seed: int) -> ArrayMesh:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.frequency = 9.0
	var rings := 8
	var segs := 30
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var height := 0.028 if fresh else 0.022
	var pts: Array[Vector3] = []
	var cols: Array[Color] = []
	pts.append(Vector3(0, height * (0.85 if fresh else 0.7), 0))  # centre slightly slumped
	cols.append(Color(0.8, 0.8, 0.8))
	for i in range(1, rings + 1):
		var r := float(i) / rings
		for sgi in segs:
			var a := TAU * sgi / segs
			var outline := 1.0 + 0.16 * sin(3.0 * a + 1.3) + 0.09 * sin(5.0 * a + 0.4) + 0.06 * sin(9.0 * a + 2.0)
			var x := cos(a) * r * outline * PAT_RADIUS
			var z := sin(a) * r * outline * PAT_RADIUS
			var y := height * pow(maxf(1.0 - r * r, 0.0), 0.55) * (1.0 + 0.22 * sin(r * 17.0 + a * 0.5))
			y += n.get_noise_2d(x, z) * 0.004
			if i == rings:
				y = -0.006  # rim tucked into the ground
			pts.append(Vector3(x, y, z))
			var mott := 0.82 + 0.3 * (n.get_noise_2d(x * 3.0 + 7.0, z * 3.0) * 0.5 + 0.5)
			if not fresh:
				mott *= lerpf(0.82, 1.08, r)  # cracked darker centre, bleached rim
			cols.append(Color(mott, mott, mott))
	for idx in pts.size():
		st.set_color(cols[idx])
		st.set_uv(Vector2(pts[idx].x, pts[idx].z) / (2.0 * PAT_RADIUS) + Vector2(0.5, 0.5))
		st.add_vertex(pts[idx])
	for sgi in segs:
		st.add_index(0)
		st.add_index(1 + sgi)
		st.add_index(1 + (sgi + 1) % segs)
	for i in range(1, rings):
		var r0 := 1 + (i - 1) * segs
		var r1 := 1 + i * segs
		for sgi in segs:
			var s1 := (sgi + 1) % segs
			st.add_index(r0 + sgi); st.add_index(r1 + sgi); st.add_index(r1 + s1)
			st.add_index(r0 + sgi); st.add_index(r1 + s1); st.add_index(r0 + s1)
	st.generate_normals()
	if fresh:
		st.set_material(_mat(Color(0.13, 0.095, 0.055), 0.32, 0.6))
	else:
		st.set_material(_mat(Color(0.42, 0.36, 0.28), 0.95, 0.3))
	return st.commit()


## Small heap of sheep/goat pellets.
static func pellets(seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var sphere := SphereMesh.new()
	sphere.radial_segments = 8
	sphere.rings = 4
	sphere.radius = 0.5
	sphere.height = 1.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color(1, 1, 1))
	var count := 16
	for i in count:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * 0.055
		var layer := 1 if (r < 0.025 and i > 9) else 0
		var size := rng.randf_range(0.008, 0.011)
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(size * 2.0, size * 1.6, size * 2.3))
		var o := Vector3(cos(a) * r, size * 0.6 + layer * size * 1.3, sin(a) * r)
		var shade := rng.randf_range(0.75, 1.15)
		var arr := sphere.get_mesh_arrays()
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var base := i * v.size()
		for k in v.size():
			st.set_color(Color(shade, shade, shade))
			st.set_normal((b.inverse().transposed() * nn[k]).normalized())
			st.add_vertex(b * v[k] + o)
		for k in ix:
			st.add_index(base + k)
	st.set_material(_mat(Color(0.11, 0.085, 0.06), 0.55, 0.45))
	return st.commit()
