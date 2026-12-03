extends RefCounted
## Carrozzerie delle auto generate a codice (nessun modello esterno, nessun marchio reale).
## Muso verso +Z, suolo a y = 0, centro ruota a y = 0.36 (come il VehicleBody3D di car.gd).
## La scocca e' un "loft" di sezioni arrotondate lungo l'auto, con i passaruota ritagliati;
## l'abitacolo e' un tronco di piramide con vetri incorniciati dai montanti.
## Superfici della mesh: 0 vernice (colore dato dal materiale), 1 vetri, 2 plastiche/gomma opache,
## 3 parti lucide (fari, cromature). Le mesh sono costruite una volta e condivise tra le auto.

const WHEEL_Y := 0.36
const WHEEL_R := 0.36

## Modelli generici ispirati alle auto comuni nei paesi italiani (forme, non marchi).
const MODELS := {
	"utilitaria": {
		"L": 3.70, "W": 1.66, "wb": 2.34, "fo": 0.64, "sill": 0.24,
		"top": [[1.85, 0.62], [1.70, 0.74], [0.80, 0.93], [-1.55, 0.97], [-1.78, 0.95], [-1.85, 0.80]],
		"cab": [[0.78, 0.94], [0.02, 1.53], [-0.52, 1.55], [-1.30, 1.52], [-1.72, 0.98]],
		"rear_glass": true, "hubcap": true,
	},
	"berlina": {
		"L": 4.45, "W": 1.78, "wb": 2.66, "fo": 0.90, "sill": 0.22,
		"top": [[2.22, 0.60], [2.05, 0.72], [0.86, 0.90], [-1.62, 0.94], [-2.12, 0.92], [-2.22, 0.78]],
		"cab": [[0.84, 0.91], [0.05, 1.42], [-0.62, 1.44], [-1.16, 1.41], [-1.62, 0.95]],
		"rear_glass": true, "hubcap": false,
	},
	"station": {
		"L": 4.55, "W": 1.79, "wb": 2.66, "fo": 0.90, "sill": 0.22,
		"top": [[2.27, 0.60], [2.10, 0.72], [0.90, 0.90], [-2.10, 0.95], [-2.22, 0.93], [-2.27, 0.80]],
		"cab": [[0.88, 0.91], [0.08, 1.45], [-0.60, 1.47], [-1.95, 1.44], [-2.16, 0.96]],
		"rear_glass": true, "hubcap": false,
	},
	"furgoncino": {
		"L": 4.30, "W": 1.80, "wb": 2.74, "fo": 0.78, "sill": 0.26,
		"top": [[2.15, 0.72], [2.00, 0.88], [1.10, 1.06], [-2.08, 1.06], [-2.15, 1.00]],
		"cab": [[1.08, 1.07], [0.36, 1.86], [-0.20, 1.88], [-2.05, 1.86], [-2.12, 1.07]],
		"rear_glass": false, "hubcap": true,
	},
}

const ARCH_R := 0.42

static var _cache := {}
static var _wheel_cache := {}


static func model_names() -> Array:
	return MODELS.keys()


## Posizione delle ruote (x, z) e misure utili per la fisica.
static func layout(name: String) -> Dictionary:
	var m: Dictionary = MODELS[name]
	var zf: float = m["L"] * 0.5 - m["fo"]
	return {
		"front_z": zf, "rear_z": zf - m["wb"], "track": m["W"] - 0.30,
		"L": m["L"], "W": m["W"], "roof": _cab_roof(m),
		"cab_from": m["cab"][m["cab"].size() - 1][0], "cab_to": m["cab"][0][0],
	}


static func _cab_roof(m: Dictionary) -> float:
	var r := 0.0
	for p in m["cab"]:
		r = maxf(r, p[1])
	return r


static func body_mesh(name: String) -> ArrayMesh:
	if not _cache.has(name):
		_cache[name] = _build_body(name)
	return _cache[name]


static func wheel_mesh(hubcap: bool) -> ArrayMesh:
	if not _wheel_cache.has(hubcap):
		_wheel_cache[hubcap] = _build_wheel(hubcap)
	return _wheel_cache[hubcap]


# ---------------------------------------------------------------- scocca

