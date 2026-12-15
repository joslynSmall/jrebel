@echo off
chcp 65001 >nul
setlocal
rem JRebel (Windows) 一键激活入口：双击，或在 cmd 里执行 activate.cmd
rem 逻辑在 activate.ps1；不把内容交给模型跑 —— 这个由人自己执行一次。
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0activate.ps1" %*
set RC=%ERRORLEVEL%
echo.
if not defined NOPAUSE pause
exit /b %RC%
