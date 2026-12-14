<#
This Source Code Form is subject to the terms of the Mozilla Public
License, v. 2.0. If a copy of the MPL was not distributed with this
file, You can obtain one at https://mozilla.org/MPL/2.0/.
#>

$versions = Get-Content -Path ./versions.json | ConvertFrom-Json

$updates = @()
$webReleaseTagName = ""
$webPrereleaseTagName = ""

$versions.commits | ForEach-Object {
    $commit = $_

    $headers = @{
        "Accept"               = "application/vnd.github+json"
        "Authorization"        = "Bearer $Env:GITHUB_TOKEN"
        "X-GitHub-Api-Version" = "2022-11-28"
    }
    $response = Invoke-RestMethod -Uri "https://api.github.com/repos/$($commit.owner)/$($commit.repo)/commits/$($commit.ref)" -Headers $headers
    $newCommits = $commit.latest -ne $response.sha

    Write-Host "Checking: $($commit.owner)/$($commit.repo)@$($commit.ref)"
    Write-Host "Updates:  $($newCommits)`n"

    $commit.latest = $response.sha

    if ($newCommits) {
        # Real newlines are used here on purpose: the label is later serialised with ConvertTo-Json,
        # which takes care of escaping quotes, backslashes and line breaks in commit messages.
        $quotedMessage = ($response.commit.message -split "\r?\n" | ForEach-Object { "> $_" }) -join "`n"
        $updates += "New commit to $($commit.ref) https://github.com/$($commit.owner)/$($commit.repo)/commit/$($commit.latest)`n$quotedMessage"
    }
}

$versions.releases | ForEach-Object {
    $release = $_

    $headers = @{
        "Accept"               = "application/vnd.github+json"
        "Authorization"        = "Bearer $Env:GITHUB_TOKEN"
        "X-GitHub-Api-Version" = "2022-11-28"
    }
    $response = Invoke-RestMethod -Uri "https://api.github.com/repos/$($release.owner)/$($release.repo)/releases/latest" -Headers $headers
    $newRelease = $release.latest -ne $response.tag_name

    Write-Host "Checking: $($release.owner)/$($release.repo)@latest"
    Write-Host "Updates:  $($newRelease)`n"

    $release.latest = $response.tag_name

    if ($newRelease) {
        $updates += "New $($release.repo) release"
    }

    $responsePre = (Invoke-RestMethod -Uri "https://api.github.com/repos/$($release.owner)/$($release.repo)/releases" -Headers $headers | Sort-Object { $_.created_at } | Where-Object { $_.prerelease -eq $true })[0]

    $newPreRelease = $release.latestPre -ne $responsePre.tag_name

    Write-Host "Checking: $($release.owner)/$($release.repo)@prerelease"
    Write-Host "Updates:  $($newPreRelease)`n"

    $release.latestPre = $responsePre.tag_name

    if ($newPreRelease) {
        $updates += "New $($release.repo) prerelease"
    }

    if ($release.default -eq $true) {
        $webReleaseTagName = $release.latest
        $webPrereleaseTagName = $release.latestPre
    }
}

if ($updates.Length -gt 0) {
    $causeOfUpdateLabel = "### Cause of the update`n" + ($updates -join "`n")

    # Inputs for the build workflow, built as a single-line JSON document so that arbitrary text
    # (e.g. a commit message containing double quotes) can't produce invalid JSON in the workflow.
    $dispatchInputs = [ordered]@{
        rawMarkdown          = $causeOfUpdateLabel
        webReleaseTagName    = $webReleaseTagName
        webPrereleaseTagName = $webPrereleaseTagName
    } | ConvertTo-Json -Compress

    Add-Content -Path $Env:GITHUB_OUTPUT -Value "triggerBuild=true"
    Add-Content -Path $Env:GITHUB_OUTPUT -Value "dispatchInputs=$dispatchInputs"
}
else {
    Add-Content -Path $Env:GITHUB_OUTPUT -Value "triggerBuild=false"
}

$versions | ConvertTo-Json -Depth 10 | Out-File -Force -FilePath .\versions.json

$matrixDefinition = Get-Content -Path ./matrix-definition.json | ConvertFrom-Json
$matrix = @{
    include = @()
}