static func _interp(prof: Array, z: float) -> float:
	# profilo [[z, y], ...] con z decrescente
	if z >= prof[0][0]:
		return prof[0][1]
	for i in range(1, prof.size()):
		if z >= prof[i][0]:
			var a: Array = prof[i - 1]
			var b: Array = prof[i]
			return lerpf(b[1], a[1], (z - b[0]) / (a[0] - b[0]))
	return prof[prof.size() - 1][1]


## Mezza larghezza in pianta: angoli arrotondati davanti (raggio 0.42) e dietro (0.30).
static func _half_w(m: Dictionary, z: float) -> float:
	var hl: float = m["L"] * 0.5
	var hw: float = m["W"] * 0.5
	var rc := 0.42 if z > 0.0 else 0.30
	var into := hl - absf(z)
	if into >= rc:
		return hw
	var dz := rc - into
	return hw - (rc - sqrt(maxf(rc * rc - dz * dz, 0.0)))


static func _bottom(m: Dictionary, z: float, zf: float, zr: float) -> float:
	var hl: float = m["L"] * 0.5
	var y: float = m["sill"]
	# paraurti: il fondo sale verso le estremita'
	var into := hl - absf(z)
	if into < 0.5:
		y += (0.5 - into) * 0.16
	for wz in [zf, zr]:
		var dz: float = absf(z - wz)
		if dz < ARCH_R - 0.001:
			y = maxf(y, WHEEL_Y + sqrt(ARCH_R * ARCH_R - dz * dz) * 0.92)
	return y


