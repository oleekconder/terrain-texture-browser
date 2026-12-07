@tool
extends RefCounted
## Finds ordinary PBR texture sets (Color / Normal / Roughness / Height / AO ...) and packs
## them into the two files Terrain3D needs:
##   <name>_albedo_height.png  RGB albedo, A height
##   <name>_normal_rough.png   RGB normal (OpenGL, AO in its length), A roughness

const ContentDetect := preload("content_detect.gd")

const IMAGE_EXT := ["png", "jpg", "jpeg", "tga", "webp", "bmp", "exr"]
const PACKED_SUFFIXES := ["_albedo_height", "_normal_rough"]
const RAW_MAX_SIZE := 2048
## Folders with more unnamed images than this are not analysed (sprite sheets, UI art...)
const MAX_GUESS_FILES := 64
const DEFAULT_ROUGHNESS := 0.9

## Map kind -> accepted name endings (case-insensitive, after _ - . or space).
## Covers Poly Haven, ambientCG, Quixel Megascans, Poliigon, FreePBR, TextureCan, 3DTextures.me,
## cgbookcase, Substance export presets, Unity (URP/HDRP) and Unreal naming.
const ALIASES := {
	"color": ["basecolor", "base_color", "basecolour", "albedo", "albedotransparency", "diffuse", "colour",
			"color", "diff", "col", "alb", "basemap", "base_map", "maintex", "rgb"],
	"normal": ["normalgl", "normal_gl", "normal_opengl", "normalopengl", "normal_ogl", "normalogl", "nor_gl",
			"nrm_gl", "norm_gl", "gl_normal", "normal", "normalmap", "normal_map", "nrm", "nor", "norm", "nmap"],
	"normal_dx": ["normaldx", "normal_dx", "normal_directx", "normaldirectx", "nor_dx", "nrm_dx", "norm_dx",
			"dx_normal"],
	"height": ["displacement", "displace", "heightmap", "height_map", "height", "heigth", "disp", "bump",
			"bumpmap", "parallax"],
	"ao": ["ambientocclusion", "ambient_occlusion", "ambientocc", "occlusion", "ao", "occ", "ambocc"],
	"roughness": ["roughness", "rough", "rgh", "roughnessmap"],
	"smoothness": ["smoothness", "glossiness", "gloss", "smooth"],
	"mask": ["maskmap", "mask_map", "mask"],
	# channel-packed maps
	"orm": ["orm", "arm", "occlusionroughnessmetallic", "occlusion_roughness_metallic", "aorm", "ao_rough_metal",
			"aoroughnessmetallic"],
	"rma": ["rma", "roughnessmetallicao", "roughness_metallic_ao", "rmao"],
	"metsmooth": ["metallicsmoothness", "metallic_smoothness", "metalsmooth", "metallicgloss", "metallic_gloss"],
}
## One-letter Unreal-style endings, only accepted for names starting with T_ (T_Rock_D, T_Rock_N ...).
const SHORT_ALIASES := {
	"color": ["d", "bc", "c"],
	"normal": ["n"],
	"height": ["h"],
	"roughness": ["r"],
	"ao": ["o"],
}

