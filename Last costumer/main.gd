extends Node3D
# THE LAST CUSTOMER - everything (level, sounds, story) is built from code.

signal used(id)
signal advanced
signal cctv_changed
signal chose(n)

# Visual layers: 1 = world, 2 = only cameras see it, 4 = only your eyes see it
const WORLD := 1
const CAM_ONLY := 2
const EYES_ONLY := 4

var player: CharacterBody3D
var cam: Camera3D
var flashlight: SpotLight3D
var lamps := []
var spots := {}        # id -> {pos, text, on}
var focus := ""
var talking := false
var choosing := false
var over := false
var chasing := false
var chaser: Node3D

var cctv_view: SubViewport
var cctv_cam: Camera3D
var cctv_screen: TextureRect
var cctv_label: Label
var cctv_open := false
var cam_index := 0
var cams := [
	["CAM 1 - REGISTER", Vector3(7.5, 2.9, 5.5), Vector3(4, 0.9, 1.5)],
	["CAM 2 - AISLES", Vector3(-7.5, 2.9, -5.5), Vector3(0, 0.5, 0)],
	["CAM 3 - STORAGE", Vector3(-2.3, 2.9, -6.4), Vector3(-6, 0.5, -9.3)],
]

var ui: CanvasLayer
var objective_label: Label
var prompt_label: Label
var dialog_label: Label
var fade: ColorRect
var end_label: Label
var held_box: MeshInstance3D
var held_mop: Node3D
var world_mop: Node3D

var snd := {}
var world_env: Environment
var grain: NoiseTexture2D
var total_label: Label3D
var step_time := 0.0
var beat_time := 0.0

func _ready():
	randomize()
	_build_sounds()
	_build_level()
	_build_player()
	_build_ui()
	_build_cctv()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Settings.music.stop()
	_story()

# ---------------- SOUND (generated, no files needed) ----------------
func _wave(freq: float, length: float, noise: float, decay: float, loop := false) -> AudioStreamWAV:
	var rate := 22050
	var count := int(rate * length)
	var data := PackedByteArray()
	data.resize(count * 2)
	var low := 0.0
	for i in count:
		var t := float(i) / rate
		low = lerpf(low, randf_range(-1.0, 1.0), 0.15)
		var v := sin(TAU * freq * t) * (1.0 - noise) + low * noise * 2.0
		v *= exp(-decay * t)
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 20000))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = count
	return w

func _build_sounds():
	snd.hum = _wave(60, 2.0, 0.15, 0.0, true)
	snd.drone = _wave(37, 2.0, 0.1, 0.0, true)
	snd.chime = _wave(880, 0.9, 0.0, 4.0)
	snd.sting = _wave(93, 1.6, 0.6, 2.0)
	snd.step = _wave(70, 0.12, 0.8, 30.0)
	snd.beat = _wave(48, 0.25, 0.0, 14.0)
	snd.swish = _wave(90, 0.3, 0.95, 7.0)
	snd.scan = _wave(1450, 0.14, 0.0, 6.0)
	snd.blip = _wave(520, 0.06, 0.1, 30.0)

func play(sound: String, db := -8.0) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = snd[sound]
	p.volume_db = db
	add_child(p)
	if p.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED:
		p.finished.connect(p.queue_free)
	p.play()
	return p

