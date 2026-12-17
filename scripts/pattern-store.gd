extends RefCounted
## Saves and loads patterns as small JSON files in Godot's per-user data
## folder ("user://"). On macOS that is
## ~/Library/Application Support/Godot/app_userdata/Step Sixteen/patterns.
##
## Since version 6 a file is a whole project: shared settings, 64 pattern
## slots (banks A-D, 16 each; an empty slot is {}) and the song:
## {
##     "version": 6,
##     "tempo": 120, "master": 0.6, "current": 0,
##     "patterns": [ { one pattern, as below, without tempo/master }, {}, ... ],
##     "song": [ { "pattern": 0, "repeats": 2, "mutes": ["kick"] }, ... ]
## }
##
## One pattern (and, before version 6, a whole file) looks like this:
## {
##     "version": 5,
##     "tempo": 120,
##     "master": 0.6,
##     "swing": 0.5,                                # 0.2 .. 0.8, 0.5 = straight
##     "accent_amount": 0.5,
##     "accents": [1, 0, 0, 0, ...],               # 1 = accented step
##     "steps": { "kick": [1, 0, 2, 3, ...], ... },   # 0 off, 1 hit, 2 tie, 3 rest
##     "sounds": { "kick": { "tune": 0.5, "fx": 1, "ring_freq": 0.5, ... }, ... },
##     "sends": { "kick": { "reverb": 0.2, "delay": 0.0 }, ... },   # 0 .. 1
##     "effects": {
##         "reverb_decay": 0.5,       # 0 .. 1
##         "reverb_color": 0.0,       # -1 (dark) .. 1 (bright)
##         "delay_division": 12,      # index into TapeDelay.DIVISIONS
##         "delay_feedback": 0.4,     # 0 .. 1.1
##         "delay_sync": true,        # false = free time in ms
##         "delay_ms": 375            # 1 .. 2000
##     },
##     "locks": { "kick": { "4": { "tune": 0.7, "send_delay": 0.5 } }, ... }
##                # parameter locks: step (0-15) -> knob id or send -> 0 .. 1
## }
## Older files still load; anything they lack uses the defaults.

const TapeDelay := preload("res://scripts/tape-delay.gd")

const PATTERN_DIR := "user://patterns"
const FORMAT_VERSION := 6
const SLOT_COUNT := 64
const MAX_REPEATS := 64
const SEND_LOCK_IDS := ["send_reverb", "send_delay"]
const HIGHEST_STEP_VALUE := 3
const HIGHEST_FX_VALUE := 2  # DrumSynth.Fx: 0 off, 1 ring mod, 2 FM


## Turns whatever the player typed into a safe file name: letters, digits,
## spaces, dashes and underscores only. Returns "" if nothing usable is left.
static func sanitize_name(raw_name: String) -> String:
    var regex := RegEx.create_from_string("[^A-Za-z0-9 _-]")
    return regex.sub(raw_name, "", true).strip_edges().left(40)


## Names of all saved patterns, sorted alphabetically.
static func list_names() -> PackedStringArray:
    var names := PackedStringArray()
    for file_name in DirAccess.get_files_at(PATTERN_DIR):
        if file_name.get_extension() == "json":
            names.append(file_name.get_basename())
    names.sort()
    return names


static func delete_pattern(pattern_name: String) -> Error:
    return DirAccess.remove_absolute(_path_for(pattern_name))


static func exists(pattern_name: String) -> bool:
    return FileAccess.file_exists(_path_for(pattern_name))


## Writes the pattern to disk. Returns OK, or an error code on failure.
static func save_pattern(pattern_name: String, data: Dictionary) -> Error:
    var dir_error := DirAccess.make_dir_recursive_absolute(PATTERN_DIR)
    if dir_error != OK:
        return dir_error
    var file := FileAccess.open(_path_for(pattern_name), FileAccess.WRITE)
    if file == null:
        return FileAccess.get_open_error()
    var stored := data.duplicate(true)
    stored["version"] = FORMAT_VERSION
    file.store_string(JSON.stringify(stored, "    "))
    return OK


