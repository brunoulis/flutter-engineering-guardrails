<#
.SYNOPSIS
Universal one-command, memory-safe installer for flutter-engineering-guardrails.

.DESCRIPTION
Downloads a lightweight runtime payload (~350 KB, zero Node/npm required) into a
single canonical directory (~/.agents/skills/flutter-engineering-guardrails or
<project>\.agents\skills\flutter-engineering-guardrails) and creates NTFS
Directory Junctions (no administrator rights needed) for detected harnesses.

Usage:
  irm https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.ps1 | iex
  $env:FLUTTER_RAILS_SCOPE="project"; irm https://raw.githubusercontent.com/brunoulis/flutter-engineering-guardrails/main/install.ps1 | iex
  .\install.ps1 -Project . -Agent claude-code,cursor
#>

[CmdletBinding()]
param(
  [switch]$Global,
  [string]$Project = '',
  [string[]]$Agent = @(),
  [switch]$All,
  [switch]$Copy,
  [switch]$WithTool,
  [int]$MaxMemoryMb = 0,
  [string]$Ref = '',
  [string]$Source = '',
  [switch]$DryRun,
  [switch]$ListAgents,
  [switch]$Uninstall,
  [switch]$Force,
  [switch]$Help
)

$ErrorActionPreference = 'Stop'

$SkillName = 'flutter-engineering-guardrails'
$RepoOwner = 'brunoulis'
$RepoName = 'flutter-engineering-guardrails'
$DefaultRef = 'main'
$MinToolAvailMb = 768
$ManifestName = '.install-manifest'

$AllAgents = @('agents', 'claude-code', 'cursor', 'gemini-cli', 'opencode', 'windsurf', 'copilot', 'hermes', 'roo', 'cline')

function Show-Usage {
  @'
Install flutter-engineering-guardrails (universal, zero-Node, memory-safe).

Parameters:
  -Global                Install for the current user (default)
  -Project <dir>         Install into a project directory
  -Agent <list>          Comma-separated agents (repeatable).
                         Aliases: codex/antigravity -> agents, hermes-agent -> hermes
  -All                   Install junctions for all supported harnesses
  -Copy                  Copy files into each harness instead of creating junctions
  -WithTool              Run `dart pub get --enforce-lockfile` in tool/ if safe
  -MaxMemoryMb <MB>      Override detected Dart VM heap budget (>= 64)
  -Ref <git-ref>         Branch, tag, or commit to download (default: main)
  -Source <dir>          Install from a local directory instead of downloading
  -DryRun                Print planned actions and detected RAM without writing
  -ListAgents            Show supported harnesses and target paths
  -Uninstall             Remove managed installation and junctions only
  -Force                 Overwrite unmanaged directories or bypass low-RAM tool guard
  -Help                  Show this help

Environment overrides (useful with `irm ... | iex`):
  FLUTTER_RAILS_SCOPE (global|project), FLUTTER_RAILS_PROJECT,
  FLUTTER_RAILS_AGENTS, FLUTTER_RAILS_ALL, FLUTTER_RAILS_COPY,
  FLUTTER_RAILS_WITH_TOOL, FLUTTER_RAILS_REF, FLUTTER_RAILS_SOURCE,
  FLUTTER_RAILS_MAX_MEM_MB, FLUTTER_RAILS_FORCE
'@ | Write-Host
}

if ($Help) {
  Show-Usage
  exit 0
}

function Is-TruthyEnv {
  param([string]$Val)
  return ($Val -eq '1' -or $Val -eq 'true' -or $Val -eq 'yes')
}

# Apply environment overrides when parameters were not supplied.
$scope = 'global'
if ($Project) {
  $scope = 'project'
} elseif ($env:FLUTTER_RAILS_SCOPE) {
  $scope = $env:FLUTTER_RAILS_SCOPE.ToLowerInvariant()
}
if ($Global) { $scope = 'global' }

if (-not $Project -and $env:FLUTTER_RAILS_PROJECT) {
  $Project = $env:FLUTTER_RAILS_PROJECT
}
if ($scope -eq 'project' -and -not $Project) {
  $Project = (Get-Location).Path
}
if ($scope -ne 'global' -and $scope -ne 'project') {
  throw "Invalid scope '$scope' (expected global or project)."
}
if ($scope -eq 'project') {
  if (-not (Test-Path -LiteralPath $Project -PathType Container)) {
    throw "Project directory does not exist: $Project"
  }
  $Project = (Resolve-Path -LiteralPath $Project).Path
}

