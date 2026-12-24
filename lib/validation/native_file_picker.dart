import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Enter a generated test file in this process's native Windows file dialog.
/// It sends Windows control messages only to this process's native dialog.
/// Foreground activation can be denied in a remote desktop session.
Future<Process> enterVerificationFilePicker(String filename) {
  final path = filename.replaceAll("'", "''");
  final script =
      r'''
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class BiliPickerProbe {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint process);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder name, int size);
 public delegate bool WindowCallback(IntPtr h, IntPtr data);
 [DllImport("user32.dll")] public static extern bool EnumWindows(WindowCallback callback, IntPtr data);
 [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, WindowCallback callback, IntPtr data);
 [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr parent, int id);
 [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left,top,right,bottom; }
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect rect);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint message, IntPtr word, string text);
 [DllImport("user32.dll", EntryPoint="SendMessageW")] public static extern IntPtr Command(IntPtr h, uint message, IntPtr word, IntPtr data);
 [DllImport("user32.dll", EntryPoint="SendMessageW", CharSet=CharSet.Unicode)] public static extern IntPtr ReadText(IntPtr h, uint message, IntPtr word, StringBuilder text);
 public static string ClassName(IntPtr h) { var name=new StringBuilder(64); GetClassName(h,name,64); return name.ToString(); }
 public static bool Owns(IntPtr h, uint expected) { uint process; GetWindowThreadProcessId(h,out process); return process==expected && ClassName(h)=="#32770"; }
 public static IntPtr FindPicker(uint expected) { IntPtr found=IntPtr.Zero; EnumWindows((h,data)=>{ uint process; GetWindowThreadProcessId(h,out process); var name=new StringBuilder(64); GetClassName(h,name,64); if(process==expected && name.ToString()=="#32770") { found=h; return false; } return true; },IntPtr.Zero); return found; }
 public static string OwnedClasses(uint expected) { var result=new StringBuilder(); EnumWindows((h,data)=>{ uint process; GetWindowThreadProcessId(h,out process); if(process==expected) { var name=new StringBuilder(64); GetClassName(h,name,64); result.Append(name).Append(';'); } return true; },IntPtr.Zero); return result.ToString(); }
 public static IntPtr FilenameEdit(IntPtr dialog) {
  var named=GetDlgItem(dialog,1148);
  if(ClassName(named)=="Edit") return named;
  IntPtr found=IntPtr.Zero; int top=int.MinValue;
  EnumChildWindows(dialog,(h,data)=>{ if(ClassName(h)=="Edit" && IsWindowVisible(h)) { Rect rect; GetWindowRect(h,out rect); if(rect.top>top) { found=h; top=rect.top; } } return true; },IntPtr.Zero);
  return found;
 }
 public static bool EnterFile(IntPtr dialog, uint expected, string filename) {
  if(!Owns(dialog,expected)) return false;
  var edit=FilenameEdit(dialog); if(edit==IntPtr.Zero) return false;
  uint process; GetWindowThreadProcessId(edit,out process); if(process!=expected) return false;
	  // EM_REPLACESEL emits the edit notifications used by the modern shell
	  // dialog to update IFileSaveDialog's selected name. WM_SETTEXT alone can
	  // leave its cached default filename unchanged even when the edit reads back.
	  Command(edit,0x00B1,IntPtr.Zero,new IntPtr(-1));
	  SendMessage(edit,0x00C2,new IntPtr(1),filename);
  var text=new StringBuilder(filename.Length+2); ReadText(edit,0x000D,new IntPtr(text.Capacity),text);
  if(text.ToString()!=filename) return false;
	  var accept=GetDlgItem(dialog,1);
	  if(accept==IntPtr.Zero) return false;
	  Command(accept,0x00F5,IntPtr.Zero,IntPtr.Zero);
  return true;
 }
}
'@
$biliExpectedProcess = [uint32]__PROCESS__
$biliFile = '__FILE__'
$biliDeadline = [DateTime]::UtcNow.AddSeconds(20)
while ([DateTime]::UtcNow -lt $biliDeadline) {
 $biliPicker = [BiliPickerProbe]::FindPicker($biliExpectedProcess)
 if ($biliPicker -ne [IntPtr]::Zero -and [BiliPickerProbe]::EnterFile($biliPicker,$biliExpectedProcess,$biliFile)) {
  for ($biliAttempt=0; $biliAttempt -lt 50; $biliAttempt++) {
   if (-not [BiliPickerProbe]::IsWindow($biliPicker)) { Write-Output 'native-picker-completed-owned-dialog-messages'; exit 0 }
   Start-Sleep -Milliseconds 100
  }
  [BiliPickerProbe]::Command($biliPicker,0x0111,[IntPtr]2,[IntPtr]::Zero) | Out-Null
  [Console]::Error.WriteLine('Native picker did not accept the generated image'); exit 1
 }
 Start-Sleep -Milliseconds 100
}
[Console]::Error.WriteLine('Native picker did not expose its filename control; owned windows: ' + [BiliPickerProbe]::OwnedClasses($biliExpectedProcess)); exit 1
'''
          .replaceAll('__PROCESS__', '$pid')
          .replaceAll('__FILE__', path);
  final encoded = ByteData(script.length * 2);
  for (var i = 0; i < script.length; i++) {
    encoded.setUint16(i * 2, script.codeUnitAt(i), Endian.little);
  }
  return Process.start('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-OutputFormat',
    'Text',
    '-EncodedCommand',
    base64Encode(encoded.buffer.asUint8List()),
  ]);
}
