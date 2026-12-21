# Fresh Ubuntu WSL1 target for a single disposable Windows 2022 desktop job.
# The client identity, host keys and installer logs must stay outside observations.
$script:KiroLinuxJobs = @{}

function Start-KiroLinux([string]$distro,[string]$root,[int]$port,[string]$name) {
    $ErrorActionPreference='Stop'
    if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or
        $distro -notmatch '^imeqa[a-z0-9]{8,32}$' -or $name -notmatch '^[a-z0-9][a-z0-9_.-]{0,100}$' -or
        $port -lt 1025 -or $port -gt 65535) {throw 'Expected disposable runner and safe fixture names'}
    $root=(Resolve-Path -LiteralPath $root).Path
    if ($root -notmatch '^C:\\.' -or (Test-Path "$root/identity") -or (Test-Path "$root/linux")) {
        throw 'Expected a fresh temporary directory on C:'
    }
    $wsl="$env:WINDIR\System32\wsl.exe"
    $job=@{path=$root; imported=$false; process=$null}
    if ($script:KiroLinuxJobs.ContainsKey($distro)) {throw 'Duplicate test distribution'}
    $script:KiroLinuxJobs[$distro]=$job
    Push-Location $root
    try {
        # Pin the checksum from https://cloud-images.ubuntu.com/wsl/releases/jammy/current/SHA256SUMS
        $url='https://cloud-images.ubuntu.com/wsl/releases/jammy/current/ubuntu-jammy-wsl-amd64-wsl.rootfs.tar.gz'
        Write-Host 'Linux fixture: downloading Ubuntu 22.04 WSL rootfs'
        curl.exe -fsSL --retry 2 --max-time 180 --proto '=https' --proto-redir '=https' -o rootfs.tar.gz $url
        if ($LASTEXITCODE -or (Get-FileHash rootfs.tar.gz).Hash -ne 'de9f6149da07b90350a3ccd94b4858b82fef71f0ec2982acb93de583c4c87585') {
            throw 'Ubuntu WSL download or SHA-256 failed'
        }
        # Legacy inbox WSL builds accept uncompressed tar.
        $archive=[IO.File]::OpenRead("$root\rootfs.tar.gz")
        try {
            $gzip=[IO.Compression.GZipStream]::new($archive,[IO.Compression.CompressionMode]::Decompress)
            $tar=[IO.File]::Open("$root\rootfs.tar",[IO.FileMode]::CreateNew)
            try {$gzip.CopyTo($tar)} finally {$tar.Dispose();$gzip.Dispose()}
        } finally {$archive.Dispose()}
        $null=New-Item -ItemType Directory -Path "$root\linux"
        Write-Host 'Linux fixture: importing WSL1'
        & $wsl --import $distro "$root\linux" "$root\rootfs.tar" --version 1
        if ($LASTEXITCODE) {throw "WSL1 import failed ($LASTEXITCODE)"}
        $job.imported=$true
        Remove-Item -LiteralPath "$root\rootfs.tar","$root\rootfs.tar.gz"

        $gen=Start-Process "$env:WINDIR\System32\OpenSSH\ssh-keygen.exe" -ArgumentList '-q -t ed25519 -f identity -C imeqa -N ""' -WorkingDirectory $root -WindowStyle Hidden -PassThru -Wait
        if ($gen.ExitCode -ne 0) {throw 'Ephemeral SSH identity creation failed'}
        $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        icacls.exe "$root\identity" /inheritance:r /grant:r ("*{0}:(R)" -f $sid) | Out-Null
        if ($LASTEXITCODE) {throw 'Client key ACL failed'}
        $public=((Get-Content -Raw identity.pub).Trim() -split ' ')[1]
        if ($public -cnotmatch '^[A-Za-z0-9+/]+=*$') {throw 'Invalid public key'}

        $setup=@'
set -euo pipefail
port=$1
name=$2
pub=$3
export DEBIAN_FRONTEND=noninteractive
# Never start the distribution's default wildcard listener during package setup.
printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d
chmod 755 /usr/sbin/policy-rc.d
mkdir -p /etc/ssh
touch /etc/ssh/sshd_not_to_be_run
sed -i 's|http://|https://|g' /etc/apt/sources.list
apt-get -o Acquire::Retries=2 -o Acquire::ForceIPv4=true -qq update
apt-get -o Acquire::Retries=2 -o Acquire::ForceIPv4=true -y -qq --no-install-recommends install openssh-server curl ca-certificates wget libstdc++6 procps iproute2 tar gzip xz-utils unzip util-linux file net-tools > /tmp/imeqa-apt.log
install -d -m 0755 /run/sshd
ssh-keygen -A >/dev/null
useradd -m -s /bin/bash -p '*' imeqa
install -d -o imeqa -g imeqa -m 700 /home/imeqa/.ssh /home/imeqa/fixture
printf 'ssh-ed25519 %s imeqa\n' "$pub" > /home/imeqa/.ssh/authorized_keys
chmod 600 /home/imeqa/.ssh/authorized_keys
printf AB > "/home/imeqa/fixture/$name"
chown imeqa:imeqa /home/imeqa/.ssh/authorized_keys "/home/imeqa/fixture/$name"
cat >/etc/ssh/imeqa.conf <<EOF
AddressFamily inet
ListenAddress 127.0.0.1
Port $port
HostKey /etc/ssh/ssh_host_ed25519_key
PermitRootLogin no
AllowUsers imeqa
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AuthenticationMethods publickey
UsePAM no
AllowAgentForwarding no
AllowTcpForwarding local
PermitOpen 127.0.0.1:* localhost:* [::1]:*
GatewayPorts no
X11Forwarding no
Subsystem sftp internal-sftp
EOF
/usr/sbin/sshd -t -f /etc/ssh/imeqa.conf
awk -v port="$port" '{print "[127.0.0.1]:"port, $1, $2}' /etc/ssh/ssh_host_ed25519_key.pub > known_hosts
'@
        [IO.File]::WriteAllText("$root\setup.sh",$setup.Replace("`r","")+"`n",[Text.UTF8Encoding]::new($false))
        Write-Host 'Linux fixture: installing OpenSSH'
        & $wsl -d $distro -u root --exec /bin/bash ./setup.sh $port $name $public
        if ($LASTEXITCODE -or !(Test-Path known_hosts)) {throw "Linux fixture setup failed ($LASTEXITCODE)"}
        $job.process=Start-Process $wsl -ArgumentList "-d $distro -u root --exec /usr/sbin/sshd -D -e -f /etc/ssh/imeqa.conf" -WorkingDirectory $root -PassThru -WindowStyle Hidden -RedirectStandardError "$root\sshd.log"
        for ($i=0;$i -lt 100;$i++) {
            if ($job.process.HasExited) {throw "Linux sshd exited ($($job.process.ExitCode))"}
            if ((Test-Path sshd.log) -and (Select-String -Path sshd.log -SimpleMatch "Server listening on 127.0.0.1 port $port." -Quiet)) {
                Write-Host 'Linux fixture: loopback sshd ready'
                return
            }
            Start-Sleep -Milliseconds 150
        }
        throw 'Linux loopback sshd did not start'
    } finally {Pop-Location}
}

function Stop-KiroLinux([string]$distro,[string]$root) {
    $job=$script:KiroLinuxJobs[$distro]
    if (!$job -or $job.path -ne (Resolve-Path -LiteralPath $root).Path) {return}
    if ($job.imported) {
        & "$env:WINDIR\System32\wsl.exe" --terminate $distro | Out-Null
        & "$env:WINDIR\System32\wsl.exe" --unregister $distro | Out-Null
        if ($LASTEXITCODE) {Write-Warning 'WSL1 fixture cleanup incomplete on disposable VM'}
    }
    if ($job.process) {$job.process.Dispose()}
    Remove-Item -LiteralPath "$root\identity","$root\identity.pub","$root\known_hosts" -ErrorAction SilentlyContinue -Force
    $script:KiroLinuxJobs.Remove($distro)
}
