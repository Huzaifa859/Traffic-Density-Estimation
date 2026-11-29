@echo off
rem Creates the virtual environment if needed, installs dependencies and starts
rem the web app (FastAPI server + the React UI in web/dist) at http://localhost:8000.
rem The older Streamlit UI is still available through run_streamlit.bat.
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

if not exist "web\dist\index.html" (
    echo The web frontend is not built. With Node.js installed, run:  cd web ^&^& npm install ^&^& npm run build
    exit /b 1
)

python -m server
