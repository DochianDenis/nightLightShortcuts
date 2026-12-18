#Requires AutoHotkey v2.0

; Optional hour-by-hour Night Light ramp-up / ramp-down schedule (OFF by default).
; Starts at StartHour at StartPercent (x%), ramps up hour-by-hour until PeakHour at PeakPercent (y%),
; then reverses and ramps down hour-by-hour until EndHour at 0% (turned off).

class NightLightSchedule {
    __New(iniPath, controller, onApplyCallback := "") {
        this.iniPath := iniPath
        this.controller := controller
        this.onApplyCallback := onApplyCallback

        this.enabled := false
        this.startHour := 20
        this.startPercent := 10
        this.peakHour := 0
        this.peakPercent := 80
        this.endHour := 7
        this.pauseUntilNextHourOnManual := true

        this._lastAppliedHourKey := ""
        this._manualOverrideHourKey := ""
        this._tickFn := ObjBindMethod(this, "_Tick")
        this._settingsGui := ""

        this.LoadConfig()
    }

    LoadConfig() {
        this.enabled := Integer(IniRead(this.iniPath, "Schedule", "Enabled", "0")) != 0
        this.startHour := NightLightSchedule._ClampInt(IniRead(this.iniPath, "Schedule", "StartHour", "20"), 0, 23)
        this.startPercent := NightLightSchedule._ClampInt(IniRead(this.iniPath, "Schedule", "StartPercent", "10"), 0, 100)
        this.peakHour := NightLightSchedule._ClampInt(IniRead(this.iniPath, "Schedule", "PeakHour", "0"), 0, 23)
        this.peakPercent := NightLightSchedule._ClampInt(IniRead(this.iniPath, "Schedule", "PeakPercent", "80"), 0, 100)
        this.endHour := NightLightSchedule._ClampInt(IniRead(this.iniPath, "Schedule", "EndHour", "7"), 0, 23)
        this.pauseUntilNextHourOnManual := Integer(IniRead(this.iniPath, "Schedule", "PauseUntilNextHourOnManual", "1")) != 0
    }

    SaveConfig() {
        IniWrite(this.enabled ? "1" : "0", this.iniPath, "Schedule", "Enabled")
        IniWrite(String(this.startHour), this.iniPath, "Schedule", "StartHour")
        IniWrite(String(this.startPercent), this.iniPath, "Schedule", "StartPercent")
        IniWrite(String(this.peakHour), this.iniPath, "Schedule", "PeakHour")
        IniWrite(String(this.peakPercent), this.iniPath, "Schedule", "PeakPercent")
        IniWrite(String(this.endHour), this.iniPath, "Schedule", "EndHour")
        IniWrite(this.pauseUntilNextHourOnManual ? "1" : "0", this.iniPath, "Schedule", "PauseUntilNextHourOnManual")
    }

