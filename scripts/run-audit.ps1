<#
.SYNOPSIS
RAM-safe PowerShell wrapper for flutter_rails_audit (prefers compiled AOT binary in bin\).

.DESCRIPTION
Detects live available RAM, prefers the fresh native AOT binary in bin\ when
available, otherwise falls back to Dart VM with --old_gen_heap_size, refuses to
launch under critically low RAM, prepares tool dependencies lazily, and adds
--no-resolve automatically on low-memory profiles unless overridden.
All wrapper notices are written to stderr so stdout stays clean for JSON/SARIF/agent.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [object[]]$AuditArgs = @()
)

$ErrorActionPreference = 'Stop'

# PowerShell turns an unquoted `a,b` into an array; restore the comma list the CLI expects.
$AuditArgs = @($AuditArgs | ForEach-Object { if ($_ -is [array]) { $_ -join ',' } else { "$_" } })
$CriticalAvailMb = 384

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SkillDir = (Resolve-Path (Join-Path $ScriptDir '..')).Path
$ToolDir = Join-Path $SkillDir 'tool'
$AuditEntry = Join-Path $ToolDir 'bin\flutter_rails_audit.dart'
$AotBin = Join-Path $SkillDir 'bin\flutter_rails_audit.exe'

function Write-Notice {
  param([string]$Message)
  [Console]::Error.WriteLine($Message)
}

function Clamp-Int {
  param([int]$Value, [int]$Min, [int]$Max)
  if ($Value -lt $Min) { return $Min }
  if ($Value -gt $Max) { return $Max }
  return $Value
}

function Test-AotFresh {
  if ($env:FLUTTER_RAILS_NO_AOT -eq '1') { return $false }
  if (-not (Test-Path -LiteralPath $AotBin)) { return $false }
  $aotTime = (Get-Item -LiteralPath $AotBin).LastWriteTimeUtc
  foreach ($candidate in @($AuditEntry, (Join-Path $ToolDir 'pubspec.lock'))) {
    if ((Test-Path -LiteralPath $candidate) -and ((Get-Item -LiteralPath $candidate).LastWriteTimeUtc -gt $aotTime)) {
      return $false
    }
  }
  $srcDir = Join-Path $ToolDir 'lib\src'
  if (Test-Path -LiteralPath $srcDir) {
    foreach ($f in Get-ChildItem -LiteralPath $srcDir -Filter '*.dart' -File) {
      if ($f.LastWriteTimeUtc -gt $aotTime) { return $false }
    }
  }
  return $true
}

function Get-SystemMemoryMb {
  try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $totalMb = [int][math]::Floor($os.TotalVisibleMemorySize / 1024)
    $availMb = [int][math]::Floor($os.FreePhysicalMemory / 1024)
    return @{ TotalMb = $totalMb; AvailMb = $availMb }
  } catch {
    return @{ TotalMb = 0; AvailMb = 0 }
  }
}

function Get-MemoryProfile {
  param([int]$TotalMb, [int]$AvailMb)
  if ($TotalMb -le 0 -or $AvailMb -le 0) {
    return @{
      Profile = 'medium'
      HeapMb = 1024
      DefaultResolve = $true
      RecommendedJobs = 2
    }
  }
  $quarter = [int][math]::Floor($AvailMb / 4)
  if ($AvailMb -lt 2048 -or $TotalMb -le 8192) {
    return @{
      Profile = 'low'
      HeapMb = (Clamp-Int $quarter 256 512)
      DefaultResolve = $false
      RecommendedJobs = 1
    }
  }
  if ($AvailMb -lt 6144) {
    return @{
      Profile = 'medium'
      HeapMb = (Clamp-Int $quarter 512 1024)
      DefaultResolve = $true
      RecommendedJobs = 2
    }
  }
  return @{
    Profile = 'high'
    HeapMb = (Clamp-Int $quarter 1024 2048)
    DefaultResolve = $true
    RecommendedJobs = 4
  }
}

if (-not (Test-Path -LiteralPath $AuditEntry) -and -not (Test-Path -LiteralPath $AotBin)) {
  Write-Notice "Error: audit entry point not found at $AuditEntry"
  exit 1
}

$mem = Get-SystemMemoryMb
$prof = Get-MemoryProfile -TotalMb $mem.TotalMb -AvailMb $mem.AvailMb
$heapMb = $prof.HeapMb

