class_name TerrainData
extends RefCounted
## Heightmap + surface-weight map exported by blender/scripts/02_terrain.py.
## Godot units = metres. Sample (i, j) sits at x = origin.x + i, z = origin.y + j.

const DIR := "res://assets/terrain/"

var width: int
var depth: int
var spacing: float = 1.0
var origin := Vector2(-250, -250)
var heights: PackedFloat32Array
var surface: PackedByteArray  # RGBA8: lush grass, dry grass, soil, gravel
var meta: Dictionary
# terrain features (rocky areas + stream), filled by TerrainFeatures.apply()
var features: TerrainFeatures
var feature: PackedByteArray        # RGBA8: R rock outcrop, G wet, B under water, A unused
var stream_edge: PackedFloat32Array # signed distance to the stream's water edge (m, <0 = in water; 1e6 = far)
var stream_ws: PackedFloat32Array   # stream water-surface height for cells near the stream
var height_edited: PackedByteArray  # 1 where features changed the height
var trail: PackedByteArray          # animal-trail wear 0..255 at trail_res px per metre (same extent as the maps)
var trail_res := 4
var trees: Array = []              # planned trees/shrubs: {sp, v, pos, yaw, s, area} (meshes: Forest node)
var tree_grid := {}                 # Vector2i(4 m) -> [[Vector2 pos, clearance radius]]


func load_data() -> bool:
	var mf := FileAccess.open(DIR + "terrain_meta.json", FileAccess.READ)
	if mf == null:
		push_error("terrain_meta.json missing")
		return false
	meta = JSON.parse_string(mf.get_as_text())
	width = int(meta.width)
	depth = int(meta.depth)
	spacing = float(meta.spacing_m)
	origin = Vector2(meta.origin_xz[0], meta.origin_xz[1])
	var hf := FileAccess.open(DIR + "heightmap.r32", FileAccess.READ)
	heights = hf.get_buffer(hf.get_length()).to_float32_array()
	var sf := FileAccess.open(DIR + "surface.rgba8", FileAccess.READ)
	surface = sf.get_buffer(sf.get_length())
	if heights.size() != width * depth or surface.size() != width * depth * 4:
		return false
	features = TerrainFeatures.new()
	if features.load_config():
		features.apply(self)
	else:
		features = null
	return true


func size_m() -> Vector2:
	return Vector2((width - 1) * spacing, (depth - 1) * spacing)


func contains(x: float, z: float) -> bool:
	var s := size_m()
	return x >= origin.x and z >= origin.y and x <= origin.x + s.x and z <= origin.y + s.y


func _h(i: int, j: int) -> float:
	return heights[clampi(j, 0, depth - 1) * width + clampi(i, 0, width - 1)]


## Bilinear height at world x, z (clamped to the map edge).
func get_height(x: float, z: float) -> float:
	var fx := (x - origin.x) / spacing
	var fz := (z - origin.y) / spacing
	var i := int(floor(fx))
	var j := int(floor(fz))
	var tx := fx - i
	var tz := fz - j
	var a := lerpf(_h(i, j), _h(i + 1, j), tx)
	var b := lerpf(_h(i, j + 1), _h(i + 1, j + 1), tx)
	return lerpf(a, b, tz)


func get_normal(x: float, z: float) -> Vector3:
	var e := spacing
	var dx := get_height(x + e, z) - get_height(x - e, z)
	var dz := get_height(x, z + e) - get_height(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


func get_slope_deg(x: float, z: float) -> float:
	return rad_to_deg(acos(clampf(get_normal(x, z).y, -1.0, 1.0)))


## Surface weights (lush, dry, soil, gravel) as Vector4, nearest sample.
func get_surface(x: float, z: float) -> Vector4:
	var i := clampi(int(round((x - origin.x) / spacing)), 0, width - 1)
	var j := clampi(int(round((z - origin.y) / spacing)), 0, depth - 1)
	var k := (j * width + i) * 4
	return Vector4(surface[k], surface[k + 1], surface[k + 2], surface[k + 3]) / 255.0


## Feature weights (rock outcrop, wet, under water, 0) as Vector4, nearest sample.
func get_feature(x: float, z: float) -> Vector4:
	if feature.is_empty():
		return Vector4.ZERO
	var i := clampi(int(round((x - origin.x) / spacing)), 0, width - 1)
	var j := clampi(int(round((z - origin.y) / spacing)), 0, depth - 1)
	var k := (j * width + i) * 4
	return Vector4(feature[k], feature[k + 1], feature[k + 2], feature[k + 3]) / 255.0


func _e(i: int, j: int) -> float:
	return stream_edge[clampi(j, 0, depth - 1) * width + clampi(i, 0, width - 1)]


## Bilinear signed distance (m) to the stream's water edge; negative inside the water, large when far.
func get_stream_edge(x: float, z: float) -> float:
	if stream_edge.is_empty():
		return 1e6
	var fx := (x - origin.x) / spacing
	var fz := (z - origin.y) / spacing
	var i := int(floor(fx))
	var j := int(floor(fz))
	var a := _e(i, j)
	var b := _e(i + 1, j)
	var c := _e(i, j + 1)
	var d := _e(i + 1, j + 1)
	if maxf(maxf(a, b), maxf(c, d)) >= 1e5:
		return minf(minf(a, b), minf(c, d))
	var tx := fx - i
	var tz := fz - j
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


## Animal-trail wear 0..1 (1 = bare trampled tread), nearest high-res texel.
func get_trail(x: float, z: float) -> float:
	if trail.is_empty():
		return 0.0
	var tw := width * trail_res
	var a := clampi(int(floor((x - origin.x + 0.5 * spacing) / spacing * trail_res)), 0, tw - 1)
	var b := clampi(int(floor((z - origin.y + 0.5 * spacing) / spacing * trail_res)), 0, depth * trail_res - 1)
	return trail[b * tw + a] / 255.0


func make_trail_texture() -> ImageTexture:
	var buf := trail
	var tw := width * trail_res
	var td := depth * trail_res
	if buf.is_empty():
		buf = PackedByteArray()
		buf.resize(tw * td)
	var img := Image.create_from_data(tw, td, false, Image.FORMAT_L8, buf)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## False when (x, z) is within r (+ the tree's own clearance) of a trunk / shrub base.
func tree_free(x: float, z: float, r := 0.0) -> bool:
	if tree_grid.is_empty():
		return true
	var p := Vector2(x, z)
	var key := Vector2i(floori(x / 4.0), floori(z / 4.0))
	for dj in range(-1, 2):
		for di in range(-1, 2):
			for t in tree_grid.get(key + Vector2i(di, dj), []):
				if p.distance_to(t[0]) < r + t[1]:
					return false
	return true


## Forest-floor litter 0..1 under tree crowns (feature map A).
func get_litter(x: float, z: float) -> float:
	return get_feature(x, z).w


func in_water(x: float, z: float, margin := 0.0) -> bool:
	return get_stream_edge(x, z) < margin


func make_feature_texture() -> ImageTexture:
	var buf := feature
	if buf.is_empty():
		buf = PackedByteArray()
		buf.resize(width * depth * 4)
	var img := Image.create_from_data(width, depth, false, Image.FORMAT_RGBA8, buf)
	return ImageTexture.create_from_image(img)


func make_surface_texture() -> ImageTexture:
	var img := Image.create_from_data(width, depth, false, Image.FORMAT_RGBA8, surface)
	return ImageTexture.create_from_image(img)


func make_collision_shape() -> HeightMapShape3D:
	var hs := HeightMapShape3D.new()
	hs.map_width = width
	hs.map_depth = depth
	hs.map_data = heights
	return hs
