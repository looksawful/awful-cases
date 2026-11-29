#Requires AutoHotkey v2.0
#Include lib\assert.ahk
#Include ..\app\awful-cases.ahk

class FakeDropDown {
    __New(text := "") {
        this.Text := text
        this.Choice := 0
    }

    Choose(index) {
        this.Choice := index
    }
}

class FakeCheckbox {
    __New(value := 0) {
        this.Value := value
    }
}

originalConfigPath := ConfigPath
testConfigPath := A_Temp . "\awful-cases-reset-test.ini"
try FileDelete(testConfigPath)
FileAppend("[Ui]`nLanguage=en`n[Hotkeys]`nUpper=F13`n", testConfigPath, "UTF-8-RAW")
ConfigPath := testConfigPath

; Check the actual creation path, not a separately invented INI writer.
generatedPath := testConfigPath ".generated"
try FileDelete(generatedPath)
ConfigPath := generatedPath
EnsureConfig()
AssertEqual("generated INI first section readable", IniRead(ConfigPath, "Hotkeys", "Upper", "missing"), "Up")
FileDelete(generatedPath)
ConfigPath := testConfigPath

AssertEqual("custom hotkey reads from isolated INI", ReadKey("Upper", "Up"), "F13")
AssertEqual("missing hotkey falls back to default", ReadKey("Lower", "Down"), "Down")
AssertEqual("saved UI language is read", GetUiLang(), "en")
AssertTrue("default enabled feature is read", FeatureEnabled("FixDash", 1))
AssertFalse("default disabled feature is read", FeatureEnabled("RemoveEmoji", 0))
AssertFalse("duplicate normalized hotkeys are rejected", ValidateUniqueHotkeys(Map("Upper", "W", "Lower", "w")))
AssertTrue("WASD assignments are valid", ValidateUniqueHotkeys(Map("Upper", "W", "Lower", "S", "Title", "A", "Toggle", "D")))

hotkeyControls := Map("Upper", FakeDropDown("F13"))
featureControls := Map(
    "FixDash", FakeCheckbox(0),
    "RemoveEmoji", FakeCheckbox(1)
)
langDdl := FakeDropDown("EN")
keyChoices := ["Up", "F13"]

ResetSettingsInPlace(hotkeyControls, featureControls, langDdl, keyChoices)
actual := FileRead(testConfigPath, "UTF-8")
expected := "[Ui]`nLanguage=en`n[Hotkeys]`nUpper=F13`n"

ConfigPath := originalConfigPath
try FileDelete(testConfigPath)
try FileDelete(A_ScriptDir . "\awful-cases.ini")

AssertEqual("reset must not persist defaults before Save", actual, expected)
AssertEqual("reset stages enabled FixDash default", featureControls["FixDash"].Value, 1)
AssertEqual("reset stages disabled RemoveEmoji default", featureControls["RemoveEmoji"].Value, 0)
FinishTests("settings reset tests")