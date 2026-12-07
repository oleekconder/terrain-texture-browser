@tool
extends EditorScript
## Self-test for the Terrain Texture Browser packer.
## Run: open this script, File > Run (Ctrl+Shift+X). Results go to the Output panel.
## Real texture sets for the integration part are taken from TEST_ROOT if it exists.

const Packer := preload("../packer.gd")
const ContentDetect := preload("../content_detect.gd")
const Dock := preload("../browser_dock.gd")
const TEST_ROOT := "res://_tbtest"
const OUT_DIR := "user://tbtest_out"

var _pass := 0
var _fail := 0


func _run() -> void:
	print("\n===== Terrain Texture Browser tests =====")
	_test_names()
	_test_packing()
	_test_real_sets()
	_test_content()
	_test_versions()
	print("===== %d passed, %d failed =====\n" % [_pass, _fail])


func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("  PASS  ", what)
	else:
		_fail += 1
		printerr("  FAIL  ", what)


# ------------------------------------------------------------------ naming
func _test_names() -> void:
	print("-- file name detection")
	var cases := [
		["Grass1_Color.png", "Grass1", "color", ""],
		["T_Grass1_Normal.png", "T_Grass1", "normal", ""],
		["Sand5_Heigth.png", "Sand5", "height", ""],
		["Ground5_Color2.png", "Ground5", "color", "2"],
		["Dirt3_Roughness.png", "Dirt3", "roughness", ""],
		["Grass1_Mask.png", "Grass1", "mask", ""],
		["aerial_rocks_02_diff_2k.jpg", "aerial_rocks_02", "color", ""],
		["aerial_rocks_02_nor_gl_2k.png", "aerial_rocks_02", "normal", ""],
		["aerial_rocks_02_nor_dx_2k.png", "aerial_rocks_02", "normal_dx", ""],
		["aerial_rocks_02_rough_2k.png", "aerial_rocks_02", "roughness", ""],
		["aerial_rocks_02_disp_4k.png", "aerial_rocks_02", "height", ""],
		["Ground054_2K-PNG_Color.png", "Ground054_2K-PNG", "color", ""],
		["Ground054_2K-PNG_NormalGL.png", "Ground054_2K-PNG", "normal", ""],
		["Ground054_2K-PNG_NormalDX.png", "Ground054_2K-PNG", "normal_dx", ""],
		["Ground054_2K-PNG_AmbientOcclusion.png", "Ground054_2K-PNG", "ao", ""],
		["Ground054_2K-PNG_Displacement.png", "Ground054_2K-PNG", "height", ""],
		["Moss_BaseColor.tga", "Moss", "color", ""],
		["Moss_Glossiness.png", "Moss", "smoothness", ""],
		["aerial_rocks_02_arm_2k.png", "aerial_rocks_02", "orm", ""],
		["Rock_Albedo.jpg", "Rock", "color", ""],
		["Rock_Normal_LOD0.jpg", "Rock", "normal", ""],
		["WoodPlanks_COL_VAR2_3K.jpg", "WoodPlanks", "color", "2"],
		["WoodPlanks_NRM_3K.jpg", "WoodPlanks", "normal", ""],
		["WoodPlanks_GLOSS_3K.jpg", "WoodPlanks", "smoothness", ""],
		["WoodPlanks_DISP16_3K.png", "WoodPlanks", "height", ""],
		["slate-albedo.png", "slate", "color", ""],
		["slate-normal-ogl.png", "slate", "normal", ""],
		["Stone_COLOR.jpg", "Stone", "color", ""],
		["Stone_NORM.jpg", "Stone", "normal", ""],
		["Stone_OCC.jpg", "Stone", "ao", ""],
		["Metal_Normal_OpenGL.png", "Metal", "normal", ""],
		["Metal_Normal_DirectX.png", "Metal", "normal_dx", ""],
		["Metal_OcclusionRoughnessMetallic.png", "Metal", "orm", ""],
		["Metal_MetallicSmoothness.png", "Metal", "metsmooth", ""],
		["Rock_MaskMap.png", "Rock", "mask", ""],
		["Rock_RMA.png", "Rock", "rma", ""],
		["T_Rock_D.png", "T_Rock", "color", ""],
		["T_Rock_N.png", "T_Rock", "normal", ""],
		["T_Rock_ORM.png", "T_Rock", "orm", ""],
		["Rock_D.png", "", "", ""],
		["Rock_Cavity.jpg", "", "", ""],
		["T_Wood_Metallic.png", "", "", ""],
		["Grass1_albedo_height.png", "", "", ""],
		["readme.txt", "", "", ""],
		["Color.png", "", "", ""],
	]
	for c in cases:
		var r := Packer.parse_name(c[0])
		if c[1] == "":
			_check(r.is_empty(), "%s -> ignored" % c[0])
		else:
			_check(not r.is_empty() and r.base == c[1] and r.kind == c[2] and r.variant == c[3],
				"%s -> %s / %s%s   (got %s)" % [c[0], c[1], c[2], (" v" + c[3]) if c[3] != "" else "", r])


