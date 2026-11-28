@echo off
rem Creates the virtual environment if needed, installs dependencies, starts Streamlit (SPEC section 3).
setlocal
cd /d "%~dp0"

if not exist ".venv\Scripts\python.exe" (
    echo Creating virtual environment in .venv ...
    python -m venv .venv
    if errorlevel 1 (
        echo ERROR: could not create .venv. Is Python 3 installed and on PATH?
        exit /b 1
    )
)

call ".venv\Scripts\activate.bat"

echo Installing dependencies ...
python -m pip install --disable-pip-version-check -q -r requirements.txt
if errorlevel 1 (
    echo ERROR: dependency installation failed.
    exit /b 1
)

if not exist "frontend\app.py" (
    echo frontend\app.py does not exist yet. It is built in milestone M4.
    exit /b 1
)

streamlit run frontend\app.py
