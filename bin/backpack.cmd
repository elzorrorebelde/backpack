@echo off
setlocal enabledelayedexpansion

if "%~1"=="" goto :usage
set "ACTION=%~1"
set "FLAG=%~2"

REM --- Resolve Backpack root from script location ---
set "BACKPACK_DIR=%~dp0.."
for %%I in ("%BACKPACK_DIR%") do set "BACKPACK_DIR=%%~fI"

REM --- Verify installation ---
if not exist "%BACKPACK_DIR%\ensure.el" (
    echo Error: This script must be run from the Backpack installation directory>&2
    echo Expected to find ensure.el in: %BACKPACK_DIR%>&2
    exit /b 1
)
if not exist "%BACKPACK_DIR%\base-packages" (
    echo Error: This script must be run from the Backpack installation directory>&2
    echo Expected to find base-packages\ in: %BACKPACK_DIR%>&2
    exit /b 1
)

REM --- Convert backslashes to forward slashes for Emacs.
REM     NOTE: do not name this BACKPACK_EMACS_DIR or anything that case-
REM     insensitively matches "emacs_dir" -- on Windows that would shadow
REM     Emacs's own reserved emacs_dir variable (see src/emacs.c
REM     decode_env_path) and break data-directory / exec-directory
REM     resolution, causing fatal "charsets: No such file or directory". ---
set "BACKPACK_DIR_FWD=%BACKPACK_DIR:\=/%"

REM --- Defensive: clear any inherited emacs_dir so a parent shell that
REM     happens to export it cannot poison Emacs's path resolution. ---
set "emacs_dir="

if "%ACTION%"=="ensure" goto :ensure
if "%ACTION%"=="gc" goto :gc
if "%ACTION%"=="bench" goto :bench
if "%ACTION%"=="profile" goto :profile
echo Error: unknown action '%ACTION%'>&2
echo Available actions: ensure, gc, bench, profile>&2
exit /b 1

:ensure
set "VERBOSE=nil"
set "AOT=nil"
set "JOBS=nil"
shift
:ensure_parse_args
if "%~1"=="" goto :ensure_run
if /I "%~1"=="--verbose" (
    set "VERBOSE=t"
    shift
    goto :ensure_parse_args
)
if /I "%~1"=="-v" (
    set "VERBOSE=t"
    shift
    goto :ensure_parse_args
)
if /I "%~1"=="--aot" (
    set "AOT=t"
    shift
    goto :ensure_parse_args
)
if /I "%~1"=="-a" (
    set "AOT=t"
    shift
    goto :ensure_parse_args
)
if /I "%~1"=="-j" goto :ensure_jobs
if /I "%~1"=="--jobs" goto :ensure_jobs
echo Error: unknown ensure flag '%~1'>&2
echo Usage: backpack ensure [--verbose] [--aot] [-j N^|--jobs N]>&2
exit /b 1

:ensure_jobs
if "%~2"=="" (
    echo Error: %~1 requires a number>&2
    echo Usage: backpack ensure [--verbose] [--aot] [-j N^|--jobs N]>&2
    exit /b 1
)
set "JOBS=%~2"
shift
shift
goto :ensure_parse_args

:ensure_run
if not "%JOBS%"=="nil" (
    set "JOBS_NUM=%JOBS%"
    set "JOBS_CHECK=%JOBS%"
    set "JOBS_CHECK=!JOBS_CHECK:0=!"
    set "JOBS_CHECK=!JOBS_CHECK:1=!"
    set "JOBS_CHECK=!JOBS_CHECK:2=!"
    set "JOBS_CHECK=!JOBS_CHECK:3=!"
    set "JOBS_CHECK=!JOBS_CHECK:4=!"
    set "JOBS_CHECK=!JOBS_CHECK:5=!"
    set "JOBS_CHECK=!JOBS_CHECK:6=!"
    set "JOBS_CHECK=!JOBS_CHECK:7=!"
    set "JOBS_CHECK=!JOBS_CHECK:8=!"
    set "JOBS_CHECK=!JOBS_CHECK:9=!"
    if not "!JOBS_CHECK!"=="" (
        echo Error: --jobs must be a positive number, got '%JOBS%'>&2
        exit /b 1
    )
    if "!JOBS_NUM!"=="0" (
        echo Error: --jobs must be a positive number, got '%JOBS%'>&2
        exit /b 1
    )
)
if "!VERBOSE!"=="t" (
    echo Backpack: Synchronizing packages ^(verbose^)...
) else (
    echo Backpack: Synchronizing packages...
)
if "!AOT!"=="t" echo Backpack: Ahead-of-time native compilation enabled.
echo Backpack directory: %BACKPACK_DIR%
echo.
emacs --batch --eval "(setq user-emacs-directory \"%BACKPACK_DIR_FWD%/\")" --eval "(setq backpack-ensure-verbose !VERBOSE!)" --eval "(setq backpack-ensure-aot !AOT! backpack-ensure-jobs !JOBS!)" -l "%BACKPACK_DIR_FWD%/ensure.el"
exit /b %errorlevel%