$versions.commits | Where-Object { $_.matrix -eq $true } | ForEach-Object {
    $commit = $_

    $matrixTask = [pscustomobject]@{
        tag           = $commit.ref
        repository    = "jellyfin/jellyfin-web"
        artifact_name = "Jellyfin-$($commit.name)"
    }

    if ($commit.modern -eq $true) {
        $matrixTask | Add-Member -NotePropertyName "modern" -NotePropertyValue $true
    }

    if ($commit.legacy -eq $true) {
        $matrixTask | Add-Member -NotePropertyName "legacy" -NotePropertyValue $true
    }

    if ($commit.node24 -eq $true) {
        $matrixTask | Add-Member -NotePropertyName "node24" -NotePropertyValue $true
    }

    $matrix.include += $matrixTask
}

$versions.releases | Where-Object { $_.matrix -eq $true } | ForEach-Object {
    $release = $_

    if ($release.default -eq $true) {
        $matrixTask = [pscustomobject]@{
            tag           = $release.latest
            repository    = "jellyfin/jellyfin-web"
            artifact_name = "Jellyfin"
            node24        = $true
        }
        $matrixTaskPrerelease = [pscustomobject]@{
            tag           = $release.latestPre
            repository    = "jellyfin/jellyfin-web"
            artifact_name = "Jellyfin-prerelease"
            node24        = $true
        }
    } else {
        $matrixTask = [pscustomobject]@{
            tag           = $release.latest
            repository    = "jellyfin/jellyfin-web"
            artifact_name = "Jellyfin-$($release.latest)"
            node24        = $true
        }
        $matrixTaskPrerelease = [pscustomobject]@{
            tag           = $release.latestPre
            repository    = "jellyfin/jellyfin-web"
            artifact_name = "Jellyfin-$($release.latestPre)"
            node24        = $true
        }
    }

    $matrix.include += $matrixTask
    $matrix.include += $matrixTaskPrerelease
}

$matrixDefinition.variations | ForEach-Object {
    $variation = $_

    $versions.commits | Where-Object { $_.matrix -eq $true } | ForEach-Object {
        $commit = $_

        $matrixTask = [pscustomobject]@{
            tag           = $commit.ref
            repository    = "jellyfin/jellyfin-web"
            artifact_name = "Jellyfin-$($commit.name)-$($variation.name)"
        }

        if ($commit.modern -eq $true) {
            $matrixTask | Add-Member -NotePropertyName "modern" -NotePropertyValue $true
        }

        if ($commit.legacy -eq $true) {
            $matrixTask | Add-Member -NotePropertyName "legacy" -NotePropertyValue $true
        }

        if ($commit.node24 -eq $true) {
            $matrixTask | Add-Member -NotePropertyName "node24" -NotePropertyValue $true
        }

        $variation.extra_values | ForEach-Object {
            $matrixTask | Add-Member -NotePropertyName $_.key -NotePropertyValue $_.value
        }

        $matrix.include += $matrixTask
    }

    $versions.releases | Where-Object { $_.matrix -eq $true } | ForEach-Object {
        $release = $_

        if ($release.default -eq $true) {
            $matrixTask = [pscustomobject]@{
                tag           = $release.latest
                repository    = "jellyfin/jellyfin-web"
                artifact_name = "Jellyfin-$($variation.name)"
                node24        = $true
            }
            $matrixTaskPrerelease = [pscustomobject]@{
                tag           = $release.latestPre
                repository    = "jellyfin/jellyfin-web"
                artifact_name = "Jellyfin-prerelease-$($variation.name)"
                node24        = $true
            }
        } else {
            $matrixTask = [pscustomobject]@{
                tag           = $release.latest
                repository    = "jellyfin/jellyfin-web"
                artifact_name = "Jellyfin-$($release.latest)-$($variation.name)"
                node24        = $true
            }
            $matrixTaskPrerelease = [pscustomobject]@{
                tag           = $release.latestPre
                repository    = "jellyfin/jellyfin-web"
                artifact_name = "Jellyfin-$($release.latestPre)-$($variation.name)"
                node24        = $true
            }
        }

        $variation.extra_values | ForEach-Object {
            $matrixTask | Add-Member -NotePropertyName $_.key -NotePropertyValue $_.value
            $matrixTaskPrerelease | Add-Member -NotePropertyName $_.key -NotePropertyValue $_.value
        }

        $matrix.include += $matrixTask
        $matrix.include += $matrixTaskPrerelease
    }
}

$matrixJson = ($matrix | ConvertTo-Json -Depth 10)
Write-Host $matrixJson
$matrixJson | Out-File -Force -FilePath .\matrix.json
