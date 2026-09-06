# Build ./meshoptimizer into build/meshopt_windows.lib (static, x64) with MSVC.
# Needs cl.exe / lib.exe on PATH (a VS developer environment).
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

if (Test-Path obj) { Remove-Item -Recurse -Force obj }
New-Item -ItemType Directory -Force -Path obj, build | Out-Null

# /MT static CRT: Odin links the static UCRT (libucrt.lib), so /MD's import
# stubs (__imp_*) would not resolve. /GR- no RTTI; /Zc:threadSafeInit- no
# static-init guards, so no C++ runtime dep. /DNDEBUG compiles out asserts,
# dropping the _wassert CRT dependency.
$flags = @("/nologo", "/std:c++14", "/O2", "/DNDEBUG", "/GR-", "/Zc:threadSafeInit-", "/MT", "/c")

$objs = @()
Get-ChildItem meshoptimizer/src/*.cpp | ForEach-Object {
	$obj = "obj/$($_.BaseName).obj"
	Write-Host "compiling $($_.Name)"
	& cl @flags $_.FullName "/Fo$obj"
	if ($LASTEXITCODE -ne 0) { throw "cl failed on $($_.Name)" }
	$objs += $obj
}

Write-Host "compiling shim.cpp"
& cl @flags scripts/shim.cpp "/Foobj/shim.obj"
if ($LASTEXITCODE -ne 0) { throw "cl failed on shim.cpp" }
$objs += "obj/shim.obj"

& lib /nologo /OUT:build/meshopt_windows.lib $objs
if ($LASTEXITCODE -ne 0) { throw "lib failed" }
Write-Host "built build/meshopt_windows.lib"
