#Requires AutoHotkey v2.0
#Include Bond.ahk

; Native Windows 11 Night Light controller (tested for Windows 11 24H2 / 26H2 CloudStore Bond v1).
; Reads/writes the same CloudStore registry values as Windows Settings with monotonic timestamps,
; lossless unknown-field preservation, and brief preview pulses for immediate display updates.

class NightLightSettings {
    static FIELD_SCHEDULE_ENABLED  := 0
    static FIELD_ON_SUN_SCHEDULE   := 10
    static FIELD_SCHEDULE_START    := 20
    static FIELD_SCHEDULE_END      := 30
    static FIELD_COLOR_TEMPERATURE := 40
    static FIELD_SUNSET            := 50
    static FIELD_SUNRISE           := 60
    static FIELD_PREVIEWING        := 70

    static TIME_HOUR   := 0
    static TIME_MINUTE := 1

    __New(envelope, scheduleEnabled, onSunSchedule, scheduleStart, scheduleEnd,
          colorTemperature, sunset, sunrise, previewing, unknowns) {
        this.envelope := envelope
        this.scheduleEnabled := scheduleEnabled
        this.onSunSchedule := onSunSchedule
        this.scheduleStart := scheduleStart
        this.scheduleEnd := scheduleEnd
        this.colorTemperature := colorTemperature ; Integer or "" if absent
        this.sunset := sunset
        this.sunrise := sunrise
        this.previewing := previewing
        this.unknowns := unknowns
    }

    static Decode(bytes) {
        decoded := CloudStoreEnvelope.Decode(bytes)
        reader := BondReader(decoded.payload)
        reader.ReadMarshaledHeader()

        scheduleEnabled := false
        onSunSchedule := true
        scheduleStart := { hour: 0, minute: 0 }
        scheduleEnd := { hour: 0, minute: 0 }
        colorTemperature := ""
        sunset := { hour: 0, minute: 0 }
        sunrise := { hour: 0, minute: 0 }
        previewing := false
        unknowns := []

        reader.ReadFields(ReadField)
        reader.ExpectEnd()
        BondReader.SortUnknowns(unknowns)

        return NightLightSettings(
            decoded.envelope,
            scheduleEnabled,
            onSunSchedule,
            scheduleStart,
            scheduleEnd,
            colorTemperature,
            sunset,
            sunrise,
            previewing,
            unknowns
        )

        ReadField(r, id, bt) {
            switch id {
                case NightLightSettings.FIELD_SCHEDULE_ENABLED:
                    BondReader.ExpectType(id, bt, BondType.BOOL)
                    scheduleEnabled := r.ReadBool()
                case NightLightSettings.FIELD_ON_SUN_SCHEDULE:
                    BondReader.ExpectType(id, bt, BondType.BOOL)
                    onSunSchedule := r.ReadBool()
                case NightLightSettings.FIELD_SCHEDULE_START:
                    scheduleStart := NightLightSettings._ReadTimeBlock(r, id, bt)
                case NightLightSettings.FIELD_SCHEDULE_END:
                    scheduleEnd := NightLightSettings._ReadTimeBlock(r, id, bt)
                case NightLightSettings.FIELD_COLOR_TEMPERATURE:
                    BondReader.ExpectType(id, bt, BondType.INT16)
                    colorTemperature := r.ReadInt16()
                case NightLightSettings.FIELD_SUNSET:
                    sunset := NightLightSettings._ReadTimeBlock(r, id, bt)
                case NightLightSettings.FIELD_SUNRISE:
                    sunrise := NightLightSettings._ReadTimeBlock(r, id, bt)
                case NightLightSettings.FIELD_PREVIEWING:
                    BondReader.ExpectType(id, bt, BondType.BOOL)
                    previewing := r.ReadBool()
                default:
                    r.CaptureUnknown(unknowns, id, bt)
            }
        }
    }

    static _ReadTimeBlock(reader, fieldId, bType) {
        BondReader.ExpectType(fieldId, bType, BondType.STRUCT)
        hour := 0
        minute := 0
        reader.ReadFields(ReadTimeField)
        if (hour < 0 || hour > 23 || minute < 0 || minute > 59)
            throw ValueError("Invalid Night Light TimeBlock: " . hour . ":" . minute)
        return { hour: hour, minute: minute }

        ReadTimeField(r, id, bt) {
            if (id == NightLightSettings.TIME_HOUR) {
                BondReader.ExpectType(id, bt, BondType.INT8)
                hour := r.ReadInt8()
            } else if (id == NightLightSettings.TIME_MINUTE) {
                BondReader.ExpectType(id, bt, BondType.INT8)
                minute := r.ReadInt8()
            } else {
                r.SkipValue(bt)
            }
        }
    }

