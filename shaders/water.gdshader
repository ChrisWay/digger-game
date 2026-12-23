shader_type spatial;
// Muddy water lying on the site (see WaterSurface). Every vertex is one column
// of the water grid, lifted to the level of the water there. A dry column beside
// water takes the level of that water, which puts the edge of the sheet inside the
// bank: the ground hides it, so the shoreline follows the ground.

render_mode cull_back, specular_schlick_ggx;

uniform sampler2D depth_tex : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D bed_tex : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D flow_x_tex : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D flow_z_tex : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D grain_tex : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D scene_depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform float cell = 0.25;
uniform float first = 0.0;
uniform float rain = 0.0;  // 0..1: rings where drops land
uniform vec3 mud : source_color = vec3(0.33, 0.25, 0.15);
uniform float murk = 4.5;  // how quickly the bottom disappears, 1/m
instance uniform vec2 corner = vec2(0.0);

const float WET = 0.004;

varying vec2 spot;   // world x, z
varying vec2 flow;   // m/s
varying vec3 slope;  // the surface's normal, without ripples

float level_at(ivec2 c, float otherwise) {
	float d = texelFetch(depth_tex, c, 0).r;
	return d > WET ? texelFetch(bed_tex, c, 0).r + d : otherwise;
}

void vertex() {
	ivec2 last = textureSize(depth_tex, 0) - 1;
	ivec2 c = min(ivec2(corner + round(VERTEX.xz / cell)), last);
	float d = texelFetch(depth_tex, c, 0).r;
	float bed = texelFetch(bed_tex, c, 0).r;
	float level = bed + d;
	flow = vec2(0.0);
	if (d > WET) {
		vec2 q = vec2(texelFetch(flow_x_tex, c, 0).r + texelFetch(flow_x_tex, max(c - ivec2(1, 0), ivec2(0)), 0).r,
				texelFetch(flow_z_tex, c, 0).r + texelFetch(flow_z_tex, max(c - ivec2(0, 1), ivec2(0)), 0).r) * 0.5;
		flow = clamp(q / max(d, 0.03), vec2(-2.0), vec2(2.0));
	} else {
		float sum = 0.0;
		float count = 0.0;
		for (int z = -1; z <= 1; z++) {
			for (int x = -1; x <= 1; x++) {
				float l = level_at(clamp(c + ivec2(x, z), ivec2(0), last), -1000.0);
				if (l > -999.0) {
					sum += l;
					count += 1.0;
				}
			}
		}
		level = min(count > 0.0 ? sum / count : bed - 0.3, bed - 0.02);
	}
	vec2 rise = vec2(0.0);
	if (d > WET) {
		rise.x = level_at(min(c + ivec2(1, 0), last), level) - level_at(max(c - ivec2(1, 0), ivec2(0)), level);
		rise.y = level_at(min(c + ivec2(0, 1), last), level) - level_at(max(c - ivec2(0, 1), ivec2(0)), level);
	}
	slope = normalize(vec3(-rise.x, 2.0 * cell, -rise.y));
	VERTEX.y = level;
	spot = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

vec2 bumps(vec2 p) {
	return (texture(grain_tex, p).rg - 0.5) * 2.0;
}

// Ripples carried along by the flow: two copies that take turns fading out and
// starting over, so they never stretch.
vec2 ripples(float speed) {
	vec2 wind = vec2(0.03, 0.017) * TIME;
	float a = fract(TIME * 0.6);
	float b = fract(TIME * 0.6 + 0.5);
	vec2 p = spot * 0.22;
	vec2 one = bumps(p + wind - flow * a * 0.35) + bumps(p * 2.3 - wind * 1.7 - flow * a * 0.8);
	vec2 two = bumps(p + wind + 0.37 - flow * b * 0.35) + bumps(p * 2.3 - wind * 1.7 + 0.71 - flow * b * 0.8);
	return mix(one, two, abs(a * 2.0 - 1.0)) * mix(0.02, 0.16, smoothstep(0.05, 1.2, speed));
}

vec3 hash3(vec2 p) {
	vec3 q = vec3(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)), dot(p, vec2(419.2, 371.9)));
	return fract(sin(q) * 43758.5453);
}

// Rings spreading from raindrops: one drop at a time in each square.
vec2 rings(vec2 p) {
	vec2 sum = vec2(0.0);
	for (int layer = 0; layer < 3; layer++) {
		vec2 q = p * 2.6 + float(layer) * vec2(5.3, 2.7);
		vec2 square = floor(q);
		vec3 r = hash3(square + float(layer) * 17.0);
		float t = TIME * (1.1 + r.z * 0.5) + r.z * 9.0;
		r = hash3(square + floor(t) * 3.1);
		float age = fract(t);
		vec2 off = fract(q) - mix(vec2(0.3), vec2(0.7), r.xy);
		float away = length(off);
		float ring = away - age * 0.3;
		float wave = sin(ring * 60.0) * exp(-ring * ring * 700.0) * (1.0 - age);
		sum += off / max(away, 0.01) * wave;
	}
	return sum;
}

float view_depth(vec2 uv, mat4 inv_projection) {
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, texture(scene_depth_tex, uv).r, 1.0);
	return -p.z / p.w;
}

void fragment() {
	float speed = length(flow);
	float near = 1.0 - smoothstep(12.0, 45.0, -VERTEX.z);
	vec2 bump = ripples(speed) * mix(0.35, 1.0, near);
	if (rain > 0.0) {
		bump += rings(spot) * 0.3 * rain * near;
	}
	vec3 smoothed = normalize(slope);
	vec3 n = normalize(smoothed + vec3(bump.x, 0.0, bump.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	// What lies under it, bent by the ripples unless that would pick up
	// something standing in front.
	float here = -VERTEX.z;
	vec2 uv = SCREEN_UV;
	float under = view_depth(uv, INV_PROJECTION_MATRIX) - here;
	vec2 bent = clamp(uv + (VIEW_MATRIX * vec4(n - smoothed, 0.0)).xy * 0.35 * clamp(under * 2.0, 0.0, 1.0) * near, vec2(0.001), vec2(0.999));
	float bent_under = view_depth(bent, INV_PROJECTION_MATRIX) - here;
	if (bent_under > 0.0) {
		uv = bent;
		under = bent_under;
	}
	float path = max(under, 0.0) * length(VERTEX) / here;
	float cloud = 1.0 - exp(-path * murk);
	vec3 below = textureLod(screen_tex, uv, 0.0).rgb;

	// Fast water is broken up and paler.
	float a = fract(TIME * 0.9);
	float b = fract(TIME * 0.9 + 0.5);
	float bubbles = mix(texture(grain_tex, spot * 0.6 - flow * a * 0.5).b,
			texture(grain_tex, spot * 0.6 + 0.43 - flow * b * 0.5).b, abs(a * 2.0 - 1.0));
	float froth = smoothstep(0.6, 1.7, speed) * smoothstep(0.42, 0.66, bubbles);
	vec3 tint = mix(mud, vec3(0.72, 0.64, 0.52), froth * 0.6);
	cloud = max(cloud, froth * 0.6);
	float glance = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 5.0);
	// The first centimetres fade in, so there is no hard line at the shore and a
	// film running over grass doesn't look like mist.
	float deep = path * abs((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).y);
	float shore = smoothstep(0.003, 0.035, deep);
	ALBEDO = tint * cloud * shore;
	EMISSION = below * (1.0 - cloud * shore) * (1.0 - glance * shore);
	ROUGHNESS = mix(1.0, mix(0.06, 0.5, froth), shore);
	SPECULAR = 0.5 * shore;
	METALLIC = 0.0;
}
