#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
DetectHiddenWindows true
if A_Args.Length != 2
    ExitApp
owner := "ahk_id " A_Args[1] " ahk_pid " A_Args[2]
SetTimer CheckOwner, 1000

CheckOwner() {
    if !WinExist(owner)
        ExitApp
}

TerminalImage() {
    if !(WinActive("ahk_exe WindowsTerminal.exe") || WinActive("ahk_exe nvim-qt.exe") || WinActive("ahk_exe neovide.exe"))
        return false
    return DllCall("IsClipboardFormatAvailable", "UInt", 8) || DllCall("IsClipboardFormatAvailable", "UInt", 17)
}

Notice(text) {
    ToolTip text
    SetTimer () => ToolTip(), -1600
}

PastePath(automatic) {
    active := WinExist("A")
    try state := WinGetTitle(owner)
    catch
        return
    if state == "" {
        Notice("Screenshot Sync: waiting for transfer")
        return
    }
    if automatic {
        try match := SendMessage(0x802F, 0, 0, , owner, , , , 2500)
        catch
            match := 0
        if match != 1 {
            Notice(match == 2 ? "Different image. Ctrl+Alt+V for last path" : "Image unavailable. Ctrl+Alt+V for last path")
            return
        }
    }
    if RegExMatch(state, "[\x00-\x1f]")
        return
    KeyWait "v"
    if WinActive("ahk_id " active) && WinGetTitle(owner) == state
        SendText state
}

#HotIf TerminalImage()
$^+v::PastePath(true)
#HotIf
$^!v::PastePath(false)
