extends Control
## The drum sequencer screen. It owns the pattern and the UI, and hands sound
## work to DrumEngine (playback and mixing) and DrumSynth (making the sounds).
##
## Ways to enter notes:
## - Click step buttons for the selected instrument.
## - Play drums on the keyboard (A S D F G H J K; L selects the accent row).
##   Shift + a pad key selects that pad without playing it.
## - Step input: each key press writes a hit at the cursor and moves on.
##   ' writes a rest, ; writes a tie, the arrow keys move the cursor, and
##   holding Option adds a hit without moving (for stacking drums).
## - Live recording: press Record and play along; taps snap to the nearest step.
## - Step keys: 1-8 and Q-I toggle steps 1-16 of the selected drum.
## - Mode keys: Z = Record, X = Step Input, C = Metronome, Space = Start/Stop.
##
## "Accent" sits in the instrument row but is not a drum: its steps make every
## hit on that step louder.
##
## Parameter locks: hold a step (hold its key, or Option-click it to latch)
## and turn knobs; those values then play on that step only. Locked steps
## show a blue mark, and locked knobs a blue ring.
##
## Effects: each drum has Reverb and Delay sends; the reverb and delay
## themselves are shared. The OLED screen in the header shows whatever knob
## is being turned. Press ? (Shift + /) for the list of keyboard shortcuts.

const DrumSynth := preload("res://scripts/drum-synth.gd")
const DrumEngine := preload("res://scripts/drum-engine.gd")
const PatternStore := preload("res://scripts/pattern-store.gd")
const Knob := preload("res://scripts/knob.gd")
const Oled := preload("res://scripts/oled.gd")
const TapeDelay := preload("res://scripts/tape-delay.gd")
const Step := DrumEngine.Step

const STEP_COUNT := 16
const STEPS_PER_BEAT := 4
const DEFAULT_TEMPO := 120.0
const DEFAULT_MASTER := 0.6
const DEFAULT_ACCENT_AMOUNT := 0.5
## Knob pages, flipped with the tabs or the [ and ] keys.
enum Page { SOUND, FX, SENDS }
const PAGE_NAMES := ["Sound", "FX", "Sends"]
## Lock ids for the two sends (sound knobs lock under their own ids).
const SOUND_CACHE_SIZE := 256
const BANK_NAMES := ["A", "B", "C", "D"]
const PATTERN_KEY := KEY_P
const SEND_LOCK_IDS := {"reverb": "send_reverb", "delay": "send_delay"}
## Every knob slot is this wide, so slots line up on every pad and page.
const SLOT_WIDTH := 104.0
const DEFAULT_EFFECTS := {
    "reverb_decay": 0.5,
    "reverb_color": 0.0,
    "delay_division": TapeDelay.DEFAULT_DIVISION,
    "delay_feedback": 0.4,
}
const ACCENT_ID := "accent"
const BASE_WINDOW_SIZE := Vector2(1240, 860)
const ZOOM_LEVELS := [0.75, 1.0, 1.25, 1.5, 2.0]
const SETTINGS_PATH := "user://settings.cfg"
const ACCENT_KEY := KEY_L
const TIE_KEY := KEY_SEMICOLON
const REST_KEY := KEY_APOSTROPHE
const RECORD_KEY := KEY_Z
const STEP_INPUT_KEY := KEY_X
const METRONOME_KEY := KEY_C
## Physical keys that toggle steps 1-16 of the selected drum.
const STEP_KEYS := [
    KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8,
    KEY_Q, KEY_W, KEY_E, KEY_R, KEY_T, KEY_Y, KEY_U, KEY_I,
]

## `key` is the physical key that plays the drum, so it works on any layout.
const INSTRUMENTS := [
    {"id": "kick", "name": "Kick", "key": KEY_A},
    {"id": "snare", "name": "Snare", "key": KEY_S},
    {"id": "low_tom", "name": "Low Tom", "key": KEY_D},
    {"id": "high_tom", "name": "High Tom", "key": KEY_F},
    {"id": "rimshot", "name": "Rimshot", "key": KEY_G},
    {"id": "clap", "name": "Clap", "key": KEY_H},
    {"id": "closed_hat", "name": "Closed Hat", "key": KEY_J},
    {"id": "open_hat", "name": "Open Hat", "key": KEY_K},
]

## Each group of four steps gets its own color, so beats are easy to read.
const GROUP_COLORS := [
    Color("d9452b"),
    Color("e8892a"),
    Color("e9c84a"),
    Color("ece3cf"),
]
const LED_OFF := Color("3a2a26")
const LED_ON := Color("ff3b26")
const LED_PLAYHEAD := Color("fff2b0")
const CURSOR_COLOR := Color("5cc8ff")
const LABEL_COLOR := Color("b3a99b")

## Springy animations ("pops"): how stiff and how damped the springs are. The
## math runs in small fixed slices, so it looks the same at 60 Hz or 240 Hz.
const SPRING_STIFFNESS := 420.0
const SPRING_DAMPING := 15.0
const SPRING_SLICE := 1.0 / 240.0
## How quickly the playhead's glow fades from a step (per second).
const GLOW_FADE := 7.0

## Shown in the ? panel: [keys, what they do].
const SHORTCUTS := [
    ["Space", "Start / stop"],
    ["Z", "Record on / off"],
    ["X", "Step input on / off"],
    ["C", "Metronome on / off"],
    ["A S D F G H J K", "Play a drum and select it"],
    ["L", "Select the accent row"],
    ["Shift + pad key", "Select a pad without playing it"],
    ["Cmd + pad key", "Mute / unmute that drum"],
    ["Ctrl + pad key", "Solo / unsolo that drum"],
    ["1-8, Q-I", "Toggle steps 1-16"],
    ["'", "Rest (step input)"],
    [";", "Tie (step input)"],
    ["Left / Right", "Move the cursor (step input)"],
    ["Option + pad key", "Add a hit without moving (step input)"],
    ["Hold step key + knob", "Lock that knob's value to the step"],
    ["Option + click steps", "Select steps to lock together (Esc clears)"],
    ["[ and ]", "Previous / next knob page"],
    ["P", "Pattern mode: steps pick patterns, Shift + 1-4 picks a bank"],
    ["Cmd + C / Cmd + V", "Copy / paste a pattern (in pattern mode)"],
    ["?", "Show or hide this list"],
    ["Esc", "Close this list"],
]
const KNOB_TIPS := [
    ["Drag up / down", "Turn a knob (hold Option for fine)"],
    ["Scroll or Up / Down", "Over a knob or in its value box: 1 step"],
    ["+ Cmd / + Shift", "5 steps / 10 steps"],
    ["Double-click", "Reset a knob"],
]

@onready var _audio_player: AudioStreamPlayer = %AudioPlayer
@onready var _reverb_player: AudioStreamPlayer = %ReverbPlayer
@onready var _oled: Oled = %Oled
@onready var _shortcuts_button: Button = %ShortcutsButton
@onready var _page_tabs: HBoxContainer = %PageTabs
@onready var _play_button: Button = %PlayButton
@onready var _record_button: Button = %RecordButton
@onready var _metronome_button: Button = %MetronomeButton
@onready var _step_input_button: Button = %StepInputButton
@onready var _clear_button: Button = %ClearButton
@onready var _clear_all_button: Button = %ClearAllButton
@onready var _swing_slider: HSlider = %SwingSlider
@onready var _swing_value: Label = %SwingValue
@onready var _tempo_slider: HSlider = %TempoSlider
@onready var _tempo_value: Label = %TempoValue
@onready var _zoom_option: OptionButton = %ZoomOption
@onready var _instrument_row: HBoxContainer = %InstrumentRow
@onready var _step_row: HBoxContainer = %StepRow
@onready var _rest_button: Button = %RestButton
@onready var _tie_button: Button = %TieButton
@onready var _knob_row: HBoxContainer = %KnobRow
@onready var _reset_sound_button: Button = %ResetSoundButton
@onready var _master_knob: Knob = %MasterKnob
@onready var _pattern_name_edit: LineEdit = %PatternNameEdit
@onready var _save_button: Button = %SaveButton
@onready var _pattern_list: OptionButton = %PatternList
@onready var _load_button: Button = %LoadButton
@onready var _delete_button: Button = %DeleteButton
@onready var _confirm_dialog: ConfirmationDialog = %ConfirmDialog

## instrument id -> Array[int] of STEP_COUNT Step values.
var _pattern := {}
## Step.HIT or Step.OFF for each step; shared by all drums.
var _accents: Array[int] = []
## instrument id -> {knob id: 0..1}.
var _sound_settings := {}
## instrument id -> {"reverb": 0..1, "delay": 0..1}. The engine reads this too.
var _sends := {}
## Parameter locks: instrument id -> {step -> {knob or send lock id -> 0..1}}.
## The engine reads this too.
var _locks := {}
## Steps selected for locking: one held step, or several Option-clicked ones.
var _lock_steps: Array[int] = []
## True when the steps were selected with Option-click (they stay selected).
var _held_latched := false
## True once a knob was turned while the step was held, so letting go of the
## step doesn't also toggle it.
var _lock_edited := false
var _lock_marks: Array[ColorRect] = []
## Every pattern slot (banks A-D, 16 each); {} is empty. The slot being
## edited is kept up to date only when leaving it or saving.
var _bank_slots: Array[Dictionary] = []
var _current_slot := 0
## A pattern picked during playback, waiting for the bar line (-1: none).
var _queued_slot := -1
var _view_bank := 0
var _pattern_mode := false
var _clipboard := {}
var _song: Array[Dictionary] = []
var _song_mode := false
var _song_row := 0
var _song_repeats_left := 0
var _song_overlay: ColorRect
var _song_rows_box: VBoxContainer
var _pattern_mode_button: Button
var _copy_button: Button
var _paste_button: Button
var _song_mode_button: Button
var _step_label: Label
var _page_key_left: Label
var _page_key_right: Label
## Which page of knobs is showing (Sound, FX or Sends).
var _page := Page.SOUND
var _shortcuts_overlay: ColorRect
## Control -> [offset, speed, kind] for the springy animations.
var _springs := {}
## How brightly each step still glows from the playhead passing (0..1).
var _step_glow: Array[float] = []
var _time := 0.0
## What the confirmation dialog does when the player clicks OK.
var _on_confirmed := Callable()
var _selected_instrument: String = INSTRUMENTS[0]["id"]
var _engine: DrumEngine
var _instrument_buttons := {}
var _step_buttons: Array[Button] = []
var _step_leds: Array[ColorRect] = []
var _step_cursors: Array[ColorRect] = []
var _playhead_step := -1
var _is_recording := false
var _step_input_enabled := false
var _cursor_step := 0
## Rendered sounds by settings (see _cache_key), and the settings each sound
## slot ("kick" or "kick:4") wants right now.
var _sound_cache := {}
var _wanted_sounds := {}
## instrument id -> WorkerThreadPool task id, for sounds being rebuilt now.
var _builds_running := {}
## Instruments whose knobs moved again while their rebuild was running.
var _builds_pending := {}


