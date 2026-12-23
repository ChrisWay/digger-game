shader_type spatial;
// Terrain surface. Each vertex gives the soil's colour, how much grass still
// grows on it (alpha), how lumpy that soil is (UV.x) and how loose (UV.y).
// Bumps, crumbs and grass blades come from two tiling detail textures (see
// SoilLook), placed by world position, so they stay put while the mesh is
// rebuilt.
//
// Chunks near the camera also have their soil in a texture (one layer per
// chunk). It is sampled a little off to the side, by a random amount, so where
// two soils meet the edge is ragged instead of following the grid.

render_mode diffuse_burley;

#include "marks.gdshaderinc"

// Slope of the bumps in red and green, height in blue.
uniform sampler2D lumps_tex : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform sampler2D grain_tex : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform float lumps_scale = 0.75;  // tiles per metre
uniform float grain_scale = 1.9;
uniform vec3 grass_dark = vec3(0.012, 0.028, 0.004);
uniform vec3 grass_light = vec3(0.12, 0.2, 0.035);
uniform vec3 grass_dry = vec3(0.21, 0.19, 0.05);
uniform sampler2DArray soil_tex : filter_linear, repeat_disable;  // colour, grass
uniform sampler2DArray lump_tex : filter_linear, repeat_disable;  // lumpiness, looseness
uniform float chunk_cells = 64.0;
uniform float cell_size = 0.125;
uniform float ragged = 0.11; // m
// This chunk's layer in those, or -1 if it isn't in them.
instance uniform int layer = -1;
instance uniform vec2 chunk_corner = vec2(0.0);
uniform float patch_scale = 0.35;
uniform float patch_strength = 0.12;
// 0 dry .. 1 soaked: wet soil is darker and shinier.
uniform float wetness = 0.0;
// Depth of the water standing on the ground (see SiteWater), and where it is:
// soil under water and along the shore is soaked.
uniform sampler2D water_tex : filter_linear, repeat_disable, hint_default_black;
uniform float water_first = 0.0;
uniform float water_size = 1.0;
uniform float tread_depth = 0.022; // m, at its deepest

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
varying vec2 chunk_pos;  // cells from the chunk's corner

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

// Soil colours are given in sRGB.
vec3 to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