static func _build_body(name: String) -> ArrayMesh:
	var m: Dictionary = MODELS[name]
	var lay := layout(name)
	var zf: float = lay["front_z"]
	var zr: float = lay["rear_z"]
	var hl: float = m["L"] * 0.5
	var paint := SurfaceTool.new()
	var glass := SurfaceTool.new()
	var trim := SurfaceTool.new()
	var gloss := SurfaceTool.new()
	for st in [paint, glass, trim, gloss]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# stazioni lungo l'auto: passo fitto; ai bordi dei passaruota due stazioni quasi coincidenti
	# (soglia e inizio dell'arco) per avere il gradino verticale
	var zs: Array = []
	var z := -hl
	while z < hl - 0.001:
		zs.append(z)
		z += 0.09
	zs.append(hl)
	for wz in [zf, zr]:
		zs = zs.filter(func(q): return absf(q - wz) > ARCH_R + 0.03)
		for k in range(-6, 7):
			zs.append(wz + ARCH_R * k / 6.0)
		zs.append(wz - ARCH_R + 0.002)
		zs.append(wz + ARCH_R - 0.002)
	zs.sort()
	var stations: Array = []
	for zz in zs:
		stations.append({"z": zz, "ring": _ring(m, zz, _bottom(m, zz, zf, zr))})

	paint.set_smooth_group(0)
	for i in range(stations.size() - 1):
		var ra: PackedVector3Array = stations[i]["ring"]
		var rb: PackedVector3Array = stations[i + 1]["ring"]
		var n := ra.size()
		for k in n:
			var k2 := (k + 1) % n
			var e := ra[k2] - ra[k]
			var out := Vector3(e.y, -e.x, 0.0)
			if k == n - 1:
				# fondo: sottoscocca scura
				_quad(trim, ra[k], rb[k], rb[k2], ra[k2], Color(0.06, 0.06, 0.06), out)
			else:
				_quad(paint, ra[k], rb[k], rb[k2], ra[k2], Color.WHITE, out)
	# tappi davanti e dietro
	paint.set_smooth_group(-1)
	for cap in [[stations[0]["ring"], false], [stations[stations.size() - 1]["ring"], true]]:
		var r: PackedVector3Array = cap[0]
		var c := Vector3.ZERO
		for p in r:
			c += p
		c /= r.size()
		for k in r.size():
			var a := r[k]
			var b := r[(k + 1) % r.size()]
			_tri_o(paint, c, a, b, Color.WHITE, Vector3(0, 0, 1) if cap[1] else Vector3(0, 0, -1))

	# --- abitacolo
	var cab: Array = m["cab"]
	var rings: Array = []
	for i in cab.size():
		var cz: float = cab[i][0]
		var yb := _interp(m["top"], cz) - 0.01
		var yt: float = cab[i][1]
		var hwb := _half_w(m, cz) - 0.07
		var hwt := hwb - (0.16 if yt - yb > 0.2 else 0.04)
		rings.append([Vector3(hwb, yb, cz), Vector3(hwt, yt, cz), Vector3(-hwt, yt, cz), Vector3(-hwb, yb, cz)])
	var nseg := cab.size() - 1
	for i in nseg:
		var a: Array = rings[i]
		var b: Array = rings[i + 1]
		var side_glass: bool = true
		if i == nseg - 1 and not m["rear_glass"]:
			side_glass = false
		if name == "furgoncino" and i >= 2:
			side_glass = false  # vano di carico chiuso
		# fianco destro e sinistro
		for s in [[0, 1], [3, 2]]:
			var p0: Vector3 = a[s[0]]
			var p1: Vector3 = b[s[0]]
			var p2: Vector3 = b[s[1]]
			var p3: Vector3 = a[s[1]]
			var out := Vector3(1, 0, 0) if s[0] == 0 else Vector3(-1, 0, 0)
			if side_glass:
				_framed(paint, glass, p0, p1, p2, p3, 0.06, out)
			else:
				_quad(paint, p0, p1, p2, p3, Color.WHITE, out)
		# tetto / parabrezza / lunotto
		var t0: Vector3 = a[1]
		var t1: Vector3 = b[1]
		var t2: Vector3 = b[2]
		var t3: Vector3 = a[2]
		var is_glass: bool = i == 0 or (i == nseg - 1 and (m["rear_glass"] or name == "furgoncino"))
		if is_glass:
			_framed(paint, glass, t0, t1, t2, t3, 0.07, Vector3.UP)
		else:
			_quad(paint, t0, t1, t2, t3, Color.WHITE, Vector3.UP)
	# chiusura posteriore del tronco (verticale, solo se lunotto non arriva alla scocca)
	var last: Array = rings[nseg]
	if last[1].y - last[0].y > 0.05:
		_framed(paint, glass, last[0], last[3], last[2], last[1], 0.08, Vector3(0, 0, -1))
	var first: Array = rings[0]
	if first[1].y - first[0].y > 0.05:
		_quad(paint, first[0], first[1], first[2], first[3], Color.WHITE, Vector3(0, 0, 1))

	# --- dettagli
	var black := Color(0.05, 0.05, 0.055)
	var dark := Color(0.12, 0.12, 0.13)
	var hw: float = m["W"] * 0.5
	# fodere dei passaruota (si vedono dentro l'arco, dietro la gomma)
	for wz in [zf, zr]:
		_box(trim, Vector3(0, WHEEL_Y + 0.17, wz), Vector3(hw - 0.30, 0.17, ARCH_R * 0.85), black)
	# fari anteriori, griglia, targhe, paraurti
	var y_nose := _interp(m["top"], hl - 0.12)
	var yl := y_nose - 0.15
	for sx: float in [-1.0, 1.0]:
		var lx: float = sx * (hw - 0.36)
		var lz := _front_z(m, absf(lx), true)
		_box(gloss, Vector3(lx, yl, lz - 0.042), Vector3(0.17, 0.05, 0.05), Color(0.82, 0.84, 0.86))
		_box(gloss, Vector3(sx * (hw - 0.17), yl - 0.01, _front_z(m, hw - 0.17, true) - 0.045), Vector3(0.04, 0.035, 0.05), Color(0.95, 0.55, 0.12))
		var tx: float = sx * (hw - 0.26)
		var tz := _front_z(m, absf(tx), false)
		var th := 0.10 if name != "utilitaria" else 0.16
		var ty := _interp(m["top"], -hl + 0.12) - th - 0.04
		_box(gloss, Vector3(tx, ty, tz + 0.043), Vector3(0.14, th, 0.05), Color(0.62, 0.05, 0.05))
		_box(gloss, Vector3(tx, ty - th - 0.03, tz + 0.043), Vector3(0.12, 0.025, 0.05), Color(0.92, 0.92, 0.92))
		# specchietti
		var mz: float = cab[0][0] - 0.22
		var my := _interp(m["top"], mz) + 0.09
		var mx: float = sx * (_half_w(m, mz) + 0.07)
		_box(paint, Vector3(mx, my, mz), Vector3(0.08, 0.06, 0.05), Color.WHITE)
		_box(trim, Vector3(mx, my, mz - 0.052), Vector3(0.07, 0.05, 0.004), Color(0.35, 0.40, 0.45))
		# maniglie e linee delle porte
		var b_z: float = cab[2][0]
		var doors: Array = [cab[0][0] - 0.04, b_z]
		if name != "utilitaria":
			doors.append(cab[3][0] + 0.05)
		for dz in doors:
			var x0 := _half_w(m, dz) + 0.014
			var ytop := _interp(m["top"], dz) - 0.03
			var ybot: float = m["sill"] + 0.07
			_quad(trim, Vector3(sx * x0, ybot, dz - 0.006), Vector3(sx * x0, ybot, dz + 0.006),
					Vector3(sx * x0, ytop, dz + 0.006), Vector3(sx * x0, ytop, dz - 0.006), dark, Vector3(sx, 0, 0))
		for hz in [b_z + 0.12 if name != "furgoncino" else b_z + 0.10, b_z - 0.55]:
			if name == "utilitaria" and hz < b_z:
				continue
			var hy := _interp(m["top"], hz) - 0.11
			_box(gloss, Vector3(sx * (_half_w(m, hz) + 0.022), hy, hz), Vector3(0.012, 0.018, 0.08), Color(0.55, 0.56, 0.58))
		# fascia bassa scura lungo la soglia
		var s0 := zr + ARCH_R + 0.02
		var s1 := zf - ARCH_R - 0.02
		var sy: float = m["sill"] + 0.035
		var sxx := sx * (hw + 0.004)
		_quad(trim, Vector3(sxx, sy - 0.035, s0), Vector3(sxx, sy - 0.035, s1), Vector3(sxx, sy + 0.035, s1),
				Vector3(sxx, sy + 0.035, s0), dark, Vector3(sx, 0, 0))
	# griglia e presa d'aria
	_box(trim, Vector3(0, yl - 0.01, _front_z(m, 0.0, true) - 0.043), Vector3(hw - 0.56, 0.04, 0.05), black)
	_box(trim, Vector3(0, m["sill"] + 0.16, _front_z(m, 0.0, true) - 0.04), Vector3(hw - 0.45, 0.06, 0.05), dark)
	# targhe (bianche con le bande blu ai lati, come quelle italiane)
	for front in [true, false]:
		var pz := _front_z(m, 0.0, front)
		var py: float = m["sill"] + (0.24 if front else 0.33)
		var sgn := 1.0 if front else -1.0
		_box(trim, Vector3(0, py, pz + sgn * 0.012), Vector3(0.26, 0.055, 0.012), Color(0.93, 0.93, 0.92))
		for bx in [-0.235, 0.235]:
			_box(trim, Vector3(bx, py, pz + sgn * 0.016), Vector3(0.022, 0.055, 0.01), Color(0.10, 0.22, 0.60))
	# paraurti posteriore scuro in basso
	_box(trim, Vector3(0, m["sill"] + 0.05, _front_z(m, 0.0, false) + 0.04), Vector3(hw - 0.40, 0.05, 0.05), dark)

	var mesh := ArrayMesh.new()
	var mats := _materials()
	var idx := 0
	for st in [paint, glass, trim, gloss]:
		st.generate_normals()
		st.commit(mesh)
		mesh.surface_set_material(idx, mats[idx])
		idx += 1
	return mesh