func _ready() -> void:
    for instrument in INSTRUMENTS:
        var row: Array[int] = []
        row.resize(STEP_COUNT)
        row.fill(Step.OFF)
        _pattern[instrument["id"]] = row
        _sound_settings[instrument["id"]] = DrumSynth.default_parameters(instrument["id"])
        _sends[instrument["id"]] = {"reverb": 0.0, "delay": 0.0}
        _locks[instrument["id"]] = {}

    _accents.resize(STEP_COUNT)
    _accents.fill(Step.OFF)
    _step_glow.resize(STEP_COUNT)
    _step_glow.fill(0.0)
    _engine = DrumEngine.new(_audio_player, _reverb_player, _pattern, _accents, STEP_COUNT)
    _engine.accent_amount = DEFAULT_ACCENT_AMOUNT
    _engine.sends = _sends
    _engine.locks = _locks
    for instrument in INSTRUMENTS:
        _rebuild_sound(instrument["id"])

    _build_instrument_buttons()
    _build_step_buttons()
    _build_zoom_options()
    _build_page_tabs()
    _add_key_badges()
    for slot in PatternStore.SLOT_COUNT:
        _bank_slots.append({})
    _engine.on_loop_start = _on_loop_start
    _build_bank_controls()
    _oled.home["slot"] = _slot_name(0)
    _build_shortcuts_panel()
    _connect_controls()
    _apply_effects(DEFAULT_EFFECTS)

    _master_knob.set_value_no_signal(DEFAULT_MASTER)
    _engine.master_gain = DEFAULT_MASTER
    _tempo_slider.value = DEFAULT_TEMPO
    _on_tempo_changed(DEFAULT_TEMPO)
    _select_instrument(_selected_instrument)
    _refresh_pattern_list()
    _set_step_input(false)
    _set_status("Click steps or play A S D F G H J K. Space starts. Press ? for all shortcuts.")


func _process(delta: float) -> void:
    _time += delta
    _engine.fill()
    var heard := _engine.heard_step()
    if heard != _playhead_step:
        _playhead_step = heard
        if heard >= 0:
            _on_step_heard(heard)
        _refresh_steps()
    _animate(delta)
    _oled.home["tempo"] = _tempo_slider.value
    _oled.home["step"] = _playhead_step
    _oled.home["playing"] = _engine.is_playing
    _oled.home["recording"] = _is_recording


func _input(event: InputEvent) -> void:
    var focused := get_viewport().gui_get_focus_owner()
    var typing := focused is LineEdit

    # Clicking anywhere outside a text box finishes editing it.
    var click := event as InputEventMouseButton
    if typing and click and click.pressed and not focused.get_global_rect().has_point(click.position):
        focused.release_focus()

    # Keyboard shortcuts, but not while typing in a text box.
    var key := event as InputEventKey
    if key and not key.pressed and not typing and not _pattern_mode and key.physical_keycode in STEP_KEYS:
        _release_step(STEP_KEYS.find(key.physical_keycode))
        return
    if key == null or not key.pressed or key.echo or typing:
        return
    # Cmd + pad key mutes that drum, Ctrl + pad key solos it. Other Cmd/Ctrl
    # combinations are left alone (Cmd+Q and friends).
    if key.meta_pressed and _pattern_mode and key.physical_keycode in [KEY_C, KEY_V]:
        if key.physical_keycode == KEY_C:
            _copy_pattern()
        else:
            _paste_pattern()
        get_viewport().set_input_as_handled()
        return
    if key.meta_pressed or key.ctrl_pressed:
        var pad := _pad_for_key(key.physical_keycode)
        if pad != "" and pad != ACCENT_ID:
            _toggle_mute_or_solo(pad, key.ctrl_pressed)
            get_viewport().set_input_as_handled()
        return
    var handled := true
    var pressed_key := key.physical_keycode
    var question_mark := pressed_key == KEY_SLASH and key.shift_pressed
    if _song_overlay.visible:
        if pressed_key == KEY_ESCAPE:
            _song_overlay.visible = false
    elif _shortcuts_overlay.visible:
        # While the list is open, keys only close it.
        if question_mark or pressed_key == KEY_ESCAPE:
            _shortcuts_overlay.visible = false
    elif pressed_key == KEY_ESCAPE and _held_latched:
        _let_go_of_step()
    elif question_mark:
        _toggle_shortcuts()
    elif pressed_key == KEY_BRACKETLEFT:
        _set_page(_page - 1)
        _pop(_page_key_left, 2.5)
    elif pressed_key == KEY_BRACKETRIGHT:
        _set_page(_page + 1)
        _pop(_page_key_right, 2.5)
    elif pressed_key == KEY_SPACE:
        _toggle_playback()
    elif pressed_key == RECORD_KEY:
        _record_button.button_pressed = not _record_button.button_pressed
    elif pressed_key == STEP_INPUT_KEY:
        _step_input_button.button_pressed = not _step_input_button.button_pressed
    elif pressed_key == METRONOME_KEY:
        _metronome_button.button_pressed = not _metronome_button.button_pressed
    elif _step_input_enabled and pressed_key == REST_KEY:
        _write_step_input(Step.REST, true)
    elif _step_input_enabled and pressed_key == TIE_KEY:
        _write_step_input(Step.TIE, true)
    elif _step_input_enabled and pressed_key == KEY_LEFT:
        _move_cursor(-1)
    elif _step_input_enabled and pressed_key == KEY_RIGHT:
        _move_cursor(1)
    elif pressed_key == PATTERN_KEY:
        _set_pattern_mode(not _pattern_mode)
    elif _pattern_mode and pressed_key in STEP_KEYS:
        var index := STEP_KEYS.find(pressed_key)
        if key.shift_pressed and index < BANK_NAMES.size():
            _view_bank = index
            _refresh_steps()
        else:
            _select_slot(_view_bank * 16 + index)
    elif pressed_key in STEP_KEYS:
        _hold_step(STEP_KEYS.find(pressed_key))
    else:
        handled = _play_pad_key(pressed_key, key.shift_pressed, key.alt_pressed)
    if handled:
        get_viewport().set_input_as_handled()


# --- Building the UI ---------------------------------------------------------


func _connect_controls() -> void:
    _play_button.pressed.connect(_toggle_playback)
    _record_button.toggled.connect(_on_record_toggled)
    _metronome_button.toggled.connect(func(is_on: bool) -> void: _engine.metronome_enabled = is_on)
    _step_input_button.toggled.connect(_set_step_input)
    _clear_button.pressed.connect(_clear_selected_instrument)
    _clear_all_button.pressed.connect(_ask_confirmation.bind("Clear every step of every drum?", _clear_all))
    _shortcuts_button.pressed.connect(_toggle_shortcuts)
    _swing_slider.value_changed.connect(_on_swing_changed)
    for slider: HSlider in [_tempo_slider, _swing_slider]:
        slider.gui_input.connect(_on_slider_pan.bind(slider))
    _tempo_slider.value_changed.connect(_on_tempo_changed)
    _zoom_option.item_selected.connect(_on_zoom_selected)
    _rest_button.pressed.connect(_write_step_input.bind(Step.REST, true))
    _tie_button.pressed.connect(_write_step_input.bind(Step.TIE, true))
    _reset_sound_button.pressed.connect(_reset_selected_sound)
    _master_knob.value_changed.connect(func(value: float) -> void: _engine.master_gain = value)
    _master_knob.value_changed.connect(func(_value: float) -> void: _oled.show_parameter("Master", _master_knob.value_text(), _master_knob.value))
    _save_button.pressed.connect(_save_pattern)
    _pattern_name_edit.text_submitted.connect(func(_text: String) -> void: _save_pattern())
    _load_button.pressed.connect(_load_selected_pattern)
    _delete_button.pressed.connect(_ask_delete_pattern)
    _confirm_dialog.confirmed.connect(func() -> void: _on_confirmed.call())


func _build_instrument_buttons() -> void:
    var group := ButtonGroup.new()
    for instrument in INSTRUMENTS:
        var button := Button.new()
        button.toggle_mode = true
        button.button_group = group
        button.custom_minimum_size = Vector2(120, 48)
        button.focus_mode = Control.FOCUS_NONE
        _style_button(button, Color("4a4440"), Color("d8cfc0"), Color("1c1917"))
        button.pressed.connect(_on_instrument_clicked.bind(instrument["id"]))
        _instrument_row.add_child(button)
        _instrument_buttons[instrument["id"]] = button

    var accent_button := Button.new()
    accent_button.toggle_mode = true
    accent_button.button_group = group
    accent_button.custom_minimum_size = Vector2(100, 48)
    accent_button.focus_mode = Control.FOCUS_NONE
    _style_button(accent_button, Color("5a2620"), Color("ff6a4d"), Color("1c1917"))
    accent_button.pressed.connect(_select_instrument.bind(ACCENT_ID))
    _instrument_row.add_child(accent_button)
    _instrument_buttons[ACCENT_ID] = accent_button
    _refresh_instrument_labels()


