[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Version,

    [Parameter(Mandatory)]
    [ValidateSet('main', 'beta', 'release')]
    [string]$Branch,

    [string]$FragmentDir = '.changelog/unreleased',
    [string]$ChangelogPath = 'CHANGELOG.md',
    [string]$ManifestPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Normalize "v1.2.3" -> "1.2.3"
$cleanVersion = $Version.TrimStart('v')

# Map branch to prerelease tag:
#   release -> standard release (1.2.3)
#   beta    -> 1.2.3-beta
#   main    -> 1.2.3-pre
$prerelease = switch ($Branch) {
    'release' { $null }
    'beta'    { 'beta' }
    'main'    { 'pre' }
}

$displayTag = if ($prerelease) { "v$cleanVersion-$prerelease" } else { "v$cleanVersion" }
$dateStamp  = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')

$categories = @('Added', 'Changed', 'Deprecated', 'Removed', 'Fixed', 'Security')
$grouped = @{}
foreach ($cat in $categories) {
    $grouped[$cat] = [System.Collections.Generic.List[string]]::new()
}

$fragments = @(Get-ChildItem -Path $FragmentDir -Filter '*.md' -File -ErrorAction SilentlyContinue)
if ($fragments.Count -eq 0) {
    Write-Host "No changelog fragments found in '$FragmentDir'."
    return
}

foreach ($file in $fragments) {
    $currentCategory = $null
    foreach ($line in (Get-Content -Path $file.FullName)) {
        if ($line -match '^###\s+(.+)$') {
            $heading = $Matches[1].Trim()
            if (-not $grouped.ContainsKey($heading)) {
                throw "Unknown category '$heading' in '$($file.Name)'."
            }
            $currentCategory = $heading
        }
        elseif ($currentCategory -and -not [string]::IsNullOrWhiteSpace($line)) {
            $grouped[$currentCategory].Add($line.TrimEnd())
        }
    }
}

# Build Markdown block for CHANGELOG.md
$mdLines = [System.Collections.Generic.List[string]]::new()
$mdLines.Add("## [$displayTag] - $dateStamp")
$mdLines.Add('')

# Build plain-text notes for .psd1 ReleaseNotes
$notesLines = [System.Collections.Generic.List[string]]::new()
$notesLines.Add("$displayTag ($dateStamp)")

foreach ($cat in $categories) {
    $items = $grouped[$cat]
    if ($items.Count -gt 0) {
        $mdLines.Add("### $cat")
        $mdLines.AddRange($items)
        $mdLines.Add('')

        $notesLines.Add("${cat}:")
        $notesLines.AddRange($items)
    }
}

$newEntry = ($mdLines -join "`n").TrimEnd() + "`n"
$marker = '<!-- CHANGELOG_ENTRIES -->'

if (-not (Test-Path -Path $ChangelogPath)) {
    $header = "# Changelog`n`n$marker`n"
    Set-Content -Path $ChangelogPath -Value $header -NoNewline
}

$changelogText = Get-Content -Path $ChangelogPath -Raw
if ($changelogText.Contains($marker)) {
    $changelogText = $changelogText.Replace($marker, "$marker`n`n$newEntry")
}
else {
    # Fallback if marker isn't present yet
    $changelogText = $changelogText.TrimEnd() + "`n`n$newEntry"
}

Set-Content -Path $ChangelogPath -Value $changelogText -NoNewline

if ($ManifestPath) {
    $manifestParams = @{
        Path         = $ManifestPath
        ModuleVersion = $cleanVersion
        ReleaseNotes = ($notesLines -join "`n")
    }
    if ($prerelease) {
        $manifestParams['Prerelease'] = $prerelease
    }
    Update-ModuleManifest @manifestParams
}

$fragments | Remove-Item -Force