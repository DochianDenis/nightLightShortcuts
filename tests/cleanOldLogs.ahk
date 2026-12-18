#Requires AutoHotkey v2.0

; Removes testNightLight log files older than 7 days from tests\logs\.

logsDir := A_ScriptDir . "\logs"
maxAgeSeconds := 7 * 24 * 60 * 60 ; 1 week (604800 seconds)

if (!DirExist(logsDir)) {
    try FileAppend("No logs directory found: " . logsDir . "`n", "*")
    ExitApp(0)
}

nowTs := A_Now
deletedCount := 0
keptCount := 0
failedCount := 0

loop files, logsDir . "\*_testNightLight_log*" {
    effectiveTs := A_LoopFileTimeModified

    ; If filename begins with dd-MM-yyyy_HH-mm-ss, also compare its timestamp
    ; and use the older of file mtime and filename timestamp.
    if (RegExMatch(A_LoopFileName, "^(\d{2})-(\d{2})-(\d{4})_(\d{2})-(\d{2})-(\d{2})_testNightLight_log", &m)) {
        nameTs := m[3] . m[2] . m[1] . m[4] . m[5] . m[6]
        if (nameTs < effectiveTs)
            effectiveTs := nameTs
    }

    ageSeconds := DateDiff(nowTs, effectiveTs, "Seconds")
    if (ageSeconds > maxAgeSeconds) {
        try {
            FileDelete(A_LoopFileFullPath)
            deletedCount += 1
        } catch {
            failedCount += 1
        }
    } else {
        keptCount += 1
    }
}

try FileAppend(Format("Cleaned {} old log(s), kept {}, failed {}.`n", deletedCount, keptCount, failedCount), "*")
ExitApp(failedCount == 0 ? 0 : 1)
