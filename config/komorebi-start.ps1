# Runs elevated (Task Scheduler "Komorebi") so komorebi can tile elevated windows (HWiNFO, MSI Afterburner).
# shortcut: komorebi's AF_UNIX socket is unusable inside %LOCALAPPDATA% on this Windows build (connect = os error 10022) and a used socket file can't be deleted (os error 1920),
# so %LOCALAPPDATA%\komorebi is a junction to a fresh folder under ~\komorebi-data on every start. The junction must be created by this elevated script:
# an elevated komorebi does not follow a junction made by an unelevated process. Old folders pile up; delete them by hand if they bother you.
$link = "$env:LOCALAPPDATA\komorebi"
$log = "$env:USERPROFILE\komorebi-start.log"
$k = "C:\Program Files\komorebi\bin\komorebic.exe"
"$(Get-Date -Format s) start" | Out-File $log

# Restore the saved HWiNFO settings (Shared Memory Support on, for the bar's CPU temperature) before HWiNFO starts; it rewrites its INI on exit.
# shortcut: if HWiNFO already started from the Startup folder before this runs, it keeps its own settings until its next launch.
Copy-Item "$env:USERPROFILE\hwinfo-config\HWiNFO64.INI" "C:\Program Files\HWiNFO64\HWiNFO64.INI" -Force -ErrorAction SilentlyContinue
# HWiNFO starts from its own elevated "HWiNFO" task (5s after logon); delay it so komorebi is up and tiles it. Needs admin, hence done here (idempotent).
try {
  $hw = Get-ScheduledTask -TaskName HWiNFO -ErrorAction Stop
  if ($hw.Triggers[0].Delay -ne 'PT45S') { $hw.Triggers[0].Delay = 'PT45S'; Set-ScheduledTask -TaskName HWiNFO -Trigger $hw.Triggers -ErrorAction Stop | Out-Null; "hwinfo task delay set to 45s" | Out-File $log -Append }
} catch { "hwinfo delay failed: $_" | Out-File $log -Append }
# HWiNFO only opens its shared memory (the bar's CPU temperature) at launch: if it is already running without it (INI changed after it started), restart it once.
if (Get-Process HWiNFO64 -ErrorAction SilentlyContinue) {
  try { [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting('Global\HWiNFO_SENS_SM2', [IO.MemoryMappedFiles.MemoryMappedFileRights]::Read).Dispose() }
  catch { Stop-Process -Name HWiNFO64 -Force -ErrorAction SilentlyContinue; Start-Sleep 3; Start-ScheduledTask -TaskName HWiNFO; "restarted hwinfo for shared memory" | Out-File $log -Append }
}

Add-Type 'using System;using System.Runtime.InteropServices;public class Nat{[StructLayout(LayoutKind.Sequential)]public struct R{public int L,T,Rt,B;}[DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out R r);[DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);[DllImport("user32.dll")]public static extern void keybd_event(byte v,byte s,int f,int e);[DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string t);[DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);[DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);}'

Add-Type @"
using System;using System.Text;using System.Collections.Generic;using System.Runtime.InteropServices;
public class Rst{public delegate bool CB(IntPtr h,IntPtr l);[DllImport("user32.dll")]static extern bool EnumWindows(CB c,IntPtr l);[DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);[DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);[DllImport("user32.dll")]static extern bool IsIconic(IntPtr h);[DllImport("user32.dll")]static extern bool ShowWindow(IntPtr h,int c);[DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
public static int RestoreMinimized(uint[] pids){int n=0;EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);if(Array.IndexOf(pids,p)>=0&&IsWindowVisible(h)&&IsIconic(h)){var t=new StringBuilder(8);if(GetWindowText(h,t,8)>0){ShowWindow(h,9);n++;}}return true;},IntPtr.Zero);return n;}}
"@
Add-Type @"
using System;using System.Runtime.InteropServices;
public class Unc{public delegate bool CB(IntPtr h,IntPtr l);[DllImport("user32.dll")]static extern bool EnumWindows(CB c,IntPtr l);[DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);[DllImport("dwmapi.dll")]static extern int DwmGetWindowAttribute(IntPtr h,int a,out int v,int s);[DllImport("dwmapi.dll")]static extern int DwmSetWindowAttribute(IntPtr h,int a,ref int v,int s);
public static int UncloakAll(){int n=0;EnumWindows((h,l)=>{int c=0;if(IsWindowVisible(h)&&DwmGetWindowAttribute(h,14,out c,4)==0&&c==2){int z=0;if(DwmSetWindowAttribute(h,13,ref z,4)==0)n++;}return true;},IntPtr.Zero);return n;}}
"@
# Wait for the real taskbar so tray icons (Focusrite, the bar's tray) don't race explorer at login.
for ($i = 0; $i -lt 60 -and [Nat]::FindWindow('Shell_TrayWnd', $null) -eq [IntPtr]::Zero; $i++) { Start-Sleep 1 }
Start-Sleep 5

