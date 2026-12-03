extends SceneTree
## Triangoli per parte del mondo (figli diretti della mappa raggruppati per nome/classe + materiale).
const MB := preload("res://scripts/map_builder.gd")

func _tris(n: Node) -> int:
	var mesh: Mesh = null
	var mult := 1
	if n is MeshInstance3D: mesh = n.mesh
	elif n is MultiMeshInstance3D and n.multimesh:
		mesh = n.multimesh.mesh
		mult = n.multimesh.instance_count
	var t := 0
	if mesh is ArrayMesh:
		for i in mesh.get_surface_count():
			var c: int = mesh.surface_get_array_index_len(i)
			if c == 0: c = mesh.surface_get_array_len(i)
			t += c / 3
	for c in n.get_children():
		t += _tris(c)
	return t * mult if mult > 1 else t

func _init() -> void:
	var map = MB.load_cache(MB.cache_key("res://data/osm_raw.json"))
	var groups := {}
	var shadow := {}
	var vr := {}
	for c in map.get_children():
		var k := String(c.name)
		if k.begins_with("@"):
			k = c.get_class()
			if c is MultiMeshInstance3D and c.multimesh and c.multimesh.mesh:
				k += " vr=%d" % int(c.visibility_range_end)
		var t := _tris(c)
		groups[k] = groups.get(k, 0) + t
		if c is GeometryInstance3D and c.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			shadow[k] = true
	var keys := groups.keys()
	keys.sort_custom(func(a, b): return groups[a] > groups[b])
	for k in keys.slice(0, 25):
		print("%10d tri  %s  %s" % [groups[k], "ombra" if shadow.has(k) else "     ", k])
	map.free()
	quit()
