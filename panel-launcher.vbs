' ==========================================================================
'  DeepSeek Harness - silent launcher for the graphical control panel
'  ----------------------------------------------------------------------
'  Invoked by the desktop shortcut. wscript.exe has no console of its own,
'  and it starts PowerShell with window style 0 (hidden), so no terminal
'  window flashes on screen at any point.
'
'  panel.ps1 then shows a WinForms control window and starts the Harness
'  service as a fully windowless background process tree.
'
'  Kept ASCII-only: VBScript files saved as UTF-8 without BOM are read as
'  ANSI by wscript, so non-ASCII comments would turn into mojibake.
' ==========================================================================

Dim sh, fso, baseDir, panelPath
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

baseDir = fso.GetParentFolderName(WScript.ScriptFullName)
panelPath = baseDir & "\panel.ps1"

' 0 = hidden window, False = do not wait for the process to exit
sh.Run "powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File """ & panelPath & """", 0, False

Set fso = Nothing
Set sh = Nothing
