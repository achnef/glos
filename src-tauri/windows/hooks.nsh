; The app was called "Głos" before it became Glosay. Windows sees the new name as a different app, so
; without this the old one would stay installed next to it. Remove the old one first. Settings, dictionary
; and history live in %APPDATA%\app.glos.desktop, which a silent uninstall keeps.
!macro NSIS_HOOK_PREINSTALL
  Push $R0
  Push $R1
  ReadRegStr $R0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Głos" "UninstallString"
  ReadRegStr $R1 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Głos" "InstallLocation"
  ${If} $R0 != ""
  ${AndIf} $R1 != ""
    StrCpy $R1 $R1 -1 1 ; the saved path is in quotes, and _?= must have none
    DetailPrint "Removing the old version (Głos)"
    ExecWait '$R0 /S _?=$R1' ; _?= runs it in place, so this waits until it is done
    Delete "$R1\uninstall.exe"
    RMDir "$R1"
  ${EndIf}
  Pop $R1
  Pop $R0
!macroend
