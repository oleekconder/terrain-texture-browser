@tool
extends VBoxContainer

## Bottom-panel browser for Terrain3D texture packs.
## Finds every *_albedo_height.png + *_normal_rough.png pair in the project,
## shows them as thumbnails and toggles them on the Terrain3D in the open scene.

const MAX_TEXTURES := 32
const PACK_LIST_NAME := "terrain_textures.tres"
const CACHE_DIR := "res://terrain_browser_packed"
const SAMPLES_DIR := "res://addons/terrain_texture_browser/samples"
const SAMPLES_PACK := "Free samples"
## Where "More textures" leads. Empty hides the button.
const STORE_URL := "https://oleekconder.itch.io/hand-painted-textures-mega-pack-vol-1"
const TERRAIN3D_URL := "https://github.com/TokisanGames/Terrain3D"
## Small JSON file with the newest version: {"version": "1.2", "url": "...", "notes": "..."}.
## Empty turns the update check off.
const UPDATE_URL := "https://raw.githubusercontent.com/oleekconder/terrain-texture-browser/main/version.json"
const UPDATE_SETTING := "terrain_texture_browser/check_for_updates"
const META := "terrain_texture_browser"
const Packer := preload("packer.gd")
const MapEditor := preload("map_editor.gd")

var undo_redo: EditorUndoRedoManager

var _entries: Array = []       # Array of {name, pack, albedo, normal}
var _buttons := {}             # albedo path -> Button
var _thumbs := {}              # albedo path -> Texture2D
var _terrain: Node = null
var _watched_assets: Object = null
var _t3d_list: Object = null        # Terrain3D's own texture list (asset dock), if found
var _last_selected := -2

var _status: Label
var _search: LineEdit
var _pack_filter: OptionButton
var _size_slider: HSlider
var _flow: HFlowContainer
var _show_raw: CheckBox
var _map_editor: MapEditor
var _notice: PanelContainer
var _notice_text: Label
var _notice_link: Button
var _notice_url := ""
var _update_bar: PanelContainer


func _ready() -> void:
	name = "Terrain Textures"
	custom_minimum_size = Vector2(0, 240)

	var bar := HBoxContainer.new()
	add_child(bar)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	bar.add_child(_status)

	_search = LineEdit.new()
	_search.placeholder_text = "Search..."
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 160
	_search.text_changed.connect(func(_t): _apply_filter())
	bar.add_child(_search)

	_pack_filter = OptionButton.new()
	_pack_filter.item_selected.connect(func(_i): _apply_filter())
	bar.add_child(_pack_filter)

	_show_raw = CheckBox.new()
	_show_raw.text = "PBR sets"
	_show_raw.button_pressed = true
	_show_raw.tooltip_text = "Also show ordinary PBR texture sets (Color/Normal/Roughness...) found in the project.\nThey are packed for Terrain3D automatically the first time you use them."
	_show_raw.toggled.connect(func(_on): _apply_filter())
	bar.add_child(_show_raw)

	_size_slider = HSlider.new()
	_size_slider.min_value = 48
	_size_slider.max_value = 192
	_size_slider.value = 96
	_size_slider.custom_minimum_size.x = 100
	_size_slider.tooltip_text = "Thumbnail size"
	_size_slider.value_changed.connect(func(_v): _apply_size())
	bar.add_child(_size_slider)

	var rescan_btn := Button.new()
	rescan_btn.text = "Rescan"
	rescan_btn.tooltip_text = "Look for texture packs again (after copying a new pack into the project)"
	rescan_btn.pressed.connect(rescan)
	bar.add_child(rescan_btn)

	if STORE_URL != "":
		var more := Button.new()
		more.text = "More textures"
		more.flat = true
		more.tooltip_text = "Hand-Painted Textures Mega Pack Vol 1, Godot / Terrain3D ready:\n" + STORE_URL
		more.add_theme_color_override("font_color", Color(1.0, 0.8, 0.35))
		more.pressed.connect(func(): OS.shell_open(STORE_URL))
		bar.add_child(more)

	_build_notice()
	_build_update_bar()

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_flow = HFlowContainer.new()
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_flow)

	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.autostart = true
	timer.timeout.connect(_poll_t3d_selection)
	add_child(timer)

	_map_editor = MapEditor.new()
	_map_editor.saved.connect(_on_maps_saved)
	add_child(_map_editor)

	EditorInterface.get_selection().selection_changed.connect(_on_selection_changed)
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_on_selection_changed)
	rescan()
	_check_for_updates()


