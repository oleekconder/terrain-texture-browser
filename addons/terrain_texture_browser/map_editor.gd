@tool
extends ConfirmationDialog
## "Which file is which" window for one PBR set. Opened by right-clicking a set in the browser.
## The choice is saved next to the textures (terrain_browser.json) and wins over names and guesses.

signal saved(entry: Dictionary, data: Dictionary)   # empty data = back to automatic

const Packer := preload("packer.gd")
const ContentDetect := preload("content_detect.gd")
const MAX_FILES := 200

var _entry: Dictionary
var _files: Array = []           # res:// paths shown as rows
var _options: Array = []         # OptionButton per row
var _thumbs: Array = []          # TextureRect per row
var _rows: GridContainer
var _all_files: CheckBox
var _directx: CheckBox
var _smooth: CheckBox
var _warn: Label


func _init() -> void:
	title = "Texture maps"
	min_size = Vector2i(620, 420)
	wrap_controls = false       # keep the window size fixed, the file list scrolls instead
	dialog_hide_on_ok = false
	ok_button_text = "Save"
	var root := VBoxContainer.new()
	add_child(root)

	var hint := Label.new()
	hint.text = "Pick what each file is. The choice is saved next to the textures and used instead of the automatic one."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 560     # wrapped labels with no width grow very tall
	root.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = 220
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_rows = GridContainer.new()
	_rows.columns = 3
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("h_separation", 10)
	scroll.add_child(_rows)

	var opts := HBoxContainer.new()
	root.add_child(opts)
	_directx = CheckBox.new()
	_directx.text = "Normal is DirectX (green down)"
	_directx.tooltip_text = "Unreal, Substance DirectX preset and many store packs use DirectX normals.\nIf the relief looks inverted on the terrain, toggle this."
	opts.add_child(_directx)
	_smooth = CheckBox.new()
	_smooth.text = "Roughness file is smoothness / gloss"
	_smooth.tooltip_text = "Unity and some packs store smoothness (white = shiny). It gets inverted to roughness."
	opts.add_child(_smooth)

	var tools := HBoxContainer.new()
	root.add_child(tools)
	_all_files = CheckBox.new()
	_all_files.text = "Show all images in this folder"
	_all_files.toggled.connect(func(_on): _fill_rows(_current_choice()))
	tools.add_child(_all_files)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(spacer)
	var detect := Button.new()
	detect.text = "Detect from pixels"
	detect.tooltip_text = "Look at the images and guess again (the files listed above)"
	detect.pressed.connect(_detect)
	tools.add_child(detect)

	_warn = Label.new()
	_warn.add_theme_color_override("font_color", Color(1.0, 0.55, 0.4))
	_warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warn.custom_minimum_size.x = 560
	root.add_child(_warn)

	add_button("Back to automatic", false, "reset")
	confirmed.connect(_on_save)
	custom_action.connect(_on_custom)


## entry: a raw set from the browser ({name, dir, maps, ...}).
func open_for(entry: Dictionary) -> void:
	_entry = entry
	title = "Texture maps - %s" % entry.name
	var ov := Packer.load_overrides(entry.dir)
	var data: Dictionary = ov.get(entry.name, {})
	var choice := {}       # path -> kind
	for k in entry.maps:
		var kind := str(k)
		if kind == "normal_dx":
			kind = "normal"
		elif kind == "smoothness":
			kind = "roughness"
		choice[entry.maps[k]] = kind
	_directx.button_pressed = entry.maps.has("normal_dx")
	_smooth.button_pressed = entry.maps.has("smoothness")
	_all_files.set_pressed_no_signal(false)
	_warn.text = ("Set by hand earlier." if not data.is_empty() else
			("Some maps were guessed from the pixels - please check." if not entry.get("guessed", {}).is_empty() else ""))
	_fill_rows(choice)
	popup_centered_clamped(Vector2i(760, 560), 0.8)


