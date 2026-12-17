extends Control
## A small screen in the header, styled like the OLED displays on hardware
## grooveboxes. It has three kinds of pages:
## - Home: pattern name, tempo, selected pad, and a 16-step position bar.
## - Parameter: the knob being turned, its value, and a picture of it. Reverb
##   Decay shows a dotted tunnel that stretches with the decay; Delay shows a
##   trail of echo dots spaced by the delay time and fading with the feedback.
##   Other knobs show a level bar.
## - Message: a short note, such as "Saved".
## Parameter and message pages fade back to Home after a moment.

const BACKGROUND := Color("0b0d0e")
const BEZEL := Color("2a2623")
const INK := Color("d6f4ff")
const DIM_INK := Color(0.84, 0.96, 1.0, 0.35)
const ACCENT_INK := Color("ff6a4d")
const PARAMETER_SECONDS := 1.6
const MESSAGE_SECONDS := 4.0
## How fast pages fade in and out (per second).
const FADE_SPEED := 9.0

enum Page { HOME, PARAMETER, MESSAGE }

## Filled in by the sequencer every frame for the Home page.
## "slot" is the pattern slot (A01..D16); "song" is the song position line,
## shown instead of the pad name while song mode plays ("" when off).
var home := {"pattern": "", "slot": "A01", "song": "", "tempo": 120.0, "pad": "", "step": -1,
    "playing": false, "recording": false}
## Live values the pictures read.
var reverb_decay := 0.5
var reverb_color := 0.0
## Delay time as 0..1 across the Time knob's range, and feedback 0..1.1.
var delay_time := 0.5
var delay_feedback := 0.4
## While steps are selected for parameter locks, a banner such as
## "LOCK STEP 5" stays on screen, so it's clear knobs will lock. "" hides it.
var lock_text := ""

var _page := Page.HOME
var _title := ""
var _value_text := ""
var _amount := 0.0
var _graphic := ""
var _detail := ""
var _message := ""
var _seconds_left := 0.0
## 0 = Home fully shown, 1 = the other page fully shown.
var _blend := 0.0
var _time := 0.0


func _init() -> void:
    custom_minimum_size = Vector2(380, 86)
    mouse_filter = Control.MOUSE_FILTER_IGNORE


## Shows a knob's page. `graphic` is "decay", "delay" or "" (a level bar).
## `detail` replaces the picture with a second line of big text (Tune uses it
## for the pitch).
func show_parameter(title: String, value_text: String, amount: float, graphic: String = "", detail: String = "") -> void:
    _detail = detail
    _page = Page.PARAMETER
    _title = title
    _value_text = value_text
    _amount = clampf(amount, 0.0, 1.0)
    _graphic = graphic
    _seconds_left = PARAMETER_SECONDS


func show_message(text: String) -> void:
    _page = Page.MESSAGE
    _message = text
    _seconds_left = MESSAGE_SECONDS


func _process(delta: float) -> void:
    _time += delta
    _seconds_left -= delta
    var showing_other := _page != Page.HOME and _seconds_left > 0.0
    _blend = move_toward(_blend, 1.0 if showing_other else 0.0, FADE_SPEED * delta)
    if _blend == 0.0:
        _page = Page.HOME
    queue_redraw()


func _draw() -> void:
    var bezel := StyleBoxFlat.new()
    bezel.bg_color = BACKGROUND
    bezel.border_color = BEZEL
    bezel.set_border_width_all(3)
    bezel.set_corner_radius_all(8)
    draw_style_box(bezel, Rect2(Vector2.ZERO, size))
    var screen := Rect2(Vector2(14, 8), size - Vector2(28, 16))
    _draw_home(screen, 1.0 - _blend)
    if _page == Page.PARAMETER:
        _draw_parameter(screen, _blend)
    elif _page == Page.MESSAGE:
        _draw_message(screen, _blend)
    if lock_text != "":
        _draw_lock_banner(screen)


