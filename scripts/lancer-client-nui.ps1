# L'explorateur ouvre le raccourci dans le contexte du bureau Windows.
# Les fonctions injectables permettent de contrôler le fichier sans ouvrir de fenêtre.
param(
    [scriptblock] $Detecter = { [bool](Get-Process -Name 'FiveM*' -ErrorAction SilentlyContinue) },
    [scriptblock] $Ouvrir = {
        param([string] $Lien)
        $explorateur = Join-Path $env:SystemRoot 'explorer.exe'
        Start-Process -WindowStyle Hidden -FilePath $explorateur -ArgumentList ('"' + $Lien + '"')
    },
    [scriptblock] $Patienter = { Start-Sleep -Milliseconds 250 }
)
$ErrorActionPreference = 'Stop'
if (& $Detecter) {
    'existant'
    return
}

$exe = if ($env:GF_FIVEM_EXE) { $env:GF_FIVEM_EXE } else { Join-Path $env:LOCALAPPDATA 'FiveM\FiveM.exe' }
$programme = Get-Item -LiteralPath $exe -ErrorAction Stop
if ($programme.PSIsContainer -or $programme.Extension -ine '.exe') {
    throw 'GF_FIVEM_EXE doit désigner le client FiveM.'
}
$lien = Join-Path ([IO.Path]::GetTempPath()) ('SOL-NUI-' + [guid]::NewGuid().ToString('N') + '.lnk')
try {
    $shell = New-Object -ComObject WScript.Shell
    $raccourci = $shell.CreateShortcut($lien)
    $raccourci.TargetPath = $programme.FullName
    $raccourci.WorkingDirectory = $programme.DirectoryName
    $raccourci.Arguments = '+connect 127.0.0.1:30120'
    $raccourci.Save()
    if (& $Detecter) {
        'existant'
        return
    }
    & $Ouvrir $lien
    # Explorer lit le fichier de manière asynchrone.
    for ($i = 0; $i -lt 40; $i++) {
        & $Patienter
        if (& $Detecter) {
            'lance'
            return
        }
    }
    throw 'FiveM ne répond pas après le lancement.'
} finally {
    if (Test-Path -LiteralPath $lien -PathType Leaf) {
        Remove-Item -LiteralPath $lien
    }
}
