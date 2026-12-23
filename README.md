# patternome

Patternflow for norns

A norns mod that connects a Patternflow LED synthesizer to whatever script you're running, over Wi-Fi.

> Photosensitivity warning: Patternflow shows rapidly changing light, and following notes or beats can make it flash in time with the music. This may trigger seizures in people with photosensitive epilepsy.

Each of Patternflow's four knobs can do either or both of these:

- Play a parameter of the norns script when you turn it.
- Follow something in the music, such as notes, loudness, the beat or a filter cutoff, so the visuals move with what you're playing.

It can also turn Patternflow into a four-ring, arc-style controller for norns scripts that support one. See [Arc mode](#arc-mode).

Turn a knob and it stops following for five seconds, then the music takes over again. Settings are saved separately for each script.

## What you need

- A norns with Python 3. To check, run `python3 --version` over SSH to the Norn.
- A Patternflow running the Audio edition firmware, from [patternflow.work/editions](https://patternflow.work/editions). The default edition doesn't include OSC or audio-react, and this mod uses both.
- Both devices on the same local network. Patternflow only supports 2.4 GHz Wi-Fi.

You don't need a microphone on the Patternflow to use this mod.

## Install

### Prepare the Patternflow

- Hold knob 2 for about a second to open the NETWORK screen.
- Write down the IP address.
- Make sure OSC and AUD are both on. Knob 2 switches OSC and knob 3 switches AUD.
- Hold knob 2 again to leave.

AUD has to be on even without a microphone, because it also controls whether Patternflow accepts knob positions over the network.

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
- Highlight ip, press K3 and enter the Patternflow's IP address.
- Highlight status and press K3. It should change to connected.

## Quick start

> This example uses the Norn [awake](https://norns.community/awake/) script, but any script that makes sound will do.

- Load the script first, because settings belong to the script that's running.
- Open SYSTEM > MODS and then the mod.
- Highlight knob 1 and press K3.
- Highlight follows, press K3, pick note hit and press K3 again.

The pattern should now flick on every note, and the visuals row should say `following`.

Then set `plays` to the script's `cutoff`, and turn the knob on the Patternflow to play it by hand.

A good starting point for all four knobs:

1. cutoff
2. note pitch
3. note hit
4. bar sweep

Every pattern uses its knobs differently. If one looks dull, try another pattern or swap the knobs round.

## Guide

### Controls

| Control | Main page | Knob page | Picking from a list |
| --- | --- | --- | --- |
| E2 | select a row | select a row | move by 1 |
| E3 | change `speed` | change `low`, `high` or `smooth` | move by 10 |
| K3 | open or act | open the list | choose |
| K2 | leave | back | cancel |

### Main page

| Row | What it does |
| --- | --- |
| `status` | Whether Patternflow is answering. K3 reconnects. |
| `visuals` | Whether the music is reaching Patternflow. K3 reconnects. |
| `ip` | Patternflow's address |
| `knob 1`–`4` | What each knob plays / follows. K3 opens it. |
| `speed` | How far each click moves continuous parameters such as cutoff, from x1 to x10 |
| `arc` | What Arc mode is doing. This row is only a status: you choose the pattern on the Patternflow. |
| `arc speed` | How far each click turns an arc ring, from 1 to 64. 43 matches a real turn. |

### Knob page

| Row | What it does |
| --- | --- |
| `plays` | The norns parameter you control by turning this knob |
| `follows` | What moves this knob for you |
| `low`, `high` | How far following can move the knob. Set `low` above `high` to reverse it. |
| `smooth` | 0 is instant. Higher values glide, rising faster than they fall. |

The bar at the top shows the knob's position live.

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
| any parameter | Any number, option or control in the script's PARAMETERS menu |

Level and pitch adjust to the range they've covered recently, so quiet music and narrow melodies still move the visuals.

Using other instruments: plug audio into norns and follow `level in`, or send it MIDI and follow `note pitch` and `note hit`. MIDI channel 10 counts as drums, so it triggers hits but not pitch.

## Arc mode

Load the Norns Arc pattern and Patternflow behaves like a monome arc: norns scripts can read the four knobs and light the four 64-light rings. It needs no firmware beyond the Audio edition.

Install the pattern (once):

- In a browser, open `http://` followed by your Patternflow's IP address and `/patterns`, e.g. `http://192.XXX.X.XXX/patterns`
- Upload `arc/norns_arc.pfm` and `arc/norns_arc.json` from this repository. Norns Arc should appear in the installed list.

### Usage

- On the Patternflow, hold knob 4 for a second to open the pattern list.
- Turn it to Norns Arc, wait for the pattern to load, then hold knob 4 again to close the list.
- On norns, load a script that supports arc (e.g. [Cheat Codes 2](https://norns.community/cheat_codes_2/)). The arc row in the mod's menu should say `played by script`.

> If the script doesn't respond, check that patternflow arc is on port 1 in SYSTEM > DEVICES > ARC.

With a script that doesn't use an arc, each ring shows the parameter its knob plays as a dial instead. Rings with nothing to play stay dark.

Rings run in reading order, so rings 1 and 2 are the top pair:

| | Left | Right |
| --- | --- | --- |
| **Top** | ring 1 (knob 2) | ring 2 (knob 1) |
| **Bottom** | ring 3 (knob 4) | ring 4 (knob 3) |

Pressing a knob sends an arc key press. Keep presses short, because holding a knob for a second opens Patternflow's own menus.

### Example: Cheat Codes 2

Rings 1 to 3 control banks A to C, and ring 4 chooses what they change: loop position, loop start, loop end, filter, level or pan. Play a pad in bank A, use ring 4 to choose the filter (the fourth light), then turn ring 1. If only two rings respond, set the arc size to 4 in the script's PARAMETERS menu. An arc speed of about 40 suits the filter and level.

Choose any other pattern to go back to visuals that follow the music.

### How it differs from a real arc

The knobs click, at 24 steps a turn, and the mod smooths each click into several smaller moves. Ring updates travel over Wi-Fi, so animations that change every light at once look slower.

### Changing the pattern

To change the pattern, edit `arc/norns_arc/pattern.cpp` and build it with `firmware/toolchain/build_module.py` from the Patternflow repository.

## The example script

This appears in the norns SELECT menu. You don't need it to use the mod.

`patternflow.lua` is a small standalone synth that shows how to use Patternflow's OSC messages in a script of your own. Set your Patternflow's IP address at the top of the file before running it. The mod needs to be switched on too, but its knob settings don't apply while this script is running.

## Limits

- Patternflow receives four knob positions, not sound or pictures. The loaded pattern decides what they look like.
- Notes are picked up from MIDI and from engines that use common command names such as `hz` and `noteOn`. Scripts that only play samples may not report any notes, so follow a level or the beat instead.
- Knobs can only play what a script puts in its PARAMETERS menu.
- Patternflow only sends its knob turns to the last device that contacted it, so Ableton or TouchDesigner can take over the connection.

## Troubleshooting

| What you see | What to try |
| --- | --- |
| `status: no signal` | Load a script, then press K3 on the row. Check the IP address on the Patternflow, as routers can change it. Reserving an address in your router's settings prevents that. Check that OSC is on. |
| `visuals: turn AUD on` | Switch AUD on, on the Patternflow's NETWORK screen. |
| `visuals: no connection` | Check that the Patternflow is running the Audio edition. |
| `visuals: waiting` | Press K3 on the row, then check the log below. |
| `visuals: nothing followed` | Set `follows` on at least one knob. |
| `following`, but nothing moves | Try another pattern, or widen `low` and `high`. |
| A row says `missing` | The script no longer has that parameter. Pick another. |

The background helper's log is on norns:

```bash
cat /tmp/patternflow-relay.log
```

If it shows a Python error such as `IndentationError`, `lib/relay.py` was damaged when it was copied, so install it again. Otherwise it should include `relay running`, and `streaming to` followed by your Patternflow's address once a knob is following something.

## How it works

`lib/mod.lua` runs inside norns. It listens to levels, notes, the clock and parameters, and works out where each knob should be 25 times a second.

In Arc mode the same four channels carry ring lights instead of knob positions, packed 16 lights to a message. The format is described in `arc/norns_arc/pattern.cpp`.

`lib/relay.py` is a small background program that uses only Python's standard library. It's there because Patternflow sends OSC to a different port from the one norns listens on, and because norns scripts can't open WebSockets.

| Port | Direction | Used for |
| --- | --- | --- |
| UDP 9001 | norns → Patternflow | OSC connection |
| UDP 9000 | Patternflow → norns | OSC knob turns, passed on to norns' port 10111 |
| TCP 81 | norns → Patternflow | Knob positions, over WebSocket |
| TCP 80 | norns → Patternflow | Checking whether AUD is on |
| UDP 9002 | inside norns only | Knob positions from the mod to the relay |

## Updating from an earlier version

If you have an older copy in `dust/code/patternflow`, delete that folder. Two copies would compete for the same connection. Your settings are kept in `dust/data/patternflow`, so they carry over.

## Uninstall

- In SYSTEM > MODS, highlight the mod and turn E3 left.
- Choose SYSTEM > RESTART.
- Delete the mod's folder from `dust/code`, and `dust/data/patternflow` to remove your settings.

## Credits

Patternflow is an open-source project by engmung. norns is made by monome. This is an independent add-on.