:gc
set "DRY_RUN=nil"
if "%FLAG%"=="--dry-run" set "DRY_RUN=t"
if "%FLAG%"=="-n" set "DRY_RUN=t"
if "!DRY_RUN!"=="t" (
    echo Backpack: Garbage collection ^(dry run^)...
) else (
    echo Backpack: Garbage collection...
)
echo Backpack directory: %BACKPACK_DIR%
echo.
emacs --batch --eval "(setq user-emacs-directory \"%BACKPACK_DIR_FWD%/\")" --eval "(setq backpack-gc-dry-run !DRY_RUN!)" -l "%BACKPACK_DIR_FWD%/gc.el"
exit /b %errorlevel%

:profile
shift
set "PROF_KEEP_OPEN=0"
set "PROF_TTY=0"
set "PROF_JSON=0"
:profile_parse_args
if "%~1"=="" goto :profile_run
if /I "%~1"=="--keep-open" set "PROF_KEEP_OPEN=1"
if /I "%~1"=="--tty" set "PROF_TTY=1"
if /I "%~1"=="--json" set "PROF_JSON=1"
if /I not "%~1"=="--keep-open" if /I not "%~1"=="--tty" if /I not "%~1"=="--json" (
    echo Error: unknown profile flag '%~1'>&2
    echo Usage: backpack profile [--tty] [--keep-open] [--json]>&2
    exit /b 1
)
shift
goto :profile_parse_args

:profile_run
if "!PROF_JSON!"=="1" if "!PROF_KEEP_OPEN!"=="1" (
    echo Error: --json cannot be combined with --keep-open>&2
    exit /b 1
)
set "PROF_ARGS="
if "!PROF_TTY!"=="1" set "PROF_ARGS=-nw"

set "OUTDIR=%BACKPACK_DIR%\.cache\etc\startup"
if not exist "%OUTDIR%" mkdir "%OUTDIR%"

if "!PROF_JSON!"=="0" (
    echo Backpack: Profiling a real Emacs startup...
    echo Backpack directory: %BACKPACK_DIR%
    echo.
)

set "BACKPACK_INTERNAL_PROFILE_STARTUP=1"
if "!PROF_JSON!"=="1" (
    set "PROF_EVAL=(setq backpack-startup-profile--exit t backpack-startup-profile--show nil backpack-startup-profile--json t)"
) else if "!PROF_KEEP_OPEN!"=="1" (
    set "PROF_EVAL=(setq backpack-startup-profile--exit nil backpack-startup-profile--show t)"
) else (
    set "PROF_EVAL=(setq backpack-startup-profile--exit t backpack-startup-profile--show nil)"
)

start /wait "" emacs.exe --init-directory "%BACKPACK_DIR_FWD%/" --eval "!PROF_EVAL!" !PROF_ARGS!
set "STATUS=!errorlevel!"

if "!PROF_JSON!"=="1" (
    REM JSON is written to a file; never mix terminal output into it.
    set "NEWEST="
    for /f "delims=" %%F in ('dir /b /o-d "%OUTDIR%\*.json" 2^>nul') do (
        if not defined NEWEST set "NEWEST=%OUTDIR%\%%F"
    )
    if defined NEWEST (
        type "!NEWEST!"
    ) else if exist "%OUTDIR%\last.json" (
        type "%OUTDIR%\last.json"
    ) else (
        echo Error: no JSON startup profile was produced>&2
        if "!STATUS!"=="0" set "STATUS=1"
    )
) else (
    REM Newest profile written by this run.
    set "NEWEST="
    for /f "delims=" %%F in ('dir /b /o-d "%OUTDIR%\startup-*.txt" 2^>nul') do (
        if not defined NEWEST set "NEWEST=%OUTDIR%\%%F"
    )
    if defined NEWEST (
        type "!NEWEST!"
    ) else if exist "%OUTDIR%\last.txt" (
        type "%OUTDIR%\last.txt"
    ) else (
        echo Error: no startup profile was produced>&2
        if "!STATUS!"=="0" set "STATUS=1"
    )
)
exit /b !STATUS!

:bench
echo Backpack: Running benchmark suite...
echo Backpack directory: %BACKPACK_DIR%
echo.
echo Tip: set BACKPACK_BENCH_FILTER=substring to run a subset
echo      set BACKPACK_BENCH_ITERATIONS=N to override the default sample count
echo.
emacs --batch --eval "(setq user-emacs-directory \"%BACKPACK_DIR_FWD%/\")" -l "%BACKPACK_DIR_FWD%/bench.el"
exit /b %errorlevel%

:usage
echo Error: missing argument>&2
echo Usage: backpack ^<action^> [flags]>&2
echo.>&2
echo Available actions:>&2
echo   ensure [--verbose] [--aot] [-j N]>&2
echo                   Install and build all packages ^(without activation^)>&2
echo                   --aot natively compiles them ahead of time ^(last step^)>&2
echo   gc [--dry-run]  Remove orphaned packages no longer needed>&2
echo   bench           Run the Backpack benchmark suite ^(A/B vs :os windows^)>&2
echo   profile [--tty] [--keep-open] [--json]>&2
echo                   Profile a real startup and print the report>&2
echo                   ^(--json prints machine-readable JSON^)>&2
exit /b 1