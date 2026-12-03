shader_type spatial;
// Dettaglio procedurale sopra il colore dei vertici, in coordinate del mondo (nessuna texture esterna):
//   mode 0 asfalto   : grana fine, chiazze di rappezzi, leggera usura
//   mode 1 intonaco  : macchie larghe, colature verticali, grana; vetri e serramenti scuri restano puliti
//   mode 2 tetti     : coppi a file sfalsate lungo la falda, tegole di toni diversi; tetti piani a ghiaia
//   mode 3 pietra/cemento : grana e macchie (muri di sostegno, gradoni)
// Il colore di base resta quello dei vertici (sRGB), cosi' le schede degli edifici continuano a valere.

render_mode cull_disabled;

uniform int mode = 0;

varying vec3 wpos;
varying vec3 wnorm;

vec3 srgb_to_linear(vec3 c) {
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, step(c, vec3(0.04045)));
}

float hash2(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), u.x),
			mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return s;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base = srgb_to_linear(COLOR.rgb);
	vec3 col = base;
	float rough = 0.92;
	float metal = 0.0;
	float lum = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	vec3 n = normalize(wnorm);
	// coordinate di parete: orizzontale lungo il muro e verticale
	vec2 wall_uv = vec2(wpos.x * abs(n.z) + wpos.z * abs(n.x), wpos.y);

	if (mode == 0) {
		// asfalto: grana fine, granelli chiari, rappezzi piu' scuri, toni larghi
		// grana morbida che svanisce con la distanza (niente righe tratteggiate per aliasing)
		float fade = clamp(1.0 - length(fwidth(wpos.xz)) * 6.0, 0.0, 1.0);
		float grain = mix(0.5, vnoise(wpos.xz * 7.0), fade);
		float speck = smoothstep(0.82, 0.95, vnoise(wpos.xz * 11.0 + 7.0)) * fade;
		float patches = smoothstep(0.62, 0.70, fbm(wpos.xz * 0.06 + 3.1));
		float broad = fbm(wpos.xz * 0.25);
		col = base * (0.88 + 0.16 * broad + 0.07 * (grain - 0.5));
		col = mix(col, col * 0.72, patches * step(lum, 0.5));  // solo sull'asfalto, non sulle strisce
		col += vec3(0.018) * speck * step(lum, 0.5);
		rough = 0.88;
		if (UV2.y > 0.5 && UV2.x > 0.5) {
			// carreggiata con coordinate stradali: u = scostamento dal centro (m), v = distanza (m), UV2.x = meta' larghezza
			float u = UV.x;
			float v = UV.y;
			float hw = UV2.x;
			float pxr = length(fwidth(UV));
			float fr = clamp(1.0 - pxr * 10.0, 0.0, 1.0);
			// tracce delle ruote: due per corsia, piu' scure e lisce (lucide)
			float lane = hw > 2.3 ? hw * 0.5 : 0.0;
			float tr = 0.0;
			for (int s = -1; s <= 1; s += 2) {
				float lc = lane * float(s);
				tr = max(tr, exp(-pow((abs(u - lc) - 0.8) / 0.32, 2.0)));
			}
			col *= 1.0 - 0.10 * tr;
			rough -= 0.12 * tr;
			// bordi consumati e piu' chiari (polvere, ghiaino)
			float edge = smoothstep(hw - 0.6, hw, abs(u));
			col = mix(col, col * 1.18 + vec3(0.01), edge * (0.5 + 0.5 * vnoise(vec2(v * 0.8, u * 4.0))));
			// crepe longitudinali (vicino ai bordi e in mezzeria) e qualche crepa trasversale
			float cn = vnoise(vec2(v * 0.35, u * 2.5 + 11.0));
			float crack = (1.0 - smoothstep(0.0, 0.025, abs(cn - 0.5))) * smoothstep(0.55, 0.8, vnoise(vec2(v * 0.07, u * 0.5)));
			float tcn = vnoise(vec2(u * 0.8, v * 1.6 + 5.0));
			crack = max(crack, (1.0 - smoothstep(0.0, 0.02, abs(tcn - 0.5))) * step(0.82, hash2(vec2(floor(v / 9.0), 3.0))));
			col *= 1.0 - 0.45 * crack * fr * step(lum, 0.5);
			// rappezzi rettangolari (scavi per i sottoservizi): asfalto piu' scuro e nuovo
			float cellv = floor(v / 26.0);
			float rp = hash2(vec2(cellv, 7.0));
			if (rp > 0.55) {
				float a0 = cellv * 26.0 + hash2(vec2(cellv, 8.0)) * 14.0;
				float l = 1.5 + hash2(vec2(cellv, 9.0)) * 5.0;
				float c0 = (hash2(vec2(cellv, 10.0)) - 0.5) * hw * 1.4;
				float wdt = 0.6 + hash2(vec2(cellv, 11.0)) * 1.6;
				float inside = step(a0, v) * step(v, a0 + l) * step(abs(u - c0), wdt);
				col = mix(col, base * 0.78, inside * step(lum, 0.5));
				rough = mix(rough, 0.8, inside);
			}
			// tombini in ghisa (ogni ~35 m) con il disegno a griglia
			float cm = floor(v / 35.0);
			vec2 mc = vec2((hash2(vec2(cm, 1.0)) - 0.5) * hw, cm * 35.0 + 8.0 + hash2(vec2(cm, 2.0)) * 18.0);
			vec2 dm = vec2(u, v) - mc;
			float rm = length(dm);
			if (rm < 0.36 && hash2(vec2(cm, 4.0)) > 0.25) {
				float grid = step(0.5, fract(dm.x * 8.0)) * step(0.5, fract(dm.y * 8.0));
				vec3 iron = vec3(0.10, 0.10, 0.11) * (0.8 + 0.4 * grid);
				col = mix(col, iron, smoothstep(0.36, 0.33, rm));
				col *= mix(1.0, 0.6, smoothstep(0.30, 0.33, rm) * smoothstep(0.36, 0.33, rm));
				rough = mix(rough, 0.45, smoothstep(0.36, 0.33, rm));
				metal = 0.5 * smoothstep(0.36, 0.33, rm);
			}
			// caditoie a bordo strada (ogni ~22 m, sul lato a destra o a sinistra)
			float cd = floor(v / 22.0);
			float side = hash2(vec2(cd, 5.0)) > 0.5 ? 1.0 : -1.0;
			vec2 dc = vec2(u - side * (hw - 0.3), v - (cd * 22.0 + 11.0));
			if (abs(dc.x) < 0.2 && abs(dc.y) < 0.35) {
				float bars = step(0.45, fract(dc.y * 14.0));
				col = mix(vec3(0.06), vec3(0.16, 0.16, 0.17), bars);
				metal = 0.4;
				rough = 0.5;
			}
		}
	} else if (mode == 1) {
		// intonaco: solo sulle pareti chiare (i vetri e i serramenti scuri restano lisci)
		float k = smoothstep(0.25, 0.45, lum);
		float blot = fbm(wall_uv * vec2(0.35, 0.5));
		float streak = vnoise(vec2(wall_uv.x * 2.2, wall_uv.y * 0.12));
		float drip = smoothstep(0.55, 0.85, streak) * 0.12;
		float fadew = clamp(1.0 - length(fwidth(wall_uv)) * 6.0, 0.0, 1.0);
		float grain = (vnoise(wall_uv * 9.0) - 0.5) * fadew;
		vec3 plaster = base * (0.90 + 0.16 * blot + 0.035 * grain) - vec3(drip) * base;
		col = mix(base, plaster, k);
		rough = mix(0.35, 0.95, k);
		// vetri (scuri e azzurrati): lucidi e riflettenti, con un po' di variazione tra le lastre
		float glassy = (1.0 - k) * step(COLOR.r + 0.04, COLOR.b);
		rough = mix(rough, 0.06, glassy);
		metal = glassy * 0.6;
		col *= mix(1.0, 0.85 + 0.3 * hash2(floor(wall_uv * vec2(1.2, 0.8))), glassy);
	} else if (mode == 2) {
		float up = n.y;
		if (up > 0.97) {
			// tetto piano: ghiaia / guaina
			float g = mix(0.5, vnoise(wpos.xz * 5.0), clamp(1.0 - length(fwidth(wpos.xz)) * 6.0, 0.0, 1.0));
			col = base * (0.85 + 0.25 * g) * (0.9 + 0.15 * fbm(wpos.xz * 0.3));
		} else {
			// coppi: righe lungo la pendenza, canali curvi di traverso, file sfalsate
			vec2 dn = normalize(n.xz + vec2(1e-4));
			float along = dot(wpos.xz, dn) - wpos.y * 0.0;  // verso la gronda
			float across = dot(wpos.xz, vec2(-dn.y, dn.x));
			float row = floor(along / 0.42);
			float off = mod(row, 2.0) * 0.5;
			float cu = fract(across / 0.26 + off);
			float cv = fract(along / 0.42);
			float channel = 0.75 + 0.25 * sin(cu * 3.14159);       // dorso del coppo
			float overlap = 0.82 + 0.18 * smoothstep(0.0, 0.25, cv); // ombra della fila sopra
			float tile = hash2(vec2(floor(across / 0.26 + off), row));
			col = base * channel * overlap * (0.86 + 0.26 * tile);
			col *= 0.92 + 0.12 * fbm(wpos.xz * 0.4);  // licheni e sporco
		}
		rough = 0.85;
	} else if (mode == 4) {
		// marciapiedi, cordoli e strisce (COLOR.a dice il tipo; UV = scostamento e distanza lungo la via)
		float kind = COLOR.a;
		bool road_uv = UV2.y > 0.5;
		vec2 q = road_uv ? UV : wpos.xz;
		float pxs = length(fwidth(q));
		float fs = clamp(1.0 - pxs * 12.0, 0.0, 1.0);
		if (kind > 0.95) {
			col = base;  // altri dettagli (cartelli, ringhiere...): nessuna trama
			rough = 0.7;
		} else if (kind < 0.55) {
			// vernice: consumata a chiazze, piu' sporca dove passano le ruote
			float wear = smoothstep(0.35, 0.75, fbm(wpos.xz * 1.3));
			col = mix(base, base * vec3(0.45, 0.45, 0.47), wear * 0.55);
			rough = 0.6;
		} else if (kind < 0.65) {
			// cordolo in pietra: blocchi da ~1 m con giunti, grana di granito
			float j = 1.0 - smoothstep(0.0, 0.03, min(fract(q.y), 1.0 - fract(q.y)));
			float blk = hash2(vec2(floor(q.y), 1.0));
			float gr = vnoise(wpos.xz * 30.0 + wpos.y * 30.0) * fs;
			col = base * (0.88 + 0.14 * blk + 0.10 * (gr - 0.5)) * (1.0 - 0.35 * j * fs);
			rough = 0.75;
		} else if (kind < 0.75) {
			// porfido a cubetti (~10 cm) in file sfalsate, toni rossastri e grigi
			vec2 g = vec2(q.x / 0.1, q.y / 0.1);
			g.x += mod(floor(g.y), 2.0) * 0.5;
			vec2 id = floor(g);
			vec2 f = fract(g);
			float jn = 1.0 - smoothstep(0.06, 0.14, min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)));
			float h = hash2(id);
			vec3 tone = mix(vec3(0.85, 0.80, 0.85), vec3(1.15, 0.95, 0.85), h);
			col = mix(base * mix(vec3(1.0), tone, fs), base * 0.55, jn * fs);
			rough = 0.85;
		} else {
			// marciapiede in masselli autobloccanti 20x10 cm, posa a correre
			vec2 g = vec2(q.y / 0.2, q.x / 0.1);
			g.x += mod(floor(g.y), 2.0) * 0.5;
			vec2 id = floor(g);
			vec2 f = fract(g);
			float jn = 1.0 - smoothstep(0.03, 0.08, min(min(f.x, 1.0 - f.x) * 2.0, min(f.y, 1.0 - f.y)));
			float h = hash2(id);
			float stain = smoothstep(0.55, 0.8, fbm(wpos.xz * 0.5));
			col = base * (0.92 + 0.12 * h * fs) * (1.0 - 0.30 * jn * fs) * (1.0 - 0.15 * stain);
			rough = 0.9;
		}
	} else {
		float fades = clamp(1.0 - length(fwidth(wall_uv)) * 6.0, 0.0, 1.0);
		float grain = (vnoise(wall_uv * 6.0) - 0.5) * fades;
		float blot = fbm(wall_uv * 0.6 + wpos.xz * 0.1);
		col = base * (0.88 + 0.2 * blot + 0.06 * grain);
		rough = 0.95;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
}
