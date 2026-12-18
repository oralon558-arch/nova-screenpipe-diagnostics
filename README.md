# Nova Screenpipe Diagnostics

A small, independent, metadata-only diagnostic toolkit for Screenpipe on Windows, extracted from the Nova PC monitoring project. These tools help distinguish missing saved frames, accessibility-log failures, and possible SQLite write-ahead log checkpoint stalls without reporting recorded screen content.

This is the first public release of tools originally developed for a personal Windows monitoring installation. External adoption and cross-machine compatibility are not yet established.

## Quick start

Requirements: Windows PowerShell 5.1 or newer; Python 3.10+ for the SQLite metadata probe; an existing Screenpipe installation for live results.

Run from this repository:

~~~~powershell
powershell -NoProfile -File .\Get-NovaScreenpipeLogHealth.ps1 -HoursBack 6
powershell -NoProfile -File .\Get-NovaScreenpipeWalHealth.ps1
python .\screenpipe_metadata.py
~~~~

Each command emits JSON. No network access, administrator privileges, installer, or account credentials are needed. Windows execution policy and database/log access permissions still apply.

| Tool | Purpose |
| --- | --- |
| Get-NovaScreenpipeLogHealth.ps1 | Counts recognized recent error signatures in bounded log scans; estimates the log clock mode. |
| Get-NovaScreenpipeWalHealth.ps1 | Looks for stalled deferred checkpoint evidence in the current recorder generation, and reports the largest WAL size. |
| screenpipe_metadata.py | Opens storage segments in read-only SQLite mode and reads the newest frame ID and timestamp in each scanned segment. Optional argument: --storage-root PATH. |

## Interpreting results

A recent saved-frame timestamp is stronger evidence of persistence than a running process alone. A stale timestamp can also be explained by privacy filtering or inactivity. A large WAL alone is not proof of a malfunction; a stalled checkpoint diagnosis also needs appropriate log samples. Partial scans, unsupported log formats, and ambiguous timestamps must not be treated as healthy.

No tool deletes logs, checkpoints a database, changes Screenpipe settings, or restarts a process. The log probes read local log lines for matching event signatures, but output only aggregate diagnostics, not raw lines. The SQLite probe runs SELECT against frame IDs and timestamps only. Output metadata can still reveal recording times, so review output before sharing.

## Tests

Run the synthetic fixtures without Screenpipe:

~~~~powershell
python -m unittest discover -s tests -v
powershell -NoProfile -File .\tests\Test-LogHealth.ps1
~~~~

Test data is generated locally and removed by the tests. No personal logs, databases, recordings, or original Nova configuration are included. Live compatibility is limited to observed Screenpipe versions and schemas; other versions may return an unavailable/partial result.

## Contributing

Please report sanitized status codes, version information, and synthetic reproductions rather than uploading private recordings or complete logs. This project is independently maintained and is not an official Screenpipe or OpenAI product.

License: MIT.