## A filled "pill" in the top-right corner with dark text, like an inverted
## OLED label. It pulses gently so it reads as a mode, not a value.
func _draw_lock_banner(screen: Rect2) -> void:
    var font := get_theme_default_font()
    var text_size := font.get_string_size(lock_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
    var pill := Rect2(Vector2(screen.end.x - text_size.x - 14, screen.position.y - 2), Vector2(text_size.x + 14, 18))
    var glow := 0.75 + 0.25 * sin(_time * 5.0)
    var style := StyleBoxFlat.new()
    style.bg_color = Color(INK, glow)
    style.set_corner_radius_all(9)
    draw_style_box(style, pill)
    draw_string(font, pill.position + Vector2(7, 13), lock_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, BACKGROUND)


func _draw_home(screen: Rect2, alpha: float) -> void:
    if alpha <= 0.0:
        return
    var font := get_theme_default_font()
    var top := screen.position
    var pattern_name: String = "%s  %s" % [home["slot"], home["pattern"] if home["pattern"] != "" else "untitled"]
    draw_string(font, top + Vector2(0, 16), pattern_name.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, screen.size.x * 0.6, 15, _ink(INK, alpha))
    var tempo_text := "%d BPM" % roundi(home["tempo"]) if lock_text == "" else ""
    draw_string(font, top + Vector2(0, 16), tempo_text, HORIZONTAL_ALIGNMENT_RIGHT, screen.size.x, 15, _ink(INK, alpha))
    var state := "REC" if home["recording"] else ("PLAY" if home["playing"] else "STOP")
    var state_color := ACCENT_INK if home["recording"] else INK
    if home["recording"] and fmod(_time, 0.8) > 0.4:
        state_color = _ink(state_color, 0.3)
    draw_string(font, top + Vector2(0, 38), state, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, _ink(state_color, alpha))
    var second_line: String = home["song"] if home["song"] != "" else String(home["pad"]).to_upper()
    draw_string(font, top + Vector2(56, 38), second_line, HORIZONTAL_ALIGNMENT_LEFT, screen.size.x - 56, 13, _ink(DIM_INK, alpha))

    # Sixteen little cells; the current one is filled, beats are taller.
    var cell_width := screen.size.x / 16.0
    for step in 16:
        var height := 10.0 if step % 4 == 0 else 6.0
        var cell := Rect2(top + Vector2(step * cell_width + 1, screen.size.y - height), Vector2(cell_width - 3, height))
        if step == home["step"]:
            draw_rect(cell, _ink(INK, alpha))
        else:
            draw_rect(cell, _ink(DIM_INK, alpha), false, 1.0)


func _draw_parameter(screen: Rect2, alpha: float) -> void:
    var font := get_theme_default_font()
    var top := screen.position
    # Text on the left, picture on the right.
    var text_width := screen.size.x * 0.42
    draw_string(font, top + Vector2(0, 16), _title.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, text_width, 13, _ink(DIM_INK, alpha))
    draw_string(font, top + Vector2(0, 50), _value_text, HORIZONTAL_ALIGNMENT_LEFT, text_width, 28, _ink(INK, alpha))
    # Leave room for the lock banner at the top while locking.
    var banner_room := 18.0 if lock_text != "" else 0.0
    var picture := Rect2(top + Vector2(text_width + 10, banner_room), Vector2(screen.size.x - text_width - 10, screen.size.y - banner_room))
    if _detail != "":
        draw_string(font, picture.position + Vector2(0, 50), _detail, HORIZONTAL_ALIGNMENT_LEFT, picture.size.x, 24, _ink(INK, alpha))
    elif _graphic == "decay":
        _draw_tunnel(picture, alpha)
    elif _graphic == "delay":
        _draw_echo_trail(picture, alpha)
    else:
        var bar := Rect2(picture.position + Vector2(0, picture.size.y * 0.5 - 6), Vector2(picture.size.x, 12))
        draw_rect(bar, _ink(DIM_INK, alpha), false, 1.0)
        draw_rect(Rect2(bar.position + Vector2(2, 2), Vector2((bar.size.x - 4) * _amount, bar.size.y - 4)), _ink(INK, alpha))


## Rings of dots that shrink into the distance, like looking down a tunnel.
## Longer decay = more rings and a longer tunnel. They drift slowly inward.
## Color tilts the brightness: darker reverb fades the far rings faster.
func _draw_tunnel(area: Rect2, alpha: float) -> void:
    var ring_count := 3 + roundi(reverb_decay * 9.0)
    var near := area.position + Vector2(area.size.x * 0.22, area.size.y * 0.5)
    var far := area.position + Vector2(area.size.x * 0.92, area.size.y * 0.5)
    var drift := fmod(_time * 0.6, 1.0)
    var fade := lerpf(1.6, 0.6, (reverb_color + 1.0) * 0.5)
    for ring in ring_count:
        var depth := (ring + drift) / ring_count  # 0 near .. 1 far
        var center := near.lerp(far, pow(depth, 0.7))
        var radius := Vector2(area.size.y * 0.24, area.size.y * 0.46) * (1.0 - depth * 0.85)
        var dots := maxi(6, roundi(18.0 * (1.0 - depth * 0.6)))
        var brightness := pow(1.0 - depth, fade)
        for dot in dots:
            var angle := TAU * dot / dots
            var point := center + Vector2(cos(angle) * radius.x, sin(angle) * radius.y)
            draw_circle(point, maxf(0.8, 1.8 * (1.0 - depth)), _ink(INK, alpha * brightness))


## Echoes as a row of dots, left to right: the gap between dots follows the
## delay time, and feedback decides how many there are and how slowly they
## shrink. Above 100% they stop shrinking and start to glow.
func _draw_echo_trail(area: Rect2, alpha: float) -> void:
    var start := area.position + Vector2(8, area.size.y * 0.5)
    var direction := Vector2.RIGHT
    var gap := lerpf(7.0, 38.0, delay_time)
    var shrink := minf(delay_feedback, 1.0) * 0.85 + 0.1
    var count := 2 + roundi(minf(delay_feedback, 1.1) * 14.0)
    var radius := 6.0
    for echo in count:
        var point := start + direction * gap * echo
        if not area.grow(2.0).has_point(point):
            break
        # A ripple runs down the trail, like the repeats being played.
        var pulse := 0.5 + 0.5 * sin(_time * 6.0 - echo * 0.9)
        var glow := 1.0 + (delay_feedback - 1.0) * 4.0 * pulse if delay_feedback > 1.0 else 1.0
        draw_circle(point, radius * glow, _ink(INK, alpha * clampf(radius / 6.0 + 0.15, 0.2, 1.0)))
        radius = maxf(0.7, radius * shrink)


func _draw_message(screen: Rect2, alpha: float) -> void:
    var font := get_theme_default_font()
    draw_multiline_string(font, screen.position + Vector2(0, 18), _message, HORIZONTAL_ALIGNMENT_LEFT, screen.size.x, 14, 4, _ink(INK, alpha))


func _ink(color: Color, alpha: float) -> Color:
    return Color(color, color.a * alpha)
