#Requires AutoHotkey v2.0
#Include ..\lib\NightLight.ahk
#Include ..\lib\Schedule.ahk

; Automated verification for Bond CompactBinary v1, NightLightController, and NightLightSchedule.

logsDir := A_ScriptDir . "\logs"
if (!DirExist(logsDir))
    DirCreate(logsDir)

; Windows forbids ':' in filenames, so '-' separates date/time components: dd-MM-yyyy_HH-mm-ss
timestamp := FormatTime(A_Now, "dd-MM-yyyy_HH-mm-ss")
resultFile := logsDir . "\" . timestamp . "_testNightLight_log.txt"
try FileDelete(resultFile)

OnError(HandleTestError)
HandleTestError(err, mode) {
    global resultFile, logLines
    msg := ""
    for line in logLines
        msg .= line . "`n"
    msg .= "`nRUNTIME ERROR (" . mode . "): " . err.Message . "`nWhat: " . err.What . "`nFile: " . err.File . " Line: " . err.Line . "`nExtra: " . err.Extra . "`nStack:`n" . err.Stack . "`n"
    FileAppend(msg, resultFile, "UTF-8")
    ExitApp(2)
}

failures := []
logLines := []

AssertEq(actual, expected, label) {
    global failures, logLines
    if (actual != expected) {
        msg := "FAIL [" . label . "]: expected=" . expected . " actual=" . actual
        failures.Push(msg)
        logLines.Push(msg)
    } else {
        logLines.Push("PASS [" . label . "]")
    }
}

BytesToHex(arr) {
    out := ""
    for idx, b in arr
        out .= (idx > 1 ? " " : "") . Format("{:02X}", b & 0xFF)
    return out
}

HexToBytes(hexStr) {
    arr := []
    for tok in StrSplit(Trim(hexStr), " ") {
        if (tok != "")
            arr.Push(Integer("0x" . tok))
    }
    return arr
}

; 1. Official win-nightlight-lib Settings fixture (60 bytes)
fixtureSettingsHex := "43 42 01 00 0A 02 01 00 2A 06 EC A0 F4 BE 06 2A 2B 0E 26 43 42 01 00 02 01 C2 0A 00 CA 14 0E 01 2E 0F 00 CA 1E 00 CF 28 CC 2B CA 32 0E 13 2E 17 00 CA 3C 0E 07 2E 0C 00 00 00 00 00"
fixtureBytes := HexToBytes(fixtureSettingsHex)
s := NightLightSettings.Decode(fixtureBytes)
AssertEq(s.envelope.modified, 1742540908, "Fixture modified timestamp")
AssertEq(s.scheduleEnabled, true, "Fixture scheduleEnabled")
AssertEq(s.onSunSchedule, false, "Fixture onSunSchedule (set hours)")
AssertEq(s.scheduleStart.hour, 1, "Fixture start hour")
AssertEq(s.scheduleStart.minute, 15, "Fixture start minute")
AssertEq(s.scheduleEnd.hour, 0, "Fixture end hour")
AssertEq(s.scheduleEnd.minute, 0, "Fixture end minute")
AssertEq(s.colorTemperature, 2790, "Fixture colorTemperature 2790K")
AssertEq(s.sunset.hour, 19, "Fixture sunset hour")
AssertEq(s.sunset.minute, 23, "Fixture sunset minute")
AssertEq(s.sunrise.hour, 7, "Fixture sunrise hour")
AssertEq(s.sunrise.minute, 12, "Fixture sunrise minute")
AssertEq(s.previewing, false, "Fixture previewing")
AssertEq(BytesToHex(s.Encode()), fixtureSettingsHex, "Fixture settings byte-for-byte round-trip")

; 2. Live registry Settings & State byte-for-byte round-trip
liveSettingsBytes := NightLightRegistry.ReadBytes(NightLightRegistry.SETTINGS_SUBKEY)
liveSettings := NightLightSettings.Decode(liveSettingsBytes)
AssertEq(BytesToHex(liveSettings.Encode()), BytesToHex(liveSettingsBytes), "Live registry settings byte-for-byte round-trip")

liveStateBytes := NightLightRegistry.ReadBytes(NightLightRegistry.STATE_SUBKEY)
liveState := NightLightState.Decode(liveStateBytes)
AssertEq(BytesToHex(liveState.Encode()), BytesToHex(liveStateBytes), "Live registry state byte-for-byte round-trip")

; 3. Percent <-> Kelvin exact round-trip for every 0..100%
pctOk := true
p := 0
while (p <= 100) {
    k := NightLightController.PercentToKelvin(p)
    pBack := NightLightController.KelvinToPercent(k)
    if (pBack != p) {
        pctOk := false
        failures.Push("FAIL [Percent round-trip " . p . " -> " . k . " -> " . pBack . "]")
    }
    p += 1
}
if (pctOk)
    logLines.Push("PASS [Percent <-> Kelvin exact round-trip 0..100%]")
