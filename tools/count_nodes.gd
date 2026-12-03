extends SceneTree
## Istogramma dei nodi del mondo in cache: classe + nome senza numeri (diagnostica prestazioni web).
const MB := preload("res://scripts/map_builder.gd")

func _init() -> void:
	var map = MB.load_cache(MB.cache_key("res://data/osm_raw.json"))
	var hist := {}
	var surf := {}
	var verts := {}
	var stack: Array = [map]
	var re := RegEx.create_from_string("[0-9@]+")
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		var k := "%s %s" % [n.get_class(), re.sub(String(n.name), "", true)]
		hist[k] = hist.get(k, 0) + 1
		var mesh: Mesh = null
		if n is MeshInstance3D: mesh = n.mesh
		elif n is MultiMeshInstance3D and n.multimesh: mesh = n.multimesh.mesh
		if mesh:
			surf[k] = surf.get(k, 0) + mesh.get_surface_count()
			var v := 0
			for i in mesh.get_surface_count():
				if mesh is ArrayMesh: v += mesh.surface_get_array_len(i)
			if n is MultiMeshInstance3D: v *= n.multimesh.instance_count
			verts[k] = verts.get(k, 0) + v
	var keys := hist.keys()
	keys.sort_custom(func(a, b): return hist[a] > hist[b])
	for k in keys.slice(0, 30):
		print("%6d nodi %6d superfici %9d vertici  %s" % [hist[k], surf.get(k, 0), verts.get(k, 0), k])
	map.free()
	quit()
