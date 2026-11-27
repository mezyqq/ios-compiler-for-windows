@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ipab.ps1" %*
exit /b %ERRORLEVEL%
