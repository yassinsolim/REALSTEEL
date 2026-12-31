param(
    [string]$Luau = ''
)

# Runs tests/LibrarySpec.luau without Studio: how the server loads the uploaded robot models (RobotLibrary). Like
# run-specs.ps1 it bundles the real module with the spec into one file under build/ and runs it with the standalone Luau
# interpreter (see there for where to get it); library-stub.luau stands in for the parts of Roblox it touches.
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

$library = [System.IO.File]::ReadAllText((Join-Path $root 'src\server\RobotLibrary.luau'))
# The spec chooses the robots, so the module gets its list in place of RobotAssets.
$library = $library -replace 'require\(ReplicatedStorage\.Shared\.RobotAssets\)', '__robots'

$builder = New-Object System.Text.StringBuilder
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'scripts\library-stub.luau')))
[void]$builder.AppendLine('local __robots = {}')
[void]$builder.AppendLine('local __library = (function()')
[void]$builder.AppendLine($library)
[void]$builder.AppendLine('end)()')
[void]$builder.AppendLine('local __spec = (function()')
[void]$builder.AppendLine([System.IO.File]::ReadAllText((Join-Path $root 'tests\LibrarySpec.luau')))
[void]$builder.AppendLine('end)()')
[void]$builder.AppendLine(@'
local passed, failures = __spec({
	RobotLibrary = __library,
	robots = __robots,
	assets = assets,
	warnings = warnings,
	reset = reset,
	Instance = Instance,
	ReplicatedStorage = ReplicatedStorage,
})
print(string.format("%-14s %3d passed, %d failed", "LibrarySpec", passed, #failures))
for _, failure in failures do
	print("  FAIL " .. failure)
end
if #failures > 0 then
	error(#failures .. " checks failed")
end
'@)

New-Item -ItemType Directory -Path (Join-Path $root 'build') -Force | Out-Null
$bundle = Join-Path $root 'build\run-library-specs.bundle.luau'
# The interpreter rejects a byte order mark, so write without one.
[System.IO.File]::WriteAllText($bundle, $builder.ToString(), (New-Object System.Text.UTF8Encoding($false)))
& $Luau $bundle
if ($LASTEXITCODE -ne 0) {
    throw "The library specs failed (exit code $LASTEXITCODE)."
}
Write-Output 'PASS: library specs'