# Graceful stop first: it uncloaks windows komorebi hid (a killed komorebi leaves them cloaked, i.e. invisible).
& $k stop --whkd --bar 2>&1 | Out-Null
Start-Sleep 2
Stop-Process -Name komorebi, komorebi-bar, whkd -Force -ErrorAction SilentlyContinue
Start-Sleep 2
# A killed komorebi leaves the windows it hid cloaked (invisible, and the new komorebi doesn't know them); uncloak them now that komorebi is stopped.
"uncloaked $([Unc]::UncloakAll()) stale-hidden window(s)" | Out-File $log -Append
if (Test-Path $link) {
  if ((Get-Item $link -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { cmd /c "rmdir `"$link`"" 2>&1 | Out-File $log -Append }
  else { Rename-Item $link "komorebi.stale.$(Get-Date -Format yyyyMMddHHmmss)" }
}
$target = "$env:USERPROFILE\komorebi-data\$(Get-Date -Format yyyyMMddHHmmss)"
New-Item -ItemType Directory -Force $target | Out-Null
try { New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop | Out-Null } catch { "junction failed: $_" | Out-File $log -Append }
"target $target" | Out-File $log -Append
& $k start --whkd | Out-Null
# Patched komorebi-bar (fork GuyliandeJong/komorebi, branch bar-follow-global-focus): its focused-window widget follows focus across monitors.
Start-Sleep 8
# Deploy the newest local build (the old bar was killed above, so the file is free).
Copy-Item "$env:USERPROFILE\komorebi-src\target\release\komorebi-bar.exe" "$env:USERPROFILE\komorebi-bar-patched\komorebi-bar.exe" -Force -ErrorAction SilentlyContinue
Start-Process "$env:USERPROFILE\komorebi-bar-patched\komorebi-bar.exe" -ArgumentList "--config", "$env:USERPROFILE\komorebi.bar.json" -WindowStyle Hidden -RedirectStandardError "$env:USERPROFILE\komorebi-bar-err.log" -RedirectStandardOutput "$env:USERPROFILE\komorebi-bar-out.log"

# FaderDeck often starts hidden (--wait-for-voicemeeter); launching it again just shows its window. Start unelevated via explorer.
$fd = "$env:LOCALAPPDATA\Programs\FaderDeck\FaderDeck.exe"
# A minimized window can't be tiled: restore it, and only count it once it is visible and not minimized.
function Get-Win($name) {
  $h = (Get-Process $name -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1).MainWindowHandle
  if ($h -and [Nat]::IsIconic($h)) { [void][Nat]::ShowWindow($h, 9); Start-Sleep 1 }
  if ($h -and [Nat]::IsWindowVisible($h) -and -not [Nat]::IsIconic($h)) { return $h }
}
$t0 = Get-Date; $last = $t0
while (-not (Get-Win 'FaderDeck') -and ((Get-Date) - $t0).TotalSeconds -lt 150) {
  if (((Get-Date) - $last).TotalSeconds -ge 30 -or $last -eq $t0 -and ((Get-Date) - $t0).TotalSeconds -ge 20) { explorer.exe $fd; $last = Get-Date; "launched faderdeck again" | Out-File $log -Append }
  [void](Get-Win 'brave')   # Brave opens minimized during this wait; Get-Win restores it so it tiles right away instead of after FaderDeck is up
  Start-Sleep 3
}

# Focusrite Notifier is started here (not at login) so it can't race the taskbar; its HKLM Run entry is disabled for this user.
if (-not (Get-Process 'Focusrite Notifier' -ErrorAction SilentlyContinue)) { explorer.exe "C:\Program Files\Focusrite\Drivers\Focusrite Notifier.exe"; "started focusrite" | Out-File $log -Append }

# Apps in the layout must not stay minimized (a minimized window can't be tiled); restore them, then give komorebi a moment to tile them.
$ids = [uint32[]]@(Get-Process HWiNFO64, MSIAfterburner, FaderDeck, claude, Discord, brave -ErrorAction SilentlyContinue | ForEach-Object Id)
$n = [Rst]::RestoreMinimized($ids); "restored $n minimized window(s)" | Out-File $log -Append
Start-Sleep 5
# Keep the column order: FaderDeck leftmost on its monitor (x>=2560), Claude leftmost on the left monitor (x<0). Columns follow window-open order, which isn't stable.
Start-Sleep 10
function Move-Leftmost($name, $minX, $maxX) {
  for ($n = 0; $n -lt 3; $n++) {
    $h = Get-Win $name; if (-not $h) { return }
    $r = New-Object Nat+R; [void][Nat]::GetWindowRect($h, [ref]$r)
    "$name L=$($r.L)" | Out-File $log -Append
    if ($r.L -lt $minX -or $r.L -gt $maxX) { return }   # not on this monitor, or already leftmost
    [Nat]::keybd_event(0x12,0,0,0); [Nat]::keybd_event(0x12,0,2,0)   # alt tap so SetForegroundWindow is allowed
    [void][Nat]::SetForegroundWindow($h); Start-Sleep 1
    & $k cycle-move previous | Out-Null; Start-Sleep 2
  }
}
Move-Leftmost 'claude' -2500 -1000

# Brave starts from the Startup folder at its own pace and often opens minimized after the one-off restore above; a minimized window can't be tiled.
# Wait (up to 90s) until it has a visible, non-minimized window; Get-Win restores a minimized one as it checks.
# shortcut: 90s is a guess at the slowest login; Brave is the only app watched (Discord/Claude are handled by hand).
$t1 = Get-Date
do {
  $missing = @('brave') | Where-Object { -not (Get-Win $_) }
  if ($missing) { Start-Sleep 5 }
} while ($missing -and ((Get-Date) - $t1).TotalSeconds -lt 90)
"late restore wait: missing=[$($missing -join ',')] after $([int]((Get-Date) - $t1).TotalSeconds)s" | Out-File $log -Append
Start-Sleep 3

# HWiNFO's sensors window (a dialog, Process.MainWindowHandle is 0) is sometimes left untiled at its saved position over the bar. Adopt it, then put it between FaderDeck and Afterburner.
Add-Type @"
using System;using System.Text;using System.Runtime.InteropServices;
public class Fh{public delegate bool CB(IntPtr h,IntPtr l);[DllImport("user32.dll")]static extern bool EnumWindows(CB c,IntPtr l);[DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);[DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);[DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
public static IntPtr Find(uint pid){IntPtr r=IntPtr.Zero;EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);var t=new StringBuilder(40);GetWindowText(h,t,40);if(p==pid&&IsWindowVisible(h)&&t.ToString().StartsWith("HWiNFO")){r=h;}return true;},IntPtr.Zero);return r;}}
"@
$hwp = Get-Process HWiNFO64 -ErrorAction SilentlyContinue | Select-Object -First 1
if ($hwp) {
  $hw = [Fh]::Find([uint32]$hwp.Id)
  if ($hw -ne [IntPtr]::Zero) {
    $r = New-Object Nat+R; [void][Nat]::GetWindowRect($hw, [ref]$r)
    "HWiNFO window L=$($r.L) T=$($r.T)" | Out-File $log -Append
    if ((& $k state | Out-String) -notmatch 'HWiNFO64\.EXE') {   # ask komorebi whether it manages the window; position can't tell (its saved spot can equal a tile's)
      [Nat]::keybd_event(0x12,0,0,0); [Nat]::keybd_event(0x12,0,2,0)
      [void][Nat]::SetForegroundWindow($hw); Start-Sleep 1
      & $k manage | Out-Null; Start-Sleep 2
      & $k cycle-move previous | Out-Null; Start-Sleep 2
      "adopted HWiNFO window" | Out-File $log -Append
    }
  }
}

# Bottom-right monitor order, left to right: FaderDeck | HWiNFO | MSI Afterburner (columns follow window-open order, which isn't stable).
# shortcut: assumes all three are tiled on that monitor (x>=2600); a missing one is skipped, 4 moves max per window.
function Get-L($h) { $r = New-Object Nat+R; [void][Nat]::GetWindowRect($h, [ref]$r); $r.L }
$row = @({ Get-Win 'FaderDeck' }, { $p = Get-Process HWiNFO64 -ErrorAction SilentlyContinue | Select-Object -First 1; if ($p) { [Fh]::Find([uint32]$p.Id) } }, { Get-Win 'MSIAfterburner' })
for ($i = 0; $i -lt $row.Count - 1; $i++) {
  for ($n = 0; $n -lt 4; $n++) {
    $h = & $row[$i]; if (-not $h -or $h -eq [IntPtr]::Zero) { break }
    $l = Get-L $h; if ($l -lt 2500) { break }
    $later = @($row[($i + 1)..($row.Count - 1)] | ForEach-Object { $x = & $_; if ($x -and $x -ne [IntPtr]::Zero) { Get-L $x } })
    "row order: item $i L=$l later=$($later -join ',')" | Out-File $log -Append
    if (-not ($later | Where-Object { $_ -ge 2500 -and $_ -lt $l })) { break }
    [Nat]::keybd_event(0x12,0,0,0); [Nat]::keybd_event(0x12,0,2,0)
    [void][Nat]::SetForegroundWindow($h); Start-Sleep 1
    & $k cycle-move previous | Out-Null; Start-Sleep 2
    "row order: moved item $i (L=$l)" | Out-File $log -Append
  }
}

# Re-apply the layout once everything is in place (ignored windows no longer take space).
# Ignore rules only apply to windows seen after startup; reloading re-evaluates the ones already open (Teams, PowerToys Settings).
& $k reload-configuration | Out-Null
# The static config applies per-monitor layouts in komorebi's own monitor order, which isn't the display_index_preferences order, so Columns can land on the wrong screen. Set them by final index.
# shortcut: hardcodes monitors 1 (left, BSP) and 2 (FaderDeck, Columns 0.51/0.29); update if the monitor layout changes.
& $k workspace-layout 1 0 bsp | Out-Null
& $k workspace-layout 2 0 columns | Out-Null
$fdw = Get-Win 'FaderDeck'
if ($fdw) {
  [Nat]::keybd_event(0x12,0,0,0); [Nat]::keybd_event(0x12,0,2,0)
  [void][Nat]::SetForegroundWindow($fdw); Start-Sleep 1
  & $k layout-ratios --columns 0.51 0.29 | Out-Null
}
Start-Sleep 6
& $k retile | Out-Null
# Snapshot of komorebi's own view of the layout, for debugging misplacements (overwritten each login).
Start-Sleep 3; & $k state | Out-File "$env:USERPROFILE\komorebi-state-last.json" -Encoding utf8




