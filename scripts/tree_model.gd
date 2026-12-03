extends RefCounted
## Alberi generati a codice: latifoglie (faggio, roverella, castagno: chioma a ciuffi) e conifere
## (pino nero / abete dei rimboschimenti appenninici: palchi di rami a cono).
## Per ogni specie due mesh: "vicino" (tronco, rami, chioma a 5-6 ciuffi) e "lontano" (pochi triangoli).
## Base del tronco a y = 0; altezza ~8-10 m prima della scala dell'istanza.

const SPECIES := ["faggio", "roverella", "castagno", "conifera"]

static var _cache := {}


static func mesh(species: String, near: bool) -> ArrayMesh:
	var key := species + ("_n" if near else "_f")
	if not _cache.has(key):
		_cache[key] = _build(species, near)
	return _cache[key]


static func _build(species: String, near: bool) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(species)
	var bark := SurfaceTool.new()
	var leaf := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	leaf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bark_col := Color(0.30, 0.24, 0.18)
	if species == "faggio":
		bark_col = Color(0.48, 0.47, 0.44)  # corteccia liscia grigia
	elif species == "conifera":
		bark_col = Color(0.33, 0.22, 0.15)

	if species == "conifera":
		_cyl(bark, Vector3.ZERO, Vector3(0, 9.5, 0), 0.24, 0.05, 6 if near else 4, bark_col)
		var tiers := 6 if near else 3
		var sides := 10 if near else 6
		for t in tiers:
			var f := float(t) / tiers
			var y0 := lerpf(1.6, 7.2, f)
			var h := lerpf(3.2, 2.4, f) * (1.0 if near else 1.5)
			var r := lerpf(2.4, 0.9, f)
			_cone(leaf, y0, h, r, sides, rng, near,
					Color(0.10, 0.22, 0.11).lerp(Color(0.16, 0.30, 0.14), f))
	else:
		var trunk_h := 3.0 if species != "roverella" else 2.6
		var crown_c := Vector3(0, 5.4, 0)
		var crown_r := Vector3(2.7, 2.3, 2.7)
		var base_col := Color(0.25, 0.42, 0.16)
		if species == "roverella":
			crown_c = Vector3(0, 4.9, 0)
			crown_r = Vector3(3.0, 2.0, 3.0)  # quercia: chioma larga e bassa
			base_col = Color(0.24, 0.36, 0.15)
		elif species == "castagno":
			crown_c = Vector3(0, 5.6, 0)
			crown_r = Vector3(2.8, 2.5, 2.8)
			base_col = Color(0.22, 0.38, 0.13)
		_cyl(bark, Vector3.ZERO, Vector3(0.1, trunk_h + 0.6, 0.05), 0.26, 0.17, 7 if near else 4, bark_col)
		if near:
			# rami principali che salgono dentro la chioma
			for b in 4:
				var a := TAU * b / 4.0 + rng.randf() * 0.6
				var top := crown_c + Vector3(cos(a) * crown_r.x * 0.55, rng.randf_range(-0.2, 0.9), sin(a) * crown_r.z * 0.55)
				_cyl(bark, Vector3(0.05, trunk_h * 0.85, 0.02), top, 0.12, 0.04, 5, bark_col)
		# ciuffi: sfere irregolari attorno al centro della chioma
		var blobs := 6 if near else 3
		for b in blobs:
			var c := crown_c
			var r := crown_r.x * 0.62
			if b > 0 or not near:
				var a := TAU * b / blobs + rng.randf() * 0.7
				var up := rng.randf_range(-0.5, 0.7)
				c += Vector3(cos(a) * crown_r.x * 0.48, up * crown_r.y * 0.55, sin(a) * crown_r.z * 0.48)
				r = crown_r.x * rng.randf_range(0.48, 0.62)
				if not near:
					r *= 1.25
			_blob(leaf, c, r, crown_c, crown_r, 1 if near else 0, rng, base_col)

	var m := ArrayMesh.new()
	bark.generate_normals()
	bark.commit(m)
	leaf.commit(m)  # normali gia' impostate (morbide, dal centro della chioma)
	var bm := StandardMaterial3D.new()
	bm.vertex_color_use_as_albedo = true
	bm.vertex_color_is_srgb = true
	bm.roughness = 1.0
	m.surface_set_material(0, bm)
	var lm := ShaderMaterial.new()
	lm.shader = load("res://shaders/foliage.gdshader")
	m.surface_set_material(1, lm)
	return m


