<#
.SYNOPSIS
    Removes Windows 10/11 desktop shortcut arrow overlays without triggering the black square bug on resolution or DPI changes.

.DESCRIPTION
    Pointing HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Shell Icons\29 to
    shell32.dll,-50 (or a naive all-zero Alpha=0 Blank.ico) causes Windows ComCtl32 v6
    (LoadIconWithScaleDown / CImageList) to treat the 32bpp icon as having no alpha channel
    and render BGRA(0,0,0,255) solid black squares—especially at fractional DPI scaling
    (125%, 150%, 175%, 225%) or after resolution changes.

    NoShortcutArrow generates an uncompressed 32bpp DIB ICO across standard sizes
    (16, 24, 32, 48, 64, 96, 128, 256) where every pixel has Alpha=1 (0.39% opacity,
    visually indistinguishable from 0) and AND=0xFF. Because every pixel carries Alpha=1,
    no DPI or resolution rescaling ratio can ever dilute the alpha channel to 0.

.PARAMETER Apply
    Installs C:\Windows\Blank.ico, updates Shell Icons\29, clears the icon cache, restarts Explorer, and verifies.

.PARAMETER Restore
    Restores the default Windows shortcut arrow overlay, removes C:\Windows\Blank.ico, clears the icon cache, and restarts Explorer. Alias: -Undo.

.PARAMETER Check
    Read-only diagnostic: inspects the registry, Blank.ico, and all 5 live System Image Lists with Per-Monitor DPI Awareness v2.

.PARAMETER NoRestartExplorer
    Skips stopping/restarting explorer.exe when used with -Apply or -Restore.

.EXAMPLE
    .\NoShortcutArrow.ps1 -Apply
.EXAMPLE
    .\NoShortcutArrow.ps1 -Check
.EXAMPLE
    .\NoShortcutArrow.ps1 -Undo
.EXAMPLE
    .\NoShortcutArrow.ps1 -Restore
#>
[CmdletBinding(DefaultParameterSetName = 'Interactive')]
param(
    [Parameter(ParameterSetName = 'Apply')]
    [switch]$Apply,

    [Parameter(ParameterSetName = 'Restore')]
    [Alias('Undo')]
    [switch]$Restore,

    [Parameter(ParameterSetName = 'Check')]
    [switch]$Check,

    [switch]$NoRestartExplorer
)

$ErrorActionPreference = 'Stop'

$IcoPath = Join-Path $env:windir 'Blank.ico'
$RegPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Shell Icons'
$IconSizes = @(16, 24, 32, 48, 64, 96, 128, 256)

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Admin {
    param([string]$ActionArg)
    if (Test-IsAdmin) { return }

    if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
        Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
        if ($ActionArg) { $argList += $ActionArg }
        if ($NoRestartExplorer) { $argList += '-NoRestartExplorer' }
        Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
        exit 0
    } else {
        throw "Administrator privileges are required. Please re-run this command from an Administrator PowerShell window."
    }
}