static func _materials() -> Array:
	var p := StandardMaterial3D.new()  # sostituito per ogni auto col colore della vernice
	p.vertex_color_use_as_albedo = true
	var g := StandardMaterial3D.new()
	g.albedo_color = Color(0.05, 0.07, 0.09)
	g.metallic = 0.85
	g.roughness = 0.04
	g.cull_mode = BaseMaterial3D.CULL_DISABLED
	var t := StandardMaterial3D.new()
	t.vertex_color_use_as_albedo = true
	t.vertex_color_is_srgb = true
	t.roughness = 0.85
	t.cull_mode = BaseMaterial3D.CULL_DISABLED
	var s := StandardMaterial3D.new()
	s.vertex_color_use_as_albedo = true
	s.vertex_color_is_srgb = true
	s.roughness = 0.12
	s.metallic = 0.35
	return [p, g, t, s]


## Vernice metallizzata/pastello con trasparente (clearcoat): un materiale per auto.
static func paint_material(col: Color, metallic: bool) -> StandardMaterial3D:
	var p := StandardMaterial3D.new()
	p.vertex_color_use_as_albedo = true
	p.albedo_color = col
	p.metallic = 0.55 if metallic else 0.1
	p.roughness = 0.32 if metallic else 0.38
	p.clearcoat_enabled = true
	p.clearcoat = 1.0
	p.clearcoat_roughness = 0.08
	return p