if ($env:FLUTTER_RAILS_MAX_MEM_MB) {
  $parsed = 0
  if (-not [int]::TryParse($env:FLUTTER_RAILS_MAX_MEM_MB, [ref]$parsed) -or $parsed -lt 64) {
    Write-Notice 'Error: FLUTTER_RAILS_MAX_MEM_MB must be an integer >= 64.'
    exit 64
  }
  $heapMb = $parsed
}

if ($env:FLUTTER_RAILS_PRINT_MEMORY -eq '1') {
  $defRes = if ($prof.DefaultResolve) { 1 } else { 0 }
  Write-Notice ("total_mb=$($mem.TotalMb) avail_mb=$($mem.AvailMb) profile=$($prof.Profile) heap_mb=$heapMb default_resolve=$defRes recommended_jobs=$($prof.RecommendedJobs)")
  exit 0
}

$subcmd = if ($AuditArgs.Count -gt 0) { $AuditArgs[0] } else { '' }
$hasHelp = $false
$hasResolveFlag = $false
$hasMaxMemFlag = $false
$hasLowMemFlag = $false
foreach ($arg in $AuditArgs) {
  if ($arg -eq '-h' -or $arg -eq '--help') { $hasHelp = $true }
  if ($arg -eq '--resolve' -or $arg -eq '--no-resolve') { $hasResolveFlag = $true }
  if ($arg -eq '--max-memory-mb' -or $arg.StartsWith('--max-memory-mb=')) { $hasMaxMemFlag = $true }
  if ($arg -eq '--low-memory') { $hasLowMemFlag = $true }
}

if (-not $hasHelp -and $env:FLUTTER_RAILS_FORCE_MEM -ne '1') {
  if ($mem.AvailMb -gt 0 -and $mem.AvailMb -lt $CriticalAvailMb) {
    Write-Notice "Error: only $($mem.AvailMb) MB RAM available (minimum $CriticalAvailMb MB to launch Dart safely)."
    Write-Notice 'Use lightweight rg / git grep fallback searches from references/refactor-audit.md,'
    Write-Notice 'free memory and retry, or set $env:FLUTTER_RAILS_FORCE_MEM="1" to override.'
    exit 75
  }
}

$useAot = Test-AotFresh
$dartCmd = $null
if (-not $useAot) {
  $dartCmd = Get-Command dart -ErrorAction SilentlyContinue
  if (-not $dartCmd) {
    Write-Notice 'Error: dart SDK not found on PATH.'
    Write-Notice "Fallback: run the rg / git grep patterns in $(Join-Path $SkillDir 'references\refactor-audit.md')."
    exit 1
  }
}

$modeLabel = if ($useAot) { 'aot' } else { 'jit' }
if ($mem.TotalMb -gt 0 -and $mem.AvailMb -gt 0) {
  Write-Notice "[flutter-rails] RAM: $($mem.AvailMb) MB free / $($mem.TotalMb) MB total | profile=$($prof.Profile) | heap=$heapMb MB | recommended -j $($prof.RecommendedJobs) | mode=$modeLabel"
} else {
  Write-Notice "[flutter-rails] RAM: unknown | profile=$($prof.Profile) | heap=$heapMb MB | recommended -j $($prof.RecommendedJobs) | mode=$modeLabel"
}

$extraArgs = @() + $AuditArgs
$skipMemFlags = $subcmd -in @('rules', 'explain', 'doctor', 'init', 'trace')
if (-not $hasHelp -and -not $skipMemFlags) {
  if (-not $hasMaxMemFlag) {
    $extraArgs += @('--max-memory-mb', "$heapMb")
  }
  if ($prof.Profile -eq 'low' -and -not $hasResolveFlag -and -not $hasLowMemFlag) {
    Write-Notice '[flutter-rails] Low-memory profile: adding --no-resolve to avoid analyzer spikes.'
    $extraArgs += '--no-resolve'
  }
}

if ($useAot) {
  & $AotBin @extraArgs
  exit $LASTEXITCODE
}

$packageConfig = Join-Path $ToolDir '.dart_tool\package_config.json'
if (-not $hasHelp -and -not (Test-Path -LiteralPath $packageConfig)) {
  Write-Notice '[flutter-rails] Preparing tool dependencies (dart pub get --enforce-lockfile)...'
  # Windows PowerShell 5.1 cannot parse `1>&2`, so forward stdout line by line.
  & $dartCmd.Source "--old_gen_heap_size=$heapMb" pub get --directory $ToolDir --enforce-lockfile |
    ForEach-Object { Write-Notice "$_" }
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$finalArgs = @("--old_gen_heap_size=$heapMb", $AuditEntry) + $extraArgs
& $dartCmd.Source @finalArgs
exit $LASTEXITCODE