## Sfera geodetica deformata; normali che puntano fuori dal centro della chioma (luce morbida,
## niente sfaccettature) e colore piu' scuro in basso e all'interno (occlusione).
static func _blob(st: SurfaceTool, c: Vector3, r: float, crown_c: Vector3, crown_r: Vector3, subdiv: int,
		rng: RandomNumberGenerator, col: Color) -> void:
	var tris := _icosphere(subdiv)
	var jitter := {}
	for tri in tris:
		var pts: Array = []
		for v: Vector3 in tri:
			var k := v.snapped(Vector3(0.001, 0.001, 0.001))
			if not jitter.has(k):
				jitter[k] = rng.randf_range(0.82, 1.12)
			var p: Vector3 = c + v * r * jitter[k]
			p.y = maxf(p.y, crown_c.y - crown_r.y * 0.95)  # fondo della chioma un po' piatto
			pts.append(p)
		# avvolgimento orario visto da fuori (convenzione di Godot)
		var a: Vector3 = pts[0]
		var b: Vector3 = pts[1]
		var cc: Vector3 = pts[2]
		var mid := (a + b + cc) / 3.0
		if (b - a).cross(cc - a).dot(mid - c) > 0.0:
			var tmp := b
			b = cc
			cc = tmp
		for p: Vector3 in [a, b, cc]:
			var rel := (p - crown_c) / crown_r
			var n := ((p - crown_c).normalized() * 0.75 + (p - c).normalized() * 0.25).normalized()
			var ao := clampf(0.55 + 0.30 * rel.y + 0.25 * rel.length(), 0.4, 1.15)
			st.set_normal(n)
			st.set_color(Color(col.r * ao, col.g * ao, col.b * ao))
			st.add_vertex(p)


static func _icosphere(subdiv: int) -> Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v := [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	for i in v.size():
		v[i] = v[i].normalized()
	var f := [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2],
		[10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11],
		[6, 2, 10], [8, 6, 7], [9, 8, 1]]
	var tris: Array = []
	for fi in f:
		tris.append([v[fi[0]], v[fi[1]], v[fi[2]]])
	for s in subdiv:
		var out: Array = []
		for tr in tris:
			var a: Vector3 = tr[0]
			var b: Vector3 = tr[1]
			var c: Vector3 = tr[2]
			var ab := ((a + b) * 0.5).normalized()
			var bc := ((b + c) * 0.5).normalized()
			var ca := ((c + a) * 0.5).normalized()
			out.append_array([[a, ab, ca], [b, bc, ab], [c, ca, bc], [ab, bc, ca]])
		tris = out
	return tris


## Palco di conifera: cono con il bordo frastagliato e le punte dei rami che pendono.
static func _cone(st: SurfaceTool, y0: float, h: float, r: float, sides: int, rng: RandomNumberGenerator,
		near: bool, col: Color) -> void:
	var tip := Vector3(0, y0 + h, 0)
	var ring: Array = []
	for i in sides:
		var a := TAU * i / sides + rng.randf() * 0.2
		var rr := r * (1.0 if i % 2 == 0 or not near else 0.72)
		ring.append(Vector3(cos(a) * rr, y0 - (0.25 if i % 2 == 0 else 0.0), sin(a) * rr))
	var inner := Vector3(0, y0 + h * 0.18, 0)
	for i in sides:
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % sides]
		for tri in [[tip, a, b], [inner, b, a]]:
			var p0: Vector3 = tri[0]
			var p1: Vector3 = tri[1]
			var p2: Vector3 = tri[2]
			var mid := (p0 + p1 + p2) / 3.0
			var outv := Vector3(mid.x, 0.5 if tri[0] == tip else -0.6, mid.z)
			if (p1 - p0).cross(p2 - p0).dot(outv) > 0.0:
				var tmp := p1
				p1 = p2
				p2 = tmp
			for p: Vector3 in [p0, p1, p2]:
				var n := Vector3(p.x, maxf(p.y - y0, 0.0) * 0.6 + 0.3, p.z).normalized()
				var ao := 0.75 + 0.35 * clampf((p.y - y0) / h, 0.0, 1.0) if tri[0] == tip else 0.55
				st.set_normal(n)
				st.set_color(Color(col.r * ao, col.g * ao, col.b * ao))
				st.add_vertex(p)


static func _cyl(st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float, sides: int, col: Color) -> void:
	var axis := (b - a).normalized()
	var u := axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.FORWARD).normalized()
	var w := axis.cross(u)
	st.set_color(col)
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := u * cos(a0) + w * sin(a0)
		var d1 := u * cos(a1) + w * sin(a1)
		var p00 := a + d0 * ra
		var p01 := a + d1 * ra
		var p10 := b + d0 * rb
		var p11 := b + d1 * rb
		var out := d0 + d1
		for tri in [[p00, p10, p11], [p00, p11, p01]]:
			var x: Vector3 = tri[0]
			var y: Vector3 = tri[1]
			var z: Vector3 = tri[2]
			if (y - x).cross(z - x).dot(out) > 0.0:
				st.add_vertex(x)
				st.add_vertex(z)
				st.add_vertex(y)
			else:
				st.add_vertex(x)
				st.add_vertex(y)
				st.add_vertex(z)
