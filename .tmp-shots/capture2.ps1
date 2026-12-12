Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win2 {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool repaint);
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

$h = $p.MainWindowHandle
[Win2]::MoveWindow($h, 100, 50, 1296, 759, $true) | Out-Null
[Win2]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 800

# click center = take command (title overlay)
$r = New-Object Win2+RECT
[Win2]::GetWindowRect($h, [ref]$r) | Out-Null
$cx = [int](($r.L + $r.R) / 2); $cy = [int](($r.T + $r.B) / 2)
[Win2]::SetCursorPos($cx, $cy) | Out-Null
Start-Sleep -Milliseconds 200
[Win2]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
[Win2]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
Start-Sleep -Seconds 20   # sim runs: forage + dig

# refocus + capture
[Win2]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 800
[Win2]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.R - $r.L; $ht = $r.B - $r.T
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.L, $r.T, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
$bmp.Save("$out\game_live2.png", [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()

Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Write-Output "saved ($w x $ht)"