func _build_step_buttons() -> void:
    for step in STEP_COUNT:
        var cell := VBoxContainer.new()
        cell.alignment = BoxContainer.ALIGNMENT_CENTER
        cell.add_theme_constant_override("separation", 6)

        var led := ColorRect.new()
        led.custom_minimum_size = Vector2(14, 14)
        led.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
        cell.add_child(led)

        var button := Button.new()
        button.toggle_mode = true
        button.custom_minimum_size = Vector2(60, 84)
        button.focus_mode = Control.FOCUS_NONE
        var group_color: Color = GROUP_COLORS[step / STEPS_PER_BEAT]
        _style_button(button, group_color.darkened(0.55), group_color, Color("1c1917"))
        # A step toggles when let go, unless knobs were locked while holding it.
        button.button_down.connect(_on_step_button_down.bind(step))
        button.button_up.connect(_on_step_button_up.bind(step))
        cell.add_child(button)

        # A small blue mark when this step has parameter locks.
        var lock_mark := ColorRect.new()
        lock_mark.color = CURSOR_COLOR
        lock_mark.size = Vector2(10, 10)
        lock_mark.position = Vector2(44, 6)
        lock_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
        button.add_child(lock_mark)
        _lock_marks.append(lock_mark)

        # The keyboard key for this step, small in the corner.
        var key_label := Label.new()
        key_label.text = OS.get_keycode_string(STEP_KEYS[step])
        key_label.position = Vector2(6, 3)
        key_label.add_theme_font_size_override("font_size", 11)
        # Mid-grey reads on both the dark (off) and bright (on) step colors.
        key_label.add_theme_color_override("font_color", Color(0.5, 0.47, 0.44))
        key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        button.add_child(key_label)

        # Shows where step input will write next.
        var cursor := ColorRect.new()
        cursor.custom_minimum_size = Vector2(60, 4)
        cursor.color = CURSOR_COLOR
        cell.add_child(cursor)

        # A little extra gap after every group of four.
        if step > 0 and step % STEPS_PER_BEAT == 0:
            var spacer := Control.new()
            spacer.custom_minimum_size = Vector2(10, 0)
            _step_row.add_child(spacer)
        _step_row.add_child(cell)
        _step_buttons.append(button)
        _step_leds.append(led)
        _step_cursors.append(cursor)


## Fills the eight knob slots for the selected pad and page. Every slot keeps
## its place: a slot with nothing to control shows a dead knob.
func _build_knobs() -> void:
    for child in _knob_row.get_children():
        _knob_row.remove_child(child)
        child.queue_free()
    var slots: Array[Control] = []
    slots.resize(DrumSynth.SLOT_COUNT)
    if _selected_instrument == ACCENT_ID:
        if _page == Page.SOUND:
            slots[0] = _make_knob("Amount", DEFAULT_ACCENT_AMOUNT, _engine.accent_amount,
                func(value: float) -> void: _engine.accent_amount = value, "Accent · Amount")
    elif _page == Page.SOUND:
        _fill_sound_slots(slots)
    elif _page == Page.FX:
        _fill_fx_slots(slots)
    else:
        _fill_send_slots(slots)
    for slot in slots.size():
        var control: Control = slots[slot] if slots[slot] != null else _make_dead_knob()
        control.custom_minimum_size.x = SLOT_WIDTH
        _knob_row.add_child(control)
    _reset_sound_button.disabled = _selected_instrument == ACCENT_ID or _page != Page.SOUND
    _refresh_page_tabs()


func _fill_sound_slots(slots: Array[Control]) -> void:
    var settings: Dictionary = _sound_settings[_selected_instrument]
    for parameter: Dictionary in DrumSynth.PARAMETERS[_selected_instrument]:
        var knob := _make_lockable_knob(parameter["name"], parameter["default"], parameter["id"],
            settings[parameter["id"]], _on_knob_changed.bind(_selected_instrument, parameter["id"]))
        if parameter["id"] == "tune":
            knob.set_meta("tune_of", _selected_instrument)
        slots[parameter["slot"]] = knob


## Slot 1: the effect type as three buttons. Slots 2-3: that type's knobs.
func _fill_fx_slots(slots: Array[Control]) -> void:
    var settings: Dictionary = _sound_settings[_selected_instrument]
    var fx_type := int(settings["fx"])
    var buttons := VBoxContainer.new()
    buttons.alignment = BoxContainer.ALIGNMENT_CENTER
    var group := ButtonGroup.new()
    for index in DrumSynth.FX_NAMES.size():
        var button := Button.new()
        button.text = DrumSynth.FX_NAMES[index]
        button.toggle_mode = true
        button.button_group = group
        button.button_pressed = index == fx_type
        button.disabled = _is_locking()  # The effect type can't be locked per step.
        button.focus_mode = Control.FOCUS_NONE
        button.custom_minimum_size = Vector2(0, 30)
        _style_button(button, Color("4a4440"), Color("e8892a"), Color("1c1917"))
        button.pressed.connect(_on_fx_selected.bind(index, _selected_instrument))
        buttons.add_child(button)
    slots[0] = buttons
    var parameters: Array = DrumSynth.FX_PARAMETERS.get(fx_type, [])
    for index in parameters.size():
        var parameter: Dictionary = parameters[index]
        slots[1 + index] = _make_lockable_knob(parameter["name"], parameter["default"], parameter["id"],
            settings[parameter["id"]], _on_knob_changed.bind(_selected_instrument, parameter["id"]))


## Slots 1-2: this pad's sends. Slots 3-6: the shared reverb and delay
## (shared settings can't be locked to a step, so they rest while one is held).
func _fill_send_slots(slots: Array[Control]) -> void:
    for send_id: String in ["reverb", "delay"]:
        slots[0 if send_id == "reverb" else 1] = _make_lockable_knob("%s Send" % send_id.capitalize(), 0.0,
            SEND_LOCK_IDS[send_id], _sends[_selected_instrument][send_id], _on_send_changed.bind(send_id))
    if _is_locking():
        return
    slots[2] = _make_knob("Rev Decay", 0.5, _engine.reverb_decay, _on_reverb_decay_changed,
        "Reverb · Decay", {}, "decay")
    slots[3] = _make_knob("Rev Color", 0.5, (_engine.reverb_color + 1.0) * 0.5, _on_reverb_color_changed,
        "Reverb · Color", {"unit_min": -100, "unit_max": 100, "unit_suffix": "", "show_plus_sign": true}, "decay")
    var division_names := PackedStringArray()
    for division: Dictionary in TapeDelay.DIVISIONS:
        division_names.append(division["name"])
    var last_division := division_names.size() - 1
    if _engine.delay.synced:
        slots[4] = _make_knob("Delay Time", float(TapeDelay.DEFAULT_DIVISION) / last_division,
            float(_engine.delay.division) / last_division, _on_delay_time_changed,
            "Delay · Time", {"labels": division_names, "dial_size": 86.0}, "delay")
    else:
        slots[4] = _make_knob("Delay Time", _ms_to_knob(375.0), _ms_to_knob(_engine.delay.milliseconds),
            _on_delay_ms_changed, "Delay · Time",
            {"unit_min": TapeDelay.MIN_MS, "unit_max": TapeDelay.MAX_MS, "unit_suffix": " ms", "dial_size": 86.0}, "delay")
    slots[5] = _make_knob("Feedback", 0.4 / TapeDelay.MAX_FEEDBACK, _engine.delay.feedback / TapeDelay.MAX_FEEDBACK,
        _on_delay_feedback_changed, "Delay · Feedback", {"unit_max": 110}, "delay")
    slots[6] = _make_sync_switch()


## Switches the delay time between tempo sync (note lengths) and free ms.
func _make_sync_switch() -> Control:
    var box := VBoxContainer.new()
    box.alignment = BoxContainer.ALIGNMENT_CENTER
    var group := ButtonGroup.new()
    for synced: bool in [true, false]:
        var button := Button.new()
        button.text = "Sync" if synced else "ms"
        button.toggle_mode = true
        button.button_group = group
        button.button_pressed = _engine.delay.synced == synced
        button.focus_mode = Control.FOCUS_NONE
        button.custom_minimum_size = Vector2(0, 30)
        _style_button(button, Color("4a4440"), Color("e8892a"), Color("1c1917"))
        button.pressed.connect(_set_delay_synced.bind(synced))
        box.add_child(button)
    return box


func _set_delay_synced(synced: bool) -> void:
    _engine.delay.synced = synced
    _oled.delay_time = _delay_time_amount()
    _build_knobs.call_deferred()  # Not right away: the button is still handling its click.


## The ms knob works in whole milliseconds, 1 .. 2000.
func _ms_to_knob(milliseconds: float) -> float:
    return (milliseconds - TapeDelay.MIN_MS) / (TapeDelay.MAX_MS - TapeDelay.MIN_MS)


## Delay time as 0..1 for the OLED's dot spacing, in either mode.
func _delay_time_amount() -> float:
    if _engine.delay.synced:
        return float(_engine.delay.division) / (TapeDelay.DIVISIONS.size() - 1)
    return _ms_to_knob(_engine.delay.milliseconds)


## Makes a knob that also shows itself on the OLED when turned. `options` sets
## knob properties (such as "unit_max" or "labels") before the value goes in.
## `graphic` picks the OLED picture: "decay", "delay" or "" for a level bar.
func _make_knob(label_text: String, default: float, value: float, on_change: Callable,
        oled_title: String, options: Dictionary = {}, graphic: String = "") -> Knob:
    var knob := Knob.new()
    knob.label = label_text
    knob.default_value = default
    for property: String in options:
        knob.set(property, options[property])
    knob.set_value_no_signal(value)
    knob.value_changed.connect(on_change)
    knob.value_changed.connect(func(_value: float) -> void:
        knob.locked = knob.locked or _is_locking()  # The ring turns blue once locked.
        _oled.show_parameter(oled_title, knob.value_text(), knob.value, graphic, _pitch_text(knob)))
    return knob


## For Tune knobs, the pitch they set, such as "61 Hz · B1"; "" otherwise.
func _pitch_text(knob: Knob) -> String:
    if not knob.has_meta("tune_of"):
        return ""
    var hz := DrumSynth.tune_hz(knob.get_meta("tune_of"), knob.value)
    return "%d Hz · %s" % [roundi(hz), DrumSynth.note_name(hz)]


