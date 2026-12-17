extends VBoxContainer
## A round knob, like the ones on hardware synths and audio plugins, with its
## name and a value box underneath. Internally values run from 0.0 to 1.0; what
## the player sees are "units":
## - by default 0-100%,
## - or any other range (for example -100..+100 for a bipolar knob, or 0-110%),
## - or a list of named detents (`labels`), such as note lengths.
##
## On the dial: drag up or down (hold Option for fine control), or double-click
## to reset. Scrolling (mouse wheel or two fingers on a trackpad) and the Up /
## Down keys while hovering move 1 unit, 5 with Cmd held, 10 with Shift held.
## In the value box: type a value and press Enter, or use the same arrow keys.
## Escape leaves the box.

signal value_changed(value: float)

const START_ANGLE := deg_to_rad(135.0)
const SWEEP := deg_to_rad(270.0)
const DRAG_PIXELS_FOR_FULL_TURN := 160.0
## How quickly the drawn pointer catches up with the real value (per second).
const EASE_SPEED := 18.0
const KNOB_COLOR := Color("4a4440")
const TRACK_COLOR := Color("2c2825")
const ARC_COLOR := Color("e8892a")
const POINTER_COLOR := Color("ece3cf")
const LABEL_COLOR := Color("b3a99b")
const DETENT_COLOR := Color("6b625a")
const LOCKED_COLOR := Color("5cc8ff")

@export var label := "Knob":
    set(new_label):
        label = new_label
        _name_label.text = new_label
@export_range(0.0, 1.0) var default_value := 0.5
## Units shown at 0.0 and 1.0, and their suffix.
@export var unit_min := 0
@export var unit_max := 100
@export var unit_suffix := "%"
## Show a "+" on positive values (for bipolar knobs centred on 0).
@export var show_plus_sign := false
## Named detents. When set, the knob snaps to them and shows their names.
@export var labels: PackedStringArray = []
## A "dead" knob fills an empty slot: drawn dim, can't be turned or typed in.
@export var dead := false:
    set(is_dead):
        dead = is_dead
        _dial.mouse_default_cursor_shape = Control.CURSOR_ARROW if dead else Control.CURSOR_VSIZE
        _value_box.editable = not dead
        _value_box.focus_mode = Control.FOCUS_NONE if dead else Control.FOCUS_ALL
        modulate.a = 0.3 if dead else 1.0
        _show_value()
        _dial.queue_redraw()
## Drawn in blue when this value is a parameter lock for one step.
var locked := false
## Shown when several steps are selected for locking and their values differ:
## the knob can't be turned until fewer steps are selected.
var mixed := false:
    set(is_mixed):
        mixed = is_mixed
        dead = is_mixed
        modulate.a = 0.55 if is_mixed else modulate.a
## Diameter of the dial in pixels.
@export var dial_size := 68.0:
    set(new_size):
        dial_size = new_size
        _dial.custom_minimum_size = Vector2(maxf(86.0, new_size + 18.0), new_size)
        custom_minimum_size.x = _dial.custom_minimum_size.x

var value := 0.5:
    set(new_value):
        new_value = clampf(new_value, 0.0, 1.0)
        if not labels.is_empty():
            new_value = _value_for_units(_units_for_value(new_value))
        if is_equal_approx(new_value, value):
            return
        value = new_value
        _show_value()
        set_process(true)
        value_changed.emit(value)

var _dial := Control.new()
var _name_label := Label.new()
var _value_box := LineEdit.new()
## The value the pointer is drawn at; it eases toward `value`.
var _drawn_value := 0.5
## Trackpad scrolling arrives in small fractions; this collects them into notches.
var _scroll_remainder := 0.0
var _hovered := false
## Dragging a detent knob collects movement until it reaches the next detent.
var _drag_value := 0.0


func _init() -> void:
    custom_minimum_size = Vector2(86, 0)
    add_theme_constant_override("separation", 2)

    _dial.custom_minimum_size = Vector2(86, 68)
    _dial.mouse_default_cursor_shape = Control.CURSOR_VSIZE
    _dial.draw.connect(_draw_dial)
    _dial.gui_input.connect(_on_dial_input)
    mouse_entered.connect(func() -> void: _hovered = true)
    mouse_exited.connect(func() -> void: _hovered = false)
    add_child(_dial)

    _name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _name_label.add_theme_color_override("font_color", LABEL_COLOR)
    _name_label.add_theme_font_size_override("font_size", 13)
    _name_label.text = label
    add_child(_name_label)

    _value_box.alignment = HORIZONTAL_ALIGNMENT_CENTER
    _value_box.custom_minimum_size = Vector2(64, 26)
    _value_box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
    _value_box.add_theme_font_size_override("font_size", 13)
    _value_box.select_all_on_focus = true
    _value_box.text_submitted.connect(_on_value_typed)
    _value_box.focus_exited.connect(_show_value)
    _value_box.gui_input.connect(_on_value_box_input)
    add_child(_value_box)


func _ready() -> void:
    _drawn_value = value
    _show_value()


## Eases the pointer toward the value; stops itself once it arrives.
func _process(delta: float) -> void:
    _drawn_value = lerpf(_drawn_value, value, 1.0 - exp(-EASE_SPEED * delta))
    if absf(_drawn_value - value) < 0.0005:
        _drawn_value = value
        set_process(false)
    _dial.queue_redraw()


## Sets the value without emitting value_changed (used when loading).
func set_value_no_signal(new_value: float) -> void:
    set_block_signals(true)
    value = new_value
    set_block_signals(false)


