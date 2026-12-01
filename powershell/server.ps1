[CmdletBinding()]
param(
    [ValidateSet('serve', 'create-rule', 'remove-rule', 'doctor', 'help')]
    [string]$Command = 'help',

    [ValidateRange(1, 65535)]
    [int]$Port = 8000,

    [ipaddress]$BindAddress = '0.0.0.0',

    [ValidateNotNullOrEmpty()]
    [string]$RemoteAddress = 'Any'
)

$ErrorActionPreference = 'Stop'
$ruleName = "ServerPS1-$Port"

#------------------------------------------------------------------------------
# HELP
#------------------------------------------------------------------------------

$helpText = @'
Usage: .\server.ps1 [serve | create-rule | remove-rule | doctor | help]

Commands:
  serve         Serve files and browse directories under the current directory
  create-rule   Allow inbound TCP from RemoteAddress on Port
  remove-rule   Remove the firewall rule for Port
  doctor        Check TCP listeners, firewall rule, and LAN addresses

Options:
  -Port           TCP port (default: 8000)
  -BindAddress    Local IPv4 address (default: 0.0.0.0, all interfaces)
  -RemoteAddress  Firewall remote address (default: Any)

Run firewall commands as administrator. Press Ctrl+C to stop the server.
'@

#------------------------------------------------------------------------------
# FUNCTIONS
#------------------------------------------------------------------------------

function Test-PublicItem {
    param([IO.FileSystemInfo]$Item)

    return ($null -ne $Item -and
        $Item.Name -notmatch '[<>:"/\\|?*\x00-\x1f]|[. ]$' -and
        -not ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint))
}

