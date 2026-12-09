# Fabrique les fichiers .rom des jeux visés avec mra-tools-c (https://github.com/sebdel/mra-tools-c),
# à partir des .mra de tools/mra (faits par tools/make_mra.sh depuis MAME 0.287) et des zip MAME.
#
#   .\tools\make_roms.ps1                       (sans mra-tools-c : reprend les .rom déjà faits
#                                               par tools/make_mra.sh dans roms\rom)
#   .\tools\make_roms.ps1 -Mra C:\outils\mra.exe [-Zip X:\Mame_0287\roms] [-Out roms\FP16]
#
# Résultat : par jeu, <jeu>.rom et <jeu>.dsw (système 16A/16B et DIP, lus par le menu) dans -Out,
# à copier ensemble dans le dossier FP16 de la carte SD (boot.rom va avec boot.dsw).
# mra-tools-c vérifie les CRC : un jeu dont le zip ne correspond pas est signalé à la fin.
param(
    [string]$Mra = "",
    [string]$Zip = "X:\Mame_0287\roms",
    [string]$Out = (Join-Path $PSScriptRoot "..\roms\FP16")
)

# Tous les jeux des .mra de tools/mra (System 16A et 16B, faits par tools/make_mra.sh).
# hwchamp est fabriqué mais ses commandes (levier analogique) ne sont pas gérées par le cœur.


# Fichier .dsw lu par le menu (firmware/src/main.c) : système, nom, DIP par défaut et
# réglages du .mra, en Latin-1 (police du menu).
function Write-Dsw([string]$MraFile, [string]$DswFile) {
    $x = [xml](Get-Content -Raw -LiteralPath $MraFile)
    $m = $x.misterromdescription
    $core = if ($m.rbf -eq 'jts16b') { '16B' } else { '16A' }
    $lines = @("core=$core", "name=$($m.name)")
    $sw = $m.switches
    $def = 0xFFFFFFFFL
    if ($sw -and $sw.default) {
        $octets = $sw.default -split ','
        for ($i = 0; $i -lt $octets.Count -and $i -lt 4; $i++) {
            $v = [Convert]::ToInt64($octets[$i].Trim(), 16)
            $def = ($def -band -bnot (0xFFL -shl (8 * $i))) -bor ($v -shl (8 * $i))
        }
    }
    $lines += ('default={0:x8}' -f $def)
    if ($sw) {
        foreach ($d in $sw.dip) {
            if ($d.ids) { $lines += "$($d.name)|$($d.bits)|$($d.ids)" }
        }
    }
    [System.IO.File]::WriteAllText($DswFile, ($lines -join "`n") + "`n", [System.Text.Encoding]::GetEncoding(28591))
}
if ($Mra -and -not (Test-Path $Mra)) { throw "mra-tools-c introuvable : $Mra" }
$Deja = Join-Path $PSScriptRoot "..\roms\rom"     # .rom faits par tools/make_mra.sh
New-Item -ItemType Directory -Force -Path $Out | Out-Null

# Index setname -> fichier .mra
$Index = @{}
Get-ChildItem (Join-Path $PSScriptRoot "mra") -Recurse -Filter *.mra | ForEach-Object {
    $x = [xml](Get-Content -Raw -LiteralPath $_.FullName)
    $Index[$x.misterromdescription.setname] = $_.FullName
}

$Echecs = @()
foreach ($set in ($Index.Keys | Sort-Object)) {
    $vise = $set
    if (-not $Mra) {
        $src = Join-Path $Deja "$set.rom"
        if (-not (Test-Path $src)) { $Echecs += "$vise ($set) : pas de $set.rom dans roms\rom"; continue }
        Copy-Item $src (Join-Path $Out "$set.rom") -Force
    } else {
        $tmp = Join-Path $env:TEMP "mra_$set"
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        & $Mra -z $Zip -A -O $tmp $Index[$set] 2>&1 | Out-Host
        $rom = Get-ChildItem $tmp -Filter *.rom | Select-Object -First 1
        if ($LASTEXITCODE -ne 0 -or -not $rom) { $Echecs += "$vise ($set) : mra a échoué (CRC ou fichier manquant ?)"; continue }
        Copy-Item $rom.FullName (Join-Path $Out "$set.rom") -Force
        Remove-Item $tmp -Recurse -Force
    }
    Write-Dsw $Index[$set] (Join-Path $Out "$set.dsw")
    Write-Host "$set.rom OK"
}

Write-Host ""
if ($Echecs.Count) { Write-Host "Jeux non fabriqués :"; $Echecs | ForEach-Object { Write-Host "  $_" } }
else { Write-Host "Tous les jeux visés sont dans $Out" }
