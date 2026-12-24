param([Parameter(Mandatory=$true)][int]$BiliProcessId)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
[ComImport,Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] public class BiliMeterEnumerator {}
[ComImport,Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliMeterDevices {
 [PreserveSig] int EnumAudioEndpoints(int flow,uint state,out IntPtr devices);
 [PreserveSig] int GetDefaultAudioEndpoint(int flow,int role,out BiliMeterDevice device);
}
[ComImport,Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliMeterDevice {
 [PreserveSig] int Activate(ref Guid iid,uint context,IntPtr parameters,[MarshalAs(UnmanagedType.IUnknown)] out object result);
}
[ComImport,Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliSessionManager {
 [PreserveSig] int GetAudioSessionControl(IntPtr guid,uint flags,out IntPtr session);
 [PreserveSig] int GetSimpleAudioVolume(IntPtr guid,uint flags,out IntPtr volume);
 [PreserveSig] int GetSessionEnumerator(out BiliSessionEnumerator sessions);
}
[ComImport,Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliSessionEnumerator {
 [PreserveSig] int GetCount(out int count);
 [PreserveSig] int GetSession(int index,[MarshalAs(UnmanagedType.IUnknown)] out object session);
}
[ComImport,Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliSessionControl {
 [PreserveSig] int GetState(out int state);
 [PreserveSig] int GetDisplayName(out IntPtr name);
 [PreserveSig] int SetDisplayName(IntPtr name,IntPtr context);
 [PreserveSig] int GetIconPath(out IntPtr path);
 [PreserveSig] int SetIconPath(IntPtr path,IntPtr context);
 [PreserveSig] int GetGroupingParam(out Guid guid);
 [PreserveSig] int SetGroupingParam(ref Guid guid,IntPtr context);
 [PreserveSig] int RegisterAudioSessionNotification(IntPtr notification);
 [PreserveSig] int UnregisterAudioSessionNotification(IntPtr notification);
 [PreserveSig] int GetSessionIdentifier(out IntPtr id);
 [PreserveSig] int GetSessionInstanceIdentifier(out IntPtr id);
 [PreserveSig] int GetProcessId(out uint id);
}
[ComImport,Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface BiliSessionMeter {
 [PreserveSig] int GetPeakValue(out float peak);
}
public static class BiliProcessMeter {
 public static float[] Read(int pid,out bool found,out int endpointHresult) {
  found=false;
  BiliMeterDevice device; var devices=(BiliMeterDevices)new BiliMeterEnumerator();
  endpointHresult=devices.GetDefaultAudioEndpoint(0,0,out device);
  if(endpointHresult!=0)return new float[0];
  Guid iid=typeof(BiliSessionManager).GUID; object manager;
  Marshal.ThrowExceptionForHR(device.Activate(ref iid,23,IntPtr.Zero,out manager));
  BiliSessionEnumerator sessions; Marshal.ThrowExceptionForHR(((BiliSessionManager)manager).GetSessionEnumerator(out sessions));
  int count; sessions.GetCount(out count);
  for(int i=0;i<count;i++){
   object raw; sessions.GetSession(i,out raw); var control=(BiliSessionControl)raw;
   uint owner;control.GetProcessId(out owner);if(owner!=(uint)pid)continue;
   var meter=(BiliSessionMeter)raw;var values=new float[10];found=true;
   for(int sample=0;sample<values.Length;sample++){meter.GetPeakValue(out values[sample]);Thread.Sleep(50);}
   return values;
  }
  return new float[10];
 }
}
'@
$biliFound = $false
$biliEndpointHresult = 0
$biliSamples = [BiliProcessMeter]::Read($BiliProcessId, [ref]$biliFound, [ref]$biliEndpointHresult)
@{ scope = 'Windows Core Audio process session'; process = $BiliProcessId; endpointAvailable = ($biliEndpointHresult -eq 0); defaultEndpointHresult = $biliEndpointHresult; sessionFound = $biliFound; maxPeak = ($biliSamples | Measure-Object -Maximum).Maximum; samples = $biliSamples } | ConvertTo-Json
