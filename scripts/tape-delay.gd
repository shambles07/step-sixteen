extends RefCounted
## A tempo-synced echo, a bit like a tape delay:
## - Each repeat comes back a little darker (a gentle low-pass in the loop).
## - Feedback can go past 100% for runaway, self-oscillating echoes. A soft
##   saturator (tanh) in the loop keeps them from growing forever, and the
##   limiter on the Master bus catches anything left over.
## - Changing the time glides to the new length instead of jumping, which gives
##   the pitch-bending "warble" of a real tape delay instead of a click.

## The divisions on the Time knob, shortest to longest. "T" is a triplet (2/3
## as long), "D" is dotted (1.5 times as long). Beats are quarter notes.
const DIVISIONS := [
    {"name": "1/64 T", "beats": 1.0 / 24.0},
    {"name": "1/64", "beats": 1.0 / 16.0},
    {"name": "1/32 T", "beats": 1.0 / 12.0},
    {"name": "1/64 D", "beats": 3.0 / 32.0},
    {"name": "1/32", "beats": 1.0 / 8.0},
    {"name": "1/16 T", "beats": 1.0 / 6.0},
    {"name": "1/32 D", "beats": 3.0 / 16.0},
    {"name": "1/16", "beats": 1.0 / 4.0},
    {"name": "1/8 T", "beats": 1.0 / 3.0},
    {"name": "1/16 D", "beats": 3.0 / 8.0},
    {"name": "1/8", "beats": 1.0 / 2.0},
    {"name": "1/4 T", "beats": 2.0 / 3.0},
    {"name": "1/8 D", "beats": 3.0 / 4.0},
    {"name": "1/4", "beats": 1.0},
    {"name": "1/2 T", "beats": 4.0 / 3.0},
    {"name": "1/4 D", "beats": 3.0 / 2.0},
    {"name": "1/2", "beats": 2.0},
    {"name": "1/2 D", "beats": 3.0},
]
const DEFAULT_DIVISION := 12  # 1/8 D, a classic.
const MIN_MS := 1
const MAX_MS := 2000
const MAX_FEEDBACK := 1.1
## Longest echo is a dotted half at 60 BPM: 3 seconds. Keep a little spare.
const MAX_SECONDS := 4.0
## How long a time change takes to glide to its new length.
const GLIDE_SECONDS := 0.12
## Where the "tape" starts to roll off the highs on every repeat.
const TONE_HZ := 3800.0

## Sync mode follows the tempo using `division`; ms mode uses `milliseconds`.
var synced := true
var division := DEFAULT_DIVISION
## Free time in ms mode, MIN_MS .. MAX_MS.
var milliseconds := 375.0
## 0 .. 1.1 (110%).
var feedback := 0.4

var _buffer := PackedFloat32Array()
var _write_index := 0
## Current echo length in frames; glides toward the target.
var _delay_frames := 0.0
var _glide := 0.0
var _tone_coefficient := 0.0
var _tone_state := 0.0


func _init(mix_rate: float) -> void:
    _buffer.resize(int(mix_rate * MAX_SECONDS))
    _glide = 1.0 - exp(-1.0 / (GLIDE_SECONDS * mix_rate))
    _tone_coefficient = 1.0 - exp(-TAU * TONE_HZ / mix_rate)


## The echo length in seconds at this tempo.
func seconds(tempo: float) -> float:
    if not synced:
        return milliseconds / 1000.0
    return DIVISIONS[division]["beats"] * 60.0 / tempo


## Feeds `input` (what the pads send) through the echo and adds the echoes
## into `output`. Both arrays are one block long.
func process(input: PackedFloat32Array, output: PackedFloat32Array, tempo: float, mix_rate: float) -> void:
    var size := _buffer.size()
    var target := clampf(seconds(tempo) * mix_rate, 1.0, size - 2.0)
    if _delay_frames <= 0.0:
        _delay_frames = target
    for i in input.size():
        _delay_frames += (target - _delay_frames) * _glide
        # Read between two stored samples (the length is rarely a whole number).
        var read_position := _write_index - _delay_frames
        if read_position < 0.0:
            read_position += size
        var index := int(read_position)
        var fraction := read_position - index
        var echo := lerpf(_buffer[index], _buffer[(index + 1) % size], fraction)
        # Darken the repeat, then soft-clip it so feedback over 100% stays tame.
        _tone_state += (echo - _tone_state) * _tone_coefficient
        _buffer[_write_index] = input[i] + tanh(_tone_state * feedback)
        _write_index = (_write_index + 1) % size
        output[i] += echo


## Silences every echo still in the loop.
func clear() -> void:
    _buffer.fill(0.0)
    _tone_state = 0.0