    static _ClampInt(val, minVal, maxVal) {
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

    static CurrentHourKey() {
        return FormatTime(A_Now, "yyyyMMddHH")
    }

    ; Computes target Night Light strength (0..100) for a given local hour (0..23).
    ComputeTargetPercent(hour, startHour := "", startPct := "", peakHour := "", peakPct := "", endHour := "") {
        sH := (startHour == "") ? this.startHour : startHour
        sP := (startPct == "") ? this.startPercent : startPct
        pH := (peakHour == "") ? this.peakHour : peakHour
        pP := (peakPct == "") ? this.peakPercent : peakPct
        eH := (endHour == "") ? this.endHour : endHour

        upHours := Mod(pH - sH + 24, 24)
        downHours := Mod(eH - pH + 24, 24)
        totalHours := upHours + downHours

        if (totalHours == 0)
            return 0

        ; Guard against overlapping ranges (> 24h) by capping downHours.
        if (totalHours > 24)
            downHours := 24 - upHours

        elapsed := Mod(hour - sH + 24, 24)

        if (elapsed < upHours) {
            return Round(sP + ((pP - sP) * (elapsed / upHours)))
        } else if (elapsed == upHours) {
            return pP
        } else if (elapsed < upHours + downHours) {
            downElapsed := elapsed - upHours
            return Round(pP * (1.0 - (downElapsed / downHours)))
        } else {
            return 0
        }
    }

    ; Generates a readable preview of every active hour in the configured ramp.
    FormatScheduleSummary(startHour := "", startPct := "", peakHour := "", peakPct := "", endHour := "") {
        sH := (startHour == "") ? this.startHour : startHour
        sP := (startPct == "") ? this.startPercent : startPct
        pH := (peakHour == "") ? this.peakHour : peakHour
        pP := (peakPct == "") ? this.peakPercent : peakPct
        eH := (endHour == "") ? this.endHour : endHour

        upHours := Mod(pH - sH + 24, 24)
        downHours := Mod(eH - pH + 24, 24)
        totalHours := upHours + downHours
        if (totalHours == 0)
            return "No active hours (Start, Peak, and End are identical)."
        if (totalHours > 24)
            return "Invalid window: Start -> Peak -> End exceeds 24 hours."

        parts := []
        step := 0
        while (step <= totalHours) {
            h := Mod(sH + step, 24)
            pct := (step == totalHours && totalHours < 24) ? 0 : this.ComputeTargetPercent(h, sH, sP, pH, pP, eH)
            label := (pct == 0) ? "Off" : (pct . "%")
            parts.Push(Format("{:02d}:00 {}", h, label))
            step += 1
        }
        return NightLightSchedule._Join(parts, "  →  ")
    }

    static _Join(arr, sep) {
        out := ""
        for idx, item in arr
            out .= (idx > 1 ? sep : "") . item
        return out
    }

    Start(applyNow := false) {
        if (!this.enabled) {
            this.Stop()
            return
        }
        SetTimer(this._tickFn, 30000)
        if (applyNow) {
            this._lastAppliedHourKey := ""
            this._manualOverrideHourKey := ""
            this._Tick(true)
        }
    }

    Stop() {
        SetTimer(this._tickFn, 0)
    }

    SetEnabled(enable, applyNow := true) {
        this.enabled := !!enable
        this.SaveConfig()
        if (this.enabled) {
            this.Start(applyNow)
        } else {
            this.Stop()
        }
    }

    NotifyManualHotkey() {
        if (this.enabled && this.pauseUntilNextHourOnManual)
            this._manualOverrideHourKey := NightLightSchedule.CurrentHourKey()
    }

    _Tick(force := false) {
        if (!this.enabled)
            return
        hourKey := NightLightSchedule.CurrentHourKey()
        if (!force) {
            if (hourKey == this._lastAppliedHourKey)
                return
            if (this.pauseUntilNextHourOnManual && hourKey == this._manualOverrideHourKey)
                return
        }
        hour := Integer(A_Hour)
        targetPct := this.ComputeTargetPercent(hour)
        try {
            res := this.controller.ApplyStrength(targetPct, false)
            this._lastAppliedHourKey := hourKey
            if (this.onApplyCallback != "")
                this.onApplyCallback.Call(res)
        }
    }

    ShowSettingsDialog(onSavedCallback := "") {
        if (IsObject(this._settingsGui)) {
            try {
                this._settingsGui.Show()
                return
            }
        }

        g := Gui("+AlwaysOnTop -MinimizeBox", "Night Light — Hourly Ramp Schedule")
        g.SetFont("s9", "Segoe UI")
        g.MarginX := 16
        g.MarginY := 14

        chkEnabled := g.AddCheckbox("vEnabled Checked" . (this.enabled ? 1 : 0), "Enable automatic hour-by-hour ramp schedule")

        g.AddText("xm y+14 w150", "Start hour (0–23):")
        edtStartH := g.AddEdit("x+8 yp-3 w60 Number Limit2", String(this.startHour))
        g.AddText("x+18 yp+3 w110", "Start strength (x%):")
        edtStartP := g.AddEdit("x+8 yp-3 w60 Number Limit3", String(this.startPercent))

        g.AddText("xm y+12 w150", "Peak hour (0–23):")
        edtPeakH := g.AddEdit("x+8 yp-3 w60 Number Limit2", String(this.peakHour))
        g.AddText("x+18 yp+3 w110", "Peak strength (y%):")
        edtPeakP := g.AddEdit("x+8 yp-3 w60 Number Limit3", String(this.peakPercent))

        g.AddText("xm y+12 w150", "End hour (0% / Off, 0–23):")
        edtEndH := g.AddEdit("x+8 yp-3 w60 Number Limit2", String(this.endHour))

        chkPause := g.AddCheckbox("xm y+14 Checked" . (this.pauseUntilNextHourOnManual ? 1 : 0), "Pause schedule until next hour if I press a hotkey")

        g.AddText("xm y+14", "Hourly ramp preview:")
        txtPreview := g.AddEdit("xm y+4 w420 r3 ReadOnly", this.FormatScheduleSummary())

        btnSave := g.AddButton("xm y+14 w100 Default", "Save")
        btnCancel := g.AddButton("x+10 yp w100", "Cancel")

        UpdatePreview(*) {
            sH := NightLightSchedule._ClampInt(edtStartH.Value, 0, 23)
            sP := NightLightSchedule._ClampInt(edtStartP.Value, 0, 100)
            pH := NightLightSchedule._ClampInt(edtPeakH.Value, 0, 23)
            pP := NightLightSchedule._ClampInt(edtPeakP.Value, 0, 100)
            eH := NightLightSchedule._ClampInt(edtEndH.Value, 0, 23)
            txtPreview.Value := this.FormatScheduleSummary(sH, sP, pH, pP, eH)
        }

        for ctrl in [edtStartH, edtStartP, edtPeakH, edtPeakP, edtEndH]
            ctrl.OnEvent("Change", UpdatePreview)

        btnSave.OnEvent("Click", OnSave)
        btnCancel.OnEvent("Click", OnClose)
        g.OnEvent("Close", OnClose)
        g.OnEvent("Escape", OnClose)

        this._settingsGui := g
        g.Show()

        OnSave(*) {
            sH := NightLightSchedule._ClampInt(edtStartH.Value, 0, 23)
            sP := NightLightSchedule._ClampInt(edtStartP.Value, 0, 100)
            pH := NightLightSchedule._ClampInt(edtPeakH.Value, 0, 23)
            pP := NightLightSchedule._ClampInt(edtPeakP.Value, 0, 100)
            eH := NightLightSchedule._ClampInt(edtEndH.Value, 0, 23)

            upHours := Mod(pH - sH + 24, 24)
            downHours := Mod(eH - pH + 24, 24)
            if (upHours + downHours == 0 || upHours + downHours > 24) {
                MsgBox("Please choose Start, Peak, and End hours that progress forward within a 24-hour window (e.g., 20 → 0 → 7).", "Invalid Schedule", "Icon!")
                return
            }

            this.enabled := chkEnabled.Value != 0
            this.startHour := sH
            this.startPercent := sP
            this.peakHour := pH
            this.peakPercent := pP
            this.endHour := eH
            this.pauseUntilNextHourOnManual := chkPause.Value != 0
            this.SaveConfig()

            if (this.enabled)
                this.Start(true)
            else
                this.Stop()

            if (onSavedCallback != "")
                onSavedCallback.Call()
            OnClose()
        }

        OnClose(*) {
            if (IsObject(this._settingsGui)) {
                this._settingsGui.Destroy()
                this._settingsGui := ""
            }
        }
    }
}