# ------------------------------------------------------------------ packing
func _solid(c: Color, size := 64) -> Image:
	var i := Image.create(size, size, false, Image.FORMAT_RGBA8)
	i.fill(c)
	return i


func _gradient(size := 64, lo := 0.4, hi := 0.6) -> Image:
	var i := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var v := lerpf(lo, hi, float(x) / (size - 1))
			i.set_pixel(x, y, Color(v, v, v))
	return i


func _nlen(c: Color) -> float:
	return Vector3(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0, c.b * 2.0 - 1.0).length()


func _test_packing() -> void:
	print("-- packing (synthetic 64px images)")
	if not ClassDB.class_exists("Terrain3DUtil"):
		_check(false, "Terrain3D is installed and enabled")
		return
	var color := _solid(Color(0.3, 0.5, 0.2))
	var tilted := _solid(Color(0.5, 0.8, 0.9))    # normal pointing +Y (OpenGL)

	var r := Packer.pack_set({"color": color, "normal": tilted, "roughness": _solid(Color(0.3, 0.3, 0.3)),
			"height": _gradient()}, 64)
	_check(r.size() == 2, "basic set packs into 2 images")
	if r.size() != 2:
		return
	var alb: Image = r[0]
	var nrm: Image = r[1]
	_check(alb.get_size() == Vector2i(64, 64) and nrm.get_size() == Vector2i(64, 64), "output size 64x64")
	_check(alb.get_format() == Image.FORMAT_RGBA8 and nrm.get_format() == Image.FORMAT_RGBA8, "output format RGBA8")
	var ac := alb.get_pixel(32, 32)
	_check(absf(ac.r - 0.3) < 0.03 and absf(ac.g - 0.5) < 0.03, "albedo colour kept (%s)" % ac)
	var h_lo := alb.get_pixel(0, 10).a
	var h_hi := alb.get_pixel(63, 10).a
	_check(h_lo < 0.1 and h_hi > 0.9, "height 0.4..0.6 stretched to full range (%.2f..%.2f)" % [h_lo, h_hi])
	_check(absf(nrm.get_pixel(32, 32).a - 0.3) < 0.03, "roughness 0.3 in normal alpha (%.2f)" % nrm.get_pixel(32, 32).a)
	_check(nrm.get_pixel(32, 32).g > 0.6, "OpenGL normal green kept (%.2f)" % nrm.get_pixel(32, 32).g)
	_check(alb.detect_alpha() != Image.ALPHA_NONE and nrm.detect_alpha() != Image.ALPHA_NONE, "alpha never fully opaque (DXT5 on import)")

	r = Packer.pack_set({"color": color, "normal_dx": tilted}, 64)
	_check(r.size() == 2 and r[1].get_pixel(32, 32).g < 0.4, "DirectX normal gets green flipped (%.2f)" % (r[1].get_pixel(32, 32).g if r.size() == 2 else -1.0))
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - Packer.DEFAULT_ROUGHNESS) < 0.03, "missing roughness -> default %.2f" % Packer.DEFAULT_ROUGHNESS)

	r = Packer.pack_set({"color": color, "smoothness": _solid(Color(0.3, 0.3, 0.3))}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.7) < 0.03, "smoothness 0.3 -> roughness 0.7 (%.2f)" % (r[1].get_pixel(32, 32).a if r.size() == 2 else -1.0))

	var white_rough := Packer.pack_set({"color": color, "roughness": _solid(Color.WHITE)}, 64)
	_check(white_rough.size() == 2 and white_rough[1].detect_alpha() != Image.ALPHA_NONE, "all-white roughness still imports as DXT5")

	var bright := Packer.pack_set({"color": color, "normal": tilted, "ao": _solid(Color.WHITE)}, 64)
	var dark := Packer.pack_set({"color": color, "normal": tilted, "ao": _solid(Color.BLACK)}, 64)
	if bright.size() == 2 and dark.size() == 2:
		var lb := _nlen(bright[1].get_pixel(32, 32))
		var ld := _nlen(dark[1].get_pixel(32, 32))
		_check(lb > 0.9 and ld < 0.75, "AO stored in normal length (white %.2f, black %.2f)" % [lb, ld])
	else:
		_check(false, "AO packing ran")

	var mask := _solid(Color(0.0, 0.2, 0.0, 0.25))   # HDRP mask: G = AO 0.2, A = smoothness 0.25
	r = Packer.pack_set({"color": color, "normal": tilted, "mask": mask}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.75) < 0.03, "HDRP mask alpha (smoothness 0.25) -> roughness 0.75 (%.2f)" % (r[1].get_pixel(32, 32).a if r.size() == 2 else -1.0))
	_check(r.size() == 2 and _nlen(r[1].get_pixel(32, 32)) < 0.9, "HDRP mask green used as AO")

	var opaque_mask := Image.create(64, 64, false, Image.FORMAT_RGB8)   # mask without alpha (like the HandPainted packs)
	opaque_mask.fill(Color(0, 0.9, 0))
	r = Packer.pack_set({"color": color, "mask": opaque_mask}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - Packer.DEFAULT_ROUGHNESS) < 0.03, "mask without alpha -> default roughness, not smoothness 1")

	var orm := _solid(Color(0.2, 0.35, 1.0))        # R AO 0.2, G roughness 0.35, B metal
	r = Packer.pack_set({"color": color, "normal": tilted, "orm": orm}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.35) < 0.03 and _nlen(r[1].get_pixel(32, 32)) < 0.9,
		"ORM: roughness from G (%.2f), AO from R" % (r[1].get_pixel(32, 32).a if r.size() == 2 else -1.0))
	var rma := _solid(Color(0.45, 1.0, 0.2))        # R roughness 0.45, G metal, B AO 0.2
	r = Packer.pack_set({"color": color, "normal": tilted, "rma": rma}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.45) < 0.03 and _nlen(r[1].get_pixel(32, 32)) < 0.9,
		"RMA: roughness from R (%.2f), AO from B" % (r[1].get_pixel(32, 32).a if r.size() == 2 else -1.0))
	var ms := _solid(Color(0.0, 0.0, 0.0, 0.2))     # Unity MetallicSmoothness: A smoothness 0.2
	r = Packer.pack_set({"color": color, "metsmooth": ms}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.8) < 0.03,
		"MetallicSmoothness: alpha 0.2 -> roughness 0.8 (%.2f)" % (r[1].get_pixel(32, 32).a if r.size() == 2 else -1.0))
	r = Packer.pack_set({"color": color, "roughness": _solid(Color(0.6, 0.6, 0.6)), "orm": orm}, 64)
	_check(r.size() == 2 and absf(r[1].get_pixel(32, 32).a - 0.6) < 0.03, "separate roughness file wins over ORM")

	r = Packer.pack_set({"color": _gradient(128, 0.0, 1.0)}, 32)
	_check(r.size() == 2 and r[0].get_width() == 32, "only colour: resized to 32, height from luminance")

	r = Packer.pack_set({"normal": tilted}, 64)
	_check(r.is_empty(), "set without colour is rejected")


