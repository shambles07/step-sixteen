extends RefCounted
## The sound engine: a tiny mixer plus a sample-accurate step clock.
##
## One AudioStreamGenerator plays a short buffer that fill() keeps topped up
## every frame. Steps are scheduled by counting audio frames (samples), not by
## frame time, so the beat stays steady even if the screen stutters.
##
## Each instrument plays one sound at a time, like a hardware drum machine: a
## new hit cuts the previous one off, a REST step cuts it off, and the closed
## hat also cuts off the open hat (a "choke"). A TIE step adds nothing, so the
## sound keeps ringing until a hit or rest on that instrument ends it.
##
## Accent is one row shared by all drums: every hit on an accented step plays
## louder. Swing moves every second 16th note: later for a shuffle, earlier
## for a pushed feel.
##
## Effects: each pad has a Reverb send and a Delay send (how much of it goes to
## each effect). The delay runs here in code (see tape-delay.gd). The reverb is
## Godot's built-in reverb on its own audio bus, fed by a second generator that
## stays in step with the first. A limiter on the Master bus protects your
## ears and speakers from runaway feedback.

const DrumSynth := preload("res://scripts/drum-synth.gd")
const TapeDelay := preload("res://scripts/tape-delay.gd")

## What a step can hold for one instrument. Saved files use these numbers.
enum Step { OFF, HIT, TIE, REST }

const BUFFER_SECONDS := 0.08
const FADE_FRAMES := 96  # About 2 ms: short enough to sound instant, long enough to avoid clicks.
const CHOKES := {"closed_hat": ["open_hat"]}
const REVERB_BUS := "Reverb"
## Godot's filters go from about 20 Hz to 20 kHz; Color moves within these.
const DARKEST_HZ := 700.0
const BRIGHTEST_HZ := 1800.0
## Keeps peaks just under full scale (0 dB).
const LIMITER_CEILING_DB := -0.3

var tempo := 120.0
var master_gain := 0.6
var metronome_enabled := false
## 0..1: how much louder accented hits are (up to twice as loud).
var accent_amount := 0.5
## Where the second 16th of each pair lands, as a share of the pair:
## 0.5 is straight, up to 0.8 is a heavy shuffle, down to 0.2 is pushed early.
var swing := 0.5
var is_playing := false
var mix_rate := 44100.0
## instrument id -> {"reverb": 0..1, "delay": 0..1}. Shared with the sequencer.
var sends := {}
## Parameter locks, shared with the sequencer: instrument id -> {step ->
## {parameter id -> value}}. The engine reads "send_reverb" and "send_delay"
## from here; locked sound knobs arrive as ready-made sounds (set_step_sound).
var locks := {}
## Live mutes and solos: instrument id -> true. While anything is soloed,
## only soloed drums play from the pattern. Taps you play always sound.
var muted := {}
## Called just before the first step of every loop after the first, so the
## sequencer can switch patterns (or song rows) exactly on the bar line.
var on_loop_start := Callable()
var _steps_scheduled := 0
var soloed := {}
var delay: TapeDelay
## 0..1: how long the reverb rings (its room size).
var reverb_decay := 0.5:
    set(new_decay):
        reverb_decay = clampf(new_decay, 0.0, 1.0)
        _reverb_effect.room_size = lerpf(0.15, 0.97, reverb_decay)
        _reverb_effect.damping = lerpf(0.6, 0.15, reverb_decay)
## -1..1: below 0 darkens the reverb (low-pass), above 0 thins it (high-pass).
var reverb_color := 0.0:
    set(new_color):
        reverb_color = clampf(new_color, -1.0, 1.0)
        _low_pass.cutoff_hz = 20000.0 * pow(DARKEST_HZ / 20000.0, maxf(0.0, -reverb_color))
        _high_pass.cutoff_hz = 20.0 * pow(BRIGHTEST_HZ / 20.0, maxf(0.0, reverb_color))

