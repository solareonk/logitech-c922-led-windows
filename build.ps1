<#
    build.ps1 - compile C922Led.exe

    Uses the C# compiler bundled with .NET Framework 4, which is present on every
    Windows installation. No SDK, no NuGet, no Visual Studio required.
#>
[CmdletBinding()]
param(
    [string]$Out = (Join-Path $PSScriptRoot 'C922Led.exe')
)

$ErrorActionPreference = 'Stop'

$src = Join-Path $PSScriptRoot 'src\C922Led.cs'
if (-not (Test-Path $src)) { throw "Source not found: $src" }

$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path $csc)) { throw 'csc.exe not found. Is .NET Framework 4 installed?' }

Write-Host "Compiler : $csc"
Write-Host "Source   : $src"
Write-Host "Output   : $Out"

& $csc /nologo /target:exe /optimize+ /platform:anycpu /out:"$Out" "$src"
if ($LASTEXITCODE -ne 0) { throw "Compilation failed with exit code $LASTEXITCODE" }

Write-Host ''
Write-Host "Built $Out" -ForegroundColor Green
Write-Host 'Run it with no arguments for the interactive console, or: C922Led.exe off'
