; LayoutFixer: виправляє текст, набраний не в тій розкладці (англійська <-> українська),
; і вставляє готові фрагменти тексту.
;
; Як це працює
;   Скрипт стежить за клавішами поточного слова (лише в пам'яті, на диск нічого не пише).
;   Кожне слово читає двома способами: як англійське і як українське. Якщо в поточній
;   розкладці виходить нісенітниця («ghbd»), а в іншій початок справжнього слова («прив»),
;   він стирає набране, друкує правильний варіант і перемикає розкладку.
;   Рішення ухвалює за словниками частих слів і за частотами трійок літер (тека model).
;
; Налаштування: settings.ini (клавіші, програми-винятки), snippets.ini (фрагменти тексту),
; exceptions.txt (слова, які не треба виправляти; поповнюється сам, коли ви скасовуєте виправлення).

#Requires AutoHotkey v2.0
#SingleInstance Off   ; попередню копію замінюємо самі (ReplaceRunningInstance), щоб перевірочні режими її не зупиняли
Persistent
SetWorkingDir(A_ScriptDir)
Thread("Interrupt", 0)
CoordMode("ToolTip", "Screen")
CoordMode("Caret", "Screen")

global EN_LEAD := "([{<`"'"
global EN_TRAIL := ".,;:!?)]}>`"'"
global M := { us2uk: Map(), uk2us: Map(), scMap: Map(), usKey: Map(), p: Map(), protected: Map(), learned: [], hkl: Map() }
global CFG := { auto: true, hotkeyConvert: "Pause", doubleShift: true, hotkeyToggle: "^!k", tooltip: true, passwordCheck: true, ignoreInjected: true, exclude: Map() }
global G := { queue: [], busy: false, tokens: [], cur: NewToken(), epoch: 0, hwnd: 0, allowed: true
    , mods: Map(), shiftAlone: false, shiftT: 0, lastTap: 0, last: 0, forced: 0, snips: Map(), snipsWord: Map(), ih: 0, fixes: 0, physKeys: 0, injKeys: 0
    , diag: [], cnt: Map(), busySince: 0, switchSeq: 0, exe: "", started: FormatTime(, "yyyy-MM-dd HH:mm:ss") }
global SIM := 0   ; лише для /simtest: уявний екран замість справжніх вікон

LoadModel()

; Режим самоперевірки: LayoutFixer.ahk /selftest <вхідний файл> <вихідний файл>
if A_Args.Length >= 3 && A_Args[1] = "/selftest" {
    SelfTest(A_Args[2], A_Args[3])
    ExitApp
}

; Режим імітації: LayoutFixer.ahk /simtest <вихідний файл>. Проганяє сценарії набору без справжніх натискань.
if A_Args.Length >= 2 && A_Args[1] = "/simtest" {
    ; фрагменти для сценаріїв задаємо тут, щоб перевірка не залежала від власного snippets.ini
    G.snips[";thx"] := "Дякую! Гарного дня."
    G.snipsWord["cbn"] := "example.com/cabinet"
    FindLayouts()
    SimTest(A_Args[2])
    ExitApp
}

ReplaceRunningInstance()
OnError(LogError)
EnsureUserFiles()
LoadSettings()
LoadSnippets()
LoadExceptions()
FindLayouts()
BuildTray()
OnMessage(0x8001, DumpDiagMsg)   ; зовнішній запит «збережи діагностику у diag.txt»
StartHook()
SetTimer(WatchHook, 5000)
try ProcessSetPriority("AboveNormal")
return

; ============================================================ модель

LoadModel() {
    dir := A_ScriptDir "\model\"
    rows := Map()
    Loop Parse FileRead(dir "layout.tsv", "UTF-8"), "`n", "`r" {
        if A_LoopField = ""
            continue
        f := StrSplit(A_LoopField, "`t")
        rows[f[1] "|" f[2]] := [CodesToStr(f[3]), CodesToStr(f[4])]
    }
    for key, en in rows {
        if SubStr(key, 1, 4) != "0409"
            continue
        sc := SubStr(key, 6)
        if !rows.Has("0422|" sc)
            continue
        uk := rows["0422|" sc]
        M.us2uk[en[1]] := uk[1], M.us2uk[en[2]] := uk[2]
        M.uk2us[uk[1]] := en[1], M.uk2us[uk[2]] := en[2]
        M.scMap[Integer("0x" sc)] := en
        M.usKey[en[1]] := [Integer("0x" sc), false], M.usKey[en[2]] := [Integer("0x" sc), true]
    }
    for lang in ["en", "uk"] {
        L := { tri: Map(), ctx: Map(), def: -500, words: [], short: Map() }
        Loop Parse FileRead(dir "tri-" lang ".tsv", "UTF-8"), "`n", "`r" {
            if A_LoopField = ""
                continue
            pos := InStr(A_LoopField, "`t", , -1)
            k := SubStr(A_LoopField, 1, pos - 1), v := Integer(SubStr(A_LoopField, pos + 1))
            if k == "*"
                L.def := v
            else
                L.tri[k] := v
        }
        Loop Parse FileRead(dir "ctx-" lang ".tsv", "UTF-8"), "`n", "`r" {
            if A_LoopField = ""
                continue
            pos := InStr(A_LoopField, "`t", , -1)
            L.ctx[SubStr(A_LoopField, 1, pos - 1)] := Integer(SubStr(A_LoopField, pos + 1))
        }
        Loop Parse FileRead(dir "short-" lang ".tsv", "UTF-8"), "`n", "`r" {
            if A_LoopField = ""
                continue
            pos := InStr(A_LoopField, "`t", , -1)
            L.short[SubStr(A_LoopField, 1, pos - 1)] := Float(SubStr(A_LoopField, pos + 1))
        }
        L.words := StrSplit(RTrim(FileRead(dir "words-" lang ".txt", "UTF-8"), "`r`n"), "`n", "`r")
        M.%lang% := L
    }
    Loop Parse FileRead(dir "params.tsv", "UTF-8"), "`n", "`r" {
        if A_LoopField = ""
            continue
        f := StrSplit(A_LoopField, "`t")
        M.p[f[1]] := Float(f[2])
    }
    Loop Parse FileRead(dir "protected.txt", "UTF-8"), "`n", "`r" {
        if A_LoopField != ""
            M.protected[A_LoopField] := true
    }
}

CodesToStr(s) {
    r := ""
    for h in StrSplit(Trim(s), ",")
        if h != ""
            r .= Chr(Integer("0x" h))
    return r
}

; ============================================================ розпізнавач (повторює tools/lib.js)

ToUk(us) {
    r := ""
    Loop Parse us
        r .= M.us2uk.Get(A_LoopField, A_LoopField)
    return r
}

ToUs(s) {
    r := ""
    Loop Parse s
        r .= M.uk2us.Get(A_LoopField, A_LoopField)
    return r
}

IsLetter(lang, ch) {
    c := Ord(ch)
    if lang = "en"
        return c >= 97 && c <= 122
    return (c >= 0x430 && c <= 0x449) || c = 0x44C || c = 0x44E || c = 0x44F || c = 0x454 || c = 0x456 || c = 0x457 || c = 0x491
}

; Ядро слова без розділових знаків по краях. valid = false, якщо всередині лишилося щось, крім літер і апострофа,
; або якщо на краях англійського слова стоять знаки, яких в англійському тексті там не буває («,elm» = «будь»).
Core(s, lang) {
    n := StrLen(s), a := 1, b := n
    while a <= b && !IsLetter(lang, SubStr(s, a, 1))
        a++
    while b >= a && !IsLetter(lang, SubStr(s, b, 1))
        b--
    c := SubStr(s, a, b - a + 1)
    valid := true
    Loop Parse c {
        if !IsLetter(lang, A_LoopField) && A_LoopField != "'" {
            valid := false
            break
        }
    }
    if valid && lang = "en" {
        Loop a - 1 {
            if !InStr(EN_LEAD, SubStr(s, A_Index, 1), true) {
                valid := false
                break
            }
        }
        i := b + 1
        while valid && i <= n {
            if !InStr(EN_TRAIL, SubStr(s, i, 1), true)
                valid := false
            i++
        }
    }
    return { s: c, valid: valid }
}

LowerBound(arr, key) {
    lo := 1, hi := arr.Length + 1
    while lo < hi {
        mid := (lo + hi) >> 1
        if StrCompare(arr[mid], key, true) < 0
            lo := mid + 1
        else
            hi := mid
    }
    return lo
}

IsKnown(lang, w) {
    arr := M.%lang%.words
    i := LowerBound(arr, w)
    return i <= arr.Length && arr[i] == w
}

HasPrefix(lang, w) {
    arr := M.%lang%.words
    i := LowerBound(arr, w)
    return i <= arr.Length && SubStr(arr[i], 1, StrLen(w)) == w
}

ShortPpm(lang, w) => M.%lang%.short.Get(w, 0)

; Виняток: слово зі списку, або довше слово, що починається з винятку, або (поки слово ще набирається) початок винятку.
IsException(w, final) {
    if M.protected.Has(w)
        return true
    for e in M.learned
        if w == e || (StrLen(e) >= 4 && SubStr(w, 1, StrLen(e)) == e) || (!final && SubStr(e, 1, StrLen(w)) == w)
            return true
    return false
}

Score(lang, w, final, &avg, &minLp) {
    L := M.%lang%
    seq := "^^" w (final ? "$" : "")
    n := StrLen(seq) - 2, sum := 0, minLp := 0
    Loop n {
        t := SubStr(seq, A_Index, 3)
        if L.tri.Has(t)
            lp := L.tri[t]
        else if L.ctx.Has(SubStr(t, 1, 2))
            lp := L.ctx[SubStr(t, 1, 2)]
        else
            lp := L.def
        sum += lp
        if lp < minLp
            minLp := lp
    }
    avg := n > 0 ? sum / n : 0
}

; us: слово в «американському» записі клавіш; cur: поточна розкладка ("en" або "uk");
; final: слово завершене пробілом; ctxConfident: попереднє слово впевнено належить поточній розкладці.
; Повертає "switch", "keep", "pending", "unsure" або "skip".
Verdict(us, cur, final, ctxConfident := false) {
    p := M.p
    if RegExMatch(us, "[0-9]")
        return "skip"
    letters := RegExReplace(us, "[^a-zA-Z]")
    allCaps := StrLen(letters) >= 2 && letters == StrUpper(letters)
    if !allCaps && RegExMatch(letters, "[a-z]") && RegExMatch(SubStr(letters, 2), "[A-Z]")
        return "skip"
    alt := cur = "en" ? "uk" : "en"
    uk := ToUk(us)
    sCur := StrLower(cur = "en" ? us : uk)
    sAlt := StrLower(cur = "en" ? uk : us)
    cCur := Core(sCur, cur), cAlt := Core(sAlt, alt)
    curLen := cCur.valid ? StrLen(cCur.s) : 0
    if !cAlt.valid || cAlt.s == "" {
        if !final
            return "unsure"
        return (curLen > 0 && (IsKnown(cur, cCur.s) || ShortPpm(cur, cCur.s) >= p["shortMinPpm"])) ? "keep" : "skip"
    }
    L := StrLen(cAlt.s)
    if allCaps && L < 5
        return "skip"
    exc := curLen > 0 && IsException(cCur.s, final)

    if L <= 3 {
        if !final
            return "unsure"
        fa := ShortPpm(alt, cAlt.s)
        fc := curLen > 0 ? ShortPpm(cur, cCur.s) : 0
        ; Після слова, яке впевнено належить поточній розкладці, вимоги суворіші, але виправлення не вимкнене:
        ; людина могла перейти на іншу мову посеред тексту й не перемкнути розкладку.
        minPpm := ctxConfident ? p["shortMinPpmCtx"] : (L = 1 ? p["shortMinPpm1"] : p["shortMinPpm"])
        ratio := ctxConfident ? p["shortRatioCtx"] : p["shortRatio"]
        strongAlt := fa >= minPpm && fa >= ratio * Max(fc, p["shortFloorPpm"])
        if strongAlt && !exc
            return "switch"
        if fc >= p["shortMinPpm"] && fc >= p["shortRatio"] * Max(fa, p["shortFloorPpm"])
            return "keep"
        ; "pending": саме слово нічого не доводить, але в іншій розкладці воно існує.
        ; Якщо наступне слово виявиться набраним не в тій розкладці, виправимо й це.
        return fa >= p["pendingMinPpm"] ? "pending" : "unsure"
    }
    if exc
        return final ? "keep" : "unsure"

    if curLen >= 4 {
        if (final ? IsKnown(cur, cCur.s) : HasPrefix(cur, cCur.s))
            return final ? "keep" : "unsure"
    } else if curLen >= 1 && ShortPpm(cur, cCur.s) >= p["shortMinPpm"] {
        return final ? "keep" : "unsure"
    }
    if !final && L < p["minLenMid"]
        return "unsure"
    altOk := final ? IsKnown(alt, cAlt.s) : HasPrefix(alt, cAlt.s)
    Score(alt, cAlt.s, final, &saAvg, &saMin)
    if curLen > 0
        Score(cur, cCur.s, final, &scAvg, &scMin)
    else
        scAvg := p["invalidScore"]
    d := saAvg - scAvg
    if altOk {
        if d >= (final ? p["dKnownFinal"] : (L = 4 ? p["dKnown4"] : p["dKnown"]))
            return "switch"
    } else if L >= (final ? p["minLenNgramFinal"] : p["minLenNgram"]) && saAvg >= p["aMinNgram"] && saMin >= p["mMinNgram"] && d >= p["dNgram"] {
        return "switch"
    }
    if !final
        return "unsure"
    return scAvg >= p["keepAvg"] ? "keep" : "unsure"
}

SelfTest(inFile, outFile) {
    out := ""
    Loop Parse FileRead(inFile, "UTF-8"), "`n", "`r" {
        if A_LoopField = ""
            continue
        f := StrSplit(A_LoopField, "`t")
        out .= Verdict(f[1], f[2], f[3] = "1", f[4] = "1") "`n"
    }
    if FileExist(outFile)
        FileDelete(outFile)
    FileAppend(out, outFile, "UTF-8-RAW")
}

; ============================================================ налаштування

; Закриває раніше запущену копію цього самого скрипта (те, що робить #SingleInstance Force).
; Робимо це самі й лише при звичайному запуску: /selftest і /simtest не повинні зупиняти робочу копію.
ReplaceRunningInstance() {
    DetectHiddenWindows(true)
    for hwnd in WinGetList(A_ScriptFullPath " ahk_class AutoHotkey") {
        if hwnd = A_ScriptHwnd
            continue
        try {
            pid := WinGetPID("ahk_id " hwnd)
            PostMessage(0x10, 0, 0, , "ahk_id " hwnd)   ; WM_CLOSE
            if !WinWaitClose("ahk_id " hwnd, , 2)
                ProcessClose(pid)
        }
    }
    DetectHiddenWindows(false)
}

; settings.ini і snippets.ini належать користувачеві й у репозиторій не входять. При першому запуску
; створюємо їх зі зразків *.default.ini, тому оновлення скрипта не затирає чужі налаштування.
EnsureUserFiles() {
    for name in ["settings", "snippets"] {
        target := A_ScriptDir "\" name ".ini", sample := A_ScriptDir "\" name ".default.ini"
        if !FileExist(target) && FileExist(sample)
            try FileCopy(sample, target)
    }
}

ParseIni(file) {
    res := Map()
    if !FileExist(file)
        return res
    section := ""
    Loop Parse FileRead(file, "UTF-8"), "`n", "`r" {
        line := Trim(A_LoopField)
        if line = "" || SubStr(line, 1, 1) = "#"
            continue
        if SubStr(line, 1, 1) = "[" && SubStr(line, -1) = "]" && !InStr(line, "=") {
            section := StrLower(SubStr(line, 2, -1))
            if !res.Has(section)
                res[section] := []
            continue
        }
        pos := InStr(line, "=", , 2)
        if !pos || section = ""
            continue
        res[section].Push([Trim(SubStr(line, 1, pos - 1)), Trim(SubStr(line, pos + 1))])
    }
    return res
}

Unescape(s) {
    s := StrReplace(s, "\\", Chr(1))
    s := StrReplace(s, "\n", "`n")
    s := StrReplace(s, "\t", "`t")
    return StrReplace(s, Chr(1), "\")
}

LoadSettings() {
    ini := ParseIni(A_ScriptDir "\settings.ini")
    if ini.Has("general") {
        for kv in ini["general"] {
            k := StrLower(kv[1]), v := kv[2]
            switch k {
                case "auto": CFG.auto := v != "0"
                case "hotkey_convert": CFG.hotkeyConvert := v
                case "double_shift": CFG.doubleShift := v != "0"
                case "hotkey_toggle": CFG.hotkeyToggle := v
                case "tooltip": CFG.tooltip := v != "0"
                case "password_check": CFG.passwordCheck := v != "0"
                case "ignore_injected": CFG.ignoreInjected := v != "0"
            }
        }
    }
    if ini.Has("exclude") {
        for kv in ini["exclude"]
            for name in StrSplit(kv[2], ",")
                if Trim(name) != ""
                    CFG.exclude[StrLower(Trim(name))] := true
    }
    if CFG.hotkeyConvert != "" {
        try Hotkey(CFG.hotkeyConvert, (*) => Enqueue({ k: "manual" }))
        catch
            Notify("Не вдалося призначити клавішу «" CFG.hotkeyConvert "» (settings.ini, hotkey_convert).")
    }
    if CFG.hotkeyToggle != "" {
        try Hotkey(CFG.hotkeyToggle, (*) => ToggleAuto())
        catch
            Notify("Не вдалося призначити клавішу «" CFG.hotkeyToggle "» (settings.ini, hotkey_toggle).")
    }
    Hotkey("~*LButton", (*) => Enqueue({ k: "reset" }))
    Hotkey("~*RButton", (*) => Enqueue({ k: "reset" }))
    Hotkey("~*MButton", (*) => Enqueue({ k: "reset" }))
}

LoadSnippets() {
    ini := ParseIni(A_ScriptDir "\snippets.ini")
    if ini.Has("abbreviations") {
        for kv in ini["abbreviations"] {
            abbr := kv[1]
            if abbr = "" || kv[2] = ""
                continue
            ; скорочення зберігаємо як послідовність клавіш, тому воно спрацьовує в будь-якій розкладці;
            ; якщо його записано кирилицею («жпошта»), переводимо в клавіші
            ; Скорочення, що починається з літери чи цифри («cbn»), спрацьовує лише як окреме слово, після пробілу.
            ; Скорочення, що починається зі знака («;mail»), спрацьовує одразу.
            wordLike := RegExMatch(abbr, "^[\p{L}\p{N}]")
            if RegExMatch(abbr, "[\x{400}-\x{4FF}]")
                abbr := ToUs(abbr)
            if wordLike
                G.snipsWord[abbr] := Unescape(kv[2])
            else
                G.snips[abbr] := Unescape(kv[2])
        }
    }
    if ini.Has("hotkeys") {
        for kv in ini["hotkeys"] {
            if kv[1] = "" || kv[2] = ""
                continue
            try Hotkey(kv[1], SnippetHotkey.Bind(Unescape(kv[2])))
            catch
                Notify("Не вдалося призначити клавішу «" kv[1] "» (snippets.ini).")
        }
    }
}

SnippetHotkey(text, *) {
    SendText(text)
    Enqueue({ k: "reset" })
}

IsSnippetPrefix(us) {
    for abbr in G.snips
        if SubStr(abbr, 1, StrLen(us)) == us
            return true
    for abbr in G.snipsWord
        if SubStr(abbr, 1, StrLen(us)) == us
            return true
    return false
}

LoadExceptions() {
    file := A_ScriptDir "\exceptions.txt"
    if !FileExist(file)
        return
    Loop Parse FileRead(file, "UTF-8"), "`n", "`r" {
        w := StrLower(Trim(A_LoopField))
        if w != "" && SubStr(w, 1, 1) != "#"
            M.learned.Push(w)
    }
}

FindLayouts() {
    n := DllCall("GetKeyboardLayoutList", "int", 0, "ptr", 0)
    buf := Buffer(A_PtrSize * n, 0)
    DllCall("GetKeyboardLayoutList", "int", n, "ptr", buf)
    Loop n {
        hkl := NumGet(buf, (A_Index - 1) * A_PtrSize, "ptr")
        lang := hkl & 0xFFFF
        if (lang & 0x3FF) = 0x09 && !M.hkl.Has("en")
            M.hkl["en"] := hkl
        else if lang = 0x422 && !M.hkl.Has("uk")
            M.hkl["uk"] := hkl
    }
    if !M.hkl.Has("en") || !M.hkl.Has("uk")
        Notify("Не знайдено англійську або українську розкладку: автовиправлення не працюватиме.")
}

; ============================================================ меню в треї

BuildTray() {
    A_TrayMenu.Delete()
    A_TrayMenu.Add("Автовиправлення розкладки", (*) => ToggleAuto())
    A_TrayMenu.Add()
    A_TrayMenu.Add("Фрагменти тексту (snippets.ini)", (*) => Run('notepad.exe "' A_ScriptDir '\snippets.ini"'))
    A_TrayMenu.Add("Налаштування (settings.ini)", (*) => Run('notepad.exe "' A_ScriptDir '\settings.ini"'))
    A_TrayMenu.Add("Винятки (exceptions.txt)", (*) => OpenExceptions())
    A_TrayMenu.Add()
    A_TrayMenu.Add("Статистика", (*) => ShowStats())
    A_TrayMenu.Add("Діагностика (diag.txt)", (*) => Run('notepad.exe "' DumpDiag() '"'))
    A_TrayMenu.Add("Запускати разом із Windows", (*) => ToggleAutostart())
    A_TrayMenu.Add("Перезапустити (застосувати зміни)", (*) => Reload())
    A_TrayMenu.Add("Вийти", (*) => ExitApp())
    A_TrayMenu.Default := "Автовиправлення розкладки"
    UpdateTray()
}

UpdateTray() {
    if CFG.auto
        A_TrayMenu.Check("Автовиправлення розкладки")
    else
        A_TrayMenu.Uncheck("Автовиправлення розкладки")
    if FileExist(A_Startup "\LayoutFixer.lnk")
        A_TrayMenu.Check("Запускати разом із Windows")
    else
        A_TrayMenu.Uncheck("Запускати разом із Windows")
    A_IconTip := "LayoutFixer: автовиправлення " (CFG.auto ? "увімкнено" : "вимкнено")
}

; Рядок для діагностики в меню трею: скільки натискань скрипт вважає справжніми, скільки програмними, скільки слів виправив.
ShowStats() {
    MsgBox("Справжніх натискань: " G.physKeys "`nПрограмних (пропущено): " G.injKeys "`nВиправлень: " G.fixes, "LayoutFixer", "Iconi")
}

ToggleAuto() {
    CFG.auto := !CFG.auto
    UpdateTray()
    ShowTip("Автовиправлення " (CFG.auto ? "увімкнено" : "вимкнено"), 1200)
}

ToggleAutostart() {
    lnk := A_Startup "\LayoutFixer.lnk"
    if FileExist(lnk)
        FileDelete(lnk)
    else
        FileCreateShortcut(A_ScriptFullPath, lnk, A_ScriptDir)
    UpdateTray()
}

OpenExceptions() {
    file := A_ScriptDir "\exceptions.txt"
    if !FileExist(file)
        FileAppend("# Слова, які не треба виправляти автоматично. По одному в рядку.`n", file, "UTF-8")
    Run('notepad.exe "' file '"')
}

Notify(text) {
    try TrayTip(text, "LayoutFixer")
}

LogError(e, mode) {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " e.Message " (" e.What ", рядок " e.Line ")`n", A_ScriptDir "\error.log", "UTF-8")
    G.busy := false
    return true
}

ShowTip(text, ms := 900) {
    if !CFG.tooltip
        return
    try {
        if CaretGetPos(&cx, &cy)
            ToolTip(text, cx, cy + 26)
        else
            ToolTip(text)
    } catch {
        ToolTip(text)
    }
    SetTimer(HideTip, -ms)
}

HideTip() => ToolTip()

; ============================================================ перехоплення клавіш

StartHook() {
    ih := InputHook("V I L0")
    ih.KeyOpt("{All}", "N")
    ih.OnKeyDown := OnDown
    ih.OnKeyUp := OnUp
    ih.Start()
    G.ih := ih
}

WatchHook() {
    if G.ih && !G.ih.InProgress {
        G.ih.Start()
        Diag("hook", "restarted")
    }
    ; Запобіжник: якщо обробка черги зависла, скидаємо її, щоб скрипт не замовк назавжди.
    if G.busy && A_TickCount - G.busySince > 15000 {
        G.queue := [], G.busy := false
        ResetBuf()
        Diag("busy", "stuck for 15 s, reset")
    }
}

DumpDiagMsg(wParam, lParam, msg, hwnd) {
    DumpDiag()
    return 1
}

OnDown(ih, vk, sc) {
    if Injected() {
        Enqueue({ k: "reset" })
        return
    }
    Enqueue({ k: "d", vk: vk, sc: sc, t: A_TickCount })
}

; Відпускання клавіш не фільтруємо ніколи: якщо пропустити відпускання Ctrl чи Shift, утриманих довше
; 0,15 с, скрипт вважатиме клавішу затиснутою й ігноруватиме набір.
OnUp(ih, vk, sc) {
    Enqueue({ k: "u", vk: vk, sc: sc, t: A_TickCount })
}

; Натискання, які «друкує» інша програма (автонабір KeePassXC, віддалене керування), не аналізуємо:
; інакше скрипт міг би «виправити» пароль, який менеджер паролів саме вводить.
; Ознака: клавіша прийшла, а фізичну клавіатуру щойно ніхто не чіпав.
Injected() {
    if !CFG.ignoreInjected
        return false
    if A_TimeIdleKeyboard <= 150 {
        G.physKeys += 1
        return false
    }
    G.injKeys += 1
    ; Запобіжник: якщо жодне натискання не розпізнано як справжнє, ознака на цьому комп'ютері не працює. Вимикаємо фільтр.
    if G.physKeys = 0 && G.injKeys > 300 {
        CFG.ignoreInjected := false
        Notify("Фільтр програмних натискань вимкнено: він не розпізнає справжню клавіатуру.")
        return false
    }
    return true
}

; Усі події йдуть через одну чергу й обробляються по одній, у порядку надходження.
Enqueue(ev) {
    G.queue.Push(ev)
    if G.busy
        return
    G.busy := true, G.busySince := A_TickCount
    try {
        while G.queue.Length
            Handle(G.queue.RemoveAt(1), false)
    } finally {
        G.busy := false
    }
}

Handle(ev, quiet) {
    switch ev.k {
        case "d": KeyDown(ev, quiet)
        case "u": KeyUp(ev, quiet)
        case "reset":
            ResetBuf()
            G.shiftAlone := false, G.lastTap := 0
        case "manual":
            if !quiet
                Manual()
        case "sync":
            ev.fn.Call()
    }
}

NewToken() => { us: "", sep: "", status: "", noAuto: false, fixed: false }

ResetBuf() {
    G.tokens := [], G.cur := NewToken(), G.epoch += 1
}

IsMod(vk) => vk = 0x10 || vk = 0x11 || vk = 0x12 || (vk >= 0xA0 && vk <= 0xA5) || vk = 0x5B || vk = 0x5C
IsShift(vk) => vk = 0x10 || vk = 0xA0 || vk = 0xA1

ShiftDown() => G.mods.Has(0xA0) || G.mods.Has(0xA1) || G.mods.Has(0x10)

OtherModDown() {
    for vk in G.mods
        if !IsShift(vk)
            return true
    return false
}

SyncMods() {
    G.mods := Map()
    for vk in [0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0x5B, 0x5C]
        if DllCall("GetAsyncKeyState", "int", vk, "short") & 0x8000
            G.mods[vk] := A_TickCount
}

; Відпускання Ctrl, Alt, Win чи Shift скрипт іноді не бачить: після Win+L (екран блокування), Ctrl+Alt+Del,
; вікон із правами адміністратора. Тоді клавіша лишалася б «затиснутою» в пам'яті скрипта, і він мовчки
; пропускав би весь набір як комбінації клавіш. Тому «затиснуту» довше 1,5 с клавішу звіряємо із системою.
DropStaleMods(now) {
    stale := []
    for vk, t in G.mods
        if now - t > 1500 && !(DllCall("GetAsyncKeyState", "int", vk, "short") & 0x8000)
            stale.Push(vk)
    for vk in stale {
        G.mods.Delete(vk)
        Diag("stale-mod", Format("vk{:02X} dropped", vk))
    }
}

; ---------- діагностика: останні події без жодного набраного символу (лише довжини слів і рішення)

Diag(kind, info := "") {
    G.diag.Push(FormatTime(, "HH:mm:ss") " " kind " " info)
    if G.diag.Length > 400
        G.diag.RemoveAt(1)
}

Count(name) {
    G.cnt[name] := G.cnt.Get(name, 0) + 1
}

DumpDiag(*) {
    out := "LayoutFixer diag " FormatTime(, "yyyy-MM-dd HH:mm:ss") ", started " G.started "`n"
    out .= "auto=" CFG.auto " ignoreInjected=" CFG.ignoreInjected " busy=" G.busy " queue=" G.queue.Length " hook=" (G.ih ? G.ih.InProgress : "none") "`n"
    out .= "keys: physical=" G.physKeys " injected=" G.injKeys " fixes=" G.fixes "`n"
    mods := ""
    for vk, t in G.mods
        mods .= Format("vk{:02X}({}ms) ", vk, A_TickCount - t)
    out .= "mods held: " (mods = "" ? "none" : mods) "`n"
    try out .= "active: " WinGetProcessName("A") " allowed=" G.allowed " layout=" GetLayoutRaw() " caps=" GetKeyState("CapsLock", "T") "`n"
    out .= "buffer: words=" G.tokens.Length " curLen=" StrLen(G.cur.us) " curNoAuto=" G.cur.noAuto " curFixed=" G.cur.fixed "`n"
    cnt := ""
    for name, n in G.cnt
        cnt .= name "=" n " "
    out .= "counters: " cnt "`n--- last events`n"
    for line in G.diag
        out .= line "`n"
    file := A_ScriptDir "\diag.txt"
    try {
        if FileExist(file)
            FileDelete(file)
        FileAppend(out, file, "UTF-8")
    }
    return file
}

KeyDown(ev, quiet) {
    vk := ev.vk, sc := ev.sc
    if IsMod(vk) {
        if !G.mods.Has(vk) {
            if IsShift(vk)
                G.shiftAlone := !OtherModDown() && !ShiftDown(), G.shiftT := ev.t
            else
                G.shiftAlone := false
            G.mods[vk] := ev.t
        }
        return
    }
    G.shiftAlone := false, G.lastTap := 0
    if G.mods.Count
        DropStaleMods(ev.t)
    if OtherModDown() || vk = 0x14 {
        Count("combo-key")
        ResetBuf()
        return
    }
    hwnd := WinExist("A")
    if hwnd != G.hwnd {
        ResetBuf()
        G.hwnd := hwnd, G.allowed := AppAllowed(hwnd)
        SyncMods()
        exe := ""
        try exe := WinGetProcessName("ahk_id " hwnd)
        G.exe := StrLower(exe)
        Diag("window", exe (G.allowed ? "" : " (auto off here)"))
        if OtherModDown()
            return
    }
    if GetKeyState("CapsLock", "T") {
        ResetBuf()
        return
    }
    if vk = 0x08 {
        Backspace()
        return
    }
    shift := ShiftDown()
    if sc = 0x39 {
        Finalize(" ", quiet)
        return
    }
    if sc = 0x0C && !shift {
        Finalize("-", quiet)
        return
    }
    if !M.scMap.Has(sc) {
        ResetBuf()
        return
    }
    cur := G.cur
    ch := M.scMap[sc][shift ? 2 : 1]
    cur.us .= ch
    if quiet
        return
    ; Цифра одразу після щойно виправленого слова («ghbdsn1») означає пароль або позначку, а не слово: повертаємо як було.
    if cur.fixed && InStr("0123456789", ch) {
        last := G.last
        if last && last.epoch = G.epoch && last.lastTok == cur {
            G.last := 0
            idx := TokenIndex(last.first)
            if idx && ConvertRun(idx, GetLayout())
                MarkRun(idx, "unsure")
            Diag("revert", "digit typed right after a fix")
            return
        }
    }
    if G.snips.Has(cur.us) {
        ExpandSnippet()
        return
    }
    if (G.snips.Count || G.snipsWord.Count) && IsSnippetPrefix(cur.us)
        return
    n := StrLen(cur.us)
    if !CFG.auto || !G.allowed || cur.noAuto || cur.fixed || n < M.p["minLenMid"] || n > 40
        return
    lay := GetLayout()
    if lay = ""
        return
    if Verdict(cur.us, lay, false, false) = "switch"
        AutoFix(cur, lay)
}

KeyUp(ev, quiet) {
    vk := ev.vk
    if !IsMod(vk)
        return
    wasDown := G.mods.Has(vk)
    if wasDown
        G.mods.Delete(vk)
    if !IsShift(vk)
        return
    if wasDown && G.shiftAlone && ev.t - G.shiftT < 300 {
        if G.lastTap && ev.t - G.lastTap < 450 {
            G.lastTap := 0
            if CFG.doubleShift && !quiet
                Manual()
        } else {
            G.lastTap := ev.t
        }
    }
    G.shiftAlone := false
}

Backspace() {
    if G.cur.us != "" {
        G.cur.us := SubStr(G.cur.us, 1, -1)
        ; Слово стерте повністю: далі набирають уже нове слово, старі позначки («виправлене», «редаговане») його не стосуються.
        if G.cur.us = ""
            G.cur := NewToken()
        return
    }
    if !G.tokens.Length
        return
    t := G.tokens[-1]
    if StrLen(t.sep) > 1 {
        t.sep := SubStr(t.sep, 1, -1)
        return
    }
    G.tokens.Pop()
    t.sep := "", t.noAuto := true
    G.cur := t
}

Finalize(sep, quiet) {
    t := G.cur
    if t.us = "" {
        if G.tokens.Length
            G.tokens[-1].sep .= sep
        return
    }
    if !quiet && sep = " " && G.snipsWord.Has(t.us) {
        Emit(StrLen(t.us) + 1, G.snipsWord[t.us])   ; стираємо скорочення разом із пробілом
        ResetBuf()
        return
    }
    t.sep := sep
    G.tokens.Push(t)
    G.cur := NewToken()
    if G.tokens.Length > 12
        G.tokens.RemoveAt(1)
    if t.fixed {
        t.status := "fixed"
        Diag("word", "len=" StrLen(t.us) " already fixed while typing")
        return
    }
    if quiet || !CFG.auto || !G.allowed || t.noAuto || StrLen(t.us) > 40 {
        if t.status = ""
            t.status := "unsure"
        if !quiet
            Diag("word", "len=" StrLen(t.us) " not checked: " (!CFG.auto ? "auto off" : !G.allowed ? "app excluded" : t.noAuto ? "edited or reverted" : "too long"))
        return
    }
    lay := GetLayout()
    if lay = "" {
        t.status := "unsure"
        Diag("word", "len=" StrLen(t.us) " not checked: layout is neither EN nor UK")
        return
    }
    ctx := false
    if G.tokens.Length >= 2 {
        prev := G.tokens[-2]
        ctx := (prev.status = "keep" || prev.status = "fixed") && StrLen(prev.sep) = 1
    }
    v := Verdict(t.us, lay, true, ctx)
    Diag("word", "len=" StrLen(t.us) " " lay " -> " v)
    if v = "switch" {
        AutoFix(t, lay)
        return
    }
    t.status := v
}

TokenIndex(t) {
    if t == G.cur
        return G.tokens.Length + 1
    for i, x in G.tokens
        if x == t
            return i
    return 0
}

; Автоматичне виправлення: trigger — слово, на якому спрацював розпізнавач; lay — розкладка, в якій воно набране.
AutoFix(trigger, lay) {
    epoch := G.epoch, hwnd := G.hwnd
    if CFG.passwordCheck && IsPasswordFocused() {
        trigger.noAuto := true
        Diag("fix", "skipped: password field")
        return
    }
    preDel := OmniProbe(lay)
    ; Поки ми думали, людина могла натиснути ще кілька клавіш: вони вже на екрані. Забираємо їх у буфер без аналізу.
    Sleep(-1)
    while G.queue.Length
        Handle(G.queue.RemoveAt(1), true)
    idx := TokenIndex(trigger)
    if G.epoch != epoch || !idx || WinExist("A") != hwnd {
        trigger.noAuto := true
        Diag("fix", "skipped: something changed while deciding")
        return
    }
    ; Разом зі словом виправляємо короткі слова перед ним, про які не було певності («z » перед «levf.» = «я думаю»).
    count := 0
    while idx > 1 && count < 3 {
        prev := G.tokens[idx - 1]
        if prev.status != "pending" || prev.sep != " "
            break
        idx--, count++
    }
    first := idx <= G.tokens.Length ? G.tokens[idx] : G.cur
    if !ConvertRun(idx, lay, preDel)
        return
    i := idx
    while i <= G.tokens.Length {
        G.tokens[i].status := "fixed", G.tokens[i].fixed := true
        i++
    }
    if G.cur.us != ""
        G.cur.fixed := true
    G.last := { first: first, lastTok: G.cur.us != "" ? G.cur : G.tokens[-1], trigger: trigger, from: lay, epoch: G.epoch }
    G.fixes += 1
    Diag("fix", "done " lay " -> " (lay = "en" ? "uk" : "en") ", word len=" StrLen(trigger.us))
    if !SIM
        SetTimer(VerifyFix.Bind(lay = "en" ? ToUk(trigger.us) : trigger.us, lay = "en" ? "uk" : "en"), -400)
    ShowTip(lay = "en" ? "EN → УКР" : "УКР → EN")
}

; Через 0,4 с після виправлення питає в системи текст поля, де стоїть курсор, і записує в діагностику лише
; висновок: з'явилося там виправлене слово чи ні. Сам текст нікуди не зберігається.
VerifyFix(expected, to) {
    static uia := 0
    try {
        if !uia
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
        el := 0
        ComCall(8, uia, "ptr*", &el)
        if !el {
            Diag("check", "no focused element, layout now " GetLayoutRaw())
            return
        }
        v := Buffer(24, 0)
        ComCall(10, el, "int", 30045, "ptr", v)   ; UIA_ValueValuePropertyId
        ObjRelease(el)
        val := ""
        if NumGet(v, 0, "ushort") = 8 && (p := NumGet(v, 8, "ptr"))
            val := StrGet(p, "UTF-16")
        DllCall("oleaut32\VariantClear", "ptr", v)
        lay := GetLayoutRaw()
        if val = ""
            Diag("check", "field text not readable, layout now " lay (lay = to ? "" : " (expected " to ")"))
        else
            Diag("check", (InStr(val, expected, true) ? "fix is on screen" : "fix is NOT on screen") ", field len=" StrLen(val) ", layout now " lay (lay = to ? "" : " (expected " to ")"))
    } catch as e {
        Diag("check", "failed: " e.Message)
    }
}

; Перенабирає слова буфера, починаючи з idx, в іншій розкладці та перемикає розкладку.
ConvertRun(idx, from, preDel := -1) {
    to := from = "en" ? "uk" : "en"
    if !M.hkl.Has(to)
        return false
    del := 0, txt := ""
    i := idx
    while i <= G.tokens.Length {
        t := G.tokens[i]
        del += StrLen(t.us) + StrLen(t.sep)
        txt .= (to = "uk" ? ToUk(t.us) : t.us) t.sep
        i++
    }
    del += StrLen(G.cur.us)
    txt .= to = "uk" ? ToUk(G.cur.us) : G.cur.us
    if del = 0
        return false
    if preDel = -1
        preDel := OmniProbe(from)
    SwitchLayout(to)
    Emit(del, txt, preDel)
    return true
}

; Чи стоїть після набраного автопідстановка адресного рядка. Це повільний запит до системи, тому в AutoFix
; його роблять ДО того, як забрати з черги щойно натиснуті клавіші: між підрахунком символів і заміною пауз бути не повинно.
OmniProbe(from) {
    ; те, що зараз видно на екрані наприкінці набраного (у розкладці from)
    tail := G.cur.us != "" ? G.cur.us : (G.tokens.Length ? G.tokens[-1].us G.tokens[-1].sep : "")
    return OmniCompletion(from = "uk" ? ToUk(tail) : tail)
}

; Адресний рядок Chrome (і Edge, Brave, Opera) сам дописує підказку після курсора й виділяє її.
; Перший Backspace тоді стирає лише підказку, і від слова лишається зайва літера («gпривіт»).
; Якщо після набраного в полі є ще текст, спершу прибираємо підказку клавішею Delete.
OmniCompletion(tail) {
    static uia := 0, browsers := Map("chrome.exe", 1, "msedge.exe", 1, "brave.exe", 1, "opera.exe", 1, "vivaldi.exe", 1)
    if SIM || tail = "" || !browsers.Has(G.exe)
        return false
    try {
        if !uia
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
        el := 0
        ComCall(8, uia, "ptr*", &el)
        if !el
            return false
        cls := UiaStr(el, 30012)   ; UIA_ClassNamePropertyId
        val := cls = "OmniboxViewViews" ? UiaStr(el, 30045) : ""
        ObjRelease(el)
        if cls != "OmniboxViewViews"
            return false
        pos := InStr(val, tail, false, -1)
        has := pos && pos + StrLen(tail) - 1 < StrLen(val)
        Diag("omnibox", "address bar, completion after typed text: " (has ? "yes" : "no"))
        return has
    } catch {
        return false
    }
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

; Стирає del символів перед курсором і друкує txt. Один виклик Send, щоб натискання людини не вклинилися посередині.
Emit(del, txt, preDel := false) {
    if SIM {
        SIM.screen := SubStr(SIM.screen, 1, StrLen(SIM.screen) - del) txt
        return
    }
    Send((preDel ? "{Del}" : "") "{BS " del "}{Text}" txt)
}

; Ручна клавіша: скасувати щойно зроблене автовиправлення, або перевести останнє слово, або виділений текст.
Manual() {
    lay := GetLayout()
    if lay = ""
        return
    last := G.last
    G.last := 0
    if last && last.epoch = G.epoch && (G.cur == last.lastTok || (G.cur.us = "" && G.tokens.Length && G.tokens[-1] == last.lastTok)) {
        idx := TokenIndex(last.first)
        if idx && ConvertRun(idx, lay) {
            Learn(last.trigger, last.from)
            MarkRun(idx, "unsure")
            Diag("manual", "undo of the last fix (Pause or double Shift), word saved as exception")
            return
        }
    }
    if G.cur.us != ""
        idx := G.tokens.Length + 1
    else if G.tokens.Length
        idx := G.tokens.Length
    else {
        Diag("manual", "convert selection")
        ConvertSelection()
        return
    }
    if ConvertRun(idx, lay) {
        MarkRun(idx, "fixed")
        Diag("manual", "convert last word, layout was " lay)
    }
}

MarkRun(idx, status) {
    i := idx
    while i <= G.tokens.Length {
        t := G.tokens[i]
        t.status := status, t.noAuto := true, t.fixed := false
        i++
    }
    if G.cur.us != ""
        G.cur.noAuto := true, G.cur.fixed := false
}

; Запам'ятовує слово, виправлення якого людина скасувала, щоб більше його не чіпати.
Learn(trigger, from) {
    c := Core(StrLower(from = "en" ? trigger.us : ToUk(trigger.us)), from)
    w := c.s
    if StrLen(w) < 1 || IsException(w, true) {
        ShowTip("Скасовано")
        return
    }
    M.learned.Push(w)
    file := A_ScriptDir "\exceptions.txt"
    if !SIM {
      try {
        if !FileExist(file)
            FileAppend("# Слова, які не треба виправляти автоматично. По одному в рядку.`n", file, "UTF-8")
        FileAppend(w "`n", file, "UTF-8")
      }
    }
    ShowTip("Скасовано. «" w "» більше не виправлятиму", 1800)
}

ConvertSelection() {
    if !G.allowed || SIM
        return
    saved := ClipboardAll()
    A_Clipboard := ""
    Send("^c")
    if !ClipWait(0.4) {
        A_Clipboard := saved
        return
    }
    s := A_Clipboard
    cyr := 0, lat := 0
    Loop Parse s {
        c := Ord(A_LoopField)
        if c >= 0x400 && c <= 0x4FF
            cyr++
        else if (c | 0x20) >= 97 && (c | 0x20) <= 122
            lat++
    }
    if StrLen(s) > 5000 || (cyr = 0 && lat = 0) {
        A_Clipboard := saved
        return
    }
    toUk := lat >= cyr
    A_Clipboard := toUk ? ToUk(s) : ToUs(s)
    Send("^v")
    Sleep(250)
    A_Clipboard := saved
    SwitchLayout(toUk ? "uk" : "en")
    ResetBuf()
}

ExpandSnippet() {
    us := G.cur.us
    Emit(StrLen(us), G.snips[us])
    ResetBuf()
}

; ============================================================ розкладка, вікна, паролі

FocusHwnd() {
    gti := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("uint", gti.Size, gti)
    if DllCall("GetGUIThreadInfo", "uint", 0, "ptr", gti) {
        h := NumGet(gti, A_PtrSize = 8 ? 16 : 12, "ptr")
        if h
            return h
        h := NumGet(gti, 8, "ptr")
        if h
            return h
    }
    return WinExist("A")
}

GetLayoutRaw() {
    h := FocusHwnd()
    if !h
        return ""
    tid := DllCall("GetWindowThreadProcessId", "ptr", h, "ptr", 0, "uint")
    lang := DllCall("GetKeyboardLayout", "uint", tid, "ptr") & 0xFFFF
    return (lang & 0x3FF) = 0x09 ? "en" : lang = 0x422 ? "uk" : ""
}

GetLayout() {
    if SIM
        return SIM.layout
    f := G.forced
    if f {
        if A_TickCount < f.until && WinExist("A") = f.hwnd
            return f.lay
        G.forced := 0
    }
    return GetLayoutRaw()
}

SwitchLayout(to) {
    if SIM {
        SIM.layout := to
        return
    }
    active := WinExist("A")
    try PostMessage(0x50, 0, M.hkl[to], , "ahk_id " active)
    G.forced := { lay: to, until: A_TickCount + 600, hwnd: active }
    G.switchSeq += 1
    SetTimer(VerifyLayout.Bind(to, active, 1, G.switchSeq), -250)
}

; Деякі програми не слухаються першого способу перемикання: перевіряємо й пробуємо інші.
; seq: номер перемикання. Якщо після нього було ще одне (скасування, нове виправлення), стара перевірка
; мовчки завершується, інакше вона повертала б розкладку назад.
VerifyLayout(to, hwnd, attempt, seq) {
    if seq != G.switchSeq || WinExist("A") != hwnd || GetLayoutRaw() = to
        return
    if attempt = 1 {
        try PostMessage(0x50, 0, M.hkl[to], , "ahk_id " FocusHwnd())
        SetTimer(VerifyLayout.Bind(to, hwnd, 2, seq), -250)
    } else if attempt = 2 {
        Diag("layout", "app ignored the switch request twice, pressing Win+Space")
        Send("#{Space}")
    }
}

AppAllowed(hwnd) {
    try
        return !CFG.exclude.Has(StrLower(WinGetProcessName("ahk_id " hwnd)))
    return true
}

; Поле пароля не чіпаємо: питаємо в системи (UI Automation), чи фокус зараз у такому полі.
IsPasswordFocused() {
    static uia := 0
    if SIM
        return SIM.password
    try {
        focus := FocusHwnd()
        if focus && WinGetClass("ahk_id " focus) = "Edit" && (DllCall("GetWindowLongW", "ptr", focus, "int", -16, "int") & 0x20)
            return true
    }
    try {
        if !uia
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
        el := 0
        ComCall(8, uia, "ptr*", &el)
        if !el
            return false
        v := Buffer(24, 0)
        ComCall(10, el, "int", 30019, "ptr", v)
        ObjRelease(el)
        return NumGet(v, 0, "ushort") = 11 && NumGet(v, 8, "short") != 0
    } catch {
        return false
    }
}

; ============================================================ імітація (перевірка логіки без справжніх натискань)

SimTest(outFile) {
    global SIM
    CFG.tooltip := false
    ; назва, розкладка, клавіші, очікуваний текст, очікувана розкладка, поле пароля,
    ; burst: усі клавіші натиснуто ще до початку обробки (дуже швидкий набір)
    cases := [
        ["uk-in-en", "en", "ghbdsn zr cghfdb ", "привіт як справи ", "uk", false, false],
        ["en-in-uk", "uk", "hello world ", "hello world ", "en", false, false],
        ["en-in-en", "en", "hello world this is fine ", "hello world this is fine ", "en", false, false],
        ["uk-in-uk", "uk", "ghbdsn zr cghfdb ", "привіт як справи ", "uk", false, false],
        ["short-before", "en", "z levf./ ", "я думаю. ", "uk", false, false],
        ["capital", "en", "Lj,hjuj lyz? ", "Доброго дня, ", "uk", false, false],
        ["burst", "en", "ghbdsn zr cghfdb ", "привіт як справи ", "uk", false, true],
        ["burst-en-in-uk", "uk", "thanks for your help ", "thanks for your help ", "en", false, true],
        ["undo", "en", "ghbdsn{Pause}", "ghbdsn", "en", false, false],
        ["undo-then-retype", "en", "ghbdsn{Pause} ghbdsn ", "ghbdsn ghbdsn ", "en", false, false],
        ["undo-after-space", "en", "ghbdsn {Pause}", "ghbdsn ", "en", false, false],
        ["manual", "en", "hello{Pause}", "руддщ", "uk", false, false],
        ["manual-after-space", "en", "hello {Pause}", "руддщ ", "uk", false, false],
        ["double-shift", "en", "hello{LShift}{LShift}", "руддщ", "uk", false, false],
        ["single-shift", "en", "hello{LShift}", "hello", "en", false, false],
        ["snippet", "en", ";thx", "Дякую! Гарного дня.", "en", false, false],
        ["snippet-uk", "uk", ";thx", "Дякую! Гарного дня.", "uk", false, false],
        ["snippet-word", "en", "cbn ", "example.com/cabinet", "en", false, false],
        ["snippet-word-uk", "uk", "cbn ", "example.com/cabinet", "uk", false, false],
        ["snippet-word-inside", "uk", "cbnefwsz ", "ситуація ", "uk", false, false],
        ["snippet-word-prefix", "en", "cbnx ", "cbnx ", "en", false, false],
        ["retype-after-erase", "en", "ghbdsn{BS}{BS}{BS}{BS}{BS}{BS}hello ", "hello ", "en", false, false],
        ["retype-after-erase-space", "en", "ghbdsn {BS}{BS}{BS}{BS}{BS}{BS}{BS}hello ", "hello ", "en", false, false],
        ["retype-after-undo", "en", "ghbdsn{Pause}{BS}{BS}{BS}{BS}{BS}{BS}cghfdb ", "справи ", "uk", false, false],
        ["stuck-win", "en", "{LWinDown}l{Wait}ghbdsn zr ", "lпривіт як ", "uk", false, false],
        ["stuck-ctrl", "en", "{LCtrlDown}c{Wait}ghbdsn zr ", "cпривіт як ", "uk", false, false],
        ["ctrl-combo", "en", "{LCtrlDown}c{LCtrlUp}ghbdsn ", "cпривіт ", "uk", false, false],
        ["password", "en", "ghbdsn zr ", "ghbdsn zr ", "en", true, false],
        ["mixed", "en", "ok ghbdsn ", "ok привіт ", "uk", false, false],
        ["backspace", "en", "ghbt{BS}dsn ", "привіт ", "uk", false, false],
        ["short-words", "en", "yt pyf. ", "не знаю ", "uk", false, false],
        ["tech-kept", "en", "db migration is done ", "db migration is done ", "en", false, false],
        ["tech-then-uk", "en", "db ghfw.' ", "ви працює ", "uk", false, false],
        ["digits-first", "en", "gh1bdsn ", "gh1bdsn ", "en", false, false],
        ["digits-revert", "en", "ghbdsn123 ", "ghbdsn123 ", "en", false, false],
        ["digits-after-short", "en", "z ghbdsn1 ", "я привіт1 ", "uk", false, false],
        ["ip-then-uk", "en", "ip ghfw.' ", "ip працює ", "uk", false, false],
        ["learned-short", "en", "yt {Pause}yt pyf. ", "yt не знаю ", "uk", false, false],
        ["camel", "en", "ghbDsn ", "ghbDsn ", "en", false, false],
        ["url", "en", "google.com ", "google.com ", "en", false, false],
        ["hyphen", "en", ",elm-zrbq ", "будь-який ", "uk", false, false],
        ["en-comma", "uk", "hello, world ", "hello, world ", "en", false, false],
        ["two-sentences", "en", "wt nfr/ F nen ", "це так. А тут ", "uk", false, false],
        ["one-letter", "en", "z ", "я ", "uk", false, false],
        ["one-letter-v", "en", "d ", "в ", "uk", false, false],
        ["one-letter-en", "uk", "i am ", "i am ", "en", false, false],
        ["one-letter-a", "uk", "a ", "a ", "en", false, false],
        ["short-after-en", "en", "hello ys ", "hello ні ", "uk", false, false],
        ["one-letter-after-en", "en", "hello z ", "hello я ", "uk", false, false],
        ["short-after-uk", "uk", "ghbdsn is ", "привіт is ", "en", false, false],
        ["en-short-own", "en", "this is a test i do ", "this is a test i do ", "en", false, false],
        ["uk-short-own", "uk", "z d ljvs s yt ", "я в домі і не ", "uk", false, false],
        ["one-letter-undo", "en", "d {Pause}d ", "d d ", "en", false, false],
        ["name-uk", "en", "jkz ", "оля ", "uk", false, false],
        ["name-uk-vocative", "en", "Jk.? ghbdsn ", "Олю, привіт ", "uk", false, false],
        ["name-en", "uk", "tom ", "tom ", "en", false, false],
        ["short-rare-uk", "en", "gfy ", "пан ", "uk", false, false],
        ["short-rare-en", "uk", "key ", "key ", "en", false, false],
        ["name-own-en", "en", "hi tom ", "hi tom ", "en", false, false],
        ["name-own-uk", "uk", "jkz gfy ", "оля пан ", "uk", false, false],
    ]
    out := "", fails := 0
    for c in cases {
        SIM := { layout: c[2], screen: "", password: c[6] }
        ResetBuf()
        G.last := 0, G.mods := Map(), G.lastTap := 0, G.shiftAlone := false, G.hwnd := WinExist("A"), G.allowed := true
        M.learned := []
        SimType(c[3], c[7])
        ok := SIM.screen == c[4] && SIM.layout = c[5]
        fails += ok ? 0 : 1
        out .= (ok ? "PASS" : "FAIL") "`t" c[1] "`t[" SIM.screen "] " SIM.layout (ok ? "" : "   expected [" c[4] "] " c[5]) "`n"
    }
    out .= "failed: " fails " of " cases.Length "`n"
    if FileExist(outFile)
        FileDelete(outFile)
    FileAppend(out, outFile, "UTF-8-RAW")
}

SimType(keys, burst) {
    evs := []
    t := A_TickCount, i := 1
    while i <= StrLen(keys) {
        ch := SubStr(keys, i, 1)
        if ch = "{" {
            j := InStr(keys, "}", , i), name := SubStr(keys, i + 1, j - i - 1), i := j + 1
            switch name {
                case "Pause":
                    evs.Push({ k: "manual" })
                case "BS":
                    SimPut(evs, burst, { k: "d", vk: 0x08, sc: 0x0E, t: t }, SimBackspace)
                case "LShift":
                    evs.Push({ k: "d", vk: 0xA0, sc: 0x2A, t: t })
                    evs.Push({ k: "u", vk: 0xA0, sc: 0x2A, t: t + 20 })
                    t += 80
                case "LWinDown":
                    evs.Push({ k: "d", vk: 0x5B, sc: 0x15B, t: t })
                case "LCtrlDown":
                    evs.Push({ k: "d", vk: 0xA2, sc: 0x1D, t: t })
                case "LCtrlUp":
                    evs.Push({ k: "u", vk: 0xA2, sc: 0x1D, t: t })
                case "Wait":
                    t += 3000
            }
            continue
        }
        i++, t += 30
        if ch = " " {
            SimPut(evs, burst, { k: "d", vk: 0x20, sc: 0x39, t: t }, SimChar.Bind(" ", false))
            continue
        }
        key := M.usKey[ch]
        if key[2]
            evs.Push({ k: "d", vk: 0xA0, sc: 0x2A, t: t })
        SimPut(evs, burst, { k: "d", vk: 0x41, sc: key[1], t: t }, SimChar.Bind(ch, true))
        if key[2]
            evs.Push({ k: "u", vk: 0xA0, sc: 0x2A, t: t })
    }
    if burst {
        G.busy := true
        for ev in evs
            G.queue.Push(ev)
        G.busy := false
        Enqueue({ k: "noop" })
    } else {
        for ev in evs
            Enqueue(ev)
    }
}

; Символ з'являється на екрані в момент натискання: одразу (burst) або перед обробкою цієї клавіші.
SimPut(evs, burst, ev, screenFn) {
    if burst
        screenFn.Call()
    else
        evs.Push({ k: "sync", fn: screenFn })
    evs.Push(ev)
}

SimChar(ch, translate) {
    SIM.screen .= (translate && SIM.layout = "uk") ? ToUk(ch) : ch
}

SimBackspace() {
    SIM.screen := SubStr(SIM.screen, 1, -1)
}
