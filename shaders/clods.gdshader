shader_type spatial;
// Clods and stones lying on loose soil near the camera. One MultiMesh covers a
// chunk with a fixed scatter of lumps. This shader stands each one on the
// ground, sizes it by how lumpy and loose the soil there is (nothing on grass,
// native ground or rolled fill) and gives it that soil's colour, all from the
// chunk's soil textures (see DigTerrain._update_soil_textures).
//
// When the ground under a lump rises or falls by a few centimetres it gets a
// new shape, size and place, so sliding soil looks like it is tumbling.

render_mode diffuse_burley, cull_back;

#include "marks.gdshaderinc"

uniform sampler2DArray soil_tex : filter_nearest, repeat_disable;
uniform sampler2DArray lump_tex : filter_linear, repeat_disable;
uniform sampler2DArray height_tex : filter_nearest, repeat_disable;
uniform float chunk_cells = 64.0;
uniform float cell_size = 0.125;
uniform float wetness = 0.0;
uniform float fade_start = 11.0; // m from the camera
uniform float fade_end = 18.0;
uniform float smallest = 0.02;   // m across
uniform float largest = 0.12;
uniform float tumble_step = 0.05; // m
instance uniform int layer = 0;

varying vec3 tint;

float height_at(ivec2 c) {
	return texelFetch(height_tex, ivec3(c, layer), 0).r;
}

// Height of the ground mesh, which splits each cell into two triangles.
float ground(vec2 p) {
	vec2 c = min(floor(p), vec2(chunk_cells - 1.0));
	vec2 f = p - c;
	ivec2 i = ivec2(c);
	float h10 = height_at(i + ivec2(1, 0));
	float h01 = height_at(i + ivec2(0, 1));
	if (f.x + f.y < 1.0) {
		float h00 = height_at(i);
		return h00 + (h10 - h00) * f.x + (h01 - h00) * f.y;
	}
	float h11 = height_at(i + ivec2(1, 1));
	return h11 + (h01 - h11) * (1.0 - f.x) + (h10 - h11) * (1.0 - f.y);
}

vec4 hash4(vec3 p) {
	vec4 q = fract(p.xyzx * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	q += dot(q, q.wzxy + 33.33);
	return fract((q.xxyz + q.yzzw) * q.zywx);
}

vec3 to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

void vertex() {
	vec2 home = INSTANCE_CUSTOM.xy * chunk_cells;
	float roll = floor(ground(home) / tumble_step + INSTANCE_CUSTOM.z);
	vec4 r = hash4(vec3(floor(INSTANCE_CUSTOM.xy * 4096.0) * 0.37, roll * 7.3 + INSTANCE_CUSTOM.w * 91.0));
	vec2 p = clamp(home + (r.xy - 0.5) * 1.5, vec2(0.0), vec2(chunk_cells));
	vec3 at = vec3((p + 0.5) / (chunk_cells + 1.0), float(layer));
	vec2 kind = texture(lump_tex, at).rg;
	// Mostly crumbs with the odd big clod.
	float size = mix(smallest, largest, pow(r.z, 3.0) * kind.x);
	size *= smoothstep(0.15, 0.6, kind.y) * smoothstep(0.12, 0.35, kind.x);
	vec3 pos = vec3(p.x * cell_size, ground(p), p.y * cell_size);
	vec3 world = (MODEL_MATRIX * vec4(pos, 1.0)).xyz;
	// Whatever drove over them pressed them in.
	vec3 mark = marks_place(world.xz);
	if (mark.z >= 0.0) {
		size *= 1.0 - smoothstep(0.05, 0.3, textureLod(marks_tex, mark, 1.0).g);
	}
	float away = distance(world, CAMERA_POSITION_WORLD);
	size *= 1.0 - smoothstep(fade_start, fade_end, away);
	// Any which way up, a bit squashed.
	float a = r.w * TAU;
	float b = r.x * TAU;
	mat3 turn = mat3(vec3(cos(a), 0.0, -sin(a)), vec3(0.0, 1.0, 0.0), vec3(sin(a), 0.0, cos(a)))
			* mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cos(b), sin(b)), vec3(0.0, -sin(b), cos(b)));
	vec3 squash = vec3(1.0, 0.75 + 0.4 * r.y, 0.8 + 0.4 * r.x);
	VERTEX = pos + turn * (VERTEX * squash) * size + vec3(0.0, size * 0.12, 0.0);
	NORMAL = normalize(turn * (NORMAL / squash));
	tint = to_linear(texture(soil_tex, at).rgb) * mix(0.55, 1.05, r.y) * mix(1.0, 0.55, wetness);
}

void fragment() {
	ALBEDO = tint;
	ROUGHNESS = mix(1.0, 0.6, wetness);
	SPECULAR = mix(0.15, 0.4, wetness);
}
