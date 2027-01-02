$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$git = (Get-Command git.exe).Source
$bash = Join-Path (Split-Path (Split-Path $git)) 'bin\bash.exe'
if (!(Test-Path $bash)) { throw 'Install Git for Windows and add its cmd directory to PATH.' }
$dir = Join-Path $env:LOCALAPPDATA 'AeroEFB'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$worker = Join-Path $dir 'update.sh'
Copy-Item "$PSScriptRoot\update.sh" $worker -Force
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$command = "& '{0}' --noprofile --norc '{1}' '{2}'; exit `$LASTEXITCODE" -f $bash.Replace("'","''"), $worker.Replace('\','/').Replace("'","''"), $root.Replace('\','/').Replace("'","''")
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
$action = New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encoded"
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
Register-ScheduledTask -TaskName AeroEFB-Sync -Action $action -Principal $principal -Trigger $trigger -Settings $settings -Force
Start-ScheduledTask AeroEFB-Sync
