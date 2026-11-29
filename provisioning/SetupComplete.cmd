@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0PrivateWindowsUpdates\Invoke-PwuFirstBoot.ps1" -Register >> "%~dp0PrivateWindowsUpdates\setup.log" 2>&1
exit /b %ERRORLEVEL%
