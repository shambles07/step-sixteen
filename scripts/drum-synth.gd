extends RefCounted
## Builds every drum sound from scratch with simple math, so the project needs
## no sample files. Each sound is a mono PackedFloat32Array of values between
## -1.0 and 1.0, rendered at the mix rate the sequencer plays at.
##
## Every sound has a few parameters ("knobs"). All knob values run from 0.0 to
## 1.0; the functions below turn them into real units such as Hz and seconds.

const NOISE_SEED := 808_2026

## The knobs each instrument offers. "slot" is its place in the row of eight
## knob positions on screen, and each slot means the same thing for every
## drum: 0 Level, 1 Tune, 2 Decay, 3 Tone/Snappy, 4 Punch/Attack, 5 Drive,
## 6 Sweep Depth/Bend, 7 Sweep Time. Slots a drum doesn't use stay empty.
const SLOT_COUNT := 8
const PARAMETERS := {
    "kick": [
        {"id": "level", "name": "Level", "default": 0.8, "slot": 0},
        {"id": "tune", "name": "Tune", "default": 0.5, "slot": 1},
        {"id": "decay", "name": "Decay", "default": 0.35, "slot": 2},
        {"id": "punch", "name": "Punch", "default": 0.4, "slot": 4},
        {"id": "drive", "name": "Drive", "default": 0.2, "slot": 5},
        {"id": "sweep_depth", "name": "Sweep Depth", "default": 0.4, "slot": 6},
        {"id": "sweep_time", "name": "Sweep Time", "default": 0.3, "slot": 7},
    ],
    "snare": [
        {"id": "level", "name": "Level", "default": 0.8, "slot": 0},
        {"id": "tune", "name": "Tune", "default": 0.5, "slot": 1},
        {"id": "decay", "name": "Decay", "default": 0.4, "slot": 2},
        {"id": "snappy", "name": "Snappy", "default": 0.5, "slot": 3},
    ],
    "low_tom": [
        {"id": "level", "name": "Level", "default": 0.75, "slot": 0},
        {"id": "tune", "name": "Tune", "default": 0.5, "slot": 1},
        {"id": "decay", "name": "Decay", "default": 0.4, "slot": 2},
        {"id": "attack", "name": "Attack", "default": 0.5, "slot": 4},
        {"id": "bend", "name": "Bend", "default": 0.4, "slot": 6},
    ],
    "high_tom": [
        {"id": "level", "name": "Level", "default": 0.75, "slot": 0},
        {"id": "tune", "name": "Tune", "default": 0.5, "slot": 1},
        {"id": "decay", "name": "Decay", "default": 0.35, "slot": 2},
        {"id": "attack", "name": "Attack", "default": 0.5, "slot": 4},
        {"id": "bend", "name": "Bend", "default": 0.4, "slot": 6},
    ],
    "rimshot": [
        {"id": "level", "name": "Level", "default": 0.7, "slot": 0},
        {"id": "tune", "name": "Tune", "default": 0.5, "slot": 1},
        {"id": "decay", "name": "Decay", "default": 0.2, "slot": 2},
    ],
    "clap": [
        {"id": "level", "name": "Level", "default": 0.8, "slot": 0},
        {"id": "decay", "name": "Decay", "default": 0.35, "slot": 2},
        {"id": "tone", "name": "Tone", "default": 0.4, "slot": 3},
    ],
    "closed_hat": [
        {"id": "level", "name": "Level", "default": 0.6, "slot": 0},
        {"id": "decay", "name": "Decay", "default": 0.3, "slot": 2},
        {"id": "tone", "name": "Tone", "default": 0.5, "slot": 3},
    ],
    "open_hat": [
        {"id": "level", "name": "Level", "default": 0.6, "slot": 0},
        {"id": "decay", "name": "Decay", "default": 0.4, "slot": 2},
        {"id": "tone", "name": "Tone", "default": 0.5, "slot": 3},
    ],
}
## Resting pitch of the tuned drums at Tune 50%, and how many octaves Tune
## moves it either way. The OLED uses these to show the pitch.
const TUNINGS := {
    "kick": [50.0, 1.0],
    "snare": [185.0, 0.75],
    "low_tom": [95.0, 1.0],
    "high_tom": [165.0, 1.0],
    "rimshot": [470.0, 1.0],
}
const NOTE_NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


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


## The pitch in Hz a tuned drum plays at this Tune setting (0 if untuned).
static func tune_hz(instrument_id: String, tune: float) -> float:
    if not TUNINGS.has(instrument_id):
        return 0.0
    return TUNINGS[instrument_id][0] * _octaves(tune, TUNINGS[instrument_id][1])


## The nearest note name for a pitch, such as "B1" (A4 = 440 Hz).
static func note_name(hz: float) -> String:
    var midi_note := roundi(69.0 + 12.0 * log(hz / 440.0) / log(2.0))
    return "%s%d" % [NOTE_NAMES[posmod(midi_note, 12)], floori(midi_note / 12.0) - 1]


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
        "low_tom", "high_tom":
            samples = _tom(rate, p, tune_hz(instrument_id, p["tune"]))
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
## Sweep Depth sets how high it starts, Sweep Time how slowly it falls. Punch
## makes the first few milliseconds hit harder and adds a click, and Drive
## saturates the whole thing for weight and grit.
static func _kick(rate: float, p: Dictionary) -> PackedFloat32Array:
    var end_hz := tune_hz("kick", p["tune"])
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
        # A fast boost on the opening transient, like a drum compressor.
        body *= 1.0 + p["punch"] * 0.8 * exp(-t * 90.0)
        var attack: float = click[i] * exp(-t * 700.0) * p["punch"] * 0.7
        samples[i] = body + attack
    _saturate(samples, p["drive"], 7.0)
    for i in samples.size():
        samples[i] *= p["level"]
    return samples