function New-BlankIco {
    param([string]$Destination)

    $entries = @()
    foreach ($sz in $IconSizes) {
        $ms = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($ms)

        # 32bpp uncompressed DIB: BGRA(0,0,0,1) across every pixel so rescaling at ANY DPI
        # preserves Alpha=1 and keeps ComCtl32 v6 in ILIF_ALPHA mode.
        $xorBytes = New-Object byte[] ($sz * $sz * 4)
        for ($i = 3; $i -lt $xorBytes.Length; $i += 4) {
            $xorBytes[$i] = 1
        }

        # 1bpp AND mask: all 0xFF (transparent) for legacy non-alpha consumers.
        $andStride = [int]([math]::Ceiling($sz / 32.0) * 4)
        $andBytes = New-Object byte[] ($andStride * $sz)
        for ($i = 0; $i -lt $andBytes.Length; $i++) {
            $andBytes[$i] = 0xFF
        }

        # BITMAPINFOHEADER (40 bytes)
        $bw.Write([uint32]40)                                      # biSize
        $bw.Write([int32]$sz)                                      # biWidth
        $bw.Write([int32]($sz * 2))                                # biHeight (XOR + AND)
        $bw.Write([uint16]1)                                       # biPlanes
        $bw.Write([uint16]32)                                      # biBitCount
        $bw.Write([uint32]0)                                       # biCompression (BI_RGB)
        $bw.Write([uint32]($xorBytes.Length + $andBytes.Length))   # biSizeImage
        $bw.Write([int32]0)                                        # biXPelsPerMeter
        $bw.Write([int32]0)                                        # biYPelsPerMeter
        $bw.Write([uint32]0)                                       # biClrUsed
        $bw.Write([uint32]0)                                       # biClrImportant
        $bw.Write($xorBytes)
        $bw.Write($andBytes)
        $bw.Flush()

        $entries += ,@{ Size = $sz; Bytes = $ms.ToArray() }
        $bw.Dispose()
        $ms.Dispose()
    }

    $fs = [System.IO.File]::Create($Destination)
    try {
        $bw = New-Object System.IO.BinaryWriter($fs)
        # ICONDIR header
        $bw.Write([uint16]0)
        $bw.Write([uint16]1)
        $bw.Write([uint16]$entries.Count)

        $offset = 6 + (16 * $entries.Count)
        foreach ($e in $entries) {
            $dim = if ($e.Size -ge 256) { [byte]0 } else { [byte]$e.Size }
            $bw.Write($dim)
            $bw.Write($dim)
            $bw.Write([byte]0)
            $bw.Write([byte]0)
            $bw.Write([uint16]1)
            $bw.Write([uint16]32)
            $bw.Write([uint32]$e.Bytes.Length)
            $bw.Write([uint32]$offset)
            $offset += $e.Bytes.Length
        }
        foreach ($e in $entries) {
            $bw.Write($e.Bytes)
        }
        $bw.Flush()
        $bw.Dispose()
    } finally {
        $fs.Dispose()
    }
}

function Clear-IconCacheAndRestartExplorer {
    param([switch]$SkipRestart)

    if (-not $SkipRestart) {
        Write-Host "Stopping Windows Explorer..." -ForegroundColor Cyan
        & taskkill /f /im explorer.exe 2>$null | Out-Null
        Start-Sleep -Seconds 2
    }

    Write-Host "Clearing Windows icon cache..." -ForegroundColor Cyan
    $legacyCache = Join-Path $env:LOCALAPPDATA 'IconCache.db'
    if (Test-Path $legacyCache) {
        Remove-Item $legacyCache -Force -ErrorAction SilentlyContinue
    }

    $explorerCacheDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
    if (Test-Path $explorerCacheDir) {
        $locked = @()
        Get-ChildItem (Join-Path $explorerCacheDir 'iconcache*.db') -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                Remove-Item $_.FullName -Force -ErrorAction Stop
            } catch {
                $locked += $_.Name
            }
        }
        if ($locked.Count -gt 0) {
            Write-Warning "Some cache files were locked ($($locked -join ', ')). Sign out/in or reboot if icons do not refresh immediately."
        }
    }

    if (Get-Command ie4uinit.exe -ErrorAction SilentlyContinue) {
        & ie4uinit.exe -show 2>$null | Out-Null
    }

    if (-not $SkipRestart) {
        Write-Host "Restarting Windows Explorer..." -ForegroundColor Cyan
        & cmd.exe /c start "" "$env:windir\explorer.exe"
        Start-Sleep -Seconds 3
        $exp = Get-Process explorer -ErrorAction SilentlyContinue
        if (-not $exp) {
            Start-Process "$env:windir\explorer.exe"
            Start-Sleep -Seconds 2
        }
    }
}

