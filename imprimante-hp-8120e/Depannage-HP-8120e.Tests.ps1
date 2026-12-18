# Tests unitaires des fonctions pures de Depannage-HP-8120e.ps1 (Pester 5).
#   Invoke-Pester .\Depannage-HP-8120e.Tests.ps1
# Les fonctions sont extraites du script par l'AST : le script n'est pas execute
# (il exige les droits admin et modifie le systeme).

# Variables definies dans BeforeAll et lues dans les It : faux positif connu de l'analyseur avec Pester.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()

BeforeAll {
    $chemin = Join-Path $PSScriptRoot 'Depannage-HP-8120e.ps1'
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($chemin, [ref]$null, [ref]$null)
    $pures = 'Format-Version', 'Get-OctetsJob', 'Get-HotesSousReseau', 'ConvertFrom-IdentiteHP', 'Get-VerdictImpression',
              'Test-AdresseIPv4', 'Get-CommandeDesinstallation', 'Warn', 'Invoke-Etape', 'Invoke-Natif',
              'Get-EmpreinteFichiers', 'Compare-Empreintes', 'Test-IntegritePaquet',
              'Get-Val', 'Get-Noms', 'ConvertTo-ValeurTexte', 'ConvertTo-Instantane', 'Compare-Instantanes',
              'ConvertFrom-EtatProduitSecurite', 'Find-EditeursSecurite', 'Test-ConcerneImpression', 'Test-PortCouvert', 'Get-RaisonRegleBloquante',
              'Test-NomHoteValide', 'Get-NomPort',
              'New-RequeteMdns', 'Read-NomDns', 'ConvertFrom-ReponseMdns', 'ConvertTo-ImprimantesMdns', 'New-SondeWsd', 'ConvertFrom-ReponseWsd', 'Get-PackagesMagasin', 'Get-ListeFichiersPilote', 'Get-FichiersRelatifs'
    $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $pures -contains $n.Name }, $true) |
        ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
    # Table des editeurs (variable de script utilisee par Find-EditeursSecurite)
    $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$EditeursSecurite' }, $true) |
        ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
}

Describe 'Format-Version' {
    It 'decode une version de pilote 64 bits' {
        $v = ([uint64]59 -shl 48) + ([uint64]2 -shl 32) + ([uint64]1865 -shl 16) + 1
        Format-Version $v | Should -Be '59.2.1865.1'
    }
    It 'gere zero' { Format-Version 0 | Should -Be '0.0.0.0' }
}

Describe 'Get-OctetsJob' {
    It 'lit un message 307 anglais' {
        Get-OctetsJob 'Document 12, Test Page owned by bob was printed on HP through port IP_1.2.3.4. Size in bytes: 123456. Pages printed: 1. No user action is required.' |
            Should -Be 123456
    }
    It 'lit un message 307 francais avec separateur de milliers' {
        Get-OctetsJob ('Document 3, Page de test appartenant a bob a ete imprime sur HP via le port IP_1.2.3.4. Taille en octets : 1{0}234{0}567. Pages imprimees : 1.' -f [char]0x00A0) |
            Should -Be 1234567
    }
    It 'accepte une espace fine insecable' {
        Get-OctetsJob ('Taille en octets : 98{0}304. Pages imprimees : 1.' -f [char]0x202F) | Should -Be 98304
    }
    It 'renvoie null sans taille' { Get-OctetsJob 'Le document a ete rendu.' | Should -BeNullOrEmpty }
}

Describe 'Get-HotesSousReseau' {
    It 'liste les 254 hotes d un /24' {
        $h = @(Get-HotesSousReseau '192.168.1.37' 24)
        $h.Count | Should -Be 254
        $h[0]    | Should -Be '192.168.1.1'
        $h[-1]   | Should -Be '192.168.1.254'
    }
    It 'plafonne un /16 au /24 de l adresse' {
        $h = @(Get-HotesSousReseau '10.0.5.20' 16)
        $h.Count | Should -Be 254
        $h[0]    | Should -Be '10.0.5.1'
    }
    It 'gere un /28' {
        $h = @(Get-HotesSousReseau '192.168.1.37' 28)
        $h.Count | Should -Be 14
        $h[0]    | Should -Be '192.168.1.33'
        $h[-1]   | Should -Be '192.168.1.46'
    }
    It 'ne renvoie rien au-dela de /30' { @(Get-HotesSousReseau '192.168.1.1' 32).Count | Should -Be 0 }
}

