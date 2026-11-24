; Живий тест LayoutFixer: «набирає» слова так, ніби це робить людина, і перевіряє, що вийшло у вікні.
; LayoutFixer.ahk має бути запущений з ignore_injected=0 у settings.ini: тест друкує програмно,
; а з увімкненим фільтром LayoutFixer такі натискання пропускає.
; Тест друкує справжні натискання в активне вікно: не запускайте його, поки самі працюєте за комп'ютером.
; Сценарії 12 і 13 розраховують на фрагмент ;thx зі зразка snippets.default.ini.
; Запуск: AutoHotkey64.exe e2e-test.ahk <файл результату> <gui|chrome> [сценарії через кому]
;   gui    - власне віконце з полем вводу
;   chrome - вікно Chrome із заголовком LFTEST[...] (сторінка e2e-page.html, її треба відкрити заздалегідь)
#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
#WinActivateForce
SendLevel(1)          ; щоб LayoutFixer бачив ці натискання як справжні
SetKeyDelay(25, 5)
SetTitleMatchMode(2)

outFile := A_Args.Length ? A_Args[1] : A_ScriptDir "\e2e-result.txt"
global MODE := A_Args.Length >= 2 ? A_Args[2] : "gui"
only := A_Args.Length >= 3 ? "," A_Args[3] "," : ""
global KEYMAP := Map(), HKL := Map(), OUTTXT := "", ABORT := false, TARGET := 0, ui := 0, ed := 0, pw := 0

; Помилку в самому тесті записуємо в результат і виходимо, а не показуємо вікно з помилкою.
OnError(TestError)
TestError(e, mode) {
    Finish("ERROR: " e.Message " (рядок " e.Line ")")
    return true
}

Loop Parse FileRead(A_ScriptDir "\..\model\layout.tsv", "UTF-8"), "`n", "`r" {
    if A_LoopField = ""
        continue
    f := StrSplit(A_LoopField, "`t")
    if f[1] != "0409"
        continue
    KEYMAP[Chr(Integer("0x" f[3]))] := ["sc0" f[2], false]
    KEYMAP[Chr(Integer("0x" f[4]))] := ["sc0" f[2], true]
}
n := DllCall("GetKeyboardLayoutList", "int", 0, "ptr", 0)
buf := Buffer(A_PtrSize * n, 0)
DllCall("GetKeyboardLayoutList", "int", n, "ptr", buf)
Loop n {
    h := NumGet(buf, (A_Index - 1) * A_PtrSize, "ptr")
    if ((h & 0xFFFF) & 0x3FF) = 0x09
        HKL["en"] := h
    else if (h & 0xFFFF) = 0x422
        HKL["uk"] := h
}

; Чекаємо, поки людина кілька секунд нічого не натискає, щоб не забирати фокус посеред її роботи.
waited := 0
while A_TimeIdle < 4000 {
    Sleep(250)
    waited += 250
    if waited > 150000
        Finish("BUSY: за 150 секунд не знайшлося паузи в роботі, тест не запускався")
}

