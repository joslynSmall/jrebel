@echo off
chcp 65001 >nul
setlocal
rem JRebel (Windows) one-click activation entry.
rem Double-click, or run activate.cmd in cmd. Logic lives in activate.ps1.
rem Run this yourself once - do not hand the activation script to a model.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0activate.ps1" %*
set RC=%ERRORLEVEL%
echo.
if not defined NOPAUSE pause
exit /b %RC%
