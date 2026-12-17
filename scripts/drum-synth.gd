extends RefCounted
## Builds every drum sound from scratch with simple math, so the project needs
## no sample files. Each sound is a mono PackedFloat32Array of values between
## -1.0 and 1.0, rendered at the mix rate the sequencer plays at.
##
## Every sound has a few parameters ("knobs"). All knob values run from 0.0 to
## 1.0; the functions below turn them into real units such as Hz and seconds.

const NOISE_SEED := 808_2026

## The knobs each instrument offers, in the order they appear on screen.
const PARAMETERS := {
    "kick": [
        {"id": "level", "name": "Level", "default": 0.8},
        {"id": "tune", "name": "Tune", "default": 0.5},
        {"id": "decay", "name": "Decay", "default": 0.35},
        {"id": "punch", "name": "Punch", "default": 0.4},
        {"id": "sweep_depth", "name": "Sweep Depth", "default": 0.4},
        {"id": "sweep_time", "name": "Sweep Time", "default": 0.3},
    ],
    "snare": [
        {"id": "level", "name": "Level", "default": 0.8},
        {"id": "tune", "name": "Tune", "default": 0.5},
        {"id": "decay", "name": "Decay", "default": 0.4},
        {"id": "snappy", "name": "Snappy", "default": 0.5},
    ],
    "low_tom": [
        {"id": "level", "name": "Level", "default": 0.75},
        {"id": "tune", "name": "Tune", "default": 0.5},
        {"id": "decay", "name": "Decay", "default": 0.4},
    ],
    "high_tom": [
        {"id": "level", "name": "Level", "default": 0.75},
        {"id": "tune", "name": "Tune", "default": 0.5},
        {"id": "decay", "name": "Decay", "default": 0.35},
    ],
    "rimshot": [
        {"id": "level", "name": "Level", "default": 0.7},
        {"id": "tune", "name": "Tune", "default": 0.5},
    ],
    "clap": [
        {"id": "level", "name": "Level", "default": 0.8},
        {"id": "decay", "name": "Decay", "default": 0.35},
        {"id": "tone", "name": "Tone", "default": 0.4},
    ],
    "closed_hat": [
        {"id": "level", "name": "Level", "default": 0.6},
        {"id": "decay", "name": "Decay", "default": 0.3},
        {"id": "tone", "name": "Tone", "default": 0.5},
    ],
    "open_hat": [
        {"id": "level", "name": "Level", "default": 0.6},
        {"id": "decay", "name": "Decay", "default": 0.4},
        {"id": "tone", "name": "Tone", "default": 0.5},
    ],
}


## Every pad has one effect slot. Its type is stored as "fx" in the
## parameters (an Fx value); each type has two knobs of its own, and all four
## knobs are kept so switching types doesn't lose settings.
enum Fx { OFF, RING_MOD, FM }

const FX_NAMES := ["Off", "Ring Mod", "FM"]
const FX_PARAMETERS := {
    Fx.RING_MOD: [
        {"id": "ring_freq", "name": "Freq", "default": 0.5},
        {"id": "ring_amount", "name": "Amount", "default": 0.5},
    ],
    Fx.FM: [
        {"id": "fm_ratio", "name": "Ratio", "default": 0.4},
        {"id": "fm_amount", "name": "Amount", "default": 0.3},
    ],
}


## Returns {knob id: default value} for one instrument, effect included.
static func default_parameters(instrument_id: String) -> Dictionary:
    var parameters := {"fx": Fx.OFF}
    for knob: Dictionary in PARAMETERS[instrument_id]:
        parameters[knob["id"]] = knob["default"]
    for fx_knobs: Array in FX_PARAMETERS.values():
        for knob: Dictionary in fx_knobs:
            parameters[knob["id"]] = knob["default"]
    return parameters


## Ids of every 0..1 knob an instrument has (its own and all effect knobs).
static func knob_ids(instrument_id: String) -> Array[String]:
    var ids: Array[String] = []
    for knob_id: String in default_parameters(instrument_id):
        if knob_id != "fx":
            ids.append(knob_id)
    return ids


