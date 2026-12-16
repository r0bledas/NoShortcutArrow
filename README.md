# NoShortcutArrow

A lightweight, zero-dependency Windows 10/11 utility that cleanly removes desktop shortcut arrow overlays **without triggering the infamous black-square icon bug** when changing screen resolution or DPI scaling.

## Quick Start

### Option 1: Double-click launchers
1. Download or clone this repository.
2. Double-click **`Run-NoShortcutArrow.bat`** and pick an option from the menu (it automatically prompts for Administrator privileges when needed):
   - **`[1]`** Remove shortcut arrows & fix black squares
   - **`[2]`** Undo / Restore default Windows shortcut arrows
   - **`[3]`** Run the DPI-aware diagnostic check
3. To undo directly in one click, double-click **`Undo-NoShortcutArrow.bat`**.

### Option 2: PowerShell CLI
Run from an **Administrator PowerShell** window:

```powershell
# Remove shortcut arrows (prevents black squares across all resolutions & DPI scales)
.\NoShortcutArrow.ps1 -Apply

# Undo / Restore default Windows shortcut arrows
.\NoShortcutArrow.ps1 -Undo

# Read-only diagnostic (checks all 5 live System Image Lists at your real DPI)
.\NoShortcutArrow.ps1 -Check
```

### Option 3: One-liners (Administrator PowerShell)

**Interactive menu:**
```powershell
irm https://raw.githubusercontent.com/r0bledas/NoShortcutArrow/main/NoShortcutArrow.ps1 | iex
```

**Apply directly:**
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/r0bledas/NoShortcutArrow/main/NoShortcutArrow.ps1))) -Apply
```

**Undo / Restore default shortcut arrows directly:**
```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/r0bledas/NoShortcutArrow/main/NoShortcutArrow.ps1))) -Undo
```

## Undo / Restore Defaults

Running **`Undo-NoShortcutArrow.bat`** or `.\NoShortcutArrow.ps1 -Undo` (alias `-Restore`) completely reverts all changes:
- Removes the `Shell Icons\29` registry override (and deletes the `Shell Icons` key if empty).
- Deletes `C:\Windows\Blank.ico`.
- Clears `IconCache.db` and `iconcache_*.db` and restarts `explorer.exe` so Windows restores the original shortcut arrows immediately.

---

## Why the Windows Black-Square Bug Happens

Most guides remove shortcut arrows by setting:
```
HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Shell Icons
  "29" = "%windir%\System32\shell32.dll,-50"
```
or pointing `"29"` to a standard blank `.ico` file where every pixel has `Alpha = 0`.

On Windows 10 and 11—especially on handheld gaming PCs (Legion Go, ROG Ally, etc.) and high-DPI displays running fractional scaling (`125%`, `150%`, `175%`, `225%`) or switching resolutions:

1. Windows Explorer loads scaled overlays (`72×72`, `108×108`, etc.) through `ComCtl32 v6` (`LoadIconWithScaleDown` + `CImageList`).
2. When a 32-bit icon has **`Alpha = 0` on every pixel**—or even a single `Alpha = 1` pixel that gets diluted down to `0` during DPI rescaling—`CImageList` concludes the bitmap has **no alpha channel** and converts every pixel to **`BGRA(0, 0, 0, 255)` (100% opaque solid black)**.
3. That solid black square is written into `%LOCALAPPDATA%\Microsoft\Windows\Explorer\iconcache_*.db` and persists even across reboots.

## How `NoShortcutArrow` Fixes It Permanently

- Generates `C:\Windows\Blank.ico` as an **uncompressed 32-bit DIB `.ico`** covering `16, 24, 32, 48, 64, 96, 128, 256` px.
- Sets **every pixel** to `BGRA(0, 0, 0, 1)` (`Alpha = 1/255`, or 0.39% opacity—visually indistinguishable from 0) alongside a transparent `0xFF` 1-bit `AND` mask for legacy consumers.
- Because every pixel carries `Alpha = 1`, **no resolution change or DPI scaling ratio (`100%`–`400%`) can ever dilute the alpha channel to `0`**, so `ComCtl32 v6` always preserves `ILIF_ALPHA` transparency.
- Cleanly stops `explorer.exe`, deletes both `IconCache.db` and all `iconcache_*.db` files, refreshes via `ie4uinit.exe -show`, restarts Explorer, and runs a **Per-Monitor DPI-Aware v2** verification across all 5 live System Image Lists (`SHIL_LARGE`, `SHIL_SMALL`, `SHIL_EXTRALARGE`, `SHIL_SYSSMALL`, `SHIL_JUMBO`).

## License

MIT
