extends Control
## Menu iniziale e schermata di caricamento.
## "Inizia partita" crea la scena di gioco (scenes/main.tscn) dietro a questa schermata e ne mostra
## l'avanzamento; il mondo si genera la prima volta e poi viene ripreso dalla cache (map_builder.gd).

const GAME_SCENE := "res://scenes/main.tscn"
const MapBuilder := preload("res://scripts/map_builder.gd")
const Game := preload("res://scripts/game.gd")

const OCHRE := Color(0.93, 0.70, 0.32)
const CREAM := Color(0.98, 0.94, 0.86)
const DUSK_TOP := Color(0.10, 0.13, 0.22)
const DUSK_BOTTOM := Color(0.42, 0.30, 0.30)

var _menu_box: VBoxContainer
var _load_box: VBoxContainer
var _phase_label: Label
var _bar: ProgressBar
var _pct_label: Label
var _note_label: Label
var _clear_btn: Button
var _game: Node
var _ready_to_play := false
var _shown := 0.0  # avanzamento mostrato (insegue quello vero, per una barra senza scatti)
var _target := 0.0
var _t_start := 0
var _title: Label
var _col: VBoxContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	resized.connect(_layout)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var col := VBoxContainer.new()
	_col = col
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 10)
	col.custom_minimum_size = Vector2(520, 0)
	center.add_child(col)

	var title := _label("SAMBRO CITY", 84, OCHRE)
	_title = title
	title.add_theme_constant_override("outline_size", 14)
	title.add_theme_color_override("font_outline_color", Color(0.12, 0.07, 0.04))
	col.add_child(title)
	col.add_child(_label("San Benedetto Val di Sambro · Appennino bolognese", 22, CREAM))
	col.add_child(_spacer(36))

	# --- menu
	_menu_box = VBoxContainer.new()
	_menu_box.add_theme_constant_override("separation", 12)
	col.add_child(_menu_box)
	var start := _button("Inizia partita", true)
	start.pressed.connect(_start_game)
	_menu_box.add_child(start)
	_clear_btn = _button("Ricostruisci la mappa", false)
	_clear_btn.tooltip_text = "Cancella la mappa salvata: alla prossima partita viene generata di nuovo."
	_clear_btn.pressed.connect(_clear_cache)
	_menu_box.add_child(_clear_btn)
	if not OS.has_feature("web"):
		var quit := _button("Esci", false)
		quit.pressed.connect(func() -> void: get_tree().quit())
		_menu_box.add_child(quit)
	_note_label = _label("", 17, CREAM.darkened(0.15))
	_menu_box.add_child(_note_label)
	_update_cache_note()

	# --- caricamento
	_load_box = VBoxContainer.new()
	_load_box.add_theme_constant_override("separation", 10)
	_load_box.visible = false
	col.add_child(_load_box)
	_phase_label = _label("", 24, CREAM)
	_load_box.add_child(_phase_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(520, 26)
	_bar.show_percentage = false
	_bar.max_value = 1.0
	_bar.step = 0.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.45)
	bg.set_corner_radius_all(13)
	var fill := StyleBoxFlat.new()
	fill.bg_color = OCHRE
	fill.set_corner_radius_all(13)
	_bar.add_theme_stylebox_override("background", bg)
	_bar.add_theme_stylebox_override("fill", fill)
	_load_box.add_child(_bar)
	_pct_label = _label("", 18, CREAM.darkened(0.15))
	_load_box.add_child(_pct_label)

	var foot := _label("Mappa © OpenStreetMap contributors · Quote: DTM 5 m Regione Emilia-Romagna, AWS Terrain Tiles", 14, CREAM.darkened(0.35))
	foot.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	foot.offset_top = -34
	foot.offset_bottom = -12
	add_child(foot)
	start.grab_focus()
	_layout()
	if "--autostart" in OS.get_cmdline_user_args():
		_start_game.call_deferred()


## Schermi stretti (telefono, finestra laterale): titolo e barra si restringono.
func _layout() -> void:
	queue_redraw()
	if _title == null:
		return
	var w := size.x
	_title.add_theme_font_size_override("font_size", int(clampf(w / 8.5, 40.0, 84.0)))
	_col.custom_minimum_size.x = minf(520.0, w - 32.0)
	_bar.custom_minimum_size.x = minf(520.0, w - 32.0)
	for l in [_note_label, _pct_label, _phase_label]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = minf(520.0, w - 32.0)


func _update_cache_note() -> void:
	var has := MapBuilder.has_cache(MapBuilder.cache_key(Game.MAP_DATA))
	_clear_btn.disabled = not has
	if has:
		_note_label.text = "La mappa è già pronta: si carica in pochi secondi."
	else:
		_note_label.text = "La prima volta la mappa va costruita (circa un minuto), poi resta salvata."


func _clear_cache() -> void:
	MapBuilder.clear_cache()
	_update_cache_note()


func _start_game() -> void:
	_menu_box.visible = false
	_load_box.visible = true
	_t_start = Time.get_ticks_msec()
	_on_loading(0.0, "Preparo la partita")
	await get_tree().process_frame
	_game = (load(GAME_SCENE) as PackedScene).instantiate()
	_game.loading.connect(_on_loading)
	_game.world_ready.connect(_on_world_ready)
	get_tree().root.add_child(_game)


func _on_loading(frac: float, label: String) -> void:
	_target = maxf(_target, frac)
	if label != "":
		_phase_label.text = label + "…"


