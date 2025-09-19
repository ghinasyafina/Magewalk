class_name Mage
extends Node3D

@onready var animation_tree: AnimationTree = $AnimationTree
@onready var state_machine: AnimationNodeStateMachinePlayback = animation_tree.get("parameters/playback")
@onready var move_tilt_path: String = "parameters/Move/tilt/add_amount"

var run_tilt := 0.0 : set = set_run_tilt

func set_run_tilt(value: float) -> void:
	run_tilt = clamp(value, -1.0, 1.0)
	animation_tree.set(move_tilt_path, run_tilt)

func idle(): 
	state_machine.travel("Idle")
	
func move(): 
	state_machine.travel("Walking_B")
	
func sprint():
	state_machine.travel("Running_A")

func dash():
	state_machine.travel("Dodge_Forward")
	
func fall(): 
	state_machine.travel("Jump_Land")
	
func jump(): 
	state_machine.travel("Jump_Start")

func jump_idle():
	state_machine.travel("Jump_Idle")

func jump_land():
	state_machine.travel("Jump_Land")
	
func edge_grab(): 
	state_machine.travel("EdgeGrab")
	
func wall_slide(): 
	state_machine.travel("WallSlide")
