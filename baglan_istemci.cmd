@echo off
rem Lab istemci VM'ine SSH ile baglanir. Cift tiklayin; klasorun nerede oldugu onemli degil.
icacls "%~dp0lab\lab_anahtar" /inheritance:r /grant:r "%USERDOMAIN%\%USERNAME%:F" >nul 2>&1
ssh -i "%~dp0lab\lab_anahtar" -o StrictHostKeyChecking=accept-new -p 2220 ogrenci@127.0.0.1
if errorlevel 1 pause
