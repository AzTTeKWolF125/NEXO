param(
  [Parameter(Mandatory)][string]$LocalAddress,
  [Parameter(Mandatory)][string]$DeviceAddress,
  [int]$DevicePort = 5555
)
# Temporary, loopback-only ADB relay for PCs with overlapping Ethernet/Wi-Fi
# subnets. Does not change routes, firewall rules, pairing keys or device data.
# Stop this process after QA. The device still authenticates the normal ADB key.
$ErrorActionPreference = 'Stop'
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
Write-Output "ADB_RELAY=127.0.0.1:$($listener.LocalEndpoint.Port)"
try {
  while ($true) {
    $incoming = $listener.AcceptTcpClient()
    $outgoing = [Net.Sockets.TcpClient]::new(
      [Net.IPEndPoint]::new([Net.IPAddress]::Parse($LocalAddress), 0))
    try {
      $connect = $outgoing.ConnectAsync($DeviceAddress, $DevicePort)
      if (!$connect.Wait(3000)) { throw 'ADB destination did not respond.' }
      $connect.GetAwaiter().GetResult()
      $incoming.NoDelay = $true
      $outgoing.NoDelay = $true
      $forward = $incoming.GetStream().CopyToAsync($outgoing.GetStream())
      $reverse = $outgoing.GetStream().CopyToAsync($incoming.GetStream())
      [Threading.Tasks.Task]::WhenAny(
        [Threading.Tasks.Task[]]@($forward, $reverse)).GetAwaiter().GetResult() | Out-Null
    } catch {
      Write-Warning $_.Exception.Message
    } finally {
      $incoming.Dispose()
      $outgoing.Dispose()
    }
  }
} finally {
  $listener.Stop()
}
