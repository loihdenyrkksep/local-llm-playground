#requires -version 5.1
<#
  local-llm-playground CLI
  Subcommands: list | setup | pull <name> | remove <name> | run <name> [options]
#>

param(
    [Parameter(Position = 0)] [string]$Command,
    [Parameter(Position = 1)] [string]$ModelName,
    [Parameter(ValueFromRemainingArguments = $true)] [string[]]$Rest
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root       = $PSScriptRoot
$ModelsDir  = Join-Path $Root 'models'
$ToolsDir   = Join-Path $Root 'tools'
$LlamaDir   = Join-Path $ToolsDir 'llama.cpp'
$ManifestPath = Join-Path $Root 'models.json'

function Get-Manifest {
    (Get-Content $ManifestPath -Raw | ConvertFrom-Json).models
}

function Find-ModelEntry([string]$name) {
    $entry = Get-Manifest | Where-Object { $_.name -eq $name }
    if (-not $entry) {
        Write-Host "Unknown model '$name'. Run '.\llm.ps1 list' to see available models." -ForegroundColor Red
        exit 1
    }
    $entry
}

function Get-LlamaCliPath {
    $exe = Get-ChildItem -Path $LlamaDir -Filter 'llama-cli.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) {
        Write-Host "llama.cpp is not installed yet. Run '.\llm.ps1 setup' first." -ForegroundColor Yellow
        exit 1
    }
    $exe.FullName
}

function Show-Help {
    @"
local-llm-playground - minimal Hugging Face GGUF models via llama.cpp

Usage:
  .\llm.ps1 list                   Show available models and what's downloaded
  .\llm.ps1 setup                  Download the llama.cpp CPU runtime (one-time)
  .\llm.ps1 pull <name>            Download a model into models\<name>\
  .\llm.ps1 remove <name>          Delete a downloaded model folder
  .\llm.ps1 run <name> [options]   Run interactive chat with a downloaded model

Run options (all optional, tuned for limited hardware by default):
  -Threads <n>     CPU threads to use (default: CPU count - 1, min 1)
  -Ctx <n>         Context window size in tokens (default: 2048)
  -GpuLayers <n>   Layers to offload to GPU if you have one (default: 0 = CPU only)

Examples:
  .\llm.ps1 pull qwen2.5-0.5b
  .\llm.ps1 run qwen2.5-0.5b
  .\llm.ps1 run qwen2.5-0.5b -Ctx 1024 -Threads 2
"@ | Write-Host
}

function Invoke-List {
    $manifest = Get-Manifest
    Write-Host ""
    Write-Host ("{0,-16} {1,-8} {2,-8} {3,-12} {4}" -f 'NAME', 'SIZE', 'RAM', 'STATUS', 'DESCRIPTION')
    foreach ($m in $manifest) {
        $dir = Join-Path $ModelsDir $m.name
        $status = if (Test-Path (Join-Path $dir $m.file)) { 'downloaded' } else { '-' }
        Write-Host ("{0,-16} {1,-8} {2,-8} {3,-12} {4}" -f $m.name, $m.size, $m.ram, $status, $m.description)
    }
    Write-Host ""
    Write-Host "Tip: smaller = lighter on RAM/CPU. 'qwen2.5-0.5b' and 'smollm2-360m' are the lightest." -ForegroundColor DarkGray
}

function Invoke-Setup {
    if (Get-ChildItem -Path $LlamaDir -Filter 'llama-cli.exe' -Recurse -ErrorAction SilentlyContinue) {
        Write-Host "llama.cpp already installed at $LlamaDir" -ForegroundColor Green
        return
    }
    New-Item -ItemType Directory -Force -Path $LlamaDir | Out-Null

    Write-Host "Looking up latest llama.cpp release..."
    # llama.cpp marks every build (e.g. "b10754") as a GitHub prerelease, so
    # /releases/latest (which excludes prereleases) returns an empty stub.
    # Walk the release list instead and use the newest one with real assets.
    $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=10' -Headers @{ 'User-Agent' = 'local-llm-playground' }

    $asset = $null
    $release = $null
    foreach ($r in $releases) {
        $asset = $r.assets | Where-Object { $_.name -match 'win-cpu-x64' } | Select-Object -First 1
        if (-not $asset) {
            $asset = $r.assets | Where-Object { $_.name -match 'win.*avx2.*x64' } | Select-Object -First 1
        }
        if (-not $asset) {
            $asset = $r.assets | Where-Object { $_.name -match '\.zip$' -and $_.name -match 'win' } | Select-Object -First 1
        }
        if ($asset) { $release = $r; break }
    }
    if (-not $asset) {
        Write-Host "Could not find a Windows CPU build in the last 10 releases. Check https://github.com/ggml-org/llama.cpp/releases manually." -ForegroundColor Red
        exit 1
    }
    Write-Host "Using release $($release.tag_name)"

    $zipPath = Join-Path $LlamaDir $asset.name
    Write-Host "Downloading $($asset.name) ($([math]::Round($asset.size/1MB,1)) MB)..."
    $prevProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -UseBasicParsing
    } finally {
        $ProgressPreference = $prevProgress
    }

    Write-Host "Extracting..."
    Expand-Archive -Path $zipPath -DestinationPath $LlamaDir -Force
    Remove-Item $zipPath

    $exe = Get-ChildItem -Path $LlamaDir -Filter 'llama-cli.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) {
        Write-Host "llama.cpp installed at $($exe.DirectoryName)" -ForegroundColor Green
    } else {
        Write-Host "Extraction finished but llama-cli.exe was not found. Check $LlamaDir manually." -ForegroundColor Red
    }
}

