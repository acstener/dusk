# Dusk

A tiny macOS menu bar app that does two things well:

1. **Warm light at sunset.** Your screen eases into warm, f.lux-style light as the sun goes down and back to daylight at sunrise, following the sun's actual position where you are.
2. **Real brightness for your external monitor.** The keyboard brightness keys change the monitor's *hardware* backlight over DDC/CI, the same thing the buttons on the monitor do. No dark overlay faking it.

Native Swift, no dependencies, ~0% CPU when idle.

## Features

- Sunrise/sunset computed locally from your time zone (or your exact location, if you allow it)
- Smooth ~1 hour transition around sunset and sunrise, based on sun elevation
- Night warmth from 6500K all the way down to 1000K
- Six looks: Natural, Rich, Golden, Amber, Rosé, Fire. Click one to preview it live, even in daytime
- Brightness keys (MacBook keyboard or Magic Keyboard) control the monitor under your pointer, with a glass on-screen indicator
- Shift+Option + brightness keys for fine steps
- Extra dim: keep going darker than the monitor's minimum, in software
- Falls back to software dimming on connections without DDC
- Pause for an hour, open at login

## Requirements

- macOS 14 or later, Apple Silicon (DDC uses Apple Silicon's `IOAVService`)
- An external monitor with DDC/CI enabled in its on-screen menu (most have it on by default)
- Xcode command line tools to build

## Build and run

```bash
./build.sh
open ~/Applications/Dusk.app
```

`build.sh` compiles with `swiftc`, signs with your Apple Development certificate if you have one (otherwise ad-hoc) and installs to `~/Applications`.

On first launch, allow Dusk in **System Settings → Privacy & Security → Accessibility**. It needs that to catch the brightness keys. Dusk picks up the change on its own.

Turn off Night Shift so the two don't stack.

## How it works

| Piece | File |
| --- | --- |
| Sun position, sunrise/sunset, colour temperature → RGB, looks | `Sources/Solar.swift` |
| Warmth and software dimming via each display's gamma table | `Sources/Gamma.swift` |
| DDC/CI brightness writes (coalesced, so holding a key never lags) | `Sources/DDC.swift` |
| Brightness key interception with a `CGEventTap` | `Sources/KeyTap.swift` |
| On-screen brightness indicator | `Sources/HUD.swift` |
| State, schedule and menu | `Sources/AppModel.swift`, `Sources/MenuView.swift` |

Quitting Dusk restores your normal colours straight away.

## Known limits

- Many monitors accept DDC writes but don't answer reads, so Dusk can't know the monitor's current brightness on first run. The first keypress jumps to Dusk's level, then it tracks from there.
- Some HDMI ports on Apple Silicon Macs don't pass DDC. Dusk falls back to software dimming there.

## License

MIT
