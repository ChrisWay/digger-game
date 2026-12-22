class_name SoilLook
extends RefCounted
## What soil looks like close up: detail textures and clod shapes, all
## generated when the game starts, so there are no image files.
##
## Each texture holds a bumpy surface that tiles: the slope of the bumps in
## red and green, and their height in blue.

const TEXTURE_SIZE := 512

static var _lumps: ImageTexture
static var _grain: ImageTexture
static var _clod: ArrayMesh


## Rounded lumps with gaps between them, for loose soil.
static func lumps() -> ImageTexture:
	if _lumps == null:
		var n := FastNoiseLite.new()
		n.seed = 11
		n.noise_type = FastNoiseLite.TYPE_CELLULAR
		n.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
		n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		n.frequency = 0.03
		n.fractal_octaves = 3
		n.fractal_gain = 0.45
		n.domain_warp_enabled = true
		n.domain_warp_amplitude = 14.0
		n.domain_warp_frequency = 0.03
		_lumps = _detail(n, true, 7.0)
	return _lumps


## Fine, sharp grain: sand, crumbs and the texture on everything else.
static func grain() -> ImageTexture:
	if _grain == null:
		var n := FastNoiseLite.new()
		n.seed = 12
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX
		n.frequency = 0.05
		n.fractal_octaves = 5
		n.fractal_gain = 0.72
		_grain = _detail(n, false, 6.0)
	return _grain


static func _detail(noise: FastNoiseLite, invert: bool, bump: float) -> ImageTexture:
	var img := noise.get_seamless_image(TEXTURE_SIZE, TEXTURE_SIZE, invert)
	img.convert(Image.FORMAT_L8)
	var heights := img.get_data()
	img.convert(Image.FORMAT_RGBA8)
	img.bump_map_to_normal_map(bump)
	var data := img.get_data()
	for k in heights.size():
		data[k * 4 + 2] = heights[k]
	img = Image.create_from_data(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## A rough lump about 1 m across, with flat faces. Few triangles, as there are
## thousands of them.
static func clod_mesh() -> ArrayMesh:
	if _clod == null:
		var c: Array[Vector3] = [Vector3(0.52, 0.06, 0.1), Vector3(-0.47, -0.05, 0.12), Vector3(0.08, 0.4, -0.06),
				Vector3(-0.05, -0.4, 0.04), Vector3(-0.1, 0.08, 0.5), Vector3(0.12, -0.06, -0.5)]
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for f: Array in [[0, 2, 4], [4, 2, 1], [1, 2, 5], [5, 2, 0], [4, 3, 0], [1, 3, 4], [5, 3, 1], [0, 3, 5]]:
			var a := c[f[0]]
			var b := c[f[1]]
			var d := c[f[2]]
			var n := (d - a).cross(b - a).normalized()
			if n.dot(a + b + d) < 0.0:
				n = -n
				var s := b
				b = d
				d = s
			for v: Vector3 in [a, b, d]:
				st.set_normal(n)
				st.add_vertex(v)
		_clod = st.commit()
	return _clod


## Material for soil that isn't part of the ground (the load in a bucket or a
## truck). Set its albedo_color to the soil's colour.
static func load_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = 1.0
	m.metallic_specular = 0.2
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * 1.6
	m.normal_enabled = true
	m.normal_texture = lumps()
	m.normal_scale = 1.6
	m.ao_enabled = true
	m.ao_texture = lumps()
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	m.ao_light_affect = 0.7
	return m