# ---------------- LEVEL ----------------
func mat(color: Color, glow := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.75
	if grain == null:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.05
		var ramp := Gradient.new()
		ramp.set_color(0, Color(0.7, 0.7, 0.7))
		ramp.set_color(1, Color.WHITE)
		grain = NoiseTexture2D.new()
		grain.noise = noise
		grain.seamless = true
		grain.color_ramp = ramp
	if glow == 0.0:
		m.albedo_texture = grain
		m.uv1_triplanar = true
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = glow
	return m

func mesh(shape: Mesh, pos: Vector3, color: Color, parent: Node = self, layer := WORLD, glow := 0.0) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = shape
	m.position = pos
	m.material_override = mat(color, glow)
	m.layers = layer
	parent.add_child(m)
	return m

func box(pos: Vector3, size: Vector3, color: Color, solid := true, parent: Node = self, layer := WORLD, glow := 0.0) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	var m := mesh(b, pos, color, parent, layer, glow)
	if solid:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var s := BoxShape3D.new()
		s.size = size
		shape.shape = s
		body.add_child(shape)
		m.add_child(body)
	return m

# spins a (radius, height) outline into a smooth solid
func lathe(profile: Array, pos: Vector3, color: Color, parent: Node = self, layer := WORLD, segs := 20) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in profile.size() - 1:
		for n in segs:
			var q := []
			for c in [[i, n], [i, n + 1], [i + 1, n], [i + 1, n + 1]]:
				var a: float = TAU * (c[1] % segs) / segs
				var v: Vector2 = profile[c[0]]
				q.append(Vector3(cos(a) * v.x, v.y, sin(a) * v.x))
			for k in [1, 3, 2, 1, 2, 0]:
				st.add_vertex(q[k])
	st.generate_normals()
	return mesh(st.commit(), pos, color, parent, layer)

func ball(pos: Vector3, size: Vector3, color: Color, parent: Node, layer := WORLD, glow := 0.0) -> MeshInstance3D:
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	var m := mesh(sphere, pos, color, parent, layer, glow)
	m.scale = size
	return m

# shop goods, origin at the bottom
func product(kind: String, pos: Vector3, color: Color, parent: Node = self, layer := WORLD) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	parent.add_child(root)
	var silver := Color(0.75, 0.76, 0.78)
	match kind:
		"can":
			lathe([Vector2(0, 0), Vector2(0.05, 0), Vector2(0.065, 0.015), Vector2(0.065, 0.19), Vector2(0.05, 0.205), Vector2(0, 0.2)], Vector3.ZERO, color, root, layer, 14)
			lathe([Vector2(0.067, 0.07), Vector2(0.067, 0.14)], Vector3.ZERO, silver, root, layer, 14)
		"bottle":
			lathe([Vector2(0, 0), Vector2(0.06, 0.01), Vector2(0.065, 0.17), Vector2(0.025, 0.25), Vector2(0.025, 0.29), Vector2(0, 0.29)], Vector3.ZERO, color, root, layer, 14)
			lathe([Vector2(0.028, 0.28), Vector2(0.028, 0.31), Vector2(0, 0.31)], Vector3.ZERO, Color.WHITE, root, layer, 10)
		"chips":
			ball(Vector3(0, 0.13, 0), Vector3(0.12, 0.25, 0.19), color, root, layer)
			box(Vector3(0, 0.26, 0), Vector3(0.015, 0.035, 0.15), silver, false, root, layer)
		_:
			box(Vector3(0, 0.06, 0), Vector3(0.07, 0.12, 0.11), color, false, root, layer)
			box(Vector3(0, 0.1, 0), Vector3(0.073, 0.03, 0.113), Color.WHITE, false, root, layer)
	return root

func text3d(text: String, pos: Vector3, size: int, color: Color, turn := 0.0):
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.rotation_degrees.y = turn
	l.font_size = size
	l.modulate = color
	l.pixel_size = 0.005
	l.add_to_group("powered")
	add_child(l)

func add_spot(id: String, pos: Vector3, text: String, on := false):
	spots[id] = {"pos": pos, "text": text, "on": on}

func _build_level():
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.005, 0.007, 0.015)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.25, 0.28, 0.4)
	env.ambient_light_energy = 0.25
	world_env = env
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var wall := Color(0.45, 0.47, 0.4)
	var dark := Color(0.2, 0.2, 0.22)
	box(Vector3(0, -0.1, -2), Vector3(16, 0.2, 16), Color(0.28, 0.27, 0.25))
	box(Vector3(0, 3.3, -2), Vector3(16, 0.2, 16), dark)
	box(Vector3(-8, 1.6, 0), Vector3(0.2, 3.2, 12), wall)
	box(Vector3(8, 1.6, 0), Vector3(0.2, 3.2, 12), wall)
	# front wall with a door (left) and a black window
	box(Vector3(-6, 1.6, 6), Vector3(4, 3.2, 0.2), wall)
	box(Vector3(3, 1.6, 6), Vector3(10, 3.2, 0.2), wall)
	box(Vector3(-3, 1.3, 6.05), Vector3(2, 2.6, 0.1), Color(0.03, 0.05, 0.09))
	box(Vector3(-3, 2.9, 6), Vector3(2, 0.6, 0.2), wall)
	box(Vector3(2, 1.8, 5.88), Vector3(5, 1.6, 0.03), Color(0.01, 0.02, 0.04), false)
	# back wall with storage doorway, then the storage room
	box(Vector3(-7.5, 1.6, -6), Vector3(1, 3.2, 0.2), wall)
	box(Vector3(1.5, 1.6, -6), Vector3(13, 3.2, 0.2), wall)
	box(Vector3(-8, 1.6, -8), Vector3(0.2, 3.2, 4), dark)
	box(Vector3(-2, 1.6, -8), Vector3(0.2, 3.2, 4), dark)
	box(Vector3(-5, 1.6, -10), Vector3(6, 3.2, 0.2), dark)
	text3d("STAFF ONLY", Vector3(-6, 2.7, -5.88), 56, Color.ORANGE_RED)
	text3d("OPEN 24 HOURS", Vector3(2, 2.85, 5.87), 72, Color(1, 0.3, 0.3), 180)

	# counter, register, monitor, note
	box(Vector3(5, 0.55, 2), Vector3(1, 1.1, 4), Color(0.3, 0.18, 0.1))
	box(Vector3(5, 1.25, 1.8), Vector3(0.5, 0.3, 0.5), Color(0.12, 0.12, 0.12))
	box(Vector3(5.1, 1.4, 3.2), Vector3(0.12, 0.55, 0.8), Color(0.05, 0.05, 0.05))
	box(Vector3(5.17, 1.4, 3.2), Vector3(0.02, 0.45, 0.7), Color(0.2, 0.8, 0.4), false, self, WORLD, 0.6)
	box(Vector3(5, 1.11, 0.5), Vector3(0.3, 0.02, 0.4), Color(0.9, 0.88, 0.75), false)
	box(Vector3(5, 1.09, 2), Vector3(1.1, 0.03, 4.1), Color(0.55, 0.53, 0.5), false)
	total_label = Label3D.new()
	total_label.position = Vector3(5.27, 1.5, 1.8)
	total_label.rotation_degrees.y = 90
	total_label.pixel_size = 0.0025
	total_label.modulate = Color.GREEN
	add_child(total_label)
	total_label.add_to_group("powered")
	add_spot("monitor", Vector3(5.1, 1.4, 3.2), "Watch the security cameras", true)
	add_spot("register", Vector3(5, 1.25, 1.8), "Serve customer")
	add_spot("note", Vector3(5, 1.1, 0.5), "Read the manager's note")

	# aisles
	var i := 0
	for x in [-4.5, -1.5, 1.5]:
		var steel := Color(0.35, 0.37, 0.4)
		box(Vector3(x, 0.9, -1.5), Vector3(0.9, 1.8, 4), steel).visible = false  # collision only
		box(Vector3(x, 0.9, -1.5), Vector3(0.05, 1.8, 4), steel, false)
		for h in [0.28, 0.83, 1.38, 1.8]:
			box(Vector3(x, h, -1.5), Vector3(0.9, 0.035, 4), steel, false)
		for end in [-3.5, 0.5]:
			for side in [-0.43, 0.43]:
				box(Vector3(x + side, 0.9, end), Vector3(0.04, 1.8, 0.04), steel, false)
		for level in 3:
			var color := Color.from_hsv(randf(), 0.65, 0.6)
			for n in 18:
				if n % 6 == 0:
					color = Color.from_hsv(randf(), 0.65, 0.6)
				for side in [-0.34, 0.34]:
					product(["can", "bottle", "chips"][level], Vector3(x + side, 0.3 + 0.55 * level, -3.35 + 0.215 * n), color)
		add_spot("shelf%d" % i, Vector3(x, 1.0, 0.7), "Restock shelf")
		i += 1

	# storage: stock boxes and breaker
	for p in [Vector3(-7.2, 0.35, -9.2), Vector3(-6.4, 0.35, -9.3), Vector3(-7.1, 1.05, -9.2)]:
		box(p, Vector3(0.7, 0.7, 0.7), Color(0.5, 0.35, 0.18))
	add_spot("boxes", Vector3(-6.8, 0.7, -9.1), "Take a stock box")
	box(Vector3(-3, 1.5, -9.82), Vector3(0.8, 1.0, 0.15), Color(0.55, 0.55, 0.6))
	box(Vector3(-3, 1.5, -9.73), Vector3(0.1, 0.3, 0.05), Color.RED, false, self, WORLD, 1.5)
	add_spot("breaker", Vector3(-3, 1.5, -9.7), "Flip the breaker")

	for p in [Vector3(-4, 2.9, 2), Vector3(3, 2.9, 2), Vector3(-2, 2.9, -3), Vector3(-5, 2.9, -8)]:
		var l := OmniLight3D.new()
		l.position = p
		l.omni_range = 8.0
		l.light_energy = 0.9
		l.light_color = Color(0.85, 0.95, 0.8)
		add_child(l)
		lamps.append(l)
		box(p + Vector3(0, 0.27, 0), Vector3(1.2, 0.05, 0.25), Color(0.9, 1, 0.9), false, self, WORLD, 1.0).add_to_group("powered")
	_decorate()
	play("hum", -26)

