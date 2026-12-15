import os, sys, zipfile, tempfile, subprocess, shutil, winreg

APP = 'e-acc'
LOG = os.path.join(tempfile.gettempdir(), 'eacc-setup.log')

def log(msg):
    try:
        with open(LOG, 'a', encoding='utf-8') as f:
            f.write(str(msg) + '\n')
    except Exception:
        pass

def resource_path(name):
    base = getattr(sys, '_MEIPASS', os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(base, name)

def create_shortcuts(target, no_shortcuts):
    if no_shortcuts:
        return
    vbs = r'''Option Explicit
Dim sh, target, sysRoot, lnk
Set sh = CreateObject("WScript.Shell")
target = WScript.Arguments(0)
sysRoot = sh.ExpandEnvironmentStrings("%SystemRoot%")
Sub Make(folder, name)
  If Not fsoFolderExists(folder) Then Exit Sub
  Set lnk = sh.CreateShortcut(folder & "\" & name & ".lnk")
  lnk.TargetPath = sysRoot & "\System32\wscript.exe"
  lnk.Arguments = """" & target & "\e-acc.vbs"""
  lnk.IconLocation = target & "\e-acc.ico,0"
  lnk.Description = "e-acc 网络工具箱（无终端窗口）"
  lnk.Save
End Sub
Function fsoFolderExists(p)
  fsoFolderExists = CreateObject("Scripting.FileSystemObject").FolderExists(p)
End Function
Make target, "e-acc"
Make sh.SpecialFolders("Desktop"), "e-acc"
Make sh.SpecialFolders("StartMenu") & "\Programs", "e-acc"
Dim awa
awa = sh.SpecialFolders("Desktop") & "\awa"
If CreateObject("Scripting.FileSystemObject").FolderExists(awa) Then Make awa, "e-acc"
'''
    fd, vbs_path = tempfile.mkstemp(prefix='eacc-lnk-', suffix='.vbs')
    os.close(fd)
    with open(vbs_path, 'w', encoding='utf-16') as f:
        f.write(vbs)
    try:
        subprocess.run([os.path.join(os.environ.get('SystemRoot', r'C:\Windows'), 'System32', 'wscript.exe'), vbs_path, target],
                       creationflags=0x08000000, check=False, timeout=30)
    except Exception as e:
        log('shortcut error: ' + repr(e))
    finally:
        try:
            os.remove(vbs_path)
        except Exception:
            pass

UNINSTALL_VBS = r'''Option Explicit
Dim fso, sh, target, sysRoot
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
target = fso.GetParentFolderName(WScript.ScriptFullName)
sysRoot = sh.ExpandEnvironmentStrings("%SystemRoot%")
On Error Resume Next
sh.RegDelete "HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\e-acc\"
On Error GoTo 0
Dim paths, i
paths = Array(sh.SpecialFolders("Desktop") & "\e-acc.lnk", _
              sh.SpecialFolders("StartMenu") & "\Programs\e-acc.lnk", _
              sh.SpecialFolders("Desktop") & "\awa\e-acc.lnk", _
              target & "\e-acc.lnk")
For i = 0 To UBound(paths)
  If fso.FileExists(paths(i)) Then fso.DeleteFile paths(i), True
Next
sh.Run "cmd /c rmdir /s /q """ & target & """", 0, False
'''

def register_uninstall(target, version):
    try:
        key = winreg.CreateKey(winreg.HKEY_CURRENT_USER, r'Software\Microsoft\Windows\CurrentVersion\Uninstall\e-acc')
        wscript = os.path.join(os.environ.get('SystemRoot', r'C:\Windows'), 'System32', 'wscript.exe')
        winreg.SetValueEx(key, 'DisplayName', 0, winreg.REG_SZ, 'e-acc 网络工具箱')
        winreg.SetValueEx(key, 'DisplayVersion', 0, winreg.REG_SZ, version)
        winreg.SetValueEx(key, 'Publisher', 0, winreg.REG_SZ, 'Jerry')
        winreg.SetValueEx(key, 'InstallLocation', 0, winreg.REG_SZ, target)
        winreg.SetValueEx(key, 'UninstallString', 0, winreg.REG_SZ, '"%s" "%s"' % (wscript, os.path.join(target, 'uninstall.vbs')))
        winreg.CloseKey(key)
    except Exception as e:
        log('registry error: ' + repr(e))

def main():
    try:
        target = os.environ.get('EACC_INSTALL_DIR') or os.path.join(os.environ.get('LOCALAPPDATA', os.path.expanduser('~')), APP)
        zip_path = resource_path('e-acc.zip')
        log('start target=%s zip=%s' % (target, zip_path))
        if not os.path.isfile(zip_path):
            raise RuntimeError('embedded zip missing')
        settings = os.path.join(target, 'config', 'settings.json')
        old_settings = None
        if os.path.isfile(settings):
            with open(settings, 'rb') as f:
                old_settings = f.read()
        os.makedirs(target, exist_ok=True)
        with zipfile.ZipFile(zip_path) as z:
            for info in z.infolist():
                dest = os.path.join(target, info.filename)
                if info.is_dir():
                    os.makedirs(dest, exist_ok=True)
                    continue
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with z.open(info) as src, open(dest, 'wb') as out:
                    shutil.copyfileobj(src, out)
        if old_settings is not None:
            os.makedirs(os.path.dirname(settings), exist_ok=True)
            with open(settings, 'wb') as f:
                f.write(old_settings)
        with open(os.path.join(target, 'uninstall.vbs'), 'w', encoding='utf-16') as f:
            f.write(UNINSTALL_VBS)
        version = '1.5.0'
        ver_file = os.path.join(target, 'version.json')
        if os.path.isfile(ver_file):
            import json
            try:
                version = json.load(open(ver_file, encoding='utf-8-sig')).get('version', version)
            except Exception:
                pass
        register_uninstall(target, version)
        create_shortcuts(target, os.environ.get('EACC_NO_SHORTCUTS') == '1')
        log('done')
    except Exception as e:
        log('FATAL ' + repr(e))

if __name__ == '__main__':
    main()
