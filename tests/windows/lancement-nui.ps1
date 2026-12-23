# Windows uniquement. Les raccourcis sont réels, le lancement et les processus sont simulés.
$ErrorActionPreference = 'Stop'
$lanceur = Join-Path $PSScriptRoot '../../scripts/lancer-client-nui.ps1'
$dossier = Join-Path ([IO.Path]::GetTempPath()) ('SOL essai NUI ' + [guid]::NewGuid().ToString('N'))
$original = $env:GF_FIVEM_EXE
$ancienTemp = $env:TEMP
$ancienTmp = $env:TMP
$programmeTest = Join-Path $dossier 'FiveM factice.exe'
[void][IO.Directory]::CreateDirectory($dossier)
try {
    [IO.File]::WriteAllBytes($programmeTest, [byte[]]@())
    $env:GF_FIVEM_EXE = $programmeTest
    $env:TEMP = $dossier
    $env:TMP = $dossier
    foreach ($cas in 'normal', 'existant', 'course', 'refus', 'absent', 'delai') {
        $etat = @{ lectures = 0; ouvertures = 0; attente = 0 }
        $env:GF_FIVEM_EXE = if ($cas -eq 'absent') { Join-Path $dossier 'absent.exe' } else { $programmeTest }
        $detecterTest = {
            $etat.lectures++
            ($cas -eq 'existant') -or ($cas -eq 'course' -and $etat.lectures -eq 2) -or
                ($cas -eq 'normal' -and $etat.attente -eq 3)
        }
        $ouvrirTest = {
            param([string] $Fichier)
            if ((Split-Path -Parent $Fichier) -ne $dossier -or $Fichier -notlike '*.lnk') {
                throw 'Mauvais chemin de raccourci'
            }
            $lu = (New-Object -ComObject WScript.Shell).CreateShortcut($Fichier)
            if ($lu.TargetPath -ne $programmeTest -or $lu.WorkingDirectory -ne $dossier -or
                $lu.Arguments -cne '+connect 127.0.0.1:30120') { throw 'Raccourci incorrect' }
            $etat.ouvertures++
            if ($cas -eq 'refus') { throw 'Refus simulé' }
        }
        $patienterTest = {
            if (@(Get-ChildItem -LiteralPath $dossier -Filter '*.lnk').Count -ne 1) {
                throw 'Raccourci supprimé avant la lecture'
            }
            $etat.attente++
        }
        $erreur = $null
        $resultat = $null
        try {
            $resultat = & $lanceur -Detecter $detecterTest -Ouvrir $ouvrirTest -Patienter $patienterTest
        } catch {
            $erreur = $_
        }
        if ($cas -in 'refus', 'absent', 'delai') {
            if (-not $erreur) { throw "Échec attendu pour $cas" }
        } elseif ($erreur) {
            throw $erreur
        } elseif ($cas -eq 'normal') {
            if ($resultat -cne 'lance' -or $etat.attente -ne 3) { throw 'Démarrage non confirmé' }
        } elseif ($resultat -cne 'existant') { throw "Propriété du client pour $cas" }
        if ($etat.ouvertures -ne [int]($cas -in 'normal', 'refus', 'delai')) { throw "Ouverture pour $cas" }
        if ($cas -eq 'delai' -and $etat.attente -ne 40) { throw 'Délai non borné' }
        if (Get-ChildItem -LiteralPath $dossier -Filter '*.lnk') { throw "Raccourci résiduel pour $cas" }
        Write-Output "OK $cas"
    }
} finally {
    $env:GF_FIVEM_EXE = $original
    $env:TEMP = $ancienTemp
    $env:TMP = $ancienTmp
    if (Test-Path -LiteralPath $programmeTest) { Remove-Item -LiteralPath $programmeTest }
    foreach ($fichier in Get-ChildItem -LiteralPath $dossier -Filter 'SOL-NUI-*.lnk') {
        Remove-Item -LiteralPath $fichier.FullName
    }
    [IO.Directory]::Delete($dossier)
}
