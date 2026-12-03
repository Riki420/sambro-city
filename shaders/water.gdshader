shader_type spatial;
// Acqua di fiumi e torrenti: semitrasparente, piu' scura al centro dell'alveo, riflessi e
// increspature che scorrono nel verso della corrente (UV.y = distanza lungo il corso / larghezza).

render_mode blend_mix, cull_disabled, depth_draw_always, specular_schlick_ggx;

uniform sampler2D wave_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wave_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.10, 0.20, 0.21);
uniform vec3 shallow_color : source_color = vec3(0.30, 0.42, 0.36);
uniform float flow_speed = 0.6;

void fragment() {
	vec2 uv = UV;
	vec3 n1 = texture(wave_a, vec2(uv.x * 0.6, uv.y * 0.35 - TIME * flow_speed * 0.35)).rgb;
	vec3 n2 = texture(wave_b, vec2(uv.x * 0.9 + 0.37, uv.y * 0.6 - TIME * flow_speed * 0.55)).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5) * 2.0 - 1.0) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.7;
	float centre = smoothstep(0.0, 0.3, uv.x) * smoothstep(1.0, 0.7, uv.x);
	ALBEDO = mix(shallow_color, deep_color, centre);
	ALPHA = mix(0.45, 0.85, centre);
	ROUGHNESS = 0.05;
	METALLIC = 0.0;
	SPECULAR = 0.8;
}
