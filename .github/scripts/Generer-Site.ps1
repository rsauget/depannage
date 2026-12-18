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
    [string]$Guides = 'guides',            # fragments HTML des guides transverses (<nom>.html -> /<nom>/)
    [string]$UrlSite                       # adresse publique du site (par defaut https://<proprietaire>.github.io/<depot>) ; la CI la remplace par un serveur local
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$proprietaire, $nomDepot = $Depot -split '/', 2
$urlSite = if ($UrlSite) { $UrlSite.TrimEnd('/') } else { "https://$proprietaire.github.io/$nomDepot" }
$urlDepot = "https://github.com/$Depot"

# (pas "H" : c'est un alias de Get-History, prioritaire sur une fonction)
function ConvertTo-HtmlSur([string]$t) { [System.Net.WebUtility]::HtmlEncode($t) }

# Texte pour une chaine PowerShell entre guillemets doubles, en ASCII pur : chaque caractere non ASCII
# devient $([char]0x....). Le lanceur s'affiche alors correctement quel que soit l'encodage annonce
# par le serveur (Invoke-RestMethod de PowerShell 5.1 lit en ISO-8859-1 sans charset).
function ConvertTo-ChainePsAscii([string]$Texte) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($c in $Texte.ToCharArray()) {
        if ([int]$c -lt 128) {
            if ($c -in '"', '`', '$') { [void]$sb.Append('`') }
            [void]$sb.Append($c)
        } else { [void]$sb.Append(('$([char]0x{0:X4})' -f [int]$c)) }
    }
    $sb.ToString()
}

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
button.copier { display: block; width: 100%; margin: .8rem 0 .5rem; padding: .9rem 1rem; border: 0; border-radius: 10px; background: var(--accent); color: #fff; font: 600 1.05rem/1.2 system-ui, -apple-system, "Segoe UI", sans-serif; cursor: pointer; }
button.copier.copie { background: #2f855a; }
.bloc pre { white-space: pre-wrap; word-break: break-all; margin-top: 0; }
code { font-family: ui-monospace, Consolas, monospace; font-size: .9em; background: var(--code); padding: .1rem .3rem; border-radius: 4px; }
.empreinte { word-break: break-all; }
details { margin: 2.5rem 0 0; border-top: 1px solid var(--bord); padding-top: 1rem; }
summary { cursor: pointer; color: var(--doux); }
details p { font-size: .9rem; color: var(--doux); }
.encadre ul { margin: .3rem 0 .2rem; padding-left: 1.2rem; }
li { margin: .25rem 0; }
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
  const texte = b.textContent;
  navigator.clipboard.writeText(b.nextElementSibling.innerText).then(() => {
    b.textContent = '✓ Commande copiée : collez-la maintenant'; b.classList.add('copie');
    setTimeout(() => { b.textContent = texte; b.classList.remove('copie'); }, 4000);
  });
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
    $nomScript = $script.Name
    $urlScript = "$urlSite/$projet/$nomScript"
    $liens = @{
        LIEN_VERSION     = "$urlDepot/releases/tag/$tag"
        LIEN_MODE_EMPLOI = "$urlDepot/blob/$tag/$projet/README.md"
        LIEN_SOURCE      = "$urlDepot/tree/$tag/$projet"
    }

    # Lanceur heberge a cote du script : toute la logique de securite y vit, la commande affichee reste
    # courte. Servi en .txt (text/plain; charset=utf-8 sur GitHub Pages) : les .ps1 sont servis en binaire
    # et Invoke-RestMethod decoderait mal les accents.
    $lanceur = @"
# Lanceur du depannage '$projet', version $version.
# Telecharge le script, verifie son empreinte SHA-256, s'arrete si elle ne correspond pas, puis lance le diagnostic.
& {
    `$ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Set-Location (New-Item 'C:\Depannage' -ItemType Directory -Force)
    try { Invoke-WebRequest '$urlScript' -OutFile '$nomScript' -UseBasicParsing }
    catch { Write-Host "$(ConvertTo-ChainePsAscii 'Téléchargement impossible : vérifiez la connexion Internet.')" -ForegroundColor Red; return }
    if ((Get-FileHash '.\$nomScript').Hash -ne '$sha') {
        Write-Host "$(ConvertTo-ChainePsAscii 'Fichier incorrect : ne continuez pas et prévenez la personne qui vous aide.')" -ForegroundColor Red
        return
    }
    Unblock-File '.\$nomScript'
    Set-ExecutionPolicy -Scope Process Bypass -Force
    `$ErrorActionPreference = 'Continue'
    & '.\$nomScript'
}
"@
    if ($lanceur -match '[^\x00-\x7F]') { throw "$projet : le lanceur doit etre en ASCII pur" }
    Set-Content -Path (Join-Path $dossier.FullName 'lancer.txt') -Value $lanceur -Encoding ascii
    $urlLanceur = "$urlSite/$projet/lancer.txt"
    # Tls12 avant irm : Windows PowerShell 5.1 peut sinon refuser la connexion HTTPS a GitHub.
    $commande = "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm $urlLanceur | iex"
    $blocCommande = "<div class=""bloc""><button class=""copier"">📋 Copier la commande</button><pre>$(ConvertTo-HtmlSur $commande)</pre></div>"
    $liens.LIEN_LANCEUR = $urlLanceur

    # Page propre au projet (<projet>/page.html, avec emplacements {{...}}), sinon page generique.
    $fichierPage = Join-Path $projet 'page.html'
    if (Test-Path $fichierPage) {
        $corps = Get-Content $fichierPage -Raw -Encoding UTF8
        $valeurs = @{ BLOC_COMMANDE = $blocCommande; VERSION = (ConvertTo-HtmlSur $version); EMPREINTE = $sha; SCRIPT = (ConvertTo-HtmlSur $nomScript) } + $liens
        foreach ($cle in $valeurs.Keys) { $corps = $corps.Replace("{{$cle}}", $valeurs[$cle]) }
        $reste = [regex]::Matches($corps, '\{\{[A-Z_]+\}\}') | ForEach-Object Value
        if ($reste) { throw "$projet/page.html : emplacement(s) inconnu(s) $($reste -join ', ')" }
        $mTitre = [regex]::Match($corps, '<h1[^>]*>(.*?)</h1>', 'Singleline')
        $mResume = [regex]::Match($corps, '<p>(.*?)</p>', 'Singleline')
        $info = [pscustomobject]@{
            Titre  = if ($mTitre.Success) { [System.Net.WebUtility]::HtmlDecode(($mTitre.Groups[1].Value -replace '<[^>]+>', '').Trim()) } else { $projet }
            Resume = if ($mResume.Success) { [System.Net.WebUtility]::HtmlDecode(($mResume.Groups[1].Value -replace '<[^>]+>', '').Trim()) } else { '' }
        }
        $corps = "<p class=""doux""><a href=""../"">Accueil</a></p>`n$corps"
    } else {
        $info = Read-Resume (Join-Path $projet 'README.md')
        $corps = @"
<p class="doux"><a href="../">Accueil</a></p>
<h1>$(ConvertTo-HtmlSur $info.Titre)</h1>
<p>$(ConvertTo-HtmlSur $info.Resume)</p>
<h2>Lancer</h2>
<p>Dans PowerShell <strong>ouvert en administrateur</strong>, collez cette commande puis appuyez sur Entrée :</p>
$blocCommande
<p class="doux">Version $(ConvertTo-HtmlSur $version) · <a href="$($liens.LIEN_MODE_EMPLOI)">mode d’emploi complet</a></p>
"@
    }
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
        Write-Page (Join-Path $dossierGuide 'index.html') $titreGuide "<p class=""doux""><a href=""../"">Accueil</a></p>`n$contenu"
        $listeGuides += [pscustomobject]@{ Nom = $nom; Titre = $titreGuide; Resume = $resumeGuide }
    }
}

