extends Node3D
## 入口：世界 + 飞机 + HUD

var world: FlightWorld
var plane: FlightPlane
var hud
var logger: FlightLogger

func _ready() -> void:
	Loc.load_lang()
	world = FlightWorld.new()
	add_child(world)
	plane = FlightPlane.new()
	add_child(plane)
	hud = CanvasLayer.new()
	hud.set_script(load("res://hud.gd"))
	hud.plane = plane
	plane.hud = hud
	hud.on_start = func():
		plane.running = true
	add_child(hud)
	var audio := FlightAudio.new()
	add_child(audio)
	audio.setup(plane)
	logger = FlightLogger.new()
	add_child(logger)
	logger.setup(plane, hud)
