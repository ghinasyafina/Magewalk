extends Node

@onready var music_player: AudioStreamPlayer = AudioStreamPlayer.new()

var music_volume_db := -160.0

func _ready():
	add_child(music_player)

func play_music(music: AudioStream, volume_db: float = -15.0):
	music_player.stream = music
	music_player.volume_db = volume_db
	music_player.play()

func stop_music():
	music_player.stop()
