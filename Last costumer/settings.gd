extends Node
# Autoload: saved settings, menu music, shared button builder.

const PATH := "user://settings.cfg"
var data := {"volume": 0.8, "music": 0.6, "sensitivity": 1.0, "fullscreen": false}
var music: AudioStreamPlayer

func _ready():
	var f := ConfigFile.new()
	if f.load(PATH) == OK:
		for k in data:
			data[k] = f.get_value("settings", k, data[k])
	AudioServer.add_bus()
	AudioServer.set_bus_name(AudioServer.bus_count - 1, "Music")
	music = AudioStreamPlayer.new()
	music.stream = _song()
	music.bus = "Music"
	add_child(music)
	apply()

func apply():
	AudioServer.set_bus_volume_db(0, linear_to_db(data.volume))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), linear_to_db(data.music))
	var mode = DisplayServer.WINDOW_MODE_FULLSCREEN if data.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != mode:
		DisplayServer.window_set_mode(mode)

func set_value(key: String, value):
	data[key] = value
	apply()
	var f := ConfigFile.new()
	for k in data:
		f.set_value("settings", k, data[k])
	f.save(PATH)

# a slow, slightly wrong music-box tune over a low drone
func _song() -> AudioStreamWAV:
	var rate := 22050
	var notes := [440.0, 523.25, 659.25, 622.25, 440.0, 523.25, 698.46, 659.25, 392.0, 466.16, 587.33, 554.37, 415.3, 493.88, 659.25, 329.63]
	var beat := 0.6
	var count := int(rate * beat * notes.size())
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	for i in count:
		var t := float(i) / rate
		var v := sin(TAU * 55.0 * t) * 0.18 + sin(TAU * 82.5 * t) * 0.08
		var now := int(t / beat)
		for back in 3:  # let earlier notes ring on
			var n := posmod(now - back, notes.size())
			var age: float = t - (now - back) * beat
			var env := exp(-2.6 * age) * minf(age * 200.0, 1.0)
			v += (sin(TAU * notes[n] * age) + 0.3 * sin(TAU * notes[n] * 2.01 * age)) * env * 0.25
		bytes.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 22000))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = bytes
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = count
	return w

func button(text: String, action: Callable, parent: Node) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(320, 48)
	b.add_theme_font_size_override("font_size", 24)
	b.pressed.connect(action)
	parent.add_child(b)
	return b