## The value as the player sees it, such as "64%", "+20" or "1/8 D".
func value_text() -> String:
    if mixed:
        return "mixed"
    if dead:
        return "—"
    var units := _units()
    if not labels.is_empty():
        return labels[units]
    var sign := "+" if show_plus_sign and units > 0 else ""
    return "%s%d%s" % [sign, units, unit_suffix]


func _unit_count() -> int:
    return labels.size() - 1 if not labels.is_empty() else unit_max - unit_min


func _units_for_value(for_value: float) -> int:
    var low := 0 if not labels.is_empty() else unit_min
    return low + roundi(for_value * _unit_count())


func _value_for_units(units: int) -> float:
    var low := 0 if not labels.is_empty() else unit_min
    return clampf(float(units - low) / _unit_count(), 0.0, 1.0)


func _units() -> int:
    return _units_for_value(value)


func _step_units(amount: int) -> void:
    value = _value_for_units(_units() + amount)


func _show_value() -> void:
    if not _value_box.has_focus():
        _value_box.text = value_text()


func _on_dial_input(event: InputEvent) -> void:
    if dead:
        return
    var button := event as InputEventMouseButton
    if button and button.pressed:
        if button.double_click and button.button_index == MOUSE_BUTTON_LEFT:
            value = default_value
        elif button.button_index == MOUSE_BUTTON_LEFT:
            _drag_value = value
        elif button.button_index == MOUSE_BUTTON_WHEEL_UP:
            _step_units(_modifier_step(button))
        elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            _step_units(-_modifier_step(button))
        _dial.accept_event()
    # Mac trackpads and Magic Mice send two-finger scrolling as a pan gesture,
    # not as wheel clicks. Positive delta.y matches the wheel scrolling down.
    var pan := event as InputEventPanGesture
    if pan:
        _scroll_remainder -= pan.delta.y
        var notches := int(_scroll_remainder)
        if notches != 0:
            _scroll_remainder -= notches
            _step_units(notches * _modifier_step(pan))
        _dial.accept_event()
    var motion := event as InputEventMouseMotion
    if motion and motion.button_mask & MOUSE_BUTTON_MASK_LEFT:
        var sensitivity := 0.2 if motion.alt_pressed else 1.0
        _drag_value = clampf(_drag_value - motion.relative.y / DRAG_PIXELS_FOR_FULL_TURN * sensitivity, 0.0, 1.0)
        value = _drag_value
        _dial.accept_event()


## 1 unit, 5 with Cmd, 10 with Shift: the same everywhere on the knob.
func _modifier_step(event: InputEventWithModifiers) -> int:
    if event.shift_pressed:
        return 10
    if event.meta_pressed:
        return 5
    return 1


## Up / Down while the mouse is over the knob (and not typing anywhere).
func _input(event: InputEvent) -> void:
    var key := event as InputEventKey
    if not _hovered or dead or key == null or not key.pressed:
        return
    if key.keycode != KEY_UP and key.keycode != KEY_DOWN:
        return
    if get_viewport().gui_get_focus_owner() is LineEdit:
        return
    _step_units(_modifier_step(key) * (1 if key.keycode == KEY_UP else -1))
    get_viewport().set_input_as_handled()


func _on_value_box_input(event: InputEvent) -> void:
    var key := event as InputEventKey
    if key == null or not key.pressed:
        return
    if key.keycode == KEY_UP or key.keycode == KEY_DOWN:
        var amount := _modifier_step(key)
        _step_units(amount if key.keycode == KEY_UP else -amount)
        _value_box.text = value_text()
        _value_box.caret_column = _value_box.text.length()
        _value_box.accept_event()
    elif key.keycode == KEY_ESCAPE:
        _value_box.release_focus()
        _value_box.accept_event()


## Accepts a number ("64", "64%", "-20") or, for detent knobs, a detent's name
## ("1/8 D", "1/8d"). Anything else just restores the old value.
func _on_value_typed(text: String) -> void:
    if not labels.is_empty():
        var wanted := text.replace(" ", "").to_lower()
        for index in labels.size():
            if labels[index].replace(" ", "").to_lower() == wanted:
                value = _value_for_units(index)
    else:
        var cleaned := text.replace(unit_suffix, "").replace("+", "").strip_edges()
        if cleaned.is_valid_float():
            value = _value_for_units(roundi(cleaned.to_float()))
    _value_box.release_focus()
    _show_value()


func _draw_dial() -> void:
    var radius := minf(_dial.size.x, _dial.size.y) * 0.5 - 4.0
    var center := _dial.size * 0.5
    var line_width := maxf(4.0, radius * 0.12)
    # A bipolar knob's arc grows from the top centre instead of the far left.
    var arc_from := START_ANGLE + SWEEP * (0.5 if show_plus_sign else 0.0)
    var value_angle := START_ANGLE + SWEEP * _drawn_value
    _dial.draw_arc(center, radius, START_ANGLE, START_ANGLE + SWEEP, 64, TRACK_COLOR, line_width, true)
    if not labels.is_empty():
        for index in labels.size():
            var angle := START_ANGLE + SWEEP * index / (labels.size() - 1)
            var direction := Vector2.from_angle(angle)
            _dial.draw_line(center + direction * (radius + 2.0), center + direction * (radius + 6.0), DETENT_COLOR, 2.0, true)
    if not dead:
        var arc_color := LOCKED_COLOR if locked else ARC_COLOR
        _dial.draw_arc(center, radius, minf(arc_from, value_angle), maxf(arc_from, value_angle), 64, arc_color, line_width, true)
    _dial.draw_circle(center, radius - line_width - 3.0, KNOB_COLOR)
    if dead:
        return
    var pointer_end := center + Vector2.from_angle(value_angle) * (radius - line_width - 6.0)
    _dial.draw_line(center, pointer_end, POINTER_COLOR, maxf(3.0, line_width * 0.7), true)