func poster(text: String, pos: Vector3, turn: float, bg: Color, width := 1.3):
	var back := box(pos, Vector3(width, 0.6, 0.03), bg, false)
	back.rotation_degrees.y = turn
	text3d(text, pos + back.basis.z * 0.03, 34, Color.WHITE, turn)

# origin at the mop head, handle points up
func make_mop(parent: Node) -> Node3D:
	var root := Node3D.new()
	parent.add_child(root)
	lathe([Vector2(0, 0), Vector2(0.022, 0), Vector2(0.022, 1.35), Vector2(0, 1.37)], Vector3.ZERO, Color(0.55, 0.38, 0.2), root, WORLD, 10)
	box(Vector3(0, 0.02, 0), Vector3(0.36, 0.06, 0.09), Color(0.15, 0.25, 0.5), false, root)
	for n in 15:
		var strand := box(Vector3(-0.17 + 0.024 * n, -0.04, randf_range(-0.04, 0.04)), Vector3(0.018, 0.1, 0.018), Color(0.75, 0.73, 0.65), false, root)
		strand.rotation = Vector3(randf_range(-0.4, 0.4), 0, randf_range(-0.3, 0.3))
	return root

func sweep(spill: Node3D):
	var shrink := create_tween()
	shrink.tween_property(spill, "scale", Vector3(0.05, 1, 0.05), 0.75)
	var t := create_tween()
	for x in [-0.15, 0.55, -0.15, 0.3]:
		t.tween_callback(play.bind("swish", -6))
		t.tween_property(held_mop, "position:x", x, 0.19).set_trans(Tween.TRANS_SINE)
	await t.finished

func flat_forward() -> Vector3:
	var f := -cam.global_basis.z
	f.y = 0
	return f.normalized()

# waits for you to turn around, then shows something when you turn back
func behind_you_scare(june: Node3D):
	var front := flat_forward()
	goal("...Look behind you")
	while flat_forward().dot(front) > -0.5:
		await get_tree().process_frame
	june.queue_free()  # she leaves while your back is turned
	play("chime", -6)
	var thing := person(Vector3(1.5, 0, 0.95), Color(0.03, 0.03, 0.03), WORLD, true)
	face(thing, player.position)
	goal("Nothing there. Turn back.")
	var looking := false
	while not looking:
		await get_tree().process_frame
		var to := thing.position - player.position
		to.y = 0
		looking = flat_forward().dot(to.normalized()) > 0.93
	goal("")
	play("sting", 2)
	await wait(0.6)
	var t := create_tween()
	t.tween_property(thing, "position", Vector3(0.6, 0, 0.8), 0.3)
	t.tween_property(thing, "position", Vector3(0.4, 0, -1.5), 0.5)
	t.parallel().tween_property(thing, "scale:y", 0.75, 0.3)
	await t.finished
	thing.queue_free()
	await wait(1.0)