## Toms: a drumhead tone whose pitch glides down after the hit (Bend sets how
## far), a quieter second overtone at about 1.59x the pitch that fades sooner
## (real drumheads ring at several pitches at once), and a short burst of
## filtered noise for the stick (Attack). A little saturation glues it together.
static func _tom(rate: float, p: Dictionary, end_hz: float) -> PackedFloat32Array:
    var start_hz: float = end_hz * (1.0 + p["bend"] * 1.5)
    var length: float = 0.15 + p["decay"] * 1.0
    var samples := _empty(rate, length)
    var stick := _lowpass(_highpass(_noise(samples.size()), rate, 1500.0), rate, 6000.0)
    var fm := _fm_settings(p)
    var phase := 0.0
    var mod_phase := 0.0
    for i in samples.size():
        var t := i / rate
        var hz := end_hz + (start_hz - end_hz) * exp(-t * 18.0)
        phase += TAU * hz / rate
        mod_phase += TAU * hz * fm[0] / rate
        var bend := fm[1] * sin(mod_phase)
        var head := sin(phase + bend) + sin(phase * 1.59 + bend) * 0.35 * exp(-t * 14.0)
        var hit: float = stick[i] * exp(-t * 90.0) * p["attack"] * 1.4
        samples[i] = head * _decay(t, length) + hit
    _saturate(samples, 0.25, 3.0)
    for i in samples.size():
        samples[i] *= p["level"]
    return samples


## Snare: two low tones for the drum body plus bright noise for the wires.
## Snappy trades body for wires.
static func _snare(rate: float, p: Dictionary) -> PackedFloat32Array:
    var body_hz := tune_hz("snare", p["tune"])
    var length: float = 0.12 + p["decay"] * 1.1
    # The drum body rings longer with Decay too, not just the wires.
    var body_speed: float = lerpf(40.0, 9.0, p["decay"])
    var samples := _empty(rate, length)
    var noise := _highpass(_noise(samples.size()), rate, 1200.0)
    var body_gain: float = 0.6 * (1.0 - p["snappy"] * 0.5)
    var wire_gain: float = 1.2 * p["snappy"]
    var fm := _fm_settings(p)
    for i in samples.size():
        var t := i / rate
        var bend := fm[1] * sin(TAU * body_hz * fm[0] * t)
        var body := (sin(TAU * body_hz * t + bend) + sin(TAU * body_hz * 1.78 * t + bend) * 0.4) * exp(-t * body_speed)
        var wires := noise[i] * _decay(t, length)
        samples[i] = (body * body_gain + wires * wire_gain) * p["level"]
    return samples


## Rimshot: two high tones with a fast decay, for a sharp "tick". Decay lets
## it ring from a click (about 30 ms) to a woody knock (about 300 ms).
static func _rimshot(rate: float, p: Dictionary) -> PackedFloat32Array:
    var pitch := tune_hz("rimshot", p["tune"]) / 470.0
    var length: float = 0.03 + p["decay"] * 0.27
    var samples := _empty(rate, length)
    var fm := _fm_settings(p)
    for i in samples.size():
        var t := i / rate
        var bend := fm[1] * sin(TAU * 470.0 * pitch * fm[0] * t)
        var tone := sin(TAU * 1700.0 * pitch * t + bend) * 0.6 + sin(TAU * 470.0 * pitch * t + bend) * 0.4
        samples[i] = tone * _decay(t, length) * p["level"]
    return samples


## Clap: band-limited noise with three quick bursts followed by a tail, like
## several hands clapping almost at once. Tone moves the noise band up. Decay
## stretches the whole clap: the bursts spread apart and ring longer, and the
## tail grows, from a tight snap to a big, loose room clap.
static func _clap(rate: float, p: Dictionary) -> PackedFloat32Array:
    var stretch: float = 0.6 + p["decay"] * 1.4
    var length: float = 0.1 + p["decay"] * 0.8
    var samples := _empty(rate, length)
    var low_cut: float = 500.0 + p["tone"] * 1000.0
    var high_cut: float = 1200.0 + p["tone"] * 4000.0
    var noise := _lowpass(_highpass(_noise(samples.size()), rate, low_cut), rate, high_cut)
    if p["fx"] == Fx.FM:
        noise = _phase_modulate(noise, rate, 1000.0 * _fm_settings(p)[0], p["fm_amount"])
    var burst_starts := [0.0, 0.011 * stretch, 0.022 * stretch]
    var tail_start := 0.03 * stretch
    for i in samples.size():
        var t := i / rate
        var envelope := 0.0
        for start: float in burst_starts:
            if t >= start:
                envelope += exp(-(t - start) * 180.0 / stretch)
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


## Soft-clips `samples` in place with tanh. `amount` 0..1 sets how hard
## (up to `max_gain` times into the curve). Afterwards the loudness (RMS) is
## matched back to the clean sound, allowing only a small rise, so Drive adds
## weight and grit rather than just volume.
static func _saturate(samples: PackedFloat32Array, amount: float, max_gain: float) -> void:
    if amount <= 0.0 or samples.is_empty():
        return
    var gain := 1.0 + amount * max_gain
    var power_before := 0.0
    var power_after := 0.0
    for i in samples.size():
        power_before += samples[i] * samples[i]
        samples[i] = tanh(samples[i] * gain)
        power_after += samples[i] * samples[i]
    if power_after <= 0.0:
        return
    var makeup := sqrt(power_before / power_after) * (1.0 + amount * 0.2)
    for i in samples.size():
        samples[i] *= makeup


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
