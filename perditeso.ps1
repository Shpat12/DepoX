# Përditëson serverin e MarketetOS me një komandë: kopja rezervë, shkarkimi, ndërrimi, kontrolli.
# Nëse versioni i ri nuk ndizet, kthehet vetë i vjetri. Të dhënat, .env dhe compose.override.yml nuk preken.
#   .\perditeso.bat            përditëson nëse ka version të ri
#   .\perditeso.bat -Perseri   e vendos përsëri të njëjtin version
param([switch]$Perseri)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Set-Location $PSScriptRoot

$burimet = @('MarketetOS-shkarkime', 'DepoX') | ForEach-Object { @{ Lista = "https://api.github.com/repos/Shpat12/$_/releases?per_page=50"; Skedaret = "https://github.com/Shpat12/$_/releases/download/" } }
if ($env:MARKETETOS_BURIMI) { $burimet = @(@{ Lista = "$env:MARKETETOS_BURIMI/releases"; Skedaret = "$env:MARKETETOS_BURIMI/download/" }) } # vetëm për prova

function Hapi($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Ndalu($t) { Write-Host "`nU NDAL: $t" -ForegroundColor Red; exit 1 }
# Programet e jashtme: gabimi shihet nga kodi i daljes, jo nga teksti që shkruajnë.
function Docker_ { $ErrorActionPreference = 'Continue'; & docker @args 2>&1 | ForEach-Object { "$_" } }
function Gjalle {
    for ($i = 0; $i -lt 90; $i++) {
        $r = (Docker_ compose exec -T proxy wget -q -T 4 -O - http://app:8080/api/info) -join ''
        if ($LASTEXITCODE -eq 0 -and $r -match '"app":"marketetos"') { return $true }
        Start-Sleep 2
    }
    return $false
}

Write-Host 'MarketetOS: përditësimi i serverit' -ForegroundColor Green
if (!(Test-Path compose.yml) -or !(Test-Path .env)) { Ndalu 'Ky skedar duhet të jetë në dosjen e serverit, aty ku janë compose.yml dhe .env.' }
Docker_ info | Out-Null
if ($LASTEXITCODE -ne 0) { Ndalu 'Docker nuk është i ndezur. Hapni Docker Desktop, prisni derisa të jetë gati dhe provoni përsëri.' }

Hapi 'Po shoh a ka version të ri'
$tani = if (Test-Path VERSIONI.txt) { [version](Get-Content VERSIONI.txt -TotalCount 1).Trim() } else { [version]'0.0.0' }
$ri = $null; $degjuar = $false
foreach ($b in $burimet) {
    try { $lista = @(Invoke-RestMethod $b.Lista -Headers @{ 'User-Agent' = 'MarketetOS' } -TimeoutSec 30) } catch { continue }
    $degjuar = $true
    # PowerShell 5 e kthen listën si një element të vetëm.
    foreach ($r in ($lista | ForEach-Object { $_ })) {
        if ($r.draft -or $r.prerelease -or $r.tag_name -notmatch '^server-(\d+\.\d+\.\d+)$') { continue }
        $v = [version]$Matches[1]; $emri = "MarketetOS-$v-server.zip"
        $a = $r.assets | Where-Object { $_.name -eq $emri } | Select-Object -First 1
        if (!$a -or $a.digest -notmatch '^sha256:([0-9a-f]{64})$') { continue }
        $sha = $Matches[1]
        if ($a.browser_download_url -ne "$($b.Skedaret)server-$v/$emri") { continue }
        if (!$ri -or $v -gt $ri.V) { $ri = @{ V = $v; Url = $a.browser_download_url; Sha = $sha } }
    }
}
if (!$degjuar) { Ndalu 'Nuk u arrit faqja e versioneve. Kontrolloni internetin.' }
if (!$ri) { Ndalu 'Nuk ka ende asnjë version të gatshëm të serverit.' }
if ($ri.V -lt $tani -or ($ri.V -eq $tani -and !$Perseri)) { Write-Host "Keni versionin e fundit ($tani). Nuk u ndryshua asgjë." -ForegroundColor Green; exit 0 }
Write-Host "Versioni i ri: $($ri.V)$(if ($tani -gt [version]'0.0.0') { ", keni $tani" })"

$puna = Join-Path ([IO.Path]::GetTempPath()) ('marketetos-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $puna | Out-Null
try {
    Hapi 'Po shkarkoj versionin e ri'
    $zip = Join-Path $puna 'server.zip'
    try { Invoke-WebRequest $ri.Url -OutFile $zip -UseBasicParsing -Headers @{ 'User-Agent' = 'MarketetOS' } } catch { Ndalu 'Shkarkimi u ndërpre. Serveri nuk u prek; provoni përsëri.' }
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $ri.Sha) { Ndalu 'Skedari i shkarkuar nuk është ai që u publikua. Serveri nuk u prek; provoni përsëri.' }
    $e_re = Join-Path $puna 're'; Expand-Archive $zip $e_re
    if (!(Test-Path "$e_re/server/marketetos.jar") -or !(Test-Path "$e_re/compose.yml")) { Ndalu 'Paketa nuk është e plotë. Serveri nuk u prek.' }

    Hapi 'Po bëj kopjen rezervë dhe po e provoj'
    if (!(Docker_ compose ps -q --status running backup)) { Docker_ compose up -d --no-build | Out-Null; Start-Sleep 8 }
    $kopja = Docker_ compose exec -T backup kopje tani; $kodi = $LASTEXITCODE
    $kopja | Where-Object { $_ -notmatch 'NOTICE' } | ForEach-Object { Write-Host "    $_" }
    if ($kodi -ne 0 -or !($kopja -match 'provuar')) { Ndalu 'Kopja rezervë nuk u bë, prandaj nuk vazhdova. Serveri nuk u prek.' }

    # Ruhet çka duhet për kthim: programi i vjetër dhe skedarët që zëvendësohen.
    $emri = ''; $id = ''; $ka = $false
    $k = @(Docker_ compose ps -a -q app)[0]
    if ($k) { $id, $emri = "$(Docker_ inspect --format '{{.Image}} {{.Config.Image}}' $k)".Trim() -split ' ' }
    if ($emri -match '^[\w./-]+$') { Docker_ tag $id "${emri}:para" | Out-Null; $ka = $LASTEXITCODE -eq 0 }
    $vjeter = Join-Path $puna 'vjeter'; New-Item -ItemType Directory $vjeter | Out-Null
    $te_reja = @(Get-ChildItem $e_re -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($e_re.Length + 1) })
    foreach ($f in $te_reja) { if (Test-Path -LiteralPath $f) { $k = Join-Path $vjeter $f; New-Item -ItemType Directory (Split-Path $k) -Force | Out-Null; Copy-Item -LiteralPath $f $k } }

    Hapi 'Po vendos versionin e ri (serveri rindizet, arkat vazhdojnë të shesin)'
    $mire = $false
    try {
        foreach ($f in $te_reja) { $d = Split-Path $f; if ($d) { New-Item -ItemType Directory $d -Force | Out-Null }; Copy-Item -LiteralPath (Join-Path $e_re $f) $f -Force }
        $dalja = Docker_ compose up -d --build; $mire = $LASTEXITCODE -eq 0
        if (!$mire) { $dalja | Select-Object -Last 15 | ForEach-Object { Write-Host "    $_" } }
        else { Hapi 'Po kontrolloj që serveri u ndez'; $mire = Gjalle; if (!$mire) { Docker_ compose logs --tail 25 app | ForEach-Object { Write-Host "    $_" } } }
    } catch { Write-Host "    $_"; $mire = $false }

    if (!$mire) {
        Hapi 'Versioni i ri nuk u ndez: po e kthej të vjetrin'
        foreach ($f in $te_reja) { $k = Join-Path $vjeter $f; if (Test-Path -LiteralPath $k) { Copy-Item -LiteralPath $k $f -Force } else { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
        if ($ka) { Docker_ tag "${emri}:para" "${emri}:latest" | Out-Null; Docker_ compose up -d --no-build | Out-Null } else { Docker_ compose up -d --build | Out-Null }
        if (Gjalle) { Ndalu 'Përditësimi nuk u krye, por serveri i vjetër punon përsëri dhe të dhënat janë në vend. Dërgoni tekstin më sipër.' }
        Ndalu 'Përditësimi nuk u krye dhe serveri nuk u ndez. Kopja rezervë është te dosja backups. Mos fshini asgjë dhe dërgoni tekstin më sipër.'
    }
    if ($ka) { Docker_ rmi "${emri}:para" | Out-Null }
    Write-Host "`nU KRYE: serveri është në versionin $($ri.V) dhe punon." -ForegroundColor Green
    Write-Host 'Tani përditësoni aplikacionet: Cilësimet, Shiko për version të ri.'
} finally { Remove-Item $puna -Recurse -Force -ErrorAction SilentlyContinue }
