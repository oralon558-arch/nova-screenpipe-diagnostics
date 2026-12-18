#requires -Version 5.1
# Read-only Screenpipe WAL checkpoint diagnostic. No captured screen/audio data is read.
[CmdletBinding()]
param([ValidateRange(50,3000)][int]$TailLines=1000)
$ErrorActionPreference='Stop'
$out=[ordered]@{
 Status='UNKNOWN';CheckedAt=(Get-Date).ToString('o');WalMiB=$null
 CheckpointState='UNKNOWN';Samples=0;FirstCheckpointed=$null;LatestCheckpointed=$null
 FirstLogPages=$null;LatestLogPages=$null;LogFilePresent=$false
 Privacy='WAL sizes and checkpoint counters only; no screen text, screenshots, user URLs or tokens.'
}
function Get-NovaWalStamp([string]$line){
 $m=[regex]::Match($line,'20\d{2}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z')
 $parsed=[datetimeoffset]::MinValue
 if($m.Success -and [datetimeoffset]::TryParse($m.Value,[ref]$parsed)){return $parsed}
 return $null
}
function Convert-NovaWalStamp([datetimeoffset]$stamp,[string]$mode){
 if($mode -eq 'LOCAL_WALLTIME_MISLABELED_Z'){
  return ([datetimeoffset]::new($stamp.DateTime,[TimeZoneInfo]::Local.GetUtcOffset($stamp.DateTime))).ToUniversalTime()
 }
 return $stamp.ToUniversalTime()
}
function Get-NovaWalClock([datetimeoffset]$stamp,[datetime]$writeUtc){
 $utc=Convert-NovaWalStamp $stamp 'UTC'
 $local=Convert-NovaWalStamp $stamp 'LOCAL_WALLTIME_MISLABELED_Z'
 $a=[math]::Abs(($utc.UtcDateTime-$writeUtc).TotalSeconds)
 $b=[math]::Abs(($local.UtcDateTime-$writeUtc).TotalSeconds)
 if($a -lt 1800 -and ($b-$a) -ge 90){return 'UTC'}
 if($b -lt 1800 -and ($a-$b) -ge 90){return 'LOCAL_WALLTIME_MISLABELED_Z'}
 if($a -lt 90 -and $b -lt 90){return 'UTC'}
 return 'UNKNOWN'
}
try{
 $storage=Join-Path $env:USERPROFILE '.screenpipe\storage'
 $wal=@(Get-ChildItem -LiteralPath $storage -Directory -ErrorAction SilentlyContinue|
  ForEach-Object{Get-Item -LiteralPath (Join-Path $_.FullName 'index.sqlite-wal') -ErrorAction SilentlyContinue}|
  Sort-Object Length -Descending|Select-Object -First 1)
 if($wal.Count -gt 0){$out.WalMiB=[math]::Round($wal[0].Length/1MB,1)}
 $logs=@(Get-ChildItem -LiteralPath (Join-Path $env:USERPROFILE '.screenpipe') -File -Filter 'screenpipe.*.log' -ErrorAction SilentlyContinue|
  Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 1)
 if($logs.Count -eq 0){$out.Status='NO_LOG';}
 else{
  $out.LogFilePresent=$true
  $proc=@(Get-Process -Name screenpipe -ErrorAction SilentlyContinue)
  if($proc.Count -ne 1){throw 'RECORDER_GENERATION_UNKNOWN'}
  $started=[datetimeoffset]$proc[0].StartTime
  $out.RecorderStartUtc=$started.ToUniversalTime().ToString('o')
  $lines=@(Get-Content -LiteralPath $logs[0].FullName -Tail $TailLines -ErrorAction Stop)
  $last=$null
  foreach($line in @($lines|Select-Object -Last 40)){
   $stamp=Get-NovaWalStamp $line
   if($null -ne $stamp){$last=$stamp}
  }
  if($null -eq $last){throw 'LOG_CLOCK_UNKNOWN'}
  $mode=Get-NovaWalClock $last $logs[0].LastWriteTimeUtc
  $out.LogClockMode=$mode
  if($mode -eq 'UNKNOWN'){throw 'LOG_CLOCK_UNKNOWN'}
  $out.HistoricalSamplesIgnored=0
  $samples=@(foreach($line in $lines){
   if($line -notlike '*passive WAL checkpoint deferred*'){continue}
   $plain=$line -replace '\x1b\[[0-9;]*m',''
   $stamp=Get-NovaWalStamp $plain
   if($null -eq $stamp){continue}
   $real=Convert-NovaWalStamp $stamp $mode
   if($real -lt $started.ToUniversalTime() -or $real -gt [datetimeoffset]::UtcNow.AddMinutes(2)){$out.HistoricalSamplesIgnored++;continue}
   $logPage=[regex]::Match($plain,'\blog_pages\s*=\s*(\d+)')
   $checked=[regex]::Match($plain,'\bcheckpointed\s*=\s*(\d+)')
   if($logPage.Success -and $checked.Success){
    [pscustomobject]@{LogPages=[int64]$logPage.Groups[1].Value;Checkpointed=[int64]$checked.Groups[1].Value}
   }
  })
  $out.Samples=$samples.Count
  if($samples.Count -lt 2){$out.Status='INSUFFICIENT_SAMPLES';$out.CheckpointState='UNDETERMINED'}
  else{
   $first=$samples[0];$last=$samples[-1]
   $out.FirstCheckpointed=$first.Checkpointed;$out.LatestCheckpointed=$last.Checkpointed
   $out.FirstLogPages=$first.LogPages;$out.LatestLogPages=$last.LogPages
   $out.CheckpointState=if($last.Checkpointed -eq $first.Checkpointed -and $last.LogPages -gt $first.LogPages){'STALLED_DEFERRED_CHECKPOINT'}
     elseif($last.Checkpointed -gt $first.Checkpointed){'CHECKPOINT_ADVANCING'}
     else{'INCONCLUSIVE'}
   $out.Status='CHECKED'
  }
 }
}catch{$out.Status='DIAGNOSTIC_ERROR';$out.CheckpointState='UNKNOWN'}
[pscustomobject]$out|ConvertTo-Json -Compress -Depth 4
