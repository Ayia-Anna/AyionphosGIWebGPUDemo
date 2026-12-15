extends Node3D

var env: Environment
var cam: Camera3D
var sun: DirectionalLight3D
var gi_volume: AyionphosGIVolume
var floating_orb: MeshInstance3D
var orb_angle: float = 0.0
var animate_orb: bool = true

# UI references
var toggle_btn: Button
var mode_btn: Button
var orb_btn: Button
var status_label: Label
var fps_label: Label
var taa_check: CheckBox
var glow_check: CheckBox
var scale_select: OptionButton
var sun_label: Label

# Camera orbit/free control state
var cam_target_pos: Vector3 = Vector3(2.8, 2.05, 3.65)
var cam_target_look: Vector3 = Vector3(-0.7, 1.45, -1.6)
var cam_pos: Vector3 = Vector3(2.8, 2.05, 3.65)
var cam_yaw: float = 0.0
var cam_pitch: float = 0.0
var is_dragging: bool = false
var is_transitioning: bool = false
var transition_t: float = 1.0
var start_pos: Vector3
var start_yaw: float
var start_pitch: float
var goal_pos: Vector3
var goal_yaw: float
var goal_pitch: float

var gi_enabled: bool = true
var use_baked_mode: bool = true
var baked_data_loaded: bool = false
var is_web: bool = false

const VIEWPOINTS = [
	{
		"name": "1. Gallery Overview",
		"pos": Vector3(3.15, 2.10, 3.85),
		"look": Vector3(-0.75, 1.40, -1.55),
	},
	{
		"name": "2. HDR Emissive Alcoves",
		"pos": Vector3(1.10, 1.75, 1.50),
		"look": Vector3(-1.40, 1.55, -3.90),
	},
	{
		"name": "3. Mirrors & Metals",
		"pos": Vector3(-1.60, 1.45, 2.55),
		"look": Vector3(1.35, 1.15, -0.55),
	},
	{
		"name": "4. Sunlit Bounce",
		"pos": Vector3(4.10, 1.85, -1.75),
		"look": Vector3(-3.20, 1.45, 0.25),
	},
]

func _ready() -> void:
	is_web = OS.has_feature("web")
	get_viewport().use_taa = true

	_detect_initial_gi_from_url()
	_build_environment()
	_build_gallery_scene()
	_setup_gi_volume()
	_setup_camera()
	_build_ui()
	_apply_gi_state(gi_enabled, true)

	# Allow headless CLI baking via --bake-gi flag or desktop preview capture via --preview-shots
	if "--bake-gi" in OS.get_cmdline_user_args():
		call_deferred("_run_cli_bake")
	elif "--preview-shots" in OS.get_cmdline_user_args():
		call_deferred("_run_preview_shots")

func _run_preview_shots() -> void:
	animate_orb = false
	_apply_gi_state(true, false)
	for i in range(45):
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png("res://preview_gi_on.png")
	_apply_gi_state(false, false)
	for i in range(8):
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png("res://preview_gi_off.png")
	_apply_gi_state(true, false)
	_jump_to_viewpoint(2, false)
	for i in range(45):
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png("res://preview_metals_on.png")
	print("PREVIEW_SHOTS_DONE")
	get_tree().quit()

func _run_cli_bake() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if gi_volume:
		var t0 = Time.get_ticks_msec()
		gi_volume.bake(get_node("GalleryGeometry"))
		var dt = Time.get_ticks_msec() - t0
		if gi_volume.data != null:
			var err = ResourceSaver.save(gi_volume.data, "res://gallery_gi_data.res")
			print("DEMO_BAKE_DONE ms=", dt, " err=", err, " grid=", gi_volume.data.get_grid_size(), " bricks=", gi_volume.data.get_brick_grid_size())
		else:
			print("DEMO_BAKE_FAILED: data is null")
	get_tree().quit()

func _detect_initial_gi_from_url() -> void:
	gi_enabled = true
	if is_web:
		var init_flag = JavaScriptBridge.eval("typeof window.__AYIONPHOS_INITIAL_GI__ === 'boolean' ? (window.__AYIONPHOS_INITIAL_GI__ ? 'on' : 'off') : ''")
		if str(init_flag) == "off":
			gi_enabled = false
			return
		elif str(init_flag) == "on":
			gi_enabled = true
			return
		var path_str = str(JavaScriptBridge.eval("window.location.pathname || ''")).to_lower()
		if path_str.contains("/gi-off"):
			gi_enabled = false
		elif path_str.contains("/gi-on"):
			gi_enabled = true

