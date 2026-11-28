@echo off
cd /d "%~dp0"
py -m pip install -r requirements.txt
if errorlevel 1 (
    echo.
    echo Nao foi possivel instalar as dependencias. Verifique se o Python esta instalado.
    pause
    exit /b 1
)
echo.
echo Dependencias instaladas.
pause