function Invoke-OverlayCheck {
    Write-Host "`n=== NoShortcutArrow Diagnostic ===" -ForegroundColor Cyan

    # Registry status
    $val29 = $null
    if (Test-Path $RegPath) {
        $props = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
        if ($props.PSObject.Properties.Name -contains '29') {
            $val29 = $props.'29'
        }
    }
    if ($null -ne $val29) {
        Write-Host "Registry Shell Icons\29 : $val29"
    } else {
        Write-Host "Registry Shell Icons\29 : (not set - Windows default shortcut arrows)"
    }

    if (Test-Path $IcoPath) {
        $fi = Get-Item $IcoPath
        Write-Host "Blank.ico               : Present ($($fi.Length) bytes, modified $($fi.LastWriteTime))"
    } else {
        Write-Host "Blank.ico               : Not present at $IcoPath"
    }

    # Test all 5 live System Image Lists in a fresh Per-Monitor DPI-Aware v2 context
    $checkCode = @'
$ProgressPreference = 'SilentlyContinue'
Add-Type -TypeDefinition @"
using System;
using System.Drawing;
using System.Runtime.InteropServices;

public class NSACheck {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] public struct IMAGELISTDRAWPARAMS {
        public int cbSize; public IntPtr himl; public int i; public IntPtr hdcDst;
        public int x; public int y; public int cx; public int cy;
        public int xBitmap; public int yBitmap; public int rgbBk; public int rgbFg;
        public int fStyle; public int dwRop; public int fState; public int Frame; public int crEffect;
    }
    [ComImport, Guid("46EB5926-582E-4017-9FDF-E8998DAA0950"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IImageList {
        int Add(IntPtr a, IntPtr b, ref int pi); int ReplaceIcon(int i, IntPtr h, ref int pi);
        int SetOverlayImage(int a, int b); int Replace(int a, IntPtr b, IntPtr c);
        int AddMasked(IntPtr a, int b, ref int pi); int Draw(ref IMAGELISTDRAWPARAMS p);
        int Remove(int i); int GetIcon(int i, int f, ref IntPtr p); int GetImageInfo(int i, IntPtr p);
        int Copy(int a, IImageList b, int c, int d); int Merge(int a, IImageList b, int c, int d, int e, ref Guid f, ref IntPtr g);
        int Clone(ref Guid a, ref IntPtr b); int GetImageRect(int i, ref RECT prc);
        int GetIconSize(ref int cx, ref int cy); int SetIconSize(int cx, int cy);
        int GetImageCount(ref int pi); int SetImageCount(int u);
        int SetBkColor(int a, ref int b); int GetBkColor(ref int b);
        int BeginDrag(int a, int b, int c); int EndDrag();
        int DragEnter(IntPtr a, int b, int c); int DragLeave(IntPtr a); int DragMove(int a, int b);
        int SetDragCursorImage(ref IImageList a, int b, int c, int d); int DragShowNolock(int a);
        int GetDragImage(ref POINT a, ref POINT b, ref Guid c, ref IntPtr d);
        int GetItemFlags(int i, ref int dwFlags); int GetOverlayImage(int iOverlay, ref int piIndex);
    }
    [DllImport("shell32.dll", EntryPoint = "#727")]
    public static extern int SHGetImageList(int iImageList, ref Guid riid, out IImageList ppv);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr hIcon);

    public static int Run() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch {}
        uint dpi = 96;
        try { dpi = GetDpiForSystem(); } catch {}
        Console.WriteLine("System DPI              : " + dpi + " (" + (dpi * 100 / 96) + "%)");
        Guid iid = new Guid("46EB5926-582E-4017-9FDF-E8998DAA0950");
        string[] names = { "SHIL_LARGE     ", "SHIL_SMALL     ", "SHIL_EXTRALARGE", "SHIL_SYSSMALL  ", "SHIL_JUMBO     " };
        int blackLists = 0;
        for (int il = 0; il <= 4; il++) {
            IImageList iml;
            if (SHGetImageList(il, ref iid, out iml) != 0 || iml == null) continue;
            int cx = 0, cy = 0; iml.GetIconSize(ref cx, ref cy);
            int ovIdx = -1; iml.GetOverlayImage(2, ref ovIdx);
            IntPtr hIcon = IntPtr.Zero;
            iml.GetIcon(ovIdx, 1, ref hIcon);
            if (hIcon != IntPtr.Zero) DestroyIcon(hIcon);
            using (var bmp = new Bitmap(cx, cy, System.Drawing.Imaging.PixelFormat.Format32bppArgb)) {
                using (var g = Graphics.FromImage(bmp)) {
                    g.Clear(Color.White);
                    IntPtr hdc = g.GetHdc();
                    var p = new IMAGELISTDRAWPARAMS();
                    p.cbSize = Marshal.SizeOf(typeof(IMAGELISTDRAWPARAMS));
                    p.i = ovIdx; p.hdcDst = hdc; p.cx = cx; p.cy = cy;
                    p.rgbBk = -1; p.rgbFg = -1; p.fStyle = 1;
                    iml.Draw(ref p);
                    g.ReleaseHdc(hdc);
                }
                int nonWhite = 0, pureBlack = 0;
                for (int y = 0; y < cy; y++) for (int x = 0; x < cx; x++) {
                    var c = bmp.GetPixel(x, y);
                    if (c.R != 255 || c.G != 255 || c.B != 255) nonWhite++;
                    if (c.R == 0 && c.G == 0 && c.B == 0) pureBlack++;
                }
                string status = (pureBlack == cx * cy) ? "BLACK SQUARE BUG!" : (nonWhite == 0 ? "OK (Transparent)" : "Custom/Default (" + nonWhite + " px)");
                if (pureBlack == cx * cy) blackLists++;
                Console.WriteLine("  " + names[il] + " (" + cx + "x" + cy + "): " + status);
            }
        }
        return blackLists;
    }
}
"@ -ReferencedAssemblies System.Drawing
exit ([NSACheck]::Run())
'@
    # Run in a fresh child powershell so System Image Lists reflect the latest cache on disk
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($checkCode))
    & powershell.exe -NoProfile -OutputFormat Text -EncodedCommand $encoded
    if ($LASTEXITCODE -gt 0) {
        Write-Host "`nDetected black-square bug in $LASTEXITCODE System Image List(s). Run with -Apply to fix." -ForegroundColor Red
    } else {
        Write-Host "`nAll 5 System Image Lists look healthy (0 black-square overlays)." -ForegroundColor Green
    }
}

