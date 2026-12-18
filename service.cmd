@echo off
rem ============================================================================
rem  DeepSeek Harness background service launcher (windowless).
rem
rem  Started hidden by panel.ps1 (CreateNoWindow) so no console window ever
rem  appears. The panel parses the one-time access token out of the log this
rem  script writes.
rem
rem  Root directory = the folder that contains this file. Set DSH_PANEL_ROOT
rem  to override it when the panel and the service live in different folders.
rem
rem  Launch strategy (measured on a warm cache):
rem    1. the pinned checkout under <root>\npm-cache\_npx  (fast, exact)
rem    2. otherwise the newest _npx checkout that contains dsh
rem    3. otherwise `npx --yes @deepseek-ai/dsh@<version>`   (cache wiped)
rem ============================================================================

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
if defined DSH_PANEL_ROOT set "ROOT=%DSH_PANEL_ROOT%"

if not defined DSH_HOME set "DSH_HOME=%ROOT%\data"
set "NPXROOT=%ROOT%\npm-cache\_npx"
set "LOGDIR=%ROOT%\logs"
set "LOGFILE=%LOGDIR%\panel-service.log"
set "WORKDIR=%ROOT%\workspace"
rem PINNED: optional checkout dir under %NPXROOT% to pin an exact version; empty = newest usable checkout.
set "PINNED="
set "DSHBIN="

if not exist "%LOGDIR%" mkdir "%LOGDIR%" >nul 2>&1
if not exist "%WORKDIR%" mkdir "%WORKDIR%" >nul 2>&1
cd /d "%WORKDIR%"

rem --- node: PATH first, then the standard Windows install location ---
set "NODE=node.exe"
where node.exe >nul 2>&1
if errorlevel 1 if exist "%ProgramFiles%\nodejs\node.exe" set "NODE=%ProgramFiles%\nodejs\node.exe"

rem --- 1) pinned checkout for the known-good version ---
if exist "%NPXROOT%\%PINNED%\node_modules\@deepseek-ai\dsh\lib\bin.js" (
    set "DSHBIN=%NPXROOT%\%PINNED%\node_modules\@deepseek-ai\dsh\lib\bin.js"
)

rem --- 2) newest checkout that actually contains a dsh entry point ---
if not defined DSHBIN (
    for /f "delims=" %%D in ('dir /b /ad /o-d "%NPXROOT%" 2^>nul') do (
        if not defined DSHBIN (
            if exist "%NPXROOT%\%%D\node_modules\@deepseek-ai\dsh\lib\bin.js" (
                set "DSHBIN=%NPXROOT%\%%D\node_modules\@deepseek-ai\dsh\lib\bin.js"
            )
        )
    )
)

if defined DSHBIN goto :run_local

rem --- 3) fallback: let npx resolve (and install) the package ---
where npx >nul 2>&1
if errorlevel 1 (
    echo [service] node/npx not found in PATH >> "%LOGFILE%"
    goto :eof
)
npx --yes @deepseek-ai/dsh@0.3.0-rc.3 web --no-open > "%LOGFILE%" 2>&1
goto :eof

:run_local
"%NODE%" "%DSHBIN%" web --no-open > "%LOGFILE%" 2>&1
goto :eof
