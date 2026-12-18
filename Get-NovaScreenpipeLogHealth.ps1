#requires -Version 5.1
# Metadata-only Screenpipe Windows accessibility diagnostics.
# Never returns raw log text, window titles, OCR, URLs, transcripts or credentials.
# Screenpipe can write local wall-clock times with a misleading Z suffix.
# Determine each file's timebase from its LAST event versus the filesystem write timestamp.
[CmdletBinding()]
param(
 [ValidateRange(1,48)][int]$HoursBack=6,
 [string]$LogDirectory=(Join-Path $env:USERPROFILE '.screenpipe'),
 [datetimeoffset]$AsOf=[datetimeoffset]::UtcNow
)
$ErrorActionPreference='Stop'
$since=$AsOf.ToUniversalTime().AddHours(-$HoursBack)
$counts=[ordered]@{
 Status='CHECKED'; Timestamp=$AsOf.ToString('o'); SinceUtc=$since.ToString('o')
 ScannedFiles=0; ReadLines=0; MatchedRecentLines=0
 EventOverflow=0; RetainedAdvance=0; InvalidArgument0x80070057=0
 InputHookReinstall=0; PrivacyFilteredCaptures=0
 WorkerTimeoutMentions=0; WorkerRestartMentions=0
 LogClockMode='UNDETERMINED'; LogScanCapped=$false
 Privacy='Event-type counters only. No log content, titles, screenshots, OCR, URLs or secrets.'
}
function To-RealUtc([datetimeoffset]$stamp,[string]$mode) {
 if($mode -eq 'LOCAL_WALLTIME_MISLABELED_Z'){
  # Reinterpret the wall-clock datetime as local, preserving DST offset for that date.
  return ([datetimeoffset]::new($stamp.DateTime,[TimeZoneInfo]::Local.GetUtcOffset($stamp.DateTime))).ToUniversalTime()
 }
 return $stamp.ToUniversalTime()
}
try {
 if(-not(Test-Path -LiteralPath $LogDirectory -PathType Container)){$counts.Status='NO_LOG_DIRECTORY'}
 else {
  $files=@(Get-ChildItem -LiteralPath $LogDirectory -File -Filter 'screenpipe.*.log' -ErrorAction Stop |
    Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 4)
  if($files.Count -eq 0){$counts.Status='NO_LOG_FILES'}
  else {
   $clockModes=New-Object System.Collections.Generic.List[string]
   foreach($f in $files){
    if($f.LastWriteTimeUtc -lt $since.UtcDateTime){continue}
    if($f.Length -gt 30MB){$counts.LogScanCapped=$true;continue}
    $tail=@(Get-Content -LiteralPath $f.FullName -Encoding UTF8 -Tail 40 -ErrorAction Stop)
    $lastStamp=$null
    foreach($line in $tail){
     $m=[regex]::Match($line,'20\d{2}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z')
     if($m.Success){$parsed=[datetimeoffset]::MinValue;if([datetimeoffset]::TryParse($m.Value,[ref]$parsed)){$lastStamp=$parsed}}
    }
    if($null -eq $lastStamp){$counts.Status='PARTIAL_TIMEBASE';continue}
    $asUtc=To-RealUtc $lastStamp 'UTC'
    $asLocal=To-RealUtc $lastStamp 'LOCAL_WALLTIME_MISLABELED_Z'
    $diffUtc=[math]::Abs(($asUtc.UtcDateTime-$f.LastWriteTimeUtc).TotalSeconds)
    $diffLocal=[math]::Abs(($asLocal.UtcDateTime-$f.LastWriteTimeUtc).TotalSeconds)
    $mode=$null
    if($diffUtc -le $diffLocal -and $diffUtc -lt 1800 -and ($diffLocal-$diffUtc) -ge 90){$mode='UTC'}
    elseif($diffLocal -lt $diffUtc -and $diffLocal -lt 1800 -and ($diffUtc-$diffLocal) -ge 90){$mode='LOCAL_WALLTIME_MISLABELED_Z'}
    elseif($diffUtc -lt 90 -and $diffLocal -lt 90){$mode='UTC'}
    else {$counts.Status='PARTIAL_TIMEBASE';continue}
    [void]$clockModes.Add($mode)
    $counts.ScannedFiles++
    foreach($batch in (Get-Content -LiteralPath $f.FullName -Encoding UTF8 -ReadCount 200 -ErrorAction Stop)){
     foreach($line in $batch){
      $counts.ReadLines++
      $match=[regex]::Match($line,'20\d{2}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z')
      if(-not $match.Success){continue}
      $stamp=[datetimeoffset]::MinValue
      if(-not [datetimeoffset]::TryParse($match.Value,[ref]$stamp)){continue}
      $stamp=To-RealUtc $stamp $mode
      if($stamp -lt $since -or $stamp -gt $AsOf.AddMinutes(2)){continue}
      $counts.MatchedRecentLines++
      if($line.Contains('event_overflow')){$counts.EventOverflow++}
      if($line.Contains('retained_advance')){$counts.RetainedAdvance++}
      if($line.Contains('0x80070057')){$counts.InvalidArgument0x80070057++}
      if($line -match 'LL input hooks reinstalled'){$counts.InputHookReinstall++}
      if($line -match 'window-filtered screenshot withheld'){$counts.PrivacyFilteredCaptures++}
      if($line -match 'worker.*timeout|timeout.*worker'){$counts.WorkerTimeoutMentions++}
      if($line -match 'worker.*restart|restart.*worker'){$counts.WorkerRestartMentions++}
     }
    }
   }
   $uniqueModes=@($clockModes|Sort-Object -Unique)
   if($uniqueModes.Count -eq 1){$counts.LogClockMode=$uniqueModes[0]}
   elseif($uniqueModes.Count -gt 1){$counts.LogClockMode='MIXED'}
  }
 }
 if($counts.LogScanCapped -and $counts.Status -eq 'CHECKED'){$counts.Status='PARTIAL_LARGE_LOG'}
}catch{$counts.Status='SCAN_ERROR';$counts.ErrorType=$_.Exception.GetType().Name}
[pscustomobject]$counts|ConvertTo-Json -Depth 4 -Compress