# ------------------------------------------------------------------ real files
func _test_real_sets() -> void:
	print("-- real texture sets in ", TEST_ROOT)
	if not DirAccess.dir_exists_absolute(TEST_ROOT):
		print("  (skipped: folder not found)")
		return
	var sets := Packer.find_raw_sets(TEST_ROOT, [])
	_check(sets.size() > 0, "found %d set(s)" % sets.size())
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	for s in sets:
		var t0 := Time.get_ticks_msec()
		var imgs := Packer.load_maps(s.maps)
		var r := Packer.pack_set(imgs, 1024)
		var ok: bool = r.size() == 2 and r[0].get_width() == 1024 and r[1].detect_alpha() != Image.ALPHA_NONE
		if ok:
			r[0].save_png(ProjectSettings.globalize_path(OUT_DIR.path_join(s.name + "_albedo_height.png")))
			r[1].save_png(ProjectSettings.globalize_path(OUT_DIR.path_join(s.name + "_normal_rough.png")))
		_check(ok, "%s  [%s]  packed in %d ms" % [s.name, ", ".join(s.maps.keys()), Time.get_ticks_msec() - t0])
	print("  packed files for a visual check: ", ProjectSettings.globalize_path(OUT_DIR))


## Which content kind a name-based kind should come out as.
const NAME_TO_CONTENT := {"color": "color", "normal": "normal", "normal_dx": "normal", "height": "height",
		"ao": "ao", "roughness": "roughness", "smoothness": "roughness", "mask": "packed", "orm": "packed",
		"rma": "packed", "metsmooth": "packed"}