## Reads a pattern from disk and keeps only values that make sense, so a
## hand-edited or damaged file can't break the app. Returns {"tempo",
## "master", "swing", "accent_amount", "accents", "steps", "sounds", "sends",
## "effects", "locks"},
## or {} if the file can't be read.
## `parameters` maps instrument id -> list of knob ids it accepts.
##
## A project file (version 6+) instead returns {"tempo", "master", "current",
## "song", "patterns"}, where each pattern is checked the same way (or {}).
static func load_pattern(pattern_name: String, parameters: Dictionary, step_count: int) -> Dictionary:
    var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(_path_for(pattern_name)))
    if not data is Dictionary:
        return {}
    var version := _number_or(data.get("version"), 1)
    if data.get("patterns") is Array:
        return _parse_project(data, parameters, step_count, version)
    var pattern := parse_pattern(data, parameters, step_count, version)
    if not pattern.is_empty():
        pattern["tempo"] = _number_or(data.get("tempo"), 120.0)
        pattern["master"] = clampf(_number_or(data.get("master"), 0.6), 0.0, 1.0)
    return pattern


static func _parse_project(data: Dictionary, parameters: Dictionary, step_count: int, version: float) -> Dictionary:
    var patterns: Array[Dictionary] = []
    for slot in SLOT_COUNT:
        var entry: Variant = data["patterns"][slot] if slot < data["patterns"].size() else null
        patterns.append(parse_pattern(entry, parameters, step_count, version) if entry is Dictionary else {})
    var song: Array[Dictionary] = []
    var saved_song: Variant = data.get("song")
    if saved_song is Array:
        for row: Variant in saved_song:
            if not row is Dictionary:
                continue
            var mutes: Array[String] = []
            var saved_mutes: Variant = row.get("mutes")
            if saved_mutes is Array:
                for instrument_id: Variant in saved_mutes:
                    if parameters.has(instrument_id):
                        mutes.append(String(instrument_id))
            song.append({
                "pattern": clampi(int(_number_or(row.get("pattern"), 0)), 0, SLOT_COUNT - 1),
                "repeats": clampi(int(_number_or(row.get("repeats"), 1)), 1, MAX_REPEATS),
                "mutes": mutes,
            })
    return {
        "tempo": _number_or(data.get("tempo"), 120.0),
        "master": clampf(_number_or(data.get("master"), 0.6), 0.0, 1.0),
        "current": clampi(int(_number_or(data.get("current"), 0)), 0, SLOT_COUNT - 1),
        "patterns": patterns,
        "song": song,
    }