## Hint strip above the thumbnails for the first steps (no Terrain3D, only the samples...).
func _build_notice() -> void:
	_notice = PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.25, 0.32, 0.45, 0.6)
	st.set_corner_radius_all(4)
	st.set_content_margin_all(6)
	_notice.add_theme_stylebox_override("panel", st)
	add_child(_notice)
	var row := HBoxContainer.new()
	_notice.add_child(row)
	_notice_text = Label.new()
	_notice_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notice_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice_text.custom_minimum_size.x = 300
	row.add_child(_notice_text)
	_notice_link = Button.new()
	_notice_link.pressed.connect(_on_notice_link)
	row.add_child(_notice_link)
	var close := Button.new()
	close.flat = true
	close.icon = EditorInterface.get_editor_theme().get_icon("Close", "EditorIcons")
	close.tooltip_text = "Hide this hint"
	close.pressed.connect(func():
		EditorInterface.get_editor_settings().set_project_metadata(META, "hide_intro", true)
		_update_notice())
	row.add_child(close)
	_notice.visible = false


func _on_notice_link() -> void:
	if _notice_url.begins_with("store:"):
		open_asset_store(_notice_url.substr(6))
	else:
		OS.shell_open(_notice_url)


## Switches the editor to its Asset Store / AssetLib tab and searches for query there.
## Falls back to the Terrain3D web page when the tab can't be found (editor build without it).
func open_asset_store(query: String) -> void:
	var view := _asset_store_view()
	if view == null:
		OS.shell_open(TERRAIN3D_URL)
		return
	# internal name of the tab: "AssetLib" up to 4.6, the store may use another name in 4.7+
	var names: Array = ["AssetLib", "Asset Store", "AssetStore", "Asset Library"]
	if view.get_class().to_lower().contains("store"):
		names = ["Asset Store", "AssetStore", "AssetLib", "Asset Library"]
	for n in names:
		EditorInterface.set_main_screen_editor(n)
		await get_tree().process_frame
		if view.is_visible_in_tree():
			break
	if not view.is_visible_in_tree():
		OS.shell_open(TERRAIN3D_URL)
		return
	# the tab loads its list first; then type the query into its search field
	for i in 20:
		await get_tree().create_timer(0.25).timeout
		var field := _first_visible_line_edit(view)
		if field != null and field.editable:
			field.grab_focus()
			field.text = query
			field.text_changed.emit(query)
			field.text_submitted.emit(query)
			return


func _asset_store_view() -> Control:
	for c in EditorInterface.get_editor_main_screen().get_children():
		var cls := c.get_class().to_lower()
		if cls.contains("asset") and (cls.contains("lib") or cls.contains("store")):
			return c as Control
	return null


func _first_visible_line_edit(root: Node) -> LineEdit:
	for le in root.find_children("*", "LineEdit", true, false):
		if le.is_visible_in_tree():
			return le
	return null


func _update_notice() -> void:
	if _notice == null:
		return
	var text := ""
	var link := ""
	var url := ""
	var closable := true
	if not ClassDB.class_exists("Terrain3D"):
		text = "Terrain3D is not installed or not enabled. This browser fills Terrain3D's texture slots: install Terrain3D from the Asset Store, then enable it in Project Settings > Plugins and restart the editor."
		link = "Find Terrain3D in the Asset Store"
		url = "store:Terrain3D"
		closable = false
	elif not EditorInterface.get_editor_settings().get_project_metadata(META, "hide_intro", false):
		var only_samples := true
		for e in _entries:
			if e.pack != SAMPLES_PACK:
				only_samples = false
				break
		if only_samples:
			text = "Here are 8 free hand-painted textures to start with. Click one to put it on the terrain. Any other pack or PBR texture folder (Color / Normal / Roughness...) you copy into the project shows up here after Rescan."
			if STORE_URL != "":
				link = "Get more textures"
				url = STORE_URL
	_notice_text.text = text
	_notice_url = url
	_notice_link.text = link
	_notice_link.visible = link != ""
	_notice.get_child(0).get_child(2).visible = closable
	_notice.visible = text != ""


# ---------------------------------------------------------------- updates

static func plugin_version() -> String:
	var cfg := ConfigFile.new()
	if cfg.load("res://addons/terrain_texture_browser/plugin.cfg") != OK:
		return "0"
	return str(cfg.get_value("plugin", "version", "0"))


