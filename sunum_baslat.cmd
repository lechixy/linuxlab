@echo off
rem Canli gosterim: VM'leri acar, hazir olmalarini bekler ve istemcide sunum.sh'i baslatir.
rem Cift tiklayin. Ornek: sunum_baslat.cmd -Senaryo hepsi
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0lab\sunum_baslat.ps1" %*
