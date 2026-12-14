$ErrorActionPreference = 'Stop'

$RepoRoot = $PSScriptRoot
$CodexRoot = Split-Path -Parent $RepoRoot
$PackRoot = Join-Path $env:USERPROFILE 'Documents\PackWiz'
$PackMods = Join-Path $PackRoot 'mods'
$LogPath = Join-Path $RepoRoot 'release.log'
$ReleaseMessage = 'white lights no longer wash out surface colors, no clipping on bright blocks'

Start-Transcript -Path $LogPath -Force | Out-Null
try {
    Set-Location $RepoRoot

    $Version = ((Get-Content 'gradle.properties') -match '^mod_version=') -replace '^mod_version=', ''
    if (-not $Version) { throw 'mod_version not found in gradle.properties' }
    Write-Host "Bottled Light release $Version" -ForegroundColor Cyan

    # Java 25 for Gradle
    if (-not (Get-Command java -ErrorAction SilentlyContinue) -and -not $env:JAVA_HOME) {
        $javaExe = Get-ChildItem -Path (Join-Path $CodexRoot 'jdk25') -Recurse -Filter java.exe -ErrorAction SilentlyContinue |
            Where-Object { $_.Directory.Name -eq 'bin' } | Select-Object -First 1
        if ($javaExe) {
            $env:JAVA_HOME = $javaExe.Directory.Parent.FullName
            $env:Path = "$($javaExe.Directory.FullName);$env:Path"
            Write-Host "Using JAVA_HOME=$env:JAVA_HOME"
        }
    }

    Write-Host '== Build ==' -ForegroundColor Cyan
    & .\gradlew.bat build
    if ($LASTEXITCODE -ne 0) { throw "Gradle build failed ($LASTEXITCODE)" }

    $Jar = Join-Path $RepoRoot "build\libs\bottledlight-$Version.jar"
    if (-not (Test-Path -LiteralPath $Jar)) { throw "Built jar not found: $Jar" }

    Write-Host '== Git ==' -ForegroundColor Cyan
    if (-not "$(git config user.email)".Trim()) {
        # Same per-repo identity as your other mod repos (copied from watered-roots)
        $IdentitySource = Join-Path $CodexRoot 'watered-roots'
        $AuthorName = "$(git -C $IdentitySource config user.name)".Trim()
        $AuthorEmail = "$(git -C $IdentitySource config user.email)".Trim()
        if (-not $AuthorName -or -not $AuthorEmail) { throw 'No git identity found in watered-roots to copy' }
        git config user.name $AuthorName
        git config user.email $AuthorEmail
        Write-Host "Git identity set for this repo: $AuthorName"
    }
    git add -- src gradle.properties
    if ($LASTEXITCODE -ne 0) { throw 'git add failed' }
    git diff --cached --quiet
    if ($LASTEXITCODE -ne 0) {
        git commit -m "$Version`: $ReleaseMessage"
        if ($LASTEXITCODE -ne 0) { throw 'git commit failed' }
    } else {
        Write-Host 'Nothing new to commit.'
    }
    git push
    if ($LASTEXITCODE -ne 0) { throw 'git push failed' }

    Write-Host '== PackWiz ==' -ForegroundColor Cyan
    # Old jars are moved out of the pack (not deleted) so they stay recoverable.
    $Replaced = Join-Path $RepoRoot 'build\replaced'
    New-Item -ItemType Directory -Force -Path $Replaced | Out-Null
    Get-ChildItem -LiteralPath $PackMods -Filter 'bottledlight-*.jar' |
        Where-Object { $_.Name -ne "bottledlight-$Version.jar" } |
        ForEach-Object {
            Move-Item -LiteralPath $_.FullName -Destination (Join-Path $Replaced $_.Name) -Force
            Write-Host "Moved old jar out of pack: $($_.Name)"
        }
    Copy-Item -LiteralPath $Jar -Destination $PackMods -Force
    Write-Host "Copied bottledlight-$Version.jar into pack mods"

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PackRoot 'tools\Publish-Packwiz.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Publish-Packwiz failed' }

    Write-Host ''
    Write-Host 'RELEASE COMPLETE' -ForegroundColor Green
}
catch {
    Write-Host ''
    Write-Host "RELEASE FAILED: $_" -ForegroundColor Red
}
finally {
    Stop-Transcript | Out-Null
}
