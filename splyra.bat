@echo off
setlocal
where py >nul 2>nul
if not errorlevel 1 goto :use_py
where python >nul 2>nul
if not errorlevel 1 goto :use_python
where python3 >nul 2>nul
if not errorlevel 1 goto :use_python3
echo [Splyra] Python 3 not found. Please install Python 3.8+ from https://www.python.org/ 1>&2
exit /b 1

:use_py
py -3 "%~dp0splyra" %*
exit /b %ERRORLEVEL%

:use_python
python "%~dp0splyra" %*
exit /b %ERRORLEVEL%

:use_python3
python3 "%~dp0splyra" %*
exit /b %ERRORLEVEL%
