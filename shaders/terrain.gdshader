shader_type spatial;
// Terrain surface: colour comes from the per-vertex soil colour (material,
// loose vs native, grass) and gets procedural grain so close-up ground reads
// as soil rather than flat paint. Everything is computed from world
// position, so it stays put while the mesh is rebuilt.

render_mode diffuse_burley;

uniform float grain_scale = 9.0;
uniform float grain_strength = 0.22;
uniform float patch_scale = 0.35;
uniform float patch_strength = 0.12;
// 0 dry .. 1 soaked: wet soil is darker and shinier.
uniform float wetness = 0.0;

// Grade overlay for the active dig/level job (set by the job board). Inside
// the footprint the ground is tinted by how far it is from the target level:
// amber fading in over the last half metre above it with a contour line every
// grade_step, green on grade, orange a little below, red over-dug.
uniform bool grade_enabled = false;
uniform vec4 grade_rect = vec4(0.0); // world min x, min z, max x, max z
uniform float grade_level = 0.0;     // world y
uniform float grade_tol = 0.1;
uniform float grade_low = 0.25;
uniform float grade_step = 0.25;

varying vec3 world_pos;
varying vec3 world_normal;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int k = 0; k < 4; k++) {
		v += a * value_noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

// Returns the tint colour (rgb) and its strength (a) for the grade overlay.
vec4 grade_tint() {
	vec2 p = world_pos.xz;
	vec2 q = max(grade_rect.xy - p, p - grade_rect.zw);
	float outside = max(q.x, q.y); // < 0 inside the footprint
	// A painted line around the footprint, ~5 cm wide.
	float aa = max(fwidth(outside), 1e-4);
	float paint = 1.0 - smoothstep(0.025, 0.025 + aa, abs(outside));
	// Only on the ground surface, not down the pit walls.
	paint *= smoothstep(0.5, 0.8, world_normal.y);
	// Contours every grade_step above the level, so you can count them down.
	// Derivatives are taken outside the branches (they need uniform flow).
	float d = world_pos.y - grade_level;
	float s = d / grade_step;
	float fw = max(fwidth(s), 1e-4);
	float f = abs(fract(s + 0.5) - 0.5);
	float line = 1.0 - smoothstep(fw * 0.6, fw * 1.6, f);
	vec4 t = vec4(0.0);
	if (outside < 0.0) {
		if (d > grade_tol) {
			float near = 1.0 - smoothstep(grade_tol, 0.6, d);
			t = vec4(1.0, 0.78, 0.15, 0.5 * near);
			t.rgb = mix(t.rgb, vec3(0.97), line);
			t.a = max(t.a, line * 0.75);
		} else if (d >= -grade_tol) {
			t = vec4(0.2, 0.9, 0.3, 0.6);
		} else if (d >= -grade_low) {
			t = vec4(1.0, 0.45, 0.08, 0.6);
		} else {
			t = vec4(0.95, 0.08, 0.08, 0.65);
		}
	}
	vec3 paint_col = vec3(1.0, 0.95, 0.85);
	t.rgb = mix(t.rgb, paint_col, paint);
	t.a = max(t.a, paint * 0.85);
	return t;
}

void vertex() {
	// Vertex colours are authored in sRGB.
	vec3 c = COLOR.rgb;
	COLOR.rgb = mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Triplanar-ish: steep faces use the vertical planes so cut walls show
	// horizontal banding instead of stretched noise.
	vec3 n = abs(world_normal);
	float top = fbm(world_pos.xz * grain_scale);
	float side_x = fbm(vec2(world_pos.z * grain_scale, world_pos.y * grain_scale * 2.5));
	float side_z = fbm(vec2(world_pos.x * grain_scale, world_pos.y * grain_scale * 2.5));
	vec3 w = pow(n, vec3(4.0));
	w /= (w.x + w.y + w.z);
	float grain = side_x * w.x + top * w.y + side_z * w.z;
	float patches = fbm(world_pos.xz * patch_scale);
	vec3 base = COLOR.rgb;
	base *= 1.0 + (grain - 0.5) * grain_strength * 2.0;
	base *= 1.0 + (patches - 0.5) * patch_strength * 2.0;
	base *= mix(1.0, 0.55, wetness);
	if (grade_enabled) {
		vec4 g = grade_tint();
		base = mix(base, g.rgb, g.a);
		// A little glow so the colours still read in the pit's shadow.
		EMISSION = g.rgb * g.a * 0.12;
	}
	ALBEDO = base;
	ROUGHNESS = mix(0.92 + 0.08 * grain, 0.6 + 0.2 * grain, wetness);
	SPECULAR = mix(0.3, 0.45, wetness);
}
