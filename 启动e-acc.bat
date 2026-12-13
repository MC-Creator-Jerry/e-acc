@echo off
chcp 65001 >nul
title e-acc
cd /d "%~dp0"
echo e-acc starting...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0e-acc.ps1"
pause
