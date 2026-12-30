<#
.SYNOPSIS
Builds DXC and detects SPIR-V compile-time variance across clean rebuilds.

.EXAMPLE
.\utils\measure-spirv-rebuild-variance.ps1 -MaxRebuilds 10
#>
[CmdletBinding()]
param(
  [string]$WorkDirectory = (Join-Path $env:TEMP "dxc-spirv-rebuild-variance"),
  [ValidateRange(1, 100)]
  [int]$MaxRebuilds = 10,
  [ValidateRange(1, 100)]
  [int]$Samples = 5,
  [ValidateRange(0, 100)]
  [double]$ThresholdPercent = 4,
  [string]$PythonExecutable = (Get-Command python -ErrorAction Stop).Source,
  [switch]$DisableTimeTrace
)

$ErrorActionPreference = "Stop"

function Invoke-Checked {
  param(
    [Parameter(Mandatory = $true)][string]$Executable,
    [Parameter(Mandatory = $true)][string[]]$Arguments
  )

  & $Executable @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "'$Executable' failed with exit code $LASTEXITCODE."
  }
}

function Get-Median {
  param([double[]]$Values)

  $sorted = @($Values | Sort-Object)
  $middle = [int][Math]::Floor($sorted.Count / 2)
  if (($sorted.Count % 2) -eq 1) {
    return $sorted[$middle]
  }
  return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}

function Build-Dxc {
  param([Parameter(Mandatory = $true)][string]$BuildDirectory)

  $configureArguments = @(
    "-G", "Ninja",
    "-S", $repositoryRoot,
    "-B", $BuildDirectory,
    "-DCMAKE_BUILD_TYPE=Release",
    "-DLLVM_ENABLE_ASSERTIONS=OFF",
    "-DCMAKE_C_COMPILER=clang-cl",
    "-DCMAKE_CXX_COMPILER=clang-cl",
    "-DPython3_EXECUTABLE=$PythonExecutable",
    "-DHLSL_DISABLE_SOURCE_GENERATION=ON",
    "-DSPIRV_WERROR=Off",
    "-C", (Join-Path $repositoryRoot "cmake\caches\PredefinedParams.cmake")
  )
  Invoke-Checked -Executable "cmake" -Arguments $configureArguments
  Invoke-Checked -Executable "cmake" -Arguments @(
    "--build", $BuildDirectory,
    "--target", "dxc", "dxv", "dxcompiler", "dxildll"
  )
}

function Invoke-DxcSample {
  param(
    [Parameter(Mandatory = $true)][string]$DxcPath,
    [Parameter(Mandatory = $true)][string]$OutputDirectory,
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][int]$Sample
  )

  New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
  $outputPath = Join-Path $OutputDirectory "$Label-$Sample.spv"
  $arguments = @(
    "-spirv",
    "-T", "cs_6_0",
    "-E", "main",
    "-Fo", $outputPath
  )
  if (-not $DisableTimeTrace) {
    $tracePath = Join-Path $OutputDirectory "$Label-$Sample.json"
    $arguments += "-ftime-trace=$tracePath"
  }
  $arguments += (Join-Path $repositoryRoot "tools\clang\test\CodeGenSPIRV\UberShader.hlsl")

  $timer = [System.Diagnostics.Stopwatch]::StartNew()
  Invoke-Checked -Executable $DxcPath -Arguments $arguments
  $timer.Stop()
  return $timer.Elapsed.TotalSeconds
}

