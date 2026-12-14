@echo off
title Release Bottled Light
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0release.ps1"
echo.
pause