var _pattern: Dictionary
var _accents: Array
var _step_count: int
var _sounds := {}
## instrument id -> {step -> samples}: sounds rendered with that step's locks.
var _step_sounds := {}
var _click_accent: PackedFloat32Array
var _click_normal: PackedFloat32Array
var _playback: AudioStreamGeneratorPlayback
var _reverb_playback: AudioStreamGeneratorPlayback
var _reverb_effect: AudioEffectReverb
var _low_pass: AudioEffectLowPassFilter
var _high_pass: AudioEffectHighPassFilter
var _buffer_frames := 0
## Total audio frames pushed since startup; every position below uses this clock.
var _frames_written := 0
var _next_step_frame := 0.0
var _next_step_index := 0
## Sounds ringing now: {"instrument", "samples", "start", "stop", "gain",
## "reverb", "delay"} (stop = -1 means "let it ring"; reverb and delay are the
## send amounts when the hit started).
var _voices: Array[Dictionary] = []
## Steps scheduled but maybe not heard yet: [start_frame, step], oldest first.
var _step_markers: Array[Array] = []
var _heard_marker: Array = []
## instrument id -> step whose scheduled hit should be skipped once, because a
## live-recorded tap already played it.
var _skip_once := {}


func _init(player: AudioStreamPlayer, reverb_player: AudioStreamPlayer, pattern: Dictionary, accents: Array, step_count: int) -> void:
    _pattern = pattern
    _accents = accents
    _step_count = step_count
    mix_rate = AudioServer.get_mix_rate()
    _buffer_frames = int(mix_rate * BUFFER_SECONDS)
    _set_up_buses()
    reverb_player.bus = REVERB_BUS
    _playback = _start_generator(player)
    _reverb_playback = _start_generator(reverb_player)
    delay = TapeDelay.new(mix_rate)
    reverb_decay = reverb_decay
    reverb_color = reverb_color
    _click_accent = DrumSynth.build_click(mix_rate, true)
    _click_normal = DrumSynth.build_click(mix_rate, false)


func _start_generator(player: AudioStreamPlayer) -> AudioStreamGeneratorPlayback:
    var stream := AudioStreamGenerator.new()
    stream.mix_rate = mix_rate
    stream.buffer_length = BUFFER_SECONDS
    player.stream = stream
    player.play()
    return player.get_stream_playback()


## Adds the Reverb bus (reverb, then the two Color filters) and a limiter on
## Master. Done in code so the project needs no bus layout file.
func _set_up_buses() -> void:
    var bus := AudioServer.get_bus_index(REVERB_BUS)
    if bus < 0:
        AudioServer.add_bus()
        bus = AudioServer.bus_count - 1
        AudioServer.set_bus_name(bus, REVERB_BUS)
        AudioServer.set_bus_send(bus, "Master")
        var reverb := AudioEffectReverb.new()
        reverb.dry = 0.0
        reverb.wet = 0.7
        reverb.predelay_msec = 20.0
        reverb.hipass = 0.1
        AudioServer.add_bus_effect(bus, reverb)
        AudioServer.add_bus_effect(bus, AudioEffectLowPassFilter.new())
        AudioServer.add_bus_effect(bus, AudioEffectHighPassFilter.new())
        var limiter := AudioEffectHardLimiter.new()
        limiter.ceiling_db = LIMITER_CEILING_DB
        AudioServer.add_bus_effect(0, limiter)
    _reverb_effect = AudioServer.get_bus_effect(bus, 0)
    _low_pass = AudioServer.get_bus_effect(bus, 1)
    _high_pass = AudioServer.get_bus_effect(bus, 2)


func set_sound(instrument_id: String, samples: PackedFloat32Array) -> void:
    _sounds[instrument_id] = samples


## Forgets every per-step sound (before loading a pattern).
func clear_step_sounds() -> void:
    _step_sounds.clear()


