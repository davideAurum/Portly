@echo off
rem `portly` from this checkout: nexus puts this file on PATH (nexus.repo.json), so the command is
rem there on any PC that has the repository. On a PC that runs Portly itself, the installed
rem command (install-cli.ps1's launcher) is run instead, so both names on PATH behave the same.
"%SystemRoot%\System32\schtasks.exe" /query /tn "\Portly Server" >nul 2>&1
if errorlevel 1 goto checkout
if not exist "%LOCALAPPDATA%\Portly\bin\portly.cmd" goto checkout
call "%LOCALAPPDATA%\Portly\bin\portly.cmd" %*
exit /b %errorlevel%
:checkout
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\portly.ps1" %*
exit /b %errorlevel%
