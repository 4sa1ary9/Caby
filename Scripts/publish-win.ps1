[CmdletBinding()]
param([switch]$Aot)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'src/CabyApp/CabyApp.csproj'
$folder = if ($Aot) { 'win-x64-aot' } else { 'win-x64-single' }
$output = Join-Path $root "publish/$folder"
$publishArgs = @(
    'publish', $project, '-c', 'Release', '-r', 'win-x64',
    '--self-contained', 'true', '-o', $output,
    '-p:DebugType=None', '-p:DebugSymbols=false',
    '-p:EnableAotAnalyzer=true', '-p:EnableTrimAnalyzer=true',
    '-warnaserror'
)

if ($Aot) {
    if ($env:OS -ne 'Windows_NT') {
        throw '请在安装了 .NET 10 SDK、MSVC C++ 工具和 Windows SDK 的 Windows 上发布 NativeAOT。'
    }
    $publishArgs += '-p:PublishAot=true'
} else {
    $publishArgs += @('-p:PublishSingleFile=true', '-p:IncludeNativeLibrariesForSelfExtract=true')
}

$env:DOTNET_CLI_HOME = Join-Path $root '.cache/dotnet'
$env:NUGET_PACKAGES = Join-Path $root '.cache/nuget'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:AVALONIA_TELEMETRY_OPTOUT = '1'

& dotnet @publishArgs
if ($LASTEXITCODE -ne 0) {
    throw "发布失败，dotnet 退出代码为 $LASTEXITCODE。"
}

$exe = Get-Item -LiteralPath (Join-Path $output 'Caby.exe')
$total = (Get-ChildItem -LiteralPath $output -File -Recurse | Measure-Object Length -Sum).Sum
Write-Host ('{0}  {1:N1} MB（发布目录共 {2:N1} MB）' -f $exe.FullName, ($exe.Length / 1MB), ($total / 1MB))
if ($Aot) {
    Write-Host '分发整个目录，以保留 SQLite 等原生依赖。'
}
Write-Host "完成首次引导并从托盘退出后，运行 .\Scripts\measure-memory.ps1 -Executable `"$($exe.FullName)`"。"