## true when version a is newer than b ("1.10" > "1.9").
static func is_newer(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() else 0
		var y := int(pb[i]) if i < pb.size() else 0
		if x != y:
			return x > y
	return false


func _build_update_bar() -> void:
	_update_bar = PanelContainer.new()
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.2, 0.42, 0.25, 0.6)
	st.set_corner_radius_all(4)
	st.set_content_margin_all(6)
	_update_bar.add_theme_stylebox_override("panel", st)
	_update_bar.visible = false
	add_child(_update_bar)


## Once a day asks UPDATE_URL for the newest version. Nothing is downloaded or replaced:
## a newer version only shows a strip with a link. Can be turned off in Editor Settings.
func _check_for_updates() -> void:
	var es := EditorInterface.get_editor_settings()
	if not es.has_setting(UPDATE_SETTING):
		es.set_setting(UPDATE_SETTING, true)
		es.set_initial_value(UPDATE_SETTING, true, false)
	if UPDATE_URL == "" or not es.get_setting(UPDATE_SETTING):
		return
	var known: Dictionary = es.get_project_metadata(META, "latest", {})
	_show_update(known)        # what we learned last time, no waiting for the network
	var last: int = es.get_project_metadata(META, "last_check", 0)
	var now := int(Time.get_unix_time_from_system())
	if now - last < 24 * 3600:
		return
	es.set_project_metadata(META, "last_check", now)
	var http := HTTPRequest.new()
	http.timeout = 10.0
	add_child(http)
	http.request_completed.connect(_on_update_info.bind(http))
	if http.request(UPDATE_URL) != OK:
		http.queue_free()


func _on_update_info(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, http: HTTPRequest) -> void:
	http.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data = JSON.parse_string(body.get_string_from_utf8())
	if data is Dictionary and data.has("version"):
		EditorInterface.get_editor_settings().set_project_metadata(META, "latest", data)
		_show_update(data)


func _show_update(info: Dictionary) -> void:
	for c in _update_bar.get_children():
		c.queue_free()
	var ver := str(info.get("version", ""))
	var es := EditorInterface.get_editor_settings()
	if ver == "" or not is_newer(ver, plugin_version()) or es.get_project_metadata(META, "skip_version", "") == ver:
		_update_bar.visible = false
		return
	var row := HBoxContainer.new()
	_update_bar.add_child(row)
	var label := Label.new()
	label.text = "Terrain Texture Browser %s is out (you have %s)." % [ver, plugin_version()]
	if str(info.get("notes", "")) != "":
		label.text += "  " + str(info.notes)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 300
	row.add_child(label)
	var url := str(info.get("url", ""))
	if url != "":
		var dl := Button.new()
		dl.text = "Get it"
		dl.pressed.connect(OS.shell_open.bind(url))
		row.add_child(dl)
	var skip := Button.new()
	skip.text = "Skip this version"
	skip.flat = true
	skip.pressed.connect(_skip_version.bind(ver))
	row.add_child(skip)
	_update_bar.visible = true


func _skip_version(ver: String) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(META, "skip_version", ver)
	_update_bar.visible = false


func _exit_tree() -> void:
	_unwatch_assets()


# ---------------------------------------------------------------- scanning

func rescan() -> void:
	_entries.clear()
	_find_plugin_dirs()
	_scan_dir("res://")
	if DirAccess.dir_exists_absolute(SAMPLES_DIR):
		_scan_dir(SAMPLES_DIR)
	for rs in Packer.find_raw_sets("res://", ["res://.godot", CACHE_DIR] + _plugin_dirs):
		var rel: String = str(rs.dir).trim_prefix("res://")
		var parts := rel.split("/")
		var pack: String = parts[0] if rel != "" else "res://"
		if pack == "addons" and parts.size() > 1:
			pack = parts[1]          # bought packs live in addons/<pack>/ (Godot's advice)
		if pack == pack.to_lower():
			pack = pack.capitalize()
		var cache := CACHE_DIR.path_join(pack.validate_filename()).path_join((rel.replace("/", "_") + "__" + str(rs.name)).validate_filename())
		_entries.append({"name": rs.name, "pack": pack, "albedo": cache + "_albedo_height.png",
				"normal": cache + "_normal_rough.png", "raw": true, "maps": rs.maps,
				"thumb": rs.maps["color"], "dir": rs.dir, "guessed": rs.get("guessed", {}),
				"manual": rs.get("manual", false)})
	_entries.sort_custom(func(a, b): return (a.pack + "/" + a.name).naturalnocasecmp_to(b.pack + "/" + b.name) < 0)

	var previous := ""
	if _pack_filter.item_count > 0 and _pack_filter.selected > 0:
		previous = _pack_filter.get_item_text(_pack_filter.selected)
	_pack_filter.clear()
	_pack_filter.add_item("All packs")
	var packs: Array = []
	for e in _entries:
		if not packs.has(e.pack):
			packs.append(e.pack)
	for p in packs:
		_pack_filter.add_item(p)
		if p == previous:
			_pack_filter.select(_pack_filter.item_count - 1)

	_build_buttons()
	_on_selection_changed()
	_update_notice()


