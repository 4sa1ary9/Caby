[CmdletBinding()]
param(
    [string]$Executable = (Join-Path (Split-Path -Parent $PSScriptRoot) 'publish/win-x64-aot/Caby.exe'),
    [ValidateRange(1, 60)][int]$SettleSeconds = 5
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
    throw '请在 Windows 上运行测量脚本。'
}
$exe = Get-Item -LiteralPath $Executable
if (Get-Process -Name $exe.BaseName -ErrorAction SilentlyContinue) {
    throw '请先从托盘退出所有正在运行的 Caby 实例。'
}
$settings = Join-Path $env:LOCALAPPDATA 'Caby/device-settings.json'
if (!(Test-Path -LiteralPath $settings) -or
    !(Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).OnboardingCompleted) {
    throw '请先启动 Caby 完成或跳过首启引导，再从托盘退出以测量常驻状态。'
}

$name = 'Local\Caby.MeasureReady.' + [Guid]::NewGuid().ToString('N')
$ready = [System.Threading.EventWaitHandle]::new($false, [System.Threading.EventResetMode]::ManualReset, $name)
try {
    $start = [Diagnostics.ProcessStartInfo]::new($exe.FullName, "--measure-ready-event $name")
    $start.UseShellExecute = $false
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $process = [Diagnostics.Process]::Start($start)
    while (!$ready.WaitOne(200)) {
        if ($process.HasExited) {
            throw "Caby 在启动阶段退出，退出代码为 $($process.ExitCode)。"
        }
        if ($clock.Elapsed.TotalSeconds -ge 30) {
            throw '启动 30 秒后仍未收到托盘就绪信号。'
        }
    }
    $clock.Stop()
    Start-Sleep -Seconds $SettleSeconds
    $process.Refresh()
    if ($process.HasExited) {
        throw 'Caby 在内存采样前已退出。'
    }

    [pscustomobject]@{
        PID = $process.Id
        StartupToTrayReadyMs = [Math]::Round($clock.Elapsed.TotalMilliseconds, 1)
        WorkingSetMB = [Math]::Round($process.WorkingSet64 / 1MB, 1)
        PrivateMemoryMB = [Math]::Round($process.PrivateMemorySize64 / 1MB, 1)
        SettleSeconds = $SettleSeconds
    }
} finally {
    $ready.Dispose()
}
