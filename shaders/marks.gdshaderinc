// Marks left by tracks, tyres and drums: how deep the tread pressed (x) and how
// worn the surface is (y). See GroundMarks, which keeps a picture for each tile of
// the site that has been driven on.

uniform sampler2DArray marks_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D marks_index : filter_nearest, repeat_disable, hint_default_black;
uniform vec2 marks_first = vec2(0.0);  // world x, z of the site's corner

const float MARKS_TILE = 4.0;    // m
const float MARKS_INNER = 240.0; // texels
const float MARKS_BORDER = 8.0;

// The picture for world position p (x, z), and where in it that is (z = layer,
// or -1 if nothing has driven there).
vec3 marks_place(vec2 p) {
	vec2 at = (p - marks_first) / MARKS_TILE;
	ivec2 tile = ivec2(floor(at));
	ivec2 size = textureSize(marks_index, 0);
	if (tile.x < 0 || tile.y < 0 || tile.x >= size.x || tile.y >= size.y) {
		return vec3(0.0, 0.0, -1.0);
	}
	// (Not called layer: the shaders have an instance uniform of that name, and
	// Godot would read that instead.)
	float picture = texelFetch(marks_index, tile, 0).r - 1.0;
	return vec3((fract(at) * MARKS_INNER + MARKS_BORDER) / (MARKS_INNER + 2.0 * MARKS_BORDER), picture);
}