## Folders under res://addons that hold plugins or GDExtensions (Terrain3D, this browser...).
## Everything else in addons/ is treated as content: Godot's docs advise keeping bought packs there.
var _plugin_dirs: Array = []


func _find_plugin_dirs() -> void:
	_plugin_dirs.clear()
	if not DirAccess.dir_exists_absolute("res://addons"):
		return
	for d in DirAccess.get_directories_at("res://addons"):
		var p := "res://addons".path_join(d)
		var is_plugin := FileAccess.file_exists(p.path_join("plugin.cfg"))
		if not is_plugin:
			for f in DirAccess.get_files_at(p):
				if f.get_extension() == "gdextension":
					is_plugin = true
					break
		if is_plugin:
			_plugin_dirs.append(p)


func _in_plugin_dir(path: String) -> bool:
	for p in _plugin_dirs:
		if path == p or path.begins_with(p + "/"):
			return true
	return false


func _scan_dir(path: String) -> void:
	if path.begins_with("res://.godot") or path.begins_with(CACHE_DIR):
		return
	if _in_plugin_dir(path) and not path.begins_with(SAMPLES_DIR):
		return
	for f in DirAccess.get_files_at(path):
		if not f.ends_with("_albedo_height.png"):
			continue
		var base := f.trim_suffix("_albedo_height.png")
		var normal := path.path_join(base + "_normal_rough.png")
		if not FileAccess.file_exists(normal):
			continue
		var pack := path.get_base_dir().get_file() if path.get_file() == "textures" else path.get_file()
		if path.begins_with(SAMPLES_DIR):
			pack = SAMPLES_PACK
		elif pack == pack.to_lower():
			pack = pack.capitalize()      # vol4_ground_2k -> "Vol 4 Ground 2k"
		_entries.append({"name": base, "pack": pack, "albedo": path.path_join(f), "normal": normal,
				"raw": false, "thumb": path.path_join(f)})
	for d in DirAccess.get_directories_at(path):
		_scan_dir(path.path_join(d))


func _build_buttons() -> void:
	for c in _flow.get_children():
		c.queue_free()
	_buttons.clear()
	var previewer := EditorInterface.get_resource_previewer()
	for e in _entries:
		var b := Button.new()
		b.toggle_mode = true
		b.text = e.name
		b.tooltip_text = "%s / %s\nClick: put into the slot selected in Terrain3D (or add)\nShift+click: add as a new slot\nClick a green one: remove it from the terrain" % [e.pack, e.name]
		if e.raw:
			b.tooltip_text += "\n\nPBR set in %s - packed for Terrain3D on first use:\n%s" % [e.dir, ", ".join(e.maps.keys())]
			if e.manual:
				b.tooltip_text += "\n(map types set by hand)"
			b.tooltip_text += "\nRight-click: choose which file is which"
			if not e.guessed.is_empty():
				b.tooltip_text += "\n\n? Recognised by the picture, not by the file name - check it:"
				for p in e.guessed:
					b.tooltip_text += "\n  %s -> %s" % [str(p).get_file(), e.guessed[p]]
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		b.expand_icon = true
		b.clip_text = true
		b.set_meta("entry", e)
		b.pressed.connect(_on_item_pressed.bind(b))
		b.gui_input.connect(_on_item_input.bind(b))
		_decorate(b)
		_flow.add_child(b)
		_buttons[e.albedo] = b
		if _thumbs.has(e.albedo):
			b.icon = _thumbs[e.albedo]
		else:
			previewer.queue_resource_preview(e.thumb, self, "_on_preview", e.albedo)
	_apply_size()
	_apply_filter()


