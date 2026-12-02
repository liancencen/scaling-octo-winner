@echo off
chcp 65001 >nul
cd /d "%~dp0"
set EXE_PATH=%~dp0bin\Release\net10.0-windows\MyStockWidget.exe

if not exist "%EXE_PATH%" (
    echo 尚未建置程式，正在自動編譯...
    dotnet build -c Release
    if errorlevel 1 (
        echo 編譯失敗，請檢查錯誤訊息。
        pause
        exit /b 1
    )
)

start "" "%EXE_PATH%"
