#Requires AutoHotkey v2.0
#Include lib\assert.ahk
createdConfig := !FileExist(A_ScriptDir "\awful-cases.ini")
#Include ..\app\awful-cases.ahk

g := Gui()
try {
    action := AddUiActionButton(g, "w184 h44 Center Border", "Save")
    AssertEqual("settings action exposes native button role", action.Type, "Button")
    AssertTrue("settings action participates in keyboard tab order", ControlGetStyle(action.Hwnd) & 0x10000)
    AssertEqual("settings action retains accessible label", action.Text, "Save")
} finally {
    g.Destroy()
    if createdConfig
        FileDelete(A_ScriptDir "\awful-cases.ini")
}
FinishTests("settings action accessibility")
