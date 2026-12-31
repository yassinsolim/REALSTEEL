param(
    [string]$Luau = ''
)

# Runs tests/ArtSpec.luau without Studio: the lines on the canvases, the crests and the robots' key poses. Like
# run-specs.ps1 it bundles the real modules with the spec into one file under build/ and runs it with the standalone Luau
# interpreter (see there for where to get it); art-stub.luau stands in for the parts of Roblox they touch.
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
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'scripts\art-stub.luau')))

$modules = @(
    'src\shared\FightConfig.luau', 'src\shared\FoundryLayout.luau', 'src\shared\RobotSkeleton.luau',
    'src\shared\RobotRigs.luau', 'src\shared\RobotClips.luau', 'src\shared\RobotKits.luau',
    'src\server\Build.luau', 'src\server\Arena.luau'
)
foreach ($path in $modules) {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($path)
    $source = [System.IO.File]::ReadAllText((Join-Path $root $path))
    # The modules require each other by where they are, and export their types; neither exists outside Roblox.
    $source = $source -replace 'require\((?:script\.Parent|ReplicatedStorage\.Shared)\.(\w+)\)', 'load("$1")'
    $source = $source -replace '(?m)^export type', 'type'
    [void]$builder.AppendLine("__modules.$name = function()")
    [void]$builder.AppendLine($source)
    [void]$builder.AppendLine('end')
}
[void]$builder.AppendLine('local __spec = (function()')
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'tests\ArtSpec.luau')))
[void]$builder.AppendLine('end)()')
[void]$builder.AppendLine(@'
local passed, failures = __spec({ load = load, Vector3 = Vector3, CFrame = CFrame, Instance = Instance })
print(string.format("%-14s %3d passed, %d failed", "ArtSpec", passed, #failures))
for _, failure in failures do
	print("  FAIL " .. failure)
end
if #failures > 0 then
	error(#failures .. " checks failed")
end
'@)

New-Item -ItemType Directory -Path (Join-Path $root 'build') -Force | Out-Null
$bundle = Join-Path $root 'build\run-art-specs.bundle.luau'
# The interpreter rejects a byte order mark, so write without one.
[System.IO.File]::WriteAllText($bundle, $builder.ToString(), (New-Object System.Text.UTF8Encoding($false)))
& $Luau $bundle
if ($LASTEXITCODE -ne 0) {
    throw "The art specs failed (exit code $LASTEXITCODE)."
}
Write-Output 'PASS: art specs'
