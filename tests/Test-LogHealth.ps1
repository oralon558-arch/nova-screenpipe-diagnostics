$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('nova-log-fixture-'+[guid]::NewGuid())
New-Item -ItemType Directory -Path $root | Out-Null
try {
  $probe=Join-Path (Split-Path $PSScriptRoot) 'Get-NovaScreenpipeLogHealth.ps1'
  $now=[datetimeoffset]::UtcNow
  $log=Join-Path $root 'screenpipe.synthetic.log'
  $old=$now.AddHours(-7).ToString("yyyy-MM-ddTHH:mm:ss.fff'Z'")
  $recent=$now.AddSeconds(-5).ToString("yyyy-MM-ddTHH:mm:ss.fff'Z'")
  $last=$now.ToString("yyyy-MM-ddTHH:mm:ss.fff'Z'")
  @("$old event_overflow old", "$recent event_overflow synthetic private text", "$last retained_advance") | Set-Content -LiteralPath $log -Encoding UTF8
  (Get-Item $log).LastWriteTimeUtc=$now.UtcDateTime
  $r=& $probe -LogDirectory $root -HoursBack 6 -AsOf $now | ConvertFrom-Json
  if($r.Status -ne 'CHECKED' -or $r.EventOverflow -ne 1 -or $r.RetainedAdvance -ne 1 -or $r.MatchedRecentLines -ne 2){throw 'Synthetic log counters failed'}
  if(($r | ConvertTo-Json) -match 'synthetic private text'){throw 'Private text leaked'}
  $missing=& $probe -LogDirectory (Join-Path $root 'missing') | ConvertFrom-Json
  if($missing.Status -ne 'NO_LOG_DIRECTORY'){throw 'Missing log directory incorrectly handled'}
  'PASS: synthetic log counters, time window, privacy and missing directory'
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force
}