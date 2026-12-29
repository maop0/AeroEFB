# Windows PowerShell 5.1, STA. Only read a clipboard image on explicit request.
param([switch]$SelfTest, [switch]$Map)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime,System.Drawing,System.Windows.Forms
$null = [Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
$null = [Windows.Globalization.Language,Windows.Globalization,ContentType=WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null = [Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null = [Windows.Media.Ocr.OcrResult,Windows.Foundation,ContentType=WindowsRuntime]
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage([Windows.Globalization.Language]::new('en-US'))
if (!$engine) { throw 'Install the Windows English (US) OCR language feature first.' }
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation' + [char]96 + '1'
} | Select-Object -First 1

function Wait-OcrOperation($operation, [type]$type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null,@($operation))
    $task.GetAwaiter().GetResult()
}

function Read-FixColumn([Drawing.Bitmap]$image) {
    $memory = [IO.MemoryStream]::new()
    $scale = [Math]::Min(3, [Math]::Max(1,[Math]::Floor(1800 / [Math]::Max($image.Width,$image.Height))))
    $scaled = [Drawing.Bitmap]::new($image, [int]($image.Width*$scale), [int]($image.Height*$scale))
    try {
        $scaled.Save($memory,[Drawing.Imaging.ImageFormat]::Png)
        $memory.Position = 0
        $stream = [IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($memory)
        $decoder = Wait-OcrOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $bitmap = Wait-OcrOperation ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        try {
            $result = Wait-OcrOperation ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
            foreach ($line in $result.Lines) {
                $id = ($line.Text -replace '\s','').ToUpperInvariant()
                if ($id -cmatch '^(?=.*[A-Z])[A-Z0-9]{2,9}$') { $id } else { '?' }
            }
        } finally { $bitmap.Dispose() }
    } finally { $scaled.Dispose(); $memory.Dispose() }
}

function Join-FixPages([string[]]$route, [string[]]$page) {
    if (!$route.Count) { return $page }
    for ($n = [Math]::Min($route.Count,$page.Count); $n -ge 2; $n--) {
        $tail = $route[(-$n)..-1]
        if ($tail -notcontains '?' -and ($tail -join ' ') -ceq ($page[0..($n-1)] -join ' ')) {
            return $route + @($page | Select-Object -Skip $n)
        }
    }
    return $route + @('?') + $page
}

if ($SelfTest) {
    $test = [Drawing.Bitmap]::new(220,140)
    $g = [Drawing.Graphics]::FromImage($test)
    $g.Clear([Drawing.Color]::Black)
    $font = [Drawing.Font]::new('Consolas',28)
    $g.DrawString("TEGUB" + [Environment]::NewLine + "ELGAR",$font,[Drawing.Brushes]::Lime,8,5)
    $g.Dispose(); $font.Dispose()
    $ids = @(Read-FixColumn $test)
    $test.Dispose()
    Write-Output "OCR: $ids"
    if (($ids -join ' ') -cne 'TEGUB ELGAR') { throw 'OCR mismatch' }
    if (((Join-FixPages @('A1','A2','A3') @('A2','A3','A4')) -join ' ') -ne 'A1 A2 A3 A4') { throw 'Overlap mismatch' }
    if (((Join-FixPages @('A1','A2') @('A3')) -join ' ') -ne 'A1 A2 ? A3') { throw 'Gap mismatch' }
    return
}

$folder = Join-Path $env:LOCALAPPDATA 'AeroEFB'
$path = Join-Path $folder 'mcdu.txt'
$null = [IO.Directory]::CreateDirectory($folder)
$route = @()
Write-Host 'Start Bridge and load the A330 first. Snip the F-PLN fix column with Win+Shift+S.'
Write-Host 'Review every fix. Remove headers, airways and constraints. Use ? for gaps.'
while ($true) {
    $inputMode = Read-Host 'Enter = read clipboard image, T = type page, C = clear, Q = exit'
    if ($inputMode -eq 'Q') { break }
    if ($inputMode -eq 'C') {
        $route = @()
        [IO.File]::WriteAllText($path,'')
        continue
    }
    if ($inputMode -eq 'T') { $page = @() }
    elseif (!$inputMode) {
        $image = [Windows.Forms.Clipboard]::GetImage()
        if (!$image) { Write-Warning 'No image'; continue }
        try { $page = @(Read-FixColumn $image) } finally { $image.Dispose() }
        Write-Host "OCR: $page"
    } else { continue }
    $edit = Read-Host 'Type corrected page (spaces), Enter = keep, X = cancel'
    if ($edit -eq 'X') { continue }
    if ($edit) { $page = $edit.Trim().ToUpperInvariant() -split '\s+' }
    if (!$page.Count -or @($page | Where-Object { $_ -cnotmatch '^(\?|(?=.*[A-Z])[A-Z0-9]{2,9})$' }).Count) {
        Write-Warning 'Use 2-9 letters/digits per fix or ?'
        continue
    }
    $new = @(Join-FixPages $route $page)
    if ($new.Count -gt 256) { Write-Warning 'Too many fixes'; continue }
    Write-Host "F-PLN: $new"
    if ((Read-Host 'Publish these reviewed identifiers to Bridge and paired clients? Y/N') -eq 'Y') {
        $route = $new
        $prefix = if ($Map) { '@MAP ' } else { '' }
        [IO.File]::WriteAllText($path,($prefix + ($route -join ' ')))
    }
}
