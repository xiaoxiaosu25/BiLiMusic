param([string]$EvidenceDirectory)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[ComImport,Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] public class BiliAudioEnumerator {}
[ComImport,Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliAudioDevices {
 [PreserveSig] int EnumAudioEndpoints(int flow,uint state,out BiliAudioCollection devices);
 [PreserveSig] int GetDefaultAudioEndpoint(int flow,int role,out BiliAudioDevice device);
}
[ComImport,Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliAudioCollection {
 [PreserveSig] int GetCount(out uint count);
 [PreserveSig] int Item(uint index,out BiliAudioDevice device);
}
[ComImport,Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliAudioDevice {
 [PreserveSig] int Activate(ref Guid iid,uint context,IntPtr parameters,out IntPtr result);
 [PreserveSig] int OpenPropertyStore(uint access,out IntPtr properties);
 [PreserveSig] int GetId(out IntPtr id);
 [PreserveSig] int GetState(out uint state);
}
public static class BiliDeviceProbe {
 public static object[] Read() {
  var devices=(BiliAudioDevices)new BiliAudioEnumerator();
  BiliAudioCollection collection;uint count=0;
  int enumerate=devices.EnumAudioEndpoints(0,1,out collection);
  if(enumerate==0)collection.GetCount(out count);
  BiliAudioDevice current;int defaultResult=devices.GetDefaultAudioEndpoint(0,0,out current);
  uint state=0;if(defaultResult==0)current.GetState(out state);
  return new object[]{count,enumerate,defaultResult,state};
 }
}
'@
$biliResult = [BiliDeviceProbe]::Read()
$biliReaders = @(Get-Process Narrator,nvda -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName)
$biliRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$biliDeclaration = Get-Content (Join-Path $biliRoot 'workspace.paths.json') -Raw | ConvertFrom-Json
$biliArtifacts = [IO.Path]::GetFullPath((Join-Path $biliRoot $biliDeclaration.paths.artifacts))
if (-not $EvidenceDirectory) { $EvidenceDirectory = Join-Path $biliArtifacts 'windows-batch5/verification' }
$biliEvidenceDirectory = [IO.Path]::GetFullPath($EvidenceDirectory)
if (-not $biliEvidenceDirectory.StartsWith($biliArtifacts.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Device evidence must stay within declared artifacts'
}
$biliReport = Join-Path $biliEvidenceDirectory 'windows-devices.json'
New-Item -ItemType Directory -Force -Path (Split-Path $biliReport) | Out-Null
$biliEvidence = @{
  phase = 'windows-device-probe'; platform = 'windows'; machine = [Environment]::MachineName; os = [Environment]::OSVersion.VersionString
  audio = @{ activeRenderEndpoints = $biliResult[0]; enumerationHresult = $biliResult[1]; defaultEndpointHresult = $biliResult[2]; defaultEndpointState = $biliResult[3]; actualSoundOutput = $(if ($biliResult[0] -eq 0) { 'unavailable: no active Windows Core Audio render endpoint' } else { 'requires actual output/listening validation' }) }
  physicalMediaKeys = 'not verified; Windows SendInput result is recorded separately in playback-check'
  screenReader = @{ running = $biliReaders; result = 'not verified; native capture isolates external MSAA/UIA, ordinary smoke remains separate' }
  checkedAt = [DateTime]::UtcNow.ToString('o')
  displayAdapters = @(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,DriverDate,Status)
}
$biliEvidence | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $biliReport -Encoding utf8
$biliEvidence | ConvertTo-Json -Depth 8