## A pad knob that can be locked: while steps are selected it shows their
## locked value (blue ring), or "mixed" if the selected steps disagree.
func _make_lockable_knob(knob_name: String, default: float, lock_id: String, base_value: float,
        on_change: Callable) -> Knob:
    var shown: Variant = _lock_value(lock_id, base_value)
    var knob := _make_knob(knob_name, default, base_value if shown == null else shown, on_change,
        _knob_title(knob_name))
    knob.locked = _is_locked(lock_id)
    knob.mixed = shown == null
    return knob


## The OLED title for a pad knob: "Kick · Tune", or "Lock step 5 · Tune"
## while locking.
func _knob_title(knob_name: String) -> String:
    if _is_locking():
        return "%s · %s" % [_lock_label(), knob_name]
    return "%s · %s" % [_pad_name(_selected_instrument), knob_name]


## "Lock step 5", or "Lock 3 steps".
func _lock_label() -> String:
    if _lock_steps.size() == 1:
        return "Lock step %d" % (_lock_steps[0] + 1)
    return "Lock %d steps" % _lock_steps.size()


func _make_dead_knob() -> Knob:
    var knob := Knob.new()
    knob.label = ""
    knob.dead = true
    return knob


func _pad_name(pad_id: String) -> String:
    for instrument in INSTRUMENTS:
        if instrument["id"] == pad_id:
            return instrument["name"]
    return "Accent"


## The page tabs above the knobs: Sound, FX and Sends, between [ and ] key
## badges that bounce when those keys flip the page.
func _build_page_tabs() -> void:
    _page_key_left = _make_key_badge("[")
    _page_tabs.add_child(_page_key_left)
    var group := ButtonGroup.new()
    for page in PAGE_NAMES.size():
        var tab := Button.new()
        tab.text = PAGE_NAMES[page]
        tab.toggle_mode = true
        tab.button_group = group
        tab.focus_mode = Control.FOCUS_NONE
        tab.custom_minimum_size = Vector2(90, 30)
        _style_button(tab, Color("332e2a"), Color("d8cfc0"), Color("1c1917"))
        tab.pressed.connect(_set_page.bind(page))
        _page_tabs.add_child(tab)
    _page_key_right = _make_key_badge("]")
    _page_tabs.add_child(_page_key_right)


func _refresh_page_tabs() -> void:
    for page in PAGE_NAMES.size():
        var tab: Button = _page_tabs.get_child(page + 1)  # After the [ badge.
        tab.set_pressed_no_signal(page == _page)


## A keyboard key drawn as a small rounded box, such as "Z" or "Space".
func _make_key_badge(key_text: String) -> Label:
    var badge := Label.new()
    badge.text = key_text
    badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
    badge.add_theme_font_size_override("font_size", 11)
    badge.add_theme_color_override("font_color", Color("e8e2d8"))
    var box := StyleBoxFlat.new()
    box.bg_color = Color(0, 0, 0, 0.3)
    box.border_color = Color(1, 1, 1, 0.35)
    box.set_border_width_all(1)
    box.set_corner_radius_all(4)
    box.content_margin_left = 6
    box.content_margin_right = 6
    box.content_margin_top = 1
    box.content_margin_bottom = 1
    badge.add_theme_stylebox_override("normal", box)
    return badge


## Puts a key badge at the right end of a button and moves its text left.
func _add_key_badge(button: Button, key_text: String) -> void:
    var badge := _make_key_badge(key_text)
    button.add_child(badge)
    badge.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
    button.alignment = HORIZONTAL_ALIGNMENT_LEFT


func _add_key_badges() -> void:
    _add_key_badge(_play_button, "Space")
    _add_key_badge(_record_button, OS.get_keycode_string(RECORD_KEY))
    _add_key_badge(_metronome_button, OS.get_keycode_string(METRONOME_KEY))
    _add_key_badge(_step_input_button, OS.get_keycode_string(STEP_INPUT_KEY))
    _add_key_badge(_rest_button, "'")
    _add_key_badge(_tie_button, ";")
    _add_key_badge(_shortcuts_button, "?")
    for instrument in INSTRUMENTS:
        _add_key_badge(_instrument_buttons[instrument["id"]], OS.get_keycode_string(instrument["key"]))
    _add_key_badge(_instrument_buttons[ACCENT_ID], OS.get_keycode_string(ACCENT_KEY))


func _set_page(page: int) -> void:
    _page = posmod(page, PAGE_NAMES.size())
    _build_knobs()


func _on_send_changed(value: float, send_id: String) -> void:
    if _is_locking():
        _set_lock(SEND_LOCK_IDS[send_id], value)
    elif _selected_instrument != ACCENT_ID:
        _sends[_selected_instrument][send_id] = value


func _on_reverb_decay_changed(value: float) -> void:
    _engine.reverb_decay = value
    _oled.reverb_decay = value


func _on_reverb_color_changed(value: float) -> void:
    _engine.reverb_color = value * 2.0 - 1.0
    _oled.reverb_color = value * 2.0 - 1.0


func _on_delay_time_changed(value: float) -> void:
    _engine.delay.division = roundi(value * (TapeDelay.DIVISIONS.size() - 1))
    _oled.delay_time = value


func _on_delay_ms_changed(value: float) -> void:
    _engine.delay.milliseconds = roundf(lerpf(TapeDelay.MIN_MS, TapeDelay.MAX_MS, value))
    _oled.delay_time = value


func _on_delay_feedback_changed(value: float) -> void:
    _engine.delay.feedback = value * TapeDelay.MAX_FEEDBACK
    _oled.delay_feedback = value * TapeDelay.MAX_FEEDBACK


## Sets the shared reverb and delay (from defaults or a loaded pattern) without
## popping up the OLED. The knobs read these values when the page is built.
func _apply_effects(effects: Dictionary) -> void:
    _on_reverb_decay_changed(effects["reverb_decay"])
    _on_reverb_color_changed((effects["reverb_color"] + 1.0) * 0.5)
    _on_delay_time_changed(float(effects["delay_division"]) / (TapeDelay.DIVISIONS.size() - 1))
    _on_delay_feedback_changed(effects["delay_feedback"] / TapeDelay.MAX_FEEDBACK)
    _engine.delay.milliseconds = effects.get("delay_ms", 375.0)
    _engine.delay.synced = effects.get("delay_sync", true)
    _oled.delay_time = _delay_time_amount()


func _effects_for_saving() -> Dictionary:
    return {
        "reverb_decay": _engine.reverb_decay,
        "reverb_color": _engine.reverb_color,
        "delay_division": _engine.delay.division,
        "delay_feedback": _engine.delay.feedback,
        "delay_sync": _engine.delay.synced,
        "delay_ms": _engine.delay.milliseconds,
    }


## The ? panel: a dimmed cover with the shortcut list in the middle. Clicking
## the dimmed part closes it.
func _build_shortcuts_panel() -> void:
    _shortcuts_overlay = ColorRect.new()
    _shortcuts_overlay.color = Color(0, 0, 0, 0.6)
    _shortcuts_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
    _shortcuts_overlay.visible = false
    _shortcuts_overlay.gui_input.connect(func(event: InputEvent) -> void:
        var click := event as InputEventMouseButton
        if click and click.pressed:
            _shortcuts_overlay.visible = false)
    add_child(_shortcuts_overlay)

    var center := CenterContainer.new()
    center.set_anchors_preset(Control.PRESET_FULL_RECT)
    center.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _shortcuts_overlay.add_child(center)
    var panel := PanelContainer.new()
    var panel_style := StyleBoxFlat.new()
    panel_style.bg_color = Color("26221f")
    panel_style.set_corner_radius_all(10)
    panel_style.set_content_margin_all(24)
    panel.add_theme_stylebox_override("panel", panel_style)
    center.add_child(panel)

    var columns := VBoxContainer.new()
    columns.add_theme_constant_override("separation", 12)
    panel.add_child(columns)
    var title := Label.new()
    title.text = "KEYBOARD SHORTCUTS"
    title.add_theme_font_size_override("font_size", 20)
    columns.add_child(title)
    columns.add_child(_shortcut_grid(SHORTCUTS))
    var knob_title := Label.new()
    knob_title.text = "KNOBS"
    knob_title.add_theme_color_override("font_color", LABEL_COLOR)
    columns.add_child(knob_title)
    columns.add_child(_shortcut_grid(KNOB_TIPS))


func _shortcut_grid(rows: Array) -> GridContainer:
    var grid := GridContainer.new()
    grid.columns = 4
    grid.add_theme_constant_override("h_separation", 18)
    grid.add_theme_constant_override("v_separation", 6)
    for row: Array in rows:
        var keys := Label.new()
        keys.text = row[0]
        keys.add_theme_color_override("font_color", Color("e9c84a"))
        grid.add_child(keys)
        var action := Label.new()
        action.text = row[1]
        grid.add_child(action)
    return grid


func _toggle_shortcuts() -> void:
    _shortcuts_overlay.visible = not _shortcuts_overlay.visible


func _on_fx_selected(fx_type: int, instrument_id: String) -> void:
    _sound_settings[instrument_id]["fx"] = fx_type
    _rebuild_sound_in_background(instrument_id)
    _build_knobs.call_deferred()  # Not right away: the button is still handling its click.


## Gives a button flat colors: `off_color` normally, `on_color` when toggled on.
func _style_button(button: Button, off_color: Color, on_color: Color, on_text: Color) -> void:
    var styles := {
        "normal": off_color,
        "hover": off_color.lightened(0.12),
        "pressed": on_color,
        "hover_pressed": on_color.lightened(0.08),
    }
    for style_name: String in styles:
        var box := StyleBoxFlat.new()
        box.bg_color = styles[style_name]
        box.set_corner_radius_all(6)
        box.content_margin_left = 10
        box.content_margin_right = 10
        button.add_theme_stylebox_override(style_name, box)
    button.add_theme_color_override("font_pressed_color", on_text)
    button.add_theme_color_override("font_hover_pressed_color", on_text)
    button.add_theme_color_override("font_color", Color("e8e2d8"))
    button.add_theme_color_override("font_hover_color", Color.WHITE)


