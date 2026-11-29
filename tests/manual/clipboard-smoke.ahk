#Requires AutoHotkey v2.0
#Include ..\lib\assert.ahk
createdConfig := !FileExist(A_ScriptDir "\awful-cases.ini")
#Include ..\..\app\awful-cases.ahk
OnExit(CleanupTestConfig)

CleanupTestConfig(*) {
    global createdConfig
    if createdConfig && FileExist(A_ScriptDir "\awful-cases.ini")
        FileDelete(A_ScriptDir "\awful-cases.ini")
}

; Interactive, opt-in. Never print actual clipboard data.
deadline := A_TickCount + 8000
while A_TimeIdlePhysical < 1500 && A_TickCount < deadline
    Sleep 100
if A_TimeIdlePhysical < 1500 {
    FileAppend("SKIP: active physical input" Chr(10), "**")
    ExitApp(3)
}
try saved := CaptureClipboardSnapshot(&initialSequence)
catch {
    FileAppend("SKIP: clipboard cannot safely be saved" Chr(10), "**")
    ExitApp(3)
}
priorWindow := WinExist("A")
marker := "AWFUL_CASES_39_KEEP_" A_TickCount
g := Gui(, "Awful Cases #39 isolated test")
field := g.AddEdit("w480 r4", "")
g.Show()

SelectFixture(value, selectAll := true) {
    global g, field
    if A_TimeIdlePhysical < 300
        throw Error("Physical input detected; test interrupted")
    if !WinActive("ahk_id " g.Hwnd) {
        if A_TimeIdlePhysical < 1500
            throw Error("Test window lost focus during physical input")
        WinActivate("ahk_id " g.Hwnd)
        if !WinWaitActive("ahk_id " g.Hwnd, , 2)
            throw Error("Test window could not regain focus")
    }
    field.Value := value
    field.Focus()
    SendMessage(0xB1, selectAll ? 0 : -1, -1, field.Hwnd)
    Sleep -1
    if selectAll {
        first := 0
        last := 0
        DllCall("SendMessageW", "Ptr", field.Hwnd, "UInt", 0xB0, "UInt*", &first, "UInt*", &last, "Ptr")
        if first != 0 || last != StrLen(value)
            throw Error("Fixture selection not established")
    }
}

WaitField(expected) {
    global g, field
    deadline := A_TickCount + 1000
    while !(field.Value == expected) && A_TickCount < deadline && WinActive("ahk_id " g.Hwnd)
        Sleep 10
    return field.Value == expected
}

ExpectTransform(label, mode, input, expected) {
    global marker
    SelectFixture(input)
    A_Clipboard := marker
    TransformSelectedText(mode)
    AssertTrue(label " exact insertion", WaitField(expected))
    AssertTrue(label " preserves text clipboard", A_Clipboard == marker)
}

PutFormat(id, buf) {
    handle := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", buf.Size, "Ptr")
    if !handle
        throw Error("Fixture allocation failed")
    ptr := DllCall("GlobalLock", "Ptr", handle, "Ptr")
    if !ptr {
        DllCall("GlobalFree", "Ptr", handle)
        throw Error("Fixture lock failed")
    }
    DllCall("RtlMoveMemory", "Ptr", ptr, "Ptr", buf.Ptr, "UPtr", buf.Size)
    DllCall("GlobalUnlock", "Ptr", handle)
    if !DllCall("SetClipboardData", "UInt", id, "Ptr", handle, "Ptr") {
        DllCall("GlobalFree", "Ptr", handle)
        throw Error("Fixture clipboard write failed")
    }
}

SetFormats(items) {
    global g
    if !DllCall("OpenClipboard", "Ptr", g.Hwnd)
        throw Error("Fixture clipboard busy")
    try {
        if !DllCall("EmptyClipboard")
            throw Error("Fixture clear failed")
        for id, buf in items
            PutFormat(id, buf)
    } finally DllCall("CloseClipboard")
}

FormatRegion(snapshot, wanted) {
    pos := 0
    while pos + 8 <= snapshot.Size {
        id := NumGet(snapshot, pos, "UInt")
        if !id
            break
        size := NumGet(snapshot, pos+4, "UInt")
        if id = wanted
            return [snapshot.Ptr+pos+8, size]
        pos += 8 + size
    }
    return [0, 0]
}

SameFormat(a, b, id) {
    aa := FormatRegion(a, id)
    bb := FormatRegion(b, id)
    return aa[1] && bb[1] && aa[2] = bb[2] && DllCall("msvcrt\memcmp", "Ptr", aa[1], "Ptr", bb[1], "UPtr", aa[2], "Cdecl Int") = 0
}

ExpectFormat(label, items, fmt) {
    SelectFixture("mixed Case")
    SetFormats(items)
    before := ClipboardAll()
    TransformSelectedText("upper")
    after := ClipboardAll()
    AssertTrue(label " exact insertion", WaitField("MIXED CASE"))
    AssertTrue(label " payload preserved", SameFormat(before, after, fmt))
}