func _decorate():
	var metal := Color(0.6, 0.62, 0.66)
	var wood := Color(0.35, 0.22, 0.12)
	for x in range(-8, 8):  # checkered floor
		for z in range(-6, 6):
			if (x + z) % 2 == 0:
				box(Vector3(x + 0.5, 0.004, z + 0.5), Vector3(1, 0.006, 1), Color(0.5, 0.48, 0.43), false)
	for side in [-7.89, 7.89]:  # red wall stripe
		box(Vector3(side, 2.45, 0), Vector3(0.02, 0.14, 12), Color(0.6, 0.08, 0.06), false)

	# drink coolers along the back wall
	for i in 4:
		var x := 0.7 + 1.55 * i
		box(Vector3(x, 1.2, -5.82), Vector3(1.45, 2.4, 0.15), Color(0.15, 0.17, 0.2))
		for edge in [-0.72, 0.72]:
			box(Vector3(x + edge, 1.2, -5.55), Vector3(0.06, 2.4, 0.5), metal)
		box(Vector3(x, 2.45, -5.55), Vector3(1.5, 0.18, 0.5), Color(0.1, 0.3, 0.6), false)
		box(Vector3(x, 2.3, -5.5), Vector3(1.35, 0.04, 0.1), Color(0.6, 0.85, 1), false, self, WORLD, 1.2).add_to_group("powered")
		for h in [0.3, 0.95, 1.6]:
			box(Vector3(x, h, -5.55), Vector3(1.4, 0.03, 0.4), metal, false)
			var color := Color.from_hsv(randf(), 0.7, 0.7)
			for n in 7:
				product("bottle", Vector3(x - 0.57 + 0.19 * n, h + 0.02, -5.5), color)
	poster("ICE COLD DRINKS", Vector3(3, 2.85, -5.87), 0, Color(0.05, 0.2, 0.5), 2.4)

	# coffee station
	box(Vector3(7.55, 0.5, -2.2), Vector3(0.7, 1.0, 2.4), wood)
	for z in [-3.0, -2.4]:
		box(Vector3(7.6, 1.27, z), Vector3(0.45, 0.55, 0.4), Color(0.08, 0.08, 0.09), false)
		lathe([Vector2(0, 0), Vector2(0.09, 0.01), Vector2(0.11, 0.12), Vector2(0.06, 0.2)], Vector3(7.3, 1.0, z), Color(0.2, 0.08, 0.03))
	for n in 5:
		lathe([Vector2(0, 0), Vector2(0.035, 0), Vector2(0.05, 0.13)], Vector3(7.4, 1.0, -1.9 + 0.13 * n), Color.WHITE)
	poster("FRESH COFFEE €1", Vector3(7.87, 1.9, -2.2), -90, Color(0.3, 0.15, 0.05), 1.8)

	# magazine rack and ice freezer
	box(Vector3(-7.75, 0.8, 2.5), Vector3(0.25, 1.6, 2.4), wood)
	for row in 3:
		for n in 6:
			box(Vector3(-7.6, 0.4 + 0.5 * row, 1.5 + 0.4 * n), Vector3(0.04, 0.4, 0.3), Color.from_hsv(randf(), 0.5, 0.8), false)
	box(Vector3(-7.4, 0.5, -3.6), Vector3(1.0, 1.0, 1.8), Color(0.85, 0.88, 0.9))
	box(Vector3(-7.4, 1.02, -3.6), Vector3(0.85, 0.04, 1.6), Color(0.35, 0.6, 0.75), false)
	poster("ICE CREAM", Vector3(-7.87, 1.7, -3.6), 90, Color(0.1, 0.45, 0.6))

	poster("MISSING\nnight clerk, 23", Vector3(-7.87, 1.8, -0.3), 90, Color(0.3, 0.27, 0.2))
	poster("LOTTO\nJACKPOT €9M", Vector3(7.87, 1.9, 1.0), -90, Color(0.1, 0.4, 0.15))
	poster("SMILE! YOU'RE\nON CAMERA", Vector3(6.3, 2.2, 5.87), 180, Color(0.55, 0.1, 0.1))

	# small things: clock, doormat, bin, plant, wet floor sign, gum, tip jar
	var clock := lathe([Vector2(0, 0), Vector2(0.28, 0), Vector2(0.28, 0.05), Vector2(0, 0.05)], Vector3(-3, 2.7, -5.9), Color.WHITE)
	clock.rotation.x = PI / 2
	box(Vector3(-3, 2.77, -5.83), Vector3(0.025, 0.17, 0.01), Color.BLACK, false)
	box(Vector3(-2.94, 2.7, -5.83), Vector3(0.14, 0.025, 0.01), Color.BLACK, false)
	box(Vector3(-3, 0.015, 5.3), Vector3(1.7, 0.015, 0.9), Color(0.2, 0.05, 0.05), false)
	lathe([Vector2(0, 0), Vector2(0.25, 0), Vector2(0.32, 0.8), Vector2(0.27, 0.8)], Vector3(-5, 0, 5.4), Color(0.2, 0.25, 0.22))
	lathe([Vector2(0, 0), Vector2(0.2, 0), Vector2(0.28, 0.45), Vector2(0, 0.45)], Vector3(7.4, 0, 5.3), Color(0.5, 0.22, 0.12))
	for n in 14:
		ball(Vector3(7.4 + randf_range(-0.2, 0.2), randf_range(0.6, 1.3), 5.3 + randf_range(-0.2, 0.2)), Vector3(0.28, 0.12, 0.2), Color(0.1, 0.32, 0.1), self)
	lathe([Vector2(0.22, 0), Vector2(0.03, 0.65), Vector2(0, 0.66)], Vector3(-6, 0, 0.5), Color(0.95, 0.75, 0.05), self, WORLD, 4)
	for n in 5:
		box(Vector3(4.65, 1.14, 3.6 + 0.07 * n), Vector3(0.14, 0.06, 0.05), Color.from_hsv(n / 5.0, 0.7, 0.8), false)
	lathe([Vector2(0, 0), Vector2(0.08, 0), Vector2(0.08, 0.18), Vector2(0.065, 0.2)], Vector3(5.1, 1.11, 1.25), Color(0.55, 0.7, 0.75))

	# storage room
	for h in [0.6, 1.3, 2.0]:
		box(Vector3(-7.6, h, -7.5), Vector3(0.6, 0.05, 1.8), metal, false)
		for n in 3:
			box(Vector3(-7.6, h + 0.22, -8.1 + 0.6 * n), Vector3(0.45, 0.4, 0.45), wood.lightened(randf() * 0.3), false)
	lathe([Vector2(0, 0), Vector2(0.2, 0), Vector2(0.25, 0.4), Vector2(0.22, 0.4)], Vector3(-2.4, 0, -7), Color(0.9, 0.7, 0.05))
	world_mop = make_mop(self)
	world_mop.position = Vector3(-2.75, 0.06, -6.7)
	world_mop.rotation.z = -0.22
	add_spot("mop", Vector3(-2.55, 0.9, -6.7), "Pick up the mop")

func set_power(on: bool):
	for l in lamps:
		l.visible = on
	world_env.ambient_light_energy = 0.25 if on else 0.0
	get_tree().call_group("powered", "set_visible", on)

func flicker(times := 6):
	for n in times:
		set_power(n % 2 == 1)
		await wait(randf_range(0.05, 0.18))
	set_power(true)