## The sound to play on `step` instead of the normal one (for locked knobs).
## Pass an empty array to go back to the normal sound.
func set_step_sound(instrument_id: String, step: int, samples: PackedFloat32Array) -> void:
    var by_step: Dictionary = _step_sounds.get_or_add(instrument_id, {})
    if samples.is_empty():
        by_step.erase(step)
    else:
        by_step[step] = samples


func start() -> void:
    is_playing = true
    _next_step_index = 0
    _steps_scheduled = 0
    _next_step_frame = _frames_written
    _step_markers.clear()
    _heard_marker = []
    _skip_once.clear()


func stop() -> void:
    is_playing = false
    delay.clear()
    _step_markers.clear()
    _heard_marker = []


func is_audible(instrument_id: String) -> bool:
    if not soloed.is_empty():
        return soloed.has(instrument_id)
    return not muted.has(instrument_id)


## Plays a sound as soon as possible (keyboard taps and previews).
func play_now(instrument_id: String) -> void:
    _start_voice(instrument_id, _frames_written)


## The step the listener is hearing right now, or -1 when stopped.
func heard_step() -> int:
    if not is_playing:
        return -1
    var heard_frame := _heard_frame()
    while not _step_markers.is_empty() and _step_markers[0][0] <= heard_frame:
        _heard_marker = _step_markers.pop_front()
    return _heard_marker[1] if not _heard_marker.is_empty() else -1


## For live recording: the step closest to what the listener hears now.
## If that step has not been scheduled yet, its hit for `instrument_id` is
## skipped once, because the tap itself already played the sound.
func nearest_step(instrument_id: String) -> int:
    var current := heard_step()
    if current < 0:
        return -1
    var marker_frame: int = _heard_marker[0]
    var progress := (_heard_frame() - marker_frame) / _frames_per_step()
    var step := current
    if progress > 0.5:
        step = (current + 1) % _step_count
        if step == _next_step_index:
            _skip_once[instrument_id] = step
    return step


## Tops up the audio buffer: schedules every step that starts inside the next
## block of frames, mixes all ringing sounds, and pushes the result.
func fill() -> void:
    # Both generators started together, so they stay in step; pushing the same
    # number of frames to each keeps them that way.
    var frame_count := mini(_playback.get_frames_available(), _reverb_playback.get_frames_available())
    if frame_count <= 0:
        return
    var block_start := _frames_written
    var block_end := block_start + frame_count

    while is_playing and _next_step_frame + _swing_delay(_next_step_index) < block_end:
        if _next_step_index == 0 and _steps_scheduled > 0 and on_loop_start.is_valid():
            on_loop_start.call()
        _steps_scheduled += 1
        _schedule_step(_next_step_index, int(_next_step_frame + _swing_delay(_next_step_index)))
        _next_step_index = (_next_step_index + 1) % _step_count
        _next_step_frame += _frames_per_step()

    var mix := PackedFloat32Array()
    mix.resize(frame_count)
    var reverb_in := PackedFloat32Array()
    reverb_in.resize(frame_count)
    var delay_in := PackedFloat32Array()
    delay_in.resize(frame_count)
    var outputs := [mix, reverb_in, delay_in]
    var finished: Array[Dictionary] = []
    for voice in _voices:
        if _mix_voice(voice, outputs, block_start, block_end):
            finished.append(voice)
    for voice in finished:
        _voices.erase(voice)
    mix = outputs[0]
    reverb_in = outputs[1]
    delay_in = outputs[2]
    delay.process(delay_in, mix, tempo, mix_rate)

    _playback.push_buffer(_to_stereo(mix))
    _reverb_playback.push_buffer(_to_stereo(reverb_in))
    _frames_written = block_end


## Applies the master level. The limiter on Master does the real protecting;
## this clamp only guards against something truly broken (like 1e30).
func _to_stereo(mono: PackedFloat32Array) -> PackedVector2Array:
    var stereo := PackedVector2Array()
    stereo.resize(mono.size())
    for i in mono.size():
        var value := clampf(mono[i] * master_gain, -4.0, 4.0)
        stereo[i] = Vector2(value, value)
    return stereo