func _sync_url_path(p_enabled: bool) -> void:
	if not is_web:
		return
	var target_seg = "gi-on" if p_enabled else "gi-off"
	var js = """
	(function() {
		try {
			var p = window.location.pathname;
			var base = p.replace(/\\/gi-(on|off)\\/?$/, '/').replace(/\\/index\\.html$/, '/');
			if (!base.endsWith('/')) base += '/';
			var next = base + '%s/';
			if (p !== next) {
				window.history.replaceState(null, '', next + window.location.search + window.location.hash);
			}
		} catch (e) {}
	})();
	""" % target_seg
	JavaScriptBridge.eval(js)

func _build_environment() -> void:
	var we = WorldEnvironment.new()
	env = Environment.new()

	# Sky visible through tall windows and traced by AyionphosGI,
	# but ZERO default global ambient or reflection fallback so GI OFF is pitch-black outside direct light!
	env.background_mode = Environment.BG_SKY
	var sky = Sky.new()
	var sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.50, 0.88)
	sky_mat.sky_horizon_color = Color(0.74, 0.82, 0.94)
	sky_mat.ground_bottom_color = Color(0.16, 0.14, 0.12)
	sky_mat.ground_horizon_color = Color(0.55, 0.52, 0.48)
	sky_mat.sun_angle_max = 18.0
	sky_mat.sun_curve = 0.08
	sky.sky_material = sky_mat
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.08
	env.glow_bloom = 0.02
	env.glow_hdr_threshold = 3.5

	env.ayionphos_gi_enabled = gi_enabled
	env.ayionphos_gi_mode = Environment.AYIONPHOS_GI_MODE_SEMI_BAKED
	env.ayionphos_gi_energy = 1.55
	env.ayionphos_gi_bounce_feedback = 0.72
	env.ayionphos_gi_short_range_ao_strength = 0.80
	env.ayionphos_gi_short_range_gi_strength = 0.55
	env.ayionphos_gi_max_trace_distance = 24.0
	env.ayionphos_gi_sky_leaking = 0.0
	env.ayionphos_gi_max_roughness_glossy = 0.48
	env.ayionphos_gi_use_radiance_cache = true

	we.environment = env
	add_child(we)

	# Strong directional sunlight streaming deeply into the gallery through the tall left windows
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-16.5, -62.0, 0.0)
	sun.light_color = Color(1.0, 0.93, 0.80)
	sun.light_energy = 9.5
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 0.8
	sun.directional_shadow_max_distance = 35.0
	add_child(sun)

func _make_mat(albedo: Color, rough: float, metal: float = 0.0, emit: Color = Color(0, 0, 0), emit_energy: float = 0.0) -> StandardMaterial3D:
	var m = StandardMaterial3D.new()
	m.albedo_color = albedo
	m.roughness = rough
	m.metallic = metal
	if emit_energy > 0.0:
		m.emission_enabled = true
		m.emission = emit
		m.emission_energy_multiplier = emit_energy
	return m

