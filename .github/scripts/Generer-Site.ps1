<#
.SYNOPSIS
  Genere le site GitHub Pages : une page par projet publie + un index.

.DESCRIPTION
  Entree : <Site>/<projet>/ contient les fichiers de la derniere version du projet
  (script, SHA256SUMS.txt) et TAG (nom du tag). Le titre et le resume viennent du
  README du projet dans le depot. Sortie : <Site>/index.html, <Site>/<projet>/index.html.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Site,
    [Parameter(Mandatory)][string]$Depot,  # proprietaire/nom
    [string]$Guides = 'guides'             # fragments HTML des guides transverses (<nom>.html -> /<nom>/)
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$proprietaire, $nomDepot = $Depot -split '/', 2
$urlSite = "https://$proprietaire.github.io/$nomDepot"
$urlDepot = "https://github.com/$Depot"

# (pas "H" : c'est un alias de Get-History, prioritaire sur une fonction)
function ConvertTo-HtmlSur([string]$t) { [System.Net.WebUtility]::HtmlEncode($t) }

# Titre (premier "# ") et resume (premier paragraphe qui suit) d'un README.
function Read-Resume([string]$Readme) {
    $lignes = if (Test-Path $Readme) { Get-Content $Readme -Encoding UTF8 } else { @() }
    $titre = ($lignes | Where-Object { $_ -match '^# ' } | Select-Object -First 1) -replace '^# ', ''
    $resume = @()
    $apresTitre = $false
    foreach ($l in $lignes) {
        if ($l -match '^# ') { $apresTitre = $true; continue }
        if (-not $apresTitre) { continue }
        if ($l.Trim() -eq '') { if ($resume) { break } else { continue } }
        if ($l -match '^(#|\||```)') { break }
        $resume += $l.Trim()
    }
    $texte = ($resume -join ' ') -replace '\*\*([^*]+)\*\*', '$1' -replace '\[([^\]]+)\]\([^)]+\)', '$1' -replace '`', ''
    [pscustomobject]@{ Titre = $titre; Resume = $texte }
}