if (-not $All -and (Is-TruthyEnv $env:FLUTTER_RAILS_ALL)) { $All = $true }
if (-not $Copy -and (Is-TruthyEnv $env:FLUTTER_RAILS_COPY)) { $Copy = $true }
if (-not $WithTool -and (Is-TruthyEnv $env:FLUTTER_RAILS_WITH_TOOL)) { $WithTool = $true }
if (-not $Force -and (Is-TruthyEnv $env:FLUTTER_RAILS_FORCE)) { $Force = $true }
if (-not $Ref) {
  $Ref = if ($env:FLUTTER_RAILS_REF) { $env:FLUTTER_RAILS_REF } else { $DefaultRef }
}
if (-not $Source -and $env:FLUTTER_RAILS_SOURCE) {
  $Source = $env:FLUTTER_RAILS_SOURCE
}
if ($MaxMemoryMb -eq 0 -and $env:FLUTTER_RAILS_MAX_MEM_MB) {
  $parsed = 0
  if (-not [int]::TryParse($env:FLUTTER_RAILS_MAX_MEM_MB, [ref]$parsed) -or $parsed -lt 64) {
    throw 'FLUTTER_RAILS_MAX_MEM_MB must be an integer >= 64.'
  }
  $MaxMemoryMb = $parsed
}
if ($MaxMemoryMb -ne 0 -and $MaxMemoryMb -lt 64) {
  throw '-MaxMemoryMb must be >= 64.'
}

function Normalize-Agent {
  param([string]$Name)
  switch ($Name.Trim().ToLowerInvariant()) {
    'agents' { return 'agents' }
    'codex' { return 'agents' }
    'antigravity' { return 'agents' }
    'claude' { return 'claude-code' }
    'claude-code' { return 'claude-code' }
    'cursor' { return 'cursor' }
    'gemini' { return 'gemini-cli' }
    'gemini-cli' { return 'gemini-cli' }
    'opencode' { return 'opencode' }
    'windsurf' { return 'windsurf' }
    'copilot' { return 'copilot' }
    'github-copilot' { return 'copilot' }
    'hermes' { return 'hermes' }
    'hermes-agent' { return 'hermes' }
    'roo' { return 'roo' }
    'roo-code' { return 'roo' }
    'cline' { return 'cline' }
    default { return '' }
  }
}

function Get-AgentTargetDir {
  param([string]$AgentName, [string]$ScopeName, [string]$ProjDir)
  $hermesHome = if ($env:HERMES_HOME) { $env:HERMES_HOME } else { Join-Path $HOME '.hermes' }
  if ($ScopeName -eq 'project') {
    switch ($AgentName) {
      'agents' { return Join-Path $ProjDir ".agents\skills\$SkillName" }
      'claude-code' { return Join-Path $ProjDir ".claude\skills\$SkillName" }
      'cursor' { return Join-Path $ProjDir ".cursor\skills\$SkillName" }
      'gemini-cli' { return Join-Path $ProjDir ".gemini\skills\$SkillName" }
      'opencode' { return Join-Path $ProjDir ".opencode\skills\$SkillName" }
      'windsurf' { return Join-Path $ProjDir ".windsurf\skills\$SkillName" }
      'copilot' { return Join-Path $ProjDir ".github\skills\$SkillName" }
      'hermes' { return Join-Path $ProjDir ".hermes\skills\$SkillName" }
      'roo' { return Join-Path $ProjDir ".roo\skills\$SkillName" }
      'cline' { return Join-Path $ProjDir ".cline\skills\$SkillName" }
    }
  } else {
    switch ($AgentName) {
      'agents' { return Join-Path $HOME ".agents\skills\$SkillName" }
      'claude-code' { return Join-Path $HOME ".claude\skills\$SkillName" }
      'cursor' { return Join-Path $HOME ".cursor\skills\$SkillName" }
      'gemini-cli' { return Join-Path $HOME ".gemini\skills\$SkillName" }
      'opencode' { return Join-Path $HOME ".config\opencode\skills\$SkillName" }
      'windsurf' { return Join-Path $HOME ".codeium\windsurf\skills\$SkillName" }
      'copilot' { return Join-Path $HOME ".copilot\skills\$SkillName" }
      'hermes' { return Join-Path $hermesHome "skills\$SkillName" }
      'roo' { return Join-Path $HOME ".roo\skills\$SkillName" }
      'cline' { return Join-Path $HOME ".cline\skills\$SkillName" }
    }
  }
}

