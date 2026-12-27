@echo off
rem build.bat - build gscpack.exe with MSVC (no cmake needed)
setlocal
set "VSDEV=C:\Program Files\Microsoft Visual Studio\18\Community\Common7\Tools\VsDevCmd.bat"
if not exist "%VSDEV%" set "VSDEV=C:\Program Files (x86)\Microsoft Visual Studio\2019\Community\Common7\Tools\VsDevCmd.bat"
call "%VSDEV%" -arch=x64 -no_logo
if errorlevel 1 (echo VsDevCmd failed & exit /b 1)
cd /d "%~dp0"
if not exist out mkdir out
del /q out\*.obj 2>nul
cl /nologo /O2 /W3 /EHsc /std:c++17 /D_CRT_SECURE_NO_WARNINGS /I src /Foout\ ^
  src\main.cpp src\ff.cpp src\zone.cpp src\sha256.cpp src\vendor\miniz.c ^
  /Fe:out\gscpack.exe
if errorlevel 1 (echo BUILD FAILED & exit /b 1)
copy /y pad_template.bin out\ >nul
echo BUILD OK: out\gscpack.exe
endlocal
