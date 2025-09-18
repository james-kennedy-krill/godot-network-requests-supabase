extends Control

# ---- Configure these in the Inspector or hardcode them here ----
@export var supabase_url: String = "https://bvuffijckgkdfjhfoyux.supabase.co"
@export var anon_key: String = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJ2dWZmaWpja2drZGZqaGZveXV4Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTgxNTU0MDQsImV4cCI6MjA3MzczMTQwNH0.2RlbFbFzZOfnOJbiH1q33FGgVa_XQPuzvB3rjTdLJ3Q"
@export var table_name: String = "music"   # Your table
@export var display_field: String = "title" # Column to show in the list
@export var order_by: String = "title"      # Optional order column
@export var page_size: int = 10
@export var page: int = 0                  # 0-based page index
@export var storage_needs_auth: bool = false
# If your Supabase Storage objects need auth headers (private bucket or direct /object endpoints),
# set this true to send the anon key as a Bearer for the audio GET.

@onready var http_audio: HTTPRequest   = $HttpAudio
@onready var music: AudioStreamPlayer  = $MusicPlayer
@onready var http: HTTPRequest      = $Http
@onready var list: ItemList         = $List
@onready var refresh_btn: Button    = $HBoxContainer/RefreshBtn
@onready var search_input: LineEdit = $HBoxContainer/SearchInput

var _last_rows: Array = []  # Keep the raw rows if you need extra data on selection
var _last_audio_url: String = ""


func _ready() -> void:
	http.request_completed.connect(_on_http_request_completed)
	refresh_btn.pressed.connect(_on_refresh_pressed)
	list.item_selected.connect(_on_item_selected)
	
	http_audio.request_completed.connect(_on_audio_request_completed)

	# Initial load:
	_fetch_rows()

func _on_refresh_pressed() -> void:
	page = 0
	_fetch_rows()

func _fetch_rows() -> void:
	if supabase_url.is_empty() or anon_key.is_empty():
		push_error("Supabase URL or anon key not set.")
		return

	var qs: String = "?select=*"
	if order_by != "":
		qs += "&order=%s.asc" % order_by

	var q: String = search_input.text.strip_edges()
	if q != "":
		qs += "&%s=ilike.*%s*" % [display_field, q.uri_encode()]

	var url: String = "%s/rest/v1/%s%s" % [supabase_url, table_name, qs]

	var headers := PackedStringArray([
		"apikey: %s" % anon_key,
		"Authorization: Bearer %s" % anon_key,
		"Accept: application/json",
		"Prefer: count=exact",
		"Range: %d-%d" % [page * page_size, page * page_size + page_size - 1],
	])

	var err: int = http.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		push_error("HTTPRequest error: %s" % err)


func _on_http_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != OK:
		push_error("Network error: %s" % result)
		return

	if response_code != 200:
		var err_text: String = body.get_string_from_utf8()
		push_error("Supabase error %d: %s" % [response_code, err_text])
		return

	var text: String = body.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text)

	if parsed is Array:
		var rows: Array = parsed
		_last_rows = rows
		_populate_list(rows)
	else:
		push_error("Unexpected response (not an array).")

func _populate_list(rows: Array) -> void:
	list.clear()
	for r in rows:
		var label := ""
		if r.has(display_field):
			label = str(r[display_field])
		else:
			# If the field doesn’t exist, fall back to JSON string
			label = JSON.stringify(r)
		list.add_item(label)

func _on_item_selected(index: int) -> void:
	if index < 0 or index >= _last_rows.size():
		return
	var row: Dictionary = _last_rows[index]
	if row.has("url") and typeof(row["url"]) == TYPE_STRING:
		_fetch_audio_and_play(row["url"])
	else:
		push_warning("Selected row has no 'url' string.")

func _fetch_audio_and_play(url: String) -> void:
	if not url.begins_with("http"):
		push_error("Invalid audio URL.")
		return

	_last_audio_url = url   # <-- store it here

	var headers := PackedStringArray([])
	if storage_needs_auth and not anon_key.is_empty():
		headers.append("Authorization: Bearer %s" % anon_key)
		headers.append("apikey: %s" % anon_key)

	var err: int = http_audio.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		push_error("Audio request error: %s" % err)


func _on_audio_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != OK:
		push_error("Audio network error: %s" % result)
		return

	if response_code != 200 and response_code != 206:
		var err_text: String = body.get_string_from_utf8()
		push_error("Audio HTTP %d: %s" % [response_code, err_text])
		return

	if body.is_empty():
		push_error("Audio response had no data.")
		return

	var ext: String = _last_audio_url.get_file().get_extension().to_lower()

	var stream: AudioStream
	
	match ext:
		"ogg":
			# 4.5+ way: build from bytes
			var s := AudioStreamOggVorbis.load_from_buffer(body)
			s.loop = true
			stream = s
		"mp3":
			# MP3 still supports a data property, but this also exists:
			var s := AudioStreamMP3.load_from_buffer(body)
			s.loop = true
			stream = s
		"wav":
			var s := AudioStreamWAV.new()
			s.data = body                      # WAV still uses .data
			s.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream = s
		_:
			push_error("Unsupported audio format: %s" % ext)
			return

	music.stop()
	music.stream = stream
	music.play()