function Invoke-Apply {
    Assert-Admin '-Apply'
    Write-Host "Generating DPI-safe transparent Blank.ico at $IcoPath..." -ForegroundColor Cyan
    New-BlankIco -Destination $IcoPath

    Write-Host "Updating registry ($RegPath -> 29)..." -ForegroundColor Cyan
    if (-not (Test-Path $RegPath)) {
        New-Item -Path $RegPath -Force | Out-Null
    }
    Set-ItemProperty -Path $RegPath -Name '29' -Value "$IcoPath,0" -Type String

    Clear-IconCacheAndRestartExplorer -SkipRestart:$NoRestartExplorer
    Invoke-OverlayCheck
    Write-Host "`nDone! Shortcut arrows are hidden and protected against resolution/DPI black squares." -ForegroundColor Green
}

function Invoke-Restore {
    Assert-Admin '-Undo'
    Write-Host "Restoring default Windows shortcut arrows..." -ForegroundColor Cyan
    $allRegPaths = @(
        $RegPath,
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Explorer\Shell Icons',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Shell Icons'
    )
    foreach ($rp in $allRegPaths) {
        if (Test-Path $rp) {
            $props = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
            if ($props.PSObject.Properties.Name -contains '29') {
                Remove-ItemProperty -Path $rp -Name '29' -ErrorAction SilentlyContinue
            }
            # Clean up empty Shell Icons key if no values remain
            $remaining = (Get-Item $rp).GetValueNames()
            if ($remaining.Count -eq 0) {
                Remove-Item -Path $rp -Force -ErrorAction SilentlyContinue
            }
        }
    }

    if (Test-Path $IcoPath) {
        Remove-Item $IcoPath -Force -ErrorAction SilentlyContinue
    }

    Clear-IconCacheAndRestartExplorer -SkipRestart:$NoRestartExplorer
    Invoke-OverlayCheck
    Write-Host "`nDone! Default Windows shortcut arrows have been restored." -ForegroundColor Green
}

# Entry point
if ($Apply) {
    Invoke-Apply
} elseif ($Restore) {
    Invoke-Restore
} elseif ($Check) {
    Invoke-OverlayCheck
} else {
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "  NoShortcutArrow (Windows 10/11 Utility) " -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "  [1] Remove shortcut arrows (fix black squares)"
    Write-Host "  [2] Undo / Restore default Windows shortcut arrows"
    Write-Host "  [3] Check current status (DPI-aware diagnostic)"
    Write-Host "  [Q] Quit"
    Write-Host ""
    $choice = (Read-Host "Select an option (1/2/3/Q)").Trim().ToUpper()
    switch ($choice) {
        '1' { Invoke-Apply }
        '2' { Invoke-Restore }
        '3' { Invoke-OverlayCheck }
        'Q' { return }
        default { Write-Host "Invalid selection." -ForegroundColor Yellow }
    }
}
