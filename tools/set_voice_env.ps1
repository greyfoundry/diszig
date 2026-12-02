# One-time local entry for the authorized VOICE-06 live test.
#
# Values are written to .env.local (gitignored) and applied to this PowerShell
# session. The bot token is read as a SecureString and never echoed. Do not paste
# the token into chat, a commit, a log or a command line argument.
#
# Usage:
#   pwsh -File tools/set_voice_env.ps1
#   pwsh -File tools/set_voice_env.ps1 -Force

[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$target = Join-Path $repo '.env.local'

if ((Test-Path $target) -and -not $Force) {
    $answer = Read-Host '.env.local already exists. Overwrite? [y/N]'
    if ($answer -notmatch '^(?i)y') {
        Write-Host 'Cancelled.'
        exit 0
    }
}

function Read-Required([string]$Label) {
    do {
        $value = Read-Host $Label
        $value = $value.Trim()
        if ($value.Length -gt 0) { return $value }
        Write-Host 'Value cannot be empty.' -ForegroundColor Yellow
    } while ($true)
}

function Read-Id([string]$Label) {
    do {
        $value = Read-Required $Label
        if ($value -match '^[0-9]{5,25}$') { return $value }
        Write-Host 'Expected a numeric Discord ID.' -ForegroundColor Yellow
    } while ($true)
}

Write-Host 'Discord live voice test values (stored only in .env.local).' -ForegroundColor Cyan

$secure = Read-Host 'Bot token (input hidden)' -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}
if ([string]::IsNullOrWhiteSpace($token)) {
    throw 'Bot token cannot be empty.'
}

$guild = Read-Id 'Guild ID'
$channel = Read-Id 'Voice channel ID'
$second = Read-Host 'Second participant user ID (optional, Enter to skip)'
$second = $second.Trim()
if ($second.Length -gt 0 -and $second -notmatch '^[0-9]{5,25}$') {
    throw 'Second participant ID must be numeric.'
}

$lines = @(
    '# Local live voice test values. Gitignored. Do not commit.',
    "DISCORD_BOT_TOKEN=$token",
    "DISCORD_GUILD_ID=$guild",
    "DISCORD_VOICE_CHANNEL_ID=$channel"
)
if ($second.Length -gt 0) {
    $lines += "DISCORD_SECOND_USER_ID=$second"
}

Set-Content -Path $target -Value $lines -Encoding utf8NoBOM
$token = $null
$secure = $null

# Best-effort Windows ACL restriction to the current user. Non-NTFS paths may
# reject this; the file is still gitignored and local-only.
try {
    $acl = Get-Acl $target
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().Name,
        'Read,Write',
        'Allow'
    )
    $acl.AddAccessRule($rule)
    Set-Acl -Path $target -AclObject $acl
} catch {
    Write-Host 'Note: could not restrict file ACL; .env.local is still gitignored.' -ForegroundColor Yellow
}

$env:DISCORD_BOT_TOKEN = (Get-Content $target | Where-Object { $_ -match '^DISCORD_BOT_TOKEN=' } | ForEach-Object { $_.Substring(18) })
$env:DISCORD_GUILD_ID = $guild
$env:DISCORD_VOICE_CHANNEL_ID = $channel
if ($second.Length -gt 0) { $env:DISCORD_SECOND_USER_ID = $second }

Write-Host ''
Write-Host 'Saved to .env.local and loaded into this session.' -ForegroundColor Green
Write-Host 'Token was not printed. Verify with:' -ForegroundColor DarkGray
Write-Host '  . .\tools\load_voice_env.ps1' -ForegroundColor DarkGray
