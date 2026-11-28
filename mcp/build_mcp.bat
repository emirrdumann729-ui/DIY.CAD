@echo off
rem Builds build\diycad-mcp.exe (the MCP server that lets AI applications use DIY.CAD).
rem Uses the C# compiler that is part of Windows (.NET Framework 4); nothing needs to be installed.
rem Usage: mcp\build_mcp.bat <version>     e.g. mcp\build_mcp.bat 0.9.6
setlocal
cd /d "%~dp0"
set VER=%~1
if "%VER%"=="" set VER=0.0.0
set CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" (
  echo C# compiler not found: %CSC%
  exit /b 1
)
if not exist ..\build mkdir ..\build
> "%TEMP%\diycad_mcp_version.cs" echo [assembly: System.Reflection.AssemblyVersion("%VER%.0")]
"%CSC%" /nologo /target:exe /platform:x64 /optimize+ /warn:4 /warnaserror+ /win32icon:..\icon.ico /resource:tools.json,tools.json /reference:System.Web.Extensions.dll /out:..\build\diycad-mcp.exe diycad_mcp.cs "%TEMP%\diycad_mcp_version.cs"
set ERR=%ERRORLEVEL%
del "%TEMP%\diycad_mcp_version.cs" >nul 2>nul
exit /b %ERR%
