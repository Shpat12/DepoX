@echo off
rem Docker i rreme per proven ne Windows: PRISH=1 e ben te deshtoje ndertimi, KOPJA=1 kopja rezerve.
set a=%*
if "%a%"=="compose up -d --build" if "%PRISH%"=="1" (echo gabim i proves 1>&2 & exit /b 1)
echo %a% | find "kopje tani" >nul && (if "%KOPJA%"=="1" (echo nuk ka vend & exit /b 1) else (echo databaza: po 5 shitje, e provuar & exit /b 0))
echo %a% | find "exec -T proxy" >nul && (echo {"app":"marketetos","level":6} & exit /b 0)
echo %a% | find "compose ps" >nul && (echo abc123 & exit /b 0)
echo %a% | find "inspect" >nul && (echo sha256:abc prova-app & exit /b 0)
exit /b 0
