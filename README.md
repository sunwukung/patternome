# patternome

Patternflow for norns

A norns mod that connects a Patternflow LED synthesizer to whatever script you're running, over Wi-Fi.

> Photosensitivity warning: Patternflow shows rapidly changing light, and following notes or beats can make it flash in time with the music. This may trigger seizures in people with photosensitive epilepsy.

It has three modes, and you switch between them from the mod's menu:

- **Visuals:** the pattern moves with your music. Each of the four knobs can follow something, such as notes, loudness, the beat or a filter cutoff. It can also play a parameter of the script when you turn it.
- **Arc:** Patternflow becomes a four-ring, arc-style controller for norns scripts that support one. See [Arc mode](#arc-mode).
- **Spectrum:** Patternflow shows the frequencies in whatever norns is playing. See [Spectrum mode](#spectrum-mode).

In visuals mode, turn a knob and it stops following for five seconds, then the music takes over again. Settings are saved separately for each script.

## What you need

- A norns with Python 3. To check, run `python3 --version` over SSH to the Norn.
- A Patternflow running the Audio edition firmware, from [patternflow.work/editions](https://patternflow.work/editions). The default edition doesn't include OSC or audio-react, and this mod uses both.
- Both devices on the same local network. Patternflow only supports 2.4 GHz Wi-Fi.

You don't need a microphone on the Patternflow to use this mod.

## Install

### Prepare the Patternflow

- Hold knob 2 for about a second to open the NETWORK screen.
- Make sure OSC is on. Turn knob 2 to switch it.
- Hold knob 2 again to leave.

### Install the mod on norns

In maiden, type this into the matron REPL, using this repository's address:

`;install https://github.com/YOUR-NAME/patternome`

Or clone it over SSH:

```bash
ssh we@norns.local
cd ~/dust/code
git clone https://github.com/YOUR-NAME/patternome
```

### Activate mod

- On norns, go to SYSTEM > MODS.
- Highlight the mod with E2 and turn E3 right. A + appears beside it.
- Choose SYSTEM > RESTART.
- Return to SYSTEM > MODS. A dot to the left of the name means the mod is loaded.

### Connect Norn to Patternflow

- Load any script. The mod only looks for Patternflow while one is running.
- In SYSTEM > MODS, highlight the mod and press K3 to open it.
- The first time, `status` says `searching...` while it looks for your Patternflow, then `following` or `connected`. If it says anything else, highlight `status` and press K3.
- If `status` says `AUD is off, K3`, press K3 to switch it on.

> If the search doesn't find it, highlight `ip`, press K3 and type the address shown on the Patternflow's NETWORK screen.

AUD has to be on even without a microphone, because it also controls whether Patternflow accepts knob positions over the network.

## Quick start

> This example uses the Norn [awake](https://norns.community/awake/) script, but any script that makes sound will do.

- Load the script first, because settings belong to the script that's running.
- Choose any pattern on the Patternflow and play something. The pattern should start to move.
- Open SYSTEM > MODS and then the mod. `status` should say `following`.
- Highlight `knob 1` and press K3.
- Highlight `plays`, press K3, pick `cutoff` and press K3 again.

Now turn knob 1 on the Patternflow to play the cutoff by hand.

In a script you haven't set up yet, the knobs follow:

1. `note pitch`
2. `level out`
3. `bar sweep`
4. nothing

For something livelier, set a knob to follow `note hit`, which flicks on every note. It isn't on to begin with because it can make the pattern flash.

Every pattern uses its knobs differently. If one looks dull, try another pattern or swap the knobs round.

## Guide

### Controls

| Control | Main page | Knob page | Picking from a list |
| --- | --- | --- | --- |
| E2 | select a row | select a row | move by 1 |
| E3 | change `speed` or `arc speed` | change `amount` or `smooth` | move by 10 |
| K3 | open or act | open the list | choose |
| K2 | leave | back | cancel |

### Main page

Only the rows for the current mode are shown.

| Row | Mode | What it does |
| --- | --- | --- |
| `status` | all | What's happening, and what to do next. K3 does it. |
| `mode` | all | `visuals`, `arc` or `spectrum`. K3 moves to the next one, and changes the pattern to match. |
| `knob 1`–`4` | all | What each knob plays, and in visuals mode what it follows. K3 opens it. Hidden in arc mode while the script is using the arc. |
| `speed` | all | How far each click moves continuous parameters such as cutoff, from x1 to x10. Hidden along with the knobs. |
| `arc speed` | arc | How far each click turns an arc ring, from 1 to 64. 43 matches a real turn. |
| `ip` | all | Patternflow's address. K3 types it by hand. |

### Status messages

| `status` | What it means |
| --- | --- |
| `following` | Visuals mode: the music is moving at least one knob |
| `connected` | Visuals mode: connected, but no knob is following anything |
| `played by script` | Arc mode: the script is using the arc |
| `showing params` | Arc mode: the script doesn't use an arc, so the rings show what each knob plays |
| `listening` | Spectrum mode: the analyser is running |
| `searching...`, `switching...`, `AUD on...`, `starting...`, `building...` | Busy. Wait a few seconds. |
| `no script` | Load a script first |

For anything else, see [Troubleshooting](#troubleshooting).

### Knob page

| Row | What it does |
| --- | --- |
| `plays` | The parameter you control by turning this knob. The script's own come first, then norns' levels, reverb, compressor and clock. |
| `follows` | What moves this knob for you |
| `amount` | How far following moves the knob, either side of the middle. 100% is the whole range, 0% keeps it still, and below zero it moves the other way. |
| `smooth` | 0 is instant. Higher values glide, rising faster than they fall. |

The bar at the top shows the knob's position live. In arc and spectrum modes only `plays` is shown.

## Follow targets

| Source | Movement |
| --- | --- |
| `level out` | Loudness of norns' output |
| `level in` | Loudness of whatever is plugged into norns' inputs |
| `note pitch` | Higher notes push the knob further |
| `note hit` | A flick on every note |
| `beat` | A pulse on every beat of the norns clock |
| `bar sweep` | A slow rise and fall over four beats |
| `tempo` | The tempo itself, from 60 to 180 bpm. Still unless the tempo changes. |
| any script parameter | Any number, option or control the script adds to the PARAMETERS menu. It moves when the parameter changes, for example when you edit it, or from an LFO or a MIDI controller. |
| reverb, compressor | norns' own effect settings, at the end of the list |

norns' `input`, `engine` and `output` levels aren't listed, because they're volume controls and not the sound. To follow the sound itself, use `level in` or `level out`.

Level and pitch adjust to the range they've covered recently, so quiet music and narrow melodies still move the visuals.

Using other instruments: plug audio into norns and follow `level in`, or send it MIDI and follow `note pitch` and `note hit`. MIDI channel 10 counts as drums, so it triggers hits but not pitch.

## Arc mode

![Arc mode: four rings in a row on the Patternflow, each with a small knob map below it, connected to a norns and a grid](assets/arc.png)

In arc mode, Patternflow behaves like a monome arc: norns scripts can read the four knobs and light the four 64-light rings. It needs no firmware beyond the Audio edition.

### Usage

- On norns, load a script that supports arc (e.g. [Cheat Codes 2](https://norns.community/cheat_codes_2/)).
- Open the mod's menu, highlight `mode` and press K3. The first time, this also installs the pattern on the Patternflow, which takes a few seconds.
- `status` should say `played by script`.

To go back to visuals, press K3 on `mode` until it says `visuals`. You can also choose patterns on the Patternflow itself: hold knob 4 for a second, turn it to the one you want, then hold it again. The mode follows whichever pattern is showing.

> To install the pattern by hand, open `http://` followed by your Patternflow's IP address and `/patterns`, and upload both `norns_arc` files from the `arc` folder.

> If the script doesn't respond, check that `patternflow arc` is on port 1 in SYSTEM > DEVICES > ARC.

With a script that doesn't use an arc, each ring shows the parameter its knob plays as a dial instead. Rings with nothing to play stay dark.

### Ring layout

Place the Patternflow with its long edge towards you and the knobs below the screen. The four rings are in a single row, left to right:

| | Ring 1 | Ring 2 | Ring 3 | Ring 4 |
| --- | --- | --- | --- | --- |
| **Turned by** | top left knob | top right knob | bottom left knob | bottom right knob |
| **Patternflow's number for it** | knob 4 | knob 2 | knob 3 | knob 1 |

The knobs are in a two-by-two block, so they don't line up with the rings. The small map under each ring shows the four knobs, with the one that turns it lit. Turning a knob also brightens its dot and lights the centre of its ring for a moment.

Pressing a knob sends an arc key press. Keep presses short, because holding a knob for a second opens Patternflow's own menus.

### Example: Cheat Codes 2

Rings 1 to 3 control banks A to C, and ring 4 chooses what they change: loop position, loop start, loop end, filter, level or pan. Play a pad in bank A, use ring 4 to choose the filter (the fourth light), then turn ring 1. If only two rings respond, set the arc size to 4 in the script's PARAMETERS menu. An arc speed of about 40 suits the filter and level.

### How it differs from a real arc

The knobs click, at 24 steps a turn, and the mod smooths each click into several smaller moves. Ring updates travel over Wi-Fi, so animations that change every light at once look slower.

### Changing the pattern

To change the pattern, edit `arc/norns_arc/pattern.cpp` and build it with `firmware/toolchain/build_module.py` from the Patternflow repository.

## Spectrum mode

![Spectrum mode: coloured frequency bars on the Patternflow, connected to a norns and a grid](assets/spectrum.png)

Patternflow shows 16 bars, from 40 Hz on the left to 16 kHz on the right, of whatever norns is sending to its outputs. It works with any script, including ones that play samples.

### Usage

- Place the Patternflow with its long edge towards you and the knobs below the screen.
- Open the mod's menu, highlight `mode` and press K3 until it says `spectrum`. The first time, this installs the Norns Spectrum pattern on the Patternflow and builds the analyser on norns, which takes a few seconds.
- `status` should say `listening`. Play something.

The scale adjusts to how loud the music is, so quiet music still fills the screen.

| Knob | Turn | Press |
| --- | --- | --- |
| Top left (knob 4) | height of the bars | reset |
| Top right (knob 2) | how fast the bars fall | reset |
| Bottom left (knob 3) | style: bars, blocks or mirrored | reset |
| Bottom right (knob 1) | colour | reset |

If a knob also `plays` a parameter, turning it changes both.

> To install the pattern by hand, open `http://` followed by your Patternflow's IP address and `/patterns`, and upload both `norns_spectrum` files from the `spectrum` folder.

## The example script

This appears in the norns SELECT menu. You don't need it to use the mod.

`patternflow.lua` is a small standalone synth that shows how to use Patternflow's OSC messages in a script of your own. It uses the address the mod has saved, so set up the mod first. The mod needs to be switched on too, but its knob settings don't apply while this script is running.

## Limits

- Patternflow receives four knob positions, not sound or pictures. The loaded pattern decides what they look like.
- Notes are picked up from MIDI and from engines that use common command names such as `hz` and `noteOn`. Scripts that only play samples may not report any notes, so follow a level or the beat instead.
- Knobs can only play what a script puts in its PARAMETERS menu.
- Patternflow only sends its knob turns to the last device that contacted it, so Ableton or TouchDesigner can take over the connection.

## Troubleshooting

| What you see | What to try |
| --- | --- |
| `status: not found` | Check that the Patternflow is on, on the same network, and has OSC on. Then press K3 to search again, or type its address in `ip`. |
| `status: no signal, K3` | Press K3 to search. Routers can change addresses, so the Patternflow may have moved. Reserving an address in your router's settings prevents that. |
| `status: AUD is off, K3` | Press K3 to switch it on. |
| `status: K3 to search` | Press K3 to look for your Patternflow. |
| `status: no visuals link` | Check that the Patternflow is running the Audio edition. |
| `status: connected`, but nothing moves | Set `follows` on at least one knob. |
| `status: following`, but nothing moves | Try another pattern, or raise `amount`. |
| `status: build failed` | The analyser needs `gcc` and the JACK headers on norns. Run `cat /tmp/patternflow-spectrum.log` on norns for the details. |
| `status: can't reach JACK`, `can't hear norns` or `audio stopped` | The analyser lost norns' audio. Press K3 to try again, or restart norns. |
| Clicks in the sound in spectrum mode | The analyser is competing with a busy script. Switch to another mode, which stops it completely. |
| `status: showing params`, but the script uses an arc | Check that `patternflow arc` is on port 1 in SYSTEM > DEVICES > ARC, then reload the script. |
| `status: failed, see log`, `install failed` or `timed out` | Press K3 to clear it and try again. The log below has the details. |
| A row says `missing` | The script no longer has that parameter. Pick another. |

The background helper's log is on norns:

```bash
cat /tmp/patternflow-relay.log
```

If it shows a Python error such as `IndentationError`, `lib/relay.py` was damaged when it was copied, so install it again. Otherwise it should include `relay running`, and `streaming to` followed by your Patternflow's address once a knob is following something.

## How it works

The mod runs inside norns. It listens to levels, notes, the clock and parameters, and works out where each knob should be 25 times a second.

| File | What it does |
| --- | --- |
| `lib/mod.lua` | Starts everything and handles Patternflow's messages |
| `lib/listen.lua` | Everything a knob can follow |
| `lib/visuals.lua` | Works out the knob positions |
| `lib/arc.lua` | Arc mode |
| `lib/spectrum.lua` | Spectrum mode: starts and stops the analyser |
| `lib/spectrum.c` | The analyser. It only listens to the audio. |
| `lib/spectrum.sh` | Builds the analyser when it's new or has changed, and keeps it in `dust/data/patternflow` |
| `lib/link.lua` | The connection to Patternflow and the relay |
| `lib/menu.lua` | The menu pages |
| `lib/settings.lua` | Saved settings |
| `lib/relay.py` | Networking norns can't do from Lua |

In arc mode the same four channels carry ring lights instead of knob positions, packed 16 lights to a message. The format is described in `arc/norns_arc/pattern.cpp`. Spectrum mode packs its bars the same way, as described in `spectrum/norns_spectrum/pattern.cpp`.

`lib/relay.py` is a small background program that uses only Python's standard library. It's there because Patternflow sends OSC to a different port from the one norns listens on, and because norns scripts can't open WebSockets.

| Port | Direction | Used for |
| --- | --- | --- |
| UDP 9001 | norns → Patternflow | OSC connection. Searching sends one small message to every address on your network. |
| UDP 9000 | Patternflow → norns | OSC knob turns, passed on to norns' port 10111 |
| TCP 81 | norns → Patternflow | Knob positions, over WebSocket |
| TCP 80 | norns → Patternflow | Checking and switching AUD, installing and choosing patterns |
| UDP 9002 | inside norns only | Knob positions, bars and requests, from the mod and the analyser to the relay |

### Tests

These run on a computer, from the repository's folder. The first needs Lua 5.3.

```bash
lua lib/test/mod_test.lua
python3 lib/test/relay_test.py
```

## Updating

If you cloned the repository, run this over SSH, then choose SYSTEM > RESTART on norns:

```bash
cd ~/dust/code/patternome
git pull
```

### From the first version

If you have an older copy in `dust/code/patternflow`, delete that folder. Two copies would compete for the same connection. Your settings are kept in `dust/data/patternflow`, so they carry over. `low` and `high` have become a single `amount`, centred on the middle of the knob, so a knob with an off-centre range will need adjusting.

The Norns Arc pattern has changed, and the mod won't replace a copy that's already installed. Delete the old one from the Patternflow's `/patterns` page before you switch to arc mode, and the mod will install the new one.

## Uninstall

- In SYSTEM > MODS, highlight the mod and turn E3 left.
- Choose SYSTEM > RESTART.
- Delete the mod's folder from `dust/code`, and `dust/data/patternflow` to remove your settings.

## Credits

Patternflow is an open-source project by engmung. norns is made by monome. This is an independent add-on.
