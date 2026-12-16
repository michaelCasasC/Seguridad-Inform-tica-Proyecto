function Sync-DnsDetector {
    $repoRoot = Split-Path $script:LabRoot -Parent

    $files = [ordered]@{
        'detectores/dns_detector.py' = Join-Path $repoRoot 'detectores\dns_detector.py'
        'sensor/alerta.py'           = Join-Path $repoRoot 'sensor\alerta.py'
        'prueba_dns.py'              = Join-Path $repoRoot 'prueba_dns.py'
    }

    foreach ($item in $files.GetEnumerator()) {
        if (-not (Test-Path $item.Value)) {
            throw "Required project file not found: $($item.Value)"
        }
    }

    $remoteDir = '/tmp/mitm-dns-lab'
    $setupLines = @(
        'set -e'
        "sudo rm -rf $remoteDir"
        "mkdir -p $remoteDir/detectores $remoteDir/sensor"
        "touch $remoteDir/detectores/__init__.py $remoteDir/sensor/__init__.py"
    )

    foreach ($item in $files.GetEnumerator()) {
        $rawText = (Get-Content -Path $item.Value -Raw) -replace "`r`n", "`n"
        $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($rawText))
        $setupLines += "printf '%s' '$b64' | base64 -d > $remoteDir/$($item.Key)"
    }

    $setupLines += "python3 -c `"import sys; sys.path.insert(0, '$remoteDir'); from detectores.dns_detector import DetectorDNS; print('DETECTOR_IMPORT_OK')`""

    $result = Invoke-LabSsh -Machine 'victim' -Command ($setupLines -join "`n") -TimeoutSeconds 30

    if ($result -notmatch 'DETECTOR_IMPORT_OK') {
        throw "Detector import verification failed on victim: $result"
    }

    Write-Log 'Detector DNS synced and verified on victim (/tmp/mitm-dns-lab)' 'PASS'
}