function Get-DirectoryStyle {
    return @'
<style>
  :root {
    color-scheme: light dark;
    --canvas: light-dark(#fff, #151515);
    --panel: light-dark(#fff, #1b1b1b);
    --header: light-dark(#f4f6f9, #242424);
    --line: light-dark(#ddd, #444);
    --muted: light-dark(#555, #b5b5b5);
    --accent: light-dark(#16468b, #9ec5ff);
  }
  body { max-width: 68rem; margin: 2rem auto; padding: 0 1rem; background: var(--canvas); font: .9375rem/1.5 system-ui; }
  h1 { margin: 0 0 .25rem; font-size: 1.5rem; overflow-wrap: anywhere; }
  p { margin: 0 0 1.25rem; color: var(--muted); }
  footer { margin-top: 1.5rem; color: var(--muted); font-size: .875rem; }
  table { width: 100%; border: 1px solid var(--line); border-radius: .625rem; border-spacing: 0; overflow: hidden; background: var(--panel); }
  th, td { padding: .55rem .85rem; text-align: left; }
  th { background: var(--header); font-weight: 600; }
  td { border-top: 1px solid var(--line); }
  tbody tr:hover, tbody tr:focus-within { background: var(--header); }
  td:first-child { overflow-wrap: anywhere; }
  th:nth-child(n+2), td:nth-child(n+2) { width: 1%; white-space: nowrap; }
  td:not(:first-child) { color: var(--muted); font-variant-numeric: tabular-nums; }
  th:last-child, td:last-child { text-align: right; }
  a { color: var(--accent); text-decoration: none; font-weight: 600; }
  a:hover, a:focus-visible { text-decoration: underline; }
  td a::before { content: ""; display: inline-block; width: .6rem; height: .75rem; margin-right: .6rem; border: 1px solid var(--muted); border-radius: .125rem; vertical-align: -.07em; }
  td a[href$="/"]::before { width: .75rem; height: .55rem; background: var(--accent); border-color: var(--accent); }
  @media (max-width: 34rem) { th, td { padding: .5rem .4rem; } }
</style>
'@
}

function Get-DirectoryPage {
    param([IO.DirectoryInfo]$Directory, [string]$Path)

    $title = [Net.WebUtility]::HtmlEncode($Path)
    $items = @(Get-ChildItem -LiteralPath $Directory.FullName -Force |
        Where-Object { Test-PublicItem $_ } |
        Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name)

    $totalBytes = 0L
    $rows = @(
        if ($Path -ne '/') {
            '<tr><td><a href="../">../</a></td><td></td><td></td></tr>'
        }

        foreach ($item in $items) {
            $name = [Net.WebUtility]::HtmlEncode($item.Name)
            $href = [Uri]::EscapeDataString($item.Name)
            $modified = $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
            $size = '&mdash;'

            if ($item.PSIsContainer) {
                $name += '/'
                $href += '/'
            } else {
                $totalBytes += $item.Length
                $size = '{0:N1} KiB' -f ($item.Length / 1KB)
            }

            '<tr><td><a href="./{0}">{1}</a></td><td>{2}</td><td>{3}</td></tr>' -f
                $href, $name, $modified, $size
        }
    )

    $summary = '{0} entries &middot; {1:N1} KiB in files' -f $items.Count, ($totalBytes / 1KB)
    $tableRows = $rows -join [Environment]::NewLine
    return @"
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Index of $title</title>
$(Get-DirectoryStyle)
</head>
<body>
<h1>Index of $title</h1>
<p>$summary</p>
<table>
<thead><tr><th scope="col">Name</th><th scope="col">Last modified</th><th scope="col">Size</th></tr></thead>
<tbody>
$tableRows
</tbody>
</table>
<footer>Directory listing inspired by <a href='https://github.com/lorenzos/Minixed'>Minixed</a>.</footer>
</body>
</html>
"@
}

function Start-FileServer {
    $root = (Get-Location).ProviderPath
    $listener = [Net.Sockets.TcpListener]::new($BindAddress, $Port)
    $contentTypes = @{
        '.html' = 'text/html; charset=utf-8'
        '.css'  = 'text/css; charset=utf-8'
        '.js'   = 'text/javascript; charset=utf-8'
        '.json' = 'application/json'
        '.txt'  = 'text/plain; charset=utf-8'
        '.png'  = 'image/png'
        '.jpg'  = 'image/jpeg'
        '.svg'  = 'image/svg+xml'
    }

    try {
        $listener.Start()

        Write-Host "Serving $root on ${BindAddress}:${Port} (Ctrl+C to stop)"

        while ($true) {
            while (-not $listener.Pending()) {
                Start-Sleep -Milliseconds 100
            }

            $client = $listener.AcceptTcpClient()
            try {
                $stream = $client.GetStream()
                $stream.ReadTimeout = 2000
                $stream.WriteTimeout = 2000
                $reader = [IO.StreamReader]::new($stream)
                $request = $reader.ReadLine()
                while ($reader.ReadLine()) {}

                $status = '404 Not Found'
                $contentType = 'text/plain; charset=utf-8'
                $body = [Text.Encoding]::UTF8.GetBytes("File not found.`n")

                $extraHeaders = ''
                if ($request -match '^GET (/[^ ]*) HTTP/1\.[01]$') {
                    $target = $Matches[1] -split '\?', 2
                    $rawPath = $target[0]
                    $parts = @()
                    if ($rawPath -ne '/') {
                        $parts = @($rawPath.Substring(1).TrimEnd('/').Split('/'))
                    }

                    $item = Get-Item -LiteralPath $root
                    $encodedParts = @()
                    foreach ($segment in $parts) {
                        $part = [Uri]::UnescapeDataString($segment)
                        if (-not $item.PSIsContainer -or -not $part -or
                            $part -match '[<>:"/\\|?*\x00-\x1f]|[. ]$') {
                            $item = $null
                            break
                        }

                        $item = Get-Item -LiteralPath ([IO.Path]::Combine($item.FullName, $part)) -Force -ErrorAction SilentlyContinue
                        if (-not (Test-PublicItem $item)) {
                            $item = $null
                            break
                        }
                        $encodedParts += [Uri]::EscapeDataString($part)
                    }

                    if ($item -and $item.PSIsContainer) {
                        if (-not $rawPath.EndsWith('/')) {
                            $status = '301 Moved Permanently'
                            $location = '/' + ($encodedParts -join '/') + '/'
                            if ($target.Count -eq 2 -and $target[1] -match '^[!-~]*$') {
                                $location += '?' + $target[1]
                            }
                            $extraHeaders = "Location: $location`r`n"
                            $body = [byte[]]@()
                            $item = $null
                        } else {
                            $index = Get-Item -LiteralPath ([IO.Path]::Combine($item.FullName, 'index.html')) -Force -ErrorAction SilentlyContinue
                            if ((Test-PublicItem $index) -and -not $index.PSIsContainer) {
                                $item = $index
                            } else {
                                $page = Get-DirectoryPage $item ([Uri]::UnescapeDataString($rawPath))
                                $body = [Text.Encoding]::UTF8.GetBytes($page)
                                $status = '200 OK'
                                $contentType = 'text/html; charset=utf-8'
                                $item = $null
                            }
                        }
                    } elseif ($rawPath.EndsWith('/')) {
                        $item = $null
                    }

                    if ($item -and [IO.File]::Exists($item.FullName)) {
                        $body = [IO.File]::ReadAllBytes($item.FullName)
                        $status = '200 OK'
                        $contentType = 'application/octet-stream'
                        if ($contentTypes.ContainsKey($item.Extension)) {
                            $contentType = $contentTypes[$item.Extension]
                        }
                    }
                }

                $header = [Text.Encoding]::ASCII.GetBytes(
                    "HTTP/1.1 $status`r`nContent-Type: $contentType`r`n" +
                    "Content-Length: $($body.Length)`r`n${extraHeaders}Connection: close`r`n`r`n"
                )
                $stream.Write($header, 0, $header.Length)
                $stream.Write($body, 0, $body.Length)
            } catch [IO.IOException] {
                # The client disconnected or timed out.
            } finally {
                $client.Dispose()
            }
        }
    } finally {
        $listener.Stop()
    }
}

function New-ServerRule {
    $localAddress = $BindAddress.ToString()
    if ($BindAddress.Equals([Net.IPAddress]::Any)) { $localAddress = 'Any' }

    $settings = @{
        Name          = $ruleName
        Direction     = 'Inbound'
        Action        = 'Allow'
        Enabled       = 'True'
        Protocol      = 'TCP'
        LocalAddress  = $localAddress
        LocalPort     = $Port
        RemoteAddress = $RemoteAddress
    }

    if (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue) {
        Set-NetFirewallRule @settings | Out-Null
    } else {
        New-NetFirewallRule @settings -DisplayName "server.ps1 TCP $Port" | Out-Null
    }
    Write-Host "Enabled firewall rule $ruleName for $RemoteAddress"
}

function Remove-ServerRule {
    if (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue) {
        Remove-NetFirewallRule -Name $ruleName
        Write-Host "Removed firewall rule $ruleName"
    } else {
        Write-Host "Firewall rule $ruleName does not exist."
    }
}

function Show-ServerDoctor {
    Write-Output "TCP port $Port"

    try {
        $listeners = Get-NetTCPConnection -State Listen | Where-Object LocalPort -eq $Port
        if ($listeners) {
            foreach ($listener in $listeners) {
                $process = Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue
                Write-Output "  Listening on $($listener.LocalAddress) (PID $($listener.OwningProcess) $($process.ProcessName))"
            }
        } else {
            Write-Output "  No listener found."
        }
    } catch {
        Write-Output "  Listener check unavailable: $($_.Exception.Message)"
    }

    Write-Output "Firewall rule $ruleName"
    try {
        $rule = Get-NetFirewallRule -PolicyStore ActiveStore |
            Where-Object Name -eq $ruleName
        if ($rule) {
            Write-Output "  Enabled: $($rule.Enabled). Action: $($rule.Action). Profile: $($rule.Profile)."
        } else {
            Write-Output "  Rule not found in active policy."
        }
    } catch {
        Write-Output "  Firewall check unavailable: $($_.Exception.Message)"
    }

    if ([Net.IPAddress]::IsLoopback($BindAddress)) {
        Write-Output "The configured address $BindAddress is local to this computer."
        return
    }

    Write-Output 'Test from another computer on the network:'
    if ($BindAddress.Equals([Net.IPAddress]::Any)) {
        try {
            $addresses = Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred |
                Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } |
                Select-Object -ExpandProperty IPAddress -Unique
            foreach ($address in $addresses) {
                Write-Output "  curl -i --connect-timeout 3 http://${address}:${Port}/"
            }
            if (-not $addresses) { Write-Output '  No LAN IPv4 address found.' }
        } catch {
            Write-Output "  Address check unavailable: $($_.Exception.Message)"
        }
    } else {
        $uri = [UriBuilder]::new('http', $BindAddress.ToString(), $Port)
        Write-Output "  curl -i --connect-timeout 3 $($uri.Uri.AbsoluteUri)"
    }
}

#------------------------------------------------------------------------------
# ENTRYPOINT
#------------------------------------------------------------------------------

switch ($Command) {
    'serve'       { Start-FileServer }
    'create-rule' { New-ServerRule }
    'remove-rule' { Remove-ServerRule }
    'doctor'      { Show-ServerDoctor }
    'help'        { Write-Output $helpText }
}
