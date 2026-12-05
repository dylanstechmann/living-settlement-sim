@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%start-hub.ps1"

if not exist "%PS_SCRIPT%" (
    echo ERROR: Could not find "%PS_SCRIPT%".
    set "EXIT_CODE=1"
    goto :done
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
set "EXIT_CODE=%ERRORLEVEL%"

:done
if not "%EXIT_CODE%"=="0" (
    echo.
    echo Living Settlement Hub exited with code %EXIT_CODE%.
    echo "%CMDCMDLINE:"=%" | find /I "/c" >nul
    if not errorlevel 1 (
        pause
    )
)

endlocal & exit /b %EXIT_CODE%
