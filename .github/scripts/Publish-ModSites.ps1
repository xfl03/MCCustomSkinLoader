param(
    [string]$ModName = '',
    [string]$Edition = '',
    [string]$ShortVersion = '',
    [string]$Loaders = '',
    [string]$GameVersions = '',
    [string]$Java = ''
)

$ErrorActionPreference = "Stop"

$displayName = "${ModName}_${Edition}_${ShortVersion}"
$loaderList = @($Loaders | ConvertFrom-Json)
$gameVersionList = @($GameVersions | ConvertFrom-Json)

$jar = Get-ChildItem -LiteralPath "artifact" -Filter "*.jar" | Where-Object { $_.Name -notlike "*-sources.jar" } | Select-Object -First 1
if (-not $jar) { throw "No jar found in artifact" }

$failed = @()

# ---- CurseForge ----
try {
    $cfVersions = Invoke-RestMethod -Uri "https://minecraft.curseforge.com/api/game/versions" -Headers @{ "X-Api-Token" = $env:CURSEFORGE_API_KEY }
    $gameVersionNames = @("Client") + $loaderList + $gameVersionList + @($Java | ConvertFrom-Json | ForEach-Object { "Java $_" })
    # CurseForge reuses the same version name across different gameVersionTypeIDs, so
    # sending gameVersionNames instead of gameVersions may resolve to an unrelated version.
    # Type 1 is Bukkit and type 615 is Minecraft Bedrock Addons.
    $gameVersionIds = @(foreach ($name in $gameVersionNames) {
        $match = $cfVersions | Where-Object { $_.name -eq $name -and $_.gameVersionTypeID -notin 1, 615 } | Select-Object -First 1
        if ($match) { $match.id } else { Write-Warning "CurseForge game version not found: $name" }
    })
    $metadata = ConvertTo-Json -Compress @{
        changelog     = $env:RELEASE_BODY
        changelogType = "markdown"
        displayName   = $displayName
        gameVersions  = $gameVersionIds
        releaseType   = "release"
    }
    Invoke-WebRequest -Uri "https://minecraft.curseforge.com/api/projects/286924/upload-file" -Method Post -Headers @{ "X-Api-Token" = $env:CURSEFORGE_API_KEY } -Form @{ metadata = $metadata; file = $jar }
} catch {
    $failed += "CurseForge upload failed: $_"
}

# ---- Modrinth ----
try {
    $data = ConvertTo-Json -Compress @{
        name           = $displayName
        version_number = "$ShortVersion-$Edition"
        changelog      = $env:RELEASE_BODY
        dependencies   = @()
        game_versions  = @($gameVersionList[-1])
        version_type   = "release"
        loaders        = @($loaderList | ForEach-Object { $_.ToLower() })
        featured       = $true
        project_id     = "idMHQ4n2"
        file_parts     = @("file")
        primary_file   = "file"
        environment    = "client_only"
    }
    $resp = Invoke-WebRequest -Uri "https://api.modrinth.com/v2/version" -Method Post -Headers @{ Authorization = $env:MODRINTH_TOKEN } -Form ([ordered]@{ data = $data; file = $jar })
    # Modrinth validates the loaders/game_versions combination on creation (e.g. fabric combined with versions before 18w43b is rejected),
    # so not every loader can be selected up front. Updates skip that validation, so loaders are created first and versions are added after.
    $versionId = ($resp.Content | ConvertFrom-Json).id
    $body = ConvertTo-Json -Compress @{ game_versions = $gameVersionList }
    Invoke-WebRequest -Uri "https://api.modrinth.com/v2/version/$versionId" -Method Patch -Headers @{ Authorization = $env:MODRINTH_TOKEN } -ContentType "application/json" -Body $body
} catch {
    $failed += "Modrinth upload failed: $_"
}

if ($failed) { throw ($failed -join [Environment]::NewLine) }
