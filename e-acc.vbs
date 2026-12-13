Option Explicit
Dim fso, folder, app, ps, script, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
folder = fso.GetParentFolderName(WScript.ScriptFullName)
script = folder & "\e-acc.ps1"
ps = CreateObject("WScript.Shell").ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
cmd = Chr(34) & ps & Chr(34) & " -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File " & Chr(34) & script & Chr(34)
CreateObject("WScript.Shell").Run cmd, 0, False