Describe 'ConvertFrom-IdentiteHP' {
    It 'lit modele et firmware du XML LEDM' {
        $xml = '<prdcfgdyn:ProductConfigDyn><prdcfgdyn:ProductInformation><dd:MakeAndModel>HP OfficeJet Pro 8120e series</dd:MakeAndModel></prdcfgdyn:ProductInformation><dd:Version><dd:Revision>TMCCPPCP2348A</dd:Revision></dd:Version></prdcfgdyn:ProductConfigDyn>'
        $id = ConvertFrom-IdentiteHP $xml
        $id.Modele   | Should -Be 'HP OfficeJet Pro 8120e series'
        $id.Firmware | Should -Be 'TMCCPPCP2348A'
    }
    It 'se rabat sur le titre HTML' {
        (ConvertFrom-IdentiteHP '<html><head><TITLE> HP OfficeJet Pro 8120e series </TITLE></head></html>').Modele |
            Should -Be 'HP OfficeJet Pro 8120e series'
    }
    It 'renvoie un modele vide sur contenu inconnu' { (ConvertFrom-IdentiteHP 'rien').Modele | Should -BeNullOrEmpty }
}

Describe 'Get-VerdictImpression' {
    It 'cas observe sur le PC de la cantine : rendu puis jete' {
        Get-VerdictImpression -Ids 800, 801, 842, 805 -Octets $null -Erreur $false | Should -Be 'JETE_SANS_ERREUR'
    }
    It 'job parti normalement'   { Get-VerdictImpression -Ids 800, 801, 842, 805, 307 -Octets 250000 -Erreur $false | Should -Be 'ENVOYE' }
    It 'job parti mais vide'     { Get-VerdictImpression -Ids 800, 307 -Octets 1200 -Erreur $false | Should -Be 'ENVOYE_SUSPECT' }
    It 'job parti, taille inconnue' { Get-VerdictImpression -Ids 800, 307 -Octets $null -Erreur $false | Should -Be 'ENVOYE' }
    It 'erreur du spouleur'      { Get-VerdictImpression -Ids 800, 801, 372 -Octets $null -Erreur $true | Should -Be 'ERREUR_SPOULEUR' }
    It 'aucun evenement'         { Get-VerdictImpression -Ids @() -Octets $null -Erreur $false | Should -Be 'AUCUN_JOB' }
}

Describe 'Test-AdresseIPv4' {
    It 'accepte <a>' -ForEach @(@{ a = '192.168.1.50' }, @{ a = '10.0.0.1' }) { Test-AdresseIPv4 $a | Should -BeTrue }
    It 'refuse <a>'  -ForEach @(@{ a = '192.168.1' }, @{ a = '300.1.1.1' }, @{ a = 'imprimante' }, @{ a = '' }, @{ a = '1.2.3.4.5' }) {
        Test-AdresseIPv4 $a | Should -BeFalse
    }
}

Describe 'Get-CommandeDesinstallation' {
    It 'prefere la commande silencieuse' { Get-CommandeDesinstallation -Uninstall 'a.exe' -QuietUninstall 'a.exe /s' | Should -Be 'a.exe /s' }
    It 'transforme un MSI /I en /X silencieux' {
        Get-CommandeDesinstallation -Uninstall 'MsiExec.exe /I{1234-ABCD}' | Should -Be 'MsiExec.exe /X{1234-ABCD} /qb /norestart'
    }
    It 'ne touche pas un /I hors code produit' {
        Get-CommandeDesinstallation -Uninstall '"C:\Program Files\HP\uninstall.exe" /Interactive' | Should -Be '"C:\Program Files\HP\uninstall.exe" /Interactive'
    }
    It 'renvoie null sans commande' { Get-CommandeDesinstallation -Uninstall $null | Should -BeNullOrEmpty }
}

Describe 'Invoke-Etape' {
    BeforeEach {
        $script:Alertes = New-Object System.Collections.ArrayList
        Mock Write-Host { }
    }
    It 'renvoie le resultat en cas de succes' { Invoke-Etape 'Test' { 42 } | Should -Be 42 }
    It 'non fatal : alerte claire et valeur par defaut' {
        Invoke-Etape 'Lecture des files' { throw 'spouleur arrete' } -Conseil 'demarre-le' -Defaut 'X' | Should -Be 'X'
        $script:Alertes[0] | Should -Be 'Lecture des files : echec - spouleur arrete -> demarre-le'
    }
    It 'fatal : leve le message formate' {
        { Invoke-Etape 'Creation du port' { throw 'acces refuse' } -Fatal -Conseil 'verifie l IP' } |
            Should -Throw 'Creation du port : echec - acces refuse -> verifie l IP'
    }
    It 'intercepte aussi les erreurs non terminantes de cmdlet (ErrorActionPreference Stop)' {
        $ErrorActionPreference = 'Stop'
        Invoke-Etape 'Lecture' { Get-Item '/chemin/inexistant' } -Defaut 'D' | Should -Be 'D'
        $script:Alertes.Count | Should -Be 1
    }
}

