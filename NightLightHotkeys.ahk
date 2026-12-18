#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
Persistent

#Include lib\NightLight.ahk
#Include lib\Osd.ahk
#Include lib\Schedule.ahk

; Windows 11 Native Night Light Hotkeys
;   Alt + Shift + N : Decrease Night Light strength by 5% (turns off at 0%)
;   Alt + Shift + M : Increase Night Light strength by 5% (turns on from off at 5%)
;   Alt + Shift + B : Reset Night Light to 0% (turns off)

IniPath := A_ScriptDir . "\nightlight.ini"
StartupShortcutPath := A_Startup . "\NightLightHotkeys.lnk"

EnsureDefaultIni(IniPath)

StepPercent := ClampInt(IniRead(IniPath, "Hotkeys", "StepPercent", "5"), 1, 50)
ShowOsdEnabled := Integer(IniRead(IniPath, "Hotkeys", "ShowOsd", "1")) != 0
OsdDurationMs := ClampInt(IniRead(IniPath, "Hotkeys", "OsdDurationMs", "1300"), 300, 5000)

Controller := NightLightController()
Controller.CleanupLeftoverPreview()

Osd := NightLightOsd(OsdDurationMs)
Schedule := NightLightSchedule(IniPath, Controller, OnScheduleApplied)

BuildTrayMenu()
UpdateTrayTooltip()

if (Schedule.enabled)
    Schedule.Start(true)

OnExit(OnScriptExit)

; --- Hotkeys (virtual keys work reliably across keyboard layouts) ---

; Alt + Shift + N -> Decrease by 5%
!+vk4E:: {
    AdjustBy(-StepPercent)
}

; Alt + Shift + M -> Increase by 5%
!+vk4D:: {
    AdjustBy(StepPercent)
}

; Alt + Shift + B -> Reset to 0% (turn off)
!+vk42:: {
    ResetToOff()
}

; --- Actions ---

AdjustBy(delta) {
    global Controller, Osd, Schedule, ShowOsdEnabled
    try {
        Schedule.NotifyManualHotkey()
        res := Controller.StepStrength(delta)
        note := (Schedule.enabled && Schedule.pauseUntilNextHourOnManual) ? "Schedule paused this hour" : ""
        if (ShowOsdEnabled)
            Osd.ShowStatus(res.active, res.percent, res.kelvin, note)
        UpdateTrayTooltip(res)
    } catch as err {
        TrayTip("Night Light Error", err.Message, 3)
    }
}

ResetToOff() {
    global Controller, Osd, Schedule, ShowOsdEnabled
    try {
        Schedule.NotifyManualHotkey()
        res := Controller.ResetOff()
        note := (Schedule.enabled && Schedule.pauseUntilNextHourOnManual) ? "Schedule paused this hour" : ""
        if (ShowOsdEnabled)
            Osd.ShowStatus(false, 0, res.kelvin, note)
        UpdateTrayTooltip(res)
    } catch as err {
        TrayTip("Night Light Error", err.Message, 3)
    }
}

OnScheduleApplied(res) {
    global Osd, ShowOsdEnabled
    if (ShowOsdEnabled)
        Osd.ShowStatus(res.active, res.percent, res.kelvin, "Hourly schedule")
    UpdateTrayTooltip(res)
}

; --- Tray Menu & Startup ---

BuildTrayMenu() {
    global StepPercent, ShowOsdEnabled, Schedule, StartupShortcutPath

    try TraySetIcon("shell32.dll", 14)

    tray := A_TrayMenu
    tray.Delete()

    tray.Add("Increase +" . StepPercent . "%`tAlt+Shift+M", (*) => AdjustBy(StepPercent))
    tray.Add("Decrease -" . StepPercent . "%`tAlt+Shift+N", (*) => AdjustBy(-StepPercent))
    tray.Add("Reset to 0% / Off`tAlt+Shift+B", (*) => ResetToOff())
    tray.Add()

    tray.Add("Show On-Screen Popup", ToggleOsd)
    if (ShowOsdEnabled)
        tray.Check("Show On-Screen Popup")

    tray.Add("Enable Hourly Ramp Schedule", ToggleSchedule)
    if (Schedule.enabled)
        tray.Check("Enable Hourly Ramp Schedule")

    tray.Add("Configure Hourly Ramp Schedule...", (*) => Schedule.ShowSettingsDialog(RefreshScheduleMenu))
    tray.Add()

    tray.Add("Start with Windows", ToggleStartup)
    if (FileExist(StartupShortcutPath))
        tray.Check("Start with Windows")

    tray.Add("Open Windows Night Light Settings", (*) => Run("ms-settings:nightlight"))
    tray.Add()
    tray.Add("Reload", (*) => Reload())
    tray.Add("Exit", (*) => ExitApp())
}