func _decorate(b: Button) -> void:
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(0.2, 0.55, 0.25, 0.35)
	frame.border_color = Color(0.35, 0.9, 0.4)
	frame.set_border_width_all(3)
	frame.set_corner_radius_all(4)
	frame.set_content_margin_all(4)
	for st in ["pressed", "hover_pressed"]:
		b.add_theme_stylebox_override(st, frame)

	var badge := TextureRect.new()
	badge.name = "Badge"
	badge.texture = EditorInterface.get_editor_theme().get_icon("StatusSuccess", "EditorIcons")
	badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	badge.custom_minimum_size = Vector2(22, 22)
	badge.size = Vector2(22, 22)
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.position = Vector2(-26, 4)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.visible = false
	b.add_child(badge)

	var sel_frame := Panel.new()
	sel_frame.name = "SelFrame"
	var sel_style := StyleBoxFlat.new()
	sel_style.draw_center = false
	sel_style.border_color = Color(1.0, 0.65, 0.1)
	sel_style.set_border_width_all(4)
	sel_style.set_corner_radius_all(4)
	sel_frame.add_theme_stylebox_override("panel", sel_style)
	sel_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	sel_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sel_frame.visible = false
	b.add_child(sel_frame)

	var slot := Label.new()
	slot.name = "Slot"
	slot.position = Vector2(6, 2)
	slot.add_theme_color_override("font_color", Color(1, 1, 1))
	slot.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	slot.add_theme_constant_override("outline_size", 4)
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.visible = false
	b.add_child(slot)


func _set_state(b: Button, slot_id: int, selected_slot: int) -> void:
	var on := slot_id >= 0
	b.get_node("SelFrame").visible = on and slot_id == selected_slot
	b.set_pressed_no_signal(on)
	b.get_node("Badge").visible = on
	var slot: Label = b.get_node("Slot")
	slot.visible = on
	slot.text = ("#%d" % slot_id) if on else ""
	slot.add_theme_color_override("font_color", Color(1, 1, 1))
	var e: Dictionary = b.get_meta("entry")
	if not on and e.raw and not FileAccess.file_exists(e.albedo):
		slot.visible = true
		slot.text = "PBR?" if not e.guessed.is_empty() else "PBR"
		slot.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	b.modulate = Color(1, 1, 1) if on else Color(0.85, 0.85, 0.85)


func _on_preview(_path: String, preview: Texture2D, _small: Texture2D, key: Variant) -> void:
	if preview == null:
		return
	var img := preview.get_image()
	if img == null:
		return
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)   # alpha holds height - hide it in the thumbnail
	var tex := ImageTexture.create_from_image(img)
	_thumbs[key] = tex
	if _buttons.has(key):
		_buttons[key].icon = tex


func _apply_size() -> void:
	var s := int(_size_slider.value)
	for b in _buttons.values():
		b.custom_minimum_size = Vector2(s, s + 26)


func _apply_filter() -> void:
	var q := _search.text.strip_edges().to_lower()
	var pack := ""
	if _pack_filter.selected > 0:
		pack = _pack_filter.get_item_text(_pack_filter.selected)
	for b in _buttons.values():
		var e: Dictionary = b.get_meta("entry")
		b.visible = (q == "" or str(e.name).to_lower().contains(q)) and (pack == "" or e.pack == pack) \
				and (_show_raw.button_pressed or not e.raw)


# ---------------------------------------------------------------- terrain

func _find_terrain() -> Node:
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n.is_class("Terrain3D"):
			return n
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return null
	if root.is_class("Terrain3D"):
		return root
	var found := root.find_children("*", "Terrain3D", true, false)
	return found[0] if found.size() > 0 else null


func _get_assets():
	if _terrain == null or not is_instance_valid(_terrain):
		return null
	return _terrain.get("assets")


func _watch_assets() -> void:
	var a = _get_assets()
	if a == _watched_assets:
		return
	_unwatch_assets()
	if a != null and a.has_signal("textures_changed"):
		a.connect("textures_changed", _sync_state)
		_watched_assets = a


func _unwatch_assets() -> void:
	if _watched_assets != null and is_instance_valid(_watched_assets):
		if _watched_assets.is_connected("textures_changed", _sync_state):
			_watched_assets.disconnect("textures_changed", _sync_state)
	_watched_assets = null


func _on_selection_changed() -> void:
	var t := _find_terrain()
	if t != _terrain:
		_unwatch_assets()
		_terrain = t
	_watch_assets()
	_sync_state()


