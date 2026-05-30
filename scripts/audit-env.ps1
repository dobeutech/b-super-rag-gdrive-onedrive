# audit-env.ps1 -- run from PowerShell at repo root: .\scripts\audit-env.ps1
#
# Writes a structured environment report to .agent/env-audit.txt so the
# agent (Cowork) can read it back from its sandbox without copy-paste.
#
# Checks: Ollama install + service + models, NVIDIA GPU, Tesseract, Poppler,
# Claude CLI, uv, Python, ports.

$ErrorActionPreference = "Continue"
Set-Location $PSScriptRoot\..

$out = ".agent\env-audit.txt"
New-Item -ItemType Directory -Force -Path ".agent" | Out-Null
"# Environment audit -- $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Out-File $out -Encoding utf8

function Section($title) {
    "" | Out-File $out -Append -Encoding utf8
    "## $title" | Out-File $out -Append -Encoding utf8
}

function Capture($label, $scriptblock) {
    "$label" | Out-File $out -Append -Encoding utf8
    try {
        $result = & $scriptblock 2>&1 | Out-String
        $result.TrimEnd() | Out-File $out -Append -Encoding utf8
    } catch {
        "  ERROR: $_" | Out-File $out -Append -Encoding utf8
    }
}

Section "Host info"
Capture "OS:" { (Get-CimInstance Win32_OperatingSystem).Caption + " " + (Get-CimInstance Win32_OperatingSystem).Version }
Capture "User:" { $env:USERNAME }
Capture "PSVersion:" { $PSVersionTable.PSVersion.ToString() }

Section "Ollama (Windows-native)"
Capture "ollama in PATH:" { where.exe ollama }
Capture "ollama --version:" { ollama --version }
Capture "ollama list (pulled models):" { ollama list }
Capture "ollama ps (running models):" { ollama ps }
Capture "service / process:" { Get-Process ollama -ErrorAction SilentlyContinue | Select-Object Id,ProcessName,Path | Format-Table -AutoSize | Out-String }
Capture "port 11434:" {
    $r = Test-NetConnection -ComputerName 127.0.0.1 -Port 11434 -InformationLevel Quiet -WarningAction SilentlyContinue
    if ($r) { "OPEN (Ollama HTTP API reachable)" } else { "CLOSED (Ollama service not listening)" }
}
Capture "REST /api/tags (probe):" {
    try { (Invoke-RestMethod http://127.0.0.1:11434/api/tags -TimeoutSec 3).models | ForEach-Object { $_.name + " (" + [math]::Round($_.size / 1GB,2) + " GB)" } } catch { "unreachable: $_" }
}

Section "WSL (for completeness)"
Capture "wsl --status:" { wsl.exe --status }
Capture "wsl distros:" { wsl.exe -l -v }
Capture "Ollama inside WSL Ubuntu (if any):" { wsl.exe -d Ubuntu -- bash -c "which ollama && ollama --version && ollama list 2>/dev/null || echo NOT_INSTALLED_IN_WSL" }

Section "GPU"
Capture "nvidia-smi:" { nvidia-smi -L; nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv }
Capture "Get-WmiObject Win32_VideoController:" { Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,AdapterRAM | Format-Table -AutoSize | Out-String }

Section "Other RAG prereqs"
Capture "Tesseract:" { where.exe tesseract; tesseract --version 2>&1 | Select-Object -First 1 }
Capture "Poppler (pdftoppm):" { where.exe pdftoppm; pdftoppm -v 2>&1 | Select-Object -First 1 }
Capture "Claude CLI:" { where.exe claude; claude --version }
Capture "uv:" { where.exe uv; uv --version }
Capture "python (3.12 check):" { where.exe python; python --version }

Section "Repo state"
Capture "git branch + remote:" { git status --short --branch; git remote -v }
Capture "last 5 commits:" { git log --oneline -5 }

"" | Out-File $out -Append -Encoding utf8
"# END" | Out-File $out -Append -Encoding utf8

Write-Host ""
Write-Host "Audit complete. Report at $out" -ForegroundColor Green
Write-Host "Open it for a human-readable view, or let Cowork read it back."
