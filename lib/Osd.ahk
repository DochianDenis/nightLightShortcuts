#Requires AutoHotkey v2.0

; Lightweight Windows 11-style translucent OSD popup for Night Light strength changes.
; Click-through, never steals window focus, DPI-aware bottom-center positioning.

class NightLightOsd {
    static DWMWA_USE_IMMERSIVE_DARK_MODE := 20
    static DWMWA_WINDOW_CORNER_PREFERENCE := 33
    static DWMWA_BORDER_COLOR := 34
    static DWMWCP_ROUND := 2

    __New(durationMs := 1300) {
        this.durationMs := durationMs
        this.gui := ""
        this.titleCtrl := ""
        this.valueCtrl := ""
        this.barCtrl := ""
        this.subCtrl := ""
        this.visible := false
        this._hideFn := ObjBindMethod(this, "Hide")
        this._BuildGui()
    }

    _BuildGui() {
        g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20", "NightLightOSD")
        g.BackColor := "1C1C20"
        g.MarginX := 16
        g.MarginY := 12

        g.SetFont("s10 w600 cF3F3F5", "Segoe UI Variable Display")
        this.titleCtrl := g.AddText("x16 y12 w130 Left", "Night Light")

        g.SetFont("s10 w700 cFFB74D", "Segoe UI Variable Display")
        this.valueCtrl := g.AddText("x146 y12 w108 Right", "0%")

        this.barCtrl := g.AddProgress("x16 y37 w238 h8 Range0-100 Background32323A cFFB74D", 0)

        g.SetFont("s8 w400 c9A9AA6", "Segoe UI")
        this.subCtrl := g.AddText("x16 y51 w238 Left", "6500 K")

        ; Set explicit content size by showing hidden once, then apply Win11 DWM rounded corners.
        g.Show("w270 h72 Hide")

        hwnd := g.Hwnd
        darkMode := 1
        cornerPref := NightLightOsd.DWMWCP_ROUND
        borderColor := 0x00504848 ; BGR for subtle dark border (#484850)
        try {
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", NightLightOsd.DWMWA_USE_IMMERSIVE_DARK_MODE, "Int*", &darkMode, "UInt", 4)
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", NightLightOsd.DWMWA_WINDOW_CORNER_PREFERENCE, "Int*", &cornerPref, "UInt", 4)
            DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", NightLightOsd.DWMWA_BORDER_COLOR, "UInt*", &borderColor, "UInt", 4)
        }
        try WinSetTransparent(238, hwnd)

        this.gui := g
    }

    static _AccentColorForPercent(pct, active) {
        if (!active || pct <= 0)
            return "8A8A96"
        if (pct <= 25)
            return "FFD57E"
        if (pct <= 55)
            return "FFB74D"
        if (pct <= 80)
            return "FF9436"
        return "FF7043"
    }

    ShowStatus(active, percent, kelvin, note := "") {
        accent := NightLightOsd._AccentColorForPercent(percent, active)

        if (!active || percent <= 0) {
            this.valueCtrl.Value := "Off (0%)"
            this.barCtrl.Value := 0
            sub := "Turned off  ·  6500 K"
        } else {
            this.valueCtrl.Value := percent . "%"
            this.barCtrl.Value := percent
            sub := kelvin . " K"
        }
        if (note != "")
            sub .= "  ·  " . note

        this.valueCtrl.SetFont("c" . accent)
        this.barCtrl.Opt("c" . accent)
        this.subCtrl.Value := sub

        ; Position near bottom-center of the primary monitor work area (in physical screen pixels).
        MonitorGetWorkArea(, &waLeft, &waTop, &waRight, &waBottom)
        WinGetPos(, , &winW, &winH, this.gui.Hwnd)
        x := waLeft + ((waRight - waLeft - winW) // 2)
        y := waBottom - winH - 36

        if (!this.visible) {
            this.gui.Show("x" . x . " y" . y . " NoActivate")
            this.visible := true
        } else {
            WinMove(x, y, , , this.gui.Hwnd)
        }

        SetTimer(this._hideFn, -this.durationMs)
    }

    Hide() {
        SetTimer(this._hideFn, 0)
        if (this.visible) {
            this.gui.Hide()
            this.visible := false
        }
    }

    Destroy() {
        SetTimer(this._hideFn, 0)
        if (IsObject(this.gui))
            this.gui.Destroy()
    }
}
