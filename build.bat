@echo off
setlocal
cd /d "%~dp0"
echo === RMRP Assistant: build ===

where py >nul 2>nul
if errorlevel 1 goto :nopython

if not exist .venv py -3 -m venv .venv
call .venv\Scripts\activate.bat

python -m pip install --upgrade pip
pip install -r requirements.txt
if errorlevel 1 goto :fail
pip install -r requirements-voice.txt
if errorlevel 1 echo [!] Optional pyttsx3 (read answers aloud) was not installed - the app will be built without it.
pip install pyinstaller
if errorlevel 1 goto :fail

if exist build rmdir /s /q build
if exist dist rmdir /s /q dist

pyinstaller --noconfirm --clean --windowed --exclude-module tkinter --exclude-module unittest --name RMRPAssistant --icon app.ico --add-data "app.ico;." --collect-all vosk --collect-all sounddevice --collect-all _sounddevice_data --hidden-import pyttsx3 --hidden-import pyttsx3.drivers --hidden-import pyttsx3.drivers.sapi5 --hidden-import win32com.client --hidden-import keyring.backends.Windows main.py
if errorlevel 1 goto :fail

echo.
echo Done: dist\RMRPAssistant\RMRPAssistant.exe

for /f "tokens=3 delims= " %%v in ('findstr /b "APP_VERSION" main.py') do set "APPVER=%%~v"
set "ISCC="
set "ISCC_PF86=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
set "ISCC_PF=%ProgramFiles%\Inno Setup 6\ISCC.exe"
set "ISCC_USER=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe"
call :findiscc
if defined ISCC goto :haveiscc

echo Inno Setup not found, trying to install it with winget...
winget install -e --id JRSoftware.InnoSetup --silent --accept-package-agreements --accept-source-agreements >nul 2>nul
call :findiscc
if defined ISCC goto :haveiscc

echo.
echo [!] Inno Setup not found. Download it from https://jrsoftware.org/isdl.php , install it and run build.bat again
echo     to get RMRPAssistant_Setup.exe. Meanwhile you can run dist\RMRPAssistant\RMRPAssistant.exe
pause
exit /b 0

:haveiscc
"%ISCC%" /DAppVersion=%APPVER% installer.iss
if errorlevel 1 goto :fail
echo.
echo Installer: installer_output\RMRPAssistant_Setup.exe
pause
exit /b 0

:findiscc
if exist "%ISCC_PF86%" set "ISCC=%ISCC_PF86%"
if exist "%ISCC_PF%" set "ISCC=%ISCC_PF%"
if exist "%ISCC_USER%" set "ISCC=%ISCC_USER%"
exit /b 0

:nopython
echo Python not found. Trying to install Python 3.12 with winget...
winget install -e --id Python.Python.3.12 --silent --accept-package-agreements --accept-source-agreements
echo.
echo If the install finished, CLOSE this window and run build.bat again (Windows needs a new window to see Python).
echo If winget is missing, install Python 3.12 from https://www.python.org/downloads/ and tick "Add python.exe to PATH".
pause
exit /b 1

:fail
echo.
echo [X] Build failed. Copy the text above and send it to me.
pause
exit /b 1
