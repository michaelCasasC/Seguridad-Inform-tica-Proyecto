function Test-Machines {
        foreach ($machine in $script:Machines) {
            if ((Get-MachineState $machine) -ne 'running') {
                throw "Machine not running: $machine"
            }

            Invoke-Retry "SSH $machine" {
                $null = Invoke-LabSsh -Machine $machine -Command 'true'
            }

            Write-Log "$machine SSH verified" 'PASS'
        }
    }

    function Test-VirtualAdapters {
        param([string]$Machine)

        $output = (Invoke-Native VBoxManage @(
            'showvminfo',
            "mitm-lab-$Machine",
            '--machinereadable'
        )) -join "`n"

        if ($output -notmatch '(?m)^nic1="nat"$') {
            throw "Invalid NAT adapter: $Machine"
        }

        if ($output -notmatch '(?m)^nic2="intnet"$') {
            throw "Invalid internal adapter: $Machine"
        }

        if ($output -notmatch '(?m)^intnet2="mitm-lab"$') {
            throw "Invalid internal network: $Machine"
        }

        foreach ($index in 3..8) {
            if ($output -notmatch "(?m)^nic$index=`"none`"$") {
                throw "Unexpected adapter ${index}: $Machine"
            }
        }

        Write-Log "$Machine virtual adapters verified" 'PASS'
    }

    function Show-Network {
        $addresses = @{
            gateway  = '192.168.56.1'
            victim   = '192.168.56.10'
            attacker = '192.168.56.20'
        }

        $interfaces = @{
            gateway  = 'enp0s8'
            victim   = 'enp0s8'
            attacker = 'eth1'
        }

        foreach ($machine in $script:Machines) {
            Test-VirtualAdapters -Machine $machine

            $nic = $interfaces[$machine]
            $address = $addresses[$machine]

            $output = Invoke-LabSsh -Machine $machine `
                -Command "ip -c=never -4 -br addr show dev $nic"

            $expected = [regex]::Escape("$address/24")

            if ($output -notmatch "(?:^|\s)$expected(?:\s|$)") {
                throw "Invalid internal address: $machine"
            }

            Write-Log "$machine address verified: $address" 'PASS'
        }
    }

    function Test-LocalDns {
        $addresses = @{
            gateway  = '192.168.56.1'
            victim   = '192.168.56.10'
            attacker = '192.168.56.20'
        }

        $interfaces = @{
            gateway  = 'enp0s3'
            victim   = 'enp0s3'
            attacker = 'eth0'
        }

        foreach ($machine in $script:Machines) {

            Write-Log "Validating connectivity: $machine"

            if (!(Test-LabIsolation -Machine $machine `
                    -Interface $interfaces[$machine])) {
                throw "Firewall validation failed: $machine"
            }

            Write-Log "$machine firewall verified" 'PASS'

            $targets = @(
                $script:Machines |
                    Where-Object { $_ -ne $machine } |
                    ForEach-Object { $addresses[$_] }
            )

            $commands = @(
                'set -e'
                'command -v timeout >/dev/null'
                'command -v python3 >/dev/null'
                'command -v ping >/dev/null'
                'command -v dig >/dev/null'
            )

            foreach ($target in $targets) {
                $commands += "ping -c 2 -W 2 $target >/dev/null"
                $commands += "echo INTERNAL_OK:$target"
            }

            $commands += @'
test "$(dig @192.168.56.1 example.test +short +time=2 +tries=1)" = "192.168.56.1"
echo DNS_OK

if ping -4 -c 2 -W 2 1.1.1.1 >/dev/null 2>&1; then
    echo IPV4_ICMP_LEAK
    exit 1
fi

echo IPV4_ICMP_BLOCKED

python3 -c "import socket; s=socket.socket(); s.settimeout(3); r=s.connect_ex(('1.1.1.1',443)); s.close(); raise SystemExit(1 if r == 0 else 0)"
echo IPV4_TCP_UNREACHABLE

if ping -6 -c 2 -W 2 2606:4700:4700::1111 >/dev/null 2>&1; then
    echo IPV6_ICMP_LEAK
    exit 1
fi

echo IPV6_ICMP_UNREACHABLE
'@

            if ($machine -eq 'victim') {
                $commands += @'
test "$(dig example.test +short +time=2 +tries=1)" = "192.168.56.1"
echo VICTIM_SYSTEM_DNS_OK
'@
            }

            $output = Invoke-LabSsh -Machine $machine `
                -Command ($commands -join "`n")

            foreach ($target in $targets) {
                if ($output -notmatch [regex]::Escape("INTERNAL_OK:$target")) {
                    throw "Internal connectivity failed: $machine -> $target"
                }

                Write-Log "$machine -> $target reachable" 'PASS'
            }

            $checks = [ordered]@{
                'DNS_OK'                = 'Local DNS'
                'IPV4_ICMP_BLOCKED'     = 'External IPv4 ICMP'
                'IPV4_TCP_UNREACHABLE'  = 'External IPv4 TCP unreachable'
                'IPV6_ICMP_UNREACHABLE' = 'External IPv6 unreachable'
            }

            if ($machine -eq 'victim') {
                $checks['VICTIM_SYSTEM_DNS_OK'] = 'Victim DNS routed through the internal gateway'
            }

            foreach ($check in $checks.GetEnumerator()) {
                if ($output -notmatch $check.Key) {
                    throw "$machine validation failed: $($check.Value)"
                }

                Write-Log "$machine $($check.Value) verified" 'PASS'
            }
        }
    }
