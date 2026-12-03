shader_type spatial;
// Terreno: colore di base dai vertici (prato, bosco, paese...) + dettaglio procedurale in coordinate
// mondo, senza texture esterne:
//  - prato: toni a piu' scale (zone piu' secche e gialle, zone piu' verdi e grasse), trifoglio scuro,
//    "fili d'erba" fini da vicino, chiazze di terra
//  - bosco (UV.y = 1): lettiera di foglie secche marroni tra il verde
//  - campi (UV.y = 0.5): file di coltivazione o sfalcio con direzione diversa per appezzamento
//  - roccia sui pendii ripidi: arenaria/marna a strati orizzontali (come nell'Appennino), proiezione
//    triplanare per non stirarla sulle pareti
//  - pavimentato (COLOR.a = 0): lastre e piccole variazioni, nessuna erba
// UV.x = roccia ammessa (0 sulle scarpate create dalle strade).

render_mode cull_back;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;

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

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base = srgb_to_linear(COLOR.rgb);
	float nature = COLOR.a;
	float forest = smoothstep(0.7, 1.0, UV.y);
	float field = 1.0 - abs(UV.y - 0.5) * 2.0;
	field = smoothstep(0.5, 1.0, field);
	float n0 = texture(noise_tex, wpos.xz * 0.0031).r;  // grandi zone
	float n1 = texture(noise_tex, wpos.xz * 0.013).r;
	float n2 = texture(noise_tex, wpos.xz * 0.11).r;
	float n3 = texture(noise_tex, wpos.xz * 0.85).r;
	// distanza in pixel: i dettagli fini svaniscono lontano (niente sfarfallio)
	float px = length(fwidth(wpos.xz));
	float near = clamp(1.0 - px * 8.0, 0.0, 1.0);

	vec3 col = base * (0.80 + 0.26 * n1 + 0.14 * n2 + 0.10 * n3 - 0.12);
	// zone piu' secche (giallo paglia) e zone piu' grasse (verde scuro)
	float dry = smoothstep(0.45, 0.75, n0 + (n1 - 0.5) * 0.4) * (1.0 - forest);
	col = mix(col, col * vec3(1.18, 1.05, 0.62), dry * 0.55 * nature);
	float lush = smoothstep(0.55, 0.30, n0) * (1.0 - forest);
	col = mix(col, col * vec3(0.80, 0.98, 0.78), lush * 0.4 * nature);
	// trifoglio e ciuffi piu' scuri (scala di 1-2 m)
	float clover = smoothstep(0.58, 0.72, n3 * 0.6 + n2 * 0.4);
	col *= mix(1.0, 0.82, clover * nature * (1.0 - forest));
	// fili d'erba: striature finissime, solo da vicino
	float blades = texture(noise_tex, wpos.xz * vec2(6.0, 2.3)).r * 0.5 + texture(noise_tex, wpos.zx * vec2(5.1, 1.9)).r * 0.5;
	col *= mix(1.0, 0.86 + 0.28 * blades, near * nature);
	// bosco: lettiera di foglie secche
	float litter = smoothstep(0.35, 0.65, n2 * 0.6 + n3 * 0.4);
	col = mix(col, srgb_to_linear(vec3(0.40, 0.29, 0.18)) * (0.75 + 0.4 * n3), forest * litter * 0.4 * nature);
	// campi: file di coltivazione con direzione per appezzamento (celle da ~60 m)
	vec2 cell = floor(wpos.xz / 60.0);
	float ang = hash2(cell) * 3.14159;
	float rows = sin(dot(wpos.xz, vec2(cos(ang), sin(ang))) * 3.14159 / 1.4);
	float fade_rows = clamp(1.0 - px * 1.5, 0.0, 1.0);
	col *= mix(1.0, 0.90 + 0.10 * rows, field * fade_rows * nature);
	col = mix(col, col * vec3(1.15, 1.02, 0.70), field * step(0.6, hash2(cell + 3.1)) * 0.5 * nature);
	// chiazze di terra nei prati
	float dirt = smoothstep(0.62, 0.80, n1 * 0.55 + n2 * 0.45) * nature;
	col = mix(col, srgb_to_linear(vec3(0.42, 0.34, 0.24)) * (0.8 + 0.3 * n3), dirt * 0.40);

	// roccia sui pendii ripidi: strati orizzontali, triplanare
	float slope = 1.0 - clamp(wnorm.y, 0.0, 1.0);
	float rock = smoothstep(0.22, 0.45, slope + (n2 - 0.5) * 0.12) * nature * UV.x;
	vec3 an = abs(wnorm);
	an /= (an.x + an.y + an.z);
	float rx = texture(noise_tex, wpos.zy * vec2(0.25, 0.9)).r;
	float rz = texture(noise_tex, wpos.xy * vec2(0.25, 0.9)).r;
	float ry = texture(noise_tex, wpos.xz * 0.25).r;
	float rn = rx * an.x + rz * an.z + ry * an.y;
	float strata = sin(wpos.y * 2.4 + rn * 5.0) * 0.5 + 0.5;
	vec3 rock_col = mix(srgb_to_linear(vec3(0.55, 0.50, 0.42)), srgb_to_linear(vec3(0.42, 0.40, 0.37)), strata);
	rock_col *= 0.75 + 0.45 * rn;
	col = mix(col, rock_col, rock);

	// pavimentato: lastre (1 m) e leggere variazioni, nessuna erba
	vec2 slab = floor(wpos.xz / vec2(1.0, 0.6));
	float joint = 1.0 - (step(0.04, fract(wpos.x)) * step(0.04, fract(wpos.z / 0.6)));
	vec3 paved = base * (0.90 + 0.10 * n3 + 0.08 * (hash2(slab) - 0.5)) * (1.0 - joint * 0.18 * near);
	col = mix(paved, col, nature);
	ALBEDO = col;
	ROUGHNESS = mix(0.85, 0.97, nature);
	NORMAL_MAP = texture(detail_normal, wpos.xz * 0.4).rgb;
	NORMAL_MAP_DEPTH = mix(0.25, 0.8, nature) + rock * 0.6;
}
