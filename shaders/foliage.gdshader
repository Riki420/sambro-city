shader_type spatial;
// Chiome degli alberi: colore dei vertici (gia' con l'occlusione) piu'
//  - una tinta diversa per ogni albero (dalla posizione dell'istanza nella MultiMesh)
//  - ciuffi di foglie in coordinate del mondo (chiaro/scuro), che svaniscono con la distanza
//  - luce che filtra dalle foglie (backlight) e un leggero ondeggiare col vento

render_mode cull_disabled, diffuse_lambert_wrap;

varying vec3 wpos;
varying float tint;

float hash2(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hash3(vec3 p) {
	return hash2(p.xy + p.z * 17.13);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), u.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), u.x), u.y);
	float b = mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), u.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), u.x), u.y);
	return mix(a, b, u.z);
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	tint = hash2(origin.xz * 0.37);
	// vento: piu' forte in alto, fase diversa per ogni albero
	float sway = max(VERTEX.y - 2.0, 0.0) * 0.012;
	float ph = TIME * 1.1 + tint * 6.28 + dot(VERTEX.xz, vec2(0.3, 0.2));
	VERTEX.x += sin(ph) * sway;
	VERTEX.z += cos(ph * 0.8) * sway * 0.6;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = mix(pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), COLOR.rgb / 12.92, step(COLOR.rgb, vec3(0.04045)));
	// tinta per albero: alcuni piu' gialli, altri piu' scuri e bluastri
	vec3 warm = vec3(1.10, 1.05, 0.80);
	vec3 cool = vec3(0.85, 0.95, 0.95);
	c *= mix(cool, warm, tint) * (0.85 + 0.3 * fract(tint * 7.3));
	// ciuffi di foglie
	float fade = clamp(1.0 - length(fwidth(wpos)) * 3.0, 0.0, 1.0);
	float clump = vnoise3(wpos * 1.6) * 0.65 + vnoise3(wpos * 4.1) * 0.35;
	c *= mix(1.0, 0.70 + 0.55 * clump, fade);
	ALBEDO = c;
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
	BACKLIGHT = c * 0.6;
}