func person(pos: Vector3, shirt: Color, layer := WORLD, pale := false) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	add_child(root)
	var skin := Color(0.82, 0.82, 0.78) if pale else Color(0.72, 0.5, 0.4)
	var pants := shirt.darkened(0.6) if pale else Color(0.13, 0.17, 0.28)
	var torso := lathe([Vector2(0, 0.84), Vector2(0.17, 0.87), Vector2(0.155, 1.05), Vector2(0.21, 1.32), Vector2(0.19, 1.45), Vector2(0.07, 1.52), Vector2(0, 1.52)], Vector3.ZERO, shirt, root, layer)
	torso.scale = Vector3(1.15, 1, 0.7)
	lathe([Vector2(0.06, 1.48), Vector2(0.052, 1.62)], Vector3.ZERO, skin, root, layer)
	ball(Vector3(0, 1.71, 0), Vector3(0.23, 0.3 if not pale else 0.37, 0.24), skin, root, layer)
	ball(Vector3(0, 1.695, 0.12), Vector3(0.038, 0.065, 0.05), skin, root, layer)  # nose
	ball(Vector3(0, 1.635, 0.108), Vector3(0.07, 0.018 if not pale else 0.06, 0.02), Color(0.25, 0.05, 0.05), root, layer)
	for side in [-1, 1]:
		ball(Vector3(0.115 * side, 1.71, 0), Vector3(0.03, 0.07, 0.045), skin, root, layer)  # ear
		ball(Vector3(0.043 * side, 1.735, 0.108), Vector3(0.04, 0.025, 0.02), Color.BLACK if pale else Color.WHITE, root, layer)
		ball(Vector3(0.043 * side, 1.735, 0.119), Vector3(0.013, 0.013, 0.008), Color.WHITE if pale else Color.BLACK, root, layer, 3.0 if pale else 0.0)
	if not pale:
		ball(Vector3(0, 1.79, -0.025), Vector3(0.255, 0.18, 0.26), Color(0.12, 0.07, 0.04), root, layer)  # hair
	var limbs := []
	var reach := 0.85 if pale else 0.62
	for side in [-1, 1]:  # legs, then arms
		var leg := Node3D.new()
		leg.position = Vector3(0.095 * side, 0.9, 0)
		root.add_child(leg)
		lathe([Vector2(0, -0.84), Vector2(0.055, -0.83), Vector2(0.065, -0.45), Vector2(0.095, 0), Vector2(0, 0.04)], Vector3.ZERO, pants, leg, layer)
		ball(Vector3(0, -0.85, 0.05), Vector3(0.13, 0.1, 0.27), Color(0.05, 0.04, 0.04), leg, layer)
		limbs.append(leg)
	for side in [-1, 1]:
		var arm := Node3D.new()
		arm.position = Vector3(0.265 * side, 1.4, 0)
		arm.rotation.z = 0.09 * side
		root.add_child(arm)
		lathe([Vector2(0, -reach), Vector2(0.034, -reach), Vector2(0.048, -reach * 0.5), Vector2(0.07, 0), Vector2(0, 0.06)], Vector3.ZERO, shirt, arm, layer)
		var hand := ball(Vector3(0, -reach - 0.04, 0), Vector3(0.07, 0.12, 0.05), skin, arm, layer)
		if side == 1:
			root.set_meta("hand", arm)
			root.set_meta("reach", reach)
		if pale:
			for f in 3:
				ball(hand.position + Vector3(0.02 * (f - 1), -0.1, 0), Vector3(0.014, 0.13, 0.014), skin, arm, layer)
		limbs.append(arm)
	root.set_meta("limbs", limbs)
	for part in root.find_children("*", "MeshInstance3D", true, false):
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root

func swing(node: Node3D, a: float):
	var limbs: Array = node.get_meta("limbs")
	limbs[0].rotation.x = a
	limbs[1].rotation.x = -a
	limbs[2].rotation.x = -a * 0.6
	limbs[3].rotation.x = a * 0.6

func face(node: Node3D, target: Vector3):
	var d := target - node.position
	node.rotation.y = atan2(d.x, d.z)

func walk(node: Node3D, target: Vector3, time: float):
	face(node, target)
	var t := create_tween()
	t.tween_property(node, "position", target, time)
	t.parallel().tween_method(func(v: float): swing(node, sin(v) * 0.45), 0.0, roundf(time * 2.0) * PI, time)
	await t.finished

# ---------------- PLAYER / UI ----------------
func _build_player():
	player = CharacterBody3D.new()
	player.position = Vector3(6.5, 0.05, 2)
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.7
	shape.shape = cap
	shape.position.y = 0.85
	player.add_child(shape)
	cam = Camera3D.new()
	cam.position.y = 1.6
	cam.fov = 75
	cam.cull_mask = WORLD | EYES_ONLY
	player.add_child(cam)
	flashlight = SpotLight3D.new()
	flashlight.spot_range = 14
	flashlight.spot_angle = 28
	flashlight.light_energy = 2.0
	flashlight.shadow_enabled = true
	cam.add_child(flashlight)
	held_box = box(Vector3(0.35, -0.4, -0.7), Vector3(0.35, 0.3, 0.35), Color(0.5, 0.35, 0.18), false, cam)
	held_box.visible = false
	held_mop = make_mop(cam)
	held_mop.position = Vector3(0.3, -1.1, -1.1)
	held_mop.rotation.x = 0.7
	held_mop.visible = false
	add_child(player)
	player.rotation.y = PI / 2  # face the counter
	cam.current = true

func label(size: int, preset: int, color := Color.WHITE) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ui.add_child(l)
	l.set_anchors_preset(preset)
	return l

func place(l: Control, top: float, bottom: float):
	l.anchor_left = 0.1
	l.anchor_right = 0.9
	l.anchor_top = top
	l.anchor_bottom = bottom
	l.offset_left = 0
	l.offset_right = 0
	l.offset_top = 0
	l.offset_bottom = 0