    static _WriteTimeBlock(sw, fieldId, tb) {
        sw.Field(fieldId, BondType.STRUCT, WriteBlock)

        WriteBlock(w) {
            w.WriteStruct([], WriteBlockFields)
        }

        WriteBlockFields(blk) {
            if (tb.hour != 0)
                blk.Int8(NightLightSettings.TIME_HOUR, tb.hour)
            if (tb.minute != 0)
                blk.Int8(NightLightSettings.TIME_MINUTE, tb.minute)
        }
    }

    Encode() {
        writer := BondWriter()
        writer.WriteMarshaledHeader()
        writer.WriteStruct(this.unknowns, WriteFields)
        return this.envelope.Encode(writer.ToBytes())

        WriteFields(f) {
            if (this.scheduleEnabled)
                f.Bool(NightLightSettings.FIELD_SCHEDULE_ENABLED, true)
            if (!this.onSunSchedule)
                f.Bool(NightLightSettings.FIELD_ON_SUN_SCHEDULE, false)
            NightLightSettings._WriteTimeBlock(f, NightLightSettings.FIELD_SCHEDULE_START, this.scheduleStart)
            NightLightSettings._WriteTimeBlock(f, NightLightSettings.FIELD_SCHEDULE_END, this.scheduleEnd)
            if (this.colorTemperature != "")
                f.Int16(NightLightSettings.FIELD_COLOR_TEMPERATURE, this.colorTemperature)
            NightLightSettings._WriteTimeBlock(f, NightLightSettings.FIELD_SUNSET, this.sunset)
            NightLightSettings._WriteTimeBlock(f, NightLightSettings.FIELD_SUNRISE, this.sunrise)
            if (this.previewing)
                f.Bool(NightLightSettings.FIELD_PREVIEWING, true)
        }
    }
}

class NightLightState {
    static FIELD_STATUS           := 0
    static FIELD_TRANSITION_CAUSE := 10
    static FIELD_LAST_TRANSITION  := 20
    static FIELD_USABLE           := 30

    static STATUS_RUNNING  := 0
    static CAUSE_SCHEDULED := 0
    static CAUSE_MANUAL    := 1

    __New(envelope, status, transitionCause, lastTransition, usable, unknowns) {
        this.envelope := envelope
        this.status := status ; Integer (0 = running) or "" if off
        this.transitionCause := transitionCause
        this.lastTransition := lastTransition ; Windows FILETIME (Int64)
        this.usable := usable
        this.unknowns := unknowns
    }

    Active {
        get => this.status != ""
        set {
            if (value) {
                if (this.status == "")
                    this.status := NightLightState.STATUS_RUNNING
            } else {
                this.status := ""
            }
        }
    }

    RecordManualTransition(filetime) {
        this.transitionCause := NightLightState.CAUSE_MANUAL
        this.lastTransition := filetime
    }

    static Decode(bytes) {
        decoded := CloudStoreEnvelope.Decode(bytes)
        reader := BondReader(decoded.payload)
        reader.ReadMarshaledHeader()

        status := ""
        transitionCause := NightLightState.CAUSE_SCHEDULED
        lastTransition := 0
        usable := true
        unknowns := []

        reader.ReadFields(ReadField)
        reader.ExpectEnd()
        BondReader.SortUnknowns(unknowns)

        return NightLightState(
            decoded.envelope,
            status,
            transitionCause,
            lastTransition,
            usable,
            unknowns
        )

        ReadField(r, id, bt) {
            switch id {
                case NightLightState.FIELD_STATUS:
                    BondReader.ExpectType(id, bt, BondType.INT32)
                    status := r.ReadInt32()
                case NightLightState.FIELD_TRANSITION_CAUSE:
                    BondReader.ExpectType(id, bt, BondType.INT32)
                    transitionCause := r.ReadInt32()
                case NightLightState.FIELD_LAST_TRANSITION:
                    BondReader.ExpectType(id, bt, BondType.UINT64)
                    lastTransition := r.ReadUInt64()
                case NightLightState.FIELD_USABLE:
                    BondReader.ExpectType(id, bt, BondType.BOOL)
                    usable := r.ReadBool()
                default:
                    r.CaptureUnknown(unknowns, id, bt)
            }
        }
    }