func _find_t3d_list() -> Object:
	if _t3d_list != null and is_instance_valid(_t3d_list):
		return _t3d_list
	_t3d_list = null
	for n in get_tree().root.find_children("TextureList", "", true, false):
		if n.get("selected_list") != null and int(n.get("type")) == 0:
			_t3d_list = n
			break
	return _t3d_list


## Slot selected in Terrain3D's own texture dock, -1 if none / several / dock not found.
func _selected_slot() -> int:
	var l := _find_t3d_list()
	if l == null:
		return -1
	var sel = l.get("selected_list")
	if sel is Array and sel.size() == 1:
		return int(sel[0])
	return -1


func _poll_t3d_selection() -> void:
	if not is_visible_in_tree():
		return
	var cur := _selected_slot()
	if cur != _last_selected:
		_sync_state()


func _albedo_path(ta: Object) -> String:
	if ta == null:
		return ""
	var alb = ta.get("albedo_texture")
	return alb.resource_path if alb != null else ""


func _sync_state() -> void:
	var a = _get_assets()
	var present := {}    # albedo path -> slot id
	var used := 0
	if a != null:
		for i in a.call("get_texture_count"):
			var path := _albedo_path(a.call("get_texture_asset", i))
			if path != "":
				used += 1
				present[path] = i
	var sel := _selected_slot()
	_last_selected = sel
	for key in _buttons:
		_set_state(_buttons[key], present.get(key, -1), sel)
	if _terrain == null:
		_status.text = "Open a scene with a Terrain3D node  -  %d textures found" % _entries.size()
	else:
		var info := "%s: %d / %d textures" % [_terrain.name, used, MAX_TEXTURES]
		if sel >= 0 and a != null:
			var sel_asset: Object = a.call("get_texture_asset", sel) if sel < int(a.call("get_texture_count")) else null
			var sel_name := str(sel_asset.get("name")) if _albedo_path(sel_asset) != "" else "empty"
			info += "   |   Slot #%d selected (%s): click a texture to put it there, Shift+click adds a new slot" % [sel, sel_name]
		else:
			info += "   |   Select a slot in the Terrain3D dock to replace it, or click to add/remove"
		_status.text = info


func _ensure_assets():
	var a = _get_assets()
	if a == null:
		a = ClassDB.instantiate("Terrain3DAssets")
		_terrain.set("assets", a)
	elif str(a.resource_path).ends_with(PACK_LIST_NAME):
		# Never edit a pack's own list file: give the terrain its own copy.
		a = a.duplicate(true)
		_terrain.set("assets", a)
		print("[Terrain Texture Browser] Made the terrain's texture list local to the scene, the pack file stays untouched.")
	_watch_assets()
	return a


func _find_id(a: Object, albedo_path: String) -> int:
	for i in a.call("get_texture_count"):
		if _albedo_path(a.call("get_texture_asset", i)) == albedo_path:
			return i
	return -1


func _empty_asset(id: int) -> Object:
	var ta: Object = ClassDB.instantiate("Terrain3DTextureAsset")
	ta.set("name", "Empty")
	ta.set("id", id)
	return ta


func _on_item_pressed(b: Button) -> void:
	var e: Dictionary = b.get_meta("entry")
	_terrain = _find_terrain()
	if _terrain == null:
		_sync_state()
		return
	var a = _ensure_assets()
	if e.raw and not (ResourceLoader.exists(e.albedo) and ResourceLoader.exists(e.normal)):
		var ok: bool = await _pack_entry(e, _terrain_size(a))
		if not ok:
			return
	var id := _find_id(a, e.albedo)
	var sel := _selected_slot()
	if id >= 0:
		_remove(a, id, e)
	elif sel >= 0 and not Input.is_key_pressed(KEY_SHIFT):
		_replace(a, sel, e)
	else:
		_add(a, e)
	_sync_state()


func _on_item_input(ev: InputEvent, b: Button) -> void:
	var mb := ev as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_RIGHT:
		return
	var e: Dictionary = b.get_meta("entry")
	if not e.raw:
		_status.text = "%s is already packed for Terrain3D - nothing to assign" % e.name
		return
	_map_editor.open_for(e)
	b.accept_event()