func _build_ui():
	ui = CanvasLayer.new()
	add_child(ui)
	cctv_screen = TextureRect.new()
	cctv_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cctv_screen.visible = false
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
uniform float glitch = 0.0;
void fragment() {
	float tear = fract(sin(floor(UV.y * 30.0) + floor(TIME * 30.0) * 7.0) * 43758.5453) - 0.5;
	vec3 c = texture(TEXTURE, UV + vec2(tear * glitch * 0.25, 0.0)).rgb;
	float g = dot(c, vec3(0.3, 0.6, 0.1)) * 1.3;
	float n = fract(sin(dot(UV * (TIME + 1.0), vec2(12.9898, 78.233))) * 43758.5453);
	float line = 0.85 + 0.15 * sin(UV.y * 900.0);
	COLOR = vec4(vec3(0.7, 1.0, 0.75) * (g * line + (n - 0.5) * 0.12), 1.0);
}"""
	var sm := ShaderMaterial.new()
	sm.shader = shader
	cctv_screen.material = sm
	ui.add_child(cctv_screen)
	cctv_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cctv_label = label(24, Control.PRESET_TOP_LEFT)
	place(cctv_label, 0.86, 0.96)
	cctv_label.visible = false
	objective_label = label(22, Control.PRESET_TOP_LEFT, Color(1, 0.85, 0.4))
	place(objective_label, 0.02, 0.1)
	prompt_label = label(20, Control.PRESET_TOP_LEFT)
	place(prompt_label, 0.56, 0.64)
	dialog_label = label(26, Control.PRESET_TOP_LEFT)
	place(dialog_label, 0.68, 0.92)
	var dot := label(20, Control.PRESET_TOP_LEFT)
	dot.text = "·"
	place(dot, 0.47, 0.53)
	fade = ColorRect.new()
	fade.color = Color(0, 0, 0, 0)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(fade)
	fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	end_label = label(34, Control.PRESET_TOP_LEFT)
	place(end_label, 0.1, 0.9)

func _build_cctv():
	cctv_view = SubViewport.new()
	cctv_view.size = Vector2i(960, 540)
	cctv_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	cctv_view.msaa_3d = Viewport.MSAA_4X
	add_child(cctv_view)
	cctv_cam = Camera3D.new()
	cctv_cam.fov = 80
	cctv_cam.cull_mask = WORLD | CAM_ONLY
	var env := Environment.new()  # night vision: brighter than your eyes
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.55
	cctv_cam.environment = env
	cctv_view.add_child(cctv_cam)
	cctv_cam.current = true
	cctv_screen.texture = cctv_view.get_texture()

func show_cam(i: int):
	cam_index = posmod(i, cams.size())
	cctv_cam.look_at_from_position(cams[cam_index][1], cams[cam_index][2])
	cctv_label.text = cams[cam_index][0] + "     [A/D] switch   [E] close"
	play("blip", -12)
	cctv_changed.emit()

func set_cctv(open: bool):
	cctv_open = open
	cctv_screen.visible = open
	cctv_label.visible = open
	cctv_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if open else SubViewport.UPDATE_DISABLED
	if open:
		show_cam(0)
	else:
		cctv_changed.emit()

# ---------------- INPUT / LOOP ----------------
func _unhandled_input(event):
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not over and not cctv_open:
		player.rotate_y(-event.relative.x * 0.0025 * Settings.data.sensitivity)
		cam.rotation.x = clampf(cam.rotation.x - event.relative.y * 0.0025 * Settings.data.sensitivity, -1.4, 1.4)
	if event is InputEventMouseButton and event.pressed and not over:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var k: int = event.physical_keycode
	if k == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif over:
		if k == KEY_R:
			get_tree().reload_current_scene()
	elif cctv_open:
		if k == KEY_A: show_cam(cam_index - 1)
		elif k == KEY_D: show_cam(cam_index + 1)
		elif k == KEY_E: set_cctv(false)
	elif k == KEY_F:
		flashlight.visible = not flashlight.visible
		play("blip", -10)
	elif talking:
		if k == KEY_E or k == KEY_SPACE:
			advanced.emit()
	elif choosing and (k == KEY_1 or k == KEY_2):
		choosing = false
		chose.emit(1 if k == KEY_1 else 2)
	elif k == KEY_E and focus != "":
		play("blip", -14)
		if focus == "monitor":
			set_cctv(true)
		else:
			used.emit(focus)

func _physics_process(delta):
	var dir := Vector3.ZERO
	if not (over or cctv_open or talking):
		var x := float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
		var z := float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
		dir = (player.basis * Vector3(x, 0, z)).normalized()
	var speed := 4.2 if Input.is_physical_key_pressed(KEY_SHIFT) else 2.8
	player.velocity = dir * speed
	player.move_and_slide()
	player.position.y = 0.05
	if dir != Vector3.ZERO:
		step_time -= delta * speed
		if step_time <= 0:
			step_time = 1.6
			play("step", -16)
	_update_focus()
	if chasing and not over:
		var d := player.position - chaser.position
		d.y = 0
		face(chaser, player.position)
		chaser.position += d.normalized() * 1.9 * delta
		swing(chaser, sin(Time.get_ticks_msec() * 0.006) * 0.5)
		var limbs: Array = chaser.get_meta("limbs")
		limbs[2].rotation.x = -1.4  # arms reaching for you
		limbs[3].rotation.x = -1.4
		beat_time -= delta
		if beat_time <= 0:
			beat_time = clampf(d.length() * 0.12, 0.25, 1.1)
			play("beat", 0)
		if d.length() < 0.7:
			ending("YOU SERVED YOURSELF UP\n\nThe day shift finds the store spotless.\nThere is a new customer waiting outside. He looks like you.")

func _update_focus():
	focus = ""
	prompt_label.text = ""
	if over or cctv_open or talking:
		return
	var forward := -cam.global_basis.z
	var best := 0.8
	for id in spots:
		var s: Dictionary = spots[id]
		var to: Vector3 = s.pos - cam.global_position
		var flat := Vector2(to.x, to.z)
		if not s.on or flat.length() > 2.3:
			continue
		var score := forward.dot(to.normalized())
		if score > best:
			best = score
			focus = id
	if focus != "":
		prompt_label.text = "[E] " + spots[focus].text

# ---------------- STORY HELPERS ----------------
func wait(t: float):
	await get_tree().create_timer(t).timeout

func say(lines: Array):
	talking = true
	for line in lines:
		dialog_label.text = line + "\n[E]"
		await advanced
	dialog_label.text = ""
	talking = false

func goal(text: String):
	objective_label.text = text

func wait_any(ids: Array) -> String:
	for id in ids:
		spots[id].on = true
	while true:
		var got = await used
		if got in ids:
			for id in ids:
				spots[id].on = false
			return got
	return ""

# the thing vanishes moments after you see it on the right camera
func watch(target: int, thing: Node3D):
	var seen := 0.0
	while seen < 0.45:
		await get_tree().process_frame
		if cctv_open and cam_index == target:
			seen += get_process_delta_time()
	thing.queue_free()
	play("sting", 3)
	var sm: ShaderMaterial = cctv_screen.material
	sm.set_shader_parameter("glitch", 1.0)
	await wait(0.25)
	sm.set_shader_parameter("glitch", 0.0)
	while cctv_open:
		await get_tree().process_frame

# walks in, takes goods off the shelves, puts them on the counter
func customer(shirt: Color, goods: Array, layer := WORLD, pale := false) -> Dictionary:
	play("chime")
	var c := person(Vector3(-3, 0, 5.4), shirt, layer, pale)
	var arm: Node3D = c.get_meta("hand")
	var reach: float = c.get_meta("reach")
	var held := []
	var here := c.position
	for g in goods:
		var at: Vector3 = g.at
		var aisle := at.x + (0.65 if g.side > 0 else -0.65)
		var item := product(g.kind, at, g.color, self, layer)
		for point in [Vector3(aisle, 0, 1.5), Vector3(aisle, 0, at.z)]:
			await walk(c, point, maxf(here.distance_to(point) / 2.2, 0.2))
			here = point
		face(c, Vector3(at.x, 0, at.z))
		var t := create_tween()
		t.tween_property(arm, "rotation:x", -1.3, 0.4)
		await t.finished
		item.reparent(arm, false)
		item.position = Vector3(0, -reach - 0.1, 0.06 + 0.07 * held.size())
		held.append({"node": item, "name": g.name, "price": g.price})
		play("blip", -14)
		await wait(0.3)
		var back := Vector3(aisle, 0, 1.5)
		await walk(c, back, maxf(here.distance_to(back) / 2.2, 0.2))
		here = back
	await walk(c, Vector3(3.7, 0, 3.5), here.distance_to(Vector3(3.7, 0, 3.5)) / 2.2)
	await walk(c, Vector3(4.0, 0, 1.8), 1.0)
	face(c, Vector3(6, 0, 1.8))
	var slots := [1.15, 2.35, 2.65]
	for j in held.size():
		var item: Node3D = held[j].node
		item.reparent(self, false)
		item.position = Vector3(4.75, 1.11, slots[j])
		item.rotation = Vector3.ZERO
		play("step", -10)
		await wait(0.3)
	return {"body": c, "items": held}

func checkout(items: Array):
	var ids := []
	for j in items.size():
		var id := "item%d" % j
		add_spot(id, items[j].node.position + Vector3(0, 0.1, 0), "Scan %s  (€%.2f)" % [items[j].name, items[j].price])
		ids.append(id)
	var total := 0.0
	total_label.text = "TOTAL €0.00"
	while not ids.is_empty():
		goal("Scan the items (%d left)" % ids.size())
		var got := await wait_any(ids.duplicate())
		ids.erase(got)
		var entry: Dictionary = items[int(got.trim_prefix("item"))]
		total += entry.price
		total_label.text = "TOTAL €%.2f" % total
		play("scan", -6)
		entry.node.queue_free()
	goal("Take the payment at the register")
	spots.register.text = "Take payment"
	await wait_any(["register"])
	total_label.text = ""

func goods(kind: String, label_text: String, price: float, x: float, side: int, z: float, color: Color) -> Dictionary:
	var h: float = {"can": 0.3, "bottle": 0.85, "chips": 1.4, "pack": 1.4}[kind]
	return {"kind": kind, "name": label_text, "price": price, "side": side, "color": color,
		"at": Vector3(x + 0.43 * side, h, z)}

func leave(c: Node3D):
	await walk(c, Vector3(3.7, 0, 3.5), 1.0)
	await walk(c, Vector3(-3, 0, 5.4), 3.5)
	play("chime")
	c.queue_free()

# ---------------- THE NIGHT ----------------
func _story():
	await say(["11:52 PM. Route 9. The nearest town is forty miles away.",
		"Your shift: clean, restock, serve customers, watch the cameras.",
		"WASD move · Shift run · Mouse look · E interact · F flashlight"])
	goal("Read the manager's note on the counter")
	await wait_any(["note"])
	await say(["\"Welcome aboard. Three rules.\"",
		"\"1. Finish your chores. It notices a messy store.\"",
		"\"2. Check the cameras when something feels wrong.\"",
		"\"3. NEVER serve a customer who does not show up on camera.\""])

	goal("12:10 AM - A customer is coming")
	var dale := await customer(Color(0.2, 0.3, 0.6), [
		goods("can", "cold coffee", 2.49, -1.5, -1, -1.0, Color(0.35, 0.2, 0.1)),
		goods("chips", "potato chips", 1.99, -1.5, -1, -2.4, Color(0.9, 0.7, 0.1))])
	await checkout(dale.items)
	await say(["DALE: Coffee and a pack of gum. You're the new one, huh?",
		"DALE: Last kid didn't finish the week. Real quiet, after a while.",
		"DALE: Lock up if the bell rings and nobody's there."])
	await leave(dale.body)

	for n in 3:
		goal("1:00 AM - Restock the shelves (%d/3). Get a box from storage" % n)
		await wait_any(["boxes"])
		held_box.visible = true
		goal("Stock the end of an aisle shelf (%d/3)" % n)
		var shelves := []
		for i in 3:
			var id := "shelf%d" % i
			if not spots[id].has("done"):
				shelves.append(id)
		var got := await wait_any(shelves)
		spots[got]["done"] = true
		held_box.visible = false
		var sp: Vector3 = spots[got].pos
		box(Vector3(sp.x, 0.83, 0.6), Vector3(0.8, 0.035, 0.2), Color(0.35, 0.37, 0.4), false)
		for j in 4:
			product("can", Vector3(sp.x - 0.27 + 0.18 * j, 0.85, 0.61), Color(0.75, 0.12, 0.1))
		if n == 1:
			play("chime")
			await say(["The door chimes. Nobody is there."])

	var spill_pos := [Vector3(-3, 0.02, 2.5), Vector3(0, 0.02, -4.5), Vector3(-6, 0.02, -2)]
	var spill_nodes := {}
	var left := []
	for i in 3:
		var id := "spill%d" % i
		var disc := CylinderMesh.new()
		disc.top_radius = 0.5
		disc.bottom_radius = 0.5
		disc.height = 0.02
		spill_nodes[id] = mesh(disc, spill_pos[i], Color(0.12, 0.07, 0.02) if i < 2 else Color(0.25, 0.01, 0.01))
		add_spot(id, spill_pos[i], "Sweep it up")
		left.append(id)
	goal("2:00 AM - Something spilled. Get the mop from the storage room")
	await wait_any(["mop"])
	world_mop.visible = false
	held_mop.visible = true
	while not left.is_empty():
		goal("2:00 AM - Mop the spills (%d left)" % left.size())
		var got := await wait_any(left.duplicate())
		left.erase(got)
		await sweep(spill_nodes[got])
		spill_nodes[got].queue_free()
		if got == "spill2":
			await say(["That one wasn't coffee.", "It was still warm."])

	held_mop.visible = false
	world_mop.visible = true

	var ghost := person(Vector3(-3, 0, -4.4), Color(0.03, 0.03, 0.03), CAM_ONLY, true)
	face(ghost, cams[1][1])
	await flicker()
	goal("2:40 AM - Something feels wrong. Check CAM 2 on the monitor")
	await watch(1, ghost)
	await say(["He was right there. Looking into the camera. Then he wasn't.",
		"The aisle is empty. Where did he go?"])

	goal("3:00 AM - Another customer. Serve her")
	var june := await customer(Color(0.6, 0.15, 0.2), [
		goods("bottle", "water", 1.29, 1.5, -1, -0.8, Color(0.3, 0.6, 0.9)),
		goods("can", "soup", 3.10, 1.5, -1, -2.0, Color(0.8, 0.15, 0.1)),
		goods("chips", "pretzels", 2.20, -1.5, 1, -2.8, Color(0.2, 0.5, 0.25))])
	await checkout(june.items)
	await say(["JUNE: And the gas. Pump two.",
		"JUNE: Your friend doesn't want to ring me up?",
		"YOU: ...I'm working alone.",
		"JUNE: Then who's that standing behind you?"])
	await behind_you_scare(june.body)

	await flicker(10)
	set_power(false)
	flashlight.visible = false
	play("sting", 0)
	var drone := play("drone", -10)
	ghost = person(Vector3(-4.2, 0, -9), Color(0.03, 0.03, 0.03), CAM_ONLY, true)
	face(ghost, cams[2][1])
	goal("3:33 AM - Power's out. The cameras run on battery. Check CAM 3")
	await watch(2, ghost)
	await say(["He was in the storage room. Right next to the breaker.", "You have to go in there."])
	goal("Turn the power back on  [F] flashlight")
	await wait_any(["breaker"])
	set_power(true)
	drone.queue_free()
	play("sting", -4)
	await say(["The lights come back. Behind you, wet footprints lead to the front."])

	goal("3:50 AM - The last customer is here")
	var order := await customer(Color(0.55, 0.55, 0.55), [
		goods("pack", "your brand", 6.66, -1.5, -1, -1.6, Color(0.5, 0.02, 0.02))], EYES_ONLY, true)
	var last: Node3D = order.body
	await say(["CUSTOMER: One pack of cigarettes.",
		"CUSTOMER: You know my brand. It's yours.",
		"CUSTOMER: Scan it, and you can go home."])
	goal("Decide: [1] Scan it   [2] Refuse.   (Remember the rules.)")
	choosing = true
	var pick = await chose
	if pick == 1:
		set_power(false)
		play("sting", 2)
		ending("SHIFT OVER\n\nHe takes the change. Then he takes your name tag.\nYou watch him work the counter from inside camera one.")
		return
	await say(["YOU: We're closed.", "CUSTOMER: ...You're open twenty-four hours."])
	set_power(false)
	flashlight.visible = false
	play("sting", 4)
	play("drone", -6)
	chaser = last
	goal("RUN. [F] flashlight. Get to the breaker in the storage room!")
	spots.breaker.on = true
	await wait(1.2)
	chasing = true
	var flipped := ""
	while flipped != "breaker":
		flipped = await used
	chasing = false
	set_power(true)
	last.queue_free()
	await say(["Silence. The clock reads 6:00 AM.", "The sun is coming up over Route 9."])
	ending("YOU SURVIVED THE NIGHT\n\nThe day manager counts the register.\n\"Good work. Same time tonight?\"\n\nThe bell chimes. Nobody is there.")

func ending(text: String):
	over = true
	chasing = false
	talking = false
	dialog_label.text = ""
	objective_label.text = ""
	prompt_label.text = ""
	if cctv_open:
		set_cctv(false)
	var t := create_tween()
	t.tween_property(fade, "color:a", 1.0, 1.5)
	await t.finished
	end_label.text = text
	place(end_label, 0.05, 0.6)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var buttons := VBoxContainer.new()
	ui.add_child(buttons)
	place(buttons, 0.64, 0.95)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	for b in [Settings.button("Play Again", func(): get_tree().reload_current_scene(), buttons),
			Settings.button("Back to Main Menu", func(): get_tree().change_scene_to_file("res://menu.tscn"), buttons),
			Settings.button("Quit to Desktop", func(): get_tree().quit(), buttons)]:
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
