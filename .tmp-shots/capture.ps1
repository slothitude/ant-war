Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  public struct RECT { public int L, T, R, B; }
}
"@

$exe = "C:\Users\aaron\Desktop\ants\build\ANT_WAR.exe"
$out = "C:\Users\aaron\Desktop\ants\.tmp-shots"
$p = Start-Process -FilePath $exe -PassThru
Start-Sleep -Seconds 18   # title gate up, world built behind it

# click center to take command (title overlay)
$h = $p.MainWindowHandle
[Win]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 500
$r = New-Object Win+RECT
[Win]::GetWindowRect($h, [ref]$r) | Out-Null
$cx = [int](($r.L + $r.R) / 2); $cy = [int](($r.T + $r.B) / 2)
[Win]::SetCursorPos($cx, $cy) | Out-Null
Start-Sleep -Milliseconds 300
[Win]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)  # down
[Win]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)  # up
Start-Sleep -Seconds 12   # sim runs: forage + dig visible

# capture the window client area
[Win]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.R - $r.L; $ht = $r.B - $r.T
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.L, $r.T, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
$bmp.Save("$out\game_live.png", [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()

Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Write-Output "saved $out\game_live.png ($w x $ht)"