$css = @'
:root { color-scheme: light dark; --fond: #fbfaf8; --texte: #1d1d1f; --doux: #6b6b70; --bord: #e4e2dd; --code: #f1efea; --accent: #0b6e4f; }
@media (prefers-color-scheme: dark) { :root { --fond: #151515; --texte: #ededed; --doux: #9a9a9f; --bord: #2c2c2c; --code: #1f1f1f; --accent: #4cc497; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--fond); color: var(--texte); font: 16px/1.55 system-ui, -apple-system, "Segoe UI", sans-serif; }
main { max-width: 46rem; margin: 0 auto; padding: 3rem 1.25rem 4rem; }
h1 { font-size: 1.7rem; line-height: 1.25; margin: 0 0 .5rem; }
h2 { font-size: 1.1rem; margin: 2.2rem 0 .6rem; }
p, li { color: var(--texte); }
.doux { color: var(--doux); font-size: .92rem; }
a { color: var(--accent); }
.carte { display: block; padding: 1rem 1.1rem; border: 1px solid var(--bord); border-radius: 10px; margin: .8rem 0; text-decoration: none; color: inherit; }
.carte:hover { border-color: var(--accent); }
.carte strong { display: block; color: var(--accent); }
.bloc { position: relative; }
pre { background: var(--code); border: 1px solid var(--bord); border-radius: 8px; padding: 1rem; overflow-x: auto; font: 13.5px/1.5 ui-monospace, "Cascadia Code", Consolas, monospace; }
button.copier { position: absolute; top: .5rem; right: .5rem; border: 1px solid var(--bord); background: var(--fond); color: var(--texte); border-radius: 6px; padding: .25rem .6rem; font-size: .8rem; cursor: pointer; }
code { font-family: ui-monospace, Consolas, monospace; font-size: .9em; background: var(--code); padding: .1rem .3rem; border-radius: 4px; }
.empreinte { word-break: break-all; }
h3 { font-size: 1rem; margin: 1.5rem 0 .4rem; }
table { border-collapse: collapse; width: 100%; margin: .8rem 0; font-size: .95rem; }
th, td { border: 1px solid var(--bord); padding: .45rem .6rem; text-align: left; vertical-align: top; }
th { background: var(--code); }
kbd { font-family: ui-monospace, Consolas, monospace; font-size: .85em; border: 1px solid var(--bord); border-bottom-width: 2px; border-radius: 4px; padding: .05rem .35rem; background: var(--code); }
.encadre { border-left: 3px solid var(--accent); background: var(--code); padding: .6rem 1rem; border-radius: 0 8px 8px 0; margin: 1rem 0; }
.sommaire { border: 1px solid var(--bord); border-radius: 10px; padding: .8rem 1.1rem; margin: 1.5rem 0; }
.sommaire ol { margin: .4rem 0 0; padding-left: 1.3rem; }
dt { font-weight: 600; margin-top: 1rem; }
dd { margin: .3rem 0 0 0; }
'@
$js = @'
document.querySelectorAll('button.copier').forEach(b => b.addEventListener('click', () => {
  navigator.clipboard.writeText(b.nextElementSibling.innerText).then(() => { b.textContent = 'Copié'; setTimeout(() => b.textContent = 'Copier', 1500); });
}));
'@

function Write-Page([string]$Chemin, [string]$Titre, [string]$Corps) {
    $html = @"
<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$(ConvertTo-HtmlSur $Titre)</title>
<style>$css</style>
</head>
<body><main>
$Corps
</main><script>$js</script></body>
</html>
"@
    Set-Content -Path $Chemin -Value $html -Encoding UTF8
}

$projets = @()
foreach ($dossier in Get-ChildItem $Site -Directory | Sort-Object Name) {
    $projet = $dossier.Name
    $tag = (Get-Content (Join-Path $dossier.FullName 'TAG') -Raw).Trim()
    $version = $tag -replace '^.*-v', ''
    $script = Get-ChildItem $dossier.FullName -Filter *.ps1 | Select-Object -First 1
    if (-not $script) { Write-Warning "$projet : aucun script dans la version $tag"; continue }
    $sommes = Get-Content (Join-Path $dossier.FullName 'SHA256SUMS.txt')
    $ligne = $sommes | Where-Object { $_ -match [regex]::Escape($script.Name) } | Select-Object -First 1
    $sha = (($ligne -split '\s+')[0]).ToUpperInvariant()
    $calcule = (Get-FileHash $script.FullName -Algorithm SHA256).Hash
    if ($sha -ne $calcule) { throw "$projet : empreinte de $($script.Name) incoherente avec SHA256SUMS.txt" }
    $info = Read-Resume (Join-Path $projet 'README.md')
    $urlScript = "$urlSite/$projet/$($script.Name)"
    # Section propre au projet, facultative : <projet>/page-extra.html (fragment HTML, versionne avec le projet).
    $fichierExtra = Join-Path $projet 'page-extra.html'
    $extra = if (Test-Path $fichierExtra) { Get-Content $fichierExtra -Raw -Encoding UTF8 } else { '' }

    $commande = @"
New-Item -ItemType Directory C:\Depannage -Force | Set-Location
Invoke-WebRequest $urlScript -OutFile $($script.Name) -UseBasicParsing
(Get-FileHash .\$($script.Name)).Hash -eq '$sha'   # doit afficher True
Unblock-File .\$($script.Name)
Set-ExecutionPolicy -Scope Process Bypass
.\$($script.Name) -Detecter
"@
    $corps = @"
<p class="doux"><a href="../">depannage</a> / $(ConvertTo-HtmlSur $projet)</p>
<h1>$(ConvertTo-HtmlSur $info.Titre)</h1>
<p>$(ConvertTo-HtmlSur $info.Resume)</p>
<p class="doux">Version $(ConvertTo-HtmlSur $version) &middot; <a href="$urlDepot/releases/tag/$tag">version GitHub</a> &middot; <a href="$urlDepot/blob/$tag/$projet/README.md">mode d’emploi complet</a> &middot; <a href="$urlDepot/tree/$tag/$projet">code source</a></p>
<h2>Télécharger et lancer</h2>
<p>Dans PowerShell <strong>ouvert en administrateur</strong> :</p>
<div class="bloc"><button class="copier">Copier</button><pre>$(ConvertTo-HtmlSur $commande)</pre></div>
<p class="doux">La troisième ligne vérifie que le fichier téléchargé est exactement celui de la version $(ConvertTo-HtmlSur $version). Le meme fichier et son empreinte sont aussi sur la <a href="$urlDepot/releases/tag/$tag">page de la version</a>.</p>
<h2>Empreinte SHA-256</h2>
<p class="empreinte"><code>$sha</code></p>
$extra
"@
    Write-Page (Join-Path $dossier.FullName 'index.html') $info.Titre $corps
    Remove-Item (Join-Path $dossier.FullName 'TAG')
    $projets += [pscustomobject]@{ Projet = $projet; Titre = $info.Titre; Resume = $info.Resume; Version = $version }
}

# Guides transverses (ex. prise en main a distance) : une page par fragment HTML.
$listeGuides = @()
if (Test-Path $Guides) {
    foreach ($g in Get-ChildItem $Guides -Filter *.html | Sort-Object Name) {
        $contenu = Get-Content $g.FullName -Raw -Encoding UTF8
        $m = [regex]::Match($contenu, '<h1[^>]*>(.*?)</h1>', 'Singleline')
        if (-not $m.Success) { throw "Guide $($g.Name) : titre <h1> manquant" }
        $titreGuide = [System.Net.WebUtility]::HtmlDecode(($m.Groups[1].Value -replace '<[^>]+>', '').Trim())
        $p = [regex]::Match($contenu, '<p>(.*?)</p>', 'Singleline')
        $resumeGuide = if ($p.Success) { [System.Net.WebUtility]::HtmlDecode(($p.Groups[1].Value -replace '<[^>]+>', '').Trim()) } else { '' }
        $nom = $g.BaseName
        $dossierGuide = Join-Path $Site $nom
        if (Test-Path $dossierGuide) { throw "Guide '$nom' : un projet porte deja ce nom" }
        New-Item -ItemType Directory -Path $dossierGuide -Force | Out-Null
        Write-Page (Join-Path $dossierGuide 'index.html') $titreGuide "<p class=""doux""><a href=""../"">depannage</a> / guides</p>`n$contenu"
        $listeGuides += [pscustomobject]@{ Nom = $nom; Titre = $titreGuide; Resume = $resumeGuide }
    }
}

$cartes = ($projets | ForEach-Object {
    "<a class=""carte"" href=""$($_.Projet)/""><strong>$(ConvertTo-HtmlSur $_.Titre)</strong><span class=""doux"">$(ConvertTo-HtmlSur $_.Projet) &middot; version $(ConvertTo-HtmlSur $_.Version)</span><br>$(ConvertTo-HtmlSur $_.Resume)</a>"
}) -join "`n"
if (-not $projets) { $cartes = '<p class="doux">Aucun projet publié pour le moment.</p>' }
$index = @"
<h1>depannage</h1>
<p>Scripts de dépannage, un par problème. Chaque page donne la commande à copier pour télécharger la dernière version vérifiée du script.</p>
$cartes
$(if ($listeGuides) { "<h2>Guides</h2>`n" + (($listeGuides | ForEach-Object { "<a class=""carte"" href=""$($_.Nom)/""><strong>$(ConvertTo-HtmlSur $_.Titre)</strong>$(ConvertTo-HtmlSur $_.Resume)</a>" }) -join "`n") })
<p class="doux"><a href="$urlDepot">Code source et tests</a></p>
"@
Write-Page (Join-Path $Site 'index.html') 'depannage' $index
New-Item -ItemType File -Path (Join-Path $Site '.nojekyll') -Force | Out-Null
Write-Host "Site genere : $($projets.Count) projet(s), $($listeGuides.Count) guide(s)."
