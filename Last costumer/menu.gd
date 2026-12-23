extends Control

var main_box: VBoxContainer
var options_box: VBoxContainer
var title: Label

func _ready():
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.015, 0.02, 0.035)
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 28)
	center.add_child(column)
	title = heading("THE LAST CUSTOMER", 64, Color(0.9, 0.15, 0.12), column)
	heading("Route 9 Gas & Go · Night Shift", 22, Color(0.6, 0.65, 0.7), column)

	main_box = box(column)
	Settings.button("Start Shift", func(): get_tree().change_scene_to_file("res://main.tscn"), main_box)
	Settings.button("Settings", func(): show_options(true), main_box)
	Settings.button("Quit to Desktop", func(): get_tree().quit(), main_box)

	options_box = box(column)
	slider("Volume", "volume", 0.0, 1.0)
	slider("Music", "music", 0.0, 1.0)
	slider("Mouse sensitivity", "sensitivity", 0.3, 2.5)
	var full := CheckButton.new()
	full.text = "Fullscreen"
	full.button_pressed = Settings.data.fullscreen
	full.toggled.connect(func(on: bool): Settings.set_value("fullscreen", on))
	options_box.add_child(full)
	Settings.button("Back", func(): show_options(false), options_box)
	options_box.visible = false
	if not Settings.music.playing:
		Settings.music.play()

func box(parent: Node) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", 12)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	parent.add_child(b)
	return b

func heading(text: String, size_px: int, color: Color, parent: Node) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l

func slider(text: String, key: String, low: float, high: float):
	heading(text, 20, Color.WHITE, options_box)
	var s := HSlider.new()
	s.min_value = low
	s.max_value = high
	s.step = 0.05
	s.value = Settings.data[key]
	s.custom_minimum_size = Vector2(320, 24)
	s.value_changed.connect(func(v: float): Settings.set_value(key, v))
	options_box.add_child(s)

func show_options(on: bool):
	options_box.visible = on
	main_box.visible = not on

func _process(_delta):  # dying neon sign
	title.modulate.a = 0.3 if randf() < 0.02 else 1.0