# --- Selecting and shaping sounds -------------------------------------------


## The pad (drum id or ACCENT_ID) a physical key plays, or "".
func _pad_for_key(physical_key: Key) -> String:
    if physical_key == ACCENT_KEY:
        return ACCENT_ID
    for instrument in INSTRUMENTS:
        if instrument["key"] == physical_key:
            return instrument["id"]
    return ""


## Mutes (or with `solo`, solos) a drum; doing it again undoes it.
func _toggle_mute_or_solo(instrument_id: String, solo: bool) -> void:
    var group: Dictionary = _engine.soloed if solo else _engine.muted
    if not group.erase(instrument_id):
        group[instrument_id] = true
    var word := "Solo" if solo else "Mute"
    _oled.show_parameter("%s · %s" % [_pad_name(instrument_id), word], "On" if group.has(instrument_id) else "Off", 1.0 if group.has(instrument_id) else 0.0)
    _refresh_instrument_labels()


func _on_instrument_clicked(instrument_id: String) -> void:
    # Cmd-click mutes and Ctrl-click solos, like the keys.
    if Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_CTRL):
        _toggle_mute_or_solo(instrument_id, Input.is_key_pressed(KEY_CTRL))
        _instrument_buttons[_selected_instrument].button_pressed = true
        return
    _engine.play_now(instrument_id)
    _pop(_instrument_buttons[instrument_id], 1.4)
    _select_instrument(instrument_id)


func _select_instrument(instrument_id: String) -> void:
    var changed := instrument_id != _selected_instrument
    _selected_instrument = instrument_id
    _instrument_buttons[instrument_id].button_pressed = true
    _oled.home["pad"] = _pad_name(instrument_id)
    if changed or _knob_row.get_child_count() == 0:
        _build_knobs()
    _refresh_steps()


func _on_knob_changed(value: float, instrument_id: String, knob_id: String) -> void:
    if _is_locking():
        _set_lock(knob_id, value)
        return
    _sound_settings[instrument_id][knob_id] = value
    _rebuild_sound_in_background(instrument_id)
    # Locked steps start from the normal settings, so they re-render too.
    _rebuild_locked_steps(instrument_id)


func _reset_selected_sound() -> void:
    _sound_settings[_selected_instrument] = DrumSynth.default_parameters(_selected_instrument)
    _rebuild_sound(_selected_instrument)
    _rebuild_locked_steps(_selected_instrument)
    _build_knobs()
    _engine.play_now(_selected_instrument)


## Long sounds can take tens of milliseconds to render, which would make the
## audio stutter while a knob is dragged. So knob changes render on a worker
## thread, one build at a time per sound, and swap in when ready. `step` -1
## is the drum's normal sound; 0..15 is that step's locked version.
##
## Finished sounds are kept in a cache by their settings, so switching back to
## a pattern (or a copy of one) swaps its sounds in instantly.
func _rebuild_sound_in_background(instrument_id: String, step: int = -1) -> void:
    var build_key := instrument_id if step < 0 else "%s:%d" % [instrument_id, step]
    var settings := _settings_for_step(instrument_id, step)
    var cache_key := _cache_key(instrument_id, settings)
    _wanted_sounds[build_key] = cache_key
    if _sound_cache.has(cache_key):
        _use_sound(instrument_id, step, _sound_cache[cache_key])
        return
    if _builds_running.has(build_key):
        _builds_pending[build_key] = true
        return
    var rate := _engine.mix_rate
    var owner_ref: WeakRef = weakref(self)
    var build := func() -> void:
        var samples := DrumSynth.build_sound(instrument_id, settings, rate)
        _deliver_background_build.call_deferred(owner_ref, build_key, cache_key, instrument_id, step, samples)
    _builds_running[build_key] = WorkerThreadPool.add_task(build)


## Re-renders every step of this drum that locks a sound knob.
func _rebuild_locked_steps(instrument_id: String) -> void:
    for step: int in _locks[instrument_id]:
        if _has_sound_locks(instrument_id, step):
            _rebuild_sound_in_background(instrument_id, step)


## Hands a finished sound back on the main thread, unless the sequencer was
## closed in the meantime (that's why it holds only a weak reference).
static func _deliver_background_build(owner_ref: WeakRef, build_key: String, cache_key: String,
        instrument_id: String, step: int, samples: PackedFloat32Array) -> void:
    var sequencer: Variant = owner_ref.get_ref()
    if sequencer != null:
        sequencer._finish_background_build(build_key, cache_key, instrument_id, step, samples)


## Lets any sound still rendering finish before the sequencer goes away.
func _exit_tree() -> void:
    for task_id: int in _builds_running.values():
        WorkerThreadPool.wait_for_task_completion(task_id)


func _finish_background_build(build_key: String, cache_key: String, instrument_id: String, step: int,
        samples: PackedFloat32Array) -> void:
    WorkerThreadPool.wait_for_task_completion(_builds_running[build_key])
    _builds_running.erase(build_key)
    _remember_sound(cache_key, samples)
    # Only use it if nothing newer was asked for meanwhile (a knob moved, or
    # a different pattern came in).
    if _wanted_sounds.get(build_key) == cache_key:
        _use_sound(instrument_id, step, samples)
    if _builds_pending.has(build_key):
        _builds_pending.erase(build_key)
        _rebuild_sound_in_background(instrument_id, step)


func _rebuild_sound(instrument_id: String) -> void:
    var cache_key := _cache_key(instrument_id, _sound_settings[instrument_id])
    _wanted_sounds[instrument_id] = cache_key
    if not _sound_cache.has(cache_key):
        _remember_sound(cache_key, DrumSynth.build_sound(instrument_id, _sound_settings[instrument_id], _engine.mix_rate))
    _engine.set_sound(instrument_id, _sound_cache[cache_key])


func _use_sound(instrument_id: String, step: int, samples: PackedFloat32Array) -> void:
    if step < 0:
        _engine.set_sound(instrument_id, samples)
    elif _has_sound_locks(instrument_id, step):  # Unless the locks were cleared meanwhile.
        _engine.set_step_sound(instrument_id, step, samples)


func _cache_key(instrument_id: String, settings: Dictionary) -> String:
    var keys := settings.keys()
    keys.sort()
    var parts := PackedStringArray([instrument_id])
    for key: String in keys:
        parts.append("%s=%.4f" % [key, settings[key]])
    return ",".join(parts)


## Keeps a rendered sound for reuse. A full cache is simply emptied, which
## is rare (about 256 different sounds).
func _remember_sound(cache_key: String, samples: PackedFloat32Array) -> void:
    if _sound_cache.size() >= SOUND_CACHE_SIZE:
        _sound_cache.clear()
    _sound_cache[cache_key] = samples


# --- Entering notes -----------------------------------------------------------


## The row of steps the grid is showing: a drum's, or the accent row.
func _selected_row() -> Array:
    return _accents if _selected_instrument == ACCENT_ID else _pattern[_selected_instrument]


func _on_step_clicked(step: int) -> void:
    var row := _selected_row()
    row[step] = Step.HIT if row[step] == Step.OFF else Step.OFF
    if row[step] == Step.OFF and _selected_instrument != ACCENT_ID:
        _clear_step_locks(_selected_instrument, step)
    _pop(_step_buttons[step], 1.8)
    if _step_input_enabled:
        _cursor_step = step
    _refresh_steps()
    _refresh_instrument_labels()


## Handles A..K. Returns false if the key isn't a drum key.
## Handles the pad keys: A..K for drums and L for the accent row.
## Shift only selects the pad. Otherwise the drum plays and, in step input or
## while recording, a hit is written (Option in step input stays on the step).
## Returns false if the key isn't a pad key.
func _play_pad_key(physical_key: Key, shift_held: bool, option_held: bool) -> bool:
    var pad_id := _pad_for_key(physical_key)
    if pad_id.is_empty():
        return false

    _select_instrument(pad_id)
    if shift_held:
        return true
    if pad_id != ACCENT_ID:
        _engine.play_now(pad_id)
        _pop(_instrument_buttons[pad_id], 1.4)
    if _step_input_enabled:
        _write_step_input(Step.HIT, not option_held)
    elif _is_recording and _engine.is_playing:
        var step := _engine.nearest_step(pad_id)
        if step >= 0:
            _selected_row()[step] = Step.HIT
            _refresh_steps()
            _refresh_instrument_labels()
    return true


## Writes `value` for the selected instrument at the cursor, then moves on.
func _write_step_input(value: int, advance: bool) -> void:
    if not _step_input_enabled:
        return
    if _selected_instrument == ACCENT_ID and value != Step.HIT:
        value = Step.OFF  # Accent steps are only on or off.
    _selected_row()[_cursor_step] = value
    _pop(_step_buttons[_cursor_step], 1.8)
    if advance:
        _move_cursor(1)
    _refresh_steps()
    _refresh_instrument_labels()


func _move_cursor(offset: int) -> void:
    _cursor_step = posmod(_cursor_step + offset, STEP_COUNT)
    _refresh_steps()


func _set_step_input(is_on: bool) -> void:
    _step_input_enabled = is_on
    _step_input_button.set_pressed_no_signal(is_on)
    _rest_button.visible = is_on
    _tie_button.visible = is_on
    if is_on:
        _cursor_step = 0
        _set_status("Step input: pad keys write and move on. ' = rest, ; = tie, arrows move, Option stacks.")
    _refresh_steps()


func _on_record_toggled(is_on: bool) -> void:
    _is_recording = is_on
    if is_on:
        _set_step_input(false)
        _set_status("Recording: play A to K along with the beat. Turn on Metronome for a click.")
        if not _engine.is_playing:
            _toggle_playback()


func _clear_selected_instrument() -> void:
    _selected_row().fill(Step.OFF)
    if _selected_instrument != ACCENT_ID:
        for step in STEP_COUNT:
            _clear_step_locks(_selected_instrument, step)
    _refresh_steps()
    _refresh_instrument_labels()


func _clear_all() -> void:
    for instrument_id: String in _pattern:
        _pattern[instrument_id].fill(Step.OFF)
        for step in STEP_COUNT:
            _clear_step_locks(instrument_id, step)
    _accents.fill(Step.OFF)
    _refresh_steps()
    _refresh_instrument_labels()
    _set_status("Cleared the whole pattern.")


