extends Node
## Autoradio: brani presi da cartelle sul disco (MP3, OGG, WAV), niente musica dentro il gioco.
##
## Dove cerca (tutte quelle che esistono, nell'ordine):
##   - la variabile d'ambiente SAMBRO_RADIO (una cartella)
##   - la cartella "radio" accanto all'eseguibile del gioco
##   - la cartella "radio" del progetto (res://radio)
##   - user://radio (dati utente di Godot)
## Ogni sottocartella e' una stazione (il nome della cartella e' il nome della stazione); i file messi
## direttamente in "radio" formano la stazione "Radio Sambro". Il titolo mostrato e' il nome del file.
##
## Le stazioni vanno "in diretta": ognuna ha un suo orologio, quindi se cambi stazione e poi torni il
## brano e' andato avanti, come in una radio vera. I brani si caricano solo quando si sintonizza la
## stazione. In auto: Q o rotella giu' = stazione successiva, rotella su = precedente. L'ultima
## posizione e' "Radio spenta".

const EXTS := ["mp3", "ogg", "wav"]
const OFF_NAME := "Radio spenta"

var game: Node
var stations: Array = []  # {name, files: Array[String], streams: Array, lengths: Array, loaded, clock_offset}
var current := 0  # indice in stations; stations.size() = spenta
var on := false
var player: AudioStreamPlayer
var _track := -1
var _rng := RandomNumberGenerator.new()
var _fade_tw: Tween


func setup(game_node: Node) -> void:
	name = "Radio"
	game = game_node
	_rng.randomize()
	player = AudioStreamPlayer.new()
	player.bus = "Radio"
	add_child(player)
	player.finished.connect(_on_finished)
	scan()


func folders() -> Array:
	var out: Array = []
	var env := OS.get_environment("SAMBRO_RADIO")
	if env != "":
		out.append(env)
	out.append(OS.get_executable_path().get_base_dir().path_join("radio"))
	out.append(ProjectSettings.globalize_path("res://radio"))
	if OS.has_feature("web"):
		out.append("res://radio")  # nel gioco esportato la radio sta dentro il pacchetto
	out.append(ProjectSettings.globalize_path("user://radio"))
	return out


## Cerca le cartelle e prepara le stazioni (senza caricare l'audio).
func scan() -> void:
	stations.clear()
	var by_name := {}
	for root in folders():
		if not DirAccess.dir_exists_absolute(root):
			continue
		var loose := _audio_files(root)
		if not loose.is_empty():
			_add_files(by_name, "Radio Sambro", loose)
		var d := DirAccess.open(root)
		if d == null:
			continue
		for sub in d.get_directories():
			var files := _audio_files(root.path_join(sub))
			if not files.is_empty():
				_add_files(by_name, sub, files)
	var names := by_name.keys()
	names.sort()
	for n in names:
		var files: Array = by_name[n]
		_rng.seed = hash(n)
		files.shuffle()
		stations.append({"name": n, "files": files, "streams": [], "lengths": [], "loaded": false,
			"clock_offset": _rng.randf() * 3600.0})
	current = 0 if not stations.is_empty() else 0
	var total := 0
	for s in stations:
		total += s["files"].size()
	print("Radio: %d stazioni, %d brani" % [stations.size(), total])


func _add_files(by_name: Dictionary, n: String, files: Array) -> void:
	if not by_name.has(n):
		by_name[n] = []
	for f in files:
		if not by_name[n].has(f):
			by_name[n].append(f)


func _audio_files(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if f.get_extension().to_lower() in EXTS:
			out.append(dir.path_join(f))
	out.sort()
	return out


func _load_stream(path: String) -> AudioStream:
	match path.get_extension().to_lower():
		"mp3":
			return AudioStreamMP3.load_from_file(path)
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null


func _load_station(s: Dictionary) -> void:
	if s["loaded"]:
		return
	s["loaded"] = true
	var keep_files: Array = []
	for f in s["files"]:
		var st := _load_stream(f)
		if st == null or st.get_length() <= 0.5:
			push_warning("Radio: non riesco a leggere " + f)
			continue
		if st is AudioStreamMP3:
			(st as AudioStreamMP3).loop = false
		elif st is AudioStreamOggVorbis:
			(st as AudioStreamOggVorbis).loop = false
		keep_files.append(f)
		s["streams"].append(st)
		s["lengths"].append(st.get_length())
	s["files"] = keep_files


# ---------------------------------------------------------------- comandi

func enter_car() -> void:
	on = true
	if stations.is_empty():
		game.hud.show_radio(OFF_NAME, "Metti i brani MP3 nella cartella \"radio\" del gioco")
		return
	_tune(current)


func exit_car() -> void:
	on = false
	_fade_out()


## Stazione successiva (+1) o precedente (-1); dopo l'ultima c'e' "Radio spenta".
func step(dir: int) -> void:
	if not on:
		return
	var n := stations.size() + 1
	current = (current + dir + n) % n
	_tune(current)


func station_name() -> String:
	return stations[current]["name"] if current < stations.size() else OFF_NAME


func _tune(i: int) -> void:
	if i >= stations.size():
		_fade_out()
		_track = -1
		game.hud.show_radio(OFF_NAME, "")
		return
	var s: Dictionary = stations[i]
	_load_station(s)
	if s["streams"].is_empty():
		game.hud.show_radio(s["name"], "(nessun brano leggibile)")
		return
	# in diretta: dove e' arrivata la stazione secondo il suo orologio
	var total := 0.0
	for l in s["lengths"]:
		total += l
	var t := fmod(Time.get_ticks_msec() / 1000.0 + float(s["clock_offset"]), total)
	var k := 0
	while k < s["lengths"].size() - 1 and t > s["lengths"][k]:
		t -= s["lengths"][k]
		k += 1
	_play_track(s, k, t)


func _play_track(s: Dictionary, k: int, from: float) -> void:
	_track = k
	if _fade_tw:
		_fade_tw.kill()
	player.stream = s["streams"][k]
	player.volume_db = 0.0
	player.play(from)
	game.hud.show_radio(s["name"], _title(s["files"][k]))


func _on_finished() -> void:
	if not on or current >= stations.size() or _track < 0:
		return
	var s: Dictionary = stations[current]
	_play_track(s, (_track + 1) % s["streams"].size(), 0.0)


func _fade_out() -> void:
	if not player.playing:
		return
	if _fade_tw:
		_fade_tw.kill()
	_fade_tw = create_tween()
	_fade_tw.tween_property(player, "volume_db", -40.0, 0.6)
	_fade_tw.tween_callback(player.stop)


## "Artista - Titolo.mp3" -> "Artista - Titolo"; i trattini bassi diventano spazi.
func _title(path: String) -> String:
	return path.get_file().get_basename().replace("_", " ")
