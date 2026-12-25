@echo off
rem Perditeson serverin e MarketetOS. Dy klikime, ose: .\perditeso.bat
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0perditeso.ps1" %*
set kodi=%errorlevel%
echo %cmdcmdline% | find /i "%~0" >nul && pause
exit /b %kodi%
