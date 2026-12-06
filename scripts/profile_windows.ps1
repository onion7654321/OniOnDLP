param([Parameter(Mandatory=$true)][string]$Exe, [int]$IdleSeconds=15)
$ErrorActionPreference = 'Stop'
$exePath = (Resolve-Path $Exe).Path
$watch = [Diagnostics.Stopwatch]::StartNew()
$root = Start-Process -FilePath $exePath -WorkingDirectory (Split-Path $exePath) -PassThru
function Get-AppTree([int]$RootPid) {
    $all = Get-CimInstance Win32_Process
    $ids = [Collections.Generic.HashSet[int]]::new()
    [void]$ids.Add($RootPid)
    do {
        $changed = $false
        foreach ($p in $all) {
            if ($ids.Contains([int]$p.ParentProcessId) -and $ids.Add([int]$p.ProcessId)) { $changed = $true }
        }
    } while ($changed)
    Get-Process -Id @($ids) -ErrorAction SilentlyContinue
}
$firstWindow = $null
while ($watch.Elapsed.TotalSeconds -lt 30) {
    $procs = @(Get-AppTree $root.Id)
    if ($procs | Where-Object { $_.MainWindowHandle -ne 0 }) { $firstWindow = $watch.Elapsed.TotalSeconds; break }
    if (!$procs) { throw 'Application exited before a window was detected.' }
    Start-Sleep -Milliseconds 150
}
if ($null -eq $firstWindow) { Write-Warning 'Window not detected within 30 seconds.' }
else { Write-Host ('First window detected: {0:N2} seconds (includes process polling, not exact first paint)' -f $firstWindow) }
Start-Sleep -Seconds 5
$before = @(Get-AppTree $root.Id)
$cpu1 = ($before | Measure-Object CPU -Sum).Sum
$timer = [Diagnostics.Stopwatch]::StartNew()
Start-Sleep -Seconds $IdleSeconds
$after = @(Get-AppTree $root.Id)
$cpu2 = ($after | Measure-Object CPU -Sum).Sum
$ram = ($after | Measure-Object WorkingSet64 -Sum).Sum
$cpu = if ($after.Count -eq $before.Count -and $cpu2 -ge $cpu1) { 100 * ($cpu2 - $cpu1) / ($timer.Elapsed.TotalSeconds * [Environment]::ProcessorCount) } else { $null }
$after | Select-Object Id, ProcessName, @{N='WorkingSet_MB'; E={[math]::Round($_.WorkingSet64/1MB,1)}} | Format-Table -AutoSize
Write-Host ('Total process working set: {0:N1} MB (shared pages can be counted twice)' -f ($ram/1MB))
if ($null -ne $cpu) { Write-Host ('Approx idle CPU: {0:N2}% of total logical CPUs' -f $cpu) }
else { Write-Warning 'Process tree changed; CPU estimate omitted.' }
Write-Host 'The app is left running for further manual testing.'