const IMPORT_TEMPLATE := """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="%s"

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/normal_map=2
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/fix_alpha_border=false
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""


## Splits a file name into {base, kind, variant}. Returns {} if it is not a PBR map.
static func parse_name(file_name: String) -> Dictionary:
	if not IMAGE_EXT.has(file_name.get_extension().to_lower()):
		return {}
	var stem := file_name.get_basename()
	var low := stem.to_lower()
	for s in PACKED_SUFFIXES:
		if low.ends_with(s):
			return {}
	# drop trailing tags that are not part of the map type: _2k, -4K, _2048, _LOD0, _8bit, _16bit
	var tag_re := RegEx.new()
	tag_re.compile("[_\\-\\. ](\\d+k|256|512|1024|2048|4096|8192|lod\\d+|\\d+bit|png|jpg|tga)$")
	for _i in 3:
		var rm := tag_re.search(low)
		if rm == null:
			break
		stem = stem.substr(0, rm.get_start())
		low = low.substr(0, rm.get_start())
	# Poliigon colour variants: _COL_VAR2 -> colour variant 2
	var var_re := RegEx.new()
	var_re.compile("[_\\-]var(\\d+)$")
	var pre_variant := ""
	var vm := var_re.search(low)
	if vm != null:
		pre_variant = vm.get_string(1)
		stem = stem.substr(0, vm.get_start())
		low = low.substr(0, vm.get_start())
	var hit := _match_suffix(low)
	var variant := pre_variant if (not hit.is_empty() and hit[0] == "color") else ""
	if hit.is_empty():
		# colour variants such as Ground5_Color2, or bit depth such as DISP16
		var digits_re := RegEx.new()
		digits_re.compile("\\d+$")
		var dm := digits_re.search(low)
		if dm != null:
			var trimmed := low.substr(0, dm.get_start())
			var hit2 := _match_suffix(trimmed)
			if not hit2.is_empty():
				hit = hit2
				if hit2[0] == "color":
					variant = dm.get_string()
				stem = stem.substr(0, dm.get_start())
				low = trimmed
	if hit.is_empty():
		return {}
	var base := stem.substr(0, stem.length() - int(hit[1]) - 1)
	if base == "":
		return {}
	return {"base": base, "kind": hit[0], "variant": variant}


static func _match_suffix(low_in: String) -> Array:
	# treat - . and space like _ so "normal-ogl" matches "normal_ogl" (same length, slicing stays valid)
	var low := low_in.replace("-", "_").replace(".", "_").replace(" ", "_")
	var best_kind := ""
	var best_len := 0
	var tables: Array = [ALIASES]
	if low.begins_with("t_"):
		tables.append(SHORT_ALIASES)
	for table in tables:
		for kind in table:
			for a in table[kind]:
				var al: int = a.length()
				if al > best_len and low.length() > al + 1 and low.ends_with(a):
					if low[low.length() - al - 1] == "_":
						best_kind = kind
						best_len = al
	if best_kind == "":
		return []
	return [best_kind, best_len]


## Scans `root` recursively. Returns Array of {name, dir, maps: {kind: path}}.
static func find_raw_sets(root: String, skip_prefixes: Array) -> Array:
	var out: Array = []
	_scan(root, skip_prefixes, out)
	return out


static func _scan(dir: String, skip_prefixes: Array, out: Array) -> void:
	for p in skip_prefixes:
		if dir.begins_with(p):
			return
	var groups := {}       # base -> {kind: path}
	var unknown := {}      # loose key -> [paths] for images whose names say nothing
	for f in DirAccess.get_files_at(dir):
		var info := parse_name(f)
		if info.is_empty():
			if _is_plain_image(f):
				var lk := _loose_key(f.get_basename())
				if not unknown.has(lk):
					unknown[lk] = []
				unknown[lk].append(dir.path_join(f))
			continue
		var key: String = info.base
		if not groups.has(key):
			groups[key] = {}
		var kind: String = info.kind
		if kind == "color" and info.variant != "":
			kind = "color" + str(info.variant)
		groups[key][kind] = dir.path_join(f)

	var guessed := {}      # base -> {path: kind} filled in from the pixels
	# named sets that miss their colour or normal: look at same-named files the names did not explain
	for base in groups:
		var lk := str(base).to_lower()
		if not unknown.has(lk):
			continue
		var maps: Dictionary = groups[base]
		var has_color := false
		for k in maps:
			if str(k).begins_with("color"):
				has_color = true
		if has_color and (maps.has("normal") or maps.has("normal_dx")):
			continue
		var res := ContentDetect.classify_set(maps.values() + unknown[lk])
		var g := {}
		for p in unknown[lk]:
			var kind: String = res.kinds.get(p, "")
			if kind == "normal" and res.convention == "DirectX":
				kind = "normal_dx"
			elif kind == "packed":
				kind = res.packed[p]
			if kind in ["color", "normal", "normal_dx", "height", "ao", "roughness", "mask", "orm"] and not maps.has(kind):
				maps[kind] = p
				g[p] = kind
		if not g.is_empty():
			guessed[base] = g
		unknown.erase(lk)
	# no names at all: group by shared name start, or take the whole folder as one material
	var loose: Array = []
	var n_unknown := 0
	for lk in unknown:
		n_unknown += unknown[lk].size()
	for lk in unknown:
		if unknown[lk].size() >= 2 and unknown[lk].size() <= 8 and n_unknown <= MAX_GUESS_FILES:
			loose.append(unknown[lk])
	if loose.is_empty() and groups.is_empty():
		var all: Array = []
		for lk in unknown:
			all += unknown[lk]
		if all.size() >= 2 and all.size() <= 8:
			loose.append(all)
	for paths in loose:
		var res := ContentDetect.classify_set(paths)
		var sets := ContentDetect.to_maps(res)
		var nm := _common_name(paths)
		if nm == "":
			nm = dir.get_file() if dir.get_file() != "" else "Material"
		for i in sets.size():
			var m: Dictionary = sets[i]
			if not (m.has("normal") or m.has("normal_dx") or m.has("height")):
				continue       # a lone picture, not a material
			var g := {}
			for k in m:
				g[m[k]] = k
			out.append({"name": nm + ("_%d" % (i + 1) if sets.size() > 1 else ""), "dir": dir, "maps": m,
					"guessed": g})

	for base in groups:
		var maps: Dictionary = groups[base]
		var colors: Array = []
		for k in maps.keys():
			if str(k).begins_with("color"):
				colors.append(k)
		colors.sort()
		for ck in colors:
			var m := {}
			for k in maps:
				if not str(k).begins_with("color"):
					m[k] = maps[k]
			m["color"] = maps[ck]
			var nm := str(base).trim_prefix("T_")
			if ck != "color":
				nm += "_" + str(ck).substr(5)
			out.append({"name": nm, "dir": dir, "maps": m, "guessed": guessed.get(base, {})})
	_apply_overrides(dir, out)
	for sub in DirAccess.get_directories_at(dir):
		_scan(dir.path_join(sub), skip_prefixes, out)


# ---------------------------------------------------------------- manual choices

## Per-folder file with the map types the user picked by hand. Travels with the textures.
const OVERRIDE_FILE := "terrain_browser.json"
## What the user can pick for a file, in menu order. "" = not used.
const MANUAL_KINDS := ["", "color", "normal", "height", "ao", "roughness", "mask", "orm", "rma", "metsmooth"]
const MANUAL_LABELS := ["- not used -", "Colour (albedo)", "Normal", "Height", "AO", "Roughness",
		"Mask (HDRP: G=AO, A=smoothness)", "ORM (R=AO, G=rough, B=metal)", "RMA (R=rough, G=metal, B=AO)",
		"Metallic + smoothness in A (Unity)"]


static func load_overrides(dir: String) -> Dictionary:
	var path := dir.path_join(OVERRIDE_FILE)
	if not FileAccess.file_exists(path):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data is Dictionary and data.get("sets") is Dictionary:
		return data["sets"]
	return {}


## data: {"maps": {kind: file name}, "directx": bool, "smoothness": bool}; empty data removes the entry.
static func save_override(dir: String, set_name: String, data: Dictionary) -> Error:
	var sets := load_overrides(dir)
	if data.is_empty():
		sets.erase(set_name)
	else:
		sets[set_name] = data
	var path := dir.path_join(OVERRIDE_FILE)
	if sets.is_empty():
		if FileAccess.file_exists(path):
			return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return OK
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify({"version": 1, "sets": sets}, "\t"))
	f.close()
	return OK


## Turns a saved choice into packer maps {kind: path}. Files that are gone are skipped.
static func override_maps(dir: String, data: Dictionary) -> Dictionary:
	var maps := {}
	var src: Dictionary = data.get("maps", {})
	for kind in src:
		var p := dir.path_join(str(src[kind]))
		if not FileAccess.file_exists(p):
			continue
		var k := str(kind)
		if k == "normal" and data.get("directx", false):
			k = "normal_dx"
		elif k == "roughness" and data.get("smoothness", false):
			k = "smoothness"
		maps[k] = p
	return maps


static func _apply_overrides(dir: String, out: Array) -> void:
	var ov := load_overrides(dir)
	if ov.is_empty():
		return
	var done := {}
	for item in out:
		if item.dir == dir and ov.has(item.name):
			var m := override_maps(dir, ov[item.name])
			if m.has("color"):
				item.maps = m
				item.guessed = {}
				item.manual = true
			done[item.name] = true
	# sets that only exist because the user put them together by hand
	for set_name in ov:
		if done.has(set_name):
			continue
		var m := override_maps(dir, ov[set_name])
		if m.has("color"):
			out.append({"name": set_name, "dir": dir, "maps": m, "guessed": {}, "manual": true})


static func _is_plain_image(file_name: String) -> bool:
	if not IMAGE_EXT.has(file_name.get_extension().to_lower()):
		return false
	var low := file_name.get_basename().to_lower()
	for s in PACKED_SUFFIXES:
		if low.ends_with(s):
			return false
	return true


## "Rock01_tex_a" -> "rock01_tex": files differing only in their last word belong together.
static func _loose_key(stem: String) -> String:
	var re := RegEx.new()
	re.compile("[_\\-\\. ]+[^_\\-\\. ]*$")
	var low := stem.to_lower()
	var m := re.search(low)
	return low.substr(0, m.get_start()) if m != null and m.get_start() > 0 else low


static func _common_name(paths: Array) -> String:
	var first: String = str(paths[0]).get_file().get_basename()
	var n := first.length()
	for p in paths:
		var s: String = str(p).get_file().get_basename()
		var i := 0
		while i < mini(n, s.length()) and s[i].to_lower() == first[i].to_lower():
			i += 1
		n = i
	var nm := first.substr(0, n)
	while nm != "" and nm[nm.length() - 1] in ["_", "-", ".", " "]:
		nm = nm.substr(0, nm.length() - 1)
	return nm.trim_prefix("T_")


## Calls a static Terrain3DUtil method without a hard dependency on the class at parse time.
static func t3d_util(method: String, args: Array) -> Variant:
	if not ClassDB.class_exists("Terrain3DUtil"):
		push_error("[Terrain Texture Browser] Terrain3D is not installed or not enabled")
		return null
	if ClassDB.has_method("class_call_static"):
		return ClassDB.callv("class_call_static", ["Terrain3DUtil", method] + args)
	var u = ClassDB.instantiate("Terrain3DUtil")
	return u.callv(method, args) if u != null else null


static func _prep(img: Image, size: int) -> Image:
	var i := img.duplicate() as Image
	if i.is_compressed():
		i.decompress()
	if i.get_format() != Image.FORMAT_RGBA8:
		i.convert(Image.FORMAT_RGBA8)
	if i.get_width() != size or i.get_height() != size:
		i.resize(size, size, Image.INTERPOLATE_LANCZOS)
	return i


static func _solid(size: int, c: Color) -> Image:
	var i := Image.create(size, size, false, Image.FORMAT_RGBA8)
	i.fill(c)
	return i


## Keeps alpha visibly below 255 somewhere so Godot never imports the file as opaque (DXT1).
## Godot 4.7 treats alpha 254 as opaque, so a tiny corner block gets 0.9 instead; checked, not assumed.
static func cap_alpha(img: Image) -> void:
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var block := 1
	while img.detect_alpha() == Image.ALPHA_NONE and block <= 16:
		for y in mini(block, img.get_height()):
			for x in mini(block, img.get_width()):
				var c := img.get_pixel(x, y)
				c.a = minf(c.a, 0.9)
				img.set_pixel(x, y, c)
		block *= 2


## Stretches a grey image (height) to the full 0..1 range, in place. Flat images become mid grey.
static func normalize_gray(img: Image) -> void:
	var probe := img.duplicate() as Image
	while probe.get_width() > 256 and probe.get_height() > 256:
		probe.shrink_x2()
	var d := probe.get_data()
	var lo := 255
	var hi := 0
	for i in range(0, d.size(), 4):
		lo = mini(lo, d[i])
		hi = maxi(hi, d[i])
	if hi - lo < 2:
		img.fill(Color(0.5, 0.5, 0.5))
		return
	var l := lo / 255.0
	var h := hi / 255.0
	# adjust_bcs: rgb * brightness, then lerp(0.5, rgb, contrast)  ==  (x - lo) / (hi - lo)
	img.adjust_bcs(1.0 / (h + l), (h + l) / (h - l), 1.0)


## imgs: {kind: Image}. size <= 0 picks min(color width, RAW_MAX_SIZE).
## Returns [albedo_height: Image, normal_rough: Image] or [] on failure.
static func pack_set(imgs: Dictionary, size: int = 0) -> Array:
	if not imgs.has("color"):
		return []
	if size <= 0:
		size = mini(imgs["color"].get_width(), RAW_MAX_SIZE)
	var color := _prep(imgs["color"], size)
	var height: Image
	if imgs.has("height"):
		height = _prep(imgs["height"], size)
	else:
		height = t3d_util("luminance_to_height", [color])
		if height == null:
			return []
		height = _prep(height, size)
	# Terrain3D 1.1's own normalize_alpha turns the whole alpha white, so stretch the height here
	normalize_gray(height)
	var alb = t3d_util("pack_image", [color, height, null, false, false, false, 0, 0])
	if alb == null:
		return []

	var normal: Image
	var dx := false
	if imgs.has("normal"):
		normal = _prep(imgs["normal"], size)
	elif imgs.has("normal_dx"):
		normal = _prep(imgs["normal_dx"], size)
		dx = true
	else:
		normal = _solid(size, Color(0.5, 0.5, 1.0))

	var rough: Image
	var invert := false
	var a_ch := 0
	if imgs.has("roughness"):
		rough = _prep(imgs["roughness"], size)
	elif imgs.has("smoothness"):
		rough = _prep(imgs["smoothness"], size)
		invert = true
	elif imgs.has("orm"):
		rough = _prep(imgs["orm"], size)      # R AO, G roughness, B metallic
		a_ch = 1
	elif imgs.has("rma"):
		rough = _prep(imgs["rma"], size)      # R roughness, G metallic, B AO
		a_ch = 0
	elif imgs.has("metsmooth") and (imgs["metsmooth"] as Image).detect_alpha() != Image.ALPHA_NONE:
		rough = _prep(imgs["metsmooth"], size)   # Unity: RGB metallic, A smoothness
		a_ch = 3
		invert = true
	elif imgs.has("mask") and (imgs["mask"] as Image).detect_alpha() != Image.ALPHA_NONE:
		rough = _prep(imgs["mask"], size)     # HDRP mask: A = smoothness
		a_ch = 3
		invert = true
	else:
		rough = _solid(size, Color(DEFAULT_ROUGHNESS, DEFAULT_ROUGHNESS, DEFAULT_ROUGHNESS))

	var ao: Image = null
	var ao_ch := 0
	if imgs.has("ao"):
		ao = _prep(imgs["ao"], size)
	elif imgs.has("orm"):
		ao = _prep(imgs["orm"], size)
		ao_ch = 0
	elif imgs.has("rma"):
		ao = _prep(imgs["rma"], size)
		ao_ch = 2
	elif imgs.has("mask"):
		ao = _prep(imgs["mask"], size)        # HDRP mask: G = AO
		ao_ch = 1

	var nrm = t3d_util("pack_image", [normal, rough, ao, dx, invert, false, a_ch, ao_ch])
	if nrm == null:
		return []
	cap_alpha(alb)
	cap_alpha(nrm)
	return [alb, nrm]


static func load_maps(maps: Dictionary) -> Dictionary:
	var imgs := {}
	for kind in maps:
		var img := Image.load_from_file(ProjectSettings.globalize_path(maps[kind]))
		if img != null and not img.is_empty():
			imgs[kind] = img
	return imgs


## Saves a packed image plus an .import file with the settings Terrain3D needs.
static func save_packed(img: Image, res_path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(res_path.get_base_dir()))
	var err := img.save_png(ProjectSettings.globalize_path(res_path))
	if err != OK:
		return err
	var f := FileAccess.open(res_path + ".import", FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(IMPORT_TEMPLATE % res_path)
	f.close()
	return OK