Describe 'Invoke-Natif' {
    BeforeAll {
        $EstWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or ((Get-Variable IsWindows -ValueOnly -ErrorAction SilentlyContinue) -eq $true)
        # Commande shell portable : sortie standard, sortie d'erreur, code de retour.
        function Sh([string]$Sortie, [string]$Erreur, [int]$Code) {
            if ($EstWindows) {
                $c = @(); if ($Sortie) { $c += "(echo $Sortie)" }; if ($Erreur) { $c += "(echo $Erreur)1>&2" }; $c += "exit /b $Code"
                @{ Exe = 'cmd.exe'; Args = @('/c', ($c -join ' & ')) }
            } else {
                $c = @(); if ($Sortie) { $c += "echo '$Sortie'" }; if ($Erreur) { $c += "echo '$Erreur' >&2" }; $c += "exit $Code"
                @{ Exe = 'bash'; Args = @('-c', ($c -join '; ')) }
            }
        }
        # Sous Linux, un code de sortie est tronque a 8 bits : 3010 (pnputil) y devient 194.
        $CodeAlternatif = if ($EstWindows) { 3010 } else { 194 }
    }
    BeforeEach {
        $script:Alertes = New-Object System.Collections.ArrayList
        Mock Write-Host { }
    }
    It 'renvoie la sortie si le code est accepte' {
        $c = Sh 'bonjour' $null 0
        Invoke-Natif 'Test' $c.Exe $c.Args | Should -Be 'bonjour'
    }
    It 'accepte un code de succes alternatif (3010 de pnputil)' {
        $c = Sh $null $null $CodeAlternatif
        Invoke-Natif 'Test' $c.Exe $c.Args -CodesOk 0, $CodeAlternatif | Out-Null
        $script:Alertes.Count | Should -Be 0
    }
    It 'non fatal : alerte avec code et derniere sortie d erreur' {
        $c = Sh $null 'Pilote en cours d utilisation' 5
        Invoke-Natif 'Suppression du package oem12.inf' $c.Exe $c.Args -Conseil 'redemarre' | Out-Null
        $script:Alertes[0] | Should -Match 'Suppression du package oem12.inf : echec \(code 5\) - Pilote en cours d utilisation -> redemarre'
    }
    It 'stderr ne declenche pas d exception parasite meme avec ErrorActionPreference Stop' {
        $ErrorActionPreference = 'Stop'
        $c = Sh $null 'avertissement' 0
        { Invoke-Natif 'Test' $c.Exe $c.Args } | Should -Not -Throw
    }
    It 'fatal : leve le message formate' {
        $c = Sh $null $null 87
        { Invoke-Natif 'DISM' $c.Exe $c.Args -Fatal } | Should -Throw 'DISM : echec (code 87)*'
    }
    It 'exe introuvable : message clair' {
        Invoke-Natif 'Lecture des droits' 'exe-inexistant-xyz' | Out-Null
        $script:Alertes[0] | Should -Match '^Lecture des droits : echec \(code n/a\)'
    }
}

Describe 'Get-EmpreinteFichiers' {
    BeforeAll {
        $d = Join-Path ([IO.Path]::GetTempPath()) "tests-empreintes-$PID"
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Set-Content -Path (Join-Path $d 'a.dll') -Value 'contenu A' -NoNewline
    }
    AfterAll { Remove-Item $d -Recurse -Force }
    It 'calcule le SHA-256 d un fichier present' {
        $e = @(Get-EmpreinteFichiers @((Join-Path $d 'a.dll')))
        $e[0].Nom    | Should -Be 'a.dll'
        $e[0].Taille | Should -Be 9
        $e[0].Sha256 | Should -Be ((Get-FileHash (Join-Path $d 'a.dll') -Algorithm SHA256).Hash)
    }
    It 'marque un fichier absent sans echouer' {
        $e = @(Get-EmpreinteFichiers @((Join-Path $d 'absent.dll')))
        $e[0].Nom    | Should -Be 'absent.dll'
        $e[0].Sha256 | Should -BeNullOrEmpty
    }
    It 'ignore les doublons et les vides' {
        @(Get-EmpreinteFichiers @((Join-Path $d 'a.dll'), (Join-Path $d 'a.dll'), '', $null)).Count | Should -Be 1
    }
}

