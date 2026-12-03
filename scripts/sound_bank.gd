extends RefCounted
## Suoni sintetizzati a codice all'avvio (nessun file audio esterno): rumore filtrato, onde e inviluppi.
## Ogni suono diventa un AudioStreamWAV a 16 bit; i suoni d'ambiente sono in loop senza scatti
## (la coda sfuma nell'inizio).
##
##   vento        foglie mosse dal vento (rumore filtrato con raffiche lente)        loop 6 s
##   paese        brusio lontano del paese (rombo basso + medio)                    loop 6 s
##   motore       motore a 4 cilindri al minimo (la tonalita' la cambia il pitch)   loop 1 s
##   uccello_0..5 cinguettii diversi (passeri, merli, cince)
##   campana      un rintocco di campana (parziali inarmoniche)
##   pugno        colpo sordo + schiocco
##   urto         lamiera che si piega, plastiche e vetri
##   esplosione   boato con coda lunga
##   clacson      due note insieme
##   passo        un passo sull'asfalto

const RATE := 22050

static var _bank := {}


static func get_sound(name: String) -> AudioStreamWAV:
	if _bank.is_empty():
		_build()
	return _bank.get(name)


static func names() -> Array:
	if _bank.is_empty():
		_build()
	return _bank.keys()


static func _build() -> void:
	var t0 := Time.get_ticks_msec()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	_bank["vento"] = _to_wav(_loop(_wind(rng, 6.5), 0.5), true)
	_bank["paese"] = _to_wav(_loop(_town(rng, 6.5), 0.5), true)
	_bank["motore"] = _to_wav(_loop(_engine(rng, 1.25), 0.25), true)
	for i in 6:
		_bank["uccello_%d" % i] = _to_wav(_bird(rng, i), false)
	_bank["campana"] = _to_wav(_bell(), false)
	_bank["pugno"] = _to_wav(_punch(rng), false)
	_bank["urto"] = _to_wav(_crash(rng), false)
	_bank["esplosione"] = _to_wav(_explosion(rng), false)
	_bank["clacson"] = _to_wav(_horn(), false)
	_bank["passo"] = _to_wav(_step(rng), false)
	print("Suoni: %d sintetizzati in %d ms" % [_bank.size(), Time.get_ticks_msec() - t0])


# ---------------------------------------------------------------- utilita'

static func _lp_a(fc: float) -> float:
	return 1.0 - exp(-TAU * fc / RATE)


static func _normalize(b: PackedFloat32Array, peak: float) -> PackedFloat32Array:
	var m := 0.0001
	for v in b:
		m = maxf(m, absf(v))
	var k := peak / m
	for i in b.size():
		b[i] *= k
	return b


## Loop senza scatti: gli ultimi "fade" secondi sfumano sopra l'inizio, poi si tagliano.
static func _loop(b: PackedFloat32Array, fade: float) -> PackedFloat32Array:
	var n := int(fade * RATE)
	var keep := b.size() - n
	var out := b.slice(0, keep)
	for i in n:
		var t := float(i) / n
		out[i] = b[i] * t + b[keep + i] * (1.0 - t)
	return out


