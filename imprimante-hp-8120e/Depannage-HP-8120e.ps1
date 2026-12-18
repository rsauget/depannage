<#
.SYNOPSIS
  Diagnostic, nettoyage et reinstallation d'une HP OfficeJet Pro 81xx sous Windows 10/11.

.DESCRIPTION
  A lancer dans PowerShell EN ADMINISTRATEUR :
      Set-ExecutionPolicy -Scope Process Bypass

    0. Detection (facultatif) : cherche les imprimantes sur le reseau local
         .\Depannage-HP-8120e.ps1 -Detecter
       Trois methodes combinees (~10 s) : balayage du port 9100, annonces WSD
       (WS-Discovery, UDP 3702) et mDNS/Bonjour (UDP 5353, services IPP, RAW,
       LPD, scan). Donne IP, modele, nom d'hote annonce (pour -NomHote) et
       la methode qui l'a trouvee. Aussi lancee automatiquement si l'IP est inconnue.

    1. Diagnostic (par defaut). Ne modifie rien, sauf : activation du journal
       PrintService, et activation TEMPORAIRE de l'audit des connexions bloquees
       par le pare-feu pendant la page de test (strategie d'audit restauree apres).
         .\Depannage-HP-8120e.ps1
       Inclut la detection des outils de securite : antivirus et pare-feu
       declares, editeurs tiers, regles de pare-feu, Defender (ASR, acces
       controle), protections des processus du spouleur, et les blocages
       enregistres (Defender, integrite du code, AppLocker, pare-feu) correles
       avec la page de test.

    2. Nettoyage (point de restauration + confirmation), puis REDEMARRER
         .\Depannage-HP-8120e.ps1 -Nettoyer

    3. Installation
         .\Depannage-HP-8120e.ps1 -Installer [-IP <adresse>] [-Installeur <chemin .exe>]

    E. Export d'une configuration de reference (sur un PC OU CA IMPRIME)
         .\Depannage-HP-8120e.ps1 -Exporter [-Dossier <chemin>]
       -> zip : pilote exporte du magasin, parametres de la file et du port,
          empreintes SHA-256 des fichiers du pilote et des composants Windows
          d'impression.

    I. Import de la reference (sur le PC EN PANNE)
         .\Depannage-HP-8120e.ps1 -Importer <chemin du zip> [-IP <adresse>]
       -> 1. verifie l'integrite du paquet ;
          2. compare fichier par fichier avec ce PC (meme version mais contenu
             different = fichier corrompu) ; repondre "non" s'arrete la ;
          3. installe le pilote de reference et recree la file a l'identique,
             puis page de test et nouvelle comparaison.

    R. Reparation des fichiers systeme Windows (DISM + SFC, 15-30 min)
         .\Depannage-HP-8120e.ps1 -ReparerWindows
       A faire si le probleme persiste apres nettoyage + reinstallation.

  Port sur NOM D'HOTE (-NomHote HP1A2B3C, avec -Installer ou -Importer) : le
  port pointe vers le nom de l'imprimante au lieu de son IP, et la suit donc si
  la box lui donne une autre adresse. Le script verifie que le nom se resout
  vers la bonne imprimante, et signale le nom publie par la box quand il existe.

  Pilotes integres a Windows (PCL6, PS, generique...) : l'export ne copie pas de
  package (chaque Windows les possede deja), l'import les installe par leur nom.

  -ConfirmerTout : repond oui a toutes les confirmations (automatisation, CI).

  Gestion des erreurs :
    - chaque commande passe par Invoke-Etape (cmdlets) ou Invoke-Natif (exe) ;
    - etape NON FATALE : alerte claire, le script continue ;
    - etape FATALE : arret propre AVANT toute modification risquee, message
      "ARRET" avec la cause et le conseil ;
    - le spouleur est toujours redemarre s'il a ete arrete par le script ;
    - code de sortie : 0 = OK, 1 = arret sur erreur, 2 = termine avec alertes.

  Messages sans accents : PowerShell 5.1 lit mal l'UTF-8 sans BOM.
#>
[CmdletBinding(DefaultParameterSetName = 'Diagnostic')]
param(
    [ValidateScript({ try { [void][regex]::new($_); $true } catch { throw "Filtre '$_' : expression reguliere invalide." } })]
    [string]$Filtre = 'OfficeJet Pro 81',

    # Logique inline : les fonctions du script ne sont pas encore definies a la validation des parametres.
    [ValidateScript({ $x = $null; if ($_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and [Net.IPAddress]::TryParse($_, [ref]$x)) { $true } else { throw "'$_' n'est pas une adresse IPv4 valide (ex. 192.168.1.50)." } })]
    [string]$IP,

    # Nom d'hote de l'imprimante (ex. HP1A2B3C ou HP1A2B3C.home) : le port suit l'imprimante
    # meme si son IP change, a condition que la box resolve les noms locaux.
    [ValidateScript({ if ($_ -match '^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' -and $_ -notmatch '^[\d.]+$') { $true } else { throw "'$_' n'est pas un nom d'hote valide (ex. HP1A2B3C ou HP1A2B3C.home)." } })]
    [string]$NomHote,

    # Automatisation (CI) : repond "oui" a toutes les confirmations. A eviter en usage manuel.
    [switch]$ConfirmerTout,

    [Parameter(ParameterSetName = 'Diagnostic')]
    [switch]$SansTest,

    [Parameter(ParameterSetName = 'Detection', Mandatory)]
    [switch]$Detecter,

    [Parameter(ParameterSetName = 'Nettoyage', Mandatory)]
    [switch]$Nettoyer,

    [Parameter(ParameterSetName = 'Installation', Mandatory)]
    [switch]$Installer,

    [Parameter(ParameterSetName = 'Reparation', Mandatory)]
    [switch]$ReparerWindows,

    [Parameter(ParameterSetName = 'Export', Mandatory)]
    [switch]$Exporter,

    [Parameter(ParameterSetName = 'Export')]
    [ValidateScript({ if (Test-Path $_ -PathType Container) { $true } else { throw "Dossier introuvable : $_" } })]
    [string]$Dossier,

    [Parameter(ParameterSetName = 'Import', Mandatory)]
    [ValidateScript({ if ((Test-Path $_ -PathType Leaf) -and $_ -match '\.zip$') { $true } else { throw "Paquet de reference introuvable ou pas un .zip : $_" } })]
    [string]$Importer,

    [Parameter(ParameterSetName = 'Installation')]
    [ValidateScript({ if (Test-Path $_ -PathType Leaf) { $true } else { throw "Installeur introuvable : $_" } })]
    [string]$Installeur
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$VersionScript = '1.0.1'
$PageSupportHP = 'https://support.hp.com/fr-fr/drivers/hp-officejet-pro-8120e-all-in-one-printer-series/2101387998'
# Pilote complet HP (Full/Basic Driver, livre via HP Easy Start), version 59.2.1865
$UrlInstalleur = 'https://ftp.hp.com/pub/softlib/software13/printers/OJP8120/HPEasyStart-17.6.13-OJP8120_59_2_1865_1_Webpack.exe'
$LogPrint      = 'Microsoft-Windows-PrintService/Operational'

# =============================================================================
#  Fonctions pures (sans effet de bord, couvertes par les tests Pester)
# =============================================================================
function Test-AdresseIPv4 {
    param([string]$Adresse)
    $ip = $null
    ($Adresse -match '^\d{1,3}(\.\d{1,3}){3}$') -and [Net.IPAddress]::TryParse($Adresse, [ref]$ip)
}

function Format-Version {
    param([UInt64]$Version)
    '{0}.{1}.{2}.{3}' -f (($Version -shr 48) -band 0xFFFF), (($Version -shr 32) -band 0xFFFF),
                         (($Version -shr 16) -band 0xFFFF), ($Version -band 0xFFFF)
}

# Taille envoyee, lue dans un message d'evenement 307 (FR ou EN).
function Get-OctetsJob {
    param([string]$Message)
    $m = [regex]::Match($Message, '(?:octets|bytes)\s*:\s*([\d\s\u00a0\u202f\.,]+?)\s*\.?\s*(?:Pages|$)')
    if (-not $m.Success) { return $null }
    $chiffres = $m.Groups[1].Value -replace '[^\d]', ''
    if ($chiffres) { [int64]$chiffres } else { $null }
}

# Hotes d'un sous-reseau IPv4, plafonne a un /24 autour de l'adresse.
function Get-HotesSousReseau {
    param([string]$Adresse, [int]$Prefixe)
    if ($Prefixe -lt 24) { $Prefixe = 24 }
    if ($Prefixe -gt 30) { return @() }
    $o = ([Net.IPAddress]::Parse($Adresse)).GetAddressBytes()
    [Array]::Reverse($o)
    $ipInt  = [BitConverter]::ToUInt32($o, 0)
    $taille = [uint32][math]::Pow(2, 32 - $Prefixe)
    $reseau = [uint32]($ipInt - ($ipInt % $taille))
    for ($i = 1; $i -lt $taille - 1; $i++) {
        $b = [BitConverter]::GetBytes([uint32]($reseau + $i))
        [Array]::Reverse($b)
        ([Net.IPAddress]::new($b)).ToString()
    }
}

# Identite HP : XML LEDM (/DevMgmt/ProductConfigDyn.xml), sinon titre HTML.
function ConvertFrom-IdentiteHP {
    param([string]$Contenu)
    $modele   = [regex]::Match($Contenu, '<(?:\w+:)?MakeAndModel>\s*([^<]+?)\s*<')
    $firmware = [regex]::Match($Contenu, '<(?:\w+:)?Revision>\s*([^<]+?)\s*<')
    $titre    = [regex]::Match($Contenu, '<title>\s*([^<]+?)\s*</title>', 'IgnoreCase')
    [pscustomobject]@{
        Modele   = if ($modele.Success) { $modele.Groups[1].Value } elseif ($titre.Success) { $titre.Groups[1].Value } else { $null }
        Firmware = if ($firmware.Success) { $firmware.Groups[1].Value } else { $null }
    }
}

function Get-VerdictImpression {
    param([int[]]$Ids, [Nullable[int64]]$Octets, [bool]$Erreur)
    if (-not $Ids -or $Ids.Count -eq 0) { return 'AUCUN_JOB' }
    if ($Ids -contains 307) {
        if ($null -ne $Octets -and $Octets -lt 20000) { return 'ENVOYE_SUSPECT' }
        return 'ENVOYE'
    }
    if ($Erreur -or ($Ids -contains 372)) { return 'ERREUR_SPOULEUR' }
    return 'JETE_SANS_ERREUR'
}

# Commande de desinstallation silencieuse a partir d'une entree du registre.
function Get-CommandeDesinstallation {
    param([string]$Uninstall, [string]$QuietUninstall)
    if ($QuietUninstall) { return $QuietUninstall }
    if (-not $Uninstall) { return $null }
    if ($Uninstall -match '(?i)msiexec') {
        return (($Uninstall -replace '(?i)/I(?=\s*\{)', '/X') + ' /qb /norestart')
    }
    $Uninstall
}

# Empreintes de fichiers : nom, taille, SHA-256, version. Les absents sont marques.
function Get-EmpreinteFichiers {
    param([string[]]$Chemins)
    foreach ($c in @($Chemins | Where-Object { $_ } | Sort-Object -Unique)) {
        $nom = Split-Path $c -Leaf
        if (-not (Test-Path -LiteralPath $c -PathType Leaf)) {
            [pscustomobject]@{ Nom = $nom; Chemin = $c; Taille = $null; Sha256 = $null; Version = $null }
            continue
        }
        $item = Get-Item -LiteralPath $c
        [pscustomobject]@{
            Nom     = $nom
            Chemin  = $c
            Taille  = $item.Length
            Sha256  = (Get-FileHash -LiteralPath $c -Algorithm SHA256).Hash
            Version = if ($item.VersionInfo -and $item.VersionInfo.FileVersion) { "$($item.VersionInfo.FileVersion)".Trim() } else { $null }
        }
    }
}

# Compare deux listes d'empreintes par nom de fichier.
#   IDENTIQUE          : meme contenu
#   CORROMPU_PROBABLE  : meme version declaree, contenu different
#   VERSION_DIFFERENTE : versions differentes (mises a jour differentes, pas forcement un probleme)
#   DIFFERENT          : contenu different, version inconnue
#   ABSENT             : present sur la reference, absent ici
function Compare-Empreintes {
    param([object[]]$Reference, [object[]]$Locale)
    $index = @{}
    foreach ($l in @($Locale)) { if ($l -and $l.Sha256) { $index[$l.Nom.ToLowerInvariant()] = $l } }
    foreach ($r in @($Reference | Where-Object { $_ -and $_.Sha256 })) {
        $l = $index[$r.Nom.ToLowerInvariant()]
        $etat = if (-not $l)                              { 'ABSENT' }
                elseif ($l.Sha256 -eq $r.Sha256)          { 'IDENTIQUE' }
                elseif ($r.Version -and $l.Version -and $r.Version -eq $l.Version) { 'CORROMPU_PROBABLE' }
                elseif ($r.Version -and $l.Version)       { 'VERSION_DIFFERENTE' }
                else                                      { 'DIFFERENT' }
        [pscustomobject]@{
            Nom = $r.Nom; Etat = $etat
            VersionReference = $r.Version; VersionLocale = if ($l) { $l.Version } else { $null }
        }
    }
}

# Fichiers d'un dossier, en chemins relatifs. Directory.GetFiles prefixe chaque resultat par la
# chaine passee en argument : le calcul reste juste meme si le dossier est designe par un nom
# court 8.3 (C:\Users\RUNNER~1\...) alors que Get-ChildItem renverrait le nom long.
function Get-FichiersRelatifs {
    param([string]$Racine)
    $base = $Racine.TrimEnd('\', '/')
    foreach ($f in [IO.Directory]::GetFiles($base, '*', [IO.SearchOption]::AllDirectories)) {
        $f.Substring($base.Length + 1)
    }
}

# Verifie un paquet exporte : chaque fichier liste doit exister avec le bon SHA-256.
function Test-IntegritePaquet {
    param([string]$Racine, [object[]]$Fichiers)
    foreach ($f in @($Fichiers)) {
        $chemin = Join-Path $Racine $f.Chemin
        if (-not (Test-Path -LiteralPath $chemin -PathType Leaf)) { "absent : $($f.Chemin)"; continue }
        if ((Get-FileHash -LiteralPath $chemin -Algorithm SHA256).Hash -ne $f.Sha256) { "altere : $($f.Chemin)" }
    }
}

# Lecture tolerante d'une propriete (dictionnaire, objet ou objet JSON) :
# Set-StrictMode interdit d'acceder a une propriete absente.
function Get-Val {
    param($Objet, [string]$Nom)
    if ($null -eq $Objet) { return $null }
    if ($Objet -is [System.Collections.IDictionary]) { if ($Objet.Contains($Nom)) { return $Objet[$Nom] } return $null }
    $p = $Objet.PSObject.Properties[$Nom]
    if ($p) { $p.Value } else { $null }
}

function Get-Noms {
    param($Objet)
    if ($null -eq $Objet) { return @() }
    if ($Objet -is [System.Collections.IDictionary]) { return @($Objet.Keys | ForEach-Object { "$_" }) }
    @($Objet.PSObject.Properties | ForEach-Object Name)
}

# Valeur de registre ou de propriete en texte stable (comparable entre deux PC).
function ConvertTo-ValeurTexte {
    param($Valeur)
    if ($null -eq $Valeur)        { return $null }
    if ($Valeur -is [byte[]])     { return ([BitConverter]::ToString($Valeur) -replace '-', '') }
    if ($Valeur -is [datetime])   { return $Valeur.ToString('s') }
    if ($Valeur -is [string])     { return $Valeur }
    if ($Valeur -is [System.Collections.IEnumerable]) { return (@($Valeur | ForEach-Object { "$_" }) -join ' | ') }
    "$Valeur"
}

# Instantane "a plat" de toutes les proprietes d'un objet (cmdlet, CIM), hors meta-donnees.
function ConvertTo-Instantane {
    param($Objet)
    $h = [ordered]@{}
    if ($null -eq $Objet) { return $h }
    foreach ($p in $Objet.PSObject.Properties) {
        if ($p.Name -match '^(Cim|PS)') { continue }
        $v = $null
        try { $v = $p.Value } catch { $v = '(illisible)' }
        $h[$p.Name] = ConvertTo-ValeurTexte $v
    }
    $h
}

# Differences entre deux instantanes (dictionnaires ou objets JSON).
function Compare-Instantanes {
    param($Reference, $Locale, [string]$IgnorerMotif)
    $noms = @(@(Get-Noms $Reference) + @(Get-Noms $Locale) | Sort-Object -Unique)
    foreach ($n in $noms) {
        if ($IgnorerMotif -and $n -match $IgnorerMotif) { continue }
        $r = ConvertTo-ValeurTexte (Get-Val $Reference $n)
        $l = ConvertTo-ValeurTexte (Get-Val $Locale $n)
        if ("$r" -cne "$l") { [pscustomobject]@{ Propriete = $n; Reference = $r; Locale = $l } }
    }
}

# ---------- Decouverte mDNS (RFC 6762) ----------
# Requete PTR multi-questions, envoyee depuis un port ephemere : les repondeurs
# repondent alors en unicast a ce port (RFC 6762 section 6.7, "legacy unicast").
function New-RequeteMdns {
    param([string[]]$Services, [uint16]$Id = 0x4850)
    $ms = New-Object System.IO.MemoryStream
    $n = $Services.Count
    $entete = [byte[]]@(($Id -shr 8), ($Id -band 0xFF), 0, 0, ($n -shr 8), ($n -band 0xFF), 0, 0, 0, 0, 0, 0)
    $ms.Write($entete, 0, $entete.Length)
    foreach ($svc in $Services) {
        foreach ($label in ($svc.TrimEnd('.') -split '\.')) {
            $b = [Text.Encoding]::ASCII.GetBytes($label)
            $ms.WriteByte([byte]$b.Length); $ms.Write($b, 0, $b.Length)
        }
        $fin = [byte[]]@(0, 0, 12, 0, 1)   # fin du nom, type PTR (12), classe IN (1)
        $ms.Write($fin, 0, $fin.Length)
    }
    $ms.ToArray()
}

# Lit un nom DNS (avec pointeurs de compression) ; Fin = position apres le nom.
function Read-NomDns {
    param([byte[]]$Data, [int]$Offset)
    $labels = @(); $pos = $Offset; $fin = -1; $sauts = 0
    while ($true) {
        if ($pos -ge $Data.Length) { throw 'nom DNS tronque' }
        $len = $Data[$pos]
        if ($len -eq 0) { $pos++; break }
        if (($len -band 0xC0) -eq 0xC0) {
            if ($pos + 1 -ge $Data.Length) { throw 'pointeur DNS tronque' }
            if ($fin -lt 0) { $fin = $pos + 2 }
            $pos = (($len -band 0x3F) -shl 8) -bor $Data[$pos + 1]
            $sauts++
            if ($sauts -gt 20) { throw 'boucle de compression DNS' }
            continue
        }
        if ($pos + 1 + $len -gt $Data.Length) { throw 'label DNS tronque' }
        $labels += [Text.Encoding]::UTF8.GetString($Data, $pos + 1, $len)
        $pos += 1 + $len
    }
    if ($fin -lt 0) { $fin = $pos }
    [pscustomobject]@{ Nom = ($labels -join '.'); Fin = $fin }
}

# Enregistrements d'une reponse DNS : A, PTR, SRV, TXT (les autres sont ignores).
function ConvertFrom-ReponseMdns {
    param([byte[]]$Data)
    if (-not $Data -or $Data.Length -lt 12) { return }
    $u16 = { param($i) ([int]$Data[$i] -shl 8) -bor $Data[$i + 1] }
    $qd = & $u16 4
    $total = (& $u16 6) + (& $u16 8) + (& $u16 10)
    $pos = 12
    try {
        for ($i = 0; $i -lt $qd; $i++) { $pos = (Read-NomDns $Data $pos).Fin + 4 }
        for ($i = 0; $i -lt $total; $i++) {
            $nom = Read-NomDns $Data $pos
            $pos = $nom.Fin
            if ($pos + 10 -gt $Data.Length) { break }
            $type = & $u16 $pos
            $rdlen = & $u16 ($pos + 8)
            $rd = $pos + 10
            if ($rd + $rdlen -gt $Data.Length) { break }
            $donnee = switch ($type) {
                1  { if ($rdlen -eq 4) { '{0}.{1}.{2}.{3}' -f $Data[$rd], $Data[$rd + 1], $Data[$rd + 2], $Data[$rd + 3] } }
                12 { (Read-NomDns $Data $rd).Nom }
                33 { [pscustomobject]@{ Cible = (Read-NomDns $Data ($rd + 6)).Nom; Port = (& $u16 ($rd + 4)) } }
                16 {
                    $t = @(); $p = $rd
                    while ($p -lt $rd + $rdlen) { $l = $Data[$p]; if ($l -gt 0 -and $p + 1 + $l -le $rd + $rdlen) { $t += [Text.Encoding]::UTF8.GetString($Data, $p + 1, $l) }; $p += 1 + $l }
                    , $t
                }
                default { $null }
            }
            if ($type -in 1, 12, 16, 33) { [pscustomobject]@{ Nom = $nom.Nom; Type = $type; Donnee = $donnee } }
            $pos = $rd + $rdlen
        }
    } catch {
        Write-Verbose "Reponse mDNS mal formee : $($_.Exception.Message)"   # paquet tiers non conforme : on garde ce qui a ete lu
    }
}

# Imprimantes decrites par des enregistrements mDNS (DNS-SD : PTR -> SRV/TXT -> A).
function ConvertTo-ImprimantesMdns {
    param([object[]]$Enregistrements, [string]$IPSource)
    $rec = @($Enregistrements | Where-Object { $_ })
    $a = @{}; foreach ($r in $rec | Where-Object Type -eq 1) { $a[$r.Nom.ToLowerInvariant()] = $r.Donnee }
    $instances = @($rec | Where-Object Type -eq 12 | ForEach-Object Donnee) + @($rec | Where-Object { $_.Type -in 16, 33 } | ForEach-Object Nom) |
                 Where-Object { $_ } | Sort-Object -Unique
    foreach ($inst in $instances) {
        $srv = $rec | Where-Object { $_.Type -eq 33 -and $_.Nom -eq $inst } | Select-Object -First 1
        $txt = @($rec | Where-Object { $_.Type -eq 16 -and $_.Nom -eq $inst } | ForEach-Object { $_.Donnee })
        $cible = if ($srv) { $srv.Donnee.Cible } else { $null }
        $modele = $null
        foreach ($t in $txt) { if ($t -match '^ty=(.+)$') { $modele = $Matches[1]; break } }
        if (-not $modele) { foreach ($t in $txt) { if ($t -match '^product=\(?([^)]+)\)?$') { $modele = $Matches[1]; break } } }
        $ip = if ($cible -and $a.ContainsKey($cible.ToLowerInvariant())) { $a[$cible.ToLowerInvariant()] } else { $IPSource }
        [pscustomobject]@{
            IP = $ip; NomHote = $cible; Modele = $modele
            Service = (($inst -split '\.', 2)[1]); Instance = (($inst -split '\.', 2)[0])
        }
    }
}

# ---------- Decouverte WSD (WS-Discovery) ----------
function New-SondeWsd {
    param([string]$MessageId = [guid]::NewGuid().ToString())
@"
<?xml version="1.0" encoding="utf-8"?>
<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof">
<soap:Header>
<wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>
<wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</wsa:Action>
<wsa:MessageID>urn:uuid:$MessageId</wsa:MessageID>
</soap:Header>
<soap:Body><wsd:Probe><wsd:Types>wsdp:Device</wsd:Types></wsd:Probe></soap:Body>
</soap:Envelope>
"@
}

# Contenu d'un ProbeMatches : UUID stable, types, adresses de transport.
function ConvertFrom-ReponseWsd {
    param([string]$Xml)
    $uuid   = [regex]::Match($Xml, '<(?:\w+:)?Address>\s*(urn:uuid:[^<\s]+)\s*<')
    $types  = [regex]::Match($Xml, '<(?:\w+:)?Types>\s*([^<]+?)\s*<')
    $xaddrs = [regex]::Match($Xml, '<(?:\w+:)?XAddrs>\s*([^<]+?)\s*<')
    $urls   = if ($xaddrs.Success) { @($xaddrs.Groups[1].Value -split '\s+' | Where-Object { $_ }) } else { @() }
    $typesTxt = if ($types.Success) { $types.Groups[1].Value } else { '' }
    [pscustomobject]@{
        Uuid   = if ($uuid.Success) { $uuid.Groups[1].Value } else { $null }
        Types  = $typesTxt
        XAddrs = $urls
        IPs    = @($urls | ForEach-Object { if ($_ -match '^https?://(\d{1,3}(?:\.\d{1,3}){3})') { $Matches[1] } } | Sort-Object -Unique)
        EstImprimante = ($typesTxt -match '(?i)print|scan')
    }
}

# Chemins complets des fichiers d'un objet pilote (MSFT_PrinterDriver ou Win32_PrinterDriver).
function Get-ListeFichiersPilote {
    param($Pilote)
    if ($null -eq $Pilote) { return @() }
    $principal = @('Path', 'DriverPath') | ForEach-Object { Get-Val $Pilote $_ } | Where-Object { $_ } | Select-Object -First 1
    $bruts = @($principal, (Get-Val $Pilote 'ConfigFile'), (Get-Val $Pilote 'DataFile'), (Get-Val $Pilote 'HelpFile')) + @(Get-Val $Pilote 'DependentFiles') |
             Where-Object { $_ }
    $racine = $bruts | Where-Object { [IO.Path]::IsPathRooted($_) } | Select-Object -First 1
    $dossier = if ($racine) { Split-Path $racine -Parent } else { $null }
    @($bruts | ForEach-Object {
        if ([IO.Path]::IsPathRooted($_)) { $_ } elseif ($dossier) { Join-Path $dossier $_ }
    } | Sort-Object -Unique)
}

# Nom d'hote valide (RFC 1123), et pas une adresse IP.
function Test-NomHoteValide {
    param([string]$Nom)
    ($Nom -match '^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$') -and ($Nom -notmatch '^[\d.]+$')
}

# Nom du port Windows pour une cible (IP ou nom d'hote).
function Get-NomPort {
    param([string]$Hote)
    if (Test-AdresseIPv4 $Hote) { "IP_$Hote" } else { "HOTE_$($Hote.ToLowerInvariant())" }
}

# Etat d'un produit du Centre de securite (productState). Decodage communautaire,
# non documente officiellement par Microsoft : indicatif.
function ConvertFrom-EtatProduitSecurite {
    param([uint32]$Etat)
    $hex = '{0:X6}' -f $Etat
    [pscustomobject]@{
        Actif = $hex.Substring($hex.Length - 4, 2) -in '10', '11'
        AJour = $hex.Substring($hex.Length - 2, 2) -eq '00'
    }
}

$EditeursSecurite = [ordered]@{
    'Kaspersky' = 'kaspersky|\bavp\b|klif'; 'ESET' = '\beset\b|ekrn|egui'; 'Bitdefender' = 'bitdefender|\bbdagent|vsserv'
    'Avast/AVG' = 'avast|\bavg\b|aswbidsagent'; 'Norton/Symantec' = 'norton|symantec|\bccsvchst'; 'McAfee/Trellix' = 'mcafee|trellix|mfemms'
    'Sophos' = 'sophos'; 'Trend Micro' = 'trend ?micro|\bntrtscan|tmbmsrv'; 'Avira' = 'avira'; 'Malwarebytes' = 'malwarebytes|\bmbamservice'
    'F-Secure/WithSecure' = 'f-secure|withsecure|fsdevcon'; 'G DATA' = 'g ?data|avkservice'; 'Panda/WatchGuard' = 'panda|psanhost'
    'Webroot' = 'webroot|wrsa'; 'CrowdStrike' = 'crowdstrike|csfalcon'; 'SentinelOne' = 'sentinel ?one|sentinelagent'
    'Palo Alto Cortex' = 'cortex xdr|cyserver|traps'; 'Carbon Black' = 'carbon ?black|cbdefense|repmgr'; 'Cylance' = 'cylance'
    'Comodo' = 'comodo|cmdagent'; 'ZoneAlarm/Check Point' = 'zonealarm|check ?point|vsmon'; 'GlassWire' = 'glasswire'
    'Windows Firewall Control' = 'wfc\.exe|windows firewall control'; 'simplewall' = 'simplewall'
}

# Editeurs de securite reconnus dans une liste de noms de services / chemins.
function Find-EditeursSecurite {
    param([string[]]$Textes)
    $tout = ($Textes | Where-Object { $_ }) -join "`n"
    @($EditeursSecurite.Keys | Where-Object { $tout -match "(?i)$($EditeursSecurite[$_])" })
}

# Le message (evenement, regle) concerne-t-il la chaine d'impression ?
function Test-ConcerneImpression {
    param([string]$Texte)
    $Texte -match '(?i)spoolsv|printisolationhost|printfilterpipeline|splwow64|\\spool\\(drivers|printers)|\\driverstore\\filerepository\\hp|hewlett|\bhp inc\b'
}

# Un port distant (liste, "Any", plages "9000-9200") couvre-t-il un des ports d'impression ?
function Test-PortCouvert {
    param([string[]]$PortsRegle, [int[]]$Ports = @(9100, 631, 161, 80, 443, 3910))
    foreach ($p in @($PortsRegle)) {
        if ($p -match '^(Any|\*)$') { return $true }
        if ($p -match '^(\d+)-(\d+)$') { $a = [int]$Matches[1]; $b = [int]$Matches[2]; if ($Ports | Where-Object { $_ -ge $a -and $_ -le $b }) { return $true } }
        elseif ($p -match '^\d+$' -and $Ports -contains [int]$p) { return $true }
    }
    $false
}

# Raison pour laquelle une regle de pare-feu SORTANTE BLOQUANTE gene l'impression, sinon $null.
function Get-RaisonRegleBloquante {
    param([string]$Programme, [string[]]$PortsDistants, [string[]]$AdressesDistantes)
    if ($Programme -and $Programme -notmatch '^(Any|\*)$') {
        if (Test-ConcerneImpression $Programme) { return "vise le programme $Programme" }
        return $null
    }
    if (-not (Test-PortCouvert $PortsDistants)) { return $null }
    $adr = @($AdressesDistantes)
    if ($adr.Count -eq 0 -or ($adr -match '^(Any|\*|LocalSubnet|LocalSubnet4)$')) {
        $ports = if (@($PortsDistants) -match '^(Any|\*)$') { 'tous les ports' } else { "ports $(@($PortsDistants) -join ',')" }
        return "bloque $ports pour tous les programmes"
    }
    $null
}

# =============================================================================
#  Affichage et gestion des erreurs
# =============================================================================
$script:Alertes = New-Object System.Collections.ArrayList
function Titre([string]$t) { Write-Host "`n==== $t ====" -ForegroundColor Cyan }
function Ok([string]$t)    { Write-Host "  [OK]     $t" -ForegroundColor Green }
function Warn([string]$t)  { Write-Host "  [ALERTE] $t" -ForegroundColor Yellow; [void]$script:Alertes.Add($t) }
function Info([string]$t)  { Write-Host "  $t" }

# Execute un bloc de cmdlets. En cas d'echec :
#   - non fatal : alerte "<libelle> : echec - <cause> -> <conseil>", renvoie $Defaut ;
#   - fatal     : leve une erreur au meme format, interceptee par le programme principal.
function Invoke-Etape {
    param(
        [Parameter(Mandatory)][string]$Libelle,
        [Parameter(Mandatory)][scriptblock]$Action,
        [switch]$Fatal,
        [string]$Conseil,
        $Defaut = $null
    )
    try {
        & $Action
    } catch {
        $msg = "$Libelle : echec - $($_.Exception.Message.Trim())"
        if ($Conseil) { $msg += " -> $Conseil" }
        if ($Fatal) { throw $msg }
        Warn $msg
        $Defaut
    }
}

# Execute un programme externe et controle son code de retour
# (les exe ne levent pas d'exception, il faut lire $LASTEXITCODE).
function Invoke-Natif {
    param(
        [Parameter(Mandatory)][string]$Libelle,
        [Parameter(Mandatory)][string]$Exe,
        [string[]]$Arguments = @(),
        [int[]]$CodesOk = @(0),
        [switch]$Fatal,
        [string]$Conseil
    )
    # En PS 5.1, stderr redirige + ErrorActionPreference=Stop leve une exception
    # parasite sur la premiere ligne : on repasse en Continue localement.
    $ErrorActionPreference = 'Continue'
    $code = $null
    try {
        $sortie = @(& $Exe @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } catch {
        $sortie = @($_.Exception.Message)
    }
    if ($null -ne $code -and $CodesOk -contains $code) { return $sortie }
    $detail = ($sortie | Where-Object { $_ -and $_.Trim() } | Select-Object -Last 3 | ForEach-Object { $_.Trim() }) -join ' | '
    $msg = "$Libelle : echec (code $(if ($null -eq $code) { 'n/a' } else { $code }))"
    if ($detail)  { $msg += " - $detail" }
    if ($Conseil) { $msg += " -> $Conseil" }
    if ($Fatal) { throw $msg }
    Warn $msg
    $sortie
}

function Confirmer([string]$q) {
    if ($ConfirmerTout) { Write-Host "  $q -> oui (-ConfirmerTout)" -ForegroundColor Yellow; return $true }
    (Read-Host "$q (o/N)") -match '^(o|oui|y|yes)$'
}

function Read-AdresseIP([string]$Question) {
    for ($i = 0; $i -lt 3; $i++) {
        $s = (Read-Host $Question).Trim()
        if (-not $s) { return $null }
        if (Test-AdresseIPv4 $s) { return $s }
        Write-Host "  '$s' n'est pas une adresse IPv4 valide (ex. 192.168.1.50)." -ForegroundColor Yellow
    }
    $null
}

# =============================================================================
#  Spouleur : arret / redemarrage garanti
# =============================================================================
$script:SpouleurArretParScript = $false

function Test-Spouleur {
    $s = Invoke-Etape 'Lecture du service Spouleur' { Get-Service -Name Spooler }
    [bool]($s -and $s.Status -eq 'Running')
}

function Start-SpouleurGaranti {
    for ($i = 1; $i -le 3; $i++) {
        try {
            Start-Service -Name Spooler
            (Get-Service -Name Spooler).WaitForStatus('Running', [TimeSpan]::FromSeconds(15))
            $script:SpouleurArretParScript = $false
            return $true
        } catch { Start-Sleep -Seconds 2 }
    }
    Write-Host "  [ERREUR] Le spouleur ne redemarre pas : AUCUNE impression possible sur ce PC. Redemarre le PC." -ForegroundColor Red
    [void]$script:Alertes.Add('Spouleur non redemarre : redemarrer le PC.')
    $false
}

# =============================================================================
#  Reseau : detection et identification
# =============================================================================
function Get-IdentiteImprimante([string]$Adresse) {
    $ProgressPreference = 'SilentlyContinue'
    foreach ($chemin in '/DevMgmt/ProductConfigDyn.xml', '/') {
        try {
            $r  = Invoke-WebRequest -Uri "http://$Adresse$chemin" -TimeoutSec 4 -UseBasicParsing
            $id = ConvertFrom-IdentiteHP $r.Content
            if ($id.Modele) { return $id }
        } catch {
            Write-Verbose "Identite $Adresse$chemin : $($_.Exception.Message)"   # attendu sur un appareil non HP
        }
    }
    [pscustomobject]@{ Modele = $null; Firmware = $null }
}

function Find-HotesPort([string[]]$Hotes, [int]$Port = 9100, [int]$TimeoutMs = 2000) {
    $essais = foreach ($h in $Hotes) {
        $c = New-Object Net.Sockets.TcpClient
        [pscustomobject]@{ Hote = $h; Client = $c; Tache = $c.ConnectAsync($h, $Port) }
    }
    if (-not $essais) { return @() }
    # Les connexions refusees font echouer leur tache : c'est le resultat attendu, pas une erreur.
    try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($essais.Tache), $TimeoutMs) } catch { Write-Verbose 'Connexions refusees (attendu)' }
    try {
        @($essais | Where-Object { $_.Tache.Status -eq 'RanToCompletion' -and $_.Client.Connected } | ForEach-Object Hote)
    } finally {
        $essais | ForEach-Object { $_.Client.Dispose() }
    }
}

# Envoie un datagramme multicast depuis une interface et collecte les reponses unicast.
function Invoke-SondeMulticast([string]$IPLocale, [string]$Groupe, [int]$Port, [byte[]]$Message, [int]$DureeMs) {
    $u = New-Object System.Net.Sockets.UdpClient (New-Object System.Net.IPEndPoint ([Net.IPAddress]::Parse($IPLocale)), 0)
    try {
        $u.Client.SetSocketOption([Net.Sockets.SocketOptionLevel]::IP, [Net.Sockets.SocketOptionName]::MulticastInterface, ([Net.IPAddress]::Parse($IPLocale)).GetAddressBytes())
        $u.Client.ReceiveTimeout = 300
        [void]$u.Send($Message, $Message.Length, (New-Object System.Net.IPEndPoint ([Net.IPAddress]::Parse($Groupe)), $Port))
        $fin = (Get-Date).AddMilliseconds($DureeMs)
        while ((Get-Date) -lt $fin) {
            $ep = New-Object System.Net.IPEndPoint ([Net.IPAddress]::Any), 0
            try { $d = $u.Receive([ref]$ep); [pscustomobject]@{ Source = $ep.Address.ToString(); Donnees = $d } }
            catch [System.Net.Sockets.SocketException] { Write-Verbose 'Pas de reponse dans l intervalle (attendu)' }
        }
    } finally { $u.Close() }
}

$script:NomsDecouverts = @{}
$script:Decouverte = $null

# WSD + mDNS sur une interface : appareils qui s'annoncent, avec nom d'hote et modele quand ils les donnent.
function Find-ImprimantesMulticast([string]$IPLocale) {
    $res = @()
    $wsd = @(Invoke-Etape "Decouverte WSD depuis $IPLocale" {
        Invoke-SondeMulticast $IPLocale '239.255.255.250' 3702 ([Text.Encoding]::UTF8.GetBytes((New-SondeWsd))) 3500
    } -Conseil 'pare-feu ou reseau sans multicast' -Defaut @())
    foreach ($r in $wsd) {
        $m = ConvertFrom-ReponseWsd ([Text.Encoding]::UTF8.GetString($r.Donnees))
        $ips = if ($m.IPs) { $m.IPs } else { @($r.Source) }
        foreach ($ipW in $ips) { $res += [pscustomobject]@{ IP = $ipW; NomHote = $null; Modele = $null; Source = 'WSD'; Uuid = $m.Uuid; EstImprimante = $m.EstImprimante } }
    }
    $services = '_ipp._tcp.local', '_pdl-datastream._tcp.local', '_printer._tcp.local', '_uscan._tcp.local'
    $mdns = @(Invoke-Etape "Decouverte mDNS depuis $IPLocale" {
        Invoke-SondeMulticast $IPLocale '224.0.0.251' 5353 (New-RequeteMdns $services) 3000
    } -Conseil 'pare-feu ou reseau sans multicast' -Defaut @())
    foreach ($r in $mdns) {
        foreach ($imp in ConvertTo-ImprimantesMdns @(ConvertFrom-ReponseMdns $r.Donnees) $r.Source) {
            $res += [pscustomobject]@{ IP = $imp.IP; NomHote = $imp.NomHote; Modele = $imp.Modele; Source = "mDNS $($imp.Service)"; Uuid = $null; EstImprimante = $true }
        }
    }
    $res
}

function Find-Imprimantes {
    $locales = @(Invoke-Etape 'Lecture des adresses IP du PC' {
        Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
            $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.PrefixOrigin -in 'Dhcp', 'Manual' }
    } -Defaut @())
    if ($script:Decouverte) { return $script:Decouverte }
    if (-not $locales) { Warn "Aucune adresse IPv4 exploitable sur ce PC : pas de decouverte possible."; return @() }
    $index = [ordered]@{}
    $ajout = {
        param($ipA, $source, $nom, $modele, $uuid)
        if (-not $index.Contains($ipA)) { $index[$ipA] = [pscustomobject]@{ IP = $ipA; Modele = $null; Firmware = $null; NomHote = $null; Uuid = $null; Sources = @() } }
        $o = $index[$ipA]
        if ($o.Sources -notcontains $source) { $o.Sources += $source }
        if ($nom -and -not $o.NomHote) { $o.NomHote = $nom.TrimEnd('.') }
        if ($modele -and -not $o.Modele) { $o.Modele = $modele }
        if ($uuid -and -not $o.Uuid) { $o.Uuid = $uuid }
    }
    $multicastRecu = $false
    foreach ($l in $locales) {
        Info "Decouverte depuis $($l.IPAddress)/$($l.PrefixLength) ($($l.InterfaceAlias)) : port 9100, WSD, mDNS (10 s environ)..."
        $ouverts = Invoke-Etape "Balayage de $($l.IPAddress)/$($l.PrefixLength)" {
            Find-HotesPort @(Get-HotesSousReseau $l.IPAddress $l.PrefixLength | Where-Object { $_ -ne $l.IPAddress })
        } -Defaut @()
        foreach ($h in @($ouverts)) { & $ajout $h 'port 9100' $null $null $null }
        foreach ($m in @(Find-ImprimantesMulticast $l.IPAddress)) {
            $multicastRecu = $true
            if ($m.EstImprimante -or $index.Contains($m.IP)) { & $ajout $m.IP $m.Source $m.NomHote $m.Modele $m.Uuid }
        }
    }
    foreach ($o in $index.Values) {
        if (-not $o.Modele -or -not $o.Firmware) {
            $id = Get-IdentiteImprimante $o.IP
            if (-not $o.Modele) { $o.Modele = $id.Modele }
            $o.Firmware = $id.Firmware
        }
        if ($o.NomHote) { $script:NomsDecouverts[$o.IP] = $o.NomHote }
    }
    if (-not $multicastRecu) {
        Info "Aucune annonce WSD/mDNS recue : les appareils ne les publient pas, ou le pare-feu bloque les reponses aux requetes multicast (voir la section securite)."
    }
    $script:Decouverte = @($index.Values | ForEach-Object {
        [pscustomobject]@{ IP = $_.IP; Modele = $_.Modele; Firmware = $_.Firmware; NomHote = $_.NomHote; Sources = ($_.Sources -join ', '); Uuid = $_.Uuid }
    })
    $script:Decouverte
}

# IP de l'imprimante : -IP > port TCP/IP existant > balayage reseau > saisie.
function Resolve-IPImprimante {
    if ($IP) { return $IP }
    if ($NomHote) { $r = @(Resolve-NomHote $NomHote); if ($r) { return $r[0] } }
    foreach ($f in Get-FilesCibles) {
        $p = Invoke-Etape "Lecture du port '$($f.PortName)'" { Get-PrinterPort -Name $f.PortName }
        if ($p -and ($p.PSObject.Properties.Name -contains 'PrinterHostAddress') -and $p.PrinterHostAddress) {
            return $p.PrinterHostAddress
        }
    }
    $candidates = @(Find-Imprimantes)
    $candidates | ForEach-Object { Info "  Trouvee : $($_.IP)  $($_.Modele)  nom $($_.NomHote)  ($($_.Sources))" }
    $bonnes = @($candidates | Where-Object { $_.Modele -and $_.Modele -match $Filtre })
    if ($bonnes.Count -eq 1) { Ok "Imprimante identifiee : $($bonnes[0].Modele) en $($bonnes[0].IP)"; return $bonnes[0].IP }
    if ($bonnes.Count -gt 1) {
        Warn "Plusieurs imprimantes correspondent : $($bonnes.IP -join ', ')"
        return (Read-AdresseIP 'IP a utiliser')
    }
    if ($candidates.Count) { Warn "Aucun appareil identifie comme '$Filtre' (modele illisible ?)." }
    else { Warn 'Aucune imprimante trouvee (port 9100, WSD, mDNS) : autre reseau, Wi-Fi invite, VPN, imprimante eteinte ?' }
    Read-AdresseIP "IP de l'imprimante (ecran de l'imprimante ou page de configuration), vide pour ignorer"
}

function Test-IdentiteIP([string]$Adresse) {
    $id = Get-IdentiteImprimante $Adresse
    if ($id.Modele -and $id.Modele -match $Filtre) { Ok "$Adresse = $($id.Modele) (firmware $($id.Firmware))"; return $true }
    if ($id.Modele) { Warn "$Adresse repond comme '$($id.Modele)', pas '$Filtre' : mauvaise IP ?"; return $false }
    Info "$Adresse : modele non lisible via le serveur web, verification impossible."
    $true
}

# =============================================================================
#  Windows : files, pilotes, journal
# =============================================================================
function Get-FilesCibles([switch]$Fatal) {
    @(Invoke-Etape "Lecture des files d'impression" { @(Get-Printer | Where-Object { $_.Name -match $Filtre -or $_.DriverName -match $Filtre }) } `
        -Fatal:$Fatal -Conseil 'le spouleur tourne-t-il ? (services.msc > Spouleur d impression)' -Defaut @())
}

function Get-PilotesCibles([switch]$Fatal) {
    @(Invoke-Etape 'Lecture des pilotes installes' { @(Get-PrinterDriver | Where-Object Name -match $Filtre) } `
        -Fatal:$Fatal -Conseil 'le spouleur tourne-t-il ?' -Defaut @())
}

function Get-PackagesMagasin([object[]]$Pilotes, [switch]$Fatal) {
    $infs = @($Pilotes | Where-Object { $_ -and $_.InfPath } | ForEach-Object { Split-Path $_.InfPath -Leaf } | Sort-Object -Unique)
    if (-not $infs) { return @() }
    @(Invoke-Etape 'Lecture du magasin de pilotes (DISM)' {
        @(Get-WindowsDriver -Online | Where-Object { $_.ClassName -eq 'Printer' -and $infs -contains (Split-Path $_.OriginalFileName -Leaf) })
    } -Fatal:$Fatal -Conseil 'service DISM indisponible ? Essaie apres un redemarrage' -Defaut @())
}

function Get-LogicielsHP {
    $cles = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    @(Invoke-Etape 'Lecture des logiciels installes' {
        @(Get-ItemProperty $cles -ErrorAction SilentlyContinue |
            Where-Object { ($_.PSObject.Properties.Name -contains 'DisplayName') -and $_.DisplayName -match $Filtre } |
            ForEach-Object {
                $n = $_.PSObject.Properties.Name
                [pscustomobject]@{
                    DisplayName    = $_.DisplayName
                    DisplayVersion = if ($n -contains 'DisplayVersion') { $_.DisplayVersion } else { '' }
                    Commande       = Get-CommandeDesinstallation `
                                        -Uninstall $(if ($n -contains 'UninstallString') { $_.UninstallString }) `
                                        -QuietUninstall $(if ($n -contains 'QuietUninstallString') { $_.QuietUninstallString })
                }
            })
    } -Defaut @())
}

function Enable-JournalPrint {
    $etat = Invoke-Natif 'Lecture de la config du journal PrintService' 'wevtutil.exe' @('gl', $LogPrint)
    if (-not (($etat -join "`n") -match 'enabled:\s*true')) {
        [void](Invoke-Natif 'Activation du journal PrintService' 'wevtutil.exe' @('sl', $LogPrint, '/e:true') `
            -Conseil 'sans ce journal, la page de test ne pourra pas etre analysee')
        Info "Journal $LogPrint active."
    }
}

# Adresses IPv4 d'un nom d'hote (DNS de la box, LLMNR, NetBIOS, mDNS selon Windows).
function Resolve-NomHote([string]$Nom) {
    @(Invoke-Etape "Resolution du nom '$Nom'" {
        [System.Net.Dns]::GetHostAddresses($Nom) | Where-Object AddressFamily -eq 'InterNetwork' | ForEach-Object { $_.ToString() }
    } -Conseil 'la box ne publie peut-etre pas les noms locaux' -Defaut @())
}

# Nom d'hote publie pour une IP (DNS inverse de la box), retenu seulement si
# la resolution directe redonne la meme IP.
function Get-NomHoteSuggere([string]$Adresse) {
    if (-not (Test-AdresseIPv4 $Adresse)) { return $null }
    $nom = $null
    try { $nom = [System.Net.Dns]::GetHostEntry($Adresse).HostName } catch { Write-Verbose "Pas de DNS inverse pour $Adresse" }
    foreach ($candidat in @($nom, $script:NomsDecouverts[$Adresse])) {
        if (-not $candidat -or $candidat -eq $Adresse -or -not (Test-NomHoteValide $candidat)) { continue }
        if ((Resolve-NomHote $candidat) -contains $Adresse) { return $candidat }
    }
    $null
}

# Cible du port : -NomHote (verifie) sinon l'IP. Signale le nom publie s'il existe.
function Resolve-CiblePort([string]$Adresse) {
    if ($NomHote) {
        $ips = Resolve-NomHote $NomHote
        if (-not $ips) { throw "Le nom '$NomHote' ne se resout pas sur ce PC -> verifie le nom (page de configuration de l'imprimante) ou utilise -IP." }
        Info "$NomHote -> $($ips -join ', ')"
        if ($Adresse -and (Test-AdresseIPv4 $Adresse) -and $ips -notcontains $Adresse) {
            Warn "'$NomHote' pointe vers $($ips -join ', ') et pas vers $Adresse : ce n'est peut-etre pas la meme imprimante."
        }
        if (-not (Test-IdentiteIP $ips[0]) -and -not (Confirmer "Utiliser quand meme le nom '$NomHote' ?")) { throw 'Annule : nom d hote non confirme.' }
        Ok "Port sur nom d'hote : il suivra l'imprimante si son IP change (tant que la box resout ce nom)."
        return $NomHote
    }
    $suggere = Get-NomHoteSuggere $Adresse
    if ($suggere) { Info "Nom d'hote publie par la box pour $Adresse : $suggere -> relance avec -NomHote $suggere pour un port qui suit l'imprimante si son IP change." }
    $Adresse
}

function New-PortTCP([string]$Cible) {
    $nom = Get-NomPort $Cible
    $existe = Invoke-Etape "Lecture du port $nom" { Get-PrinterPort -Name $nom -ErrorAction SilentlyContinue }
    if (-not $existe) {
        Invoke-Etape "Creation du port $nom" {
            Add-PrinterPort -Name $nom -PrinterHostAddress $Cible -PortNumber 9100 -SNMP 1 -SNMPCommunity 'public'
        } -Fatal -Conseil 'verifie l adresse ou le nom, et que le spouleur tourne'
        Ok "Port $nom cree vers $Cible (RAW 9100, statut SNMP)."
    }
    $nom
}

# Cree la file a partir du pilote HP present dans le magasin (si l'assistant HP ne l'a pas fait).
function Add-FileDepuisMagasin([string]$Adresse) {
    $modeles = @(Invoke-Etape 'Recherche du pilote HP dans le magasin' {
        @(Get-WindowsDriver -Online | Where-Object { $_.ClassName -eq 'Printer' -and $_.ProviderName -match 'HP|Hewlett' } |
            ForEach-Object { Get-WindowsDriver -Online -Driver $_.Driver } |
            Where-Object { $_.HardwareDescription -match $Filtre } |
            Select-Object -ExpandProperty HardwareDescription -Unique)
    } -Fatal -Conseil 'service DISM indisponible ? Redemarre et relance -Installer')
    if (-not $modeles) { throw "Aucun pilote '$Filtre' dans le magasin : l'installeur HP n'a pas abouti -> relance -Installer, ou essaie le pilote universel HP avec -Filtre 'Universal'." }

    $modele = $modeles[0]
    if ($modeles.Count -gt 1) {
        for ($i = 0; $i -lt $modeles.Count; $i++) { Info "  [$i] $($modeles[$i])" }
        $choix = -1
        while (-not ([int]::TryParse((Read-Host "Numero du pilote (0-$($modeles.Count - 1))"), [ref]$choix) -and $choix -ge 0 -and $choix -lt $modeles.Count)) {
            Write-Host '  Numero invalide.' -ForegroundColor Yellow
        }
        $modele = $modeles[$choix]
    }
    $deja = Invoke-Etape "Lecture du pilote '$modele'" { Get-PrinterDriver -Name $modele -ErrorAction SilentlyContinue }
    if (-not $deja) {
        Invoke-Etape "Installation du pilote '$modele'" { Add-PrinterDriver -Name $modele } -Fatal `
            -Conseil 'pilote absent ou incompatible avec ce Windows'
    }
    $port = New-PortTCP $Adresse
    Invoke-Etape "Creation de la file '$modele'" { Add-Printer -Name $modele -DriverName $modele -PortName $port } -Fatal `
        -Conseil 'une file du meme nom existe peut-etre deja'
    Ok "File creee : $modele sur $port"
    Invoke-Etape "Lecture de la file '$modele'" { Get-Printer -Name $modele } -Fatal
}

# Instantane de la configuration de securite (comparable entre deux PC).
function Get-InstantaneSecurite {
    $h = [ordered]@{}
    foreach ($classe in 'AntiVirusProduct', 'AntiSpywareProduct', 'FirewallProduct') {
        $prods = @(Invoke-Etape "Centre de securite : $classe" {
            Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName $classe -ErrorAction Stop
        } -Defaut @())
        $h["CentreSecurite.$classe"] = (@($prods | ForEach-Object {
            $e = ConvertFrom-EtatProduitSecurite ([uint32]$_.productState)
            "$($_.displayName) ($(if ($e.Actif) { 'actif' } else { 'inactif' }), $(if ($e.AJour) { 'a jour' } else { 'pas a jour' }))"
        }) | Sort-Object) -join ' | '
    }
    $services = @(Invoke-Etape 'Lecture des services' { Get-CimInstance Win32_Service | Where-Object State -eq 'Running' } -Defaut @())
    $h['EditeursDetectes'] = (Find-EditeursSecurite @($services | ForEach-Object { "$($_.Name) $($_.DisplayName) $($_.PathName)" })) -join ' | '

    foreach ($prof in @(Invoke-Etape 'Profils du pare-feu Windows' { Get-NetFirewallProfile } -Defaut @())) {
        $h["PareFeu.$($prof.Name).Actif"]          = "$($prof.Enabled)"
        $h["PareFeu.$($prof.Name).SortieParDefaut"] = "$($prof.DefaultOutboundAction)"
        $h["PareFeu.$($prof.Name).ReponseUnicastAuMulticast"] = "$($prof.AllowUnicastResponseToMulticast)"
    }
    $regles = @(Invoke-Etape 'Regles sortantes bloquantes du pare-feu' {
        Get-NetFirewallRule -Direction Outbound -Action Block -Enabled True -ErrorAction Stop
    } -Defaut @())
    $genantes = foreach ($r in $regles) {
        $app  = Invoke-Etape "Filtre programme de la regle '$($r.DisplayName)'" { $r | Get-NetFirewallApplicationFilter }
        $port = Invoke-Etape "Filtre port de la regle '$($r.DisplayName)'" { $r | Get-NetFirewallPortFilter }
        $adr  = Invoke-Etape "Filtre adresse de la regle '$($r.DisplayName)'" { $r | Get-NetFirewallAddressFilter }
        $raison = Get-RaisonRegleBloquante -Programme $(if ($app) { $app.Program }) -PortsDistants @(if ($port) { $port.RemotePort }) `
                    -AdressesDistantes @(if ($adr) { $adr.RemoteAddress })
        if ($raison) { "$($r.DisplayName) : $raison" }
    }
    $h['PareFeu.ReglesBloquantImpression'] = (@($genantes) | Sort-Object) -join ' | '

    $mp = Invoke-Etape 'Configuration de Microsoft Defender' { Get-MpPreference -ErrorAction Stop }
    if ($mp) {
        $h['Defender.AccesControleDossiers'] = "$($mp.EnableControlledFolderAccess)"
        $h['Defender.ProtectionReseau']      = "$($mp.EnableNetworkProtection)"
        $ids = @($mp.AttackSurfaceReductionRules_Ids); $act = @($mp.AttackSurfaceReductionRules_Actions)
        $h['Defender.ReglesASR'] = (@(for ($i = 0; $i -lt $ids.Count; $i++) { "$($ids[$i])=$(if ($i -lt $act.Count) { $act[$i] })" }) | Sort-Object) -join ' | '
    }
    $st = Invoke-Etape 'Etat de Microsoft Defender' { Get-MpComputerStatus -ErrorAction Stop }
    if ($st) { $h['Defender.Mode'] = "$($st.AMRunningMode)"; $h['Defender.TempsReel'] = "$($st.RealTimeProtectionEnabled)" }

    foreach ($proc in 'spoolsv.exe', 'PrintIsolationHost.exe', 'splwow64.exe') {
        $m = Invoke-Etape "Mesures de protection de $proc" { Get-ProcessMitigation -Name $proc -ErrorAction Stop }
        if ($m) {
            $h["Protection.$proc.SigneMicrosoftSeulement"] = "$($m.BinarySignature.MicrosoftSignedOnly)"
            $h["Protection.$proc.BloquerImagesDistantes"]  = "$($m.ImageLoad.BlockRemoteImageLoads)"
            $h["Protection.$proc.BloquerFaibleIntegrite"]  = "$($m.ImageLoad.BlockLowLabelImageLoads)"
        }
    }
    $wpp = Get-InstantaneRegistre 'SOFTWARE\Policies\Microsoft\Windows NT\Printers\WPP'
    $h['Strategies.ImpressionProtegee'] = (@($wpp.Keys | ForEach-Object { "$_=$($wpp[$_])" })) -join ' | '
    $h
}

function Show-Securite($S) {
    Titre 'Outils de securite'
    foreach ($classe in 'AntiVirusProduct', 'FirewallProduct') {
        $v = Get-Val $S "CentreSecurite.$classe"
        Info "$(if ($classe -eq 'FirewallProduct') { 'Pare-feu declares  ' } else { 'Antivirus declares ' }) : $(if ($v) { $v } else { '(aucun / non lisible)' })"
    }
    $tiers = @((Get-Val $S 'EditeursDetectes') -split ' \| ' | Where-Object { $_ })
    if ($tiers) {
        Warn "Outil(s) de securite tiers actif(s) : $($tiers -join ', '). Ils peuvent filtrer le spouleur sans laisser de trace dans les journaux Windows -> pour tester, desactive temporairement leur module pare-feu / HIPS / protection comportementale, puis relance une page de test."
    } else { Ok 'Aucun outil de securite tiers connu en cours d execution.' }

    foreach ($k in (Get-Noms $S | Where-Object { $_ -like 'PareFeu.*.SortieParDefaut' })) {
        $profil = ($k -split '\.')[1]
        if ((Get-Val $S $k) -eq 'Block' -and (Get-Val $S "PareFeu.$profil.Actif") -eq 'True') {
            Warn "Pare-feu Windows, profil $profil : trafic SORTANT bloque par defaut. L'impression ne passe que si une regle l'autorise."
        }
    }
    foreach ($k in (Get-Noms $S | Where-Object { $_ -like 'PareFeu.*.ReponseUnicastAuMulticast' })) {
        if ((Get-Val $S $k) -eq 'False') { Info "Pare-feu, profil $(($k -split '\.')[1]) : reponses aux requetes multicast refusees (decouverte WSD/mDNS impossible depuis ce PC)." }
    }
    $regles = Get-Val $S 'PareFeu.ReglesBloquantImpression'
    if ($regles) { ($regles -split ' \| ') | ForEach-Object { Warn "Regle de pare-feu bloquante : $_" } } else { Ok 'Aucune regle sortante bloquante ne vise l impression.' }

    if ((Get-Val $S 'Defender.AccesControleDossiers') -in '1', 'Enabled') { Warn "Defender : acces controle aux dossiers actif (peut bloquer l'ecriture du spouleur / du pilote)." }
    if ((Get-Val $S 'Defender.ProtectionReseau') -in '1', 'Enabled') { Info 'Defender : protection reseau active.' }
    $asr = Get-Val $S 'Defender.ReglesASR'
    if ($asr -match '=1') { Info "Defender : regles ASR en mode blocage : $asr" }

    foreach ($k in (Get-Noms $S | Where-Object { $_ -like 'Protection.*.SigneMicrosoftSeulement' })) {
        if ((Get-Val $S $k) -eq 'ON') { Warn "$($k -replace '^Protection\.|\.SigneMicrosoftSeulement$', '') : seules les DLL signees Microsoft peuvent se charger -> le pilote HP est bloque." }
    }
    if (Get-Val $S 'Strategies.ImpressionProtegee') { Warn "Strategie 'impression protegee Windows' presente ($(Get-Val $S 'Strategies.ImpressionProtegee')) : elle peut interdire les pilotes tiers." }
}

# Evenements de blocage lies a l'impression, toutes sources de securite Windows.
$JournauxSecurite = @(
    @{ Log = 'Microsoft-Windows-Windows Defender/Operational';    Ids = @(1116, 1117, 1121, 1123, 1126); Source = 'Defender' }
    @{ Log = 'Microsoft-Windows-CodeIntegrity/Operational';       Ids = @(3033, 3077, 3076);             Source = 'Integrite du code' }
    @{ Log = 'Microsoft-Windows-AppLocker/EXE and DLL';           Ids = @(8003, 8004);                   Source = 'AppLocker' }
    @{ Log = 'Microsoft-Windows-Security-Mitigations/UserMode';   Ids = @();                             Source = 'Protection contre les exploits' }
    @{ Log = 'Microsoft-Windows-Security-Mitigations/KernelMode'; Ids = @();                             Source = 'Protection contre les exploits' }
    @{ Log = 'Security';                                          Ids = @(5157, 5152);                   Source = 'Pare-feu (WFP)' }
)

function Get-EvenementsSecurite([datetime]$Depuis) {
    foreach ($j in $JournauxSecurite) {
        $filtre = @{ LogName = $j.Log; StartTime = $Depuis }
        if ($j.Ids.Count) { $filtre.Id = $j.Ids }
        # Journal absent ou vide : Get-WinEvent leve une erreur, ce n'est pas un probleme ici.
        Get-WinEvent -FilterHashtable $filtre -MaxEvents 2000 -ErrorAction SilentlyContinue |
            Where-Object { Test-ConcerneImpression $_.Message } |
            ForEach-Object { [pscustomobject]@{ Source = $j.Source; Id = $_.Id; Heure = $_.TimeCreated; Message = ($_.Message -replace '\s+', ' ') } }
    }
}

function Show-EvenementsSecurite([object[]]$Evts, [string]$Contexte) {
    $e = @($Evts)
    if (-not $e) { Ok "Aucun blocage de securite lie a l'impression $Contexte."; return }
    Warn "$($e.Count) blocage(s) de securite lie(s) a l'impression $Contexte :"
    $e | Sort-Object Heure | Select-Object -Last 15 | ForEach-Object {
        Info ("  {0:dd/MM HH:mm:ss} [{1} {2}] {3}" -f $_.Heure, $_.Source, $_.Id, $(if ($_.Message.Length -gt 300) { $_.Message.Substring(0, 300) + '...' } else { $_.Message }))
    }
}

# Audit des connexions bloquees par la plateforme de filtrage Windows (WFP), le temps d'un test.
# GUID de la sous-categorie "Connexion de la plateforme de filtrage" (independant de la langue).
$GuidAuditWfp = '{0CCE9226-69AE-11D9-BED3-505054503030}'
function Start-AuditWfp {
    $sauvegarde = Join-Path $env:TEMP "audit-avant-test-$PID.csv"
    [void](Invoke-Natif 'Sauvegarde de la strategie d audit' 'auditpol.exe' @('/backup', "/file:$sauvegarde"))
    if (-not (Test-Path $sauvegarde)) { Info 'Audit du pare-feu non active (sauvegarde impossible) : les blocages WFP ne seront pas visibles.'; return $null }
    [void](Invoke-Natif 'Activation temporaire de l audit des connexions bloquees' 'auditpol.exe' @('/set', "/subcategory:$GuidAuditWfp", '/failure:enable'))
    $sauvegarde
}
function Stop-AuditWfp([string]$Sauvegarde) {
    if (-not $Sauvegarde) { return }
    [void](Invoke-Natif 'Restauration de la strategie d audit' 'auditpol.exe' @('/restore', "/file:$Sauvegarde") `
        -Conseil "restaure-la a la main : auditpol /restore /file:$Sauvegarde")
    Remove-Item $Sauvegarde -Force -ErrorAction SilentlyContinue
}

# Imprime une page de test et analyse la sequence d'evenements du spouleur.
function Test-Impression([string]$NomFile) {
    Titre "Page de test sur '$NomFile'"
    Enable-JournalPrint
    $wmi = Invoke-Etape "Recherche de la file '$NomFile' (WMI)" { Get-CimInstance Win32_Printer | Where-Object Name -eq $NomFile }
    if (-not $wmi) { Warn "File '$NomFile' introuvable via WMI : page de test impossible."; return }
    $sauvegardeAudit = Start-AuditWfp
    $debut = (Get-Date).AddSeconds(-2)
    $evts = @()
    try {
        $r = Invoke-Etape 'Envoi de la page de test' { Invoke-CimMethod -InputObject $wmi -MethodName PrintTestPage }
        if (-not $r) { return }
        if ($r.ReturnValue -ne 0) { Warn "Envoi de la page de test refuse par Windows (code $($r.ReturnValue))."; return }
        Info 'Page de test envoyee, lecture du journal (45 s max)...'
        for ($i = 0; $i -lt 15; $i++) {
            Start-Sleep -Seconds 3
            # "Aucun evenement" est une erreur pour Get-WinEvent : on la traite comme une liste vide.
            $evts = @(Get-WinEvent -FilterHashtable @{ LogName = $LogPrint; StartTime = $debut } -ErrorAction SilentlyContinue | Sort-Object TimeCreated)
            if ($evts | Where-Object { $_.Id -in 307, 372 }) { break }
        }
        Start-Sleep -Seconds 3   # laisse aux journaux de securite le temps d'ecrire
        Show-EvenementsSecurite @(Get-EvenementsSecurite $debut) 'pendant la page de test'
    } finally {
        Stop-AuditWfp $sauvegardeAudit
    }
    $evts | ForEach-Object { Info ("  {0:HH:mm:ss} [{1}] {2}" -f $_.TimeCreated, $_.Id, ($_.Message -replace '\s+', ' ')) }

    $e307   = $evts | Where-Object Id -eq 307 | Select-Object -Last 1
    $octets = if ($e307) { Get-OctetsJob $e307.Message } else { $null }
    $erreur = [bool]($evts | Where-Object { $_.Level -in 1, 2 })
    switch (Get-VerdictImpression -Ids @($evts | ForEach-Object Id) -Octets $octets -Erreur $erreur) {
        'AUCUN_JOB'        { Warn "Aucun evenement : le job n'a pas ete cree (ou journal inactif)." }
        'ENVOYE'           { Ok "Job parti vers le port ($octets octets). Si rien ne sort : l'imprimante rejette le flux -> pilote." }
        'ENVOYE_SUSPECT'   { Warn "Job parti mais tres petit ($octets octets) : rendu du pilote vide ou invalide." }
        'ERREUR_SPOULEUR'  { Warn 'Erreur du spouleur avant envoi : voir les messages ci-dessus.' }
        'JETE_SANS_ERREUR' { Warn "Job rendu puis jete avant le port, sans erreur : pilote / processeur d'impression corrompu sur ce PC -> -Nettoyer." }
    }
}

$ComposantsWindows = 'spoolsv.exe', 'spoolss.dll', 'localspl.dll', 'win32spl.dll', 'winprint.dll', 'PrintIsolationHost.exe',
                     'printfilterpipelinesvc.exe', 'tcpmon.dll', 'WSDMon.dll', 'usbmon.dll', 'XpsPrint.dll', 'prntvpt.dll'

function Get-EmpreinteComposantsWindows {
    @(Get-EmpreinteFichiers ($ComposantsWindows | ForEach-Object { Join-Path "$env:SystemRoot\System32" $_ }) | Where-Object Sha256)
}

# Tous les fichiers d'un pilote installe, en chemins complets.
# Tous les fichiers d'un pilote installe, en chemins complets. Lecture tolerante : le nom de la
# propriete du fichier principal differe entre Get-PrinterDriver (MSFT_PrinterDriver) et
# Win32_PrinterDriver (DriverPath) ; repli sur Win32_PrinterDriver si rien n'est lisible.
function Get-FichiersPilote([object]$Pilote) {
    if ($null -eq $Pilote) { return @() }
    $fichiers = @(Get-ListeFichiersPilote $Pilote)
    if (-not $fichiers) {
        $w = Invoke-Etape "Lecture WMI du pilote '$($Pilote.Name)'" {
            Get-CimInstance Win32_PrinterDriver | Where-Object { ($_.Name -split ',')[0] -eq $Pilote.Name } | Select-Object -First 1
        }
        $fichiers = @(Get-ListeFichiersPilote $w)
    }
    if (-not $fichiers) { Warn "Fichiers du pilote '$($Pilote.Name)' illisibles : empreintes non calculees." }
    $fichiers
}

# Valeurs d'une cle HKLM et de ses sous-cles, via .NET : le fournisseur
# PowerShell traite '/' comme separateur ("Standard TCP/IP Port").
function Get-InstantaneRegistre([string]$SousCle, [switch]$SansSousCles) {
    $h = [ordered]@{}
    $racine = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SousCle)
    if (-not $racine) { return $h }
    $pile = New-Object System.Collections.Stack
    $pile.Push(@($racine, ''))
    while ($pile.Count) {
        $k, $prefixe = $pile.Pop()
        try {
            foreach ($n in $k.GetValueNames()) {
                $cle = if ($prefixe) { "$prefixe\$n" } else { $n }
                $h[$cle] = ConvertTo-ValeurTexte ($k.GetValue($n, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
            }
            if (-not $SansSousCles) {
                foreach ($s in $k.GetSubKeyNames()) {
                    $sk = $k.OpenSubKey($s)
                    if ($sk) { $pile.Push(@($sk, $(if ($prefixe) { "$prefixe\$s" } else { $s }))) }
                }
            }
        } finally { if ($k -ne $racine) { $k.Dispose() } }
    }
    $racine.Dispose()
    $h
}

$RegPrint = 'SYSTEM\CurrentControlSet\Control\Print'

function Get-CleRegistrePort([string]$NomPort) {
    $mon = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$RegPrint\Monitors")
    if (-not $mon) { return $null }
    try {
        foreach ($m in $mon.GetSubKeyNames()) {
            $k = $mon.OpenSubKey("$m\Ports\$NomPort")
            if ($k) { $k.Dispose(); return "$RegPrint\Monitors\$m\Ports\$NomPort" }
        }
    } finally { $mon.Dispose() }
    $null
}

function Get-CleRegistrePilote([object]$Pilote) {
    $env = if ($Pilote.PrinterEnvironment) { $Pilote.PrinterEnvironment } else { 'Windows x64' }
    "$RegPrint\Environments\$env\Drivers\Version-$($Pilote.MajorVersion)\$($Pilote.Name)"
}

# Proprietes jugees determinantes : une difference est signalee en alerte.
$ProprietesCles = '^(Direct|Queued|RawOnly|Datatype|PrintJobDataType|PrintProcessor|Print Processor|RenderingMode|EnableBIDI|DoCompleteFirst|KeepPrintedJobs|EnableDevQueryPrint|WorkOffline|Attributes|Protocol|PortNumber|Description|PortMonitor|MajorVersion|DriverVersion|SNMPEnabled|LprQueueName|EditeursDetectes|ReglesBloquantImpression|SortieParDefaut|SigneMicrosoftSeulement|AccesControleDossiers|ImpressionProtegee)$'
# Valeurs propres a la machine ou a l'instant : ignorees.
$Volatiles = @{
    File     = '^(JobCount|PrinterStatus|ComputerName)$'
    Wmi      = '^(PrinterStatus|PrinterState|ExtendedPrinterStatus|DetectedErrorState|ExtendedDetectedErrorState|Status|StatusInfo|Availability|JobCountSinceLastReset|TimeOfLastReset|InstallDate|LastErrorCode|ErrorDescription|ErrorCleared|SystemName|Default|ServerName)$'
    # Identifiants generes a la creation de chaque file (differents meme pour une copie exacte) inclus.
    Registre = '(^|\\)(ChangeID|Status|cJobs|TotalBytes|TotalJobs|TotalPages|serverName|shortServerName|uNCName|url|DeviceInterfaceId|QueueInstanceId|PrintQueueV4DriverDirectory|V4_Config_Cache_ChangeID_Local|V4_Config_ChangeID)$'
}

# Instantane complet d'une file : cmdlets, WMI, port, pilote, preferences, proprietes
# du peripherique, registre. Chaque lecture est non fatale.
function Get-InstantaneComplet([object]$File) {
    $n = $File.Name
    $pilote = Invoke-Etape "Lecture du pilote '$($File.DriverName)'" { Get-PrinterDriver -Name $File.DriverName }
    $port   = Invoke-Etape "Lecture du port '$($File.PortName)'" { Get-PrinterPort -Name $File.PortName }
    $wmi    = Invoke-Etape "Lecture WMI de '$n'" { Get-CimInstance Win32_Printer | Where-Object Name -eq $n }
    $cfg    = Invoke-Etape "Lecture des preferences de '$n'" { Get-PrintConfiguration -PrinterName $n }
    $props  = @(Invoke-Etape "Lecture des proprietes du peripherique '$n'" { Get-PrinterProperty -PrinterName $n } -Defaut @())
    $svc    = Invoke-Etape 'Lecture du service Spouleur' { Get-CimInstance Win32_Service -Filter "Name='Spooler'" }
    $clePort = Get-CleRegistrePort $File.PortName
    $pref = ConvertTo-Instantane $cfg
    if ($pref.Contains('PrintTicketXML')) { $pref.Remove('PrintTicketXML') }   # stocke a part (XML volumineux)
    $propsDev = [ordered]@{}
    foreach ($p in $props) { $propsDev[$p.PropertyName] = ConvertTo-ValeurTexte $p.Value }
    [ordered]@{
        File      = ConvertTo-Instantane $File
        Wmi       = ConvertTo-Instantane $wmi
        Port      = ConvertTo-Instantane $port
        Pilote    = ConvertTo-Instantane $pilote
        Preferences = $pref
        ProprietesPeripherique = $propsDev
        Spouleur  = ConvertTo-Instantane $svc
        Securite  = Get-InstantaneSecurite
        Registre  = [ordered]@{
            File       = Get-InstantaneRegistre "$RegPrint\Printers\$n"
            Port       = if ($clePort) { Get-InstantaneRegistre $clePort } else { [ordered]@{} }
            Pilote     = if ($pilote) { Get-InstantaneRegistre (Get-CleRegistrePilote $pilote) } else { [ordered]@{} }
            Impression = Get-InstantaneRegistre $RegPrint -SansSousCles
            Strategies = Get-InstantaneRegistre 'SOFTWARE\Policies\Microsoft\Windows NT\Printers'
            Service    = Get-InstantaneRegistre 'SYSTEM\CurrentControlSet\Services\Spooler'
        }
        CleRegistrePort   = $clePort
        CleRegistrePilote = if ($pilote) { Get-CleRegistrePilote $pilote } else { $null }
    }
}

function Show-Differences([string]$Titre, [object[]]$Diffs) {
    $d = @($Diffs)
    if (-not $d) { Ok "$Titre : identique a la reference."; return }
    Info "$Titre : $($d.Count) difference(s)"
    foreach ($x in $d) {
        $feuille = ($x.Propriete -split '\\')[-1]
        $ligne = "  $($x.Propriete) : reference '$($x.Reference)' / ici '$($x.Locale)'"
        if ($feuille -match $ProprietesCles) { Warn "$Titre - $($ligne.Trim())" } else { Info $ligne }
    }
}

# Compare l'instantane complet de reference avec celui d'une file locale.
function Compare-InstantaneComplet($Ref, $Loc) {
    Titre 'Comparaison complete de la configuration'
    Show-Differences 'File (Get-Printer)'           (Compare-Instantanes (Get-Val $Ref 'File')   (Get-Val $Loc 'File')   $Volatiles.File)
    Show-Differences 'File (WMI, options spouleur)' (Compare-Instantanes (Get-Val $Ref 'Wmi')    (Get-Val $Loc 'Wmi')    $Volatiles.Wmi)
    Show-Differences 'Port'                         (Compare-Instantanes (Get-Val $Ref 'Port')   (Get-Val $Loc 'Port'))
    Show-Differences 'Pilote'                       (Compare-Instantanes (Get-Val $Ref 'Pilote') (Get-Val $Loc 'Pilote'))
    Show-Differences 'Preferences d impression'     (Compare-Instantanes (Get-Val $Ref 'Preferences') (Get-Val $Loc 'Preferences'))
    Show-Differences 'Proprietes du peripherique'   (Compare-Instantanes (Get-Val $Ref 'ProprietesPeripherique') (Get-Val $Loc 'ProprietesPeripherique'))
    Show-Differences 'Service Spouleur'             (Compare-Instantanes (Get-Val $Ref 'Spouleur') (Get-Val $Loc 'Spouleur') '^(ProcessId|State|Status|Started|InstallDate|SystemName)$')
    Show-Differences 'Securite (antivirus, pare-feu, Defender, protections)' (Compare-Instantanes (Get-Val $Ref 'Securite') (Get-Val $Loc 'Securite'))
    $rr = Get-Val $Ref 'Registre'; $rl = Get-Val $Loc 'Registre'
    foreach ($partie in 'File', 'Port', 'Pilote', 'Impression', 'Strategies', 'Service') {
        Show-Differences "Registre $partie" (Compare-Instantanes (Get-Val $rr $partie) (Get-Val $rl $partie) $Volatiles.Registre)
    }
}

function Show-Comparaison([string]$Titre, [object[]]$Resultats) {
    Titre $Titre
    $res = @($Resultats)
    if (-not $res) { Info 'Rien a comparer.'; return }
    $parEtat = $res | Group-Object Etat
    Info (($parEtat | ForEach-Object { "$($_.Name) : $($_.Count)" }) -join ' - ')
    foreach ($r in $res | Where-Object Etat -ne 'IDENTIQUE') {
        $ligne = "$($r.Nom) : $($r.Etat) (ref $($r.VersionReference) / ici $($r.VersionLocale))"
        if ($r.Etat -in 'CORROMPU_PROBABLE', 'ABSENT') { Warn $ligne } else { Info $ligne }
    }
}

function Show-Synthese([string]$Succes) {
    Titre 'Synthese'
    if ($script:Alertes.Count) { $script:Alertes | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow } }
    else { Ok $Succes }
}

# =============================================================================
#  Programme principal
# =============================================================================
# Tout le programme est dans cette fonction, appelee a la toute derniere ligne du fichier :
# un fichier tronque au telechargement soit ne s'analyse pas (bloc ouvert), soit n'atteint pas
# l'appel. Dans les deux cas, rien ne s'execute.
function Invoke-Programme {
    # ValidateSet : meme un appel tronque (« Invoke-Programme » seul) ne peut lancer aucun mode inattendu.
    param([Parameter(Mandatory)][ValidateSet('Diagnostic', 'Detection', 'Nettoyage', 'Installation', 'Reparation', 'Export', 'Import')][string]$Mode)
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
              [Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin) {
        Write-Host "ARRET : lance PowerShell en tant qu'administrateur (clic droit > Executer en tant qu'administrateur)." -ForegroundColor Red
        exit 1
    }

    # Rapport : Bureau, sinon dossier temporaire (Bureau redirige / OneDrive indisponible).
    $nomRapport = "depannage-imprimante-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date)
    $rapport = $null
    # Attention : les variables PowerShell sont insensibles a la casse ; "$dossier" ecraserait le parametre -Dossier.
    foreach ($emplacementRapport in [Environment]::GetFolderPath('Desktop'), $env:TEMP) {
        try { Start-Transcript -Path (Join-Path $emplacementRapport $nomRapport) | Out-Null; $rapport = Join-Path $emplacementRapport $nomRapport; break }
        catch { Write-Host "  Rapport impossible dans $emplacementRapport : $($_.Exception.Message)" -ForegroundColor Yellow }
    }

    $codeSortie = 0
    Write-Host "Depannage-HP-8120e v$VersionScript - mode $($Mode) - $(Get-Date -Format 'yyyy-MM-dd HH:mm') - $env:COMPUTERNAME" -ForegroundColor Cyan
    try {

    # --- 0. DETECTION ------------------------------------------------------------
    if ($Mode -eq 'Detection') {
        Titre 'Imprimantes sur le reseau local'
        $liste = @(Find-Imprimantes)
        if ($liste) { $liste | Format-Table IP, Modele, NomHote, Sources, Firmware -AutoSize | Out-Host } else { Warn 'Aucune imprimante trouvee (port 9100, WSD, mDNS).' }
    }

    # --- 1. DIAGNOSTIC (tout est non fatal : on collecte le maximum) ---------------
    if ($Mode -eq 'Diagnostic') {

        Titre 'Systeme'
        $os = Invoke-Etape 'Lecture de la version de Windows' { Get-CimInstance Win32_OperatingSystem }
        if ($os) { Info "$($os.Caption) - version $($os.Version) - build $($os.BuildNumber) - PowerShell $($PSVersionTable.PSVersion)" }
        $reboot = Invoke-Etape 'Detection d un redemarrage en attente' {
            (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        } -Defaut $false
        if ($reboot) { Warn 'Redemarrage en attente (mises a jour) : redemarre avant toute autre chose.' } else { Ok 'Pas de redemarrage en attente.' }

        Titre 'Service Spouleur'
        $svc = Invoke-Etape 'Lecture du service Spouleur' { Get-CimInstance Win32_Service -Filter "Name='Spooler'" }
        if ($svc) { Info "Etat : $($svc.State) - Demarrage : $($svc.StartMode) - Compte : $($svc.StartName)" }
        $spouleurOk = Test-Spouleur
        if (-not $spouleurOk) { Warn "Le spouleur ne tourne pas : files, pilotes et page de test ne peuvent pas etre lus. Demarre-le (services.msc) ou redemarre le PC." }
        $spool = "$env:SystemRoot\System32\spool\PRINTERS"
        $nbSpl = @(Invoke-Etape "Lecture de $spool" { Get-ChildItem $spool } -Defaut @()).Count
        if ($nbSpl) { Warn "$nbSpl fichier(s) orphelin(s) dans $spool." } else { Ok 'Dossier spool vide.' }
        Info 'Droits sur le dossier spool :'
        Invoke-Natif 'Lecture des droits du dossier spool' 'icacls.exe' @($spool) | ForEach-Object { Info "    $_" }

        Titre 'Composants tiers du spouleur'
        $moniteursStd = 'localspl.dll', 'tcpmon.dll', 'usbmon.dll', 'WSDMon.dll', 'APMon.dll', 'AppMon.dll', 'FXSMON.DLL', 'mfpmon.dll'
        $moniteurs = @(Invoke-Etape 'Lecture des moniteurs de port' { Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Monitors' } -Defaut @())
        foreach ($m in $moniteurs) {
            $prop = Get-ItemProperty $m.PSPath -ErrorAction SilentlyContinue
            $dll  = if ($prop -and ($prop.PSObject.Properties.Name -contains 'Driver')) { $prop.Driver } else { $null }
            if ($dll -and ($moniteursStd -notcontains $dll)) { Warn "Moniteur de port tiers : $($m.PSChildName) ($dll)" }
            else { Info "Moniteur : $($m.PSChildName) ($dll)" }
        }
        $ppKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Environments\Windows x64\Print Processors'
        foreach ($pp in @(Invoke-Etape "Lecture des processeurs d'impression" { Get-ChildItem $ppKey } -Defaut @())) {
            if ($pp.PSChildName -ne 'winprint') { Warn "Processeur d'impression tiers : $($pp.PSChildName)" } else { Info 'Processeur : winprint (standard)' }
        }

        $files = @()
        if ($spouleurOk) {
            Titre "Files d'impression ('$Filtre')"
            $files = @(Get-FilesCibles)
            if (-not $files) {
                $toutes = @(Invoke-Etape 'Lecture de toutes les files' { Get-Printer } -Defaut @())
                Warn "Aucune file ne correspond. Files presentes : $(@($toutes.Name) -join ', ')"
            }
            foreach ($f in $files) {
                Info "File : $($f.Name) - pilote $($f.DriverName) - port $($f.PortName)"
                Info "  Statut $($f.PrinterStatus) - processeur $($f.PrintProcessor) - donnees $($f.Datatype) - partagee $($f.Shared)"
                $jobs = @(Invoke-Etape "Lecture des jobs de '$($f.Name)'" { Get-PrintJob -PrinterName $f.Name } -Defaut @())
                Info "  Jobs en file : $($jobs.Count)"
                $p = Invoke-Etape "Lecture du port '$($f.PortName)'" { Get-PrinterPort -Name $f.PortName }
                if ($p) {
                    Info "  Port : $($p.Description)"
                    if (($p.PSObject.Properties.Name -contains 'PrinterHostAddress') -and $p.PrinterHostAddress) {
                        Info "    Hote $($p.PrinterHostAddress) - port $($p.PortNumber) - $(if ($p.Protocol -eq 1) {'RAW'} else {'LPR'}) - SNMP $($p.SNMPEnabled)"
                    }
                    if ($p.Description -match 'WSD') { Warn 'Port WSD : decouverte dynamique, source classique de jobs perdus.' }
                }
            }

            Titre 'Pilotes'
            $pilotes = @(Get-PilotesCibles)
            foreach ($d in $pilotes) {
                Info "$($d.Name) - version $(Format-Version $d.DriverVersion) - v$($d.MajorVersion) - $($d.Manufacturer)"
                Info "  INF : $($d.InfPath)"
                if ($d.InfPath -and -not (Test-Path $d.InfPath)) { Warn 'INF du pilote absent : magasin de pilotes incoherent.' }
            }
            foreach ($d in $pilotes | Where-Object MajorVersion -eq 4) {
                Info "  Pilote v4 : rendu XPS via le service PrintFilterPipeline, chemin propre aux pilotes v4."
            }
            Titre 'Comparaison avec les autres files (qui impriment)'
            $tousPilotes = @(Invoke-Etape 'Lecture de tous les pilotes' { Get-PrinterDriver } -Defaut @())
            $autresFiles = @(Invoke-Etape 'Lecture de toutes les files' { Get-Printer | Where-Object { $_.Name -notmatch $Filtre -and $_.DriverName -notmatch $Filtre } } -Defaut @())
            foreach ($af in $autresFiles) {
                $ad = $tousPilotes | Where-Object Name -eq $af.DriverName | Select-Object -First 1
                $v  = if ($ad) { "v$($ad.MajorVersion)" } else { 'v?' }
                Info "$($af.Name) - $($af.DriverName) ($v) - processeur $($af.PrintProcessor) - port $($af.PortName)"
            }
            $typesCibles = @($pilotes | ForEach-Object MajorVersion | Sort-Object -Unique)
            $typesAutres = @($autresFiles | ForEach-Object { $n = $_.DriverName; $tousPilotes | Where-Object Name -eq $n | ForEach-Object MajorVersion } | Sort-Object -Unique)
            foreach ($t in $typesCibles) {
                if ($typesAutres -notcontains $t) {
                    Warn "La HP utilise un pilote v$t, aucune file qui fonctionne n'en utilise : un composant Windows propre aux pilotes v$t peut etre en cause (-> -ReparerWindows si la reinstallation echoue)."
                }
            }

            $pkgs = @(Get-PackagesMagasin $pilotes)
            $pkgs | ForEach-Object { Info "Package : $($_.Driver) - $($_.ProviderName) - $($_.Version)" }
            if ($pkgs.Count -gt 1) { Warn 'Plusieurs packages pour le meme pilote : versions concurrentes.' }
        }

        Titre 'Logiciels HP'
        $logiciels = @(Get-LogicielsHP)
        $logiciels | ForEach-Object { Info "$($_.DisplayName) $($_.DisplayVersion)" }
        $smart = @(Invoke-Etape 'Lecture des applications du Store (HP Smart)' { Get-AppxPackage -AllUsers -Name '*HPPrinterControl*' } -Defaut @())
        $smart | ForEach-Object { Info "HP Smart : $($_.Version)" }
        if (-not $logiciels) { Info 'Aucun logiciel complet HP (installation via HP Smart ou Windows Update).' }

        Titre "Reseau et identite de l'imprimante"
        $decouvertes = @(Find-Imprimantes)
        $decouvertes | ForEach-Object { Info "  Sur le reseau : $($_.IP)  $($_.Modele)  nom $($_.NomHote)  ($($_.Sources))" }
        $ipImp = Resolve-IPImprimante
        if ($ipImp -and -not (Test-AdresseIPv4 $ipImp)) {
            Info "Le port actuel pointe vers le nom '$ipImp'."
            $ips = @(Resolve-NomHote $ipImp)
            if ($ips) { Ok "$ipImp -> $($ips -join ', ')"; $ipImp = $ips[0] }
            else { Warn "Le nom '$ipImp' du port ne se resout plus : la file ne peut pas joindre l'imprimante."; $ipImp = $null }
        }
        if ($ipImp) {
            [void](Test-IdentiteIP $ipImp)
            $suggere = Get-NomHoteSuggere $ipImp
            if ($suggere) { Info "Nom d'hote publie par la box : $suggere (utilisable avec -NomHote)." }
            else { Info "La box ne publie pas de nom pour $ipImp : reservation DHCP recommandee." }
            foreach ($port in 9100, 631, 80) {
                $t = Invoke-Etape "Test TCP $port vers $ipImp" { Test-NetConnection -ComputerName $ipImp -Port $port -WarningAction SilentlyContinue }
                if ($t -and $t.TcpTestSucceeded) { Ok "TCP $port joignable" } else { Warn "TCP $port injoignable" }
            }
        }
        $vpn = @(Invoke-Etape 'Lecture des cartes reseau' {
            @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'VPN|TAP|WireGuard|Tunnel|Fortinet|Cisco|Pulse' })
        } -Defaut @())
        if ($vpn) { Warn "VPN actif : $($vpn.Name -join ', ')" }

        Show-Securite (Get-InstantaneSecurite)
        Show-EvenementsSecurite @(Get-EvenementsSecurite (Get-Date).AddDays(-7)) 'sur les 7 derniers jours'

        Titre 'Journaux (7 jours)'
        Enable-JournalPrint
        $depuis = (Get-Date).AddDays(-7)
        $errPrint = @(Get-WinEvent -FilterHashtable @{ LogName = $LogPrint; StartTime = $depuis; Level = 1, 2, 3 } -ErrorAction SilentlyContinue)
        Info "Erreurs/avertissements PrintService : $($errPrint.Count)"
        $errPrint | Select-Object -First 10 | ForEach-Object { Info ("  {0:dd/MM HH:mm} [{1}] {2}" -f $_.TimeCreated, $_.Id, ($_.Message -replace '\s+', ' ')) }
        $crash = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $depuis; Id = 1000 } -ErrorAction SilentlyContinue |
                   Where-Object { $_.Message -match 'spoolsv|PrintIsolationHost|splwow64' })
        if ($crash) {
            Warn "Plantages spouleur / isolation pilote : $($crash.Count)"
            $crash | Select-Object -First 5 | ForEach-Object { Info ("  {0:dd/MM HH:mm} {1}" -f $_.TimeCreated, (($_.Message -split "`n")[0..2] -join ' ')) }
        } else { Ok 'Aucun plantage spoolsv / PrintIsolationHost.' }

        if (-not $SansTest -and $files) { Test-Impression $files[0].Name }

        Show-Synthese 'Aucune anomalie.'
        Info 'Etape suivante probable : .\Depannage-HP-8120e.ps1 -Nettoyer, puis redemarrage.'
    }

    # --- 2. NETTOYAGE --------------------------------------------------------------
    #  Inventaire : FATAL (on ne supprime rien a l'aveugle).
    #  Suppressions : non fatales une par une, sauf le redemarrage du spouleur.
    if ($Mode -eq 'Nettoyage') {
        if (-not (Test-Spouleur)) {
            Info 'Spouleur arrete : tentative de demarrage pour inventorier les files.'
            if (-not (Start-SpouleurGaranti)) { throw 'Spouleur impossible a demarrer : inventaire impossible, rien n a ete supprime. Redemarre le PC.' }
        }
        $files     = @(Get-FilesCibles -Fatal)
        $pilotes   = @(Get-PilotesCibles -Fatal)
        $noms      = @($pilotes | ForEach-Object Name)
        $ports     = @($files | ForEach-Object PortName | Sort-Object -Unique)
        $pkgs      = @(Get-PackagesMagasin $pilotes -Fatal)
        $logiciels = @(Get-LogicielsHP)
        $toutes    = @(Invoke-Etape 'Lecture de toutes les files' { Get-Printer } -Fatal)

        Titre 'Ce qui va etre supprime'
        Info "Logiciels : $(@($logiciels | ForEach-Object DisplayName) -join ', ')"
        Info "Files     : $(@($files | ForEach-Object Name) -join ', ')"
        Info "Ports     : $($ports -join ', ')"
        Info "Pilotes   : $($noms -join ', ')"
        Info "Packages  : $(@($pkgs | ForEach-Object Driver) -join ', ')"
        if (-not ($logiciels -or $files -or $noms -or $pkgs)) { Ok "Rien a nettoyer pour '$Filtre'."; return }
        $autres = @($toutes | Where-Object { $noms -contains $_.DriverName -and @($files | ForEach-Object Name) -notcontains $_.Name })
        if ($autres) { Warn "D'autres files utilisent ces pilotes et seront cassees : $($autres.Name -join ', ')" }
        if (-not (Confirmer 'Confirmer le nettoyage complet ?')) { Info 'Annule, rien n a ete modifie.'; return }

        Titre 'Point de restauration'
        $pr = Invoke-Etape 'Creation du point de restauration' {
            Checkpoint-Computer -Description 'Avant nettoyage imprimante HP' -RestorePointType MODIFY_SETTINGS; $true
        } -Conseil 'protection systeme desactivee, ou deja un point de moins de 24 h' -Defaut $false
        if ($pr) { Ok 'Point de restauration cree.' }
        elseif (-not (Confirmer 'Continuer sans point de restauration ?')) { Info 'Annule, rien n a ete modifie.'; return }

        Titre 'Desinstallation du logiciel HP'
        foreach ($l in $logiciels) {
            if (-not $l.Commande) { Warn "$($l.DisplayName) : pas de commande de desinstallation dans le registre -> desinstalle-le via Applications."; continue }
            Info "Lancement : $($l.Commande) (refuse le redemarrage)"
            $proc = Invoke-Etape "Desinstallation de $($l.DisplayName)" {
                Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$($l.Commande)`"" -PassThru
            } -Conseil 'desinstalle-le via Parametres > Applications'
            if ($proc) {
                $proc.WaitForExit()
                # 0 = OK, 1605 = deja absent, 1641/3010 = OK avec redemarrage requis
                if ($proc.ExitCode -in 0, 1605, 1641, 3010) { Ok "$($l.DisplayName) desinstalle (code $($proc.ExitCode))." }
                else { Warn "$($l.DisplayName) : desinstalleur termine avec le code $($proc.ExitCode) -> verifie dans Parametres > Applications." }
            }
        }

        Titre 'Files'
        foreach ($f in $files) {
            [void](Invoke-Etape "Annulation des jobs de '$($f.Name)'" { Get-PrintJob -PrinterName $f.Name | Remove-PrintJob })
            $okF = Invoke-Etape "Suppression de la file '$($f.Name)'" { Remove-Printer -Name $f.Name; $true } -Defaut $false `
                -Conseil 'supprime-la a la main dans Parametres > Imprimantes'
            if ($okF) { Ok "File supprimee : $($f.Name)" }
        }

        Titre 'Spouleur'
        try {
            Invoke-Etape 'Arret du spouleur' { Stop-Service -Name Spooler -Force } -Fatal -Conseil 'redemarre le PC et relance -Nettoyer'
            $script:SpouleurArretParScript = $true
            $restants = @(Invoke-Etape 'Purge du dossier spool' {
                Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" | Remove-Item -Force -ErrorAction SilentlyContinue
                @(Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS")
            } -Defaut @())
            if ($restants) { Warn "$($restants.Count) fichier(s) verrouille(s) dans le dossier spool : ils partiront au redemarrage." } else { Ok 'Dossier spool purge.' }
        } finally {
            if ($script:SpouleurArretParScript) {
                if (Start-SpouleurGaranti) { Ok 'Spouleur redemarre.' }
                else { throw 'Spouleur non redemarre : la suite (pilotes) est annulee. Redemarre le PC puis relance -Nettoyer.' }
            }
        }

        Titre 'Ports'
        foreach ($p in $ports) {
            $utilise = @(Invoke-Etape "Verification de l'usage du port $p" { Get-Printer | Where-Object PortName -eq $p } -Defaut @('?'))
            if ($utilise) { Info "Port $p conserve (encore utilise ou verification impossible)."; continue }
            $okP = Invoke-Etape "Suppression du port $p" { Remove-PrinterPort -Name $p; $true } -Defaut $false
            if ($okP) { Ok "Port supprime : $p" }
        }

        Titre 'Pilotes et packages'
        foreach ($n in $noms) {
            $okD = Invoke-Etape "Suppression du pilote '$n'" { Remove-PrinterDriver -Name $n -RemoveFromDriverStore; $true } -Defaut $false `
                -Conseil 'encore utilise par une file, ou verrouille : le package sera retire par pnputil ci-dessous'
            if ($okD) { Ok "Pilote supprime (avec package) : $n" }
        }
        $restants = @(Invoke-Etape 'Relecture du magasin de pilotes' { @(Get-WindowsDriver -Online | ForEach-Object Driver) } -Defaut @())
        foreach ($pkg in $pkgs) {
            if ($restants -notcontains $pkg.Driver) { continue }
            [void](Invoke-Natif "Suppression du package $($pkg.Driver)" 'pnputil.exe' @('/delete-driver', $pkg.Driver, '/uninstall', '/force') `
                -CodesOk 0, 3010 -Conseil 'redemarre puis relance -Nettoyer')
        }

        Show-Synthese 'Nettoyage termine sans erreur.'
        Info 'REDEMARRE LE PC, puis : .\Depannage-HP-8120e.ps1 -Installer'
    }

    # --- 3. INSTALLATION -----------------------------------------------------------
    if ($Mode -eq 'Installation') {
        if (-not (Test-Spouleur) -and -not (Start-SpouleurGaranti)) { throw 'Spouleur impossible a demarrer : installation impossible. Redemarre le PC.' }

        Titre "Recherche de l'imprimante"
        $ipImp = Resolve-IPImprimante
        if (-not $ipImp) { throw "IP de l'imprimante inconnue -> relance avec -IP x.x.x.x (affichee sur l'ecran de l'imprimante)." }
        if (-not (Test-IdentiteIP $ipImp) -and -not (Confirmer "Continuer quand meme avec $ipImp ?")) { Info 'Annule.'; return }
        $ciblePort = Resolve-CiblePort $ipImp

        if (-not $Installeur) {
            Titre 'Telechargement du pilote complet HP'
            $Installeur = Join-Path "$env:USERPROFILE\Downloads" (Split-Path $UrlInstalleur -Leaf)
            if (-not (Test-Path $Installeur)) {
                Info "Telechargement de $UrlInstalleur ..."
                $okDl = Invoke-Etape 'Telechargement du pilote HP' {
                    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                    $ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest est tres lent avec la barre en PS 5.1
                    Invoke-WebRequest -Uri $UrlInstalleur -OutFile $Installeur -UseBasicParsing
                    $true
                } -Conseil 'pas d acces Internet, proxy ou lien HP perime' -Defaut $false
                if (-not $okDl) {
                    if (Test-Path $Installeur) { Remove-Item $Installeur -Force -ErrorAction SilentlyContinue }   # fichier partiel
                    [void](Invoke-Etape 'Ouverture de la page support HP' { Start-Process $PageSupportHP })
                    throw "Pilote non telecharge -> telecharge-le depuis $PageSupportHP puis relance avec -Installeur <chemin du .exe>."
                }
            }
        }
        $taille = (Get-Item $Installeur).Length
        if ($taille -lt 1MB) { throw "Installeur suspect ($taille octets) : telechargement incomplet ? Supprime $Installeur et relance." }
        Ok "Installeur : $Installeur ($([math]::Round($taille / 1MB, 1)) Mo)"

        $sig = Invoke-Etape "Verification de la signature de l'installeur" { Get-AuthenticodeSignature $Installeur } -Fatal
        $signataire = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '(aucun)' }
        if ($sig.Status -ne 'Valid' -or $signataire -notmatch 'HP Inc|Hewlett') {
            Warn "Signature inattendue : $($sig.Status) - $signataire"
            if (-not (Confirmer 'Lancer quand meme ?')) { Info 'Annule.'; return }
        } else { Ok "Signe par : $signataire" }

        if (Get-FilesCibles) { Warn "Une file '$Filtre' existe deja : le nettoyage n'a pas ete fait ou pas termine." }

        Titre 'Assistant HP'
        [void](Invoke-Etape 'Deblocage du fichier telecharge' { Unblock-File $Installeur })
        Info "Dans l'assistant : connexion RESEAU (pas USB), refuse HP Smart, le compte HP, les options facultatives et le redemarrage."
        # WaitForExit plutot que -Wait : en PS 5.1, -Wait attend aussi les processus enfants persistants.
        $proc = Invoke-Etape "Lancement de l'installeur HP" { Start-Process -FilePath $Installeur -PassThru } -Fatal `
            -Conseil 'controle de compte utilisateur refuse ou antivirus bloquant'
        $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) { Warn "L'installeur HP s'est termine avec le code $($proc.ExitCode) (pas forcement une erreur avec Easy Start, la suite le dira)." }
        $limite = (Get-Date).AddMinutes(10)
        do { Start-Sleep -Seconds 5 } while ((Get-Date) -lt $limite -and
            (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -like "$env:TEMP*" -and $_.Company -match 'HP|Hewlett' }))
        if (-not (Confirmer "L'assistant HP est-il completement termine ?")) { Info 'Relance -Installer une fois l assistant fini.'; return }

        Titre "File d'impression"
        $files = @(Get-FilesCibles -Fatal)
        if ($files) {
            $file = $files[0]
            Ok "File creee par l'assistant : $($file.Name) ($($file.PortName))"
            $port = New-PortTCP $ciblePort
            if ($file.PortName -ne $port) {
                $okS = Invoke-Etape "Bascule de la file sur $port" { Set-Printer -Name $file.Name -PortName $port; $true } -Defaut $false `
                    -Conseil 'fais-le a la main : Proprietes de l imprimante > Ports'
                if ($okS) { Ok "File basculee sur $port." }
            }
        } else {
            Warn "L'assistant n'a pas cree de file : creation depuis le pilote installe."
            $file = Add-FileDepuisMagasin $ciblePort
        }
        if ($ciblePort -eq $ipImp) { Info "Fixe l'IP $ipImp sur la box (reservation DHCP), sinon le port cassera au prochain changement d'adresse." }

        Test-Impression $file.Name
        Show-Synthese 'Installation terminee, page de test partie vers l imprimante.'
    }

    # --- E. EXPORT DE LA REFERENCE (PC qui imprime) -------------------------------
    if ($Mode -eq 'Export') {
        if (-not (Test-Spouleur)) { throw 'Spouleur arrete : impossible de lire la configuration de reference.' }
        $files = @(Get-FilesCibles -Fatal)
        if (-not $files) { throw "Aucune file '$Filtre' sur ce PC : rien a exporter (verifie -Filtre)." }
        $file = $files[0]
        if ($files.Count -gt 1) {
            for ($i = 0; $i -lt $files.Count; $i++) { Info "  [$i] $($files[$i].Name)" }
            $choix = -1
            while (-not ([int]::TryParse((Read-Host "File a exporter (0-$($files.Count - 1))"), [ref]$choix) -and $choix -ge 0 -and $choix -lt $files.Count)) {
                Write-Host '  Numero invalide.' -ForegroundColor Yellow
            }
            $file = $files[$choix]
        }
        Titre "Reference : '$($file.Name)'"
        Warn 'Verifie que cette imprimante imprime bien depuis ce PC : la reference ne vaut que si elle fonctionne.'

        $pilote = Invoke-Etape "Lecture du pilote '$($file.DriverName)'" { Get-PrinterDriver -Name $file.DriverName } -Fatal
        if (-not $pilote.InfPath) { throw "Le pilote '$($pilote.Name)' n'indique pas son INF : export impossible." }
        $pkg = @(Get-PackagesMagasin @($pilote) -Fatal) | Select-Object -First 1
        # Pas de package tiers : pilote integre a Windows (son INF est dans le magasin mais n'est pas un oemNN.inf).
        $integre = (-not $pkg) -and ($pilote.InfPath -match '\\DriverStore\\FileRepository\\') -and (Test-Path $pilote.InfPath)
        if (-not $pkg -and -not $integre) { throw "Package du pilote introuvable dans le magasin (INF $($pilote.InfPath))." }
        if ($integre) { Info "Pilote integre a Windows ($(Split-Path $pilote.InfPath -Leaf)) : rien a copier, l'import l'installera par son nom." }
        $port = Invoke-Etape "Lecture du port '$($file.PortName)'" { Get-PrinterPort -Name $file.PortName } -Fatal
        $cfg  = Invoke-Etape 'Lecture des preferences d impression' { Get-PrintConfiguration -PrinterName $file.Name } `
                    -Conseil 'les preferences (couleur, recto-verso...) ne seront pas copiees'

        $travail = Join-Path $env:TEMP ("ref-imprimante-{0:yyyyMMddHHmmss}" -f (Get-Date))
        $dossierPilote = Join-Path $travail 'pilote'
        $dossierReg    = Join-Path $travail 'registre'
        Invoke-Etape 'Creation du dossier de travail' {
            [void](New-Item -ItemType Directory -Path $dossierPilote -Force); [void](New-Item -ItemType Directory -Path $dossierReg -Force)
        } -Fatal
        try {
            Titre 'Collecte'
            if (-not $integre) {
                Info "Export du package $($pkg.Driver)..."
                [void](Invoke-Natif "Export du pilote $($pkg.Driver)" 'pnputil.exe' @('/export-driver', $pkg.Driver, $dossierPilote) -Fatal `
                    -Conseil 'pnputil /export-driver exige Windows 10 1607 ou plus recent')
            }

            Info 'Instantane complet de la configuration (file, WMI, port, pilote, preferences, peripherique, registre)...'
            $instantane = Get-InstantaneComplet $file

            # Copies .reg lisibles, pour inspection humaine (la comparaison utilise l'instantane).
            $cles = [ordered]@{
                'file'       = "HKLM\$RegPrint\Printers\$($file.Name)"
                'port'       = if ($instantane.CleRegistrePort) { "HKLM\$($instantane.CleRegistrePort)" } else { $null }
                'pilote'     = if ($instantane.CleRegistrePilote) { "HKLM\$($instantane.CleRegistrePilote)" } else { $null }
                'strategies' = 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Printers'
                'spouleur'   = 'HKLM\SYSTEM\CurrentControlSet\Services\Spooler'
            }
            foreach ($nom in $cles.Keys) {
                if (-not $cles[$nom]) { continue }
                if (-not [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(($cles[$nom] -replace '^HKLM\\', ''))) { Info "Cle absente (normal) : $($cles[$nom])"; continue }
                [void](Invoke-Natif "Export registre $nom" 'reg.exe' @('export', $cles[$nom], (Join-Path $dossierReg "$nom.reg"), '/y'))
            }

            $paquet = @(Invoke-Etape 'Empreintes du paquet' {
                Get-FichiersRelatifs $travail | ForEach-Object {
                    [pscustomobject]@{ Chemin = $_; Sha256 = (Get-FileHash -LiteralPath (Join-Path $travail $_) -Algorithm SHA256).Hash }
                }
            } -Fatal)
            if (-not $integre -and -not @($paquet | Where-Object { $_.Chemin -match '\.inf$' })) { throw 'Le package exporte ne contient aucun fichier INF.' }

            $os   = Invoke-Etape 'Lecture de la version de Windows' { Get-CimInstance Win32_OperatingSystem } -Fatal
            $hote = Get-Val $port 'PrinterHostAddress'
            $reference = [ordered]@{
                Format      = 2
                Cree        = (Get-Date).ToString('s')
                Machine     = $env:COMPUTERNAME
                Windows     = [ordered]@{ Version = $os.Version; Build = $os.BuildNumber; Architecture = $env:PROCESSOR_ARCHITECTURE }
                File        = [ordered]@{ Nom = $file.Name; Pilote = $file.DriverName; Processeur = $file.PrintProcessor; Donnees = $file.Datatype }
                Pilote      = [ordered]@{
                    Nom = $pilote.Name; Type = $pilote.MajorVersion; Version = (Format-Version $pilote.DriverVersion)
                    Fabricant = $pilote.Manufacturer; Package = $(if ($pkg) { $pkg.Driver }); InfOrigine = (Split-Path $pilote.InfPath -Leaf)
                    Integre = [bool]$integre
                }
                Port        = [ordered]@{ Nom = $port.Name; Description = $port.Description; Hote = $hote }
                PrintTicket = if ($cfg) { $cfg.PrintTicketXML } else { $null }
                Instantane  = $instantane
                FichiersPilote    = @(Get-EmpreinteFichiers (Get-FichiersPilote $pilote))
                ComposantsWindows = @(Get-EmpreinteComposantsWindows)
                Paquet      = $paquet
            }
            $absents = @($reference.FichiersPilote | Where-Object { -not $_.Sha256 })
            if ($absents) { Warn "Fichiers du pilote introuvables sur la reference : $($absents.Nom -join ', ')" }

            Invoke-Etape 'Ecriture de reference.json' {
                $reference | ConvertTo-Json -Depth 8 | Set-Content -Path (Join-Path $travail 'reference.json') -Encoding UTF8
            } -Fatal

            $destination = if ($Dossier) { $Dossier } else { [Environment]::GetFolderPath('Desktop') }
            $zip = Join-Path $destination ("reference-imprimante-{0}-{1:yyyyMMdd-HHmm}.zip" -f $env:COMPUTERNAME, (Get-Date))
            Invoke-Etape 'Creation du zip' { Compress-Archive -Path (Join-Path $travail '*') -DestinationPath $zip -Force } -Fatal `
                -Conseil 'espace disque insuffisant ou dossier en lecture seule (-Dossier pour en choisir un autre)'

            Titre 'Resume de la reference'
            $w = $instantane.Wmi
            Info "File       : $($file.Name) - processeur $($file.PrintProcessor) / $($file.Datatype) - rendu $(Get-Val $instantane.File 'RenderingMode')"
            Info "Spouleur   : direct=$(Get-Val $w 'Direct') file=$(Get-Val $w 'Queued') rawOnly=$(Get-Val $w 'RawOnly') bidi=$(Get-Val $w 'EnableBIDI') attributs=$(Get-Val $w 'Attributes')"
            Info "Port       : $($port.Name) - $($port.Description) - hote $hote - protocole $(Get-Val $instantane.Port 'Protocol') - numero $(Get-Val $instantane.Port 'PortNumber') - SNMP $(Get-Val $instantane.Port 'SNMPEnabled')"
            Info "Pilote     : $($pilote.Name) $($reference.Pilote.Version) (v$($pilote.MajorVersion)) - $($reference.FichiersPilote.Count) fichiers"
            Info "Peripherique : $(@($instantane.ProprietesPeripherique.Keys).Count) proprietes - registre : $(($instantane.Registre.Values | ForEach-Object { $_.Count } | Measure-Object -Sum).Sum) valeurs"
            Ok "Reference exportee : $zip ($([math]::Round((Get-Item $zip).Length / 1MB, 1)) Mo)"
            Info 'Copie ce zip sur le PC en panne (cle USB, lien de partage) puis : .\Depannage-HP-8120e.ps1 -Importer <zip>'
        } finally {
            Remove-Item $travail -Recurse -Force -ErrorAction SilentlyContinue
        }
        Show-Synthese 'Export termine.'
    }

    # --- I. IMPORT DE LA REFERENCE (PC en panne) -----------------------------------
    if ($Mode -eq 'Import') {
        $travail = Join-Path $env:TEMP ("import-imprimante-{0:yyyyMMddHHmmss}" -f (Get-Date))
        try {
            Titre 'Lecture du paquet de reference'
            Invoke-Etape 'Decompression du zip' { Expand-Archive -Path $Importer -DestinationPath $travail -Force } -Fatal -Conseil 'zip incomplet ? Recopie-le'
            $ref = Invoke-Etape 'Lecture de reference.json' { Get-Content (Join-Path $travail 'reference.json') -Raw -Encoding UTF8 | ConvertFrom-Json } -Fatal `
                -Conseil 'ce zip a-t-il ete produit par -Exporter ?'
            if ($ref.Format -ne 2) { throw "Format de reference $($ref.Format) non supporte : refais l'export avec cette version du script." }
            Info "Reference : $($ref.Machine) du $($ref.Cree) - Windows $($ref.Windows.Version) build $($ref.Windows.Build)"
            Info "Pilote    : $($ref.Pilote.Nom) $($ref.Pilote.Version) (v$($ref.Pilote.Type)) - file '$($ref.File.Nom)' - port $($ref.Port.Description)"

            $alteres = @(Test-IntegritePaquet $travail $ref.Paquet)
            if ($alteres) { throw "Paquet altere pendant la copie ($($alteres.Count) fichier(s), ex. $($alteres[0])) : recopie le zip." }
            Ok "Integrite du paquet verifiee ($(@($ref.Paquet).Count) fichiers)."

            $os = Invoke-Etape 'Lecture de la version de Windows' { Get-CimInstance Win32_OperatingSystem } -Fatal
            if ($env:PROCESSOR_ARCHITECTURE -ne $ref.Windows.Architecture) { throw "Architecture differente ($env:PROCESSOR_ARCHITECTURE ici, $($ref.Windows.Architecture) sur la reference) : pilote incompatible." }
            if ($os.BuildNumber -ne $ref.Windows.Build) { Info "Build Windows different (ici $($os.BuildNumber), reference $($ref.Windows.Build)) : des versions differentes de composants Windows sont normales." }
            if (-not (Test-Spouleur) -and -not (Start-SpouleurGaranti)) { throw 'Spouleur impossible a demarrer.' }

            # ===== 1. Comparaison (aucune modification) =====
            Show-Comparaison 'Composants Windows d impression' (Compare-Empreintes $ref.ComposantsWindows (Get-EmpreinteComposantsWindows))
            $corrompusWin = @(Compare-Empreintes $ref.ComposantsWindows (Get-EmpreinteComposantsWindows) | Where-Object Etat -eq 'CORROMPU_PROBABLE')
            if ($corrompusWin) { Warn "Composant(s) Windows corrompu(s) : $($corrompusWin.Nom -join ', ') -> -ReparerWindows est prioritaire, le pilote seul ne suffira pas." }

            $piloteLocal = Invoke-Etape "Lecture du pilote local '$($ref.Pilote.Nom)'" { Get-PrinterDriver -Name $ref.Pilote.Nom -ErrorAction SilentlyContinue }
            $avant = @()
            if ($piloteLocal) {
                $avant = @(Compare-Empreintes $ref.FichiersPilote (Get-EmpreinteFichiers (Get-FichiersPilote $piloteLocal)))
                Show-Comparaison 'Fichiers du pilote' $avant
                if (-not @($avant | Where-Object Etat -ne 'IDENTIQUE')) {
                    Ok "Fichiers du pilote identiques a la reference : la panne n'est PAS dans les fichiers du pilote (voir composants Windows et configuration ci-dessous)."
                }
            } else { Info "Pilote '$($ref.Pilote.Nom)' absent de ce PC." }

            $filesExistantes = @(Get-FilesCibles -Fatal)
            if ($filesExistantes) {
                Info "File locale comparee : '$($filesExistantes[0].Name)'"
                Compare-InstantaneComplet $ref.Instantane (Get-InstantaneComplet $filesExistantes[0])
            }

            if ($filesExistantes -or ($piloteLocal -and @($avant | Where-Object Etat -ne 'IDENTIQUE'))) {
                Warn "Une file ou un pilote '$Filtre' existe deja ici : Windows ne remplace pas un pilote installe et une file existante garderait ses reglages. Lance -Nettoyer, redemarre, puis relance -Importer pour appliquer la reference."
                Show-Synthese 'Comparaison terminee, rien n a ete modifie.'
                return
            }
            if (-not (Confirmer 'Appliquer la configuration de reference sur ce PC ?')) { Show-Synthese 'Comparaison terminee, rien n a ete modifie.'; return }

            # ===== 2. Application =====
            Titre 'Pilote de reference'
            $piloteIntegre = [bool](Get-Val $ref.Pilote 'Integre')
            $dossierPaquetPilote = Join-Path $travail 'pilote'
            if ($piloteIntegre) {
                Info "Pilote integre a Windows ($($ref.Pilote.InfOrigine)) : installation par son nom, sans package."
            } elseif (Test-Path $dossierPaquetPilote) {
                foreach ($inf in Get-ChildItem $dossierPaquetPilote -Filter *.inf -Recurse) {
                    [void](Invoke-Natif "Ajout du package $($inf.Name) au magasin" 'pnputil.exe' @('/add-driver', $inf.FullName) -CodesOk 0, 3010 -Fatal `
                        -Conseil 'package non signe ou refuse par la politique de securite')
                }
            } else { throw 'Le paquet de reference ne contient pas le pilote (dossier pilote absent) : refais l export.' }
            if (-not $piloteLocal) {
                Invoke-Etape "Installation du pilote '$($ref.Pilote.Nom)'" { Add-PrinterDriver -Name $ref.Pilote.Nom } -Fatal `
                    -Conseil $(if ($piloteIntegre) { 'pilote integre absent de cette version de Windows' } else { 'le nom du pilote ne correspond a aucun modele du package' })
            }
            Ok "Pilote installe : $($ref.Pilote.Nom)"

            Titre 'Port'
            $refPort = $ref.Instantane.Port
            $hoteRef = $ref.Port.Hote
            if (-not $NomHote -and $hoteRef -and -not (Test-AdresseIPv4 $hoteRef)) {
                Info "La reference pointe vers le nom '$hoteRef' : meme nom utilise ici."
                $NomHote = $hoteRef
            }
            $ipImp = if ($IP) { $IP } elseif ($NomHote) { Resolve-IPImprimante } elseif ($hoteRef) { $hoteRef } else { Resolve-IPImprimante }
            if (-not $ipImp) { throw "IP de l'imprimante inconnue -> relance avec -IP x.x.x.x ou -NomHote." }
            if (-not (Test-IdentiteIP $ipImp) -and -not (Confirmer "Continuer avec $ipImp ?")) { Info 'Annule : pilote installe, aucune file creee.'; return }
            $ciblePort = Resolve-CiblePort $ipImp
            $nomPort = Get-NomPort $ciblePort
            if ($ref.Port.Description -match 'WSD') {
                Warn "La reference utilise un port WSD : remplace VOLONTAIREMENT par un port TCP/IP standard. WSD est concu pour suivre l'imprimante si son IP change, mais il est souvent instable (jobs perdus, imprimante hors ligne). Fixe plutot l'IP par une reservation DHCP sur la box."
                $nomPort = New-PortTCP $ciblePort
            } elseif (-not (Invoke-Etape "Lecture du port $nomPort" { Get-PrinterPort -Name $nomPort -ErrorAction SilentlyContinue })) {
                $proto = Get-Val $refPort 'Protocol'
                $paramsPort = @{ Name = $nomPort }
                if ("$proto" -match '^(2|LPR)$') {
                    $paramsPort.LprHostAddress = $ciblePort
                    $paramsPort.LprQueueName   = Get-Val $refPort 'LprQueueName'
                    if ((Get-Val $refPort 'LprByteCounting') -eq 'True') { $paramsPort.LprByteCounting = $true }
                } else {
                    $paramsPort.PrinterHostAddress = $ciblePort
                    $num = Get-Val $refPort 'PortNumber'
                    $paramsPort.PortNumber = if ($num) { [int]$num } else { 9100 }
                }
                if ((Get-Val $refPort 'SNMPEnabled') -eq 'True') {
                    $paramsPort.SNMP = if (Get-Val $refPort 'SNMPIndex') { [int](Get-Val $refPort 'SNMPIndex') } else { 1 }
                    $paramsPort.SNMPCommunity = if (Get-Val $refPort 'SNMPCommunity') { Get-Val $refPort 'SNMPCommunity' } else { 'public' }
                }
                Invoke-Etape "Creation du port $nomPort (copie de '$($ref.Port.Nom)')" { Add-PrinterPort @args } -Fatal -Conseil 'verifie l adresse IP'
                Ok "Port $nomPort cree a l'identique de la reference ($(($paramsPort.Keys | Where-Object { $_ -ne 'Name' } | ForEach-Object { "$_=$($paramsPort[$_])" }) -join ', '))."
            }

            Titre 'File'
            $nomFile = $ref.File.Nom
            Invoke-Etape "Creation de la file '$nomFile'" { Add-Printer -Name $nomFile -DriverName $ref.Pilote.Nom -PortName $nomPort } -Fatal `
                -Conseil 'une file du meme nom existe-t-elle deja ?'
            Ok "File creee : $nomFile sur $nomPort"

            # Reglages de la file (Set-Printer), un par un pour isoler un echec.
            $refFile = $ref.Instantane.File
            $reglages = [ordered]@{
                PrintProcessor = 'PrintProcessor'; Datatype = 'Datatype'; RenderingMode = 'RenderingMode'; KeepPrintedJobs = 'KeepPrintedJobs'
                Priority = 'Priority'; DefaultJobPriority = 'DefaultJobPriority'; StartTime = 'StartTime'; UntilTime = 'UntilTime'
                Location = 'Location'; Comment = 'Comment'; SeparatorPageFile = 'SeparatorPageFile'; WorkflowPolicy = 'WorkflowPolicy'
                DisableBranchOfficeLogging = 'DisableBranchOfficeLogging'
            }
            foreach ($param in $reglages.Keys) {
                $v = Get-Val $refFile $reglages[$param]
                if ($null -eq $v -or "$v" -eq '') { continue }
                if ($v -in 'True', 'False') { $v = ($v -eq 'True') }
                $okR = Invoke-Etape "Reglage $param = $v" { $h = @{ Name = $nomFile }; $h[$param] = $v; Set-Printer @h; $true } -Defaut $false
                if ($okR) { Info "  $param = $v" }
            }
            foreach ($securite in 'Shared', 'Published', 'PermissionSDDL') {
                if ((Get-Val $refFile $securite) -and (Get-Val $refFile $securite) -ne 'False') { Info "  $securite non copie volontairement (partage et droits : a decider sur ce PC)." }
            }

            # Options du spouleur (onglet Avance) : proprietes WMI en lecture/ecriture.
            $refWmi = $ref.Instantane.Wmi
            $wmi = Invoke-Etape "Lecture WMI de '$nomFile'" { Get-CimInstance Win32_Printer | Where-Object Name -eq $nomFile }
            if ($wmi) {
                foreach ($opt in 'Queued', 'Direct', 'DoCompleteFirst', 'EnableDevQueryPrint', 'KeepPrintedJobs', 'EnableBIDI', 'RawOnly', 'WorkOffline') {
                    $v = Get-Val $refWmi $opt
                    if ($v -notin 'True', 'False') { continue }
                    $b = ($v -eq 'True')
                    if ([bool](Get-Val $wmi $opt) -eq $b) { continue }
                    $okO = Invoke-Etape "Option spouleur $opt = $b" { Set-CimInstance -InputObject $wmi -Property @{ $opt = $b }; $true } -Defaut $false
                    if ($okO) { Info "  $opt = $b" }
                }
            }

            if ($ref.PrintTicket) {
                $okPt = Invoke-Etape 'Preferences d impression (PrintTicket)' { Set-PrintConfiguration -PrinterName $nomFile -PrintTicketXml $ref.PrintTicket; $true } `
                    -Conseil 'preferences par defaut conservees, sans impact sur le probleme' -Defaut $false
                if ($okPt) { Ok 'Preferences d impression copiees.' }
            }

            # Proprietes du peripherique (options installees, etc.) : beaucoup sont en lecture seule, echecs regroupes.
            $refDev = $ref.Instantane.ProprietesPeripherique
            $locDev = @(Invoke-Etape 'Lecture des proprietes du peripherique' { Get-PrinterProperty -PrinterName $nomFile } -Defaut @())
            $appliquees = 0; $refusees = @()
            foreach ($lp in $locDev) {
                $v = Get-Val $refDev $lp.PropertyName
                if ($null -eq $v -or "$v" -eq (ConvertTo-ValeurTexte $lp.Value)) { continue }
                try { Set-PrinterProperty -PrinterName $nomFile -PropertyName $lp.PropertyName -Value $v; $appliquees++ }
                catch { $refusees += $lp.PropertyName }
            }
            Info "Proprietes du peripherique : $appliquees appliquee(s)$(if ($refusees) { ", $($refusees.Count) refusee(s) (lecture seule) : $($refusees -join ', ')" })."
            if ($ciblePort -eq $ipImp) { Info "Fixe l'IP $ipImp sur la box (reservation DHCP), ou utilise -NomHote." }

            # ===== 3. Verification =====
            $fileCreee = Invoke-Etape "Relecture de la file '$nomFile'" { Get-Printer -Name $nomFile }
            if ($fileCreee) { Compare-InstantaneComplet $ref.Instantane (Get-InstantaneComplet $fileCreee) }
            $piloteApres = Invoke-Etape 'Relecture du pilote installe' { Get-PrinterDriver -Name $ref.Pilote.Nom }
            if ($piloteApres) { Show-Comparaison 'Fichiers du pilote apres installation' (Compare-Empreintes $ref.FichiersPilote (Get-EmpreinteFichiers (Get-FichiersPilote $piloteApres))) }

            Test-Impression $nomFile
            Show-Synthese 'Configuration de reference appliquee, page de test partie.'
        } finally {
            Remove-Item $travail -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # --- R. REPARATION WINDOWS ---------------------------------------------------
    if ($Mode -eq 'Reparation') {
        Titre 'Reparation de l image Windows (DISM, 10-20 min)'
        Info 'DISM recupere les fichiers sains via Windows Update : Internet requis.'
        [void](Invoke-Natif 'DISM RestoreHealth' 'DISM.exe' @('/Online', '/Cleanup-Image', '/RestoreHealth') `
            -Conseil 'voir C:\Windows\Logs\DISM\dism.log ; sans Internet, DISM ne peut pas reparer')
        Titre 'Verification des fichiers systeme (SFC, 5-15 min)'
        # Code SFC peu fiable selon les versions : on le signale, le detail est dans CBS.log.
        $sortieSfc = Invoke-Natif 'SFC /scannow' 'sfc.exe' @('/scannow') -CodesOk 0, 1 `
            -Conseil 'detail dans C:\Windows\Logs\CBS\CBS.log'
        ($sortieSfc -join ' ') -replace "`0", '' -split '\s{2,}' | Where-Object { $_ -match 'Windows|Protection|fichier|file' } |
            Select-Object -Last 3 | ForEach-Object { Info $_ }
        Show-Synthese 'Reparation terminee sans erreur.'
        Info 'REDEMARRE le PC, puis refais : -Nettoyer, redemarrage, -Installer.'
    }

    }
    catch {
        # Erreur fatale : message clair (Invoke-Etape) ou imprevue (avec la ligne en cause).
        $codeSortie = 1
        $msg = $_.Exception.Message
        Write-Host "`nARRET : $msg" -ForegroundColor Red
        # Un throw "message" du script a pour identifiant le message lui-meme : seule une erreur
        # venant d'une commande (donc imprevue) merite la ligne en cause.
        $voulue = ($msg -match ' : echec') -or ($_.FullyQualifiedErrorId -eq $msg)
        if (-not $voulue -and $_.InvocationInfo -and $_.InvocationInfo.ScriptLineNumber) {
            Write-Host "  (erreur imprevue ligne $($_.InvocationInfo.ScriptLineNumber) : $($_.InvocationInfo.Line.Trim()))" -ForegroundColor Red
        }
    }
    finally {
        # Filet de securite : ne jamais laisser le spouleur arrete par le script.
        if ($script:SpouleurArretParScript) { [void](Start-SpouleurGaranti) }
        if ($codeSortie -eq 0 -and $script:Alertes.Count) { $codeSortie = 2 }
        if ($rapport) { Stop-Transcript | Out-Null; Write-Host "`nRapport : $rapport" -ForegroundColor Cyan }
    }
    exit $codeSortie
}

Invoke-Programme -Mode $PSCmdlet.ParameterSetName