## Renders one instrument with the given knob values.
static func build_sound(instrument_id: String, parameters: Dictionary, rate: float) -> PackedFloat32Array:
    var p := default_parameters(instrument_id)
    p.merge(parameters, true)
    var samples := PackedFloat32Array()
    match instrument_id:
        "kick":
            samples = _kick(rate, p)
        "snare":
            samples = _snare(rate, p)
        "low_tom":
            samples = _tom(rate, p, 95.0)
        "high_tom":
            samples = _tom(rate, p, 165.0)
        "rimshot":
            samples = _rimshot(rate, p)
        "clap":
            samples = _clap(rate, p)
        "closed_hat":
            samples = _hat(rate, p, 0.03 + p["decay"] * 0.15)
        "open_hat":
            samples = _hat(rate, p, 0.15 + p["decay"] * 0.85)
        _:
            push_error("Unknown instrument: %s" % instrument_id)
    if p["fx"] == Fx.RING_MOD:
        _ring_modulate(samples, rate, p)
    return samples


## Metronome tick: a short sine blip. `accented` is the higher one for beat 1.
static func build_click(rate: float, accented: bool) -> PackedFloat32Array:
    var hz := 1800.0 if accented else 1200.0
    var samples := _empty(rate, 0.03)
    for i in samples.size():
        var t := i / rate
        samples[i] = sin(TAU * hz * t) * exp(-t * 150.0) * 0.5
    return samples


# --- Effects -----------------------------------------------------------------


## FM settings for the oscillators: [ratio, index]. The modulator runs at
## `ratio` times the drum's own pitch; `index` (in radians) is how far it
## bends the phase. Index 0 means no FM, which is the case unless FM is on.
static func _fm_settings(p: Dictionary) -> Array[float]:
    if p["fx"] != Fx.FM:
        return [1.0, 0.0]
    var ratio: float = 0.5 * pow(16.0, p["fm_ratio"])  # 0.5x .. 8x
    var index: float = p["fm_amount"] * 8.0
    return [ratio, index]


## Ring mod multiplies the sound by a sine wave, which adds metallic,
## bell-like sidebands. Freq runs from 20 Hz to 2 kHz; Amount blends from the
## dry sound to fully modulated.
static func _ring_modulate(samples: PackedFloat32Array, rate: float, p: Dictionary) -> void:
    var hz: float = 20.0 * pow(100.0, p["ring_freq"])
    var amount: float = p["ring_amount"]
    for i in samples.size():
        var carrier := sin(TAU * hz * i / rate)
        samples[i] *= (1.0 - amount) + amount * carrier


# --- Instruments -------------------------------------------------------------


## Kick: a sine wave whose pitch falls from a high start to its resting pitch.
## Sweep Depth sets how high it starts, Sweep Time how slowly it falls, and
## Punch adds a short click at the very start.
static func _kick(rate: float, p: Dictionary) -> PackedFloat32Array:
    var end_hz: float = 50.0 * _octaves(p["tune"], 1.0)
    var start_hz: float = end_hz * (1.0 + p["sweep_depth"] * 7.0)
    var sweep_seconds: float = 0.004 + p["sweep_time"] * 0.12
    var length: float = 0.15 + p["decay"] * 1.0
    var samples := _empty(rate, length)
    var click := _highpass(_noise(samples.size()), rate, 2000.0)
    var fm := _fm_settings(p)
    var phase := 0.0
    var mod_phase := 0.0
    for i in samples.size():
        var t := i / rate
        var hz := end_hz + (start_hz - end_hz) * exp(-t / sweep_seconds)
        phase += TAU * hz / rate
        mod_phase += TAU * hz * fm[0] / rate
        var body := sin(phase + fm[1] * sin(mod_phase)) * _decay(t, length)
        var attack: float = click[i] * exp(-t * 500.0) * p["punch"]
        samples[i] = (body + attack) * p["level"]
    return samples


