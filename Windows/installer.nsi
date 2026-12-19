Unicode true
RequestExecutionLevel user
ManifestSupportedOS all
!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!define APP "AniFrame"
!define UNINSTALL "Software\Microsoft\Windows\CurrentVersion\Uninstall\AniFrame"
!define PAYLOAD "dist\AniFrame-Windows-x64"
!define MUI_ICON "${PAYLOAD}\resources\app\.generated\AniFrame.ico"
!define MUI_UNICON "${MUI_ICON}"
Name "${APP} ${VERSION}"
OutFile "dist\AniFrame-${VERSION}-Windows-x64-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\AniFrame"
SetCompressor /SOLID lzma
SetCompressorDictSize 16
VIProductVersion "${VERSION}.0"
VIAddVersionKey /LANG=2052 "ProductName" "AniFrame"
VIAddVersionKey /LANG=2052 "ProductVersion" "${VERSION}"
VIAddVersionKey /LANG=2052 "FileDescription" "AniFrame Windows x64 安装程序"
VIAddVersionKey /LANG=2052 "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=2052 "LegalCopyright" "AniFrame"

!define MUI_WELCOMEPAGE_TITLE "安装 AniFrame ${VERSION}"
!define MUI_WELCOMEPAGE_TEXT "此安装程序仅为当前用户安装 Windows x64 版，并在开始菜单中添加 AniFrame。$\r$\n$\r$\n安装目录为 $INSTDIR。更新前请先退出正在运行的 AniFrame。$\r$\n$\r$\n安装与卸载均会保留追番、评分和播放记录。"
!define MUI_WELCOMEPAGE_BUTTON "安装"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\AniFrame.exe"
!define MUI_FINISHPAGE_RUN_TEXT "启动 AniFrame"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

Function .onInit
  ${IfNot} ${RunningX64}
  ${OrIfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "请使用 Windows 10 或更高版本的 64 位系统。" /SD IDOK
    Abort
  ${EndIf}
  SetRegView 64
  ReadRegStr $0 HKCU "${UNINSTALL}" "InstallLocation"
  ${If} ${FileExists} "$INSTDIR\*.*"
  ${AndIf} $0 != $INSTDIR
    MessageBox MB_OK|MB_ICONSTOP "安装目录已被其他文件占用，请先检查 $INSTDIR。" /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Section
  SetShellVarContext current
  SetRegView 64
  SetOutPath "$INSTDIR"
  File /r "${PAYLOAD}\*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "$SMPROGRAMS\AniFrame"
  CreateShortcut "$SMPROGRAMS\AniFrame\AniFrame.lnk" "$INSTDIR\AniFrame.exe"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayName" "AniFrame (Windows x64)"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL}" "Publisher" "Yukikazct"
  WriteRegStr HKCU "${UNINSTALL}" "URLInfoAbout" "https://github.com/Yukikazct/AniFrame"
  WriteRegStr HKCU "${UNINSTALL}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTALL}" "DisplayIcon" "$INSTDIR\AniFrame.exe,0"
  WriteRegStr HKCU "${UNINSTALL}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTALL}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  SetRegView 64
  ReadRegStr $0 HKCU "${UNINSTALL}" "InstallLocation"
  ${If} $0 != $INSTDIR
    MessageBox MB_OK|MB_ICONSTOP "当前目录与安装记录不一致，已停止卸载。" /SD IDOK
    Abort
  ${EndIf}
  ClearErrors
  Delete "$INSTDIR\AniFrame.exe"
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONSTOP "请退出 AniFrame 后重新卸载。" /SD IDOK
    Abort
  ${EndIf}
  !include "dist\remove-files.nsh"
  Delete "$SMPROGRAMS\AniFrame\AniFrame.lnk"
  RMDir "$SMPROGRAMS\AniFrame"
  DeleteRegKey HKCU "${UNINSTALL}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
