# Load .env.local into the current PowerShell session for the live voice probe.
# Usage:
#   . .\tools\load_voice_env.ps1
# The token is not printed.

$repo = Split-Path -Parent $PSScriptRoot
$target = Join-Path $repo '.env.local'
if (-not (Test-Path $target)) {
    throw "Missing $target. Run tools/set_voice_env.ps1 first."
}

Get-Content $target | ForEach-Object {
    $line = $_.Trim()
    if ($line.Length -eq 0 -or $line.StartsWith('#')) { return }
    $index = $line.IndexOf('=')
    if ($index -le 0) { return }
    $name = $line.Substring(0, $index)
    $value = $line.Substring($index + 1)
    Set-Item -Path "Env:$name" -Value $value
}

Write-Host 'Loaded live voice environment variables.' -ForegroundColor Green
