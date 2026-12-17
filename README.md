# Step Sixteen

A 16-step drum machine made in [Godot 4.8](https://godotengine.org). Every drum sound is synthesized live, with no samples. You can shape each drum with knobs, add reverb and delay, and play or program patterns from the keyboard.

![Step Sixteen](docs/screenshot.png)

Step Sixteen is an original design inspired by classic step-sequencer drum machines. It uses no trademarks, artwork or sampled audio from any commercial product.

## Features

- **Eight synthesized drums:** kick, snare, low tom, high tom, rimshot, clap, closed hat and open hat. Each one has its own knobs, such as Tune, Decay and Snappy, the kick's Drive and pitch Sweep, and the toms' Bend and stick Attack. Turning Tune shows the pitch in Hz and the nearest note.
- **Eight fixed knob slots on three pages (Sound, FX, Sends):** every slot keeps its place and meaning for every drum. A slot a drum doesn't use shows a dimmed "dead" knob.
- **Per-pad FX:** each drum can use Ring Mod or FM, with two knobs.
- **Effects:**
  - Each drum has its own Reverb and Delay send.
  - The reverb has Decay and a bipolar Color control: below zero it gets darker, above zero brighter.
  - The tape-style delay has 18 tempo-synced Time settings, from 1/64 triplets to dotted halves, including triplet and dotted values. Each repeat comes back darker, and changing the time glides smoothly.
  - Feedback goes up to 110% for runaway echoes. A soft clipper and a limiter on the master keep it at a safe level.
- **Parameter locks:** hold a step's key (or Option-click the step to latch it) and turn any drum knob or send. That value then plays on that step only. Locked steps show a blue mark, and locked knobs a blue ring. Let go of the key without turning anything and the step just toggles, as usual. Turning a step off clears its locks.
- **Accent row:** hits on accented steps play louder, by the Amount you set.
- **Swing** from 20% (pushed) to 80% (heavy shuffle). 50% is straight.
- **Choke:** the closed hat cuts off the open hat.
- **Step input** with rests and ties: a tie lets a sound ring on, and a rest cuts it off.
- **Live recording:** taps snap to the nearest step, and an optional metronome gives you a click.
- **OLED-style display** that shows the knob you are turning. Reverb Decay draws a dotted tunnel, and the delay draws a trail of echo dots.
- **Animations:** step lights squash and stretch, pads pop, the playhead glows, and Record blinks. They run at your screen's refresh rate, up to 240 Hz.
- **Saving:** save, load and delete patterns. Each pattern keeps its steps, sounds, sends and effect settings.
- **Zoom** from 75% to 200%. The window can also be resized freely.

## Patterns and songs

There are 4 banks (A-D) of 16 patterns, and each pattern keeps its own kit. Press P and click a step button (or press its key) to pick a pattern; while playing, the switch waits for the end of the loop. Click Edit Song to build a song from rows of pattern, repeat count and muted drums, then turn on Song and press Start. Save and Load store the whole project.

## Keyboard shortcuts

Press **?** (Shift + /) in the app to see this list.

| Keys | What they do |
| --- | --- |
| Space | Start / stop |
| Z | Record on / off |
| X | Step input on / off |
| C | Metronome on / off |
| A S D F G H J K | Play a drum and select it |
| L | Select the accent row |
| Shift + pad key | Select a pad without playing it |
| P | Pattern mode: step buttons pick patterns, Shift + 1-4 picks bank A-D |
| Cmd + C / Cmd + V | Copy / paste a pattern (pattern mode) |
| Cmd + pad key | Mute / unmute that drum |
| Ctrl + pad key | Solo / unsolo that drum |
| 1-8, Q-I | Toggle steps 1-16 of the selected drum |
| ' | Rest (step input) |
| ; | Tie (step input) |
| Left / Right | Move the cursor (step input) |
| Option + pad key | Add a hit without moving the cursor (step input) |
| [ and ] | Previous / next knob page |
| Hold step key + turn knob | Lock that knob's value to the step |
| Option + click steps | Select several steps to lock together (Esc clears) |
| ? / Esc | Show / close the shortcut list |

Knobs:
- Drag up or down to turn a knob. Hold Option for fine control.
- Scroll, or press Up / Down while hovering, to move one step (Cmd: 5, Shift: 10).
- Double-click a knob to reset it.
- Click a knob's value to type a number. In that box, Up and Down move it by 1, Cmd + arrow by 5, and Shift + arrow by 10.

## Running it

1. Install [Godot 4.8](https://godotengine.org/download). The standard build is enough; you don't need the .NET one.
2. Open Godot, click **Import**, and choose this folder's `project.godot`.
3. Press **F5**, or click the ▶ button at the top right.

## Building a macOS app

The project includes a macOS export preset (universal, ad-hoc signed, not notarized).

1. In Godot, go to **Editor → Manage Export Templates** and download the templates for 4.8. You only need to do this once.
2. Go to **Project → Export**, choose **macOS** and click **Export Project**. Or use the command line:

   ```bash
   /Applications/Godot_4.8.app/Contents/MacOS/Godot --headless --path . --export-release "macOS" "builds/Step Sixteen.app"
   ```

The app is written to `builds/`, which git ignores. Because it is ad-hoc signed, another Mac may ask you to right-click it and choose **Open** the first time.

## Saved patterns

Patterns are saved as JSON files in
`~/Library/Application Support/Godot/app_userdata/Step Sixteen/patterns/`. The format is documented at the top of `scripts/pattern-store.gd`. Patterns saved by older versions still load.

## Project layout

| Path | What it does |
| --- | --- |
| `scenes/sequencer.tscn` | The main screen's layout |
| `scripts/sequencer.gd` | The UI, the pattern, keyboard input, animations and saving |
| `scripts/drum-engine.gd` | Mixes the sounds and keeps time, counted in audio samples so the timing stays sample-accurate. Also sets up the reverb bus and limiter |
| `scripts/drum-synth.gd` | Synthesizes each drum and its FX from the knob settings |
| `scripts/tape-delay.gd` | The tempo-synced delay |
| `scripts/knob.gd` | The knob control |
| `scripts/oled.gd` | The OLED-style display |
| `scripts/pattern-store.gd` | Saving and loading patterns |

## Changelog

[CHANGELOG.md](CHANGELOG.md) is generated with [changie](https://changie.dev):

```bash
changie new          # describe one change (pick a kind: Added, Fixed, ...)
changie batch auto   # gather the unreleased changes into the next version
changie merge        # rebuild CHANGELOG.md
```