static func _to_wav(b: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	if not loop:
		# niente "clic": 2 ms di entrata e 30 ms di uscita sfumati
		var fi := mini(int(0.002 * RATE), b.size())
		var fo := mini(int(0.03 * RATE), b.size())
		for i in fi:
			b[i] *= float(i) / fi
		for i in fo:
			b[b.size() - 1 - i] *= float(i) / fo
	var data := PackedByteArray()
	data.resize(b.size() * 2)
	for i in b.size():
		data.encode_s16(i * 2, int(clampf(b[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = b.size()
	return w


# ---------------------------------------------------------------- ambienti

static func _wind(rng: RandomNumberGenerator, sec: float) -> PackedFloat32Array:
	var n := int(sec * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lo := 0.0
	var lo2 := 0.0
	var hp := 0.0
	var a_lo := _lp_a(260.0)
	var a_r1 := _lp_a(3200.0)
	var a_r2 := _lp_a(700.0)
	var r1 := 0.0
	var gust := 0.0
	var gust_t := 0.0
	for i in n:
		var t := float(i) / RATE
		var x := rng.randf() * 2.0 - 1.0
		lo += a_lo * (x - lo)
		lo2 += a_lo * (lo - lo2)
		# fruscio delle foglie: banda 700-3200 Hz
		r1 += a_r1 * (x - r1)
		hp += a_r2 * (r1 - hp)
		var rustle := r1 - hp
		# raffiche: somma di onde lente + una raffica casuale ogni tanto
		if t > gust_t:
			gust_t = t + rng.randf_range(1.2, 3.0)
			gust = rng.randf_range(0.3, 1.0)
		var env := 0.45 + 0.25 * sin(t * TAU * 0.13) + 0.15 * sin(t * TAU * 0.41 + 1.0)
		var g := env * (0.6 + 0.4 * gust)
		b[i] = lo2 * 3.0 * env + rustle * 0.9 * g * g
	return _normalize(b, 0.55)


static func _town(rng: RandomNumberGenerator, sec: float) -> PackedFloat32Array:
	var n := int(sec * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var l1 := 0.0
	var l2 := 0.0
	var m1 := 0.0
	var m2 := 0.0
	var a1 := _lp_a(140.0)
	var a2 := _lp_a(600.0)
	var a3 := _lp_a(220.0)
	for i in n:
		var t := float(i) / RATE
		var x := rng.randf() * 2.0 - 1.0
		l1 += a1 * (x - l1)
		l2 += a1 * (l1 - l2)
		m1 += a2 * (x - m1)
		m2 += a3 * (m1 - m2)
		var mid := m1 - m2  # 220-600 Hz: voci e traffico lontani, impastati
		var env := 0.7 + 0.2 * sin(t * TAU * 0.09) + 0.1 * sin(t * TAU * 0.31)
		b[i] = l2 * 4.0 * env + mid * 0.6 * (0.6 + 0.4 * sin(t * TAU * 0.23 + 2.0))
	return _normalize(b, 0.5)


static func _engine(rng: RandomNumberGenerator, sec: float) -> PackedFloat32Array:
	# 4 cilindri a ~800 giri: scoppi a ~27 Hz; armoniche + rumore modulato dagli scoppi
	var n := int(sec * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var f := 27.0
	var nz := 0.0
	var a := _lp_a(900.0)
	for i in n:
		var t := float(i) / RATE
		var ph := t * f
		var fire := pow(0.5 + 0.5 * cos(ph * TAU), 6.0)  # impulso a ogni scoppio
		var tone := 0.0
		for h in [1, 2, 3, 4, 6]:
			tone += sin(ph * TAU * h + h) / h
		nz += a * ((rng.randf() * 2.0 - 1.0) - nz)
		b[i] = tone * 0.35 + fire * 0.5 + nz * fire * 1.5
	return _normalize(b, 0.6)


# ---------------------------------------------------------------- eventi

static func _bird(rng: RandomNumberGenerator, kind: int) -> PackedFloat32Array:
	var notes := rng.randi_range(2, 7)
	var gap := rng.randf_range(0.04, 0.14)
	var dur := rng.randf_range(0.05, 0.12)
	var f0 := rng.randf_range(2600.0, 4800.0)
	var sweep := rng.randf_range(-1800.0, 1500.0)
	var trill := kind % 3 == 0
	var total := notes * (dur + gap) + 0.1
	var n := int(total * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for k in notes:
		var st := k * (dur + gap)
		var fk := f0 * rng.randf_range(0.9, 1.1)
		var phase := 0.0
		var i0 := int(st * RATE)
		var cnt := int(dur * RATE)
		for i in cnt:
			var u := float(i) / cnt
			var f := fk + sweep * u
			phase += f / RATE
			var env := sin(u * PI)
			env *= env
			if trill:
				env *= 0.6 + 0.4 * sin(u * dur * TAU * 38.0)
			if i0 + i < n:
				b[i0 + i] += sin(phase * TAU) * env + 0.15 * sin(phase * TAU * 2.0) * env
	return _normalize(b, 0.5)


static func _bell() -> PackedFloat32Array:
	var n := int(4.5 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var base := 392.0  # sol
	var parts := [[0.5, 1.0, 0.9], [1.0, 0.8, 1.4], [1.19, 0.5, 1.9], [1.5, 0.35, 2.4], [2.0, 0.3, 2.9], [2.52, 0.2, 3.6], [3.0, 0.15, 4.5]]
	for i in n:
		var t := float(i) / RATE
		var s := 0.0
		for p in parts:
			s += sin(t * TAU * base * p[0]) * p[1] * exp(-t * p[2])
		var strike := exp(-t * 60.0) * sin(t * TAU * 1800.0) * 0.4
		b[i] = s + strike
	return _normalize(b, 0.7)


static func _punch(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := int(0.25 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	var a := _lp_a(1400.0)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := 60.0 + 80.0 * exp(-t * 30.0)
		ph += f / RATE
		lp += a * ((rng.randf() * 2.0 - 1.0) - lp)
		var thump := sin(ph * TAU) * exp(-t * 22.0)
		var smack := lp * exp(-t * 70.0) * 1.4
		var slap := (rng.randf() * 2.0 - 1.0) * exp(-t * 400.0) * 0.5
		b[i] = thump + smack + slap
	return _normalize(b, 0.85)


static func _crash(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := int(1.1 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var parts: Array = []
	for k in 7:
		parts.append([rng.randf_range(220.0, 2600.0), rng.randf_range(3.5, 9.0), rng.randf_range(0.3, 1.0)])
	var lp := 0.0
	var a := _lp_a(2500.0)
	var glass: Array = []
	for k in 25:
		glass.append([rng.randf_range(0.02, 0.6), rng.randf_range(3000.0, 7000.0)])
	for i in n:
		var t := float(i) / RATE
		var x := rng.randf() * 2.0 - 1.0
		lp += a * (x - lp)
		var s := lp * exp(-t * 9.0) * 2.0 + x * exp(-t * 40.0) * 0.6
		for p in parts:
			s += sin(t * TAU * p[0]) * exp(-t * p[1]) * p[2] * 0.35
		for gq in glass:
			var dt: float = t - gq[0]
			if dt > 0.0 and dt < 0.05:
				s += sin(dt * TAU * gq[1]) * exp(-dt * 120.0) * 0.25
		b[i] = s
	return _normalize(b, 0.9)


static func _explosion(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := int(3.0 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var l1 := 0.0
	var l2 := 0.0
	var a := _lp_a(420.0)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var x := rng.randf() * 2.0 - 1.0
		l1 += a * (x - l1)
		l2 += a * (l1 - l2)
		ph += (38.0 + 30.0 * exp(-t * 6.0)) / RATE
		var boom := sin(ph * TAU) * exp(-t * 2.6) * 0.9
		var rumble := l2 * 6.0 * exp(-t * 1.3)
		var crack := x * exp(-t * 25.0) * 0.8
		b[i] = boom + rumble + crack
	return _normalize(b, 0.95)


static func _horn() -> PackedFloat32Array:
	var n := int(0.6 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	var a := _lp_a(2200.0)
	for i in n:
		var t := float(i) / RATE
		var sq := signf(sin(t * TAU * 415.0)) + signf(sin(t * TAU * 520.0)) * 0.8
		lp += a * (sq - lp)
		var env := minf(t / 0.02, 1.0) * minf((0.6 - t) / 0.05, 1.0)
		b[i] = lp * env
	return _normalize(b, 0.6)


static func _step(rng: RandomNumberGenerator) -> PackedFloat32Array:
	var n := int(0.09 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	var a := _lp_a(1100.0)
	for i in n:
		var t := float(i) / RATE
		lp += a * ((rng.randf() * 2.0 - 1.0) - lp)
		b[i] = lp * exp(-t * 60.0) + sin(t * TAU * 120.0) * exp(-t * 80.0) * 0.4
	return _normalize(b, 0.5)