    Encode() {
        writer := BondWriter()
        writer.WriteMarshaledHeader()
        writer.WriteStruct(this.unknowns, WriteFields)
        return this.envelope.Encode(writer.ToBytes())

        WriteFields(f) {
            if (this.status != "")
                f.Int32(NightLightState.FIELD_STATUS, this.status)
            if (this.transitionCause != NightLightState.CAUSE_SCHEDULED)
                f.Int32(NightLightState.FIELD_TRANSITION_CAUSE, this.transitionCause)
            if (this.lastTransition != 0)
                f.UInt64(NightLightState.FIELD_LAST_TRANSITION, this.lastTransition)
            if (!this.usable)
                f.Bool(NightLightState.FIELD_USABLE, false)
        }
    }
}

class NightLightRegistry {
    static HKEY_CURRENT_USER := 0x80000001
    static KEY_QUERY_VALUE   := 0x0001
    static KEY_SET_VALUE     := 0x0002
    static REG_BINARY        := 3
    static ERROR_SUCCESS     := 0
    static ERROR_MORE_DATA   := 234

    static SETTINGS_SUBKEY := "Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.settings\windows.data.bluelightreduction.settings"
    static STATE_SUBKEY    := "Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate"
    static CLOUD_SETTINGS_SUBKEY := "Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Cloud\default$windows.data.bluelightreduction.settings\windows.data.bluelightreduction.settings"
    static CLOUD_STATE_SUBKEY    := "Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Cloud\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate"
    static VALUE_NAME      := "Data"

    static ReadBytes(subkey) {
        hKey := 0
        rc := DllCall("advapi32\RegOpenKeyExW",
            "UPtr", NightLightRegistry.HKEY_CURRENT_USER,
            "Str", subkey,
            "UInt", 0,
            "UInt", NightLightRegistry.KEY_QUERY_VALUE,
            "UPtr*", &hKey,
            "Int")
        if (rc != NightLightRegistry.ERROR_SUCCESS)
            throw OSError(rc, -1, "Failed to open registry key: " . subkey)

        try {
            loop 3 {
                valType := 0
                cbData := 0
                rc := DllCall("advapi32\RegQueryValueExW",
                    "UPtr", hKey,
                    "Str", NightLightRegistry.VALUE_NAME,
                    "Ptr", 0,
                    "UInt*", &valType,
                    "Ptr", 0,
                    "UInt*", &cbData,
                    "Int")
                if (rc != NightLightRegistry.ERROR_SUCCESS)
                    throw OSError(rc, -1, "Failed to query registry value size")

                buf := Buffer(cbData, 0)
                rc := DllCall("advapi32\RegQueryValueExW",
                    "UPtr", hKey,
                    "Str", NightLightRegistry.VALUE_NAME,
                    "Ptr", 0,
                    "UInt*", &valType,
                    "Ptr", buf.Ptr,
                    "UInt*", &cbData,
                    "Int")
                if (rc == NightLightRegistry.ERROR_MORE_DATA)
                    continue
                if (rc != NightLightRegistry.ERROR_SUCCESS)
                    throw OSError(rc, -1, "Failed to read registry value")
                if (valType != NightLightRegistry.REG_BINARY)
                    throw ValueError("Unexpected registry value type: " . valType)

                arr := []
                arr.Capacity := cbData
                i := 0
                while (i < cbData) {
                    arr.Push(NumGet(buf, i, "UChar"))
                    i += 1
                }
                return arr
            }
            throw Error("Registry value changed concurrently during read")
        } finally {
            DllCall("advapi32\RegCloseKey", "UPtr", hKey)
        }
    }

    static WriteBytes(subkey, byteArr) {
        hKey := 0
        rc := DllCall("advapi32\RegOpenKeyExW",
            "UPtr", NightLightRegistry.HKEY_CURRENT_USER,
            "Str", subkey,
            "UInt", 0,
            "UInt", NightLightRegistry.KEY_SET_VALUE,
            "UPtr*", &hKey,
            "Int")
        if (rc != NightLightRegistry.ERROR_SUCCESS)
            throw OSError(rc, -1, "Failed to open registry key for write: " . subkey)

        try {
            buf := Buffer(byteArr.Length, 0)
            for idx, b in byteArr
                NumPut("UChar", b & 0xFF, buf, idx - 1)

            rc := DllCall("advapi32\RegSetValueExW",
                "UPtr", hKey,
                "Str", NightLightRegistry.VALUE_NAME,
                "UInt", 0,
                "UInt", NightLightRegistry.REG_BINARY,
                "Ptr", buf.Ptr,
                "UInt", buf.Size,
                "Int")
            if (rc != NightLightRegistry.ERROR_SUCCESS)
                throw OSError(rc, -1, "Failed to write registry value")
        } finally {
            DllCall("advapi32\RegCloseKey", "UPtr", hKey)
        }
    }
}

