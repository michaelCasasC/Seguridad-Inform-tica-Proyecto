function Sync-DnsDetector {
    $repoRoot = Split-Path $script:LabRoot -Parent

    $files = [ordered]@{
        'detectores/dns_detector.py' = Join-Path $repoRoot 'detectores\dns_detector.py'
        'detectores/arp_detector.py' = Join-Path $repoRoot 'detectores\arp_detector.py'
        'sensor/alerta.py'           = Join-Path $repoRoot 'sensor\alerta.py'
        'sensor/captura.py'          = Join-Path $repoRoot 'sensor\captura.py'
        'mitigacion/base_datos.py'   = Join-Path $repoRoot 'mitigacion\base_datos.py'
        'mitigacion/acciones.py'     = Join-Path $repoRoot 'mitigacion\acciones.py'
        'mitigacion/motor.py'        = Join-Path $repoRoot 'mitigacion\motor.py'
        'main.py'                    = Join-Path $repoRoot 'main.py'
        'prueba_dns.py'              = Join-Path $repoRoot 'prueba_dns.py'
    }

    foreach ($item in $files.GetEnumerator()) {
        if (-not (Test-Path $item.Value)) {
            throw "Required project file not found: $($item.Value)"
        }
    }

    $bundle = [ordered]@{}
    foreach ($item in $files.GetEnumerator()) {
        $bundle[$item.Key] = (Get-Content -Path $item.Value -Raw) -replace "`r`n", "`n"
    }

    $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes(($bundle | ConvertTo-Json -Compress))
    $ms = [System.IO.MemoryStream]::new()
    $gz = [System.IO.Compression.GZipStream]::new($ms, [System.IO.Compression.CompressionMode]::Compress)
    $gz.Write($jsonBytes, 0, $jsonBytes.Length)
    $gz.Close()
    $b64Bundle = [Convert]::ToBase64String($ms.ToArray())
    $ms.Dispose()

    $remoteDir = '/tmp/mitm-dns-lab'
    $remoteB64 = '/tmp/mitm-dns-bundle.b64'
    $chunkSize = 3500

    for ($offset = 0; $offset -lt $b64Bundle.Length; $offset += $chunkSize) {
        $len = [Math]::Min($chunkSize, $b64Bundle.Length - $offset)
        $chunk = $b64Bundle.Substring($offset, $len)
        $op = if ($offset -eq 0) { '>' } else { '>>' }
        $null = Invoke-LabSsh -Machine 'victim' -Command "printf '%s' '$chunk' $op $remoteB64" -TimeoutSeconds 35
    }

    $setupCmd = @"
set -e
sudo rm -rf $remoteDir
mkdir -p $remoteDir/detectores $remoteDir/sensor $remoteDir/mitigacion
touch $remoteDir/detectores/__init__.py $remoteDir/sensor/__init__.py $remoteDir/mitigacion/__init__.py
python3 - <<'PY'
import base64, gzip, json, pathlib
root = pathlib.Path('$remoteDir')
raw_b64 = pathlib.Path('$remoteB64').read_text(encoding='utf-8')
data = json.loads(gzip.decompress(base64.b64decode(raw_b64)).decode('utf-8'))
for rel, content in data.items():
    p = root / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content, encoding='utf-8')
PY
rm -f $remoteB64
python3 -c "import sys; sys.path.insert(0, '$remoteDir'); from detectores.dns_detector import DetectorDNS; from detectores.arp_detector import DetectorARP; from mitigacion.motor import manejar_alerta; print('DETECTOR_IMPORT_OK')"
"@

    $result = Invoke-LabSsh -Machine 'victim' -Command $setupCmd -TimeoutSeconds 45

    if ($result -notmatch 'DETECTOR_IMPORT_OK') {
        throw "Detector/Mitigator import verification failed on victim: $result"
    }

    Write-Log 'Detector & Mitigator synced and verified on victim (/tmp/mitm-dns-lab)' 'PASS'
}