function Measure-PairedDxc {
  param(
    [Parameter(Mandatory = $true)][string]$BaselineDxc,
    [Parameter(Mandatory = $true)][string]$CandidateDxc,
    [Parameter(Mandatory = $true)][string]$OutputDirectory
  )

  $baselineDirectory = Join-Path $OutputDirectory "baseline"
  $candidateDirectory = Join-Path $OutputDirectory "candidate"
  Write-Host "  Warming baseline and candidate before paired measurements..."
  [void](Invoke-DxcSample -DxcPath $BaselineDxc -OutputDirectory $baselineDirectory -Label "warmup" -Sample 1)
  [void](Invoke-DxcSample -DxcPath $CandidateDxc -OutputDirectory $candidateDirectory -Label "warmup" -Sample 1)

  $baselineTimes = [System.Collections.Generic.List[double]]::new()
  $candidateTimes = [System.Collections.Generic.List[double]]::new()
  $pairedChanges = [System.Collections.Generic.List[double]]::new()
  for ($sample = 1; $sample -le $Samples; $sample++) {
    $baselineFirst = ($sample % 2) -eq 1
    if ($baselineFirst) {
      $baselineTime = Invoke-DxcSample -DxcPath $BaselineDxc -OutputDirectory $baselineDirectory -Label "baseline" -Sample $sample
      $candidateTime = Invoke-DxcSample -DxcPath $CandidateDxc -OutputDirectory $candidateDirectory -Label "candidate" -Sample $sample
    } else {
      $candidateTime = Invoke-DxcSample -DxcPath $CandidateDxc -OutputDirectory $candidateDirectory -Label "candidate" -Sample $sample
      $baselineTime = Invoke-DxcSample -DxcPath $BaselineDxc -OutputDirectory $baselineDirectory -Label "baseline" -Sample $sample
    }

    $baselineTimes.Add($baselineTime)
    $candidateTimes.Add($candidateTime)
    $changePercent = (($candidateTime - $baselineTime) / $baselineTime) * 100
    $pairedChanges.Add($changePercent)
    Write-Host ("  Pair {0}: baseline {1:N3}s, candidate {2:N3}s ({3:+0.00;-0.00;0.00}%)" -f `
      $sample, $baselineTime, $candidateTime, $changePercent)
  }

  return [pscustomobject]@{
    BaselineMedian = Get-Median -Values $baselineTimes.ToArray()
    CandidateMedian = Get-Median -Values $candidateTimes.ToArray()
    PairedMedianChange = Get-Median -Values $pairedChanges.ToArray()
  }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$shaderPath = Join-Path $repositoryRoot "tools\clang\test\CodeGenSPIRV\UberShader.hlsl"
if (-not (Test-Path -LiteralPath $shaderPath)) {
  throw "Shader not found: $shaderPath"
}
if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) {
  throw "cmake must be available on PATH."
}

$runId = "{0}-{1}" -f (Get-Date -Format "yyyyMMdd-HHmmss"), [Guid]::NewGuid().ToString("N")
$runDirectory = Join-Path $WorkDirectory $runId
$baselineBuild = Join-Path $runDirectory "baseline"
New-Item -ItemType Directory -Force -Path $runDirectory | Out-Null

Write-Host "Configuring and building baseline DXC..."
Build-Dxc -BuildDirectory $baselineBuild
$baselineDxc = Join-Path $baselineBuild "bin\dxc.exe"
if (-not (Test-Path -LiteralPath $baselineDxc)) {
  throw "DXC executable not found after build: $baselineDxc"
}

for ($attempt = 1; $attempt -le $MaxRebuilds; $attempt++) {
  $candidateBuild = Join-Path $runDirectory "candidate"
  if (Test-Path -LiteralPath $candidateBuild) {
    Remove-Item -LiteralPath $candidateBuild -Recurse -Force
  }
  Write-Host "`nConfiguring and building clean DXC rebuild $attempt of $MaxRebuilds..."
  Build-Dxc -BuildDirectory $candidateBuild
  $candidateDxc = Join-Path $candidateBuild "bin\dxc.exe"
  if (-not (Test-Path -LiteralPath $candidateDxc)) {
    throw "DXC executable not found after build: $candidateDxc"
  }

  Write-Host "Timing baseline vs. rebuild $attempt ($Samples paired runs)..."
  $timings = Measure-PairedDxc `
    -BaselineDxc $baselineDxc `
    -CandidateDxc $candidateDxc `
    -OutputDirectory (Join-Path $runDirectory "rebuild-$attempt-runs")
  $changePercent = $timings.PairedMedianChange
  Write-Host ("Rebuild {0}: baseline median {1:N3}s, candidate median {2:N3}s, paired median change {3:+0.00;-0.00;0.00}%" -f `
    $attempt, $timings.BaselineMedian, $timings.CandidateMedian, $changePercent)

  if ([Math]::Abs($changePercent) -gt $ThresholdPercent) {
    $direction = if ($changePercent -lt 0) { "faster" } else { "slower" }
    Write-Host ("DIFFERING STATE: rebuild {0} is {1:N2}% {2} than baseline (threshold: {3:N2}%). Results: {4}" -f `
      $attempt, [Math]::Abs($changePercent), $direction, $ThresholdPercent, $runDirectory)
    exit 2
  }
}

Write-Host "`nNo differing state detected in $MaxRebuilds clean rebuilds (threshold: $ThresholdPercent%)."
Write-Host "Results and time traces: $runDirectory"