func _add_box(parent: Node3D, sz: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var bm = BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi

func _add_sphere(parent: Node3D, radius: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var sm = SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 48
	sm.rings = 24
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi

func _add_cylinder(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var cm = CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 32
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi

func _build_gallery_scene() -> void:
	var static_root = Node3D.new()
	static_root.name = "GalleryGeometry"
	add_child(static_root)

	# Architectural materials
	var mat_plaster = _make_mat(Color(0.86, 0.84, 0.81), 0.86)
	var mat_ceiling = _make_mat(Color(0.88, 0.86, 0.82), 0.88)
	var mat_beam = _make_mat(Color(0.42, 0.30, 0.22), 0.70)
	var mat_floor_stone = _make_mat(Color(0.62, 0.59, 0.55), 0.34, 0.06)
	var mat_floor_glossy = _make_mat(Color(0.32, 0.34, 0.38), 0.08, 0.22)
	var mat_terracotta = _make_mat(Color(0.86, 0.30, 0.16), 0.76) # Vivid sunlit bounce wall!
	var mat_deep_teal = _make_mat(Color(0.28, 0.50, 0.52), 0.78)
	var mat_dark_frame = _make_mat(Color(0.12, 0.12, 0.14), 0.28, 0.85)
	var mat_plinth = _make_mat(Color(0.76, 0.74, 0.70), 0.40, 0.06)

	# High-metallic / low-roughness reflection showcase materials
	var mat_chrome = _make_mat(Color(0.95, 0.96, 0.98), 0.025, 1.0)
	var mat_gold = _make_mat(Color(0.98, 0.78, 0.36), 0.10, 1.0)
	var mat_copper = _make_mat(Color(0.92, 0.50, 0.34), 0.22, 0.96)
	var mat_satin_silver = _make_mat(Color(0.84, 0.86, 0.90), 0.32, 0.92)
	var mat_mirror = _make_mat(Color(0.96, 0.97, 1.0), 0.015, 1.0)
	var mat_ceramic_matte = _make_mat(Color(0.85, 0.83, 0.79), 0.88, 0.0)

	# HDR Emissive materials (cast vivid multi-bounce colored GI & sharp specular reflections!)
	var mat_hdr_cyan = _make_mat(Color(0.10, 0.92, 1.0), 0.15, 0.0, Color(0.05, 0.88, 1.0), 9.5)
	var mat_hdr_coral = _make_mat(Color(1.0, 0.28, 0.12), 0.15, 0.0, Color(1.0, 0.24, 0.08), 10.5)
	var mat_hdr_lime = _make_mat(Color(0.28, 1.0, 0.42), 0.15, 0.0, Color(0.20, 1.0, 0.38), 8.5)
	var mat_hdr_amber = _make_mat(Color(1.0, 0.80, 0.38), 0.15, 0.0, Color(1.0, 0.72, 0.28), 8.5)

	# === Room Shell: X in [-5.5, 5.5] (11m), Y in [0, 4.8] (4.8m), Z in [-5.0, 5.0] (10m) ===
	# Outer floor + central recessed glossy reflection runway
	_add_box(static_root, Vector3(11.6, 0.4, 10.6), Vector3(0.0, -0.2, 0.0), mat_floor_stone)
	_add_box(static_root, Vector3(5.6, 0.03, 7.6), Vector3(0.1, 0.015, -0.2), mat_floor_glossy)

	# Sunlit terracotta bounce carpet/pad right where the sunbeam lands
	_add_box(static_root, Vector3(2.8, 0.04, 3.6), Vector3(-2.6, 0.02, 0.5), mat_terracotta)

	# Ceiling slab + coffered architectural wood beams
	_add_box(static_root, Vector3(11.6, 0.4, 10.6), Vector3(0.0, 5.0, 0.0), mat_ceiling)
	for bz in [-3.4, -1.7, 0.0, 1.7, 3.4]:
		_add_box(static_root, Vector3(11.0, 0.42, 0.28), Vector3(0.0, 4.59, bz), mat_beam)
	for bx in [-2.6, 0.0, 2.6]:
		_add_box(static_root, Vector3(0.24, 0.30, 10.0), Vector3(bx, 4.65, 0.0), mat_beam)

	# Back wall (Z = -5.0) with 2 deep recessed alcoves (left & right) + central partition feature
	_add_box(static_root, Vector3(11.6, 5.2, 0.45), Vector3(0.0, 2.4, -5.2), mat_plaster)
	# Alcove dividers protruding forward from back wall
	_add_box(static_root, Vector3(0.45, 4.8, 1.4), Vector3(-3.4, 2.4, -4.3), mat_plaster)
	_add_box(static_root, Vector3(0.45, 4.8, 1.4), Vector3(-0.9, 2.4, -4.3), mat_plaster)
	_add_box(static_root, Vector3(0.45, 4.8, 1.4), Vector3(1.1, 2.4, -4.3), mat_plaster)
	_add_box(static_root, Vector3(0.45, 4.8, 1.4), Vector3(3.6, 2.4, -4.3), mat_plaster)
	# Alcove soffits (headers)
	_add_box(static_root, Vector3(2.5, 0.55, 1.4), Vector3(-2.15, 4.1, -4.3), mat_plaster)
	_add_box(static_root, Vector3(2.5, 0.55, 1.4), Vector3(2.35, 4.1, -4.3), mat_plaster)

	# Front wall (Z = +5.0) & Right wall (X = +5.5)
	_add_box(static_root, Vector3(11.6, 5.2, 0.45), Vector3(0.0, 2.4, 5.2), mat_deep_teal)
	_add_box(static_root, Vector3(0.45, 5.2, 10.6), Vector3(5.7, 2.4, 0.0), mat_deep_teal)

	# Left Wall (X = -5.5): Two tall sunlit architectural windows with deep mullions!
	# Bottom sill & top lintel
	_add_box(static_root, Vector3(0.55, 0.85, 10.6), Vector3(-5.6, 0.425, 0.0), mat_plaster)
	_add_box(static_root, Vector3(0.55, 0.85, 10.6), Vector3(-5.6, 4.375, 0.0), mat_plaster)
	# Wall piers framing two big window bays (Z in [-3.1, -0.3] and [0.5, 3.3])
	_add_box(static_root, Vector3(0.55, 3.2, 2.2), Vector3(-5.6, 2.4, -4.2), mat_plaster)
	_add_box(static_root, Vector3(0.55, 3.2, 0.8), Vector3(-5.6, 2.4, 0.1), mat_plaster)
	_add_box(static_root, Vector3(0.55, 3.2, 2.0), Vector3(-5.6, 2.4, 4.3), mat_plaster)
	# Dark metallic window mullions (cast crisp architectural shadow bars across floor!)
	for wz in [-2.15, -1.25, 1.45, 2.35]:
		_add_box(static_root, Vector3(0.14, 3.15, 0.09), Vector3(-5.55, 2.4, wz), mat_dark_frame)
	for wy in [1.9, 3.0]:
		_add_box(static_root, Vector3(0.14, 0.09, 2.8), Vector3(-5.55, wy, -1.7), mat_dark_frame)
		_add_box(static_root, Vector3(0.14, 0.09, 2.8), Vector3(-5.55, wy, 1.9), mat_dark_frame)

	# Sunlit terracotta architectural baffle near window (catches direct sun -> vivid warm bounce!)
	_add_box(static_root, Vector3(0.28, 3.4, 2.1), Vector3(-4.1, 1.7, 2.55), mat_terracotta, Vector3(0, 18, 0))

	# Freestanding Gallery Colonade Pillars (showcase GI wrap-around + shadow-side bounce!)
	for pz in [-1.8, 1.4]:
		_add_cylinder(static_root, 0.30, 4.4, Vector3(-2.6, 2.2, pz), mat_plaster)
		_add_box(static_root, Vector3(0.76, 0.18, 0.76), Vector3(-2.6, 0.09, pz), mat_plinth)
		_add_box(static_root, Vector3(0.76, 0.18, 0.76), Vector3(-2.6, 4.35, pz), mat_plinth)

	# === HDR Emissive Installations (Huge GI Showcase!) ===
	# 1) Left-back alcove: Tall vertical Cyan HDR Neon Tube + backing matte bounce wall
	_add_box(static_root, Vector3(0.16, 3.1, 0.16), Vector3(-2.15, 2.0, -4.75), mat_hdr_cyan)
	_add_box(static_root, Vector3(0.32, 0.14, 0.32), Vector3(-2.15, 0.38, -4.75), mat_dark_frame)
	_add_box(static_root, Vector3(0.32, 0.14, 0.32), Vector3(-2.15, 3.62, -4.75), mat_dark_frame)
	# Matte white sculptural pedestal right in front of the cyan light to catch strong cyan GI & sharp contact shadow
	_add_box(static_root, Vector3(0.65, 1.05, 0.65), Vector3(-2.15, 0.525, -3.55), mat_ceramic_matte)
	_add_sphere(static_root, 0.34, Vector3(-2.15, 1.39, -3.55), mat_ceramic_matte)

	# 2) Right-back alcove: Vivid Coral-Orange HDR Light Panel + stepped shelves
	_add_box(static_root, Vector3(1.55, 0.20, 0.18), Vector3(2.35, 2.95, -4.78), mat_hdr_coral)
	_add_box(static_root, Vector3(0.18, 1.70, 0.18), Vector3(3.05, 2.00, -4.78), mat_hdr_coral)
	_add_box(static_root, Vector3(1.80, 0.45, 0.85), Vector3(2.35, 0.225, -4.35), mat_plinth)
	_add_sphere(static_root, 0.42, Vector3(2.15, 0.87, -4.25), mat_chrome)

	# 3) Center back warm amber gallery light strip (subtle warm wash)
	_add_box(static_root, Vector3(1.15, 0.12, 0.12), Vector3(0.10, 3.65, -4.85), mat_hdr_amber)
	# Framed dark-chrome art relief in center back
	_add_box(static_root, Vector3(1.40, 1.90, 0.10), Vector3(0.10, 1.95, -4.90), mat_dark_frame)
	_add_box(static_root, Vector3(1.16, 1.66, 0.12), Vector3(0.10, 1.95, -4.86), mat_gold)

	# === Center Hero Display Island: Chrome, Gold, Copper, Matte + Full-Height Angled Mirror ===
	# Stepped plinth island
	_add_box(static_root, Vector3(3.7, 0.18, 1.45), Vector3(0.35, 0.09, -0.85), mat_plinth)
	_add_box(static_root, Vector3(0.70, 0.62, 0.70), Vector3(-0.95, 0.49, -0.85), mat_plinth)
	_add_box(static_root, Vector3(0.70, 0.78, 0.70), Vector3(0.05, 0.57, -0.85), mat_plinth)
	_add_box(static_root, Vector3(0.70, 0.62, 0.70), Vector3(1.05, 0.49, -0.85), mat_plinth)
	_add_box(static_root, Vector3(0.70, 0.46, 0.70), Vector3(2.05, 0.41, -0.85), mat_plinth)

	# 4 Hero Spheres across roughness/metallic spectrum
	_add_sphere(static_root, 0.40, Vector3(-0.95, 1.20, -0.85), mat_chrome)       # Pure mirror metal (rough=0.025)
	_add_sphere(static_root, 0.44, Vector3(0.05, 1.40, -0.85), mat_gold)          # Glossy gold (rough=0.10)
	_add_sphere(static_root, 0.40, Vector3(1.05, 1.20, -0.85), mat_copper)        # Satin copper (rough=0.22)
	_add_sphere(static_root, 0.36, Vector3(2.05, 1.00, -0.85), mat_satin_silver)  # Rougher brushed metal (rough=0.32)

	# Large Angled Floor-Standing Architectural Mirror Panel (right side, reflecting windows & spheres!)
	var mirror_holder = Node3D.new()
	mirror_holder.position = Vector3(3.85, 1.75, -0.45)
	mirror_holder.rotation_degrees = Vector3(0.0, -34.0, 0.0)
	static_root.add_child(mirror_holder)
	_add_box(mirror_holder, Vector3(2.45, 3.25, 0.14), Vector3(0, 0, -0.05), mat_dark_frame)
	_add_box(mirror_holder, Vector3(2.22, 3.02, 0.04), Vector3(0, 0, 0.025), mat_mirror)

	# Polished dark obsidian gallery bench in foreground
	_add_box(static_root, Vector3(2.4, 0.14, 0.75), Vector3(0.35, 0.48, 1.55), mat_floor_glossy)
	_add_box(static_root, Vector3(0.18, 0.42, 0.60), Vector3(-0.65, 0.21, 1.55), mat_dark_frame)
	_add_box(static_root, Vector3(0.18, 0.42, 0.60), Vector3(1.35, 0.21, 1.55), mat_dark_frame)

	# Dynamic floating HDR Emerald Light Orb (moves gently to showcase real-time dynamic GI & reflections!)
	floating_orb = _add_sphere(self, 0.17, Vector3(0.55, 2.75, 0.45), mat_hdr_lime)
	floating_orb.name = "DynamicEmissiveOrb"

func _setup_gi_volume() -> void:
	gi_volume = AyionphosGIVolume.new()
	gi_volume.name = "AyionphosGIVolume"
	gi_volume.size = Vector3(12.4, 5.8, 11.4)
	gi_volume.position = Vector3(0.0, 2.4, 0.0)
	gi_volume.voxel_size = 0.08
	add_child(gi_volume)

	if ResourceLoader.exists("res://gallery_gi_data.res"):
		var d = ResourceLoader.load("res://gallery_gi_data.res")
		if d is AyionphosGIData:
			gi_volume.data = d
			baked_data_loaded = true
			use_baked_mode = true
	else:
		# Fallback to Tier 1 Live if baked .res not present yet
		baked_data_loaded = false
		use_baked_mode = false

func _setup_camera() -> void:
	cam = Camera3D.new()
	cam.fov = 62.0
	cam.near = 0.08
	cam.far = 120.0
	add_child(cam)
	cam.make_current()
	_jump_to_viewpoint(0, false)

func _compute_yaw_pitch(from_pos: Vector3, look_pos: Vector3) -> Vector2:
	var d = (look_pos - from_pos).normalized()
	var yaw = atan2(-d.x, -d.z)
	var pitch = asin(clamp(d.y, -0.98, 0.98))
	return Vector2(yaw, pitch)

func _jump_to_viewpoint(idx: int, smooth: bool = true) -> void:
	var vp = VIEWPOINTS[clamp(idx, 0, VIEWPOINTS.size() - 1)]
	var yp = _compute_yaw_pitch(vp["pos"], vp["look"])
	if not smooth:
		cam_pos = vp["pos"]
		cam_yaw = yp.x
		cam_pitch = yp.y
		is_transitioning = false
		_apply_cam_transform()
	else:
		start_pos = cam_pos
		start_yaw = cam_yaw
		start_pitch = cam_pitch
		goal_pos = vp["pos"]
		goal_yaw = yp.x
		goal_pitch = yp.y
		transition_t = 0.0
		is_transitioning = true

func _apply_cam_transform() -> void:
	cam.position = cam_pos
	cam.basis = Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, cam_pitch)

func _apply_gi_state(p_enabled: bool, p_update_url: bool = true) -> void:
	gi_enabled = p_enabled
	env.ayionphos_gi_enabled = gi_enabled
	env.ayionphos_gi_mode = Environment.AYIONPHOS_GI_MODE_SEMI_BAKED if (use_baked_mode and baked_data_loaded) else Environment.AYIONPHOS_GI_MODE_LIVE

	if toggle_btn:
		if gi_enabled:
			toggle_btn.text = "  AyionphosGI:  ON  (Click / G)  "
			var sb = StyleBoxFlat.new()
			sb.bg_color = Color(0.08, 0.56, 0.36, 0.95)
			sb.corner_radius_top_left = 8
			sb.corner_radius_top_right = 8
			sb.corner_radius_bottom_left = 8
			sb.corner_radius_bottom_right = 8
			sb.border_width_left = 2
			sb.border_width_right = 2
			sb.border_width_top = 2
			sb.border_width_bottom = 2
			sb.border_color = Color(0.32, 0.95, 0.65, 0.9)
			sb.content_margin_left = 14
			sb.content_margin_right = 14
			sb.content_margin_top = 10
			sb.content_margin_bottom = 10
			toggle_btn.add_theme_stylebox_override("normal", sb)
			var sbh = sb.duplicate()
			sbh.bg_color = Color(0.11, 0.66, 0.43, 0.98)
			toggle_btn.add_theme_stylebox_override("hover", sbh)
			toggle_btn.add_theme_stylebox_override("pressed", sbh)
		else:
			toggle_btn.text = "  AyionphosGI:  OFF  (Click / G)  "
			var sb = StyleBoxFlat.new()
			sb.bg_color = Color(0.62, 0.16, 0.16, 0.95)
			sb.corner_radius_top_left = 8
			sb.corner_radius_top_right = 8
			sb.corner_radius_bottom_left = 8
			sb.corner_radius_bottom_right = 8
			sb.border_width_left = 2
			sb.border_width_right = 2
			sb.border_width_top = 2
			sb.border_width_bottom = 2
			sb.border_color = Color(0.98, 0.42, 0.42, 0.9)
			sb.content_margin_left = 14
			sb.content_margin_right = 14
			sb.content_margin_top = 10
			sb.content_margin_bottom = 10
			toggle_btn.add_theme_stylebox_override("normal", sb)
			var sbh = sb.duplicate()
			sbh.bg_color = Color(0.74, 0.22, 0.22, 0.98)
			toggle_btn.add_theme_stylebox_override("hover", sbh)
			toggle_btn.add_theme_stylebox_override("pressed", sbh)

	if mode_btn:
		if use_baked_mode and baked_data_loaded:
			mode_btn.text = "Backend: Tier 2 Semi-Baked"
		else:
			mode_btn.text = "Backend: Tier 1 Live (Zero-Bake)"
		mode_btn.disabled = not baked_data_loaded

	if status_label:
		var state_txt = "ON  (/gi-on/)" if gi_enabled else "OFF  (/gi-off/)"
		var backend_txt = "Tier 2 Semi-Baked Bricks" if (use_baked_mode and baked_data_loaded) else "Tier 1 Live Clipmap"
		status_label.text = "GI: %s  |  %s  |  No Global Sky Fill" % [state_txt, backend_txt]

	if p_update_url:
		_sync_url_path(gi_enabled)

func _build_ui() -> void:
	var canvas = CanvasLayer.new()
	add_child(canvas)

	# Top-left HUD Panel
	var panel = PanelContainer.new()
	panel.position = Vector2(14, 14)
	var pstyle = StyleBoxFlat.new()
	pstyle.bg_color = Color(0.04, 0.05, 0.08, 0.74)
	pstyle.corner_radius_top_left = 10
	pstyle.corner_radius_top_right = 10
	pstyle.corner_radius_bottom_left = 10
	pstyle.corner_radius_bottom_right = 10
	pstyle.border_width_left = 1
	pstyle.border_width_right = 1
	pstyle.border_width_top = 1
	pstyle.border_width_bottom = 1
	pstyle.border_color = Color(1.0, 1.0, 1.0, 0.15)
	pstyle.content_margin_left = 12
	pstyle.content_margin_right = 12
	pstyle.content_margin_top = 8
	pstyle.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", pstyle)
	canvas.add_child(panel)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var title = Label.new()
	title.text = "AyionphosGI — WebGPU Real-Time GI & Reflections"
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	vbox.add_child(title)

	status_label = Label.new()
	status_label.add_theme_font_size_override("font_size", 12)
	status_label.add_theme_color_override("font_color", Color(0.72, 0.80, 0.88))
	vbox.add_child(status_label)

	# Main controls row
	var hbox = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	vbox.add_child(hbox)

	toggle_btn = Button.new()
	toggle_btn.add_theme_font_size_override("font_size", 15)
	toggle_btn.add_theme_color_override("font_color", Color(1, 1, 1))
	toggle_btn.pressed.connect(func(): _apply_gi_state(not gi_enabled, true))
	hbox.add_child(toggle_btn)

	mode_btn = Button.new()
	mode_btn.add_theme_font_size_override("font_size", 13)
	mode_btn.pressed.connect(func():
		use_baked_mode = not use_baked_mode
		_apply_gi_state(gi_enabled, false)
	)
	hbox.add_child(mode_btn)

	orb_btn = Button.new()
	orb_btn.text = "Moving Orb: ON"
	orb_btn.add_theme_font_size_override("font_size", 13)
	orb_btn.pressed.connect(func():
		animate_orb = not animate_orb
		orb_btn.text = "Moving Orb: ON" if animate_orb else "Moving Orb: PAUSED"
	)
	hbox.add_child(orb_btn)

	# Viewpoint preset buttons
	var cam_row = HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 6)
	vbox.add_child(cam_row)

	for i in range(VIEWPOINTS.size()):
		var b = Button.new()
		b.text = VIEWPOINTS[i]["name"]
		b.add_theme_font_size_override("font_size", 12)
		var idx = i
		b.pressed.connect(func(): _jump_to_viewpoint(idx, true))
		cam_row.add_child(b)

	# Rendering controls let the same camera and scene be compared on one device.
	var render_row = HBoxContainer.new()
	render_row.add_theme_constant_override("separation", 12)
	vbox.add_child(render_row)

	taa_check = CheckBox.new()
	taa_check.text = "TAA"
	taa_check.button_pressed = get_viewport().use_taa
	taa_check.toggled.connect(func(enabled: bool): get_viewport().use_taa = enabled)
	render_row.add_child(taa_check)

	glow_check = CheckBox.new()
	glow_check.text = "Glow"
	glow_check.button_pressed = env.glow_enabled
	glow_check.toggled.connect(func(enabled: bool): env.glow_enabled = enabled)
	render_row.add_child(glow_check)

	var scale_label = Label.new()
	scale_label.text = "3D resolution:"
	render_row.add_child(scale_label)
	scale_select = OptionButton.new()
	for percent in [100, 75, 50]:
		scale_select.add_item("%d%%" % percent, percent)
	scale_select.item_selected.connect(func(index: int):
		get_viewport().scaling_3d_scale = scale_select.get_item_id(index) / 100.0
	)
	render_row.add_child(scale_select)

	var sun_row = HBoxContainer.new()
	sun_row.add_theme_constant_override("separation", 8)
	vbox.add_child(sun_row)
	sun_label = Label.new()
	sun_label.custom_minimum_size.x = 145
	sun_label.text = "Sun: %.1f" % sun.light_energy
	sun_row.add_child(sun_label)
	var sun_slider = HSlider.new()
	sun_slider.min_value = 0.0
	sun_slider.max_value = sun.light_energy
	sun_slider.step = 0.1
	sun_slider.value = sun.light_energy
	sun_slider.custom_minimum_size = Vector2(220, 32)
	sun_slider.value_changed.connect(func(value: float):
		sun.light_energy = value
		sun_label.text = "Sun: %.1f" % value
	)
	sun_row.add_child(sun_slider)

	var hint = Label.new()
	hint.text = "Drag to look  |  WASD / Q / E move  |  G GI  |  T TAA  |  B Glow  |  1-4 Views  |  5-7 Scale"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.58, 0.65, 0.72))
	vbox.add_child(hint)

	# Top-right FPS pill
	var fps_panel = PanelContainer.new()
	fps_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	fps_panel.offset_left = -135
	fps_panel.offset_top = 18
	fps_panel.offset_right = -18
	fps_panel.offset_bottom = 54
	fps_panel.add_theme_stylebox_override("panel", pstyle)
	canvas.add_child(fps_panel)

	fps_label = Label.new()
	fps_label.text = "FPS: --"
	fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fps_label.add_theme_font_size_override("font_size", 13)
	fps_label.add_theme_color_override("font_color", Color(0.55, 0.95, 0.72))
	fps_panel.add_child(fps_label)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		is_dragging = event.pressed
		if is_dragging:
			is_transitioning = false
	elif event is InputEventMouseMotion and is_dragging:
		cam_yaw -= event.relative.x * 0.0045
		cam_pitch = clamp(cam_pitch - event.relative.y * 0.0045, -1.25, 1.25)
		_apply_cam_transform()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_G:
			_apply_gi_state(not gi_enabled, true)
		elif event.keycode == KEY_1:
			_jump_to_viewpoint(0, true)
		elif event.keycode == KEY_2:
			_jump_to_viewpoint(1, true)
		elif event.keycode == KEY_3:
			_jump_to_viewpoint(2, true)
		elif event.keycode == KEY_4:
			_jump_to_viewpoint(3, true)
		elif event.keycode == KEY_T:
			taa_check.button_pressed = not taa_check.button_pressed
		elif event.keycode == KEY_B:
			glow_check.button_pressed = not glow_check.button_pressed
		elif event.keycode >= KEY_5 and event.keycode <= KEY_7:
			var index: int = event.keycode - KEY_5
			scale_select.select(index)
			get_viewport().scaling_3d_scale = scale_select.get_item_id(index) / 100.0