## Sezione trasversale della scocca alla quota z: 10 punti attorno (fondo chiuso).
static func _ring(m: Dictionary, z: float, yb: float) -> PackedVector3Array:
	var hw := _half_w(m, z)
	var yt := _interp(m["top"], z)
	yb = minf(yb, yt - 0.08)
	var h := yt - yb
	var r := PackedVector3Array()
	var right := [
		Vector2(hw - 0.05, yb),
		Vector2(hw, yb + minf(0.07, h * 0.25)),
		Vector2(hw + 0.01, lerpf(yb, yt, 0.62)),
		Vector2(hw - 0.05, yt - 0.03),
		Vector2(hw - 0.20, yt),
	]
	for p in right:
		r.append(Vector3(p.x, p.y, z))
	for i in range(right.size() - 1, -1, -1):
		r.append(Vector3(-right[i].x, right[i].y, z))
	return r


## z del frontale (o del retro) alla distanza x dall'asse, seguendo gli angoli arrotondati.
static func _front_z(m: Dictionary, x: float, front: bool) -> float:
	var hl: float = m["L"] * 0.5
	var hw: float = m["W"] * 0.5
	var rc := 0.42 if front else 0.30
	var dx := x - (hw - rc)
	var back := 0.0
	if dx > 0.0:
		back = rc - sqrt(maxf(rc * rc - dx * dx, 0.0))
	return (hl - back) if front else -(hl - back)


# ---------------------------------------------------------------- primitive

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	st.set_color(col)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


static func _tri_o(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color, out: Vector3) -> void:
	# avvolgimento orario visto da fuori (convenzione di Godot), come _tri_n di map_builder
	if (b - a).cross(c - a).dot(out) > 0.0:
		_tri(st, a, c, b, col)
	else:
		_tri(st, a, b, c, col)


## Quad a-b-c-d con la faccia rivolta verso "out".
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, out: Vector3) -> void:
	_tri_o(st, a, b, c, col, out)
	_tri_o(st, a, c, d, col, out)


## Vetro incorniciato: anello esterno in vernice (montanti) e vetro al centro.
static func _framed(frame_st: SurfaceTool, glass_st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		inset: float, out: Vector3) -> void:
	var corners := [a, b, c, d]
	var mid := (a + b + c + d) * 0.25
	var inner: Array = []
	for p: Vector3 in corners:
		var to := mid - p
		var l := to.length()
		inner.append(p + to.normalized() * minf(inset * 1.3, l * 0.45) if l > 0.001 else p)
	for i in 4:
		var j := (i + 1) % 4
		_quad(frame_st, corners[i], corners[j], inner[j], inner[i], Color.WHITE, out)
	_quad(glass_st, inner[0], inner[1], inner[2], inner[3], Color.WHITE, out)


static func _box(st: SurfaceTool, c: Vector3, h: Vector3, col: Color) -> void:
	var v := [
		c + Vector3(-h.x, -h.y, -h.z), c + Vector3(h.x, -h.y, -h.z), c + Vector3(h.x, h.y, -h.z), c + Vector3(-h.x, h.y, -h.z),
		c + Vector3(-h.x, -h.y, h.z), c + Vector3(h.x, -h.y, h.z), c + Vector3(h.x, h.y, h.z), c + Vector3(-h.x, h.y, h.z),
	]
	st.set_smooth_group(-1)
	for f in [[0, 3, 2, 1], [4, 5, 6, 7], [0, 4, 7, 3], [1, 2, 6, 5], [3, 7, 6, 2], [0, 1, 5, 4]]:
		var fc: Vector3 = (v[f[0]] + v[f[1]] + v[f[2]] + v[f[3]]) * 0.25
		_quad(st, v[f[0]], v[f[1]], v[f[2]], v[f[3]], col, fc - c)