## The map window saved a choice (empty data = back to automatic): store it, and if the set
## was already packed, pack it again so the terrain shows the change right away.
func _on_maps_saved(entry: Dictionary, data: Dictionary) -> void:
	var err := Packer.save_override(entry.dir, entry.name, data)
	if err != OK:
		_status.text = "Could not save %s (error %d)" % [entry.dir.path_join(Packer.OVERRIDE_FILE), err]
		return
	var size := 0
	if FileAccess.file_exists(entry.albedo):
		var img := Image.load_from_file(ProjectSettings.globalize_path(entry.albedo))
		if img != null:
			size = img.get_width()
	rescan()
	_log("%s: map types %s" % [entry.name, "set by hand" if not data.is_empty() else "back to automatic"])
	if size == 0:
		return
	var ne := {}
	for e in _entries:
		if e.raw and e.dir == entry.dir and e.name == entry.name:
			ne = e
	if ne.is_empty():
		return
	var fs := EditorInterface.get_resource_filesystem()
	fs.resources_reimported.connect(func(_r): _refresh_terrain_textures(), CONNECT_ONE_SHOT)
	await _pack_entry(ne, size)


func _refresh_terrain_textures() -> void:
	var a = _get_assets()
	if a != null:
		a.call("update_texture_list")
	_sync_state()


func _terrain_size(a: Object) -> int:
	for i in a.call("get_texture_count"):
		var ta: Object = a.call("get_texture_asset", i)
		if _albedo_path(ta) != "":
			return int(ta.get("albedo_texture").get_width())
	return 0


func _pack_entry(e: Dictionary, size: int) -> bool:
	_status.text = "Packing %s for Terrain3D..." % e.name
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	var imgs := Packer.load_maps(e.maps)
	var res := Packer.pack_set(imgs, size)
	if res.size() != 2:
		_status.text = "Could not pack %s - see Output" % e.name
		_log("packing failed for %s, maps: %s" % [e.name, e.maps])
		return false
	if Packer.save_packed(res[0], e.albedo) != OK or Packer.save_packed(res[1], e.normal) != OK:
		_status.text = "Could not save packed files for %s" % e.name
		return false
	var fs := EditorInterface.get_resource_filesystem()
	fs.scan()
	for i in 600:
		await get_tree().process_frame
		if not fs.is_scanning() and ResourceLoader.exists(e.albedo) and ResourceLoader.exists(e.normal):
			break
	var ok := ResourceLoader.exists(e.albedo) and ResourceLoader.exists(e.normal)
	_log("packed %s (%dpx, maps: %s) in %d ms -> %s" % [e.name, res[0].get_width(), ", ".join(e.maps.keys()), Time.get_ticks_msec() - t0, e.albedo.get_base_dir()])
	if not ok:
		_status.text = "%s packed, Godot is still importing - click again in a moment" % e.name
	return ok


func _log(msg: String) -> void:
	print("[Terrain Texture Browser] " + msg)


func _finish_action() -> void:
	undo_redo.add_do_method(a_for_update, "update_texture_list")
	undo_redo.add_undo_method(a_for_update, "update_texture_list")
	undo_redo.add_do_method(self, "_sync_state")
	undo_redo.add_undo_method(self, "_sync_state")
	undo_redo.commit_action()
	EditorInterface.mark_scene_as_unsaved()


var a_for_update: Object


## Returns an error text if albedo's size differs from the textures already on the terrain.
func _size_conflict(a: Object, albedo: Texture2D, skip_id: int, tex_name: String) -> String:
	for i in a.call("get_texture_count"):
		if i == skip_id:
			continue
		var other: Object = a.call("get_texture_asset", i)
		if _albedo_path(other) == "":
			continue
		var other_size: Vector2 = other.get("albedo_texture").get_size()
		if other_size != albedo.get_size():
			return "Size mismatch: terrain uses %dpx, %s is %dpx - use one resolution (2K or 1K) per terrain" % [int(other_size.x), tex_name, albedo.get_width()]
		return ""
	return ""