void vertex() {
	// Vertices line up with the texture's samples, counted from x = z = 0.
	chunk_pos = VERTEX.xz / cell_size - chunk_corner;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// A detail texture on the ground (seen from above) and on steep faces (seen
// from the side). Returns the bumps as a world-space tilt for the normal
// (xyz) and their height (w).
vec4 detail(sampler2D tex, float scale, vec3 w, vec3 pdx, vec3 pdy) {
	vec3 p = world_pos * scale;
	pdx *= scale;
	pdy *= scale;
	vec4 sum = vec4(0.0);
	if (w.y > 0.02) {
		vec3 t = textureGrad(tex, p.xz, pdx.xz, pdy.xz).rgb;
		sum += vec4(t.r * 2.0 - 1.0, 0.0, t.g * 2.0 - 1.0, t.b) * w.y;
	}
	if (w.x > 0.02) {
		vec3 t = textureGrad(tex, p.zy, pdx.zy, pdy.zy).rgb;
		sum += vec4(0.0, t.g * 2.0 - 1.0, t.r * 2.0 - 1.0, t.b) * w.x;
	}
	if (w.z > 0.02) {
		vec3 t = textureGrad(tex, p.xy, pdx.xy, pdy.xy).rgb;
		sum += vec4(t.r * 2.0 - 1.0, t.g * 2.0 - 1.0, 0.0, t.b) * w.z;
	}
	return sum;
}

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 w = pow(abs(n), vec3(4.0));
	w /= (w.x + w.y + w.z);
	vec3 pdx = dFdx(world_pos);
	vec3 pdy = dFdy(world_pos);
	float patches = fbm(world_pos.xz * patch_scale);
	vec4 grain = detail(grain_tex, grain_scale, w, pdx, pdy);
	vec4 lumps = detail(lumps_tex, lumps_scale, w, pdx, pdy);
	// Off to the side a bit, so the damp edge doesn't follow the water's grid.
	vec2 stray = (vec2(patches, fbm(world_pos.zx * 1.7)) - 0.5) * 0.3 + (vec2(grain.w, lumps.w) - 0.5) * 0.2;
	vec2 water_uv = (world_pos.xz + stray - water_first) / water_size + 0.5 / vec2(textureSize(water_tex, 0));
	float wet = max(wetness, smoothstep(0.0, 0.02, textureLod(water_tex, water_uv, 0.0).r));

	vec4 ground = COLOR;
	vec2 kind = UV;
	if (layer >= 0) {
		vec2 off = vec2(grain.w, texture(grain_tex, world_pos.zx * 0.7).b) - 0.5;
		off += (vec2(lumps.w, texture(lumps_tex, world_pos.zx * 0.6).b) - 0.5) * 1.2;
		// None at the chunk's edge, where the next chunk takes over.
		vec2 room = min(chunk_pos, chunk_cells - chunk_pos);
		off *= 2.0 * ragged / cell_size * smoothstep(0.0, 2.0, min(room.x, room.y));
		off *= mix(0.4, 1.0, w.y);  // a little goes a long way down a wall
		vec3 at = vec3((chunk_pos + off + 0.5) / (chunk_cells + 1.0), float(layer));
		ground = texture(soil_tex, at);
		kind = texture(lump_tex, at).rg;
	}
	ground.rgb = to_linear(ground.rgb);

	// Tracks and tyres: the print's own slopes, and how worn the ground is.
	vec2 mark = vec2(0.0);
	vec3 dent = vec3(0.0);
	// Off to the side by a blade or a crumb, so the edges aren't ruled lines.
	vec2 crumb = (vec2(grain.w, texture(grain_tex, world_pos.zx * 1.3).b) - 0.5) * 0.045;
	vec3 place = marks_place(world_pos.xz + crumb);
	if (place.z >= 0.0) {
		float per_metre = MARKS_INNER / (MARKS_INNER + 2.0 * MARKS_BORDER) / MARKS_TILE;
		vec2 mdx = pdx.xz * per_metre;
		vec2 mdy = pdy.xz * per_metre;
		float texel = 1.0 / (MARKS_INNER + 2.0 * MARKS_BORDER);
		mark = textureGrad(marks_tex, place, mdx, mdy).rg;
		float px = textureGrad(marks_tex, place + vec3(texel, 0.0, 0.0), mdx, mdy).r;
		float pz = textureGrad(marks_tex, place + vec3(0.0, texel, 0.0), mdx, mdy).r;
		dent = vec3(px - mark.x, 0.0, pz - mark.x) * tread_depth * MARKS_INNER / MARKS_TILE;
		mark *= smoothstep(0.3, 0.7, n.y);
	}

	// Bare soil: lumps with dark gaps where it is loose, fine grain all over.
	float lumpy = kind.x * mix(0.4, 1.0, kind.y) * (1.0 - 0.75 * smoothstep(0.0, 0.4, mark.y));
	vec3 soil = ground.rgb;
	soil *= 1.0 + (grain.w - 0.5) * 0.75;
	soil *= mix(1.0, 0.3 + 1.05 * lumps.w, lumpy);
	soil *= 1.0 + (patches - 0.5) * patch_strength * 2.0;
	vec3 tilt = grain.xyz * 0.45 + lumps.xyz * 1.8 * lumpy;
	// Packed soil is darker, and darkest down in the tread.
	soil *= (1.0 - 0.12 * smoothstep(0.0, 0.5, mark.y)) * (1.0 - 0.42 * mark.x);
	soil *= mix(1.0, 0.55, wet);

	// Grass: clumps of light and dark blades, drier in patches. It ends in a
	// ragged edge instead of fading into the soil.
	float blades = texture(grain_tex, world_pos.xz * vec2(3.1, 2.3)).b;
	float tufts = texture(lumps_tex, world_pos.zx * 0.37).b;
	float dry = smoothstep(0.42, 0.75, fbm(world_pos.xz * 0.11 + 7.0));
	vec3 grass = mix(grass_dark, grass_light, clamp(blades * 1.5 - 0.45 + (tufts - 0.5) * 0.3, 0.0, 1.0));
	grass = mix(grass, grass_dry, dry * 0.35 * blades);
	grass *= 1.0 + (patches - 0.5) * patch_strength * 3.0;
	// Flattened blades are paler, with dark dents where the tread dug in.
	grass = mix(grass, mix(grass_light, grass_dry, 0.55) * (0.5 + 0.6 * blades), 0.7 * smoothstep(0.0, 0.35, mark.y));
	grass *= 1.0 - 0.55 * mark.x;
	grass *= mix(1.0, 0.7, wet);
	float g = smoothstep(0.42, 0.58, ground.a + (blades - 0.5) * 0.6 * step(ground.a, 0.99));

	// Worn through to the soil, first where the tread presses.
	g *= 1.0 - smoothstep(0.42, 0.62, mark.y * 0.8 + mark.x * 0.22 + (blades - 0.5) * 0.45 * step(0.01, mark.y));

	vec3 base = mix(soil, grass, g);
	tilt = mix(tilt, grain.xyz * 0.9, g) + dent * mix(1.0, 0.7, g);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n + tilt), 0.0)).xyz);
	if (grade_enabled) {
		vec4 t = grade_tint();
		base = mix(base, t.rgb, t.a);
		// A little glow so the colours still read in the pit's shadow.
		EMISSION = t.rgb * t.a * 0.12;
	}
	ALBEDO = base;
	ROUGHNESS = mix(0.95, mix(0.45, 0.8, grain.w), wet * (1.0 - g * 0.6));
	SPECULAR = mix(0.2, 0.45, wet);
}