ExpectFormatOnError(label, items, fmt) {
    global ConfigPath, field
    SelectFixture("mixed Case")
    SetFormats(items)
    before := ClipboardAll()
    beforeSequence := ClipboardSequence()
    originalConfigPath := ConfigPath
    ConfigPath := {} ; Force the same post-copy IniRead failure.
    try TransformSelectedText("lint")
    finally ConfigPath := originalConfigPath
    after := ClipboardAll()
    AssertTrue(label " exception exercised copy", ClipboardSequence() != beforeSequence)
    AssertTrue(label " exception preserves payload", SameFormat(before, after, fmt))
    AssertTrue(label " exception leaves selection unchanged", field.Value == "mixed Case")
}

try {
    if !WinWaitActive("ahk_id " g.Hwnd, , 2)
        throw Error("Test window was not activated")
    if ClipboardSequence() != initialSequence
        throw Error("Clipboard changed before test")
    ; Two rounds of every real transform.
    loop 2 {
        n := A_Index
        ExpectTransform("upper " n, "upper", "hello мир", "HELLO МИР")
        ExpectTransform("lower " n, "lower", "HELLO МИР", "hello мир")
        ExpectTransform("toggle " n, "toggle", "aBc АбВ", "AbC аБв")
        ExpectTransform("title " n, "title", "hello world", "Hello World")
        ExpectTransform("lint " n, "lint", "hello,world", LintText("hello,world", GetRuntimeFeatureState()))
        ExpectTransform("sentence " n, "sentence", "hello. world!", SentenceAwareParagraphTypography("hello. world!"))
    }
    SelectFixture("lower case fixture")
    A_Clipboard := marker
    beforeSequence := ClipboardSequence()
    originalConfigPath := ConfigPath
    ConfigPath := {} ; Deliberate IniRead type error after successful copy.
    threw := false
    try TransformSelectedText("lint")
    catch
        threw := true
    finally ConfigPath := originalConfigPath
    AssertTrue("exception actually exercised copy", ClipboardSequence() != beforeSequence)
    AssertTrue("transform exception restores clipboard", A_Clipboard == marker)
    AssertTrue("transform exception does not replace selection", field.Value == "lower case fixture")
    AssertFalse("transform exception handled by app", threw)

    SelectFixture("lower case fixture", false)
    A_Clipboard := marker
    TransformSelectedText("upper")
    AssertTrue("no selection preserves clipboard", A_Clipboard == marker)
    AssertTrue("no selection leaves text unchanged", field.Value == "lower case fixture")

    SelectFixture("empty clipboard")
    A_Clipboard := ""
    TransformSelectedText("upper")
    AssertTrue("empty clipboard exact insertion", WaitField("EMPTY CLIPBOARD"))
    AssertTrue("empty clipboard restored", DllCall("CountClipboardFormats", "Int") = 0)

    rtfId := DllCall("RegisterClipboardFormatW", "WStr", "Rich Text Format", "UInt")
    rtf := Buffer(64, 0)
    StrPut("{\rtf1\ansi \b bold\b0}", rtf, "CP0")
    plain := Buffer(64, 0)
    StrPut("bold", plain, "UTF-16")
    ExpectFormat("RTF", Map(rtfId, rtf, 13, plain), rtfId)
    ExpectFormatOnError("RTF", Map(rtfId, rtf, 13, plain), rtfId)

    dib := Buffer(44, 0)
    NumPut("UInt", 40, "Int", 1, "Int", 1, "UShort", 1, "UShort", 32, dib)
    NumPut("UInt", 4, dib, 20)
    NumPut("UInt", 0x00336699, dib, 40)
    ExpectFormat("DIB image", Map(8, dib), 8)
    ExpectFormatOnError("DIB image", Map(8, dib), 8)

    fixturePath := "C:\AwfulCases39-fixture.txt"
    drop := Buffer(20 + 2*(StrLen(fixturePath)+2), 0)
    NumPut("UInt", 20, drop, 0)
    NumPut("UInt", 1, drop, 16)
    StrPut(fixturePath, drop.Ptr+20, StrLen(fixturePath)+1, "UTF-16")
    ExpectFormat("file drop", Map(15, drop), 15)
    ExpectFormatOnError("file drop", Map(15, drop), 15)
} catch as err {
    FileAppend("FAIL: integration harness " Type(err) " line=" err.Line Chr(10), "**")
    TestFailures += 1
} finally {
    ; A new copy owned by another process is not ours to overwrite.
    if ClipboardOwnerPid() = DllCall("GetCurrentProcessId", "UInt")
        A_Clipboard := saved
    else if ClipboardSequence() != initialSequence
        FileAppend("WARNING: newer external clipboard left untouched" Chr(10), "**")
    if WinActive("ahk_id " g.Hwnd) && priorWindow
        try WinActivate("ahk_id " priorWindow)
    g.Destroy()
}
FinishTests("interactive clipboard regression")
