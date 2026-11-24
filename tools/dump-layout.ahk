; Знімає з системи таблицю «клавіша -> символ» для всіх встановлених розкладок.
; Запуск: AutoHotkey64.exe dump-layout.ahk <outFile>
#Requires AutoHotkey v2.0
#NoTrayIcon

outFile := A_Args.Length ? A_Args[1] : A_ScriptDir "\layout-dump.tsv"

scList := [0x29, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D
    , 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x2B
    , 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28
    , 0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35]

n := DllCall("GetKeyboardLayoutList", "int", 0, "ptr", 0)
buf := Buffer(A_PtrSize * n, 0)
DllCall("GetKeyboardLayoutList", "int", n, "ptr", buf)

out := ""
Loop n {
    hkl := NumGet(buf, (A_Index - 1) * A_PtrSize, "ptr")
    langId := hkl & 0xFFFF
    for sc in scList {
        vk := DllCall("MapVirtualKeyExW", "uint", sc, "uint", 1, "ptr", hkl, "uint")
        plain := KeyChar(vk, sc, false, hkl)
        shifted := KeyChar(vk, sc, true, hkl)
        out .= Format("{:04X}`t{:02X}`t{}`t{}`n", langId, sc, CodeList(plain), CodeList(shifted))
    }
}
if FileExist(outFile)
    FileDelete(outFile)
FileAppend(out, outFile, "UTF-8-RAW")
ExitApp

KeyChar(vk, sc, shift, hkl) {
    state := Buffer(256, 0)
    if shift
        NumPut("uchar", 0x80, state, 0x10)
    chars := Buffer(16, 0)
    r := DllCall("ToUnicodeEx", "uint", vk, "uint", sc, "ptr", state, "ptr", chars, "int", 8, "uint", 4, "ptr", hkl, "int")
    if r < 1
        return ""
    return StrGet(chars, r, "UTF-16")
}

CodeList(s) {
    r := ""
    Loop Parse, s
        r .= (r = "" ? "" : ",") Format("{:04X}", Ord(A_LoopField))
    return r
}