func _process(delta: float) -> void:
	if fps_label:
		fps_label.text = "FPS: %d" % Engine.get_frames_per_second()

	if animate_orb and floating_orb:
		orb_angle += delta * 0.65
		floating_orb.position = Vector3(
			0.55 + cos(orb_angle) * 2.1,
			2.75 + sin(orb_angle * 1.7) * 0.30,
			0.45 + sin(orb_angle) * 1.45
		)

	if is_transitioning:
		transition_t = min(transition_t + delta * 1.8, 1.0)
		var s = transition_t * transition_t * (3.0 - 2.0 * transition_t)
		cam_pos = start_pos.lerp(goal_pos, s)
		cam_yaw = lerp_angle(start_yaw, goal_yaw, s)
		cam_pitch = lerp(start_pitch, goal_pitch, s)
		_apply_cam_transform()
		if transition_t >= 1.0:
			is_transitioning = false
	else:
		var move = Vector3.ZERO
		if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
			move.z -= 1.0
		if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
			move.z += 1.0
		if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
			move.x -= 1.0
		if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
			move.x += 1.0
		if Input.is_key_pressed(KEY_E):
			move.y += 1.0
		if Input.is_key_pressed(KEY_Q):
			move.y -= 1.0
		if move.length_squared() > 0.0:
			move = move.normalized()
			var basis_y = Basis(Vector3.UP, cam_yaw)
			var delta_pos = (basis_y * Vector3(move.x, 0.0, move.z) + Vector3(0.0, move.y, 0.0)) * delta * 3.2
			cam_pos.x = clamp(cam_pos.x + delta_pos.x, -4.7, 4.9)
			cam_pos.y = clamp(cam_pos.y + delta_pos.y, 0.45, 4.1)
			cam_pos.z = clamp(cam_pos.z + delta_pos.z, -4.2, 4.4)
			_apply_cam_transform()