function Invoke-Pull([string]$name) {
    $m = Find-ModelEntry $name
    $dir = Join-Path $ModelsDir $m.name
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $dest = Join-Path $dir $m.file

    if (Test-Path $dest) {
        Write-Host "Already downloaded: $dest" -ForegroundColor Green
        return
    }

    $url = "https://huggingface.co/$($m.repo)/resolve/main/$($m.file)?download=true"
    Write-Host "Downloading $($m.name) (approx $($m.size)) from $($m.repo)..."
    $prevProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $url -OutFile "$dest.partial" -UseBasicParsing
        Move-Item "$dest.partial" $dest
    } catch {
        if (Test-Path "$dest.partial") { Remove-Item "$dest.partial" -Force }
        throw
    } finally {
        $ProgressPreference = $prevProgress
    }
    Write-Host "Saved to $dest" -ForegroundColor Green
    Write-Host "This folder can be deleted anytime with '.\llm.ps1 remove $($m.name)' to free disk space." -ForegroundColor DarkGray
}

function Invoke-Remove([string]$name) {
    $m = Find-ModelEntry $name
    $dir = Join-Path $ModelsDir $m.name
    if (Test-Path $dir) {
        Remove-Item $dir -Recurse -Force
        Write-Host "Removed $dir" -ForegroundColor Green
    } else {
        Write-Host "Nothing to remove: $dir does not exist." -ForegroundColor Yellow
    }
}

function Invoke-Run([string]$name, [string[]]$extraArgs) {
    $m = Find-ModelEntry $name
    $modelPath = Join-Path (Join-Path $ModelsDir $m.name) $m.file
    if (-not (Test-Path $modelPath)) {
        Write-Host "Model not downloaded yet. Run '.\llm.ps1 pull $($m.name)' first." -ForegroundColor Red
        exit 1
    }
    $llamaCli = Get-LlamaCliPath

    # Defaults tuned for limited hardware: conservative threads, small context, CPU-only.
    $threads   = [Math]::Max(1, [Environment]::ProcessorCount - 1)
    $ctx       = 2048
    $gpuLayers = 0

    for ($i = 0; $i -lt $extraArgs.Count; $i++) {
        switch ($extraArgs[$i]) {
            '-Threads'   { $threads   = [int]$extraArgs[++$i] }
            '-Ctx'       { $ctx       = [int]$extraArgs[++$i] }
            '-GpuLayers' { $gpuLayers = [int]$extraArgs[++$i] }
        }
    }

    Write-Host "Starting $($m.name) (threads=$threads, ctx=$ctx, gpu-layers=$gpuLayers). Type /bye or Ctrl+C to exit." -ForegroundColor Cyan
    & $llamaCli -m $modelPath -cnv -t $threads -c $ctx -ngl $gpuLayers
}

switch ($Command) {
    'list'   { Invoke-List }
    'setup'  { Invoke-Setup }
    'pull'   {
        if (-not $ModelName) { Write-Host "Usage: .\llm.ps1 pull <name>" -ForegroundColor Red; exit 1 }
        Invoke-Pull $ModelName
    }
    { $_ -in 'remove','rm' } {
        if (-not $ModelName) { Write-Host "Usage: .\llm.ps1 remove <name>" -ForegroundColor Red; exit 1 }
        Invoke-Remove $ModelName
    }
    'run'    {
        if (-not $ModelName) { Write-Host "Usage: .\llm.ps1 run <name> [options]" -ForegroundColor Red; exit 1 }
        Invoke-Run $ModelName $Rest
    }
    default  { Show-Help }
}