if MODE = "chrome" {
    Run('chrome.exe --new-window "file:///' StrReplace(A_ScriptDir, "\", "/") '/e2e-page.html"')
    TARGET := WinWait("LFTEST[ ahk_exe chrome.exe", , 8)
    if !TARGET
        Finish("NOWINDOW: тестова сторінка в Chrome не відкрилася")
} else {
    ui := Gui("+AlwaysOnTop", "LayoutFixer: тест (закриється сам)")
    ui.SetFont("s12")
    ed := ui.AddEdit("w560 r3")
    pw := ui.AddEdit("w560 Password")
    ui.Show("x80 y80")
    TARGET := ui.Hwnd
}
gotFocus := false
Loop 6 {
    WinActivate("ahk_id " TARGET)
    if WinWaitActive("ahk_id " TARGET, , 0.5) {
        gotFocus := true
        break
    }
    if A_Index = 3 {
        ; Windows не віддає фокус фоновим програмам; згорнути й розгорнути вікно зазвичай допомагає
        WinMinimize("ahk_id " TARGET)
        WinRestore("ahk_id " TARGET)
    }
}
if !gotFocus
    Finish("NOFOCUS: тестове вікно не отримало фокус")
if MODE = "chrome" {
    ; клацаємо в середину сторінки, щоб курсор точно стояв у полі
    WinGetClientPos(, , &cw, &ch, "ahk_id " TARGET)
    CoordMode("Mouse", "Client")
    Click(cw // 2, ch // 2)
    Sleep(300)
}

Scenario("1 uk-in-en", "en", "ghbdsn zr cghfdb ", "привіт як справи ", "uk")
Scenario("2 en-in-uk", "uk", "hello world ", "hello world ", "en")
Scenario("3 en-in-en", "en", "hello world this is fine ", "hello world this is fine ", "en")
Scenario("4 uk-in-uk", "uk", "ghbdsn zr cghfdb ", "привіт як справи ", "uk")
Scenario("5 short-before", "en", "z levf./ ", "я думаю. ", "uk")
Scenario("6 capital", "en", "Lj,hjuj lyz? ", "Доброго дня, ", "uk")
Scenario("6a single-word", "en", "ghbdsn", "привіт", "uk")
Scenario("6b single-word-uk", "uk", "hello", "hello", "en")
SetKeyDelay(0, 0)
Scenario("7 fast", "en", "ghbdsn zr cghfdb ", "привіт як справи ", "uk")
Scenario("8 fast-en-in-uk", "uk", "thanks for your help ", "thanks for your help ", "en")
SetKeyDelay(25, 5)
Scenario("10 manual", "en", "hello{Pause}", "руддщ", "uk")
Scenario("12 snippet", "en", ";thx", "Дякую! Гарного дня.", "")
Scenario("13 snippet-uk", "uk", ";thx", "Дякую! Гарного дня.", "")
if MODE = "gui"
    Scenario("14 password", "en", "ghbdsn zr ", "ghbdsn zr ", "en", true)
Scenario("15 mixed", "en", "ok ghbdsn ", "ok привіт ", "uk")
Scenario("16 backspace", "en", "ghbt{BS}dsn ", "привіт ", "uk")
Scenario("18 digits-revert", "en", "ghbdsn123 ", "ghbdsn123 ", "en")
Scenario("19 erase-retype", "en", "ghbdsn{BS}{BS}{BS}{BS}{BS}{BS}hello ", "hello ", "en")
if MODE = "chrome"
    OmniScenario("20 omnibox", "en", "ghbdsn", "привіт")
Finish("")

; Адресний рядок Chrome: там є автопідстановка, яка заважає стирати набране.
OmniScenario(name, layout, keys, expected) {
    global ABORT
    if ABORT || (only != "" && !InStr(only, "," StrSplit(name, " ")[1] ","))
        return
    if !Guard()
        return
    SendEvent("{F6}")           ; фокус в адресний рядок, уміст виділено
    Sleep(500)
    SendEvent("{BS}")
    PostMessage(0x50, 0, HKL[layout], , "ahk_id " TARGET)
    Sleep(300)
    SetKeyDelay(140, 10)        ; темп людини, щоб підказка встигала з'являтися
    Loop Parse keys {
        if !Guard()
            return
        if KEYMAP.Has(A_LoopField)
            SendEvent("{" KEYMAP[A_LoopField][1] "}")
    }
    SetKeyDelay(25, 5)
    Sleep(900)
    info := FocusedInfo()
    ; прибираємо за собою: чистимо рядок і повертаємо фокус на сторінку
    SetKeyDelay(0, 0)
    SendEvent("{Del}{BS 40}{Esc}{Esc}")
    SetKeyDelay(25, 5)
    ; автопідстановка після слова допустима: порівнюємо лише початок
    ok := SubStr(info.value, 1, StrLen(expected)) == expected
    Rec(name, ok ? "PASS" : "FAIL", "got=[" info.value "] class=" info.cls " layout=" CurLayout() (ok ? "" : " expected to start with [" expected "]"))
}

FocusedInfo() {
    res := { value: "", cls: "" }
    try {
        uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
        el := 0
        ComCall(8, uia, "ptr*", &el)
        if el {
            res.cls := UiaStr(el, 30012)
            res.value := UiaStr(el, 30045)
            ObjRelease(el)
        }
    }
    return res
}

UiaStr(el, propId) {
    v := Buffer(24, 0)
    ComCall(10, el, "int", propId, "ptr", v)
    s := ""
    if NumGet(v, 0, "ushort") = 8 && (p := NumGet(v, 8, "ptr"))
        s := StrGet(p, "UTF-16")
    DllCall("oleaut32\VariantClear", "ptr", v)
    return s
}

Scenario(name, layout, keys, expected, expectLayout, password := false) {
    global ABORT
    if ABORT
        return
    if only != "" && !InStr(only, "," StrSplit(name, " ")[1] ",")
        return
    if !Guard()
        return
    ClearField(password)
    PostMessage(0x50, 0, HKL[layout], , "ahk_id " TARGET)
    Sleep(300)
    if CurLayout() != layout {
        Rec(name, "SETUP", "не вдалося виставити розкладку " layout ", зараз " CurLayout())
        return
    }
    if !Guard()
        return
    SendEvent("{End}")          ; скидає буфер LayoutFixer
    Sleep(150)
    i := 1
    while i <= StrLen(keys) {
        if !Guard()
            return
        ch := SubStr(keys, i, 1)
        if ch = "{" {
            j := InStr(keys, "}", , i)
            SendEvent(SubStr(keys, i, j - i + 1))
            i := j + 1
            continue
        }
        if ch = " "
            SendEvent("{Space}")
        else if KEYMAP.Has(ch) {
            k := KEYMAP[ch]
            SendEvent(k[2] ? "{LShift down}{" k[1] "}{LShift up}" : "{" k[1] "}")
        }
        i++
    }
    Sleep(900)
    got := GetValue(password)
    lay := CurLayout()
    ok := got == expected && (expectLayout = "" || lay = expectLayout)
    Rec(name, ok ? "PASS" : "FAIL", "got=[" got "] layout=" lay (ok ? "" : " expected=[" expected "] layout=" expectLayout))
}

ClearField(password) {
    if MODE = "chrome" {
        ; без Ctrl+A: відпускання Ctrl, надіслане з AutoHotkey, інший скрипт не бачить, і Ctrl для нього «залипає»
        SendEvent("{End}")
        saved := A_KeyDelay
        SetKeyDelay(0, 0)
        SendEvent("{BS 70}")
        SetKeyDelay(saved, 5)
        Sleep(300)
        return
    }
    ctl := password ? pw : ed
    ctl.Value := ""
    ctl.Focus()
}

GetValue(password) {
    if MODE = "chrome" {
        title := WinGetTitle("ahk_id " TARGET)
        a := InStr(title, "LFTEST["), b := InStr(title, "]", , -1)
        return (a && b > a) ? SubStr(title, a + 7, b - a - 7) : "?title: " title
    }
    return (password ? pw : ed).Value
}

Guard() {
    global ABORT
    if WinActive("ahk_id " TARGET)
        return true
    ABORT := true
    Rec("guard", "ABORT", "тестове вікно втратило фокус, тест зупинено")
    return false
}

CurLayout() {
    tid := DllCall("GetWindowThreadProcessId", "ptr", TARGET, "ptr", 0, "uint")
    lang := DllCall("GetKeyboardLayout", "uint", tid, "ptr") & 0xFFFF
    return (lang & 0x3FF) = 0x09 ? "en" : lang = 0x422 ? "uk" : "?"
}

Rec(name, status, text) {
    global OUTTXT
    OUTTXT .= status "`t" name "`t" text "`n"
}

Finish(msg) {
    global OUTTXT
    if msg != ""
        OUTTXT .= msg "`n"
    if FileExist(outFile)
        FileDelete(outFile)
    FileAppend(OUTTXT, outFile, "UTF-8-RAW")
    try {
        if MODE = "chrome" && TARGET
            WinClose("ahk_id " TARGET)
        else if ui
            ui.Destroy()
    }
    ExitApp
}
