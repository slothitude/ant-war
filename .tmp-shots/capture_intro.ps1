Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win3 {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public struct RECT { public int L, T, R, B; }
}
"@

$exe = "C:\Users\aaron\Desktop\ants\build\ANT_WAR.exe"
$out = "C:\Users\aaron\Desktop\ants\.tmp-shots"
$p = Start-Process -FilePath $exe -PassThru

function Snap($name) {
  $h = $p.MainWindowHandle
  [Win3]::SetForegroundWindow($h) | Out-Null
  Start-Sleep -Milliseconds 700
  $r = New-Object Win3+RECT
  [Win3]::GetWindowRect($h, [ref]$r) | Out-Null
  $w = $r.R - $r.L; $ht = $r.B - $r.T
  if ($w -lt 400 -or $ht -lt 300) { return }
  $bmp = New-Object System.Drawing.Bitmap($w, $ht)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r.L, $r.T, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
  $bmp.Save("$out\$name.png", [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  Write-Output "saved $name ($w x $ht)"
}

Start-Sleep -Seconds 3;  Snap "intro_p1"
Start-Sleep -Seconds 5;  Snap "intro_p2"
Start-Sleep -Seconds 5;  Snap "intro_p3"
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
