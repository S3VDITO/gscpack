@echo off
rem build.bat - build gscpack.exe with MSVC (no cmake needed)
setlocal
set "VSDEV=C:\Program Files\Microsoft Visual Studio\18\Community\Common7\Tools\VsDevCmd.bat"
if not exist "%VSDEV%" set "VSDEV=C:\Program Files (x86)\Microsoft Visual Studio\2019\Community\Common7\Tools\VsDevCmd.bat"
call "%VSDEV%" -arch=x64 -no_logo
if errorlevel 1 (echo VsDevCmd failed & exit /b 1)
cd /d "%~dp0"
if not exist out mkdir out

rem ---- fetch gsc-tool.exe if missing (kept out of git; GPL-3.0, see tools/gsc-tool/README.md)
if not exist "tools\gsc-tool\gsc-tool.exe" (
  if exist "C:\Users\evgen\TeknoGSC-ref\tools\gsc-tool.exe" (
    copy /y "C:\Users\evgen\TeknoGSC-ref\tools\gsc-tool.exe" "tools\gsc-tool\gsc-tool.exe" >nul
    echo gsc-tool.exe: copied from local TeknoGSC-ref
  ) else (
    echo gsc-tool.exe: downloading release 1.6.2 from GitHub...
    curl -sL -o out\gsc-tool.zip https://github.com/xensik/gsc-tool/releases/download/1.6.2/windows-x64-release.zip
    powershell -NoProfile -Command "Expand-Archive -Force out\gsc-tool.zip out\gsc-tool-zip"
    for /r out\gsc-tool-zip %%f in (gsc-tool.exe) do copy /y "%%f" "tools\gsc-tool\gsc-tool.exe" >nul
    rmdir /s /q out\gsc-tool-zip & del /q out\gsc-tool.zip
  )
)
if not exist "tools\gsc-tool\gsc-tool.exe" (echo FAILED to fetch gsc-tool.exe & exit /b 1)

rc /nologo /fo out\gsc_tool.res src\gsc_tool.rc
if errorlevel 1 (echo rc failed & exit /b 1)
cl /nologo /O2 /W3 /EHsc /std:c++17 /D_CRT_SECURE_NO_WARNINGS /I src /Foout\ ^
  src\main.cpp src\pipeline.cpp src\ff.cpp src\zone.cpp src\sha256.cpp src\vendor\miniz.c ^
  out\gsc_tool.res /Fe:out\gscpack.exe
if errorlevel 1 (echo BUILD FAILED & exit /b 1)
copy /y pad_template.bin out\ >nul
echo BUILD OK: out\gscpack.exe
endlocal
