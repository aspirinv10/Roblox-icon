@echo off
title Roblox Icon Fixer
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = [System.IO.File]::ReadAllText('%~dp0Fix-RobloxIcons.ps1', [System.Text.Encoding]::UTF8); Invoke-Expression $c"
pause
