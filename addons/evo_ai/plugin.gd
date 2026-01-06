@tool
extends EditorPlugin

func _enter_tree():
	add_autoload_singleton("EvoManager", "res://addons/evo_ai/EvoManager.gd")

func _exit_tree():
	remove_autoload_singleton("EvoManager")


