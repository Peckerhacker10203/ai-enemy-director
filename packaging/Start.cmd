@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Install-and-Play.ps1"
if "%errorlevel%"=="2" exit /b 0
if not errorlevel 1 exit /b 0
echo.
echo Setup failed. See README.txt in the extracted package.
pause
exit /b 1
