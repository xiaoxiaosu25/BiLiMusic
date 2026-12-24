param([Parameter(Mandatory=$true)][int]$BiliProcessId, [switch]$MediaToggle)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$PSStyle.OutputRendering = 'PlainText'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class BiliInput {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct MOUSE { public int X,Y; public uint Data,Flags,Time; public UIntPtr Extra; }
  [StructLayout(LayoutKind.Sequential)] public struct KEY { public ushort Vk,Scan; public uint Flags,Time; public UIntPtr Extra; }
  [StructLayout(LayoutKind.Explicit, Size=40)] public struct INPUT { [FieldOffset(0)] public uint Type; [FieldOffset(8)] public MOUSE Mouse; [FieldOffset(8)] public KEY Key; }
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h,StringBuilder s,int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll",SetLastError=true)] public static extern uint SendInput(uint n,INPUT[] inputs,int size);
  [DllImport("user32.dll",SetLastError=true)] public static extern IntPtr OpenInputDesktop(uint flags,bool inherit,uint access);
  [DllImport("user32.dll")] public static extern bool CloseDesktop(IntPtr desktop);
  [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool GetUserObjectInformation(IntPtr handle,int index,StringBuilder name,uint size,out uint needed);
  [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h,IntPtr dc);
  [DllImport("gdi32.dll")] public static extern uint GetPixel(IntPtr dc,int x,int y);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public static IntPtr Find(int id,string className) {
    IntPtr result=IntPtr.Zero;
    EnumWindows((h,l)=>{uint pid;GetWindowThreadProcessId(h,out pid);if(pid==(uint)id&&IsWindowVisible(h)){var name=new StringBuilder(200);GetClassName(h,name,200);if(name.ToString()==className){result=h;return false;}}return true;},IntPtr.Zero);
    return result;
  }
  public static string InputDesktop() {
    var desktop=OpenInputDesktop(0,false,1);
    if(desktop==IntPtr.Zero)return "unavailable; Win32="+Marshal.GetLastWin32Error();
    try {uint needed;var name=new StringBuilder(256);return GetUserObjectInformation(desktop,2,name,512,out needed)?name.ToString():"unavailable; Win32="+Marshal.GetLastWin32Error();}
    finally {CloseDesktop(desktop);}
  }
  public static int InputAccess() {
    var input=new INPUT{Type=0,Mouse=new MOUSE{Flags=1}};
    return SendInput(1,new[]{input},Marshal.SizeOf<INPUT>())==1?0:Marshal.GetLastWin32Error();
  }
  public static void MouseButton(bool down){var input=new INPUT{Type=0,Mouse=new MOUSE{Flags=down?2u:4u}};if(SendInput(1,new[]{input},Marshal.SizeOf<INPUT>())!=1)throw new Exception("SendInput mouse failed; Win32="+Marshal.GetLastWin32Error()+"; input desktop="+InputDesktop());}
  public static void MediaKey(bool down){var input=new INPUT{Type=1,Key=new KEY{Vk=0xB3,Flags=down?0u:2u}};if(SendInput(1,new[]{input},Marshal.SizeOf<INPUT>())!=1)throw new Exception("SendInput media key failed; Win32="+Marshal.GetLastWin32Error()+"; input desktop="+InputDesktop());}
}
'@
$biliDesktop = [BiliInput]::InputDesktop()
$biliTarget = [BiliInput]::Find($BiliProcessId, $(if ($MediaToggle) { 'FLUTTER_RUNNER_WIN32_WINDOW' } else { 'BiLiMusicLyrics' }))
if ($biliTarget -eq [IntPtr]::Zero) { throw 'The isolated target HWND is not visible' }
$biliInputError = $(if ($biliDesktop -eq 'Default') { [BiliInput]::InputAccess() } else { -1 })
if ($biliInputError -ne 0) {
  @{ status = 'unavailable'; success = $false; input = 'Windows SendInput'; inputDesktop = $biliDesktop; win32Error = $biliInputError; reason = 'Windows denied input injection in this session'; targetProcess = $BiliProcessId; physicalHardware = 'not verified' } | ConvertTo-Json
  exit 0
}
if ($MediaToggle) {
  $biliMain = [BiliInput]::Find($BiliProcessId, 'FLUTTER_RUNNER_WIN32_WINDOW')
  if ($biliMain -ne [IntPtr]::Zero) { [BiliInput]::SetForegroundWindow($biliMain) | Out-Null }
  Start-Sleep -Milliseconds 100
  [BiliInput]::MediaKey($true)
  [BiliInput]::MediaKey($false)
  @{ status = 'injected'; input = 'Windows SendInput VK_MEDIA_PLAY_PAUSE'; physicalHardware = 'not verified'; targetProcess = $BiliProcessId } | ConvertTo-Json
  exit 0
}
$biliWindow = [BiliInput]::Find($BiliProcessId, 'BiLiMusicLyrics')
if ($biliWindow -eq [IntPtr]::Zero) { throw 'The isolated native lyrics HWND is not visible' }
$biliBefore = [BiliInput+RECT]::new()
$biliClient = [BiliInput+RECT]::new()
$biliCursor = [BiliInput+POINT]::new()
[BiliInput]::GetWindowRect($biliWindow, [ref]$biliBefore) | Out-Null
[BiliInput]::GetClientRect($biliWindow, [ref]$biliClient) | Out-Null
[BiliInput]::GetCursorPos([ref]$biliCursor) | Out-Null
$biliDc = [BiliInput]::GetDC($biliWindow)
$biliHotX = -1; $biliHotY = -1
try {
  for ($biliY = [int]($biliClient.Bottom * 0.42); $biliY -lt [int]($biliClient.Bottom * 0.70) -and $biliHotX -lt 0; $biliY += 2) {
    for ($biliX = 24; $biliX -lt $biliClient.Right - 24; $biliX += 2) {
      $biliPixel = [BiliInput]::GetPixel($biliDc, $biliX, $biliY)
      if ($biliPixel -ne [uint32]::MaxValue -and (($biliPixel -band 255) -gt 170 -or (($biliPixel -shr 8) -band 255) -gt 170)) { $biliHotX = $biliX; $biliHotY = $biliY; break }
    }
  }
} finally { [BiliInput]::ReleaseDC($biliWindow, $biliDc) | Out-Null }
if ($biliHotX -lt 0) { throw 'No rendered lyric glyph was available for native dragging' }
$biliStartX = $biliBefore.Left + $biliHotX
$biliStartY = $biliBefore.Top + $biliHotY
try {
  [BiliInput]::SetCursorPos($biliStartX, $biliStartY) | Out-Null
  Start-Sleep -Milliseconds 100
  [BiliInput]::MouseButton($true)
  Start-Sleep -Milliseconds 120
  for ($biliStep=1; $biliStep -le 6; $biliStep++) {
    [BiliInput]::SetCursorPos($biliStartX + $biliStep * 10, $biliStartY - $biliStep * 5) | Out-Null
    Start-Sleep -Milliseconds 50
  }
  try { [BiliInput]::MouseButton($false) } catch { }
  Start-Sleep -Milliseconds 200
} finally {
  [BiliInput]::MouseButton($false)
  [BiliInput]::SetCursorPos($biliCursor.X, $biliCursor.Y) | Out-Null
}
$biliAfter = [BiliInput+RECT]::new()
[BiliInput]::GetWindowRect($biliWindow, [ref]$biliAfter) | Out-Null
$biliDx = $biliAfter.Left - $biliBefore.Left
$biliDy = $biliAfter.Top - $biliBefore.Top
@{ status = 'injected'; input = 'Windows SendInput and native caption dragging'; targetProcess = $BiliProcessId; requestedPhysicalPixels = @(60,-30); observedPhysicalPixels = @($biliDx,$biliDy); success = ([Math]::Abs($biliDx - 60) -le 3 -and [Math]::Abs($biliDy + 30) -le 3); physicalHardware = 'not verified' } | ConvertTo-Json