func _candidate_files() -> Array:
	var dir: String = _entry.dir
	var out: Array = []
	for p in _entry.maps.values():
		if not out.has(p):
			out.append(p)
	var stem := str(_entry.name).to_lower()
	for f in DirAccess.get_files_at(dir):
		if not Packer.IMAGE_EXT.has(f.get_extension().to_lower()):
			continue
		var low := f.to_lower()
		if not _all_files.button_pressed and not (low.begins_with(stem) or low.begins_with("t_" + stem)):
			continue
		var p := dir.path_join(f)
		if not out.has(p):
			out.append(p)
		if out.size() >= MAX_FILES:
			break
	return out


func _fill_rows(choice: Dictionary) -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	_files = _candidate_files()
	_options.clear()
	_thumbs.clear()
	var previewer := EditorInterface.get_resource_previewer()
	for i in _files.size():
		var p: String = _files[i]
		var tr := TextureRect.new()
		tr.custom_minimum_size = Vector2(48, 48)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_rows.add_child(tr)
		_thumbs.append(tr)
		previewer.queue_resource_preview(p, self, "_on_thumb", i)
		var name_label := Label.new()
		name_label.text = p.get_file()
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.clip_text = true
		name_label.tooltip_text = p
		_rows.add_child(name_label)
		var ob := OptionButton.new()
		for label in Packer.MANUAL_LABELS:
			ob.add_item(label)
		ob.select(maxi(Packer.MANUAL_KINDS.find(choice.get(p, "")), 0))
		ob.item_selected.connect(func(_i): _validate())
		_rows.add_child(ob)
		_options.append(ob)
	_validate()


func _on_thumb(_path: String, preview: Texture2D, _small: Texture2D, idx: Variant) -> void:
	if preview != null and int(idx) < _thumbs.size() and is_instance_valid(_thumbs[idx]):
		_thumbs[idx].texture = preview


func _current_choice() -> Dictionary:
	var c := {}
	for i in _files.size():
		var kind: String = Packer.MANUAL_KINDS[_options[i].selected]
		if kind != "":
			c[_files[i]] = kind
	return c


## Returns an error text, "" when the choice can be saved.
func _validate() -> String:
	var seen := {}
	var err := ""
	for p in _current_choice().keys():
		var kind: String = _current_choice()[p]
		if seen.has(kind):
			err = "Two files are set to the same map type (%s)." % kind
		seen[kind] = true
	if err == "" and not seen.has("color"):
		err = "Choose the colour (albedo) file."
	get_ok_button().disabled = err != ""
	if err != "":
		_warn.text = err
	elif _warn.text.begins_with("Two files") or _warn.text.begins_with("Choose"):
		_warn.text = ""
	return err


func _detect() -> void:
	var files: Array = _files
	if files.size() > 12:
		_warn.text = "Too many files to guess at once - untick \"Show all images\" or pick by hand."
		return
	var res := ContentDetect.classify_set(files)
	var choice := {}
	for p in res.kinds:
		var k: String = res.kinds[p]
		if k == "packed":
			k = res.packed[p]
		if k in Packer.MANUAL_KINDS and not choice.values().has(k):
			choice[p] = k
	if res.convention != "":
		_directx.button_pressed = res.convention == "DirectX"
	for i in _files.size():
		_options[i].select(maxi(Packer.MANUAL_KINDS.find(choice.get(_files[i], "")), 0))
	_validate()
	if _warn.text == "":
		_warn.text = "Guessed from the pixels - check and press Save."


func _on_save() -> void:
	if _validate() != "":
		return
	var maps := {}
	var choice := _current_choice()
	for p in choice:
		maps[choice[p]] = str(p).get_file()
	var data := {"maps": maps, "directx": _directx.button_pressed, "smoothness": _smooth.button_pressed}
	hide()
	saved.emit(_entry, data)


func _on_custom(action: StringName) -> void:
	if action == "reset":
		hide()
		saved.emit(_entry, {})
