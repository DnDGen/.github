param(
    [Parameter(Mandatory)]
    [string]$Version,

    [Parameter(Mandatory)]
    [AllowEmptyCollection()]
    [string[]]$ReleasedVersions
)

$ErrorActionPreference = 'Stop'

$candidate = [version]$Version
$released = @(foreach ($tag in $ReleasedVersions) {
    $parsed = $null
    if ([version]::TryParse(($tag -replace '^v', ''), [ref]$parsed)) {
        $parsed
    }
    else {
        Write-Host "Release $tag is not tagged with a version number, so it is not compared."
    }
})

if ($released.Count -eq 0) {
    Write-Host "Version $candidate is the first release."
    return
}

$highest = $released | Sort-Object -Descending | Select-Object -First 1

if ($candidate -le $highest) {
    throw "Version $candidate must be greater than the highest released version, $highest."
}

Write-Host "Version $candidate is greater than the highest released version, $highest."