func _on_world_ready() -> void:
	_target = 1.0
	_shown = 1.0
	_bar.value = 1.0
	_ready_to_play = true
	_phase_label.text = "Benvenuto a San Benedetto!"
	_pct_label.text = "Clicca o premi un tasto per giocare"
	print("Pronto in %.1f s" % ((Time.get_ticks_msec() - _t_start) / 1000.0))
	# prove automatiche: godot -- --autostart [--quit-on-ready]
	if "--quit-on-ready" in OS.get_cmdline_user_args():
		get_tree().quit()
	elif "--autostart" in OS.get_cmdline_user_args():
		await get_tree().create_timer(1.0).timeout
		_begin_play()


func _process(delta: float) -> void:
	if _load_box.visible and not _ready_to_play:
		_shown = move_toward(_shown, _target, delta * maxf(0.5, (_target - _shown) * 5.0))
		_bar.value = _shown
		var secs := (Time.get_ticks_msec() - _t_start) / 1000.0
		_pct_label.text = "%d%%  ·  %d s" % [roundi(_shown * 100.0), int(secs)]
	elif _ready_to_play:
		_pct_label.modulate.a = 0.55 + 0.45 * sin(Time.get_ticks_msec() / 260.0)


func _input(event: InputEvent) -> void:
	if not _ready_to_play:
		return
	var go: bool = (event is InputEventKey and event.pressed and not event.echo) \
			or (event is InputEventMouseButton and event.pressed)
	if not go:
		return
	get_viewport().set_input_as_handled()
	_begin_play()


func _begin_play() -> void:
	_ready_to_play = false
	# il clic/tasto e' un gesto dell'utente: nel browser serve per bloccare il mouse e avviare l'audio
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_tree().current_scene = _game
	get_parent().queue_free()  # il CanvasLayer della scena menu


func _draw() -> void:
	# cielo al tramonto, colline dell'Appennino e il paese in controluce
	var sz := size
	var bands := 24
	for i in bands:
		var t := float(i) / bands
		draw_rect(Rect2(0, sz.y * t, sz.x, sz.y / bands + 1), DUSK_TOP.lerp(DUSK_BOTTOM, t))
	_hill(sz, 0.78, 0.05, 1.3, Color(0.20, 0.20, 0.27))
	_hill(sz, 0.84, 0.04, 2.1, Color(0.15, 0.17, 0.20))
	_town(sz)
	_hill(sz, 0.96, 0.025, 3.2, Color(0.08, 0.10, 0.11))
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0, 0, 0, 0.18))


func _hill(sz: Vector2, base: float, amp: float, freq: float, c: Color) -> void:
	var pts := PackedVector2Array([Vector2(0, sz.y)])
	for i in 65:
		var x := sz.x * i / 64.0
		var u := x / sz.x
		var y := sz.y * (base - amp * (sin(u * TAU * freq) * 0.6 + sin(u * TAU * freq * 2.7 + 1.3) * 0.4))
		pts.append(Vector2(x, y))
	pts.append(Vector2(sz.x, sz.y))
	draw_colored_polygon(pts, c)


func _town(sz: Vector2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var x := sz.x * 0.18
	var ground := sz.y * 0.93
	while x < sz.x * 0.84:
		var w := rng.randf_range(34, 70)
		var h := rng.randf_range(30, 70)
		var wall := Color(0.30, 0.20, 0.17).lerp(Color(0.40, 0.27, 0.20), rng.randf())
		draw_rect(Rect2(x, ground - h, w, h + 40), wall)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 4, ground - h), Vector2(x + w * 0.5, ground - h - 16),
				Vector2(x + w + 4, ground - h)]), Color(0.22, 0.12, 0.10))
		for fy in range(int(ground - h + 12), int(ground - 10), 22):
			for fx in range(int(x + 8), int(x + w - 10), 16):
				if rng.randf() < 0.45:
					draw_rect(Rect2(fx, fy, 7, 10), Color(1.0, 0.78, 0.42, 0.9))
		x += w + rng.randf_range(2, 14)
	# campanile
	var cx := sz.x * 0.52
	draw_rect(Rect2(cx, ground - 120, 22, 120), Color(0.27, 0.18, 0.15))
	draw_colored_polygon(PackedVector2Array([Vector2(cx - 4, ground - 120), Vector2(cx + 11, ground - 146),
			Vector2(cx + 26, ground - 120)]), Color(0.20, 0.11, 0.09))
	draw_rect(Rect2(cx + 6, ground - 110, 10, 14), Color(1.0, 0.78, 0.42, 0.9))


func _label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_constant_override("outline_size", 6)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	return l


func _button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(360, 58 if primary else 46)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.add_theme_font_size_override("font_size", 26 if primary else 20)
	var base := OCHRE if primary else Color(1, 1, 1, 0.10)
	var txt := Color(0.16, 0.09, 0.04) if primary else CREAM
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(10)
		sb.bg_color = base
		match st:
			"hover":
				sb.bg_color = base.lightened(0.15) if primary else Color(1, 1, 1, 0.2)
			"pressed":
				sb.bg_color = base.darkened(0.15)
			"focus":
				sb.draw_center = false
				sb.border_color = CREAM
				sb.set_border_width_all(2)
			"disabled":
				sb.bg_color = Color(1, 1, 1, 0.04)
		b.add_theme_stylebox_override(st, sb)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, txt)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.3))
	return b


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c
