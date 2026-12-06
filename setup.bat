@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
    py -3.12 -m venv .venv
    if errorlevel 1 goto :failed
)
.venv\Scripts\python.exe -c "import sys; assert (3,11) <= sys.version_info[:2] < (3,14), 'Use Python 3.12'"
if errorlevel 1 goto :failed
.venv\Scripts\python.exe -m pip install -r requirements.txt
if errorlevel 1 goto :failed
if exist "Font.zip" (
    .venv\Scripts\python.exe scripts\import_fonts.py Font.zip
    if errorlevel 1 goto :failed
) else (
    echo Font.zip not found. Default font will be used if Inter is not installed.
)
echo Setup complete. Run run.bat.
exit /b 0
:failed
echo Setup failed. Check Python 3.12 and the error above.
exit /b 1