## Toms: like a gentle kick, with a smaller pitch drop.
static func _tom(rate: float, p: Dictionary, base_hz: float) -> PackedFloat32Array:
    var end_hz: float = base_hz * _octaves(p["tune"], 1.0)
    var start_hz := end_hz * 1.55
    var length: float = 0.12 + p["decay"] * 0.6
    var samples := _empty(rate, length)
    var fm := _fm_settings(p)
    var phase := 0.0
    var mod_phase := 0.0
    for i in samples.size():
        var t := i / rate
        var hz := end_hz + (start_hz - end_hz) * exp(-t * 30.0)
        phase += TAU * hz / rate
        mod_phase += TAU * hz * fm[0] / rate
        samples[i] = sin(phase + fm[1] * sin(mod_phase)) * _decay(t, length) * p["level"]
    return samples


## Snare: two low tones for the drum body plus bright noise for the wires.
## Snappy trades body for wires.
static func _snare(rate: float, p: Dictionary) -> PackedFloat32Array:
    var body_hz: float = 185.0 * _octaves(p["tune"], 0.75)
    var length: float = 0.1 + p["decay"] * 0.4
    var samples := _empty(rate, length)
    var noise := _highpass(_noise(samples.size()), rate, 1200.0)
    var body_gain: float = 0.6 * (1.0 - p["snappy"] * 0.5)
    var wire_gain: float = 1.2 * p["snappy"]
    var fm := _fm_settings(p)
    for i in samples.size():
        var t := i / rate
        var bend := fm[1] * sin(TAU * body_hz * fm[0] * t)
        var body := (sin(TAU * body_hz * t + bend) + sin(TAU * body_hz * 1.78 * t + bend) * 0.4) * exp(-t * 30.0)
        var wires := noise[i] * _decay(t, length)
        samples[i] = (body * body_gain + wires * wire_gain) * p["level"]
    return samples


## Rimshot: two high tones with a very fast decay, for a sharp "tick".
static func _rimshot(rate: float, p: Dictionary) -> PackedFloat32Array:
    var pitch: float = _octaves(p["tune"], 1.0)
    var samples := _empty(rate, 0.06)
    var fm := _fm_settings(p)
    for i in samples.size():
        var t := i / rate
        var bend := fm[1] * sin(TAU * 470.0 * pitch * fm[0] * t)
        var tone := sin(TAU * 1700.0 * pitch * t + bend) * 0.6 + sin(TAU * 470.0 * pitch * t + bend) * 0.4
        samples[i] = tone * exp(-t * 80.0) * p["level"]
    return samples


## Clap: band-limited noise with three quick bursts followed by a tail, like
## several hands clapping almost at once. Tone moves the noise band up.
static func _clap(rate: float, p: Dictionary) -> PackedFloat32Array:
    var length: float = 0.12 + p["decay"] * 0.5
    var samples := _empty(rate, length)
    var low_cut: float = 500.0 + p["tone"] * 1000.0
    var high_cut: float = 1200.0 + p["tone"] * 4000.0
    var noise := _lowpass(_highpass(_noise(samples.size()), rate, low_cut), rate, high_cut)
    if p["fx"] == Fx.FM:
        noise = _phase_modulate(noise, rate, 1000.0 * _fm_settings(p)[0], p["fm_amount"])
    var burst_starts := [0.0, 0.011, 0.022]
    var tail_start := 0.03
    for i in samples.size():
        var t := i / rate
        var envelope := 0.0
        for start: float in burst_starts:
            if t >= start:
                envelope += exp(-(t - start) * 180.0)
        if t >= tail_start:
            envelope += _decay(t - tail_start, length - tail_start) * 0.7
        samples[i] = noise[i] * envelope * 1.6 * p["level"]
    return samples


