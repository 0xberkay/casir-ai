class_name WorldSetup
extends Control
## Start-up window: map seed, çaşır zones, mushroom rarity and ecosystem density with a live
## top-down preview. Emits `confirmed` after the values are written to WorldSettings.

signal confirmed
signal cancelled

var data: TerrainData
var allow_cancel := false
var seed_box := SpinBox.new()
var zone_slider := HSlider.new()
var zone_value := Label.new()
var radius_slider := HSlider.new()
var radius_value := Label.new()
var rarity_option := OptionButton.new()
var eco_slider := HSlider.new()
var eco_value := Label.new()
var auto_check := CheckBox.new()
var targeted_check := CheckBox.new()
var summary := Label.new()
var map := ZoneMap.new()
var rng := RandomNumberGenerator.new()


func setup(terrain_data: TerrainData, can_cancel := false) -> void:
	data = terrain_data
	allow_cancel = can_cancel
	WorldSettings.load_saved()
	_build()
	map.setup(data)
	_refresh()


func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.03, 0.04, 0.03, 0.86)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.11, 0.09, 0.97)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(22)
	style.border_color = Color(0.5, 0.62, 0.3, 0.6)
	style.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 26)
	panel.add_child(row)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(380, 0)
	left.add_theme_constant_override("separation", 10)
	row.add_child(left)
	var title := Label.new()
	title.text = "ÇAŞIR-AI · Harita oluşturucu"
	title.add_theme_font_size_override("font_size", 24)
	left.add_child(title)
	var intro := Label.new()
	intro.text = "Çaşırlar tohuma göre birkaç bölgede toplanır, mantarlar bu bölgelerde ara ara çıkar. " \
		+ "Dron bölgeleri kuzeyden güneye sırayla gezer: önce yukarıdan bakar, sonra alçalıp tarar."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.add_theme_color_override("font_color", Color(0.78, 0.82, 0.74))
	left.add_child(intro)
	left.add_child(HSeparator.new())

	var seed_row := HBoxContainer.new()
	seed_box.min_value = 0
	seed_box.max_value = 999999
	seed_box.value = WorldSettings.seed
	seed_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_box.value_changed.connect(func(_v): _refresh())
	var dice := Button.new()
	dice.text = "Rastgele"
	dice.pressed.connect(func():
		rng.randomize()
		seed_box.value = rng.randi_range(1, 999999))
	seed_row.add_child(seed_box)
	seed_row.add_child(dice)
	_field(left, "Harita tohumu (seed)", seed_row)

	_slider(zone_slider, 1, 8, 1, WorldSettings.zone_count)
	_field(left, "Çaşır bölgesi sayısı", _with_value(zone_slider, zone_value))
	_slider(radius_slider, 5, 18, 0.5, WorldSettings.zone_radius)
	_field(left, "Bölge büyüklüğü (yarıçap, m)", _with_value(radius_slider, radius_value))
	for key: String in WorldSettings.RARITY:
		rarity_option.add_item(key)
		if key == WorldSettings.rarity:
			rarity_option.select(rarity_option.item_count - 1)
	rarity_option.item_selected.connect(func(_i): _refresh())
	_field(left, "Mantar sıklığı", rarity_option)
	_slider(eco_slider, 0.0, 2.0, 0.05, WorldSettings.eco_density)
	_field(left, "Yayla bitki örtüsü yoğunluğu", _with_value(eco_slider, eco_value))
	auto_check.text = "Harita hazır olunca otonom aramayı başlat"
	auto_check.button_pressed = WorldSettings.auto_survey
	left.add_child(auto_check)
	targeted_check.text = "Yukarıdan çaşırları bul, yalnızca çevrelerini tara"
	targeted_check.button_pressed = WorldSettings.targeted
	left.add_child(targeted_check)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.add_theme_color_override("font_color", Color(0.85, 0.95, 0.7))
	left.add_child(summary)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(spacer)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	left.add_child(buttons)
	if allow_cancel:
		var back := Button.new()
		back.text = "Vazgeç"
		back.pressed.connect(func(): cancelled.emit())
		buttons.add_child(back)
	var go := Button.new()
	go.text = "Haritayı oluştur  ▶"
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	go.custom_minimum_size = Vector2(0, 40)
	go.add_theme_font_size_override("font_size", 17)
	go.pressed.connect(_confirm)
	buttons.add_child(go)
	go.grab_focus.call_deferred()

	var right := VBoxContainer.new()
	row.add_child(right)
	map.custom_minimum_size = Vector2(540, 540)
	right.add_child(map)
	var legend := Label.new()
	legend.text = "Turuncu: çaşır bölgeleri (numara = tarama sırası) · Koyu yeşil: ağaçlar · Mavi: dere"
	legend.add_theme_font_size_override("font_size", 12)
	legend.add_theme_color_override("font_color", Color(0.7, 0.75, 0.68))
	right.add_child(legend)


func _field(parent: Control, text: String, control: Control) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", Color(0.7, 0.76, 0.66))
	label.add_theme_font_size_override("font_size", 13)
	parent.add_child(label)
	parent.add_child(control)


func _slider(slider: HSlider, lo: float, hi: float, step: float, value: float) -> void:
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(_v): _refresh())


func _with_value(slider: HSlider, label: Label) -> Control:
	var box := HBoxContainer.new()
	label.custom_minimum_size = Vector2(44, 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(slider)
	box.add_child(label)
	return box


func _refresh() -> void:
	zone_value.text = str(int(zone_slider.value))
	radius_value.text = "%.1f" % radius_slider.value
	eco_value.text = "%.2f" % eco_slider.value
	var zones := FieldZones.plan(data, int(seed_box.value), int(zone_slider.value), radius_slider.value)
	map.set_zones(zones)
	var area := 0.0
	for z in zones:
		area += FieldZones.area_m2(z)
	var text := "%d bölge · toplam ≈ %d m² çaşırlık" % [zones.size(), int(area)]
	if zones.size() < int(zone_slider.value):
		text += "\nBu tohumda uygun yer az: %d bölge sığdı." % zones.size()
	# rough sweep time: rows 0.9 m apart at 1.85 m/s plus transit
	var sweep := area / 0.9 / SurveyDrone.SURVEY_SPEED
	text += "\nTahmini tarama süresi ≈ %d dk (hedefli ≈ %d dk)" % [ceili((sweep + zones.size() * 25.0) / 60.0),
		ceili((sweep * 0.55 + zones.size() * 35.0) / 60.0)]
	summary.text = text


func _confirm() -> void:
	WorldSettings.seed = int(seed_box.value)
	WorldSettings.zone_count = int(zone_slider.value)
	WorldSettings.zone_radius = radius_slider.value
	WorldSettings.rarity = rarity_option.get_item_text(rarity_option.selected)
	WorldSettings.eco_density = eco_slider.value
	WorldSettings.auto_survey = auto_check.button_pressed
	WorldSettings.targeted = targeted_check.button_pressed
	WorldSettings.configured = true
	WorldSettings.save()
	confirmed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if allow_cancel and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		cancelled.emit()
