<#
.SYNOPSIS
  Imprimante factice pour l'integration continue (Windows, administrateur).

.DESCRIPTION
  -Role Raw : ecoute TCP 9100 (impression RAW / JetDirect) et enregistre chaque job
              recu dans <Dossier>\job-<n>.bin.
  -Role Web : repond comme le serveur web integre d'une HP OfficeJet Pro 8120e
              (/DevMgmt/ProductConfigDyn.xml et page d'accueil), pour la verification du modele.
  Lance en arriere-plan par le workflow ; s'arrete avec le job.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Raw', 'Web')][string]$Role,
    [string]$Dossier = 'C:\imprimante-factice',
    [string]$Adresse = '127.0.0.1'
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Path $Dossier -Force | Out-Null

if ($Role -eq 'Raw') {
    $ecoute = New-Object System.Net.Sockets.TcpListener ([Net.IPAddress]::Parse($Adresse)), 9100
    $ecoute.Start()
    Set-Content -Path (Join-Path $Dossier 'raw.pret') -Value (Get-Date -Format o)
    $n = 0
    while ($true) {
        $client = $ecoute.AcceptTcpClient()
        $n++
        $flux = $client.GetStream()
        $fichier = [IO.File]::Create((Join-Path $Dossier "job-$n.bin"))
        try { $flux.CopyTo($fichier) } finally { $fichier.Dispose(); $client.Dispose() }
    }
}

$xml = @'
<?xml version="1.0" encoding="UTF-8"?>
<prdcfgdyn:ProductConfigDyn xmlns:prdcfgdyn="http://www.hp.com/schemas/imaging/con/ledm/productconfigdyn/2009/03/03" xmlns:dd="http://www.hp.com/schemas/imaging/con/dictionaries/1.0/">
  <prdcfgdyn:ProductInformation>
    <dd:MakeAndModel>HP OfficeJet Pro 8120e series</dd:MakeAndModel>
    <dd:SerialNumber>CI0000000</dd:SerialNumber>
  </prdcfgdyn:ProductInformation>
  <dd:Version><dd:Revision>CI_FACTICE_1</dd:Revision></dd:Version>
</prdcfgdyn:ProductConfigDyn>
'@
$web = New-Object System.Net.HttpListener
$web.Prefixes.Add("http://${Adresse}:80/")
$web.Start()
Set-Content -Path (Join-Path $Dossier 'web.pret') -Value (Get-Date -Format o)
while ($true) {
    $ctx = $web.GetContext()
    $corps, $type = if ($ctx.Request.Url.AbsolutePath -eq '/DevMgmt/ProductConfigDyn.xml') { $xml, 'text/xml' }
                    else { '<html><head><title>HP OfficeJet Pro 8120e series</title></head><body>CI</body></html>', 'text/html' }
    $octets = [Text.Encoding]::UTF8.GetBytes($corps)
    $ctx.Response.ContentType = $type
    $ctx.Response.OutputStream.Write($octets, 0, $octets.Length)
    $ctx.Response.Close()
}