## Checks one pattern's data. Returns {} if it has no steps at all.
static func parse_pattern(data: Dictionary, parameters: Dictionary, step_count: int, version: float) -> Dictionary:
    if not data.get("steps") is Dictionary:
        return {}

    var steps := {}
    for instrument_id: String in parameters:
        var row: Variant = data["steps"].get(instrument_id)
        if row is Array and row.size() == step_count:
            var values: Array[int] = []
            for value: Variant in row:
                values.append(_to_step_value(value))
            steps[instrument_id] = values

    var sounds := {}
    var saved_sounds: Variant = data.get("sounds")
    for instrument_id: String in parameters:
        sounds[instrument_id] = {}
        if not saved_sounds is Dictionary or not saved_sounds.get(instrument_id) is Dictionary:
            continue
        for knob_id: String in parameters[instrument_id]:
            var knob_value: Variant = saved_sounds[instrument_id].get(knob_id)
            if knob_value is float or knob_value is int:
                sounds[instrument_id][knob_id] = clampf(knob_value, 0.0, 1.0)
        var fx_type: Variant = saved_sounds[instrument_id].get("fx")
        if fx_type is float or fx_type is int:
            sounds[instrument_id]["fx"] = clampi(int(fx_type), 0, HIGHEST_FX_VALUE)

    var sends := {}
    var saved_sends: Variant = data.get("sends")
    for instrument_id: String in parameters:
        var pad_sends: Variant = saved_sends.get(instrument_id) if saved_sends is Dictionary else null
        if not pad_sends is Dictionary:
            pad_sends = {}
        sends[instrument_id] = {
            "reverb": clampf(_number_or(pad_sends.get("reverb"), 0.0), 0.0, 1.0),
            "delay": clampf(_number_or(pad_sends.get("delay"), 0.0), 0.0, 1.0),
        }

    var locks := {}
    var saved_locks: Variant = data.get("locks")
    for instrument_id: String in parameters:
        locks[instrument_id] = {}
        var pad_locks: Variant = saved_locks.get(instrument_id) if saved_locks is Dictionary else null
        if not pad_locks is Dictionary:
            continue
        for step_key: Variant in pad_locks:
            var step := int(step_key) if String(step_key).is_valid_int() else -1
            var step_locks: Variant = pad_locks[step_key]
            if step < 0 or step >= step_count or not step_locks is Dictionary:
                continue
            var kept := {}
            for lock_id: Variant in step_locks:
                var allowed: bool = parameters[instrument_id].has(lock_id) or SEND_LOCK_IDS.has(lock_id)
                var lock_value: Variant = step_locks[lock_id]
                if allowed and (lock_value is float or lock_value is int):
                    kept[String(lock_id)] = clampf(lock_value, 0.0, 1.0)
            if not kept.is_empty():
                locks[instrument_id][step] = kept

    var saved_effects: Variant = data.get("effects")
    if not saved_effects is Dictionary:
        saved_effects = {}
    var effects := {
        "reverb_decay": clampf(_number_or(saved_effects.get("reverb_decay"), 0.5), 0.0, 1.0),
        "reverb_color": clampf(_number_or(saved_effects.get("reverb_color"), 0.0), -1.0, 1.0),
        "delay_division": clampi(int(_number_or(saved_effects.get("delay_division"), TapeDelay.DEFAULT_DIVISION)),
            0, TapeDelay.DIVISIONS.size() - 1),
        "delay_feedback": clampf(_number_or(saved_effects.get("delay_feedback"), 0.4), 0.0, TapeDelay.MAX_FEEDBACK),
        "delay_sync": saved_effects.get("delay_sync", true) != false,
        "delay_ms": clampf(_number_or(saved_effects.get("delay_ms"), 375.0), TapeDelay.MIN_MS, TapeDelay.MAX_MS),
    }

    var accents: Array[int] = []
    accents.resize(step_count)
    accents.fill(0)
    var saved_accents: Variant = data.get("accents")
    if saved_accents is Array and saved_accents.size() == step_count:
        for step in step_count:
            accents[step] = 1 if _to_step_value(saved_accents[step]) == 1 else 0

    return {
        "swing": _load_swing(data, version),
        "accent_amount": clampf(_number_or(data.get("accent_amount"), 0.5), 0.0, 1.0),
        "accents": accents,
        "steps": steps,
        "sounds": sounds,
        "sends": sends,
        "effects": effects,
        "locks": locks,
    }


## Version 2 stored swing as 0 (straight) .. 1 (heaviest, 75%); version 3
## stores where the off-beat lands, 0.2 .. 0.8 with 0.5 straight.
static func _load_swing(data: Dictionary, version: float) -> float:
    var swing := _number_or(data.get("swing"), 0.5)
    if version < 3:
        swing = 0.5 + clampf(swing, 0.0, 1.0) * 0.25
    return clampf(swing, 0.2, 0.8)


static func _to_step_value(value: Variant) -> int:
    if value is bool:
        return 1 if value else 0
    if value is float or value is int:
        return clampi(int(value), 0, HIGHEST_STEP_VALUE)
    return 0


static func _number_or(value: Variant, fallback: float) -> float:
    return float(value) if (value is float or value is int) else fallback


static func _path_for(pattern_name: String) -> String:
    return PATTERN_DIR.path_join(pattern_name + ".json")