$cartes = ($projets | ForEach-Object {
    "<a class=""carte"" href=""$($_.Projet)/""><strong>$(ConvertTo-HtmlSur $_.Titre)</strong>$(ConvertTo-HtmlSur $_.Resume)</a>"
}) -join "`n"
if (-not $projets) { $cartes = '<p class="doux">Aucun projet publié pour le moment.</p>' }
$index = @"
<h1>Dépannage informatique</h1>
<p>Des solutions pas à pas pour des pannes précises. Choisissez celle qui correspond à votre problème et suivez la page : il suffit de copier-coller, sans connaissance particulière.</p>
<h2>Pannes</h2>
$cartes
$(if ($listeGuides) { "<h2>Guides</h2>`n" + (($listeGuides | ForEach-Object { "<a class=""carte"" href=""$($_.Nom)/""><strong>$(ConvertTo-HtmlSur $_.Titre)</strong>$(ConvertTo-HtmlSur $_.Resume)</a>" }) -join "`n") })
<p class="doux">Pour les techniciens : <a href="$urlDepot">code source et tests</a>.</p>
"@
Write-Page (Join-Path $Site 'index.html') 'Dépannage informatique' $index
New-Item -ItemType File -Path (Join-Path $Site '.nojekyll') -Force | Out-Null
Write-Host "Site genere : $($projets.Count) projet(s), $($listeGuides.Count) guide(s)."
