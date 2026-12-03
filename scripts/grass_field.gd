extends MultiMeshInstance3D
## Erba in 3D attorno alla telecamera: una griglia fissa di ciuffi (MultiMesh) che segue la camera
## a scatti di SPACING metri. La quota, la densita' e il colore di ogni ciuffo vengono dallo shader
## (shaders/grass.gdshader) leggendo tre texture costruite dal terreno:
##   - quote dei nodi della griglia (stessi triangoli della mesh del terreno: l'erba non galleggia)
##   - densita' (R) e fiori (G): niente erba su strade, marciapiedi, piazze, cortili, campi sportivi,
##     parcheggi, acqua, dentro le case e sul terreno di dettaglio dei muri di sostegno
##   - colore del terreno, cosi' i ciuffi si fondono con il prato sotto
## Costo alla generazione: solo le texture (niente posizioni calcolate in GDScript).

const RADIUS := 32.0
const SPACING := 0.42

var _cam: Camera3D


func setup(map) -> void:
	name = "Erba"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var gnx: int = map.gnx
	var gnz: int = map.gnz
	var n := gnx * gnz

	# quote
	var hdata := PackedFloat32Array(map.H)
	var himg := Image.create_from_data(gnx, gnz, false, Image.FORMAT_RF, hdata.to_byte_array())
	var htex := ImageTexture.create_from_image(himg)

	# densita' e fiori
	var dens := PackedByteArray()
	dens.resize(n * 2)
	var kind: PackedByteArray = map.terrain_kind
	var cols: PackedColorArray = map.terrain_colors
	var redge: PackedFloat32Array = map._road_edge_d
	var gx0: float = map.gx0
	var gz0: float = map.gz0
	var grid: float = map.GRID
	for j in gnz:
		for i in gnx:
			var k := j * gnx + i
			var d := 0.0
			var fl := 0.0
			match kind[k]:
				0:
					d = 1.0
					fl = 1.0
				1: d = 0.7  # sottobosco
				2: d = 0.85  # giardini
				3:
					d = 0.9
					fl = 0.4
			if cols[k].a < 0.5:
				d = 0.0  # pavimentato
			if d > 0.0 and redge.size() == n and redge[k] < 3.0:
				d = 0.0  # strada e marciapiede (e un po' di margine)
			if d > 0.0:
				var p := Vector2(gx0 + i * grid, gz0 + j * grid)
				if map.is_overlay(p):
					d = 0.0
				elif map.is_town(p):
					for o in [Vector2.ZERO, Vector2(1.5, 0), Vector2(-1.5, 0), Vector2(0, 1.5), Vector2(0, -1.5)]:
						if map.building_at(p + o):
							d = 0.0
							break
			dens[k * 2] = int(d * 255.0)
			dens[k * 2 + 1] = int(fl * 255.0)
	# campi sportivi e parcheggi
	for poly: PackedVector2Array in map._no_tree_polys:
		var r := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			r = r.expand(p)
		r = r.grow(4.0)
		var i0 := clampi(floori((r.position.x - gx0) / grid), 0, gnx - 1)
		var i1 := clampi(ceili((r.end.x - gx0) / grid), 0, gnx - 1)
		var j0 := clampi(floori((r.position.y - gz0) / grid), 0, gnz - 1)
		var j1 := clampi(ceili((r.end.y - gz0) / grid), 0, gnz - 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var p := Vector2(gx0 + i * grid, gz0 + j * grid)
				if Geometry2D.is_point_in_polygon(p, poly) or map._dist_to_poly(p, poly) < 4.0:
					dens[(j * gnx + i) * 2] = 0
	var dimg := Image.create_from_data(gnx, gnz, false, Image.FORMAT_RG8, dens)
	var dtex := ImageTexture.create_from_image(dimg)

	# colore del terreno
	var cdata := PackedByteArray()
	cdata.resize(n * 4)
	for k in n:
		var c: Color = cols[k]
		cdata[k * 4] = c.r8
		cdata[k * 4 + 1] = c.g8
		cdata[k * 4 + 2] = c.b8
		cdata[k * 4 + 3] = 255
	var cimg := Image.create_from_data(gnx, gnz, false, Image.FORMAT_RGBA8, cdata)
	var ctex := ImageTexture.create_from_image(cimg)

	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/grass.gdshader")
	mat.set_shader_parameter("height_tex", htex)
	mat.set_shader_parameter("density_tex", dtex)
	mat.set_shader_parameter("color_tex", ctex)
	mat.set_shader_parameter("noise_tex", map.terrain_noise_tex)
	mat.set_shader_parameter("grid_origin", Vector2(gx0, gz0))
	mat.set_shader_parameter("grid_size", Vector2(gnx, gnz))
	mat.set_shader_parameter("grid_step", grid)
	mat.set_shader_parameter("spacing", SPACING)
	mat.set_shader_parameter("radius", RADIUS)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _tuft_mesh()
	var half := int(RADIUS / SPACING)
	var list: Array[Vector3] = []
	for j in range(-half, half + 1):
		for i in range(-half, half + 1):
			var v := Vector3(i * SPACING, 0, j * SPACING)
			if Vector2(v.x, v.z).length() <= RADIUS:
				list.append(v)
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, Transform3D(Basis(), list[i]))
	multimesh = mm
	material_override = mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# la quota vera la mette lo shader: l'AABB deve coprire tutte le altezze
	custom_aabb = AABB(Vector3(-RADIUS - 2, -2000, -RADIUS - 2), Vector3(RADIUS * 2 + 4, 4000, RADIUS * 2 + 4))
	print("Erba: %d ciuffi attorno alla telecamera" % list.size())


## Ciuffo: 8 fili ricurvi (2 segmenti ciascuno), alto ~0.25 m. UV.y = altezza lungo il filo (0 base, 1 punta).
func _tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for b in 8:
		var a := TAU * b / 8.0 + rng.randf() * 0.8
		var dirv := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-dirv.z, 0, dirv.x)
		var h := rng.randf_range(0.16, 0.32)
		var w := rng.randf_range(0.012, 0.02)
		var root := dirv * rng.randf_range(0.0, 0.12) + side * rng.randf_range(-0.06, 0.06)
		var lean := rng.randf_range(0.05, 0.14)
		var p0l := root - side * w
		var p0r := root + side * w
		var mid := root + dirv * lean * 0.35 + Vector3(0, h * 0.55, 0)
		var p1l := mid - side * w * 0.65
		var p1r := mid + side * w * 0.65
		var tip := root + dirv * lean + Vector3(0, h, 0)
		var n := Vector3(0, 1, 0)
		for tri in [[p0l, p0r, p1r, 0.0, 0.0, 0.55], [p0l, p1r, p1l, 0.0, 0.55, 0.55], [p1l, p1r, tip, 0.55, 0.55, 1.0]]:
			for q in 3:
				st.set_normal(n)
				st.set_uv(Vector2(float(b) / 8.0, tri[3 + q]))
				st.add_vertex(tri[q])
	return st.commit()


func _process(_d: float) -> void:
	if _cam == null or not is_instance_valid(_cam):
		_cam = get_viewport().get_camera_3d()
		if _cam == null:
			return
	var c := _cam.global_position
	global_position = Vector3(snappedf(c.x, SPACING), 0.0, snappedf(c.z, SPACING))