function Test-AgentDetected {
  param([string]$AgentName)
  $hermesHome = if ($env:HERMES_HOME) { $env:HERMES_HOME } else { Join-Path $HOME '.hermes' }
  switch ($AgentName) {
    'agents' { return $true }
    'claude-code' { return (Test-Path (Join-Path $HOME '.claude')) -or [bool](Get-Command claude -ErrorAction SilentlyContinue) }
    'cursor' { return (Test-Path (Join-Path $HOME '.cursor')) -or [bool](Get-Command cursor -ErrorAction SilentlyContinue) }
    'gemini-cli' { return (Test-Path (Join-Path $HOME '.gemini')) -or [bool](Get-Command gemini -ErrorAction SilentlyContinue) }
    'opencode' { return (Test-Path (Join-Path $HOME '.config\opencode')) -or [bool](Get-Command opencode -ErrorAction SilentlyContinue) }
    'windsurf' { return (Test-Path (Join-Path $HOME '.codeium\windsurf')) }
    'copilot' { return (Test-Path (Join-Path $HOME '.copilot')) }
    'hermes' { return (Test-Path $hermesHome) -or [bool](Get-Command hermes -ErrorAction SilentlyContinue) }
    'roo' { return (Test-Path (Join-Path $HOME '.roo')) }
    'cline' { return (Test-Path (Join-Path $HOME '.cline')) }
    default { return $false }
  }
}

function Clamp-Int {
  param([int]$Value, [int]$Min, [int]$Max)
  if ($Value -lt $Min) { return $Min }
  if ($Value -gt $Max) { return $Max }
  return $Value
}

function Get-SystemMemoryMb {
  try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    return @{
      TotalMb = [int][math]::Floor($os.TotalVisibleMemorySize / 1024)
      AvailMb = [int][math]::Floor($os.FreePhysicalMemory / 1024)
    }
  } catch {
    return @{ TotalMb = 0; AvailMb = 0 }
  }
}

function Get-MemoryProfile {
  param([int]$TotalMb, [int]$AvailMb)
  if ($TotalMb -le 0 -or $AvailMb -le 0) {
    return @{ Profile = 'medium'; HeapMb = 1024; DefaultResolve = $true; RecommendedJobs = 2 }
  }
  $quarter = [int][math]::Floor($AvailMb / 4)
  if ($AvailMb -lt 2048 -or $TotalMb -le 8192) {
    return @{ Profile = 'low'; HeapMb = (Clamp-Int $quarter 256 512); DefaultResolve = $false; RecommendedJobs = 1 }
  }
  if ($AvailMb -lt 6144) {
    return @{ Profile = 'medium'; HeapMb = (Clamp-Int $quarter 512 1024); DefaultResolve = $true; RecommendedJobs = 2 }
  }
  return @{ Profile = 'high'; HeapMb = (Clamp-Int $quarter 1024 2048); DefaultResolve = $true; RecommendedJobs = 4 }
}

function Test-ReparsePointTo {
  param([string]$Path, [string]$ExpectedTarget)
  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  $item = Get-Item -LiteralPath $Path -Force
  if (-not ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return $false }
  $target = $item.Target
  if (-not $target) { return $false }
  if ($target -is [array]) { $target = $target[0] }
  return ($target.TrimEnd('\') -ieq $ExpectedTarget.TrimEnd('\'))
}

function Test-ManagedDir {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
  $item = Get-Item -LiteralPath $Path -Force
  if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
  return (Test-Path -LiteralPath (Join-Path $Path $ManifestName) -PathType Leaf)
}

function Remove-SafePath {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return }
  $item = Get-Item -LiteralPath $Path -Force
  if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
    # Remove junction without recursing into its target.
    $item.Delete()
  } else {
    Remove-Item -LiteralPath $Path -Recurse -Force
  }
}

