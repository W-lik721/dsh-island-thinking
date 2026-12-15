Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
base = fso.GetParentFolderName(WScript.ScriptFullName)
script = base & "\DshIsland.ps1"
shell.Run "pwsh.exe -STA -NoProfile -ExecutionPolicy Bypass -File """ & script & """", 0, False
