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
# A console host can flash before PowerShell processes -WindowStyle Hidden.
$launcher = Join-Path $dir 'SyncLauncher.exe'
$build = Join-Path $dir ("SyncLauncher-{0}.exe" -f [guid]::NewGuid())
Add-Type -OutputAssembly $build -OutputType WindowsApplication -TypeDefinition @"
using System;
using System.Diagnostics;
using System.IO;

class SyncLauncher {
    static int Main(string[] args) {
        try {
            string worker = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "update.sh");
            var start = new ProcessStartInfo(args[0],
                "--noprofile --norc \"" + worker.Replace('\\', '/') + "\" \"" +
                args[1].Replace('\\', '/') + "\"");
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            using (var process = Process.Start(start)) {
                process.WaitForExit();
                return process.ExitCode;
            }
        } catch (Exception) {
            return 1;
        }
    }
}
"@
Move-Item -LiteralPath $build -Destination $launcher -Force
$action = New-ScheduledTaskAction -Execute $launcher -Argument ('"{0}" "{1}"' -f $bash, $root)
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
Register-ScheduledTask -TaskName AeroEFB-Sync -Action $action -Principal $principal -Trigger $trigger -Settings $settings -Force
Start-ScheduledTask AeroEFB-Sync