if ($ListAgents) {
  Write-Host "Supported harnesses ($scope scope):"
  foreach ($a in $AllAgents) {
    $det = if (Test-AgentDetected $a) { 'yes' } else { 'no' }
    $path = Get-AgentTargetDir -AgentName $a -ScopeName $scope -ProjDir $Project
    Write-Host ("  {0,-12} detected={1,-3} path={2}" -f $a, $det, $path)
  }
  exit 0
}

$mem = Get-SystemMemoryMb
$prof = Get-MemoryProfile -TotalMb $mem.TotalMb -AvailMb $mem.AvailMb
$heapMb = if ($MaxMemoryMb -gt 0) { $MaxMemoryMb } else { $prof.HeapMb }

$canonicalDir = Get-AgentTargetDir -AgentName 'agents' -ScopeName $scope -ProjDir $Project

if ($Uninstall) {
  Write-Host "Uninstalling $SkillName ($scope scope)..."
  $removed = 0
  foreach ($a in $AllAgents) {
    if ($a -eq 'agents') { continue }
    $target = Get-AgentTargetDir -AgentName $a -ScopeName $scope -ProjDir $Project
    if (Test-ReparsePointTo -Path $target -ExpectedTarget $canonicalDir) {
      if ($DryRun) {
        Write-Host "  [dry-run] would remove junction: $target"
      } else {
        Remove-SafePath $target
        Write-Host "  removed junction: $target"
      }
      $removed++
    } elseif (Test-ManagedDir $target) {
      if ($DryRun) {
        Write-Host "  [dry-run] would remove managed copy: $target"
      } else {
        Remove-SafePath $target
        Write-Host "  removed managed copy: $target"
      }
      $removed++
    }
  }
  if (Test-ManagedDir $canonicalDir) {
    if ($DryRun) {
      Write-Host "  [dry-run] would remove canonical dir: $canonicalDir"
    } else {
      Remove-SafePath $canonicalDir
      Write-Host "  removed canonical dir: $canonicalDir"
    }
    $removed++
  } elseif (Test-Path -LiteralPath $canonicalDir) {
    [Console]::Error.WriteLine("  skipped unmanaged path: $canonicalDir")
  }
  if ($removed -eq 0) { Write-Host 'Nothing managed to remove.' }
  exit 0
}

# Build target agent list. Canonical is always 'agents'.
$selectedAgents = New-Object System.Collections.Generic.List[string]
$selectedAgents.Add('agents')

$rawAgentTokens = @()
foreach ($entry in $Agent) {
  $rawAgentTokens += ($entry -split ',')
}
if ($env:FLUTTER_RAILS_AGENTS -and $rawAgentTokens.Count -eq 0) {
  $rawAgentTokens += ($env:FLUTTER_RAILS_AGENTS -split ',')
}

if ($All) {
  foreach ($a in $AllAgents) {
    if (-not $selectedAgents.Contains($a)) { $selectedAgents.Add($a) }
  }
} elseif ($rawAgentTokens.Count -gt 0) {
  foreach ($raw in $rawAgentTokens) {
    $trimmed = $raw.Trim()
    if (-not $trimmed) { continue }
    $norm = Normalize-Agent $trimmed
    if (-not $norm) {
      throw "Unknown agent '$trimmed'. Run -ListAgents to see valid names."
    }
    if (-not $selectedAgents.Contains($norm)) { $selectedAgents.Add($norm) }
  }
} else {
  foreach ($a in $AllAgents) {
    if ((Test-AgentDetected $a) -and -not $selectedAgents.Contains($a)) {
      $selectedAgents.Add($a)
    }
  }
}

$defResText = if ($prof.DefaultResolve) { 'on' } else { 'off' }
if ($mem.TotalMb -gt 0 -and $mem.AvailMb -gt 0) {
  Write-Host "RAM: $($mem.AvailMb) MB free / $($mem.TotalMb) MB total | profile=$($prof.Profile) | heap=$heapMb MB | resolve_default=$defResText | -j $($prof.RecommendedJobs)"
} else {
  Write-Host "RAM: unknown | profile=$($prof.Profile) | heap=$heapMb MB | resolve_default=on | -j $($prof.RecommendedJobs)"
}