class NightLightController {
    static KELVIN_MIN           := 1200 ; 100% strength (warmest)
    static KELVIN_MAX           := 6500 ; 0% strength (neutral daylight)
    static KELVIN_PER_PERCENT   := 53   ; (6500 - 1200) / 100
    static PREVIEW_HOLD_MS      := 80   ; Non-blocking debounce hold (matches native slider 51-97 ms)
    static PREVIEW_SYNC_HOLD_MS := 55   ; Blocking hold for synchronous apply
    static CLEANUP_ATTEMPTS     := 3
    static READ_ATTEMPTS        := 3
    static EPOCH_DIFF_SECS      := 11644473600

    __New() {
        this.settingsWritten := 0
        this.stateWritten := 0
        this._burstActive := false
        this._burstPct := 0
        this._endPreviewFn := ObjBindMethod(this, "_OnEndPreviewTimer")
    }

    static NowFileTime() {
        ft := 0
        DllCall("kernel32\GetSystemTimeAsFileTime", "Int64*", &ft)
        return ft
    }

    static NowUnixSecs(ft := 0) {
        if (ft == 0)
            ft := NightLightController.NowFileTime()
        return (ft // 10000000) - NightLightController.EPOCH_DIFF_SECS
    }

    static PercentToKelvin(pct) {
        p := Round(pct)
        if (p < 0)
            p := 0
        else if (p > 100)
            p := 100
        return NightLightController.KELVIN_MAX - (NightLightController.KELVIN_PER_PERCENT * p)
    }

    static KelvinToPercent(kelvin) {
        if (kelvin == "")
            return 0
        p := Round((NightLightController.KELVIN_MAX - kelvin) / NightLightController.KELVIN_PER_PERCENT)
        if (p < 0)
            p := 0
        else if (p > 100)
            p := 100
        return p
    }

    ReadSettings() {
        return this._ReadDecoded(NightLightRegistry.SETTINGS_SUBKEY, (b) => NightLightSettings.Decode(b))
    }

    ReadState() {
        return this._ReadDecoded(NightLightRegistry.STATE_SUBKEY, (b) => NightLightState.Decode(b))
    }

    _ReadDecoded(subkey, decodeFn) {
        lastErr := ""
        loop NightLightController.READ_ATTEMPTS {
            try {
                raw := NightLightRegistry.ReadBytes(subkey)
                return decodeFn(raw)
            } catch as err {
                lastErr := err
            }
        }
        throw lastErr
    }

    _ReadCloudFloor(cloudSubkey) {
        try {
            raw := NightLightRegistry.ReadBytes(cloudSubkey)
            return CloudStoreEnvelope.DecodeCloudRecordTimestamp(raw)
        } catch {
            return 0
        }
    }

    WriteSettings(settings) {
        nowUnix := NightLightController.NowUnixSecs()
        cloudTs := this._ReadCloudFloor(NightLightRegistry.CLOUD_SETTINGS_SUBKEY)
        floor := this.settingsWritten
        if (cloudTs > floor)
            floor := cloudTs
        atLeast := (floor > 0) ? (floor + CloudStoreEnvelope.MIN_STEP_SECS) : 0
        modified := settings.envelope.Stamp(nowUnix, CloudStoreEnvelope.MIN_STEP_SECS, atLeast)
        NightLightRegistry.WriteBytes(NightLightRegistry.SETTINGS_SUBKEY, settings.Encode())
        this.settingsWritten := modified
        return modified
    }

    WriteState(state, nowFt := 0) {
        if (nowFt == 0)
            nowFt := NightLightController.NowFileTime()
        nowUnix := NightLightController.NowUnixSecs(nowFt)
        cloudTs := this._ReadCloudFloor(NightLightRegistry.CLOUD_STATE_SUBKEY)
        floor := this.stateWritten
        if (cloudTs > floor)
            floor := cloudTs
        atLeast := (floor > 0) ? (floor + CloudStoreEnvelope.MIN_STEP_SECS) : 0
        modified := state.envelope.Stamp(nowUnix, CloudStoreEnvelope.MIN_STEP_SECS, atLeast)
        NightLightRegistry.WriteBytes(NightLightRegistry.STATE_SUBKEY, state.Encode())
        this.stateWritten := modified
        return modified
    }

    ; Returns { active: Bool, percent: Int, sliderPercent: Int, kelvin: Int, previewing: Bool }
    GetStatus() {
        state := this.ReadState()
        settings := this.ReadSettings()
        kelvin := (settings.colorTemperature != "") ? settings.colorTemperature : NightLightController.KELVIN_MAX
        sliderPct := NightLightController.KelvinToPercent(kelvin)
        effPct := state.Active ? sliderPct : 0
        return {
            active: state.Active,
            percent: effPct,
            sliderPercent: sliderPct,
            kelvin: state.Active ? kelvin : NightLightController.KELVIN_MAX,
            previewing: settings.previewing
        }
    }

    ; Steps Night Light strength by delta (e.g. +5 or -5).
    ; Turning off == 0%, and increasing from off starts from 0% -> +delta%.
    StepStrength(delta) {
        if (this._burstActive) {
            currentPct := this._burstPct
        } else {
            st := this.GetStatus()
            currentPct := st.percent
        }

        newPct := currentPct + delta
        if (newPct < 0)
            newPct := 0
        else if (newPct > 100)
            newPct := 100

        res := this.ApplyStrength(newPct, true)
        res.previousPercent := currentPct
        return res
    }

    ; Resets Night Light strength to 0% (6500K) and turns Night Light OFF.
    ResetOff() {
        SetTimer(this._endPreviewFn, 0)
        this._burstActive := false
        this._burstPct := 0

        state := this.ReadState()
        if (state.Active) {
            nowFt := NightLightController.NowFileTime()
            state.Active := false
            state.RecordManualTransition(nowFt)
            this.WriteState(state, nowFt)
        }

        settings := this.ReadSettings()
        if (settings.colorTemperature != NightLightController.KELVIN_MAX || settings.previewing) {
            settings.colorTemperature := NightLightController.KELVIN_MAX
            settings.previewing := false
            this.WriteSettings(settings)
        }

        return {
            active: false,
            percent: 0,
            kelvin: NightLightController.KELVIN_MAX
        }
    }

    ; Applies an exact strength percentage (0..100).
    ; When pct == 0, turns Night Light off and sets slider to 0% (6500K).
    ; When pct > 0, sets Kelvin and ensures Night Light is on with a preview pulse so
    ; Windows 11 applies the new temperature immediately (even after explorer.exe restarts).
    ApplyStrength(pct, deferredPreviewEnd := true) {
        p := Round(pct)
        if (p <= 0)
            return this.ResetOff()
        if (p > 100)
            p := 100

        kelvin := NightLightController.PercentToKelvin(p)
        state := this.ReadState()
        settings := this.ReadSettings()

        if (!state.Active) {
            ; Store the target temperature while still OFF to avoid flashing an older warm value.
            if (settings.colorTemperature != kelvin || settings.previewing) {
                settings.colorTemperature := kelvin
                settings.previewing := false
                this.WriteSettings(settings)
            }

            nowFt := NightLightController.NowFileTime()
            state.Active := true
            state.RecordManualTransition(nowFt)
            this.WriteState(state, nowFt)

            ; Brief preview pulse ensures explorer.exe refreshes immediately even after a restart.
            settings := this.ReadSettings()
            settings.colorTemperature := kelvin
            settings.previewing := true
            this.WriteSettings(settings)
        } else {
            alreadyAtTarget := (settings.colorTemperature == kelvin && !settings.previewing && !this._burstActive)
            if (alreadyAtTarget) {
                return {
                    active: true,
                    percent: p,
                    kelvin: kelvin
                }
            }
            if (settings.colorTemperature != kelvin || !settings.previewing) {
                settings.colorTemperature := kelvin
                settings.previewing := true
                this.WriteSettings(settings)
            }
        }

        if (deferredPreviewEnd) {
            this._burstActive := true
            this._burstPct := p
            SetTimer(this._endPreviewFn, -NightLightController.PREVIEW_HOLD_MS)
        } else {
            SetTimer(this._endPreviewFn, 0)
            this._burstActive := false
            this._burstPct := p
            Sleep(NightLightController.PREVIEW_SYNC_HOLD_MS)
            this.ClearPreview()
        }

        return {
            active: true,
            percent: p,
            kelvin: kelvin
        }
    }

    _OnEndPreviewTimer() {
        this._burstActive := false
        try {
            this.ClearPreview()
        }
    }

    ClearPreview() {
        lastErr := ""
        loop NightLightController.CLEANUP_ATTEMPTS {
            try {
                settings := this.ReadSettings()
                if (!settings.previewing)
                    return true
                settings.previewing := false
                this.WriteSettings(settings)
                return true
            } catch as err {
                lastErr := err
            }
        }
        if (IsObject(lastErr))
            throw lastErr
        return false
    }

    CleanupLeftoverPreview() {
        SetTimer(this._endPreviewFn, 0)
        this._burstActive := false
        try {
            this.ClearPreview()
        }
    }
}