func _schedule_step(step: int, frame: int) -> void:
    var gain := 1.0 + accent_amount if _accents[step] == Step.HIT else 1.0
    for instrument_id: String in _pattern:
        var state: int = _pattern[instrument_id][step]
        if state == Step.HIT and is_audible(instrument_id):
            if _skip_once.get(instrument_id, -1) == step:
                _skip_once.erase(instrument_id)
            else:
                _start_voice(instrument_id, frame, gain, step)
        elif state == Step.REST:
            _stop_voices(instrument_id, frame)
    if metronome_enabled and step % 4 == 0:
        var click := _click_accent if step == 0 else _click_normal
        _voices.append({"instrument": "", "samples": click, "start": frame, "stop": -1, "gain": 1.0, "reverb": 0.0, "delay": 0.0})
    _step_markers.append([frame, step])


## `step` is the pattern step being played (-1 for live taps), so its
## parameter locks apply.
func _start_voice(instrument_id: String, frame: int, gain: float = 1.0, step: int = -1) -> void:
    _stop_voices(instrument_id, frame)
    for choked: String in CHOKES.get(instrument_id, []):
        _stop_voices(choked, frame)
    var pad_sends: Dictionary = sends.get(instrument_id, {})
    var step_locks: Dictionary = locks.get(instrument_id, {}).get(step, {})
    var step_sounds: Dictionary = _step_sounds.get(instrument_id, {})
    _voices.append({
        "instrument": instrument_id,
        "samples": step_sounds.get(step, _sounds[instrument_id]),
        "start": frame,
        "stop": -1,
        "gain": gain,
        "reverb": step_locks.get("send_reverb", pad_sends.get("reverb", 0.0)),
        "delay": step_locks.get("send_delay", pad_sends.get("delay", 0.0)),
    })


## Fades out this instrument's ringing sounds starting at `frame`.
func _stop_voices(instrument_id: String, frame: int) -> void:
    for voice in _voices:
        if voice["instrument"] == instrument_id and (voice["stop"] < 0 or voice["stop"] > frame):
            voice["stop"] = frame


## Adds one voice into the block: into the dry mix, and into the reverb and
## delay inputs by its send amounts. `outputs` is [mix, reverb_in, delay_in].
## Returns true once the voice is finished.
func _mix_voice(voice: Dictionary, outputs: Array, block_start: int, block_end: int) -> bool:
    var samples: PackedFloat32Array = voice["samples"]
    var start: int = voice["start"]
    var stop: int = voice["stop"]
    var voice_gain: float = voice["gain"]
    var end := start + samples.size()
    if stop >= 0:
        end = mini(end, stop + FADE_FRAMES)
    var levels: Array[float] = [1.0, voice["reverb"], voice["delay"]]
    for output_index in outputs.size():
        if levels[output_index] <= 0.0:
            continue
        # Work on the block, then store it back in `outputs` for the caller.
        var output: PackedFloat32Array = outputs[output_index]
        var level := voice_gain * levels[output_index]
        for frame in range(maxi(start, block_start), mini(end, block_end)):
            var gain := level
            if stop >= 0 and frame >= stop:
                gain *= 1.0 - float(frame - stop) / FADE_FRAMES
            output[frame - block_start] += samples[frame - start] * gain
        outputs[output_index] = output
    return end <= block_end


## Off-beat 16ths (the 2nd, 4th, ... step) move by the swing amount: positive
## (late) above 50%, negative (early) below. A pair of 16ths lasts two steps.
func _swing_delay(step: int) -> float:
    return _frames_per_step() * (swing - 0.5) * 2.0 if step % 2 == 1 else 0.0


func _frames_per_step() -> float:
    return mix_rate * 60.0 / (tempo * 4.0)


## Estimate of the frame coming out of the speakers right now.
func _heard_frame() -> int:
    var queued := _buffer_frames - _playback.get_frames_available()
    var latency := int(AudioServer.get_output_latency() * mix_rate)
    return _frames_written - queued - latency