$modeText = if ($Copy) { 'copy' } else { 'junction' }
Write-Host "Scope: $scope | Canonical: $canonicalDir | Mode: $modeText"
Write-Host "Harnesses: $($selectedAgents -join ' ')"

if ($DryRun) {
  Write-Host 'Planned actions:'
  Write-Host "  [dry-run] install runtime payload -> $canonicalDir"
  foreach ($a in $selectedAgents) {
    if ($a -eq 'agents') { continue }
    $target = Get-AgentTargetDir -AgentName $a -ScopeName $scope -ProjDir $Project
    if ($Copy) {
      Write-Host "  [dry-run] copy -> $target"
    } else {
      Write-Host "  [dry-run] junction -> $target (target: $canonicalDir)"
    }
  }
  if ($WithTool) {
    Write-Host "  [dry-run] prepare tool/ dependencies if Dart exists and RAM >= $MinToolAvailMb MB"
  }
  exit 0
}

if ((Test-Path -LiteralPath $canonicalDir) -and -not (Test-ManagedDir $canonicalDir) -and -not $Force) {
  throw "$canonicalDir already exists and was not installed by this script. Inspect local changes, then re-run with -Force."
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("flutter-rails-" + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

try {
  $stagingSrc = ''
  if ($Source) {
    if (-not (Test-Path -LiteralPath (Join-Path $Source 'SKILL.md') -PathType Leaf)) {
      throw "-Source directory does not contain SKILL.md: $Source"
    }
    $stagingSrc = (Resolve-Path -LiteralPath $Source).Path
    Write-Host "Source: local directory ($stagingSrc)"
  } else {
    $zipUrl = "https://github.com/$RepoOwner/$RepoName/archive/$Ref.zip"
    $zipPath = Join-Path $tmpRoot 'skill.zip'
    Write-Host "Downloading $zipUrl ..."
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
    $extractDir = Join-Path $tmpRoot 'extract'
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
    $candidate = Get-ChildItem -LiteralPath $extractDir -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') } | Select-Object -First 1
    if (-not $candidate) {
      throw 'Downloaded archive did not contain SKILL.md.'
    }
    $stagingSrc = $candidate.FullName
  }

  $payloadDir = Join-Path $tmpRoot 'payload'
  New-Item -ItemType Directory -Path $payloadDir -Force | Out-Null

  foreach ($f in @('SKILL.md', 'engineering-guide.md', 'LICENSE')) {
    $srcFile = Join-Path $stagingSrc $f
    if (Test-Path -LiteralPath $srcFile -PathType Leaf) {
      Copy-Item -LiteralPath $srcFile -Destination (Join-Path $payloadDir $f) -Force
    }
  }
  foreach ($d in @('modes', 'references', 'templates', 'scripts')) {
    $srcSub = Join-Path $stagingSrc $d
    if (Test-Path -LiteralPath $srcSub -PathType Container) {
      Copy-Item -LiteralPath $srcSub -Destination (Join-Path $payloadDir $d) -Recurse -Force
    }
  }
  $srcTool = Join-Path $stagingSrc 'tool'
  if (Test-Path -LiteralPath $srcTool -PathType Container) {
    $dstTool = Join-Path $payloadDir 'tool'
    New-Item -ItemType Directory -Path $dstTool -Force | Out-Null
    foreach ($tf in @('pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml')) {
      $srcTf = Join-Path $srcTool $tf
      if (Test-Path -LiteralPath $srcTf -PathType Leaf) {
        Copy-Item -LiteralPath $srcTf -Destination (Join-Path $dstTool $tf) -Force
      }
    }
    foreach ($td in @('bin', 'lib')) {
      $srcTd = Join-Path $srcTool $td
      if (Test-Path -LiteralPath $srcTd -PathType Container) {
        Copy-Item -LiteralPath $srcTd -Destination (Join-Path $dstTool $td) -Recurse -Force
      }
    }
  }

  $manifestLines = @(
    "name=$SkillName"
    "repo=$RepoOwner/$RepoName"
    "ref=$Ref"
    "scope=$scope"
    "installed_at=$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
    "memory_profile=$($prof.Profile)"
  )
  Set-Content -LiteralPath (Join-Path $payloadDir $ManifestName) -Value $manifestLines -Encoding UTF8

  $canonicalParent = Split-Path -Parent $canonicalDir
  if (-not (Test-Path -LiteralPath $canonicalParent)) {
    New-Item -ItemType Directory -Path $canonicalParent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $canonicalDir) {
    Remove-SafePath $canonicalDir
  }
  Move-Item -LiteralPath $payloadDir -Destination $canonicalDir
  Write-Host "Installed canonical skill -> $canonicalDir"

  foreach ($a in $selectedAgents) {
    if ($a -eq 'agents') { continue }
    $target = Get-AgentTargetDir -AgentName $a -ScopeName $scope -ProjDir $Project
    $targetParent = Split-Path -Parent $target
    if (Test-Path -LiteralPath $target) {
      if ((Test-ReparsePointTo -Path $target -ExpectedTarget $canonicalDir) -or (Test-ManagedDir $target)) {
        Remove-SafePath $target
      } elseif ($Force) {
        [Console]::Error.WriteLine("Warning: replacing unmanaged path $target (-Force).")
        Remove-SafePath $target
      } else {
        [Console]::Error.WriteLine("Warning: skipping $a ($target exists and is unmanaged; use -Force to replace).")
        continue
      }
    }
    if (-not (Test-Path -LiteralPath $targetParent)) {
      New-Item -ItemType Directory -Path $targetParent -Force | Out-Null
    }
    if ($Copy) {
      Copy-Item -LiteralPath $canonicalDir -Destination $target -Recurse -Force
      Write-Host "  copied [$a] -> $target"
    } else {
      New-Item -ItemType Junction -Path $target -Target $canonicalDir | Out-Null
      Write-Host "  linked [$a] -> $target"
    }
  }

  if ($WithTool) {
    $dartCmd = Get-Command dart -ErrorAction SilentlyContinue
    if (-not $dartCmd) {
      [Console]::Error.WriteLine('Skipping tool prep: dart SDK not found on PATH (skill instructions still work).')
    } elseif (-not $Force -and $mem.AvailMb -gt 0 -and $mem.AvailMb -lt $MinToolAvailMb) {
      [Console]::Error.WriteLine("Skipping tool prep: $($mem.AvailMb) MB free RAM < $MinToolAvailMb MB threshold (re-run with -WithTool -Force to override).")
    } else {
      $toolDir = Join-Path $canonicalDir 'tool'
      if (Test-Path -LiteralPath (Join-Path $toolDir 'pubspec.yaml')) {
        Write-Host "Preparing audit tool dependencies (heap=$heapMb MB)..."
        & $dartCmd.Source "--old_gen_heap_size=$heapMb" pub get --directory $toolDir --enforce-lockfile
        $binDir = Join-Path $canonicalDir 'bin'
        $entryFile = Join-Path $toolDir 'bin\flutter_rails_audit.dart'
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $entryFile)) {
          if (-not (Test-Path -LiteralPath $binDir)) {
            New-Item -ItemType Directory -Path $binDir -Force | Out-Null
          }
          $aotExe = Join-Path $binDir 'flutter_rails_audit.exe'
          Write-Host "Compiling native AOT binary -> $aotExe ..."
          & $dartCmd.Source compile exe $entryFile -o $aotExe
          if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $aotExe)) {
            Write-Host "Compiled native AOT binary -> $aotExe"
          } else {
            if (Test-Path -LiteralPath $aotExe) { Remove-Item -LiteralPath $aotExe -Force -ErrorAction SilentlyContinue }
            [Console]::Error.WriteLine('Warning: AOT compilation failed; wrapper will fall back to dart run.')
          }
        }
      }
    }
  }

  $bytes = (Get-ChildItem -LiteralPath $canonicalDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
  $kb = [int][math]::Ceiling($bytes / 1024)
  Write-Host "Done. Disk footprint: ~$kb KB (canonical + lightweight junctions)."
  Write-Host "Run audit safely with: $canonicalDir\scripts\run-audit.ps1 --root <dart-or-flutter-project>"
} finally {
  if (Test-Path -LiteralPath $tmpRoot) {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
