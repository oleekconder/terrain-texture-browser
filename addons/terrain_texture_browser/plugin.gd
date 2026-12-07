@tool
extends EditorPlugin

var _dock: Control


func _enter_tree() -> void:
	_dock = preload("browser_dock.gd").new()
	_dock.undo_redo = get_undo_redo()
	add_control_to_bottom_panel(_dock, "Terrain Textures")


func _exit_tree() -> void:
	if _dock:
		remove_control_from_bottom_panel(_dock)
		_dock.queue_free()
		_dock = null
