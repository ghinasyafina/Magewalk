extends CharacterBody3D

@export_group("Camera")
@export_range(0.0, 1.0) var mouse_sensitivity := 0.25
@export var tilt_upper_limit := PI / 3.0
@export var tilt_lower_limit := -PI / 6.0

@export_group("Movement")
@export var move_speed := 5.0  # Reduced from 8.0 - lower = slower walking
@export var sprint_speed := 10.0  # Reduced from 14.0 - lower = slower sprinting
@export var acceleration := 25.0  # Increased from 20.0 - higher = less sliding
@export var deceleration := 30.0  # New - higher = stops faster when no input
@export var rotation_speed := 12.0
@export var jump_impulse := 12.0

@export_group("Dash")
@export var dash_speed := 18.0  # Reduced from 25.0 - lower = shorter dash distance
@export var dash_duration := 0.4  # Reduced from 0.6 - shorter = less sliding
@export var dash_cooldown := 1.5

@export_group("Camera Shake")
@export var dash_shake_intensity := 2.0  # Much stronger shake
@export var dash_shake_duration := 0.3  # Slightly longer duration
@export var dash_shake_frequency := 40.0  # Frequency of shake oscillation

@export_group("Audio")
@export var footstep_walk_sound: AudioStream
@export var footstep_run_sound: AudioStream
@export var jump_sound: AudioStream
@export var land_sound: AudioStream
@export var dash_sound: AudioStream
@export var footstep_volume_db := -15.0
@export var jump_volume_db := -5.0
@export var land_volume_db := -23.0
@export var dash_volume_db := -15.0

@export_group("Sprint")
@export var sprint_acceleration := 25.0

# Jump timing controls
@export var jump_idle_min_time := 0.3  # Minimum time to stay in jump_idle

var camera_input_direction := Vector2.ZERO
var last_movement_direction := Vector3.BACK
var _gravity := -30.0

# Movement state tracking
enum MovementState {
	NORMAL,
	SPRINTING,
	DASHING
}

var movement_state = MovementState.NORMAL

# Dash state tracking
var dash_timer := 0.0
var dash_direction := Vector3.ZERO
var dash_cooldown_timer := 0.0
var is_dash_available := true

# Sprint state tracking
var is_sprint_held := false

# Camera shake variables
var shake_intensity := 0.0
var shake_timer := 0.0
var shake_time_elapsed := 0.0
var shake_offset := Vector3.ZERO

# Audio variables
var footstep_timer := 0.0
var footstep_interval_walk := 0.5  # Time between footsteps when walking
var footstep_interval_run := 0.3   # Time between footsteps when running

# Jump state tracking
enum JumpState {
	NOT_JUMPING,
	JUMP_START,
	JUMP_IDLE, 
	JUMP_FALL,
	JUMP_LANDING
}

var jump_state = JumpState.NOT_JUMPING
var jump_idle_timer := 0.0
var last_animation_called := ""

@onready var camera_pivot: Node3D = $CameraPivot
@onready var _camera: Camera3D = %Camera3D
@onready var _skin: Mage = %Mage   # your Mage script
@onready var audio_player: AudioStreamPlayer = $AudioStreamPlayer  # For non-positional sounds
@onready var audio_player_3d: AudioStreamPlayer3D = $AudioStreamPlayer3D  # For positional sounds

