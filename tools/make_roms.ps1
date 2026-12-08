# Fabrique les fichiers .rom des jeux visés avec mra-tools-c (https://github.com/sebdel/mra-tools-c),
# à partir des .mra de tools/mra (faits par tools/make_mra.sh depuis MAME 0.287) et des zip MAME.
#
#   powershell -File tools\make_roms.ps1 -Mra C:\outils\mra.exe [-Zip X:\Mame_0287\roms] [-Out roms\ARCADE]
#
# Résultat : un fichier <jeu>.rom par jeu dans -Out, à copier dans le dossier ARCADE de la carte SD.
# mra-tools-c vérifie les CRC : un jeu dont le zip ne correspond pas est signalé à la fin.
param(
    [Parameter(Mandatory = $true)][string]$Mra,
    [string]$Zip = "X:\Mame_0287\roms",
    [string]$Out = (Join-Path $PSScriptRoot "..\roms\ARCADE")
)

# Jeux visés (nom MAME) -> jeu réellement utilisé quand jotego en publie un autre
$Jeux = [ordered]@{
    shinobi='shinobi'; altbeast='altbeast'; goldnaxe='goldnaxe'; fantzone='fantzone'; fantzn2x='fantzn2x'
    eswat='eswat'; wb3='wb3'; tetris='tetris'; aliensyn='aliensyn'; sdi='sdi'; defense='defense'
    passsht='passsht'; dunkshot='dunkshot'; bayroute='bayroute'; aurail='aurail'; cotton='cotton'
    ddux='ddux'; exctleag='exctleag'; mvp='mvp'; quartet='quartet'; riotcity='riotcity'
    sjryuko='sjryuko'; sonicbom='sonicbom'; timescan='timescan'; tturf='tturfu'; wrestwar='wrestwar'
    alexkidd='alexkidd'; afighter='afighter'; aceattac='aceattaca'; bullet='bullet'; fpoint='fpoint'
}
# Écartés : hwchamp (commandes non gérées par le cœur), bloxeed (System 18)

if (-not (Test-Path $Mra)) { throw "mra-tools-c introuvable : $Mra" }
New-Item -ItemType Directory -Force -Path $Out | Out-Null

# Index setname -> fichier .mra
$Index = @{}
Get-ChildItem (Join-Path $PSScriptRoot "mra") -Recurse -Filter *.mra | ForEach-Object {
    $x = [xml](Get-Content -Raw -LiteralPath $_.FullName)
    $Index[$x.misterromdescription.setname] = $_.FullName
}

$Echecs = @()
foreach ($vise in $Jeux.Keys) {
    $set = $Jeux[$vise]
    if (-not $Index.ContainsKey($set)) { $Echecs += "$vise ($set) : pas de .mra"; continue }
    $tmp = Join-Path $env:TEMP "mra_$set"
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    & $Mra -z $Zip -A -O $tmp $Index[$set] 2>&1 | Out-Host
    $rom = Get-ChildItem $tmp -Filter *.rom | Select-Object -First 1
    if ($LASTEXITCODE -ne 0 -or -not $rom) { $Echecs += "$vise ($set) : mra a échoué (CRC ou fichier manquant ?)"; continue }
    Copy-Item $rom.FullName (Join-Path $Out "$set.rom") -Force
    Remove-Item $tmp -Recurse -Force
    Write-Host "$set.rom OK"
}

Write-Host ""
if ($Echecs.Count) { Write-Host "Jeux non fabriqués :"; $Echecs | ForEach-Object { Write-Host "  $_" } }
else { Write-Host "Tous les jeux visés sont dans $Out" }