## Hi-hats: six square waves at unrelated pitches give a metallic sound, and a
## high-pass filter keeps only the sizzle. Tone moves that filter up or down.
static func _hat(rate: float, p: Dictionary, length: float) -> PackedFloat32Array:
    var samples := _empty(rate, length)
    var frequencies := [205.3, 304.4, 369.6, 522.7, 540.0, 800.0]
    var phases := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    var noise := _noise(samples.size())
    var fm := _fm_settings(p)
    var mod_hz := 400.0 * fm[0]
    for i in samples.size():
        var bend := fm[1] / TAU * sin(TAU * mod_hz * i / rate)  # In cycles, like the phases.
        var metal := 0.0
        for o in frequencies.size():
            phases[o] = fmod(phases[o] + frequencies[o] / rate, 1.0)
            metal += 1.0 if fposmod(phases[o] + bend, 1.0) < 0.5 else -1.0
        samples[i] = metal / frequencies.size() + noise[i] * 0.3
    var cutoff: float = 4000.0 + p["tone"] * 7000.0
    samples = _highpass(_highpass(samples, rate, cutoff), rate, cutoff)
    for i in samples.size():
        samples[i] *= _decay(i / rate, length) * p["level"] * 3.0
    return samples


# --- Helpers ---------------------------------------------------------------


## "FM" for sounds with no oscillator: reads the sound through a delay that
## swings back and forth `hz` times a second, which bends its pitch the same
## way FM bends an oscillator. `amount` 1.0 swings by up to 1 ms.
static func _phase_modulate(input: PackedFloat32Array, rate: float, hz: float, amount: float) -> PackedFloat32Array:
    var depth := amount * 0.001 * rate  # In frames.
    var output := PackedFloat32Array()
    output.resize(input.size())
    for i in input.size():
        var position := i - depth * (1.0 + sin(TAU * hz * i / rate))
        var whole := floori(position)
        if whole < 0:
            continue
        var next := mini(whole + 1, input.size() - 1)
        output[i] = lerpf(input[whole], input[next], position - whole)
    return output


## Turns a 0..1 knob into a pitch multiplier, +/- `range_octaves` around 1.0.
static func _octaves(knob: float, range_octaves: float) -> float:
    return pow(2.0, (knob - 0.5) * 2.0 * range_octaves)


static func _empty(rate: float, length: float) -> PackedFloat32Array:
    var samples := PackedFloat32Array()
    samples.resize(int(rate * length))
    return samples


## Exponential fade that also reaches exactly zero at `length`, so the sound
## never ends with a click.
static func _decay(t: float, length: float, speed: float = 5.0) -> float:
    return exp(-t * speed / length) * maxf(0.0, 1.0 - t / length)


static func _noise(count: int) -> PackedFloat32Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = NOISE_SEED
    var samples := PackedFloat32Array()
    samples.resize(count)
    for i in count:
        samples[i] = rng.randf_range(-1.0, 1.0)
    return samples


## One-pole high-pass filter: lets frequencies above `cutoff_hz` through.
static func _highpass(input: PackedFloat32Array, rate: float, cutoff_hz: float) -> PackedFloat32Array:
    var rc := 1.0 / (TAU * cutoff_hz)
    var alpha := rc / (rc + 1.0 / rate)
    var output := PackedFloat32Array()
    output.resize(input.size())
    var previous_in := 0.0
    var previous_out := 0.0
    for i in input.size():
        previous_out = alpha * (previous_out + input[i] - previous_in)
        previous_in = input[i]
        output[i] = previous_out
    return output


## One-pole low-pass filter: lets frequencies below `cutoff_hz` through.
static func _lowpass(input: PackedFloat32Array, rate: float, cutoff_hz: float) -> PackedFloat32Array:
    var rc := 1.0 / (TAU * cutoff_hz)
    var alpha := (1.0 / rate) / (rc + 1.0 / rate)
    var output := PackedFloat32Array()
    output.resize(input.size())
    var value := 0.0
    for i in input.size():
        value += alpha * (input[i] - value)
        output[i] = value
    return output
