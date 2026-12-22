shader_type spatial;
// A puff of dust (see SoilDust). Each one is only placed once: from when it
// was made, this works out where it has drifted to, how far it has spread and
// how much of it is left.

render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D grain_tex : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D lumps_tex : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform float now = 0.0;
uniform vec3 wind = vec3(0.35, 0.0, 0.2); // m/s

varying float thick;
varying vec2 shape;

void vertex() {
	// Custom data: time made, how long it lasts, a random number, size (m).
	float age = (now - INSTANCE_CUSTOM.x) / max(INSTANCE_CUSTOM.y, 0.001);
	float rnd = INSTANCE_CUSTOM.z;
	float size = INSTANCE_CUSTOM.w * mix(0.6, 2.2, sqrt(clamp(age, 0.0, 1.0)));
	if (age < 0.0 || age > 1.0) {
		size = 0.0;
	}
	float t = age * INSTANCE_CUSTOM.y;
	vec3 at = MODEL_MATRIX[3].xyz + wind * t + vec3(cos(rnd * 40.0), 0.0, sin(rnd * 40.0)) * 0.25 * sqrt(max(t, 0.0));
	at.y += INSTANCE_CUSTOM.w * 0.3 + 0.22 * sqrt(max(t, 0.0));
	float a = rnd * TAU + t * (rnd - 0.5) * 0.6;
	vec2 corner = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * VERTEX.xy * size;
	vec4 view = VIEW_MATRIX * vec4(at, 1.0);
	view.xy += corner;
	MODELVIEW_MATRIX = mat4(1.0);
	VERTEX = view.xyz;
	thick = COLOR.a * smoothstep(0.0, 0.08, age) * pow(1.0 - clamp(age, 0.0, 1.0), 1.5);
	shape = vec2(rnd * 7.0, rnd * 13.0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float round_edge = clamp(1.0 - dot(p, p), 0.0, 1.0);
	float wisps = texture(lumps_tex, UV * 0.35 + shape).b * 0.6 + texture(grain_tex, UV * 0.2 + shape).b * 0.5;
	// Fades out where it meets the ground instead of being cut off.
	float d = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float gap = VERTEX.z - behind.z / behind.w;
	ALBEDO = COLOR.rgb;
	ALPHA = thick * round_edge * smoothstep(0.1, 0.75, wisps * (0.5 + round_edge)) * smoothstep(0.0, 0.35, gap)
			* smoothstep(0.3, 1.2, -VERTEX.z);
}