ToggleOsd(*) {
    global ShowOsdEnabled, IniPath, Osd
    ShowOsdEnabled := !ShowOsdEnabled
    IniWrite(ShowOsdEnabled ? "1" : "0", IniPath, "Hotkeys", "ShowOsd")
    if (ShowOsdEnabled) {
        A_TrayMenu.Check("Show On-Screen Popup")
    } else {
        A_TrayMenu.Uncheck("Show On-Screen Popup")
        Osd.Hide()
    }
}

ToggleSchedule(*) {
    global Schedule
    Schedule.SetEnabled(!Schedule.enabled, true)
    RefreshScheduleMenu()
}

RefreshScheduleMenu() {
    global Schedule
    if (Schedule.enabled)
        A_TrayMenu.Check("Enable Hourly Ramp Schedule")
    else
        A_TrayMenu.Uncheck("Enable Hourly Ramp Schedule")
    UpdateTrayTooltip()
}

ToggleStartup(*) {
    global StartupShortcutPath
    if (FileExist(StartupShortcutPath)) {
        try FileDelete(StartupShortcutPath)
        A_TrayMenu.Uncheck("Start with Windows")
    } else {
        CreateStartupShortcut()
        A_TrayMenu.Check("Start with Windows")
    }
}

CreateStartupShortcut() {
    global StartupShortcutPath
    FileCreateShortcut(
        A_AhkPath,
        StartupShortcutPath,
        A_ScriptDir,
        '"' . A_ScriptFullPath . '"',
        "Windows 11 Night Light Hotkeys (Alt+Shift+N / M / B)"
    )
}

UpdateTrayTooltip(status := "") {
    global Controller, Schedule
    try {
        if (!IsObject(status))
            status := Controller.GetStatus()
        stateText := status.active ? (status.percent . "% (" . status.kelvin . " K)") : "Off (0%)"
        schedText := Schedule.enabled ? " | Schedule: On" : ""
        A_IconTip := "Night Light: " . stateText . schedText . "`nAlt+Shift+N (-5%) · Alt+Shift+M (+5%) · Alt+Shift+B (Off)"
    } catch {
        A_IconTip := "Night Light Hotkeys (Alt+Shift+N / M / B)"
    }
}

OnScriptExit(*) {
    global Schedule, Controller, Osd
    Schedule.Stop()
    Controller.CleanupLeftoverPreview()
    Osd.Destroy()
}

EnsureDefaultIni(path) {
    if (FileExist(path))
        return
    IniWrite("5", path, "Hotkeys", "StepPercent")
    IniWrite("1", path, "Hotkeys", "ShowOsd")
    IniWrite("1300", path, "Hotkeys", "OsdDurationMs")
    IniWrite("0", path, "Schedule", "Enabled")
    IniWrite("20", path, "Schedule", "StartHour")
    IniWrite("10", path, "Schedule", "StartPercent")
    IniWrite("0", path, "Schedule", "PeakHour")
    IniWrite("80", path, "Schedule", "PeakPercent")
    IniWrite("7", path, "Schedule", "EndHour")
    IniWrite("1", path, "Schedule", "PauseUntilNextHourOnManual")
}

ClampInt(val, minVal, maxVal) {
    try {
        n := Integer(val)
    } catch {
        n := minVal
    }
    if (n < minVal)
        return minVal
    if (n > maxVal)
        return maxVal
    return n
}
