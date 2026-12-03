shader_type spatial;
// Ciuffi d'erba che seguono la telecamera (scripts/grass_field.gd). Per ogni ciuffo:
// posizione sulla cella del mondo (stabile mentre la griglia si sposta), rotazione/scala/scarto
// casuali dalla cella, quota esatta dai triangoli del terreno, densita' dalla mappa (strade, cortili,
// case... = niente erba), colore dal terreno sotto con le punte piu' chiare, fiori nei prati, vento.

render_mode cull_disabled, diffuse_lambert_wrap;

uniform sampler2D height_tex : filter_nearest;
uniform sampler2D density_tex : filter_linear;
uniform sampler2D color_tex : source_color, filter_linear;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec2 grid_origin;
uniform vec2 grid_size;
uniform float grid_step = 4.0;
uniform float spacing = 0.42;
uniform float radius = 32.0;

varying vec3 base_col;
varying float flower;
varying vec3 wp;

float hash2(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hfetch(ivec2 c) {
	c = clamp(c, ivec2(0), ivec2(grid_size) - 1);
	return texelFetch(height_tex, c, 0).r;
}

// stessa divisione in triangoli della mesh del terreno (k, k+1, k+gnx+1) e (k, k+gnx+1, k+gnx)
float terrain_h(vec2 p) {
	vec2 f = (p - grid_origin) / grid_step;
	ivec2 c = ivec2(floor(f));
	vec2 t = clamp(f - vec2(c), 0.0, 1.0);
	float h00 = hfetch(c);
	float h10 = hfetch(c + ivec2(1, 0));
	float h01 = hfetch(c + ivec2(0, 1));
	float h11 = hfetch(c + ivec2(1, 1));
	if (t.x >= t.y) {
		return h00 + t.x * (h10 - h00) + t.y * (h11 - h10);
	}
	return h00 + t.y * (h01 - h00) + t.x * (h11 - h01);
}

void vertex() {
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 cell = floor(origin.xz / spacing + 0.5);
	float r1 = hash2(cell);
	float r2 = hash2(cell + 17.3);
	float r3 = hash2(cell + 41.7);
	vec2 jitter = (vec2(r1, r2) - 0.5) * spacing * 0.9;
	vec2 p = cell * spacing + jitter;
	vec2 uvg = (p - grid_origin) / grid_step;
	vec2 tuv = (uvg + 0.5) / grid_size;
	vec2 dens = texture(density_tex, tuv).rg;
	// densita': 0 = niente erba; macchie piu' fitte e piu' rade col rumore
	float patchy = texture(noise_tex, p * 0.05).r;
	float keep = step(r3, smoothstep(0.3, 1.0, dens.r) * (0.8 + 0.6 * patchy));
	// sfuma verso il bordo del cerchio attorno alla telecamera
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	float d = length(p - cam.xz);
	float fade = smoothstep(radius, radius * 0.55, d);
	float s = keep * fade * mix(0.7, 1.4, hash2(cell + 5.1)) * (0.75 + 0.6 * patchy);
	float ang = r1 * 6.2832;
	vec3 v = VERTEX;
	v.xz = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * v.xz;
	v *= s;
	// vento: solo le punte, onde che attraversano il prato
	float gust = sin(TIME * 1.7 + p.x * 0.35 + p.y * 0.21) * 0.5 + 0.5;
	v.xz += vec2(0.08, 0.05) * UV.y * UV.y * gust * s;
	float h = terrain_h(p);
	VERTEX = vec3(p.x - origin.x, h - origin.y, p.y - origin.z) + v;
	NORMAL = vec3(0.0, 1.0, 0.0);
	base_col = texture(color_tex, tuv).rgb;
	flower = dens.g * step(hash2(cell + 9.9), 0.05) * step(0.7, UV.x);  // un fiore ogni tanto
	wp = vec3(p.x, h, p.y);
}

void fragment() {
	float n1 = texture(noise_tex, wp.xz * 0.013).r;
	float n2 = texture(noise_tex, wp.xz * 0.11).r;
	float n3 = texture(noise_tex, wp.xz * 0.85).r;
	// come il terreno sotto (stessa formula di terrain.gdshader), base piu' scura e punte chiare/secche
	vec3 c = base_col * (0.80 + 0.26 * n1 + 0.14 * n2 + 0.10 * n3 - 0.12);
	vec3 tip = c * vec3(1.25, 1.2, 0.85);
	c = mix(c * 0.55, tip, smoothstep(0.0, 1.0, UV.y));
	if (flower > 0.5 && UV.y > 0.85) {
		float k = hash2(floor(wp.xz * 3.0));
		c = k < 0.4 ? vec3(0.85, 0.85, 0.80) : (k < 0.75 ? vec3(0.85, 0.70, 0.10) : vec3(0.45, 0.30, 0.65));
	}
	ALBEDO = c;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = c * 0.5;
}