AssertEq(NightLightController.PercentToKelvin(0), 6500, "0% == 6500K")
AssertEq(NightLightController.PercentToKelvin(75), 2525, "75% == 2525K")
AssertEq(NightLightController.PercentToKelvin(100), 1200, "100% == 1200K")

; 4. Schedule ramp-up / ramp-down math (20:00 @ 10% -> 00:00 @ 80% -> 07:00 @ 0%)
ctrl := NightLightController()
sched := NightLightSchedule(A_ScriptDir . "\..\nightlight.ini", ctrl)
AssertEq(sched.enabled, false, "Default schedule disabled (hotkeys only)")
AssertEq(sched.ComputeTargetPercent(19), 0, "Schedule 19:00 -> 0%")
AssertEq(sched.ComputeTargetPercent(20), 10, "Schedule 20:00 -> 10%")
AssertEq(sched.ComputeTargetPercent(21), 28, "Schedule 21:00 -> 28%")
AssertEq(sched.ComputeTargetPercent(22), 45, "Schedule 22:00 -> 45%")
AssertEq(sched.ComputeTargetPercent(23), 63, "Schedule 23:00 -> 63%")
AssertEq(sched.ComputeTargetPercent(0), 80, "Schedule 00:00 -> 80% (peak)")
AssertEq(sched.ComputeTargetPercent(1), 69, "Schedule 01:00 -> 69%")
AssertEq(sched.ComputeTargetPercent(6), 11, "Schedule 06:00 -> 11%")
AssertEq(sched.ComputeTargetPercent(7), 0, "Schedule 07:00 -> 0% (off)")
AssertEq(sched.ComputeTargetPercent(12), 0, "Schedule 12:00 -> 0% (off)")

; 5. Live Night Light controller round-trip test (preserving original user state cleanly)
origStatus := ctrl.GetStatus()
logLines.Push("INFO [Initial status]: active=" . origStatus.active . " pct=" . origStatus.percent . "% kelvin=" . origStatus.kelvin . "K")

; Test stepping up/down and resetting, then restoring original state cleanly
testStep1 := ctrl.StepStrength(5)
Sleep(150) ; wait for 80ms deferred preview-end timer to fire
stAfterUp := ctrl.GetStatus()
expectedUp := Min(100, origStatus.percent + 5)
AssertEq(stAfterUp.percent, expectedUp, "Live StepStrength(+5) applied")
AssertEq(stAfterUp.previewing, false, "Preview cleared after deferred timer (+5)")

testStep2 := ctrl.StepStrength(-5)
Sleep(150)
stAfterDown := ctrl.GetStatus()
expectedDown := Max(0, expectedUp - 5)
AssertEq(stAfterDown.percent, expectedDown, "Live StepStrength(-5) applied")
AssertEq(stAfterDown.previewing, false, "Preview cleared after deferred timer (-5)")

; Test ResetOff (Alt+Shift+B)
ctrl.ResetOff()
stAfterReset := ctrl.GetStatus()
AssertEq(stAfterReset.active, false, "Live ResetOff sets active=false")
AssertEq(stAfterReset.percent, 0, "Live ResetOff sets percent=0")
AssertEq(stAfterReset.sliderPercent, 0, "Live ResetOff sets sliderPercent=0")
AssertEq(stAfterReset.previewing, false, "Live ResetOff keeps previewing=false")

; Test increasing from Off (0% -> 5%)
ctrl.StepStrength(5)
Sleep(150)
stFromOff := ctrl.GetStatus()
AssertEq(stFromOff.active, true, "Live StepStrength(+5) from Off turns Night Light ON")
AssertEq(stFromOff.percent, 5, "Live StepStrength(+5) from Off sets 5%")
AssertEq(stFromOff.previewing, false, "Live StepStrength(+5) from Off clears preview")

; Restore user's original state cleanly with monotonic timestamp
if (origStatus.active) {
    ctrl.ApplyStrength(origStatus.percent, false)
} else {
    ctrl.ResetOff()
    if (origStatus.sliderPercent > 0) {
        sRestore := ctrl.ReadSettings()
        sRestore.colorTemperature := NightLightController.PercentToKelvin(origStatus.sliderPercent)
        sRestore.previewing := false
        ctrl.WriteSettings(sRestore)
    }
}
stRestored := ctrl.GetStatus()
AssertEq(stRestored.active, origStatus.active, "Restored original active state")
AssertEq(stRestored.percent, origStatus.percent, "Restored original percent")
AssertEq(stRestored.previewing, false, "Restored state has previewing=false")

out := ""
for line in logLines
    out .= line . "`n"
out .= "`nSummary: " . (failures.Length == 0 ? "ALL PASSED" : (failures.Length . " FAILED")) . "`n"

FileAppend(out, resultFile, "UTF-8")
ExitApp(failures.Length == 0 ? 0 : 1)