# --- Parameter locks ---------------------------------------------------------


func _is_locking() -> bool:
    return not _lock_steps.is_empty() and _selected_instrument != ACCENT_ID


## True if any selected step locks `lock_id` for the selected drum.
func _is_locked(lock_id: String) -> bool:
    if not _is_locking():
        return false
    for step in _lock_steps:
        if _locks[_selected_instrument].get(step, {}).has(lock_id):
            return true
    return false


## The value to show for `lock_id` across the selected steps: the shared
## value, or null when the steps hold different values ("mixed").
func _lock_value(lock_id: String, base_value: float) -> Variant:
    if not _is_locking():
        return base_value
    var shown: Variant = null
    for step in _lock_steps:
        var value: float = _locks[_selected_instrument].get(step, {}).get(lock_id, base_value)
        if shown != null and not is_equal_approx(shown, value):
            return null
        shown = value
    return shown


## The drum's settings with a step's sound locks on top (step -1: no locks).
func _settings_for_step(instrument_id: String, step: int) -> Dictionary:
    var settings: Dictionary = _sound_settings[instrument_id].duplicate()
    for lock_id: String in _locks[instrument_id].get(step, {}):
        if not SEND_LOCK_IDS.values().has(lock_id):
            settings[lock_id] = _locks[instrument_id][step][lock_id]
    return settings


func _has_sound_locks(instrument_id: String, step: int) -> bool:
    for lock_id: String in _locks[instrument_id].get(step, {}):
        if not SEND_LOCK_IDS.values().has(lock_id):
            return true
    return false


## Locks a value to every selected step. Locking an empty step puts a hit
## there, since a lock only plays with a hit.
func _set_lock(lock_id: String, value: float) -> void:
    var row: Array = _pattern[_selected_instrument]
    for step in _lock_steps:
        if row[step] != Step.HIT:
            row[step] = Step.HIT
        var step_locks: Dictionary = _locks[_selected_instrument].get_or_add(step, {})
        step_locks[lock_id] = value
        if not SEND_LOCK_IDS.values().has(lock_id):
            _rebuild_sound_in_background(_selected_instrument, step)
    _lock_edited = true
    _refresh_steps()
    _refresh_instrument_labels()


func _clear_step_locks(instrument_id: String, step: int) -> void:
    if _locks[instrument_id].erase(step):
        _engine.set_step_sound(instrument_id, step, PackedFloat32Array())


## Option-click adds a step to the selection or takes it out; a plain click
## (or a step key) holds just that step until it's let go.
func _on_step_button_down(step: int) -> void:
    if _pattern_mode:
        _select_slot(_view_bank * 16 + step)
        return
    if Input.is_key_pressed(KEY_ALT):
        if not _held_latched:
            _lock_steps.clear()
        _held_latched = true
        if _lock_steps.has(step):
            _lock_steps.erase(step)
        else:
            _lock_steps.append(step)
        if _lock_steps.is_empty():
            _let_go_of_step()
        else:
            _on_lock_selection_changed()
        return
    _hold_step(step)


func _on_step_button_up(step: int) -> void:
    if _held_latched or _pattern_mode:
        _refresh_steps()  # Undo the button's own toggle; the selection stays.
        return
    _release_step(step)


func _hold_step(step: int) -> void:
    _held_latched = false
    _lock_steps.assign([step])
    _lock_edited = false
    _on_lock_selection_changed()


func _on_lock_selection_changed() -> void:
    _oled.lock_text = _lock_label().to_upper() if _is_locking() else ""
    if _selected_instrument != ACCENT_ID:
        _build_knobs()
    _refresh_steps()


## Letting go of a held step toggles it, unless knobs were locked meanwhile.
func _release_step(step: int) -> void:
    if _held_latched or _lock_steps.size() != 1 or _lock_steps[0] != step:
        return
    _lock_steps.clear()
    if not _lock_edited:
        _on_step_clicked(step)
    _on_lock_selection_changed()


## Clears the Option-click selection without toggling any step.
func _let_go_of_step() -> void:
    _lock_steps.clear()
    _held_latched = false
    _on_lock_selection_changed()


# --- Pattern banks and song --------------------------------------------------
#
# 64 pattern slots: banks A-D with 16 patterns each. Each pattern keeps its
# own kit (sounds, sends, effects) along with its steps, accents and locks.
# The pattern being edited lives in _pattern, _sound_settings and friends;
# the others wait in _bank_slots as snapshots. A pattern picked while playing
# waits for the end of the loop, so the switch lands on the bar line.


func _slot_name(slot: int) -> String:
    return "%s%02d" % [BANK_NAMES[slot / 16], slot % 16 + 1]


## A deep copy of the pattern being edited, ready to store or save.
func _pattern_snapshot() -> Dictionary:
    return {
        "swing": _swing_slider.value,
        "accent_amount": _engine.accent_amount,
        "accents": _accents.duplicate(),
        "steps": _pattern.duplicate(true),
        "sounds": _sound_settings.duplicate(true),
        "sends": _sends.duplicate(true),
        "effects": _effects_for_saving(),
        "locks": _locks.duplicate(true),
    }


## An empty pattern that keeps the current kit, so a fresh slot sounds the
## same as the one you came from.
func _empty_pattern_with_current_kit() -> Dictionary:
    var data := _pattern_snapshot()
    for instrument_id: String in data["steps"]:
        data["steps"][instrument_id].fill(Step.OFF)
        data["locks"][instrument_id] = {}
    data["accents"].fill(Step.OFF)
    return data


func _slot_has_content(slot: int) -> bool:
    var data: Dictionary = _pattern_snapshot() if slot == _current_slot else _bank_slots[slot]
    if data.is_empty():
        return false
    for row: Array in data["steps"].values():
        for state: int in row:
            if state != Step.OFF:
                return true
    return false


## Makes `slot` the pattern being edited and played. `render_now` renders
## missing sounds right away (when stopped); during playback they render in
## the background, and cached sounds swap in instantly either way.
func _activate_slot(slot: int, render_now: bool) -> void:
    _bank_slots[_current_slot] = _pattern_snapshot()
    _current_slot = slot
    var data: Dictionary = _bank_slots[slot]
    _apply_pattern_data(data if not data.is_empty() else _empty_pattern_with_current_kit(), render_now)
    _oled.home["slot"] = _slot_name(slot)


## Puts pattern data (a snapshot or a loaded file) into the live pattern.
func _apply_pattern_data(data: Dictionary, render_now: bool) -> void:
    _lock_steps.clear()
    _held_latched = false
    _oled.lock_text = ""
    _engine.clear_step_sounds()
    for instrument in INSTRUMENTS:
        var instrument_id: String = instrument["id"]
        var row: Array = _pattern[instrument_id]
        row.fill(Step.OFF)
        if data["steps"].has(instrument_id):
            for step in STEP_COUNT:
                row[step] = data["steps"][instrument_id][step]
        _locks[instrument_id].clear()
        _locks[instrument_id].merge(data["locks"][instrument_id].duplicate(true))
        var settings := DrumSynth.default_parameters(instrument_id)
        settings.merge(data["sounds"][instrument_id], true)
        _sound_settings[instrument_id] = settings
        _sends[instrument_id].merge(data["sends"][instrument_id], true)
        if render_now:
            _rebuild_sound(instrument_id)
        else:
            _rebuild_sound_in_background(instrument_id)
        _rebuild_locked_steps(instrument_id)
    for step in STEP_COUNT:
        _accents[step] = data["accents"][step]
    _engine.accent_amount = data["accent_amount"]
    _swing_slider.value = data["swing"]
    _apply_effects(data["effects"])
    _build_knobs()
    _refresh_steps()
    _refresh_instrument_labels()


## Picks a pattern: right away when stopped, at the end of the loop when
## playing.
func _select_slot(slot: int) -> void:
    if _song_mode:
        _set_status("Song mode picks the patterns. Turn Song off to choose one.")
        return
    if _engine.is_playing and slot != _current_slot:
        _queued_slot = slot
        _set_status("Next: %s (at the end of this loop)." % _slot_name(slot))
    else:
        _queued_slot = -1
        _activate_slot(slot, true)
    _refresh_steps()


## Runs on the bar line, just before the next loop's first step is scheduled.
func _on_loop_start() -> void:
    if _song_mode and not _song.is_empty():
        _song_repeats_left -= 1
        if _song_repeats_left <= 0:
            _song_row = (_song_row + 1) % _song.size()
            _enter_song_row(false)
        _update_song_display()
    elif _queued_slot >= 0:
        var slot := _queued_slot
        _queued_slot = -1
        _activate_slot(slot, false)
        _refresh_steps()
        _set_status("Now playing %s." % _slot_name(slot))


func _set_pattern_mode(is_on: bool) -> void:
    _pattern_mode = is_on
    _pattern_mode_button.set_pressed_no_signal(is_on)
    _copy_button.visible = is_on
    _paste_button.visible = is_on
    _clear_button.visible = not is_on
    _clear_all_button.text = "Clear pattern" if is_on else "Clear all"
    if is_on:
        _view_bank = _current_slot / 16
        _set_status("Pattern mode: steps pick patterns, Shift + 1-4 picks bank A-D. P leaves.")
    _refresh_steps()


func _copy_pattern() -> void:
    _clipboard = _pattern_snapshot()
    _set_status("Copied %s." % _slot_name(_current_slot))


func _paste_pattern() -> void:
    if _clipboard.is_empty():
        _set_status("Copy a pattern first.")
        return
    _apply_pattern_data(_clipboard.duplicate(true), not _engine.is_playing)
    _set_status("Pasted into %s." % _slot_name(_current_slot))