func _replace(a: Object, sel: int, e: Dictionary) -> void:
	var albedo := load(e.albedo) as Texture2D
	var normal := load(e.normal) as Texture2D
	if albedo == null or normal == null:
		_status.text = "Could not load %s (not imported yet?)" % e.name
		return
	var err := _size_conflict(a, albedo, sel, e.name)
	if err != "":
		_status.text = err
		return
	var count: int = a.call("get_texture_count")
	var slot: Object = a.call("get_texture_asset", sel) if sel < count else null
	a_for_update = a
	undo_redo.create_action("Set terrain slot #%d to %s" % [sel, e.name])
	if slot != null:
		undo_redo.add_do_property(slot, "name", e.name)
		undo_redo.add_do_property(slot, "albedo_texture", albedo)
		undo_redo.add_do_property(slot, "normal_texture", normal)
		undo_redo.add_undo_property(slot, "name", slot.get("name"))
		undo_redo.add_undo_property(slot, "albedo_texture", slot.get("albedo_texture"))
		undo_redo.add_undo_property(slot, "normal_texture", slot.get("normal_texture"))
	else:
		var ta: Object = ClassDB.instantiate("Terrain3DTextureAsset")
		ta.set("name", e.name)
		ta.set("albedo_texture", albedo)
		ta.set("normal_texture", normal)
		var target := mini(sel, count)
		undo_redo.add_do_method(a, "set_texture_asset", target, ta)
		undo_redo.add_undo_method(a, "set_texture_asset", target, null)
	_finish_action()
	_log("slot #%d now uses %s" % [sel, e.name])


func _add(a: Object, e: Dictionary) -> void:
	var albedo := load(e.albedo) as Texture2D
	var normal := load(e.normal) as Texture2D
	if albedo == null or normal == null:
		_status.text = "Could not load %s (not imported yet?)" % e.name
		return
	var err := _size_conflict(a, albedo, -1, e.name)
	if err != "":
		_status.text = err
		return
	var count: int = a.call("get_texture_count")

	a_for_update = a
	# 1) an empty slot in the list -> fill it in place
	for i in count:
		var slot: Object = a.call("get_texture_asset", i)
		if slot != null and _albedo_path(slot) == "":
			undo_redo.create_action("Add terrain texture " + str(e.name))
			undo_redo.add_do_property(slot, "name", e.name)
			undo_redo.add_do_property(slot, "albedo_texture", albedo)
			undo_redo.add_do_property(slot, "normal_texture", normal)
			undo_redo.add_undo_property(slot, "name", slot.get("name"))
			undo_redo.add_undo_property(slot, "albedo_texture", null)
			undo_redo.add_undo_property(slot, "normal_texture", null)
			_finish_action()
			_log("added %s into empty slot #%d" % [e.name, i])
			return
	# 2) otherwise append a new slot
	if count >= MAX_TEXTURES:
		_status.text = "Terrain3D holds at most %d textures - remove one first" % MAX_TEXTURES
		return
	var ta: Object = ClassDB.instantiate("Terrain3DTextureAsset")
	ta.set("name", e.name)
	ta.set("albedo_texture", albedo)
	ta.set("normal_texture", normal)
	undo_redo.create_action("Add terrain texture " + str(e.name))
	undo_redo.add_do_method(a, "set_texture_asset", count, ta)
	undo_redo.add_undo_method(a, "set_texture_asset", count, null)
	_finish_action()
	_log("added %s as slot #%d" % [e.name, count])


func _restore_slots(a: Object, removed: Array) -> void:
	for pair in removed:          # ascending order, each one appends at the end again
		a.call("set_texture_asset", pair[0], pair[1])


func _remove(a: Object, id: int, e: Dictionary) -> void:
	a_for_update = a
	var count: int = a.call("get_texture_count")
	var slot: Object = a.call("get_texture_asset", id)
	undo_redo.create_action("Remove terrain texture " + str(e.name))
	if id == count - 1:
		# last slot: Terrain3D removes it completely, then trim empty slots left at the end
		var removed: Array = []
		var i := id
		while i >= 0:
			var cur: Object = a.call("get_texture_asset", i)
			if i != id and _albedo_path(cur) != "":
				break
			undo_redo.add_do_method(a, "set_texture_asset", i, null)
			removed.push_front([i, cur])
			i -= 1
		undo_redo.add_undo_method(self, "_restore_slots", a, removed)
		_finish_action()
		_log("removed %s (slot #%d), %d slot(s) left" % [e.name, id, a.call("get_texture_count")])
	else:
		# slot in the middle: clear it in place so other textures keep their IDs
		undo_redo.add_do_property(slot, "albedo_texture", null)
		undo_redo.add_do_property(slot, "normal_texture", null)
		undo_redo.add_do_property(slot, "name", "Empty")
		undo_redo.add_undo_property(slot, "albedo_texture", slot.get("albedo_texture"))
		undo_redo.add_undo_property(slot, "normal_texture", slot.get("normal_texture"))
		undo_redo.add_undo_property(slot, "name", slot.get("name"))
		_finish_action()
		_log("cleared %s from slot #%d (slot kept empty so painted IDs don't shift)" % [e.name, id])
