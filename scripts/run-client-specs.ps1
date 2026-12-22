param(
    [string]$Luau = ''
)

# Runs tests/ClientSpec.luau without Studio: the touch controls, the sounds, the reward screens and the simulation's
# reading of the players' input. Like run-specs.ps1 it bundles the real modules with the spec into one file under build/
# and runs it with the standalone Luau interpreter (see there for where to get it); client-stub.luau stands in for the
# parts of Roblox they touch. What a player really sees, hears and presses still needs Studio or a device.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
if (-not $Luau) {
    $found = Get-Command luau -ErrorAction SilentlyContinue
    if ($null -eq $found) {
        throw 'The Luau interpreter was not found. Pass -Luau <path to luau.exe> (see the comment at the top of run-specs.ps1).'
    }
    $Luau = $found.Source
}

$builder = New-Object System.Text.StringBuilder
[void]$builder.AppendLine('local __modules = {}')
[void]$builder.AppendLine('local __loaded = {}')
[void]$builder.AppendLine('local function load(name) if __loaded[name] == nil then __loaded[name] = __modules[name]() end return __loaded[name] end')
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'scripts\client-stub.luau')))

$shared = 'FightConfig', 'FightSim', 'MatchFlow', 'Loadout', 'Looks', 'Shop', 'BotBrain', 'FrameData', 'Cases', 'DailyRewards', 'Contracts', 'InputSetup', 'Simulation'
$client = 'TouchControls', 'Sfx', 'RewardScreens'
$paths = @($shared | ForEach-Object { "src\shared\$_.luau" }) + @($client | ForEach-Object { "src\client\$_.luau" })
foreach ($path in $paths) {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($path)
    $source = [System.IO.File]::ReadAllText((Join-Path $root $path))
    # The modules require each other by where they are, and export their types; neither exists outside Roblox.
    $source = $source -replace 'require\(script\.Parent\.(\w+)\)', 'load("$1")'
    $source = $source -replace 'require\([\w:."()]*WaitForChild\("(\w+)"\)\)', 'load("$1")'
    $source = $source -replace '(?m)^export type', 'type'
    [void]$builder.AppendLine("__modules.$name = function()")
    [void]$builder.AppendLine($source)
    [void]$builder.AppendLine('end')
}
[void]$builder.AppendLine('local __spec = (function()')
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'tests\ClientSpec.luau')))
[void]$builder.AppendLine('end)()')
[void]$builder.AppendLine(@'
local passed, failures = __spec(Stub)
print(string.format("%-14s %3d passed, %d failed", "ClientSpec", passed, #failures))
for _, failure in failures do
	print("  FAIL " .. failure)
end
if #failures > 0 then
	error(#failures .. " checks failed")
end
'@)

New-Item -ItemType Directory -Path (Join-Path $root 'build') -Force | Out-Null
$bundle = Join-Path $root 'build\run-client-specs.bundle.luau'
# The interpreter rejects a byte order mark, so write without one.
[System.IO.File]::WriteAllText($bundle, $builder.ToString(), (New-Object System.Text.UTF8Encoding($false)))
& $Luau $bundle
if ($LASTEXITCODE -ne 0) {
    throw "The client specs failed (exit code $LASTEXITCODE)."
}
Write-Output 'PASS: client specs'
