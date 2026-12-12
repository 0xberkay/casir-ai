extends DirectionalLight3D
## Aligns the sun light with the sun in the HDRI panorama.
## Sun pixel measured in kloofendal_48d_partly_cloudy_puresky_2k.hdr: u = 0.5947, elevation 48°.
## Godot panorama: u = (atan2(dir.x, dir.z) + PI) / TAU.

@export var panorama_u := 0.5947
@export var elevation_deg := 48.0


func _ready() -> void:
	align()


func sun_direction() -> Vector3:
	var az := panorama_u * TAU - PI
	var el := deg_to_rad(elevation_deg)
	return Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el)).normalized()


func align() -> void:
	var d := sun_direction()  # towards the sun
	global_transform = Transform3D(Basis.looking_at(-d, Vector3.UP), global_position)