func _test_content() -> void:
	print("-- recognising maps by their pixels (names hidden)")
	if not DirAccess.dir_exists_absolute(TEST_ROOT):
		print("  (skipped: folder not found)")
		return
	var sets := Packer.find_raw_sets(TEST_ROOT, [])
	var right := 0
	var total := 0
	for s in sets:
		var paths: Array = s.maps.values()
		var t0 := Time.get_ticks_msec()
		var res := ContentDetect.classify_set(paths)
		var ms := Time.get_ticks_msec() - t0
		var wrong: Array = []
		for kind in s.maps:
			var want: String = NAME_TO_CONTENT.get(kind, "")
			var got: String = res.kinds.get(s.maps[kind], "?")
			total += 1
			if got == want or got == "flat":
				right += 1
			else:
				wrong.append("%s->%s" % [kind, got])
		_check(wrong.is_empty(), "%s  %d ms  %s" % [s.name, ms, ("ok" if wrong.is_empty() else ", ".join(wrong))])
	if total > 0:
		print("  maps recognised: %d / %d (%.0f%%)" % [right, total, 100.0 * right / total])

	# a set whose files are called map_a, map_b ... must still be found and packed
	if sets.is_empty():
		return
	var src: Dictionary = sets[0].maps
	var dir := "user://tbtest_noname"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(f)))
	var letters := "abcdefgh"
	var i := 0
	for kind in src:
		var ext: String = str(src[kind]).get_extension()
		DirAccess.copy_absolute(ProjectSettings.globalize_path(src[kind]),
				ProjectSettings.globalize_path(dir.path_join("map_%s.%s" % [letters[i], ext])))
		i += 1
	var found := Packer.find_raw_sets(dir, [])
	_check(found.size() == 1, "unnamed copy of %s found as one set (%d)" % [sets[0].name, found.size()])
	if found.size() == 1:
		var f: Dictionary = found[0]
		_check(f.maps.has("color") and (f.maps.has("normal") or f.maps.has("normal_dx")) and not f.guessed.is_empty(),
				"unnamed set has colour + normal and is marked as guessed [%s]" % ", ".join(f.maps.keys()))
		var r := Packer.pack_set(Packer.load_maps(f.maps), 512)
		_check(r.size() == 2, "unnamed set packs")
		_test_override(dir, f)


func _test_override(dir: String, f: Dictionary) -> void:
	print("-- map types chosen by hand (", Packer.OVERRIDE_FILE, ")")
	var files := {}
	for k in f.maps:
		var kind := "normal" if k == "normal_dx" else str(k)
		files[kind] = str(f.maps[k]).get_file()
	_check(Packer.save_override(dir, f.name, {"maps": files, "directx": true, "smoothness": false}) == OK,
			"choice saved next to the textures")
	var again := Packer.find_raw_sets(dir, [])
	var m: Dictionary = again[0].maps if again.size() == 1 else {}
	_check(again.size() == 1 and again[0].get("manual", false) and again[0].guessed.is_empty(),
			"saved choice is used instead of the guess")
	_check(m.has("normal_dx") and not m.has("normal"), "DirectX tick turns the normal into normal_dx")
	var renamed := {"maps": {"color": files["color"]}, "directx": false, "smoothness": false}
	Packer.save_override(dir, "MyHandMade", renamed)
	again = Packer.find_raw_sets(dir, [])
	var names: Array = again.map(func(x): return x.name)
	_check(names.has("MyHandMade"), "a set put together by hand shows up (%s)" % ", ".join(names))
	Packer.save_override(dir, f.name, {})
	Packer.save_override(dir, "MyHandMade", {})
	_check(not FileAccess.file_exists(dir.path_join(Packer.OVERRIDE_FILE)), "back to automatic removes the file when empty")


func _test_versions() -> void:
	print("-- update check: version compare")
	_check(Dock.is_newer("1.2", "1.1"), "1.2 is newer than 1.1")
	_check(Dock.is_newer("1.10", "1.9"), "1.10 is newer than 1.9")
	_check(Dock.is_newer("2.0", "1.9.9"), "2.0 is newer than 1.9.9")
	_check(not Dock.is_newer("1.1", "1.1"), "1.1 is not newer than 1.1")
	_check(not Dock.is_newer("1.1", "1.1.0"), "1.1 equals 1.1.0")
	_check(Dock.plugin_version() != "0", "plugin.cfg version read (%s)" % Dock.plugin_version())