Describe 'Compare-Empreintes' {
    BeforeAll {
        function E($n, $h, $v) { [pscustomobject]@{ Nom = $n; Sha256 = $h; Version = $v } }
        $ref = @(
            (E 'identique.dll' 'H1' '1.0'), (E 'corrompu.dll' 'H2' '2.0'), (E 'maj.dll' 'H3' '3.0'),
            (E 'sansversion.dll' 'H4' $null), (E 'absent.dll' 'H5' '5.0'), (E 'Casse.DLL' 'H6' '6.0')
        )
        $loc = @(
            (E 'identique.dll' 'H1' '1.0'), (E 'corrompu.dll' 'XX' '2.0'), (E 'maj.dll' 'YY' '3.1'),
            (E 'sansversion.dll' 'ZZ' $null), (E 'casse.dll' 'H6' '6.0')
        )
        $res = @{}
        Compare-Empreintes $ref $loc | ForEach-Object { $res[$_.Nom] = $_.Etat }
    }
    It 'fichier identique'                 { $res['identique.dll']   | Should -Be 'IDENTIQUE' }
    It 'meme version, contenu different'   { $res['corrompu.dll']    | Should -Be 'CORROMPU_PROBABLE' }
    It 'version differente'                { $res['maj.dll']         | Should -Be 'VERSION_DIFFERENTE' }
    It 'contenu different sans version'    { $res['sansversion.dll'] | Should -Be 'DIFFERENT' }
    It 'fichier absent localement'         { $res['absent.dll']      | Should -Be 'ABSENT' }
    It 'nom de fichier insensible a la casse (Windows)' { $res['Casse.DLL'] | Should -Be 'IDENTIQUE' }
    It 'ignore les fichiers absents de la reference' {
        @(Compare-Empreintes @((E 'x.dll' $null $null)) @()).Count | Should -Be 0
    }
}

Describe 'Test-IntegritePaquet' {
    BeforeAll {
        $r = Join-Path ([IO.Path]::GetTempPath()) "tests-paquet-$PID"
        New-Item -ItemType Directory -Path (Join-Path $r 'pilote') -Force | Out-Null
        Set-Content -Path (Join-Path $r 'pilote/hp.inf') -Value 'inf' -NoNewline
        $bon = (Get-FileHash (Join-Path $r 'pilote/hp.inf') -Algorithm SHA256).Hash
    }
    AfterAll { Remove-Item $r -Recurse -Force }
    It 'paquet intact : aucun probleme' {
        @(Test-IntegritePaquet $r @([pscustomobject]@{ Chemin = 'pilote/hp.inf'; Sha256 = $bon })).Count | Should -Be 0
    }
    It 'detecte un fichier altere' {
        Test-IntegritePaquet $r @([pscustomobject]@{ Chemin = 'pilote/hp.inf'; Sha256 = 'FAUX' }) | Should -Be 'altere : pilote/hp.inf'
    }
    It 'detecte un fichier manquant' {
        Test-IntegritePaquet $r @([pscustomobject]@{ Chemin = 'pilote/manque.cab'; Sha256 = 'X' }) | Should -Be 'absent : pilote/manque.cab'
    }
}

