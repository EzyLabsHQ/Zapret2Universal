@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -Command "$py=(Resolve-Path '..\..\..\.venv\Scripts\pythonw.exe').Path; Start-Process -FilePath $py -WorkingDirectory (Get-Location).Path -ArgumentList 'window.py' -Verb RunAs"
if errorlevel 1 pause