## The step grid in pattern mode: one button per pattern of the shown bank.
## The current pattern is lit, patterns with notes are bright, and a pattern
## waiting for the bar line shows its LED.
func _refresh_pattern_grid() -> void:
    _step_label.text = "PATTERNS · BANK %s   (Shift + 1-4 switches bank)" % BANK_NAMES[_view_bank]
    for index in STEP_COUNT:
        var slot := _view_bank * 16 + index
        var button := _step_buttons[index]
        button.set_pressed_no_signal(slot == _current_slot)
        button.text = _slot_name(slot)
        button.modulate = Color.WHITE if _slot_has_content(slot) or slot == _current_slot else Color(1, 1, 1, 0.45)
        _step_leds[index].color = LED_ON if slot == _queued_slot else LED_OFF
        _lock_marks[index].visible = false
        _step_cursors[index].self_modulate.a = 0.0


# Song mode: rows of [pattern, repeats, mutes]. Each row plays its pattern
# `repeats` times with those drums muted, then moves on; the song loops.


func _set_song_mode(is_on: bool) -> void:
    if is_on and _song.is_empty():
        _set_status("The song is empty. Click Edit Song to add rows first.")
        _song_mode_button.set_pressed_no_signal(false)
        return
    _song_mode = is_on
    _queued_slot = -1
    if is_on:
        _song_row = 0
        _enter_song_row(not _engine.is_playing)
    else:
        _engine.muted.clear()
        _refresh_instrument_labels()
    _update_song_display()


func _enter_song_row(render_now: bool) -> void:
    var row: Dictionary = _song[_song_row]
    _song_repeats_left = row["repeats"]
    if row["pattern"] != _current_slot:
        _activate_slot(row["pattern"], render_now)
    _engine.muted.clear()
    for instrument_id: String in row["mutes"]:
        _engine.muted[instrument_id] = true
    _refresh_instrument_labels()
    _refresh_steps()


func _update_song_display() -> void:
    if not _song_mode:
        _oled.home["song"] = ""
        return
    var row: Dictionary = _song[_song_row]
    _oled.home["song"] = "SONG %d/%d · %s · %d/%d" % [_song_row + 1, _song.size(), _slot_name(row["pattern"]),
        row["repeats"] - _song_repeats_left + 1, row["repeats"]]


## The song editor: a dimmed cover (click outside to close) with one line per
## row: pattern, repeats, a mute toggle per drum, and move / delete buttons.
func _build_song_editor() -> void:
    _song_overlay = ColorRect.new()
    _song_overlay.color = Color(0, 0, 0, 0.6)
    _song_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
    _song_overlay.visible = false
    _song_overlay.gui_input.connect(func(event: InputEvent) -> void:
        var click := event as InputEventMouseButton
        if click and click.pressed:
            _song_overlay.visible = false)
    add_child(_song_overlay)
    var center := CenterContainer.new()
    center.set_anchors_preset(Control.PRESET_FULL_RECT)
    center.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _song_overlay.add_child(center)
    var panel := PanelContainer.new()
    var style := StyleBoxFlat.new()
    style.bg_color = Color("26221f")
    style.set_corner_radius_all(10)
    style.set_content_margin_all(20)
    panel.add_theme_stylebox_override("panel", style)
    center.add_child(panel)
    _song_rows_box = VBoxContainer.new()
    _song_rows_box.add_theme_constant_override("separation", 8)
    panel.add_child(_song_rows_box)


func _open_song_editor() -> void:
    _refresh_song_editor()
    _song_overlay.visible = true


func _refresh_song_editor() -> void:
    for child in _song_rows_box.get_children():
        _song_rows_box.remove_child(child)
        child.queue_free()
    var title := Label.new()
    title.text = "SONG   (each row plays its pattern N times with the lit drums muted, then moves on)"
    _song_rows_box.add_child(title)
    for index in _song.size():
        _song_rows_box.add_child(_make_song_row(index))
    var add_button := Button.new()
    add_button.text = "+ Add row (%s)" % _slot_name(_current_slot)
    add_button.focus_mode = Control.FOCUS_NONE
    add_button.pressed.connect(func() -> void:
        _song.append({"pattern": _current_slot, "repeats": 2, "mutes": [] as Array[String]})
        _refresh_song_editor())
    _song_rows_box.add_child(add_button)


func _make_song_row(index: int) -> HBoxContainer:
    var row: Dictionary = _song[index]
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", 6)
    var number := Label.new()
    number.text = "%d." % (index + 1)
    number.custom_minimum_size.x = 28
    line.add_child(number)

    var pattern_menu := OptionButton.new()
    pattern_menu.focus_mode = Control.FOCUS_NONE
    for slot in PatternStore.SLOT_COUNT:
        pattern_menu.add_item(_slot_name(slot) + ("" if _slot_has_content(slot) else " (empty)"))
    pattern_menu.select(row["pattern"])
    pattern_menu.item_selected.connect(func(slot: int) -> void: row["pattern"] = slot)
    line.add_child(pattern_menu)

    var repeats := SpinBox.new()
    repeats.min_value = 1
    repeats.max_value = PatternStore.MAX_REPEATS
    repeats.value = row["repeats"]
    repeats.suffix = "×"
    repeats.value_changed.connect(func(value: float) -> void: row["repeats"] = int(value))
    line.add_child(repeats)

    var mutes_label := Label.new()
    mutes_label.text = "  Mute:"
    line.add_child(mutes_label)
    for instrument in INSTRUMENTS:
        var instrument_id: String = instrument["id"]
        var mute := Button.new()
        mute.text = instrument["name"].get_slice(" ", 0).left(5)
        mute.tooltip_text = "Mute %s in this row" % instrument["name"]
        mute.toggle_mode = true
        mute.focus_mode = Control.FOCUS_NONE
        mute.button_pressed = row["mutes"].has(instrument_id)
        _style_button(mute, Color("4a4440"), Color("d9452b"), Color("1c1917"))
        mute.toggled.connect(func(is_muted: bool) -> void:
            if is_muted:
                row["mutes"].append(instrument_id)
            else:
                row["mutes"].erase(instrument_id))
        line.add_child(mute)

    for action: Array in [["↑", -1], ["↓", 1], ["✕", 0]]:
        var button := Button.new()
        button.text = action[0]
        button.focus_mode = Control.FOCUS_NONE
        button.pressed.connect(_change_song_row.bind(index, action[1]))
        line.add_child(button)
    return line


## Moves a row up (-1) or down (1), or deletes it (0).
func _change_song_row(index: int, move: int) -> void:
    var row: Dictionary = _song[index]
    _song.remove_at(index)
    if move != 0:
        _song.insert(clampi(index + move, 0, _song.size()), row)
    if _song.is_empty() and _song_mode:
        _set_song_mode(false)
        _song_mode_button.set_pressed_no_signal(false)
    _song_row = mini(_song_row, maxi(0, _song.size() - 1))
    _refresh_song_editor.call_deferred()


## Adds the pattern-mode and song buttons, which are made here rather than in
## the scene because they share the key-badge look.
func _build_bank_controls() -> void:
    var step_header := _clear_button.get_parent()
    _step_label = step_header.get_child(0)
    _pattern_mode_button = Button.new()
    _pattern_mode_button.text = "Patterns"
    _pattern_mode_button.toggle_mode = true
    _pattern_mode_button.focus_mode = Control.FOCUS_NONE
    _pattern_mode_button.custom_minimum_size = Vector2(124, 32)
    _pattern_mode_button.toggled.connect(_set_pattern_mode)
    step_header.add_child(_pattern_mode_button)
    step_header.move_child(_pattern_mode_button, 1)
    _add_key_badge(_pattern_mode_button, "P")
    _copy_button = _make_header_button(step_header, "Copy", _copy_pattern)
    _paste_button = _make_header_button(step_header, "Paste", _paste_pattern)

    var storage_row := _delete_button.get_parent()
    var gap := Control.new()
    gap.custom_minimum_size.x = 30
    storage_row.add_child(gap)
    _song_mode_button = Button.new()
    _song_mode_button.text = "Song"
    _song_mode_button.toggle_mode = true
    _song_mode_button.focus_mode = Control.FOCUS_NONE
    _song_mode_button.custom_minimum_size = Vector2(90, 38)
    _song_mode_button.toggled.connect(_set_song_mode)
    storage_row.add_child(_song_mode_button)
    _make_header_button(storage_row, "Edit Song", _open_song_editor)
    _build_song_editor()
    _set_pattern_mode(false)


func _make_header_button(parent: Node, text: String, action: Callable) -> Button:
    var button := Button.new()
    button.text = text
    button.focus_mode = Control.FOCUS_NONE
    button.custom_minimum_size = Vector2(90, 32)
    button.pressed.connect(action)
    parent.add_child(button)
    return button


# --- Playback ----------------------------------------------------------------


func _toggle_playback() -> void:
    if _engine.is_playing:
        _engine.stop()
        _record_button.button_pressed = false
    else:
        if _song_mode:
            _song_row = 0
            _enter_song_row(true)
            _update_song_display()
        _engine.start()
    _play_button.text = "Stop" if _engine.is_playing else "Start"
    _pop(_play_button, 1.2)


func _on_tempo_changed(value: float) -> void:
    _engine.tempo = value
    _tempo_value.text = "%d BPM" % int(value)


## Sliders already react to mouse wheels; this adds two-finger trackpad
## scrolling (a pan gesture on macOS), one slider step per notch.
func _on_slider_pan(event: InputEvent, slider: HSlider) -> void:
    var pan := event as InputEventPanGesture
    if pan == null:
        return
    var remainder: float = slider.get_meta("scroll_remainder", 0.0) - pan.delta.y
    var notches := int(remainder)
    slider.set_meta("scroll_remainder", remainder - notches)
    slider.value += notches * slider.step
    slider.accept_event()


## 50% is straight time; higher shuffles the off-beats late, lower pushes
## them early. The slider allows 20% to 80%.
func _on_swing_changed(value: float) -> void:
    _engine.swing = value
    _swing_value.text = "%d%%" % roundi(value * 100.0)


# --- Showing the pattern -----------------------------------------------------