# ---------------------------------------------------------------- ruote

## Ruota con asse lungo X: pneumatico con spalla arrotondata e cerchio (a razze o con copricerchio).
static func _build_wheel(hubcap: bool) -> ArrayMesh:
	var rub := SurfaceTool.new()
	var rim := SurfaceTool.new()
	rub.begin(Mesh.PRIMITIVE_TRIANGLES)
	rim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 20
	var prof := [Vector2(-0.105, 0.24), Vector2(-0.12, 0.29), Vector2(-0.115, 0.335), Vector2(-0.09, 0.36),
			Vector2(0.09, 0.36), Vector2(0.115, 0.335), Vector2(0.12, 0.29), Vector2(0.105, 0.24)]
	var tyre := Color(0.07, 0.07, 0.07)
	rub.set_smooth_group(0)
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		for k in prof.size() - 1:
			var p: Vector2 = prof[k]
			var q: Vector2 = prof[k + 1]
			var v00 := Vector3(p.x, cos(a0) * p.y, sin(a0) * p.y)
			var v01 := Vector3(p.x, cos(a1) * p.y, sin(a1) * p.y)
			var v10 := Vector3(q.x, cos(a0) * q.y, sin(a0) * q.y)
			var v11 := Vector3(q.x, cos(a1) * q.y, sin(a1) * q.y)
			var o := (v00 + v11) * 0.5
			var nout := Vector3(o.x * 3.0, o.y, o.z)
			_quad(rub, v00, v10, v11, v01, tyre, nout)
	# cerchi su entrambe le facce
	var alloy := Color(0.72, 0.73, 0.75) if not hubcap else Color(0.62, 0.63, 0.65)
	var deep := Color(0.10, 0.10, 0.11)
	rim.set_smooth_group(-1)
	for side in [-1.0, 1.0]:
		var xo: float = side * 0.10
		var xi: float = side * 0.06
		for i in seg:
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			var c0 := Vector2(cos(a0), sin(a0))
			var c1 := Vector2(cos(a1), sin(a1))
			var spoke := hubcap or (i % 4 == 0)
			# mozzo
			_disc_tri(rim, side, Vector3(xo + side * 0.01, 0, 0), Vector3(xo, c0.x * 0.07, c0.y * 0.07),
					Vector3(xo, c1.x * 0.07, c1.y * 0.07), alloy.darkened(0.15))
			# razza o vuoto (incassato e scuro)
			var x_mid: float = xo if spoke else xi
			var col := alloy if spoke else deep
			_disc_quad(rim, side, Vector3(x_mid, c0.x * 0.07, c0.y * 0.07), Vector3(x_mid, c1.x * 0.07, c1.y * 0.07),
					Vector3(x_mid, c1.x * 0.215, c1.y * 0.215), Vector3(x_mid, c0.x * 0.215, c0.y * 0.215), col)
			# canale del cerchio
			_disc_quad(rim, side, Vector3(xo, c0.x * 0.215, c0.y * 0.215), Vector3(xo, c1.x * 0.215, c1.y * 0.215),
					Vector3(xo + side * 0.005, c1.x * 0.245, c1.y * 0.245), Vector3(xo + side * 0.005, c0.x * 0.245, c0.y * 0.245), alloy)
	var mesh := ArrayMesh.new()
	rub.generate_normals()
	rub.commit(mesh)
	rim.generate_normals()
	rim.commit(mesh)
	var mr := StandardMaterial3D.new()
	mr.vertex_color_use_as_albedo = true
	mr.vertex_color_is_srgb = true
	mr.roughness = 0.92
	var ma := StandardMaterial3D.new()
	ma.vertex_color_use_as_albedo = true
	ma.vertex_color_is_srgb = true
	ma.roughness = 0.3
	ma.metallic = 0.75
	ma.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mr)
	mesh.surface_set_material(1, ma)
	return mesh


static func _disc_tri(st: SurfaceTool, side: float, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	_tri_o(st, a, b, c, col, Vector3(side, 0, 0))


static func _disc_quad(st: SurfaceTool, side: float, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	_disc_tri(st, side, a, b, c, col)
	_disc_tri(st, side, a, c, d, col)