func _ready():
	AudioManager.play_music(preload("res://audio/music/background_music.ogg"))

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("left_click"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _unhandled_input(event: InputEvent) -> void:
	var is_camera_motion := (
		event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED
	)
	if is_camera_motion:
		camera_input_direction = event.screen_relative * mouse_sensitivity

func _physics_process(delta: float) -> void:
	# Update dash cooldown
	if dash_cooldown_timer > 0.0:
		dash_cooldown_timer -= delta
		if dash_cooldown_timer <= 0.0:
			is_dash_available = true
	
	# Update camera shake
	update_camera_shake(delta)
	
	# Update footstep audio
	update_footstep_audio(delta)
	
	# Vertical camera rotation
	camera_pivot.rotation.x += camera_input_direction.y * delta
	camera_pivot.rotation.x = clamp(camera_pivot.rotation.x, tilt_lower_limit, tilt_upper_limit)
	
	# Horizontal camera rotation
	camera_pivot.rotation.y -= camera_input_direction.x * delta
	camera_input_direction = Vector2.ZERO
	
	# Movement input
	var raw_input := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var forward := _camera.global_basis.z
	var right := _camera.global_basis.x
	var move_direction := (forward * raw_input.y + right * raw_input.x).normalized()
	move_direction.y = 0.0
	
	# Handle sprint input
	is_sprint_held = Input.is_action_pressed("sprint")  # Add "sprint" action to your input map
	
	# Handle dash input (can now dash in air too!)
	var is_starting_dash := (Input.is_action_just_pressed("dash") and 
							is_dash_available and 
							movement_state != MovementState.DASHING and
							move_direction.length() > 0.1)  # Only dash if moving
	
	if is_starting_dash:
		start_dash(move_direction)
	
	# Update movement state and handle movement
	update_movement_state(move_direction, delta)
	
	# Update animation tree parameters for transitions
	update_animation_parameters(move_direction)
	
	# Character rotation (don't rotate during dash)
	if movement_state != MovementState.DASHING:
		if move_direction.length() > 0.2:
			last_movement_direction = move_direction
		var target_angle := Vector3.FORWARD.signed_angle_to(last_movement_direction, Vector3.UP)
		_skin.rotation.y = lerp_angle(_skin.rotation.y, target_angle, rotation_speed * delta)
	
	# Apply velocity
	var y_velocity := velocity.y
	velocity.y = 0.0
	
	if movement_state == MovementState.DASHING:
		# During dash, move in dash direction at dash speed
		# Maintain horizontal dash movement but allow gravity in air
		velocity.x = dash_direction.x * dash_speed
		velocity.z = dash_direction.z * dash_speed
		
		# Only apply gravity if we're in the air (allows ground dashes to stay on ground)
		if not is_on_floor():
			velocity.y += _gravity * delta * 0.3  # Reduced gravity during air dash
	else:
		# Normal movement
		var current_speed = sprint_speed if movement_state == MovementState.SPRINTING else move_speed
		var current_accel = sprint_acceleration if movement_state == MovementState.SPRINTING else acceleration
		
		if move_direction.length() > 0.1:
			# Moving - accelerate toward target speed
			velocity = velocity.move_toward(move_direction * current_speed, current_accel * delta)
		else:
			# Not moving - decelerate to stop
			velocity = velocity.move_toward(Vector3.ZERO, deceleration * delta)
	
	velocity.y = y_velocity + _gravity * delta
	
	# Jump input (can't jump while dashing, but can dash while jumping!)
	var is_starting_jump := (Input.is_action_just_pressed("jump") and 
							is_on_floor() and 
							jump_state == JumpState.NOT_JUMPING and
							movement_state != MovementState.DASHING)
	if is_starting_jump:
		velocity.y += jump_impulse
		jump_state = JumpState.JUMP_START
		jump_idle_timer = 0.0
		call_animation("jump")
		play_sound(jump_sound, jump_volume_db)
	
	move_and_slide()
	
	# Update jump state machine
	update_jump_state(delta)
	
	# Handle animations based on current state
	handle_animations()

func start_dash(direction: Vector3) -> void:
	movement_state = MovementState.DASHING
	dash_direction = direction
	dash_timer = dash_duration
	is_dash_available = false
	dash_cooldown_timer = dash_cooldown
	call_animation("dash")
	
	# Start intense camera shake
	start_camera_shake(dash_shake_intensity, dash_shake_duration)
	
	# Play dash sound
	play_sound(dash_sound, dash_volume_db)
	
	# Reset vertical velocity for air dashes (like Jett)
	if not is_on_floor():
		velocity.y = 0.0  # Neutralize fall velocity for clean air dash

func update_movement_state(move_direction: Vector3, delta: float) -> void:
	match movement_state:
		MovementState.DASHING:
			dash_timer -= delta
			if dash_timer <= 0.0:
				movement_state = MovementState.NORMAL
				# Don't force animation update - let natural animation handling take over
		
		MovementState.NORMAL, MovementState.SPRINTING:
			# Check if we should be sprinting
			var should_sprint = is_sprint_held and move_direction.length() > 0.1 and is_on_floor()
			
			if should_sprint and movement_state != MovementState.SPRINTING:
				movement_state = MovementState.SPRINTING
			elif not should_sprint and movement_state == MovementState.SPRINTING:
				movement_state = MovementState.NORMAL

func update_jump_state(delta: float) -> void:
	match jump_state:
		JumpState.JUMP_START:
			if not is_on_floor():
				jump_state = JumpState.JUMP_IDLE
				jump_idle_timer = 0.0
		
		JumpState.JUMP_IDLE:
			jump_idle_timer += delta
			# Stay in jump_idle for minimum time OR while moving upward
			# Add threshold to prevent flickering around velocity.y = 0
			if jump_idle_timer >= jump_idle_min_time and velocity.y <= -5.0:  # Reduced threshold from -10.0
				jump_state = JumpState.JUMP_FALL
		
		JumpState.JUMP_FALL:
			if is_on_floor():
				jump_state = JumpState.JUMP_LANDING
				# Play landing sound when we hit the ground
				play_positional_sound(land_sound, land_volume_db)
		
		JumpState.JUMP_LANDING:
			# Check what the current animation state is
			var current_state = _skin.state_machine.get_current_node()
			# If we're back to Idle, the landing animation finished
			if current_state == "Idle":
				jump_state = JumpState.NOT_JUMPING
		
		JumpState.NOT_JUMPING:
			# If we're not on the floor and not in another jump state, we must be falling
			if not is_on_floor() and velocity.y < -2.0:  # Add small threshold to avoid flicker
				jump_state = JumpState.JUMP_FALL

func handle_animations() -> void:
	# Dash animations have highest priority (can override jump animations)
	if movement_state == MovementState.DASHING:
		call_animation("dash")
		return
	
	# Jump animations take priority over ground movement
	match jump_state:
		JumpState.JUMP_START:
			call_animation("jump")
			return
		
		JumpState.JUMP_IDLE:
			call_animation("jump_idle")
			return
		
		JumpState.JUMP_FALL:
			call_animation("fall")
			return
		
		JumpState.JUMP_LANDING:
			call_animation("jump_land")
			return
	
	# Ground-based animations (only when not jumping and not dashing)
	if is_on_floor():
		match movement_state:
			MovementState.SPRINTING:
				var ground_speed := Vector2(velocity.x, velocity.z).length()
				if ground_speed > 0.1:
					call_animation("sprint")
				else:
					call_animation("idle")
			
			MovementState.NORMAL:
				var ground_speed := Vector2(velocity.x, velocity.z).length()
				if ground_speed > 0.1:
					call_animation("move")
				else:
					call_animation("idle")

func call_animation(anim_name: String) -> void:
	# Only call animation if it's different from the last one
	# AND if we're not in a transition state
	var current_state = _skin.state_machine.get_current_node()
	
	# Special handling for landing - don't interrupt it
	if current_state == "Jump_Land" and anim_name != "jump_land":
		return
	
	# Special handling for dash - don't interrupt it while dashing
	if movement_state == MovementState.DASHING and anim_name != "dash":
		return
	
	if last_animation_called != anim_name:
		last_animation_called = anim_name
		match anim_name:
			"jump":
				_skin.jump()
			"jump_idle":
				_skin.jump_idle()
			"fall":
				_skin.fall()
			"jump_land":
				_skin.jump_land()
			"move":
				_skin.move()
			"sprint":
				_skin.sprint()
			"dash":
				_skin.dash()
			"idle":
				_skin.idle()

func force_animation_update(move_direction: Vector3) -> void:
	# Reset last_animation_called to force an animation update
	last_animation_called = ""
	
	# Determine what animation should play based on current state
	if is_on_floor():
		match movement_state:
			MovementState.SPRINTING:
				var ground_speed := Vector2(velocity.x, velocity.z).length()
				if ground_speed > 0.1:
					call_animation("sprint")
				else:
					call_animation("idle")
			
			MovementState.NORMAL:
				var ground_speed := Vector2(velocity.x, velocity.z).length()
				if ground_speed > 0.1:
					call_animation("move")
				else:
					call_animation("idle")

func update_animation_parameters(move_direction: Vector3) -> void:
	# Update animation tree parameters for transition conditions
	var ground_speed := Vector2(velocity.x, velocity.z).length()
	var is_moving := ground_speed > 0.1
	
	# Set parameters that your Animation Tree transitions can use
	_skin.animation_tree.set("parameters/is_dashing", movement_state == MovementState.DASHING)
	_skin.animation_tree.set("parameters/is_sprinting", movement_state == MovementState.SPRINTING)
	_skin.animation_tree.set("parameters/is_moving", is_moving)
	_skin.animation_tree.set("parameters/is_grounded", is_on_floor())

func start_camera_shake(intensity: float, duration: float) -> void:
	shake_intensity = intensity
	shake_timer = duration
	shake_time_elapsed = 0.0

func update_camera_shake(delta: float) -> void:
	if shake_timer > 0.0:
		shake_timer -= delta
		shake_time_elapsed += delta
		
		# Create more intense shake with decay curve
		var progress = shake_time_elapsed / dash_shake_duration
		var decay = 1.0 - pow(progress, 2.0)  # Quadratic decay for more punch
		var current_intensity = shake_intensity * decay
		
		# High-frequency shake for snappy feel (like Jett dash)
		var shake_x = sin(shake_time_elapsed * dash_shake_frequency) * current_intensity
		var shake_y = cos(shake_time_elapsed * dash_shake_frequency * 1.3) * current_intensity
		var shake_z = sin(shake_time_elapsed * dash_shake_frequency * 0.8) * current_intensity * 0.5
		
		# Add some randomness for more chaotic feel
		shake_x += randf_range(-current_intensity * 0.3, current_intensity * 0.3)
		shake_y += randf_range(-current_intensity * 0.3, current_intensity * 0.3)
		
		shake_offset = Vector3(shake_x, shake_y, shake_z)
		
		# Apply shake to camera
		_camera.position = shake_offset
	else:
		# No shake - smoothly return to center
		shake_offset = shake_offset.lerp(Vector3.ZERO, delta * 20.0)
		_camera.position = shake_offset

func play_sound(sound: AudioStream, volume_db: float = 0.0) -> void:
	if sound and audio_player:
		audio_player.stream = sound
		audio_player.volume_db = volume_db
		audio_player.play()

func play_positional_sound(sound: AudioStream, volume_db: float = 0.0) -> void:
	if sound and audio_player_3d:
		audio_player_3d.stream = sound
		audio_player_3d.volume_db = volume_db
		audio_player_3d.play()

func update_footstep_audio(delta: float) -> void:
	# Only play footsteps when on ground and moving (not dashing)
	if is_on_floor() and movement_state != MovementState.DASHING:
		var ground_speed := Vector2(velocity.x, velocity.z).length()
		
		if ground_speed > 0.1:  # Character is moving
			footstep_timer += delta
			
			var current_interval: float
			var current_sound: AudioStream
			
			# Determine footstep timing and sound based on movement state
			match movement_state:
				MovementState.SPRINTING:
					current_interval = footstep_interval_run
					current_sound = footstep_run_sound
				MovementState.NORMAL:
					current_interval = footstep_interval_walk
					current_sound = footstep_walk_sound
			
			# Play footstep sound at intervals
			if footstep_timer >= current_interval:
				footstep_timer = 0.0
				play_positional_sound(current_sound, footstep_volume_db)
		else:
			# Reset timer when not moving
			footstep_timer = 0.0
	else:
		# Reset timer when not on ground or dashing
		footstep_timer = 0.0