func _refresh_steps() -> void:
    if _pattern_mode:
        _refresh_pattern_grid()
        return
    _step_label.text = "STEPS"
    var row := _selected_row()
    for step in STEP_COUNT:
        var state: int = row[step]
        var button := _step_buttons[step]
        button.set_pressed_no_signal(state == Step.HIT or state == Step.TIE)
        button.modulate = Color(1, 1, 1, 0.55) if state == Step.TIE else Color.WHITE
        if state == Step.TIE:
            button.text = "—"
        elif state == Step.REST:
            button.text = "×"
        else:
            button.text = str(step + 1)

        if step == _playhead_step:
            _step_leds[step].color = LED_PLAYHEAD
        elif state == Step.HIT:
            _step_leds[step].color = LED_ON
        else:
            _step_leds[step].color = LED_OFF
        _step_cursors[step].self_modulate.a = 1.0 if _step_input_enabled and step == _cursor_step else 0.0
        var has_locks: bool = _selected_instrument != ACCENT_ID and _locks[_selected_instrument].has(step)
        _lock_marks[step].visible = has_locks
        if _lock_steps.has(step):
            button.modulate = Color(1.35, 1.35, 1.35)


## Shows each drum's key, plus a dot when it has at least one hit.
## Shows a dot when the pad has hits, and M or S when it's muted or soloed.
## Drums that won't sound from the pattern are dimmed.
func _refresh_instrument_labels() -> void:
    for instrument in INSTRUMENTS:
        var instrument_id: String = instrument["id"]
        var tags := ""
        if _pattern[instrument_id].has(Step.HIT):
            tags += " ●"
        if _engine.soloed.has(instrument_id):
            tags += " S"
        elif _engine.muted.has(instrument_id):
            tags += " M"
        var button: Button = _instrument_buttons[instrument_id]
        button.text = instrument["name"] + tags
        button.modulate.a = 1.0 if _engine.is_audible(instrument_id) else 0.4
    _instrument_buttons[ACCENT_ID].text = "Accent" + (" ●" if _accents.has(Step.HIT) else "")


func _set_status(message: String) -> void:
    _oled.show_message(message)


# --- Animation ---------------------------------------------------------------


## A step just reached the speakers: squash its LED if the row on screen has a
## hit there, light it up, and pop the pad of every drum that plays.
func _on_step_heard(step: int) -> void:
    _step_glow[step] = 1.0
    if _selected_row()[step] == Step.HIT:
        _pop(_step_leds[step], 13.0, "squash")
    for instrument in INSTRUMENTS:
        if _pattern[instrument["id"]][step] == Step.HIT:
            _pop(_instrument_buttons[instrument["id"]], 1.1)
    if _accents[step] == Step.HIT:
        _pop(_instrument_buttons[ACCENT_ID], 1.1)


## Kicks a control's spring. "pop" grows it evenly; "squash" stretches it
## tall and thin, then wobbles back through short and wide.
func _pop(control: Control, strength: float, kind: String = "pop") -> void:
    var state: Array = _springs.get(control, [0.0, 0.0, kind])
    state[1] += strength
    _springs[control] = state


func _animate(delta: float) -> void:
    var settled: Array[Control] = []
    for control: Control in _springs:
        var state: Array = _springs[control]
        var remaining := delta
        while remaining > 0.0:
            var slice := minf(remaining, SPRING_SLICE)
            state[1] += (-SPRING_STIFFNESS * state[0] - SPRING_DAMPING * state[1]) * slice
            state[0] += state[1] * slice
            remaining -= slice
        var offset: float = state[0]
        control.pivot_offset = control.size * 0.5
        if state[2] == "squash":
            control.scale = Vector2(1.0 - offset * 0.5, 1.0 + offset)
        else:
            control.scale = Vector2.ONE * (1.0 + offset * 0.6)
        if absf(offset) < 0.0005 and absf(state[1]) < 0.01:
            control.scale = Vector2.ONE
            settled.append(control)
    for control in settled:
        _springs.erase(control)

    # The playhead leaves a short glow behind on each step.
    for step in STEP_COUNT:
        _step_glow[step] = maxf(0.0, _step_glow[step] - delta * GLOW_FADE * _step_glow[step] - delta * 0.2)
        var glow := _step_glow[step]
        _step_buttons[step].self_modulate = Color(1.0 + glow * 0.45, 1.0 + glow * 0.4, 1.0 + glow * 0.3)

    # Record blinks while it's on.
    var blink := 0.55 + 0.45 * cos(_time * TAU * 1.5) if _is_recording else 1.0
    _record_button.self_modulate.a = blink


## Shows an OK/Cancel box; `action` runs only if the player clicks OK.
func _ask_confirmation(question: String, action: Callable) -> void:
    _on_confirmed = action
    _confirm_dialog.dialog_text = question
    _confirm_dialog.popup_centered()


# --- Window zoom -------------------------------------------------------------


func _build_zoom_options() -> void:
    for zoom: float in ZOOM_LEVELS:
        _zoom_option.add_item("%d%%" % int(zoom * 100))
    var config := ConfigFile.new()
    config.load(SETTINGS_PATH)  # Missing file is fine: defaults are used.
    var zoom_index: int = clampi(config.get_value("view", "zoom_index", 1), 0, ZOOM_LEVELS.size() - 1)
    _zoom_option.select(zoom_index)
    if Engine.is_embedded_in_editor():
        # The editor's Game tab controls the size while embedded.
        _zoom_option.disabled = true
        _zoom_option.tooltip_text = "Zoom works when the game runs in its own window."
    else:
        _apply_zoom(ZOOM_LEVELS[zoom_index])


func _on_zoom_selected(index: int) -> void:
    _apply_zoom(ZOOM_LEVELS[index])
    var config := ConfigFile.new()
    config.load(SETTINGS_PATH)
    config.set_value("view", "zoom_index", index)
    config.save(SETTINGS_PATH)


## Sizes the window to `zoom` times its normal size. Godot measures windows in
## pixels, so the screen's scale (2 on Retina screens) is included. The
## "canvas_items" stretch mode then scales everything inside to fit, which is
## also what happens when you drag the window's edges.
func _apply_zoom(zoom: float) -> void:
    var window := get_window()
    if window.mode != Window.MODE_WINDOWED:
        return
    var screen := window.current_screen
    var screen_scale := DisplayServer.screen_get_scale(screen)
    var wanted := BASE_WINDOW_SIZE * zoom * screen_scale
    var room := Vector2(DisplayServer.screen_get_usable_rect(screen).size) * 0.95
    var fit := minf(1.0, minf(room.x / wanted.x, room.y / wanted.y))
    window.min_size = Vector2i(BASE_WINDOW_SIZE * 0.5 * screen_scale)
    window.size = Vector2i(wanted * fit)
    window.move_to_center()


# --- Saving and loading ------------------------------------------------------


func _save_pattern() -> void:
    var pattern_name := PatternStore.sanitize_name(_pattern_name_edit.text)
    if pattern_name.is_empty():
        _set_status("Type a pattern name first (letters, numbers, spaces, - or _).")
        return
    var replaced := PatternStore.exists(pattern_name)
    # A project: every pattern slot plus the song.
    _bank_slots[_current_slot] = _pattern_snapshot()
    var data := {
        "tempo": _tempo_slider.value,
        "master": _master_knob.value,
        "current": _current_slot,
        "patterns": _bank_slots,
        "song": _song,
    }
    var error := PatternStore.save_pattern(pattern_name, data)
    if error != OK:
        _set_status("Could not save \"%s\": %s" % [pattern_name, error_string(error)])
        return
    _pattern_name_edit.text = pattern_name
    _oled.home["pattern"] = pattern_name
    _refresh_pattern_list(pattern_name)
    _set_status(("Updated \"%s\"." if replaced else "Saved \"%s\".") % pattern_name)


func _load_selected_pattern() -> void:
    var pattern_name := _pattern_list.get_item_text(_pattern_list.selected)
    var knob_ids := {}
    for instrument in INSTRUMENTS:
        knob_ids[instrument["id"]] = DrumSynth.knob_ids(instrument["id"])
    var data := PatternStore.load_pattern(pattern_name, knob_ids, STEP_COUNT)
    if data.is_empty():
        _set_status("Could not read \"%s\"." % pattern_name)
        return

    if data.has("patterns"):
        # A whole project replaces every slot and the song.
        if _song_mode:
            _set_song_mode(false)
            _song_mode_button.set_pressed_no_signal(false)
        _queued_slot = -1
        _bank_slots.assign(data["patterns"])
        _song.assign(data["song"])
        _current_slot = data["current"]
        var current: Dictionary = _bank_slots[_current_slot]
        _apply_pattern_data(current if not current.is_empty() else _empty_pattern_with_current_kit(), true)
        _oled.home["slot"] = _slot_name(_current_slot)
        _set_status("Loaded project \"%s\"." % pattern_name)
    else:
        # A file from before banks: it goes into the current slot.
        _apply_pattern_data(data, true)
        _set_status("Loaded \"%s\" into %s." % [pattern_name, _slot_name(_current_slot)])
    _tempo_slider.value = data["tempo"]
    _master_knob.set_value_no_signal(data["master"])
    _engine.master_gain = data["master"]
    _pattern_name_edit.text = pattern_name
    _oled.home["pattern"] = pattern_name


func _ask_delete_pattern() -> void:
    var pattern_name := _pattern_list.get_item_text(_pattern_list.selected)
    _ask_confirmation("Delete the saved pattern \"%s\"? This can't be undone." % pattern_name,
        _delete_pattern.bind(pattern_name))


func _delete_pattern(pattern_name: String) -> void:
    var error := PatternStore.delete_pattern(pattern_name)
    if error != OK:
        _set_status("Could not delete \"%s\": %s" % [pattern_name, error_string(error)])
        return
    _refresh_pattern_list()
    _set_status("Deleted \"%s\". The pattern on screen is unchanged." % pattern_name)


func _refresh_pattern_list(select_name: String = "") -> void:
    _pattern_list.clear()
    var names := PatternStore.list_names()
    for pattern_name in names:
        _pattern_list.add_item(pattern_name)
    if names.is_empty():
        _pattern_list.add_item("(no saved patterns)")
        _pattern_list.set_item_disabled(0, true)
        _pattern_list.select(0)
    elif select_name != "":
        _pattern_list.select(names.find(select_name))
    _load_button.disabled = names.is_empty()
    _delete_button.disabled = names.is_empty()
