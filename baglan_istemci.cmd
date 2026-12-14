@echo off
rem Lab istemci VM'ine SSH ile baglanir. Cift tiklayin; klasorun nerede oldugu onemli degil.
ssh -i "%~dp0lab\lab_anahtar" -o StrictHostKeyChecking=accept-new -p 2220 ogrenci@127.0.0.1
if errorlevel 1 pause
