# Windows 11 Night Light Shortcuts

Lightweight AutoHotkey v2 utility for controlling Windows 11's native **Night Light** slider directly via hotkeys, with a sleek on-screen percentage popup and an optional hour-by-hour ramp-up/ramp-down schedule.

No external CLI tools or runtimes (Rust, Node, Python) are required — it reads and writes Windows 11's native CloudStore Night Light registry format (Microsoft Bond CompactBinary v1) directly.

## Hotkeys

| Shortcut | Action |
| --- | --- |
| `Alt + Shift + N` | Decrease Night Light strength by **5%** (turns off at `0%`) |
| `Alt + Shift + M` | Increase Night Light strength by **5%** (turns on at `5%` if off) |
| `Alt + Shift + B` | Reset Night Light to **0%** and turn it **off** |

## Requirements

- Windows 11 (tested on builds 26100 / 26300)
- [AutoHotkey v2](https://www.autohotkey.com/)

## Usage

1. Run `NightLightHotkeys.ahk`.
2. Use the hotkeys above from anywhere — a brief translucent popup shows the current percentage and Kelvin color temperature.
3. Right-click the system tray icon to:
   - Adjust strength or reset/turn off
   - Toggle the on-screen popup
   - Toggle **Start with Windows**
   - Enable/configure the optional **Hourly Ramp Schedule** (disabled by default)
   - Open Windows Night Light Settings

## Configuration

Settings are stored in `nightlight.ini`:

```ini
[Hotkeys]
StepPercent=5
ShowOsd=1
OsdDurationMs=1300

[Schedule]
Enabled=0
StartHour=20
StartPercent=10
PeakHour=0
PeakPercent=80
EndHour=7
PauseUntilNextHourOnManual=1
```

## Project Structure

- `NightLightHotkeys.ahk` — Main hotkey handler and system tray app
- `nightlight.ini` — User configuration
- `lib/Bond.ahk` — Microsoft Bond CompactBinary v1 & CloudStore envelope codec
- `lib/NightLight.ahk` — Native Windows 11 Night Light registry controller
- `lib/Osd.ahk` — Translucent Windows 11-style on-screen percentage popup
- `lib/Schedule.ahk` — Optional hourly ramp-up/ramp-down scheduler & settings dialog
- `tests/TestNightLight.ahk` — Automated round-trip and live controller tests (writes timestamped logs to `tests/logs/`)
- `tests/cleanOldLogs.ahk` — Deletes test logs in `tests/logs/` older than one week
