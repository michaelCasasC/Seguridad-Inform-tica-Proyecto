function Stop-DnsExperiment {
    try {
        $attackerStopCmd = 'sudo systemctl stop mitm-dns-attack.service 2>/dev/null || true; sudo systemctl reset-failed mitm-dns-attack.service 2>/dev/null || true; sudo pkill -9 -x bettercap 2>/dev/null || true; sudo pkill -9 -x arpspoof 2>/dev/null || true; sudo sysctl -w net.ipv4.ip_forward=0 >/dev/null 2>&1 || true'
        $null = Invoke-LabSsh -Machine 'attacker' -Command $attackerStopCmd -TimeoutSeconds 35
        Write-Log 'Attacker (bettercap/arpspoof) stopped' 'PASS'
    }
    catch {
        Write-Log "Warning stopping attacker: $_" 'WARN'
    }

    try {
        $null = Invoke-LabSsh -Machine 'gateway' -Command 'sudo ip neigh flush dev enp0s8 2>/dev/null || true' -TimeoutSeconds 35
        Write-Log 'Gateway ARP table flushed' 'PASS'
    }
    catch {
        Write-Log "Warning cleaning gateway: $_" 'WARN'
    }

    try {
        $victimCleanCmd = @'
sudo systemctl stop mitm-dns-sensor.service 2>/dev/null || true
sudo systemctl reset-failed mitm-dns-sensor.service 2>/dev/null || true
if command -v iptables >/dev/null 2>&1; then
    for chain in INPUT FORWARD OUTPUT; do
        while true; do
            line=$(sudo iptables -S "$chain" 2>/dev/null | grep -F 'proyecto-mitm' | head -n 1 || true)
            [ -z "$line" ] && break
            del_rule=$(printf '%s\n' "$line" | sed 's/^-A /-D /')
            eval "sudo iptables $del_rule"
        done
    done
fi
sudo ip neigh del 192.168.56.1 dev enp0s8 2>/dev/null || true
sudo ip neigh flush dev enp0s8 2>/dev/null || true
ping -c 1 -W 2 192.168.56.1 >/dev/null 2>&1 || true
'@
        $null = Invoke-LabSsh -Machine 'victim' -Command $victimCleanCmd -TimeoutSeconds 35
        Write-Log 'Victim temporary firewall rules cleared and ARP table restored' 'PASS'
    }
    catch {
        Write-Log "Warning cleaning victim: $_" 'WARN'
    }
}

function Invoke-DnsCleanupAndVerify {
    Stop-DnsExperiment

    $mitigatorActive = (Invoke-LabSsh -Machine 'victim' -Command 'systemctl is-active mitm-mitigator.service 2>/dev/null || true' -TimeoutSeconds 35).Trim()
    if ($mitigatorActive -eq 'active') {
        Write-Log 'Victim mitigator remains active (mitm-mitigator.service, MITM_MITIGACION_AUTOMATICA=1)' 'PASS'
    }
    else {
        Write-Log "Victim mitigator state: $mitigatorActive" 'WARN'
    }

    $digOut = ''
    for ($i = 1; $i -le 4; $i++) {
        $digOut = (Invoke-LabSsh -Machine 'victim' -Command 'dig @192.168.56.1 example.test +short +time=2 +tries=1 || true' -TimeoutSeconds 35).Trim()
        if ($digOut -match '192\.168\.56\.1') {
            break
        }
        Start-Sleep -Seconds 2
    }

    if ($digOut -notmatch '192\.168\.56\.1') {
        throw "Post-cleanup DNS verification failed (expected 192.168.56.1, got: $digOut)"
    }
    Write-Log "DNS restored to legitimate gateway: example.test -> $digOut" 'PASS'

    $repoRoot = Split-Path $script:LabRoot -Parent
    $testFile = Join-Path $repoRoot 'tests\test_dns_detector.py'
    if (Test-Path $testFile) {
        $venvPy = Join-Path $repoRoot '.venv\Scripts\python.exe'
        $candidatePy = $null
        if (Test-Path $venvPy) {
            $candidatePy = $venvPy
        }
        else {
            $hostPy = Get-Command python -ErrorAction SilentlyContinue
            if ($hostPy -and $hostPy.Source -notmatch 'WindowsApps') {
                $candidatePy = $hostPy.Source
            }
        }

        $hasHostPytest = $false
        if ($candidatePy) {
            $null = & $candidatePy -c 'import pytest, scapy' 2>$null
            if ($LASTEXITCODE -eq 0) {
                $hasHostPytest = $true
            }
        }

        if ($hasHostPytest) {
            Write-Log 'Running unit tests on host (tests/test_dns_detector.py)...'
            Push-Location $repoRoot
            try {
                & $candidatePy -m pytest tests/test_dns_detector.py -q
                if ($LASTEXITCODE -eq 0) {
                    Write-Log 'Unit tests passed' 'PASS'
                }
                else {
                    throw "Unit tests exited with code $LASTEXITCODE"
                }
            }
            finally {
                Pop-Location
            }
        }
        else {
            Write-Log 'Host pytest/scapy not available; running unit tests inside victim VM...'
            $rawTest = (Get-Content -Path $testFile -Raw) -replace "`r`n", "`n"
            $b64Test = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($rawTest))
            $testCmd = @"
set -e
mkdir -p /tmp/mitm-dns-lab/tests
printf '%s' '$b64Test' | base64 -d > /tmp/mitm-dns-lab/tests/test_dns_detector.py
cd /tmp/mitm-dns-lab
PYTHONPATH=/tmp/mitm-dns-lab python3 - <<'PYTEST'
import importlib, inspect, sys, types

class _MonkeyPatch:
    def __init__(self):
        self._undo = []
    def setattr(self, obj, name, val):
        old = getattr(obj, name)
        setattr(obj, name, val)
        self._undo.append((obj, name, old))
    def undo(self):
        for obj, name, old in reversed(self._undo):
            setattr(obj, name, old)

fake_pytest = types.ModuleType('pytest')
fake_pytest.importorskip = lambda name: importlib.import_module(name)
fake_pytest.fixture = lambda f: f
sys.modules['pytest'] = fake_pytest

import tests.test_dns_detector as t
funcs = [(n, f) for n, f in vars(t).items() if n.startswith('test_') and callable(f)]
for name, fn in funcs:
    mp = _MonkeyPatch()
    try:
        sig = inspect.signature(fn)
        kwargs = {}
        if 'detector' in sig.parameters:
            kwargs['detector'] = t.detector()
        if 'monkeypatch' in sig.parameters:
            kwargs['monkeypatch'] = mp
        fn(**kwargs)
    finally:
        mp.undo()
print(f'ALL {len(funcs)} UNIT TESTS PASSED')
PYTEST
"@
            $testOut = Invoke-LabSsh -Machine 'victim' -Command $testCmd -TimeoutSeconds 45
            if ($testOut -match 'ALL \d+ UNIT TESTS PASSED') {
                Write-Log ($testOut -split "`n" | Select-Object -Last 1) 'PASS'
            }
            else {
                throw "Unit tests failed inside victim: $testOut"
            }
        }
    }
}