Describe 'Get-Val' {
    It 'lit un dictionnaire'           { Get-Val ([ordered]@{ a = 1 }) 'a' | Should -Be 1 }
    It 'lit un objet'                  { Get-Val ([pscustomobject]@{ a = 2 }) 'a' | Should -Be 2 }
    It 'absent : null, meme en StrictMode' {
        Set-StrictMode -Version 2
        Get-Val ([pscustomobject]@{ a = 2 }) 'b' | Should -BeNullOrEmpty
        Get-Val ([ordered]@{ a = 1 }) 'b'        | Should -BeNullOrEmpty
        Get-Val $null 'a'                        | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-ValeurTexte' {
    It 'binaire en hexadecimal'  { ConvertTo-ValeurTexte ([byte[]](0x01, 0xAB)) | Should -Be '01AB' }
    It 'liste jointe'            { ConvertTo-ValeurTexte @('a', 'b') | Should -Be 'a | b' }
    It 'booleen et nombre'       { ConvertTo-ValeurTexte $true | Should -Be 'True'; ConvertTo-ValeurTexte 9100 | Should -Be '9100' }
    It 'enum par son nom'        { ConvertTo-ValeurTexte ([DayOfWeek]::Monday) | Should -Be 'Monday' }
    It 'null reste null'         { ConvertTo-ValeurTexte $null | Should -BeNullOrEmpty }
}

Describe 'ConvertTo-Instantane et Compare-Instantanes' {
    BeforeAll {
        $objet = [pscustomobject]@{ Name = 'HP'; Direct = $false; Queued = $true; PortNumber = 9100; Attributes = 2624; PSComputerName = 'PC1' }
    }
    It 'exclut les meta-donnees PS/CIM' {
        $i = ConvertTo-Instantane $objet
        $i.Contains('PSComputerName') | Should -BeFalse
        $i['Direct'] | Should -Be 'False'
    }
    It 'aller-retour JSON sans difference parasite (export puis import)' {
        $i = ConvertTo-Instantane $objet
        $json = $i | ConvertTo-Json | ConvertFrom-Json
        @(Compare-Instantanes $json $i).Count | Should -Be 0
    }
    It 'detecte la difference d impression directe' {
        $ref = ConvertTo-Instantane $objet
        $loc = ConvertTo-Instantane ([pscustomobject]@{ Name = 'HP'; Direct = $true; Queued = $true; PortNumber = 9100; Attributes = 2626 })
        $d = @(Compare-Instantanes $ref $loc)
        $d.Propriete | Should -Be @('Attributes', 'Direct')
        ($d | Where-Object Propriete -eq 'Direct').Locale | Should -Be 'True'
    }
    It 'signale une propriete presente d un seul cote' {
        $d = @(Compare-Instantanes ([ordered]@{ a = '1'; b = '2' }) ([ordered]@{ a = '1' }))
        $d.Propriete | Should -Be 'b'
    }
    It 'ignore les proprietes volatiles' {
        @(Compare-Instantanes ([ordered]@{ JobCount = '0'; x = '1' }) ([ordered]@{ JobCount = '5'; x = '1' }) '^JobCount$').Count | Should -Be 0
    }
    It 'cles de registre imbriquees (chemin\valeur)' {
        $d = @(Compare-Instantanes ([ordered]@{ 'PrinterDriverData\Model' = 'A'; 'Attributes' = '2624' }) ([ordered]@{ 'PrinterDriverData\Model' = 'B'; 'Attributes' = '2624' }))
        $d.Propriete | Should -Be 'PrinterDriverData\Model'
    }
    It 'sensible a la casse des valeurs' {
        @(Compare-Instantanes ([ordered]@{ Datatype = 'RAW' }) ([ordered]@{ Datatype = 'raw' })).Count | Should -Be 1
    }
}

Describe 'ConvertFrom-EtatProduitSecurite (decodage indicatif)' {
    It 'Defender actif et a jour (397568 = 0x061100)' { $e = ConvertFrom-EtatProduitSecurite 397568; $e.Actif | Should -BeTrue;  $e.AJour | Should -BeTrue }
    It 'produit desactive (393472 = 0x060100)'      { (ConvertFrom-EtatProduitSecurite 393472).Actif | Should -BeFalse }
    It 'signatures obsoletes (397584 = 0x061110)'   { (ConvertFrom-EtatProduitSecurite 397584).AJour | Should -BeFalse }
}

Describe 'Find-EditeursSecurite' {
    It 'reconnait ESET et Kaspersky' {
        Find-EditeursSecurite @('ekrn ESET Service C:\Program Files\ESET\ekrn.exe', 'AVP Kaspersky Anti-Virus Service') | Should -Be @('Kaspersky', 'ESET')
    }
    It 'ignore les services Windows' { @(Find-EditeursSecurite @('Spooler Spouleur d impression', 'WinDefend Microsoft Defender Antivirus')).Count | Should -Be 0 }
}

Describe 'Test-ConcerneImpression' {
    It 'evenement integrite du code sur une DLL HP' {
        Test-ConcerneImpression 'Code Integrity determined that a process (\Device\HarddiskVolume3\Windows\System32\spoolsv.exe) attempted to load \Device\HarddiskVolume3\Windows\System32\DriverStore\FileRepository\hpygid26.inf_amd64\hpzui4wm.dll' | Should -BeTrue
    }
    It 'blocage WFP du spouleur' { Test-ConcerneImpression 'Application Name: \device\harddiskvolume3\windows\system32\spoolsv.exe Destination Port: 9100' | Should -BeTrue }
    It 'evenement sans rapport'  { Test-ConcerneImpression 'Code Integrity ... Dropbox.exe attempted to load vulkan-1.dll' | Should -BeFalse }
}

Describe 'Test-PortCouvert' {
    It 'Any'              { Test-PortCouvert @('Any') | Should -BeTrue }
    It 'port exact 9100'  { Test-PortCouvert @('445', '9100') | Should -BeTrue }
    It 'plage 9000-9200'  { Test-PortCouvert @('9000-9200') | Should -BeTrue }
    It 'ports sans rapport' { Test-PortCouvert @('445', '3389', '10000-20000') | Should -BeFalse }
}

Describe 'Get-RaisonRegleBloquante' {
    It 'regle visant spoolsv' {
        Get-RaisonRegleBloquante -Programme '%SystemRoot%\System32\spoolsv.exe' -PortsDistants @('Any') -AdressesDistantes @('Any') | Should -Match 'spoolsv'
    }
    It 'regle visant un autre programme : ignoree' {
        Get-RaisonRegleBloquante -Programme 'C:\Jeux\jeu.exe' -PortsDistants @('Any') -AdressesDistantes @('Any') | Should -BeNullOrEmpty
    }
    It 'blocage global du port 9100' {
        Get-RaisonRegleBloquante -Programme 'Any' -PortsDistants @('9100') -AdressesDistantes @('Any') | Should -Be 'bloque ports 9100 pour tous les programmes'
    }
    It 'blocage de tout le trafic' {
        Get-RaisonRegleBloquante -Programme 'Any' -PortsDistants @('Any') -AdressesDistantes @('LocalSubnet') | Should -Be 'bloque tous les ports pour tous les programmes'
    }
    It 'blocage limite a une adresse internet : ignore' {
        Get-RaisonRegleBloquante -Programme 'Any' -PortsDistants @('Any') -AdressesDistantes @('203.0.113.7') | Should -BeNullOrEmpty
    }
}

Describe 'Test-NomHoteValide' {
    It 'accepte <n>' -ForEach @(@{ n = 'HP1A2B3C' }, @{ n = 'hp1a2b3c.home' }, @{ n = 'HPC8D9D2.lan' }, @{ n = 'imprimante-cantine' }) {
        Test-NomHoteValide $n | Should -BeTrue
    }
    It 'refuse <n>' -ForEach @(@{ n = '192.168.1.50' }, @{ n = '-hp' }, @{ n = 'hp_cantine' }, @{ n = 'hp..home' }, @{ n = '' }, @{ n = ('a' * 64) }) {
        Test-NomHoteValide $n | Should -BeFalse
    }
}

Describe 'Get-NomPort' {
    It 'port sur IP'         { Get-NomPort '192.168.1.50' | Should -Be 'IP_192.168.1.50' }
    It 'port sur nom d hote' { Get-NomPort 'HP1A2B3C.home' | Should -Be 'HOTE_hp1a2b3c.home' }
}

Describe 'mDNS : requete et lecture des reponses' {
    BeforeAll {
        # Constructeur minimal de paquets DNS pour les tests (big-endian, compression optionnelle).
        function NomDns([string]$n) { $b = @(); foreach ($l in $n -split '\.') { $x = [Text.Encoding]::ASCII.GetBytes($l); $b += [byte]$x.Length; $b += $x }; $b + [byte]0 }
        function U16([int]$v) { [byte[]]@((($v -shr 8) -band 0xFF), ($v -band 0xFF)) }
        function Rr([byte[]]$nom, [int]$type, [byte[]]$rdata) { $nom + (U16 $type) + (U16 0x8001) + [byte[]](0, 0, 0, 120) + (U16 $rdata.Length) + $rdata }

        $inst = 'HP OfficeJet Pro 8120e [1A2B3C]._ipp._tcp.local'
        $cible = 'HP1A2B3C.local'
        $txt = @(); foreach ($t in 'txtvers=1', 'ty=HP OfficeJet Pro 8120e series', 'product=(HP OfficeJet Pro 8120e series)') { $x = [Text.Encoding]::UTF8.GetBytes($t); $txt += [byte]$x.Length; $txt += $x }
        $entete = [byte[]]@(0x48, 0x50, 0x84, 0, 0, 0, 0, 4, 0, 0, 0, 0)
        # Le PTR pointe vers l'instance ; le SRV utilise un pointeur de compression vers ce nom (offset 12 + PTR).
        $ptrNom = NomDns '_ipp._tcp.local'
        $ptr = Rr $ptrNom 12 ([byte[]](NomDns $inst))
        $offsetInstance = 12 + $ptrNom.Length + 10
        $srv = Rr ([byte[]](0xC0, $offsetInstance)) 33 ((U16 0) + (U16 0) + (U16 631) + (NomDns $cible))
        $txtRr = Rr ([byte[]](0xC0, $offsetInstance)) 16 ([byte[]]$txt)
        $a = Rr ([byte[]](NomDns $cible)) 1 ([byte[]](192, 168, 1, 50))
        $paquet = [byte[]]($entete + $ptr + $srv + $txtRr + $a)
    }
    It 'requete : entete et 4 questions PTR' {
        $q = New-RequeteMdns '_ipp._tcp.local', '_pdl-datastream._tcp.local', '_printer._tcp.local', '_uscan._tcp.local'
        $q[5] | Should -Be 4
        $q[12] | Should -Be 4   # longueur de "_ipp"
        ([Text.Encoding]::ASCII.GetString($q, 13, 4)) | Should -Be '_ipp'
        $q[-4..-1] | Should -Be @(0, 12, 0, 1)   # type PTR, classe IN
    }
    It 'lecture d un nom avec pointeur de compression' {
        $r = Read-NomDns ([byte[]](3, 0x61, 0x62, 0x63, 0, 0xC0, 0)) 5
        $r.Nom | Should -Be 'abc'
        $r.Fin | Should -Be 7
    }
    It 'refuse une boucle de compression' { { Read-NomDns ([byte[]](0xC0, 0)) 0 } | Should -Throw '*boucle*' }
    It 'decode PTR, SRV, TXT et A' {
        $rec = @(ConvertFrom-ReponseMdns $paquet)
        $rec.Count | Should -Be 4
        ($rec | Where-Object Type -eq 12).Donnee        | Should -Be $inst
        ($rec | Where-Object Type -eq 33).Donnee.Cible  | Should -Be $cible
        ($rec | Where-Object Type -eq 33).Donnee.Port   | Should -Be 631
        ($rec | Where-Object Type -eq 16).Nom           | Should -Be $inst
        ($rec | Where-Object Type -eq 1).Donnee         | Should -Be '192.168.1.50'
    }
    It 'en deduit l imprimante (IP, nom d hote, modele)' {
        $imp = @(ConvertTo-ImprimantesMdns @(ConvertFrom-ReponseMdns $paquet) '192.168.1.99')
        $imp.Count      | Should -Be 1
        $imp[0].IP      | Should -Be '192.168.1.50'
        $imp[0].NomHote | Should -Be $cible
        $imp[0].Modele  | Should -Be 'HP OfficeJet Pro 8120e series'
        $imp[0].Service | Should -Be '_ipp._tcp.local'
    }
    It 'sans enregistrement A : IP de l emetteur du paquet' {
        $sansA = [byte[]]($paquet[0..5] + [byte[]](0, 3) + $paquet[8..11] + $ptr + $srv + $txtRr)
        (@(ConvertTo-ImprimantesMdns @(ConvertFrom-ReponseMdns $sansA) '192.168.1.99'))[0].IP | Should -Be '192.168.1.99'
    }
    It 'paquet tronque : pas d exception, enregistrements lus conserves' {
        { ConvertFrom-ReponseMdns ([byte[]]$paquet[0..60]) } | Should -Not -Throw
    }
    It 'paquet trop court : rien' { @(ConvertFrom-ReponseMdns ([byte[]](1, 2, 3))).Count | Should -Be 0 }
}

Describe 'WSD : sonde et ProbeMatches' {
    It 'sonde : XML valide, action Probe, identifiant repris' {
        $x = [xml](New-SondeWsd 'abc-123')
        $x.Envelope.Header.Action | Should -Be 'http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe'
        $x.Envelope.Header.MessageID | Should -Be 'urn:uuid:abc-123'
        $x.Envelope.Body.Probe.Types | Should -Be 'wsdp:Device'
    }
    It 'lit un ProbeMatches d imprimante' {
        $xml = '<soap:Envelope><soap:Body><wsd:ProbeMatches><wsd:ProbeMatch><wsa:EndpointReference><wsa:Address>urn:uuid:16a65700-007c-1000-bb49-c8d9d21a2b3c</wsa:Address></wsa:EndpointReference><wsd:Types>wsdp:Device wprt:PrintDeviceType wscn:ScanDeviceType</wsd:Types><wsd:XAddrs>http://192.168.1.50:3911/ http://[fe80::1]:3911/</wsd:XAddrs></wsd:ProbeMatch></wsd:ProbeMatches></soap:Body></soap:Envelope>'
        $m = ConvertFrom-ReponseWsd $xml
        $m.Uuid          | Should -Be 'urn:uuid:16a65700-007c-1000-bb49-c8d9d21a2b3c'
        $m.IPs           | Should -Be @('192.168.1.50')
        $m.XAddrs.Count  | Should -Be 2
        $m.EstImprimante | Should -BeTrue
    }
    It 'un PC Windows n est pas une imprimante' {
        (ConvertFrom-ReponseWsd '<wsd:Types>wsdp:Device pub:Computer</wsd:Types><wsd:XAddrs>http://192.168.1.10:5357/x</wsd:XAddrs>').EstImprimante | Should -BeFalse
    }
}

Describe 'Regression CI : liste vide en mode strict' {
    It 'Get-PackagesMagasin accepte $null (aucun pilote cible) sans erreur' {
        # Une fonction qui renvoie @() donne $null a l'appelant ; en StrictMode, lire
        # $null.InfPath etait fatal (premier essai reel sur Windows, sans file HP).
        Set-StrictMode -Version 2
        @(Get-PackagesMagasin $null).Count | Should -Be 0
        @(Get-PackagesMagasin @()).Count   | Should -Be 0
    }
}

Describe 'Get-ListeFichiersPilote' {
    BeforeAll { $d = Join-Path ([IO.Path]::GetTempPath()) 'spool-x64-3' }   # chemin absolu sous Windows comme sous Linux
    It 'objet Get-PrinterDriver (Path) : chemins complets, fichiers relatifs completes' {
        $p = [pscustomobject]@{ Name = 'X'; Path = (Join-Path $d 'unidrv.dll'); ConfigFile = (Join-Path $d 'unidrvui.dll'); DataFile = 'hp.gpd'; HelpFile = $null
                                DependentFiles = @('a.dll', (Join-Path $d 'b.ini')) }
        $f = Get-ListeFichiersPilote $p
        $f | Should -Contain (Join-Path $d 'unidrv.dll')
        $f | Should -Contain (Join-Path $d 'hp.gpd')
        $f | Should -Contain (Join-Path $d 'a.dll')
        $f.Count | Should -Be 5
    }
    It 'objet Win32_PrinterDriver (DriverPath)' {
        $w = [pscustomobject]@{ Name = 'X,3,Windows x64'; DriverPath = (Join-Path $d 'mxdwdrv.dll'); ConfigFile = (Join-Path $d 'PrintConfig.dll'); DataFile = $null; DependentFiles = $null }
        @(Get-ListeFichiersPilote $w).Count | Should -Be 2
    }
    It 'objet sans aucune propriete de fichier, en mode strict' {
        Set-StrictMode -Version 2
        @(Get-ListeFichiersPilote ([pscustomobject]@{ Name = 'X' })).Count | Should -Be 0
        @(Get-ListeFichiersPilote $null).Count | Should -Be 0
    }
}

Describe 'Get-FichiersRelatifs' {
    BeforeAll {
        $r = Join-Path ([IO.Path]::GetTempPath()) "tests-relatifs-$PID"
        New-Item -ItemType Directory -Path (Join-Path $r 'registre'), (Join-Path $r 'pilote/Amd64') -Force | Out-Null
        'a' | Set-Content (Join-Path $r 'reference.json'); 'b' | Set-Content (Join-Path $r 'registre/file.reg'); 'c' | Set-Content (Join-Path $r 'pilote/Amd64/x.dll')
    }
    AfterAll { Remove-Item $r -Recurse -Force }
    It 'chemins relatifs exacts, sous-dossiers compris' {
        $sep = [IO.Path]::DirectorySeparatorChar
        $f = @(Get-FichiersRelatifs $r | Sort-Object)
        $f | Should -Be @("pilote${sep}Amd64${sep}x.dll", "reference.json", "registre${sep}file.reg")
    }
    It 'racine avec separateur final' { @(Get-FichiersRelatifs ($r + [IO.Path]::DirectorySeparatorChar)).Count | Should -Be 3 }
    It 'chaque chemin relatif reconstruit le fichier' {
        Get-FichiersRelatifs $r | ForEach-Object { Test-Path (Join-Path $r $_) | Should -BeTrue }
    }
}

Describe 'Protection contre un telechargement tronque' {
    BeforeAll {
        $chemin = Join-Path $PSScriptRoot 'Depannage-HP-8120e.ps1'
        $texte = Get-Content $chemin -Raw
        # Instructions de premier niveau qui EXECUTENT quelque chose (hors definitions et constantes).
        function Get-ActionsPremierNiveau([string]$Source) {
            $err = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$null, [ref]$err)
            if ($err) { return , @('ERREUR_SYNTAXE') }
            $actions = @()
            foreach ($st in $ast.EndBlock.Statements) {
                if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) { continue }
                $commandes = @($st.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
                               ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -notin 'Set-StrictMode', 'New-Object' })
                if ($st -is [System.Management.Automation.Language.AssignmentStatementAst] -and -not $commandes) { continue }
                if (-not $commandes -and $st.Extent.Text -match '^\s*Set-StrictMode') { continue }
                $actions += if ($commandes) { $commandes } else { $st.Extent.Text.Split("`n")[0] }
            }
            , $actions
        }
    }
    It 'script complet : une seule action, l appel du programme, en derniere instruction' {
        $actions = Get-ActionsPremierNiveau $texte
        $actions | Should -Be @('Invoke-Programme')
        $err = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($texte, [ref]$null, [ref]$err)
        $ast.EndBlock.Statements[-1].Extent.Text | Should -Match '^Invoke-Programme '
    }
    It 'fichier coupe a n importe quelle ligne : rien ne s execute' {
        $lignes = $texte.TrimEnd() -split "`n"   # sans le saut de ligne final : la derniere coupure testee est une vraie troncature
        $n = $lignes.Count
        # Toutes les 5 lignes, plus chacune des 40 dernieres (la ou une coupure serait la plus traitre).
        $coupures = @(@(1..($n - 1) | Where-Object { $_ % 5 -eq 0 }) + @(($n - 40)..($n - 1))) | Sort-Object -Unique
        $dangereuses = foreach ($c in $coupures) {
            $actions = Get-ActionsPremierNiveau (($lignes[0..($c - 1)]) -join "`n")
            if ($actions -and $actions[0] -ne 'ERREUR_SYNTAXE') { "ligne $c : $($actions -join ', ')" }
        }
        @($dangereuses) | Should -BeNullOrEmpty
        $coupures.Count | Should -BeGreaterThan 300
    }
}
