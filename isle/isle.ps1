# Isle Lite - dynamic island для Windows 10/11. Один файл, без установки.
# Запуск: powershell -NoProfile -ExecutionPolicy Bypass -STA -File isle.ps1

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# только один экземпляр
$script:isleMutex = New-Object System.Threading.Mutex($false, 'Local\IsleLiteSingleInstance')
if (-not $script:isleMutex.WaitOne(0)) { exit }
Add-Type -AssemblyName System.Runtime.WindowsRuntime

# ---------- нативная часть (компилируется один раз и кэшируется -> быстрый старт) ----------
$src = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
  int f(); int g(); int h(); int i();
  int SetMasterVolumeLevelScalar(float fLevel, Guid pguidEventContext);
  int j();
  int GetMasterVolumeLevelScalar(out float pfLevel);
  int k(); int l(); int m(); int n();
  int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, Guid pguidEventContext);
  int GetMute(out bool pbMute);
}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { int Activate(ref Guid id, int clsCtx, int activationParams, out IAudioEndpointVolume aev); int OpenPropertyStore(int access, out IntPtr props); int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id); }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int f(); int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint); }
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorComObject { }

public class Audio {
  static List<IAudioEndpointVolume> All() {
    var e = new MMDeviceEnumeratorComObject() as IMMDeviceEnumerator;
    var ids = new List<string>();
    var res = new List<IAudioEndpointVolume>();
    foreach (int role in new int[] { 0, 1, 2 }) {
      IMMDevice d = null;
      if (e.GetDefaultAudioEndpoint(0, role, out d) != 0 || d == null) continue;
      string id = null;
      d.GetId(out id);
      if (ids.Contains(id)) continue;
      ids.Add(id);
      IAudioEndpointVolume v = null;
      var g = typeof(IAudioEndpointVolume).GUID;
      if (d.Activate(ref g, 23, 0, out v) == 0 && v != null) res.Add(v);
    }
    if (res.Count == 0) throw new InvalidOperationException("no audio endpoint");
    return res;
  }
  public static void Reset() { }
  public static float Volume {
    get { float v = 0; Marshal.ThrowExceptionForHR(All()[0].GetMasterVolumeLevelScalar(out v)); return v; }
    set { foreach (var v in All()) Marshal.ThrowExceptionForHR(v.SetMasterVolumeLevelScalar(value, Guid.Empty)); }
  }
  public static bool Mute {
    get { bool m = false; Marshal.ThrowExceptionForHR(All()[0].GetMute(out m)); return m; }
    set { foreach (var v in All()) Marshal.ThrowExceptionForHR(v.SetMute(value, Guid.Empty)); }
  }
}

public class NativeKeys {
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, int flags, int extra);
  public static void Press(byte vk) { keybd_event(vk, 0, 0, 0); keybd_event(vk, 0, 2, 0); }
}

public class HotKey {
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, int flags, int extra);
  [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint f);
  public static void Awake(bool on) { SetThreadExecutionState(on ? 0x80000003u : 0x80000000u); }
  public static void Chord3(byte a, byte b, byte c) { keybd_event(a, 0, 0, 0); keybd_event(b, 0, 0, 0); keybd_event(c, 0, 0, 0); keybd_event(c, 0, 2, 0); keybd_event(b, 0, 2, 0); keybd_event(a, 0, 2, 0); }
  public static void Chord(byte a, byte b) { keybd_event(a, 0, 0, 0); keybd_event(b, 0, 0, 0); keybd_event(b, 0, 2, 0); keybd_event(a, 0, 2, 0); }
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint thread);
  [DllImport("user32.dll")] static extern short GetKeyState(int vk);
  public static int Lang() { uint pid; IntPtr h = GetForegroundWindow(); if (h == IntPtr.Zero) return 0; uint t = GetWindowThreadProcessId(h, out pid); return (int)((long)GetKeyboardLayout(t) & 0xFFFF); }
  public static bool Caps() { return (GetKeyState(0x14) & 1) != 0; }
  public static bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
  public static void Focus(IntPtr h) { keybd_event(0x12, 0, 0, 0); keybd_event(0x12, 0, 2, 0); SetForegroundWindow(h); }
}

public class Shell {
  [DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);
}

public class WinApi {
  [DllImport("winmm.dll", CharSet = CharSet.Auto)] public static extern int mciSendString(string command, System.Text.StringBuilder ret, int retLen, IntPtr hwnd);
  [DllImport("psapi.dll")] public static extern int EmptyWorkingSet(IntPtr h);
}
"@
# собираем один раз в DLL: дальше запуск без компилятора (быстрее и без лишней памяти)
try {
  $ndir = Join-Path $env:LOCALAPPDATA 'IsleLite'
  if (-not (Test-Path $ndir)) { [void](New-Item -ItemType Directory -Path $ndir -Force) }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $hh = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($src)) | Select-Object -First 6 | ForEach-Object { $_.ToString('x2') })
  $ndll = Join-Path $ndir ('native-' + $hh + '.dll')
  if (Test-Path $ndll) {
    try { Add-Type -Path $ndll -ErrorAction Stop } catch { try { Remove-Item $ndll -Force -ErrorAction SilentlyContinue } catch { } }
  }
  if (-not ('HotKey' -as [type])) {
    try { Add-Type -TypeDefinition $src -OutputAssembly $ndll -ErrorAction Stop } catch { }
    if (-not ('HotKey' -as [type]) -and (Test-Path $ndll)) { try { Add-Type -Path $ndll -ErrorAction Stop } catch { } }
  }
  if ('HotKey' -as [type]) {
    foreach ($old in @(Get-ChildItem -Path $ndir -Filter 'native-*.dll' -ErrorAction SilentlyContinue)) {
      if ($old.FullName -ne $ndll) { try { Remove-Item $old.FullName -Force -ErrorAction SilentlyContinue } catch { } }
    }
  }
} catch { }
if (-not ('HotKey' -as [type])) { Add-Type -TypeDefinition $src }

# ---------- лог и настройки ----------
$dataDir = Join-Path $env:LOCALAPPDATA 'IsleLite'
New-Item -ItemType Directory -Force $dataDir | Out-Null
$script:logFile = Join-Path $dataDir 'log.txt'
function Log($m) {
  try { Add-Content -Path $script:logFile -Value ('{0:HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 } catch { }
}
try { if ((Get-Item $script:logFile -ErrorAction SilentlyContinue).Length -gt 200KB) { Remove-Item $script:logFile -Force } } catch { }
Log 'start'
trap {
  Log ('FATAL: ' + $_.Exception.Message + ' @line ' + $_.InvocationInfo.ScriptLineNumber)
  try { [System.Windows.Forms.MessageBox]::Show(('Isle не запустился:' + [Environment]::NewLine + $_.Exception.Message + [Environment]::NewLine + 'Строка: ' + $_.InvocationInfo.ScriptLineNumber), 'Isle') | Out-Null } catch { }
  break
}

$script:selfPath = $PSCommandPath
$script:appVersion = '0.50.0'
$script:defUpdUrl = 'https://raw.githubusercontent.com/mdoreb70-lab/rmrp/refs/heads/main/isle/version.json'
$script:updAuto = $false
$script:updOne = $false
$cfgFile = Join-Path $dataDir 'settings.json'
$cfg = @{ accent = 'auto'; bg = 'black'; alpha = 100; radius = 22; eyes = 'round'; wave = $true; open = 'hover'; toasts = $true; lyrics = $true; pilllyric = $true; hotkeys = $true; hkmod = 'ca'; top = 6; left = $null; locked = $true; font = 'Segoe UI Variable Text'; lang = $true; plaques = $true; plCaps = $true; plVol = $true; plMute = $true; plPower = $true; plLow = $true; animtab = $true; attract = $true; eyefollow = $true; blink = $true; seconds = $false; player = 'normal'; tint = 'soft'; updurl = ''; shape = 'pill'; theme = 'classic'; karaoke = $true; autoupd = $true; lastver = ''; city = ''; idlehome = $true; uname = ''; lastrec = ''; tintmode = 'tabs'; sidelyr = $false; lyrmode = 'side'; liquid = $true; signals = $true; calm = $false; calmprev = '' }
try {
  if (Test-Path $cfgFile) {
    $j = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($k in @($cfg.Keys)) { if ($null -ne $j.$k) { $cfg[$k] = $j.$k } }
  }
} catch { Log ('settings load: ' + $_.Exception.Message) }
try { if ([string]$cfg.updurl -match 'majkl2313-sys') { $cfg.updurl = '' } } catch { }

# ---------- WinRT: системное медиа ----------
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamReference, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.DataReader, Windows.Storage.Streams, ContentType = WindowsRuntime]
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
function Await($op, $type) {
  $t = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op))
  $null = $t.Wait(-1)
  $t.Result
}
try {
  $null = [Windows.Media.Devices.MediaDevice, Windows.Media.Devices, ContentType = WindowsRuntime]
  $null = [Windows.Media.Devices.AudioDeviceRole, Windows.Media.Devices, ContentType = WindowsRuntime]
  $null = [Windows.Devices.Enumeration.DeviceInformation, Windows.Devices.Enumeration, ContentType = WindowsRuntime]
} catch { }
$mgr = Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])

# ---------- интерфейс ----------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="{x:Null}" Topmost="True" ShowInTaskbar="False"
        ResizeMode="NoResize" ShowActivated="False" Width="620" Height="450" FontFamily="Segoe UI Variable Text, Segoe UI, Segoe UI Emoji">
  <Window.Resources>
    <Style x:Key="B" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#202025"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="13" Padding="{TemplateBinding Padding}" >
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#34343b"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.7"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="T" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#17FFFFFF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#22FFFFFF" BorderThickness="1" CornerRadius="16" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="BorderBrush" Value="#66666f"/>
                <Setter TargetName="bd" Property="RenderTransform">
                  <Setter.Value><ScaleTransform ScaleX="1.04" ScaleY="1.04"/></Setter.Value>
                </Setter>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.75"/>
                <Setter TargetName="bd" Property="RenderTransform">
                  <Setter.Value><ScaleTransform ScaleX="0.97" ScaleY="0.97"/></Setter.Value>
                </Setter>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SFill" TargetType="RepeatButton">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="White"/></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="SGap" TargetType="RepeatButton">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RepeatButton"><Border Height="14" Background="Transparent"/></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="SThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Thumb"><Ellipse Width="12" Height="12" Fill="White"/></ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Slider">
          <Grid Background="Transparent">
            <Border Height="4" CornerRadius="2" Background="#3a3a42" VerticalAlignment="Center"/>
            <Track x:Name="PART_Track" VerticalAlignment="Center">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
              <Track.Thumb><Thumb Style="{StaticResource SThumb}"/></Track.Thumb>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource SGap}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid Background="{x:Null}">
    <Border x:Name="SigGlow" Background="#FF453A" Opacity="0" IsHitTestVisible="False" HorizontalAlignment="Center" VerticalAlignment="Top"
            Width="{Binding ActualWidth, ElementName=Island}" Height="{Binding ActualHeight, ElementName=Island}" CornerRadius="{Binding CornerRadius, ElementName=Island}">
      <Border.Effect><BlurEffect Radius="16"/></Border.Effect>
    </Border>
    <Border x:Name="Island" Background="Black" CornerRadius="22" Width="176" Height="34" BorderThickness="1"
            HorizontalAlignment="Center" VerticalAlignment="Top" ClipToBounds="True" RenderTransformOrigin="0.5,0">
      <Border.BorderBrush>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#42FFFFFF" Offset="0"/><GradientStop Color="#0FFFFFFF" Offset="1"/></LinearGradientBrush>
      </Border.BorderBrush>
      <Border.RenderTransform>
        <TransformGroup><ScaleTransform x:Name="IScale"/><TranslateTransform x:Name="ITrans"/></TransformGroup>
      </Border.RenderTransform>
      <Grid>
        <!-- подсветка цветом обложки -->
        <Border x:Name="Tint" Opacity="0.28" CornerRadius="22" IsHitTestVisible="False"/>
        <Canvas x:Name="WFx" Width="580" Height="420" HorizontalAlignment="Left" VerticalAlignment="Top" IsHitTestVisible="False" ClipToBounds="True" Visibility="Collapsed" Opacity="0"/>

        <!-- капсула -->
        <Grid x:Name="Pill" Height="34" VerticalAlignment="Top" Margin="8,0">
          <Grid Width="34" Height="18" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="6,0,0,0">
            <Border x:Name="EyeL" Width="7" Height="9" Background="White" CornerRadius="4.5" HorizontalAlignment="Left" VerticalAlignment="Center"><Border.RenderTransform><TranslateTransform x:Name="TL"/></Border.RenderTransform></Border>
            <Border x:Name="EyeR" Width="7" Height="9" Background="White" CornerRadius="4.5" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="11,0,0,0"><Border.RenderTransform><TranslateTransform x:Name="TR"/></Border.RenderTransform></Border>
          </Grid>
          <TextBlock x:Name="EmoText" Foreground="White" FontSize="15" FontFamily="Segoe UI Symbol" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="6,0,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="RunTxt" Foreground="#9aa6ff" FontWeight="SemiBold" FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="46,0,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="Clock" Foreground="White" FontWeight="SemiBold" FontSize="13" VerticalAlignment="Center" HorizontalAlignment="Center"/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,6,0">
            <TextBlock x:Name="LangTxt" Foreground="#c9c9d2" FontSize="11" FontWeight="SemiBold" Margin="0,0,6,0" Visibility="Collapsed" VerticalAlignment="Center"/>
            <TextBlock x:Name="Note" Text="&#9835;" Foreground="#7c8cff" FontSize="13" Visibility="Collapsed" Margin="0,0,4,0"/>
            <TextBlock x:Name="TempIco" Foreground="#c9c9d2" FontSize="12" FontFamily="Segoe UI Emoji, Segoe UI Symbol" Margin="0,0,3,0" VerticalAlignment="Center"/>
            <TextBlock x:Name="Temp" Foreground="#8b8b93" FontSize="13"/>
          </StackPanel>
        </Grid>

        <!-- строка текста под капсулой -->
        <TextBlock x:Name="PillLyric" VerticalAlignment="Top" Margin="16,33,16,0" Foreground="#d4d4dc" FontSize="12" TextAlignment="Center" TextTrimming="CharacterEllipsis" Opacity="0" IsHitTestVisible="False"/>

        <!-- уведомление в капсуле -->
        <Grid x:Name="Toast" Height="48" VerticalAlignment="Top" Margin="14,0" Opacity="0" IsHitTestVisible="False">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid Width="32" Height="32" VerticalAlignment="Center" Margin="0,0,10,0">
            <TextBlock x:Name="ToastIcon" FontFamily="Segoe UI Emoji" FontSize="20" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            <Image x:Name="ToastArt" Width="34" Height="34" Visibility="Collapsed" RenderOptions.BitmapScalingMode="HighQuality"/>
            <Border x:Name="ToastCover" CornerRadius="8" Visibility="Collapsed"><Border.Background><ImageBrush x:Name="ToastImg" Stretch="UniformToFill"/></Border.Background></Border>
          </Grid>
          <StackPanel Grid.Column="1" VerticalAlignment="Center">
            <TextBlock x:Name="ToastTitle" Foreground="White" FontWeight="SemiBold" FontSize="13" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="ToastText" Foreground="#8b8b93" FontSize="12" TextTrimming="CharacterEllipsis"/>
            <Border x:Name="ToastBarBg" Height="5" Width="230" CornerRadius="2.5" Background="#2a2a31" Margin="0,5,0,0" HorizontalAlignment="Left" Visibility="Collapsed">
              <Border x:Name="ToastBar" CornerRadius="2.5" Background="White" HorizontalAlignment="Left" Width="0"/>
            </Border>
          </StackPanel>
        </Grid>

        <!-- панель (фиксированный размер: при анимации острова не пересчитывается раскладка) -->
        <Grid x:Name="Panel" Width="464" Height="210" Margin="0,12,0,0" HorizontalAlignment="Center" VerticalAlignment="Top" Opacity="0" IsHitTestVisible="False">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Border Background="#141417" CornerRadius="16" Padding="3" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="0,0,0,8">
            <StackPanel Orientation="Horizontal">
              <Button x:Name="TabHome" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabLyr" Visibility="Collapsed" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabWeather" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabTimer" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabClip" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabShelf" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabApps" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabAct" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabCtl" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabTools" Style="{StaticResource B}" FontSize="12" Margin="0,0,1,0" Padding="6,4" Background="Transparent" FontFamily="Segoe UI, Segoe UI Emoji, Segoe UI Symbol"/>
              <Button x:Name="TabCmd" Style="{StaticResource B}" Content="&gt;_" Visibility="Collapsed"/>
            </StackPanel>
          </Border>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,0,0,0">
            <Button x:Name="EmoBtn" Style="{StaticResource B}" FontFamily="Segoe UI Emoji" FontSize="15" Padding="8,1" Background="Transparent" VerticalAlignment="Center" Margin="0,0,6,0" ToolTip="Эмоция"/>
            <Border Background="#141417" CornerRadius="16" Padding="3">
              <StackPanel Orientation="Horizontal">
                <Button x:Name="PinBtn" Style="{StaticResource B}" FontSize="14" Padding="9,4" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TabStyle" Style="{StaticResource B}" FontSize="14" Padding="9,4" Background="Transparent" FontFamily="Segoe UI Symbol, Segoe UI Emoji"/>
              </StackPanel>
            </Border>
          </StackPanel>

          <!-- плеер -->
          <Grid x:Name="HomeView" Grid.Row="1">
            <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
            <Grid x:Name="HomeTop">
              <Grid.ColumnDefinitions><ColumnDefinition Width="108"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="CoverBox" CornerRadius="14" Background="#202025" Width="96" Height="96" VerticalAlignment="Top" HorizontalAlignment="Left">
                <Border.Effect><DropShadowEffect x:Name="CoverGlow" Color="#7c8cff" BlurRadius="18" ShadowDepth="0" Opacity="0.5"/></Border.Effect>
                <Grid>
                  <TextBlock x:Name="CoverNote" Text="&#9835;" FontSize="38" Foreground="#4a4a55" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  <Border CornerRadius="14"><Border.Background><ImageBrush x:Name="Cover" Stretch="UniformToFill"/></Border.Background></Border>
                </Grid>
              </Border>
              <StackPanel Grid.Column="1" VerticalAlignment="Top">
                <TextBlock x:Name="Title" Text="Ничего не играет" Foreground="White" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="Artist" Text="-" Foreground="#8b8b93" TextTrimming="CharacterEllipsis" Margin="0,0,0,2"/>
                <Slider x:Name="Seek" Minimum="0" Maximum="1000" IsMoveToPointEnabled="True" Height="20" Cursor="Hand"/>
                <Grid>
                  <TextBlock x:Name="TPos" Text="0:00" Foreground="#8b8b93" FontSize="11"/>
                  <TextBlock x:Name="TDur" Text="0:00" Foreground="#8b8b93" FontSize="11" HorizontalAlignment="Right"/>
                </Grid>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,4,0,0">
                  <Button x:Name="Back" Style="{StaticResource B}" Content="-10" FontSize="12" Padding="9,4" Margin="0,0,6,0"/>
                  <Button x:Name="Prev" Style="{StaticResource B}" Content="&#9198;" FontFamily="Segoe UI Symbol" Padding="10,4" Margin="0,0,6,0"/>
                  <Button x:Name="Play" Style="{StaticResource B}" Content="&#9654;" FontFamily="Segoe UI Symbol" Padding="14,4" Background="White" Foreground="Black" Margin="0,0,6,0"/>
                  <Button x:Name="Next" Style="{StaticResource B}" Content="&#9197;" FontFamily="Segoe UI Symbol" Padding="10,4" Margin="0,0,6,0"/>
                  <Button x:Name="Fwd" Style="{StaticResource B}" Content="+10" FontSize="12" Padding="9,4" Margin="0,0,6,0"/>
                  <Button x:Name="LyrOpen" Style="{StaticResource B}" Content="Текст" FontSize="11" Padding="10,4" Background="#14FFFFFF" Foreground="#C4C4CE" ToolTip="Показать текст песни"/>
                </StackPanel>
              </StackPanel>
            </Grid>
            <Grid Grid.Row="1" Margin="0,6,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="34"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <Button x:Name="Mute" Style="{StaticResource B}" Content="&#128266;" FontFamily="Segoe UI Emoji" Padding="8,3" Background="Transparent"/>
              <Slider x:Name="Vol" Grid.Column="1" Minimum="0" Maximum="100" IsMoveToPointEnabled="True" VerticalAlignment="Center" Margin="8,0"/>
              <TextBlock x:Name="VolVal" Grid.Column="2" Foreground="#8b8b93" VerticalAlignment="Center" HorizontalAlignment="Right"/>
              <Button x:Name="OutBtn" Grid.Column="3" Style="{StaticResource B}" Background="Transparent" Padding="8,3" ToolTip="Устройство вывода звука: нажми, чтобы выбрать в Windows">
                <TextBlock x:Name="OutName" Text="Динамики" Foreground="#8b8b93" FontSize="11" MaxWidth="130" TextTrimming="CharacterEllipsis"/>
              </Button>
            </Grid>
          </Grid>

          <!-- главная без музыки -->
          <Grid x:Name="IdleView" Grid.Row="1" Visibility="Collapsed">
            <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="176"/></Grid.ColumnDefinitions>
            <Border x:Name="IdleTimeTile" Cursor="Hand" Background="#1AFFFFFF" BorderBrush="#22FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,6,6" Padding="16,6">
              <StackPanel VerticalAlignment="Center">
                <TextBlock x:Name="IdleGreet" FontSize="12" Foreground="#A8A8B3" Margin="3,0,0,0" TextTrimming="CharacterEllipsis"/>
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="IdleHH" Text="00" FontSize="54" FontWeight="Light" Foreground="White"/>
                  <TextBlock x:Name="IdleColon" Text=":" FontSize="54" FontWeight="Light" Foreground="#9AA6FF" Margin="2,0,2,0"/>
                  <TextBlock x:Name="IdleMM" Text="00" FontSize="54" FontWeight="Light" Foreground="White"/>
                </StackPanel>
                <TextBlock x:Name="IdleDate" FontSize="12" Foreground="#C4C4CE" Margin="3,0,0,0"/>
              </StackPanel>
            </Border>
            <Border x:Name="IdleWxTile" Cursor="Hand" Grid.Column="1" Background="#1AFFFFFF" BorderBrush="#22FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,0,6" Padding="14,6">
              <StackPanel VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="IdleIcon" FontFamily="Segoe UI Emoji" FontSize="26" Foreground="White" VerticalAlignment="Center"/>
                  <TextBlock x:Name="IdleTemp" Text="--" FontSize="32" FontWeight="SemiBold" Foreground="White" Margin="10,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <TextBlock x:Name="IdleDesc" Foreground="#D0D0D8" FontSize="12" Margin="2,2,0,0" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="IdleRange" Foreground="#8b8b93" FontSize="11" Margin="2,1,0,0"/>
              </StackPanel>
            </Border>
            <Border x:Name="IdleStrip" Cursor="Hand" Grid.Row="1" Grid.ColumnSpan="2" Background="#14FFFFFF" BorderBrush="#1CFFFFFF" BorderThickness="1" CornerRadius="14" Padding="12,6">
              <Grid>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
                  <TextBlock x:Name="IdleHintIcon" FontSize="14" Foreground="#8b8b93" Margin="0,0,8,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="IdleRecent" Text="Включи музыку - она появится здесь" FontSize="12" Foreground="#8b8b93" MaxWidth="190" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                  <TextBlock x:Name="IdleSys" FontSize="11" Foreground="#8b8b93" Margin="0,0,12,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="IdleBatIcon" FontSize="14" Foreground="#C4C4CE" VerticalAlignment="Center" Visibility="Collapsed"/>
                  <TextBlock x:Name="IdleBat" FontSize="12" Foreground="#C4C4CE" Margin="4,0,12,0" VerticalAlignment="Center" Visibility="Collapsed"/>
                  <TextBlock x:Name="IdleVolIcon" FontSize="14" Foreground="#C4C4CE" VerticalAlignment="Center"/>
                  <TextBlock x:Name="IdleVol" FontSize="12" Foreground="#C4C4CE" Margin="4,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
              </Grid>
            </Border>
          </Grid>

          <!-- погода -->
<Grid x:Name="WeatherView" Grid.Row="1" Visibility="Collapsed">
<Grid.ColumnDefinitions><ColumnDefinition Width="196"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
<StackPanel Margin="0,0,8,0"><Button x:Name="WCityBtn" Style="{StaticResource B}" Padding="10,3" Background="#14FFFFFF" HorizontalAlignment="Left" ToolTip="Сменить город">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="&#x1F4CD;" FontFamily="Segoe UI Emoji" FontSize="12" Margin="0,0,6,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="WCity" Text="Определяю..." FontSize="12.5" FontWeight="SemiBold" Foreground="White" MaxWidth="170" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
                  <TextBlock Text="&#x25BE;" FontSize="11" Foreground="#8b8b93" Margin="6,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
              </Button><Canvas x:Name="WIconCv" Width="96" Height="84" HorizontalAlignment="Left" Margin="6,6,0,0"/><TextBlock x:Name="WTemp" Text="--" FontFamily="Segoe UI Variable Display, Segoe UI Light, Segoe UI" FontWeight="Light" FontSize="62" Foreground="White" Margin="0,-2,0,0"/><TextBlock x:Name="WDesc" Text="Загрузка..." Foreground="White" FontSize="16" FontWeight="SemiBold" Margin="3,-4,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WHL" Foreground="#C9C9D1" FontSize="12.5" Margin="3,3,0,0"/><TextBlock x:Name="WFeels" Foreground="#9a9aa4" FontSize="12" Margin="3,1,0,8"/><Border x:Name="WTipBd" Background="#1FFFFFFF" CornerRadius="12" Padding="10,6" HorizontalAlignment="Left"><TextBlock x:Name="WTip" FontSize="12" FontStyle="Italic" Foreground="#E9E9F2" TextWrapping="Wrap" MaxWidth="172"/></Border></StackPanel>
<ScrollViewer x:Name="WScroll" Grid.Column="1" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" Focusable="False"><StackPanel x:Name="WCards">
<Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,0,6" Padding="10,8,10,8"><StackPanel><StackPanel Orientation="Horizontal"><TextBlock Text="&#x23F0;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0"/><TextBlock Text="ПО ЧАСАМ  ·  тяни вбок" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4"/></StackPanel><TextBlock x:Name="WHrSum" FontSize="11.5" Foreground="#E0E0E8" Margin="0,4,0,6" TextWrapping="Wrap"/><ScrollViewer x:Name="WHrScroll" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Disabled" Focusable="False"><StackPanel x:Name="WHours" Orientation="Horizontal"/></ScrollViewer></StackPanel></Border>
<Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,0,6" Padding="12,10"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="112"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Grid Width="100" Height="100" HorizontalAlignment="Left"><Canvas Width="100" Height="100"><Ellipse Width="96" Height="96" Canvas.Left="2" Canvas.Top="2" Stroke="#40FFFFFF" StrokeThickness="1.5" Fill="#0DFFFFFF"/><Line X1="50.0" Y1="10.0" X2="50.0" Y2="3.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="57.6" Y1="6.7" X2="58.2" Y2="3.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="65.0" Y1="8.7" X2="66.1" Y2="5.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="71.0" Y1="13.6" X2="73.5" Y2="9.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="78.3" Y1="16.3" X2="80.2" Y2="14.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="83.7" Y1="21.7" X2="86.0" Y2="19.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="86.4" Y1="29.0" X2="90.7" Y2="26.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="91.3" Y1="35.0" X2="94.2" Y2="33.9" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="93.3" Y1="42.4" X2="96.3" Y2="41.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="90.0" Y1="50.0" X2="97.0" Y2="50.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="93.3" Y1="57.6" X2="96.3" Y2="58.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="91.3" Y1="65.0" X2="94.2" Y2="66.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="86.4" Y1="71.0" X2="90.7" Y2="73.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="83.7" Y1="78.3" X2="86.0" Y2="80.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="78.3" Y1="83.7" X2="80.2" Y2="86.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="71.0" Y1="86.4" X2="73.5" Y2="90.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="65.0" Y1="91.3" X2="66.1" Y2="94.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="57.6" Y1="93.3" X2="58.2" Y2="96.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="50.0" Y1="90.0" X2="50.0" Y2="97.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="42.4" Y1="93.3" X2="41.8" Y2="96.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="35.0" Y1="91.3" X2="33.9" Y2="94.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="29.0" Y1="86.4" X2="26.5" Y2="90.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="21.7" Y1="83.7" X2="19.8" Y2="86.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="16.3" Y1="78.3" X2="14.0" Y2="80.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="13.6" Y1="71.0" X2="9.3" Y2="73.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="8.7" Y1="65.0" X2="5.8" Y2="66.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="6.7" Y1="57.6" X2="3.7" Y2="58.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="10.0" Y1="50.0" X2="3.0" Y2="50.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="6.7" Y1="42.4" X2="3.7" Y2="41.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="8.7" Y1="35.0" X2="5.8" Y2="33.9" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="13.6" Y1="29.0" X2="9.3" Y2="26.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="16.3" Y1="21.7" X2="14.0" Y2="19.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="21.7" Y1="16.3" X2="19.8" Y2="14.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="29.0" Y1="13.6" X2="26.5" Y2="9.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="35.0" Y1="8.7" X2="33.9" Y2="5.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="42.4" Y1="6.7" X2="41.8" Y2="3.7" Stroke="#40FFFFFF" StrokeThickness="1"/><TextBlock Text="С" FontSize="10" FontWeight="SemiBold" Foreground="#C9C9D1" Canvas.Left="46" Canvas.Top="14"/><TextBlock Text="В" FontSize="10" FontWeight="SemiBold" Foreground="#C9C9D1" Canvas.Left="74" Canvas.Top="43"/><TextBlock Text="Ю" FontSize="10" FontWeight="SemiBold" Foreground="#C9C9D1" Canvas.Left="46" Canvas.Top="73"/><TextBlock Text="З" FontSize="10" FontWeight="SemiBold" Foreground="#C9C9D1" Canvas.Left="19" Canvas.Top="43"/><Canvas Width="100" Height="100"><Canvas.RenderTransform><RotateTransform x:Name="WNeedleRot" CenterX="50" CenterY="50"/></Canvas.RenderTransform><Ellipse Width="9" Height="9" Fill="#FF6B5C" Stroke="White" StrokeThickness="1.2" Canvas.Left="45.5" Canvas.Top="3"/><Polygon Points="43,85 57,85 50,96" Fill="White"/></Canvas></Canvas><StackPanel VerticalAlignment="Center" HorizontalAlignment="Center"><TextBlock x:Name="WWindNum" Text="--" FontSize="22" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center"/><TextBlock Text="км/ч" FontSize="10" Foreground="#9a9aa4" HorizontalAlignment="Center" Margin="0,-2,0,0"/></StackPanel></Grid><StackPanel Grid.Column="1" VerticalAlignment="Center"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F4A8;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0"/><TextBlock Text="ВЕТЕР" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4"/></StackPanel><TextBlock x:Name="WWindDir" FontSize="16" FontWeight="SemiBold" Foreground="White" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WWindDeg" FontSize="11.5" Foreground="#C9C9D1" Margin="0,1,0,0"/><TextBlock x:Name="WWindGust" FontSize="12" Foreground="#E9E9F2" Margin="0,7,0,0"/><TextBlock x:Name="WWindDesc" FontSize="11" Foreground="#9a9aa4" Margin="0,1,0,0" TextWrapping="Wrap"/></StackPanel></Grid></Border>
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F305;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT2" Text="ЗАКАТ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV2" Text="--" FontSize="28" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB2" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Canvas Width="144" Height="56" HorizontalAlignment="Left"><Line X1="0" Y1="52" X2="144" Y2="52" Stroke="#40FFFFFF" StrokeThickness="1"/><Path Data="M4,52 A68,44 0 0 1 140,52" Stroke="#66FFFFFF" StrokeThickness="1.6" StrokeDashArray="2 3"/><Ellipse x:Name="WSunDot" Width="12" Height="12" Fill="#FFE08A" Stroke="#66FFB02E" StrokeThickness="2" Canvas.Left="-2" Canvas.Top="46"/></Canvas></Grid><TextBlock Grid.Row="3" x:Name="WcS2" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F576;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT3" Text="УФ-ИНДЕКС" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV3" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB3" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Width="144" Height="12" HorizontalAlignment="Left"><Border Height="6" CornerRadius="3"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#34D399" Offset="0"/><GradientStop Color="#A3E635" Offset="0.25"/><GradientStop Color="#FACC15" Offset="0.5"/><GradientStop Color="#FB923C" Offset="0.72"/><GradientStop Color="#F87171" Offset="0.88"/><GradientStop Color="#C084FC" Offset="1"/></LinearGradientBrush></Border.Background></Border><Ellipse x:Name="WUvDot" Width="10" Height="10" Fill="White" Stroke="#66000000" StrokeThickness="1" HorizontalAlignment="Left"/></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS3" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
<Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,0,6" Padding="10,8,10,4"><StackPanel><StackPanel Orientation="Horizontal" Margin="0,0,0,4"><TextBlock Text="&#x1F4C5;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0"/><TextBlock Text="НА 7 ДНЕЙ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4"/></StackPanel><StackPanel x:Name="WDays"/></StackPanel></Border>
<Border x:Name="WMapCard" Cursor="Hand" Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="0,0,0,6" Padding="10,8,10,10"><StackPanel><Grid Margin="0,0,0,6"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F32C;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" Foreground="#9a9aa4"/><TextBlock Text="КАРТА ВЕТРА" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4"/></StackPanel><TextBlock Text="Города рядом  &#x203A;" FontSize="10.5" Foreground="#9aa6ff" HorizontalAlignment="Right"/></Grid><Grid Width="328" Height="150" HorizontalAlignment="Left"><Border CornerRadius="12"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#2078C8" Offset="0"/><GradientStop Color="#13559F" Offset="1"/></LinearGradientBrush></Border.Background></Border><Canvas Width="328" Height="150" IsHitTestVisible="False"><Line X1="0" Y1="37" X2="328" Y2="37" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="0" Y1="75" X2="328" Y2="75" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="0" Y1="112" X2="328" Y2="112" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="54" Y1="0" X2="54" Y2="150" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="109" Y1="0" X2="109" Y2="150" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="164" Y1="0" X2="164" Y2="150" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="218" Y1="0" X2="218" Y2="150" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="273" Y1="0" X2="273" Y2="150" Stroke="#14FFFFFF" StrokeThickness="1"/></Canvas><Canvas x:Name="WMapCv" Width="328" Height="150" IsHitTestVisible="False"><Canvas.Clip><RectangleGeometry Rect="0,0,328,150" RadiusX="12" RadiusY="12"/></Canvas.Clip></Canvas><StackPanel HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"><Grid Width="36" Height="36" HorizontalAlignment="Center"><Ellipse Fill="#E6104A8A" Stroke="White" StrokeThickness="1.6"/><TextBlock x:Name="WMapNum" Text="--" FontSize="14" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid><TextBlock Text="Текущее место" FontSize="9.5" Foreground="#E8F1FF" HorizontalAlignment="Center" Margin="0,2,0,0"/></StackPanel></Grid></StackPanel></Border>
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F327;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT4" Text="ОСАДКИ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV4" Text="--" FontSize="28" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB4" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"></Grid><TextBlock Grid.Row="3" x:Name="WcS4" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F321;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT5" Text="ОЩУЩАЕТСЯ КАК" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV5" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB5" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Width="144" Height="26" HorizontalAlignment="Left"><Border Height="5" CornerRadius="2.5" Background="#33FFFFFF"/><Border Width="1.5" Height="14" Background="#99FFFFFF" HorizontalAlignment="Center"/><Border x:Name="WFeelPill" Width="46" Height="22" CornerRadius="11" Background="#3B82F6" HorizontalAlignment="Left"><TextBlock x:Name="WFeelTxt" FontSize="11.5" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS5" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F4A7;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT6" Text="ВЛАЖНОСТЬ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV6" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB6" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Height="8" Margin="0,4,0,0"><Grid.ColumnDefinitions><ColumnDefinition x:Name="WtBa6" Width="0.5*"/><ColumnDefinition x:Name="WtBb6" Width="0.5*"/></Grid.ColumnDefinitions><Border Grid.ColumnSpan="2" Height="6" CornerRadius="3" Background="#26FFFFFF"/><Border x:Name="WtBf6" Height="6" CornerRadius="3" Background="#9aa6ff"/></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS6" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F441;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT7" Text="ВИДИМОСТЬ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV7" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB7" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"></Grid><TextBlock Grid.Row="3" x:Name="WcS7" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,6" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F300;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT8" Text="ДАВЛЕНИЕ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><Grid Grid.Row="1" Width="110" Height="110" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="110" Height="110"><Line X1="17.8" Y1="76.5" X2="10.8" Y2="80.5" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="13.0" Y1="73.7" X2="8.4" Y2="75.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="11.3" Y1="69.2" X2="6.5" Y2="70.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="10.0" Y1="64.6" X2="5.1" Y2="65.6" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="9.3" Y1="59.8" X2="4.3" Y2="60.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="12.0" Y1="55.0" X2="4.0" Y2="55.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="9.3" Y1="50.2" X2="4.3" Y2="49.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="10.0" Y1="45.4" X2="5.1" Y2="44.4" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="11.3" Y1="40.8" X2="6.5" Y2="39.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="13.0" Y1="36.3" X2="8.4" Y2="34.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="17.8" Y1="33.5" X2="10.8" Y2="29.5" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="17.8" Y1="28.0" X2="13.7" Y2="25.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="20.8" Y1="24.2" X2="17.1" Y2="20.9" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="24.2" Y1="20.8" X2="20.9" Y2="17.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="28.0" Y1="17.8" X2="25.0" Y2="13.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="33.5" Y1="17.8" X2="29.5" Y2="10.8" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="36.3" Y1="13.0" X2="34.3" Y2="8.4" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="40.8" Y1="11.3" X2="39.2" Y2="6.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="45.4" Y1="10.0" X2="44.4" Y2="5.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="50.2" Y1="9.3" X2="49.7" Y2="4.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="55.0" Y1="12.0" X2="55.0" Y2="4.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="59.8" Y1="9.3" X2="60.3" Y2="4.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="64.6" Y1="10.0" X2="65.6" Y2="5.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="69.2" Y1="11.3" X2="70.8" Y2="6.5" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="73.7" Y1="13.0" X2="75.7" Y2="8.4" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="76.5" Y1="17.8" X2="80.5" Y2="10.8" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="82.0" Y1="17.8" X2="85.0" Y2="13.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="85.8" Y1="20.8" X2="89.1" Y2="17.1" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="89.2" Y1="24.2" X2="92.9" Y2="20.9" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="92.2" Y1="28.0" X2="96.3" Y2="25.0" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="92.2" Y1="33.5" X2="99.2" Y2="29.5" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="97.0" Y1="36.3" X2="101.6" Y2="34.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="98.7" Y1="40.8" X2="103.5" Y2="39.2" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="100.0" Y1="45.4" X2="104.9" Y2="44.4" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="100.7" Y1="50.2" X2="105.7" Y2="49.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="98.0" Y1="55.0" X2="106.0" Y2="55.0" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Line X1="100.7" Y1="59.8" X2="105.7" Y2="60.3" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="100.0" Y1="64.6" X2="104.9" Y2="65.6" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="98.7" Y1="69.2" X2="103.5" Y2="70.8" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="97.0" Y1="73.7" X2="101.6" Y2="75.7" Stroke="#40FFFFFF" StrokeThickness="1"/><Line X1="92.2" Y1="76.5" X2="99.2" Y2="80.5" Stroke="#99FFFFFF" StrokeThickness="1.6"/><Border Width="5" Height="13" CornerRadius="2.5" Background="White" Canvas.Left="52.5" Canvas.Top="1"><Border.RenderTransform><RotateTransform x:Name="WPrRot" CenterX="2.5" CenterY="54"/></Border.RenderTransform></Border></Canvas><StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,-6,0,0"><TextBlock x:Name="WcV8" Text="--" FontSize="21" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center"/><TextBlock x:Name="WcS8" Text="гПа" FontSize="11" Foreground="#C9C9D1" HorizontalAlignment="Center"/></StackPanel><StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,4"><TextBlock x:Name="WPrDn" Text="&#x2193;" FontSize="15" Foreground="White" Margin="0,0,16,0" Opacity="0.35"/><TextBlock x:Name="WPrUp" Text="&#x2191;" FontSize="15" Foreground="White" Opacity="0.35"/></StackPanel></Grid></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F343;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT9" Text="КАЧЕСТВО ВОЗДУХА" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV9" Text="--" FontSize="24" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB9" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Width="144" Height="12" HorizontalAlignment="Left"><Border Height="6" CornerRadius="3"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#34D399" Offset="0"/><GradientStop Color="#A3E635" Offset="0.25"/><GradientStop Color="#FACC15" Offset="0.5"/><GradientStop Color="#FB923C" Offset="0.72"/><GradientStop Color="#F87171" Offset="0.88"/><GradientStop Color="#C084FC" Offset="1"/></LinearGradientBrush></Border.Background></Border><Ellipse x:Name="WAirDot" Width="10" Height="10" Fill="White" Stroke="#66000000" StrokeThickness="1" HorizontalAlignment="Left"/></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS9" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F319;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT10" Text="ЛУНА" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV10" Text="--" FontSize="17" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB10" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Canvas x:Name="WMoonCv" Width="78" Height="78" HorizontalAlignment="Left"><Ellipse Width="78" Height="78" Fill="#232938"/><Canvas x:Name="WMoonDark" Width="78" Height="78" Opacity="0.2"><Image x:Name="WMoonImgDark" Width="78" Height="78" RenderOptions.BitmapScalingMode="HighQuality"/></Canvas><Canvas x:Name="WMoonLitCv" Width="78" Height="78"><Image x:Name="WMoonImg" Width="78" Height="78" RenderOptions.BitmapScalingMode="HighQuality"/></Canvas><Ellipse Width="78" Height="78"><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#00000000" Offset="0.72"/><GradientStop Color="#70000000" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse></Canvas></Grid><TextBlock Grid.Row="3" x:Name="WcS10" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x2601;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT11" Text="ОБЛАЧНОСТЬ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV11" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB11" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Height="8" Margin="0,4,0,0"><Grid.ColumnDefinitions><ColumnDefinition x:Name="WtBa11" Width="0.5*"/><ColumnDefinition x:Name="WtBb11" Width="0.5*"/></Grid.ColumnDefinitions><Border Grid.ColumnSpan="2" Height="6" CornerRadius="3" Background="#26FFFFFF"/><Border x:Name="WtBf11" Height="6" CornerRadius="3" Background="#9aa6ff"/></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS11" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
</StackPanel></ScrollViewer>
<Border x:Name="WMapView" Grid.ColumnSpan="2" Visibility="Collapsed" Background="#F5101013" CornerRadius="14" BorderBrush="#22FFFFFF" BorderThickness="1" Padding="8"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions><Grid Margin="2,0,0,6"><TextBlock x:Name="WMapTitle" Text="Карта ветра" FontSize="14" FontWeight="SemiBold" Foreground="White" VerticalAlignment="Center"/><Button x:Name="WMapClose" Style="{StaticResource B}" Content="Готово" HorizontalAlignment="Right" FontSize="12" FontWeight="SemiBold" Padding="14,5" Background="#9aa6ff" Foreground="Black"/></Grid><Grid Grid.Row="1" Width="512" Height="268" HorizontalAlignment="Center" VerticalAlignment="Top"><Border CornerRadius="12"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#2078C8" Offset="0"/><GradientStop Color="#13559F" Offset="1"/></LinearGradientBrush></Border.Background></Border><Canvas Width="512" Height="268" IsHitTestVisible="False"><Line X1="0" Y1="67" X2="512" Y2="67" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="0" Y1="134" X2="512" Y2="134" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="0" Y1="201" X2="512" Y2="201" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="64" Y1="0" X2="64" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="128" Y1="0" X2="128" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="192" Y1="0" X2="192" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="256" Y1="0" X2="256" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="320" Y1="0" X2="320" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="384" Y1="0" X2="384" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/><Line X1="448" Y1="0" X2="448" Y2="268" Stroke="#14FFFFFF" StrokeThickness="1"/></Canvas><Canvas x:Name="WMapBigCv" Width="512" Height="268" IsHitTestVisible="False"><Canvas.Clip><RectangleGeometry Rect="0,0,512,268" RadiusX="12" RadiusY="12"/></Canvas.Clip></Canvas><Canvas x:Name="WMapMk" Width="512" Height="268" IsHitTestVisible="False"/><TextBlock x:Name="WMapNote" FontSize="12" Foreground="#E8F1FF" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid></Grid></Border>
            <Border x:Name="WPick" Grid.ColumnSpan="2" Visibility="Collapsed" Background="#F7101013" CornerRadius="14" BorderBrush="#22FFFFFF" BorderThickness="1" Padding="8">
              <Grid>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                <Grid Margin="0,0,0,6">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <Border Background="#1C1C23" CornerRadius="10">
                    <Grid>
                      <TextBlock x:Name="WSHint" Text="Любой город мира..." Foreground="#5A5A66" FontSize="12.5" VerticalAlignment="Center" Margin="12,0,0,0" IsHitTestVisible="False"/>
                      <TextBox x:Name="WSBox" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="12.5" Padding="10,6" MaxLength="50"/>
                    </Grid>
                  </Border>
                  <Button x:Name="WPickClose" Grid.Column="1" Style="{StaticResource B}" Content="Готово" FontSize="12" FontWeight="SemiBold" Padding="14,5" Margin="6,0,0,0" Background="#9aa6ff" Foreground="Black"/>
                </Grid>
                <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="WPickList"/></ScrollViewer>
              </Grid>
            </Border>
          </Grid>

          <!-- таймер -->
          <Grid x:Name="TimerView" Grid.Row="1" Visibility="Collapsed">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Border Background="#141417" CornerRadius="13" Padding="3" HorizontalAlignment="Center" Margin="0,0,0,2">
              <StackPanel Orientation="Horizontal">
                <Button x:Name="TTabTmr" Style="{StaticResource B}" Content="Таймер" FontSize="11.5" Padding="12,4" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TTabSw" Style="{StaticResource B}" Content="Секундомер" FontSize="11.5" Padding="12,4" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TTabAl" Style="{StaticResource B}" Content="Будильник" FontSize="11.5" Padding="12,4" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TTabWl" Style="{StaticResource B}" Content="Мир" FontSize="11.5" Padding="12,4" Background="Transparent"/>
              </StackPanel>
            </Border>
            <Grid x:Name="TmrPage" Grid.Row="1">
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Grid Width="140" Height="140" Margin="14,0,0,0" VerticalAlignment="Center">
              <Ellipse Width="134" Height="134" Stroke="#26262d" StrokeThickness="8"/>
              <Ellipse x:Name="TRing" Width="134" Height="134" Stroke="#9aa6ff" StrokeThickness="8" StrokeDashCap="Round" RenderTransformOrigin="0.5,0.5">
                <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
              </Ellipse>
              <TextBlock x:Name="TimerText" Text="25:00" FontSize="32" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Cursor="Hand" ToolTip="Нажми, чтобы задать своё время"/>
              <StackPanel x:Name="TimerEdit" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed">
                <TextBox x:Name="TMin" Text="25" Width="44" MaxLength="3" TextAlignment="Center" Background="#22FFFFFF" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="26" FontWeight="SemiBold" Padding="0,2"/>
                <TextBlock Text=":" FontSize="26" FontWeight="SemiBold" Foreground="#9AA6FF" VerticalAlignment="Center" Margin="3,0,3,3"/>
                <TextBox x:Name="TSec" Text="00" Width="44" MaxLength="2" TextAlignment="Center" Background="#22FFFFFF" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="26" FontWeight="SemiBold" Padding="0,2"/>
              </StackPanel>
              <TextBlock x:Name="PomoLbl" FontSize="9.5" Foreground="#8b8b93" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,50,0,0"/>
            </Grid>
            <StackPanel Grid.Column="1" VerticalAlignment="Center" HorizontalAlignment="Center">
              <Border Background="#141417" CornerRadius="13" Padding="3" HorizontalAlignment="Center" Margin="0,0,0,10">
                <StackPanel Orientation="Horizontal">
                  <Button x:Name="P5" Style="{StaticResource B}" Content="5" FontSize="12" Padding="12,5" Margin="0,0,2,0" Background="Transparent"/>
                  <Button x:Name="P10" Style="{StaticResource B}" Content="10" FontSize="12" Padding="12,5" Margin="0,0,2,0" Background="Transparent"/>
                  <Button x:Name="P25" Style="{StaticResource B}" Content="25" FontSize="12" Padding="12,5" Margin="0,0,2,0" Background="Transparent"/>
                  <Button x:Name="P50" Style="{StaticResource B}" Content="50" FontSize="12" Padding="12,5" Background="Transparent"/>
                </StackPanel>
              </Border>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                <Button x:Name="TStart" Style="{StaticResource B}" Content="Старт" Padding="26,7" Background="#9aa6ff" Foreground="Black" FontWeight="SemiBold" Margin="0,0,8,0"/>
                <Button x:Name="TReset" Style="{StaticResource B}" Content="Сброс" Padding="18,7"/>
              </StackPanel>
              <Button x:Name="PomoBtn" Style="{StaticResource B}" FontSize="12" Padding="12,3" Background="#14FFFFFF" Foreground="#C4C4CE" HorizontalAlignment="Center" Margin="0,8,0,0" ToolTip="25 минут работы, 5 отдыха, каждый 4-й отдых 15 минут"><StackPanel Orientation="Horizontal"><Image x:Name="PomoImg" Width="18" Height="18" Margin="0,0,6,0" RenderOptions.BitmapScalingMode="HighQuality"/><TextBlock x:Name="PomoTxt" Text="Фокус" VerticalAlignment="Center"/></StackPanel></Button>
            </StackPanel>
            </Grid>

            <!-- секундомер -->
            <Grid x:Name="StopPage" Grid.Row="1" Visibility="Collapsed">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="176"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                <TextBlock x:Name="SwText" Text="00:00.00" FontSize="42" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center"/>
                <TextBlock x:Name="SwLapCur" FontSize="11" Foreground="#8b8b93" HorizontalAlignment="Center" Margin="0,2,0,14" Height="14"/>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                  <Button x:Name="SwStart" Style="{StaticResource B}" Content="Старт" Padding="24,7" Background="#9aa6ff" Foreground="Black" FontWeight="SemiBold" Margin="0,0,8,0"/>
                  <Button x:Name="SwLap" Style="{StaticResource B}" Content="Круг" Padding="16,7" Margin="0,0,8,0"/>
                  <Button x:Name="SwReset" Style="{StaticResource B}" Content="Сброс" Padding="16,7"/>
                </StackPanel>
              </StackPanel>
              <Border Grid.Column="1" Background="#141417" CornerRadius="14" Margin="0,2,4,2" Padding="8,6">
                <Grid>
                  <StackPanel x:Name="SwHint" HorizontalAlignment="Center" VerticalAlignment="Center"><Image x:Name="SwImg" Width="48" Height="48" HorizontalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/><TextBlock Text="Круги появятся здесь" Foreground="#6f6f78" FontSize="11" Margin="0,6,0,0" HorizontalAlignment="Center"/></StackPanel>
                  <ScrollViewer VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="SwLaps"/></ScrollViewer>
                </Grid>
              </Border>
            </Grid>

            <!-- будильник -->
            <Grid x:Name="AlmPage" Grid.Row="1" Visibility="Collapsed">
              <Grid.ColumnDefinitions><ColumnDefinition Width="226"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
                  <StackPanel x:Name="AlHCol" Background="Transparent" ToolTip="Колесо мыши: час">
                    <Button x:Name="AlHUp" Style="{StaticResource B}" Content="&#x25B2;" FontSize="9" Padding="0,2" Height="18" Background="Transparent" Foreground="#8b8b93"/>
                    <Border Background="#1C1C23" CornerRadius="14" Width="84" Height="56"><TextBlock x:Name="AlH" Text="07" FontSize="40" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                    <Button x:Name="AlHDn" Style="{StaticResource B}" Content="&#x25BC;" FontSize="9" Padding="0,2" Height="18" Background="Transparent" Foreground="#8b8b93"/>
                  </StackPanel>
                  <TextBlock Text=":" FontSize="38" FontWeight="SemiBold" Foreground="#9AA6FF" VerticalAlignment="Center" Margin="6,0,6,4"/>
                  <StackPanel x:Name="AlMCol" Background="Transparent" ToolTip="Колесо мыши: минута. Стрелки: шаг 5 минут">
                    <Button x:Name="AlMUp" Style="{StaticResource B}" Content="&#x25B2;" FontSize="9" Padding="0,2" Height="18" Background="Transparent" Foreground="#8b8b93"/>
                    <Border Background="#1C1C23" CornerRadius="14" Width="84" Height="56"><TextBlock x:Name="AlM" Text="30" FontSize="40" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                    <Button x:Name="AlMDn" Style="{StaticResource B}" Content="&#x25BC;" FontSize="9" Padding="0,2" Height="18" Background="Transparent" Foreground="#8b8b93"/>
                  </StackPanel>
                </StackPanel>
                <StackPanel x:Name="AlDays" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,4,0,6" ToolTip="Дни повтора. Ничего не выбрано: один раз"/>
                <Button x:Name="AlAdd" Style="{StaticResource B}" Content="Добавить будильник" Padding="22,6" Background="#9aa6ff" Foreground="Black" FontWeight="SemiBold" HorizontalAlignment="Center"/>
              </StackPanel>
              <Border Grid.Column="1" Background="#141417" CornerRadius="14" Margin="0,2,4,2" Padding="6,6,6,4">
                <Grid>
                  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                  <TextBlock x:Name="AlNext" FontSize="10.5" Foreground="#8b8b93" Margin="6,0,0,6" TextTrimming="CharacterEllipsis"/>
                  <StackPanel x:Name="AlEmpty" Grid.Row="1" HorizontalAlignment="Center" VerticalAlignment="Center"><Image x:Name="AlImg" Width="48" Height="48" HorizontalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/><TextBlock Text="Будильников нет" Foreground="#6f6f78" FontSize="12" Margin="0,6,0,0" HorizontalAlignment="Center"/></StackPanel>
                  <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="AlList"/></ScrollViewer>
                </Grid>
              </Border>
            </Grid>

            <!-- мировое время -->
            <Grid x:Name="WldPage" Grid.Row="1" Visibility="Collapsed">
              <ScrollViewer VerticalScrollBarVisibility="Hidden"><WrapPanel x:Name="WldList" Margin="2,2,0,0"/></ScrollViewer>
              <Border x:Name="WldPick" Visibility="Collapsed" Background="#F7101013" CornerRadius="14" BorderBrush="#22FFFFFF" BorderThickness="1" Padding="8">
                <Grid>
                  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                  <Grid Margin="0,0,0,6">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <Border Background="#1C1C23" CornerRadius="10">
                      <Grid>
                        <TextBlock x:Name="WldHint" Text="Найти город..." Foreground="#5A5A66" FontSize="12.5" VerticalAlignment="Center" Margin="12,0,0,0" IsHitTestVisible="False"/>
                        <TextBox x:Name="WldBox" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="12.5" Padding="10,6" MaxLength="40"/>
                      </Grid>
                    </Border>
                    <Button x:Name="WldPickClose" Grid.Column="1" Style="{StaticResource B}" Content="Готово" FontSize="12" FontWeight="SemiBold" Padding="14,5" Margin="6,0,0,0" Background="#9aa6ff" Foreground="Black"/>
                  </Grid>
                  <WrapPanel x:Name="WldRegions" Grid.Row="1" Margin="0,0,0,6"/>
                  <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Hidden"><WrapPanel x:Name="WldPickList"/></ScrollViewer>
                </Grid>
              </Border>
            </Grid>
          </Grid>

          <!-- буфер обмена -->
          <Grid x:Name="ClipView" Grid.Row="1" Visibility="Collapsed">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Grid Margin="3,0,0,6">
              <TextBlock x:Name="ClipHead" Text="ИСТОРИЯ" Foreground="#6f6f78" FontSize="10" FontWeight="SemiBold" VerticalAlignment="Center"/>
              <Button x:Name="ClipClear" Style="{StaticResource B}" Content="Очистить" FontSize="11" Padding="9,2" Background="Transparent" Foreground="#8b8b93" HorizontalAlignment="Right"/>
            </Grid>
            <StackPanel x:Name="ClipEmpty" Grid.Row="1" HorizontalAlignment="Center" VerticalAlignment="Center">
              <Image x:Name="ClipIcon" Width="60" Height="60" HorizontalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
              <TextBlock Text="Скопируй текст - он появится здесь" Foreground="#6f6f78" FontSize="12" Margin="0,8,0,0"/>
            </StackPanel>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled">
              <StackPanel x:Name="ClipList"/>
            </ScrollViewer>
          </Grid>

          <!-- текст песни -->
          <Grid x:Name="LyrView" Grid.Row="1" Visibility="Collapsed">
            <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Width="440" Margin="0,0,0,10">
              <Image x:Name="LyrArt" Width="48" Height="48" HorizontalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality" Margin="0,0,0,6" Visibility="Collapsed"/>
              <TextBlock x:Name="LyrPrev2" Foreground="#34343a" FontSize="12" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,0,5"/>
              <TextBlock x:Name="LyrPrev" Foreground="#505058" FontSize="14" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,0,8"/>
              <TextBlock x:Name="LyrCur" Foreground="White" FontSize="21" FontWeight="SemiBold" TextAlignment="Center" TextWrapping="Wrap" MaxHeight="58" TextTrimming="CharacterEllipsis">
                <TextBlock.RenderTransform><TranslateTransform x:Name="LyrShift"/></TextBlock.RenderTransform>
              </TextBlock>
              <TextBlock x:Name="LyrNext" Foreground="#6a6a73" FontSize="14" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,8,0,0"/>
              <TextBlock x:Name="LyrNext2" Foreground="#3e3e45" FontSize="12" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,5,0,0"/>
            </StackPanel>
            <ScrollViewer x:Name="LyrPlainBox" Visibility="Collapsed" VerticalScrollBarVisibility="Hidden" Margin="0,0,0,26">
              <TextBlock x:Name="LyrPlain" Foreground="#d4d4dc" FontSize="13" TextWrapping="Wrap" TextAlignment="Center" LineHeight="21"/>
            </ScrollViewer>
            <TextBlock x:Name="LyrInfo" HorizontalAlignment="Left" VerticalAlignment="Bottom" FontSize="10.5" Foreground="#6a6a73" Margin="4,0,0,4"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Bottom">
              <Button x:Name="LyrBack" Style="{StaticResource B}" Content="К плееру" FontSize="11" Padding="9,2" Margin="0,0,4,0" Background="#14FFFFFF" Foreground="#C4C4CE"/>
              <Button x:Name="LyrPill" Style="{StaticResource B}" Content="В капсуле" FontSize="11" Padding="8,2" Background="Transparent" Foreground="#8b8b93" ToolTip="Показывать строку текста под свёрнутым островом"/>
              <Button x:Name="LyrMinus" Style="{StaticResource B}" Content="-0.25" FontSize="11" Padding="7,2" Background="Transparent" Foreground="#8b8b93" ToolTip="Текст раньше"/>
              <TextBlock x:Name="LyrOffText" Foreground="#6a6a73" FontSize="11" VerticalAlignment="Center" Margin="2,0" MinWidth="34" TextAlignment="Center"/>
              <Button x:Name="LyrPlus" Style="{StaticResource B}" Content="+0.25" FontSize="11" Padding="7,2" Background="Transparent" Foreground="#8b8b93" ToolTip="Текст позже"/>
              <Button x:Name="LyrRetry" Style="{StaticResource B}" Content="&#8635;" FontSize="13" Padding="8,1" Background="Transparent" Foreground="#8b8b93" ToolTip="Найти заново"/>
            </StackPanel>
          </Grid>

          <!-- быстрые действия -->
          <UniformGrid x:Name="ActGrid" Grid.Row="1" Columns="4" Rows="2" Visibility="Collapsed"/>

          <!-- полка: заметки и файлы -->
          <Grid x:Name="ShelfView" Grid.Row="1" Visibility="Collapsed">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <StackPanel x:Name="NotesHead" Orientation="Horizontal" Margin="0,0,0,4">
                <Button x:Name="NTab0" Style="{StaticResource B}" Content="Заметка" FontSize="10.5" Padding="8,2" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="NTab1" Style="{StaticResource B}" Content="Работа" FontSize="10.5" Padding="8,2" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="NTab2" Style="{StaticResource B}" Content="Покупки" FontSize="10.5" Padding="8,2" Margin="0,0,6,0" Background="Transparent"/>
                <Button x:Name="NChk" Style="{StaticResource B}" Content="&#9744;" FontFamily="Segoe UI Symbol" FontSize="12" Padding="7,1" Background="#14FFFFFF" ToolTip="Пункт с галочкой"/>
              </StackPanel>
              <Border Grid.Row="1" Background="#14FFFFFF" CornerRadius="14" BorderBrush="#22FFFFFF" BorderThickness="1">
                <Grid>
                  <TextBlock x:Name="NotesHint" Text="Новая заметка...&#10;Пиши мысли, ссылки, дела - всё сохранится само" Foreground="#55555f" FontSize="12" TextWrapping="Wrap" Margin="12,9,12,0" IsHitTestVisible="False"/>
                  <TextBox x:Name="NotesBox" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Hidden" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="12" Padding="10,8"/>
                </Grid>
              </Border>
            </Grid>
            <Grid Grid.Column="2">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <TextBlock Text="ПОЛКА ДЛЯ ФАЙЛОВ" Foreground="#6f6f78" FontSize="10" FontWeight="SemiBold" Margin="3,0,0,4"/>
              <Border Grid.Row="1" Background="#14FFFFFF" CornerRadius="14" BorderBrush="#22FFFFFF" BorderThickness="1">
                <Grid>
                  <StackPanel x:Name="ShelfEmpty" HorizontalAlignment="Center" VerticalAlignment="Center">
                    <Image x:Name="ShelfIcon" Width="56" Height="56" HorizontalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
                    <TextBlock Text="Брось файл на остров&#10;и забери где угодно" TextAlignment="Center" Foreground="#6f6f78" FontSize="12" Margin="0,8,0,0"/>
                  </StackPanel>
                  <ScrollViewer VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled"><StackPanel x:Name="ShelfList" Margin="6"/></ScrollViewer>
                </Grid>
              </Border>
            </Grid>
          </Grid>

          <!-- командная строка -->
          <Grid x:Name="CmdView" Grid.Row="1" Visibility="Collapsed">
            <StackPanel VerticalAlignment="Top">
              <Border Background="#17171a" CornerRadius="14" Padding="14,0">
                <Grid Height="44">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <TextBlock Text="&gt;" Foreground="#7c8cff" FontSize="18" FontWeight="Bold" VerticalAlignment="Center" Margin="0,0,10,0"/>
                  <TextBox x:Name="CmdBox" Grid.Column="1" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="15" VerticalContentAlignment="Center"/>
                </Grid>
              </Border>
              <TextBlock x:Name="CmdHint" Foreground="#d4d4dc" FontSize="13" Margin="6,10,0,0" TextTrimming="CharacterEllipsis"/>
              <TextBlock x:Name="CmdHelp" Foreground="#6f6f78" FontSize="11.5" TextWrapping="Wrap" Margin="6,8,0,0" LineHeight="19"
                         Text="2+2*3  калькулятор&#10;t 10  таймер на 10 минут&#10;n купить хлеб  в заметки&#10;я погода  /  yt lofi  /  g text  поиск&#10;калькулятор  блокнот  настройки  загрузки  lock"/>
            </StackPanel>
          </Grid>

          <!-- вид -->
          <ScrollViewer x:Name="StyleView" Grid.Row="1" Visibility="Collapsed" VerticalScrollBarVisibility="Hidden">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="86"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <TextBlock Grid.Row="0" Text="Тема" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Top" Margin="0,8,0,0"/>
            <WrapPanel x:Name="ThemeRow" Grid.Row="0" Grid.Column="1" Margin="0,0,0,4"/>
            <TextBlock Grid.Row="1" Text="Стиль" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="ShapeRow" Grid.Row="1" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="2" Text="Акцент" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="AccentRow" Grid.Row="2" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="3" Text="Фон" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="BgRow" Grid.Row="3" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="4" Text="Форма" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <Grid Grid.Row="4" Grid.Column="1" Margin="0,0,0,3">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <TextBlock Text="Проз." Foreground="#8b8b93" FontSize="11" VerticalAlignment="Center"/>
              <Slider x:Name="AlphaSl" Grid.Column="1" Minimum="40" Maximum="100" Height="20" Margin="6,0,12,0"/>
              <TextBlock Grid.Column="2" Text="Скругл." Foreground="#8b8b93" FontSize="11" VerticalAlignment="Center"/>
              <Slider x:Name="RadSl" Grid.Column="3" Minimum="14" Maximum="34" Height="20" Margin="6,0,10,0"/>
            </Grid>
            <TextBlock Grid.Row="5" Text="Шрифт" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Top" Margin="0,5,0,0"/>
            <WrapPanel x:Name="FontRow" Grid.Row="5" Grid.Column="1" Margin="0,0,0,2"/>
            <TextBlock Grid.Row="6" Text="Плеер" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Top" Margin="0,5,0,0"/>
            <WrapPanel x:Name="PlayerRow" Grid.Row="6" Grid.Column="1" Margin="0,0,0,2"/>
            <TextBlock Grid.Row="7" Text="Персонаж" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="EyeRow" Grid.Row="7" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="8" Text="Открытие" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="OpenRow" Grid.Row="8" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="9" Text="Опции" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <WrapPanel x:Name="OptRow" Grid.Row="9" Grid.Column="1" Margin="0,0,0,0"/>
            <TextBlock Grid.Row="10" Text="Клавиши" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="HkRow" Grid.Row="10" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="11" Text="Позиция" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="PosRow" Grid.Row="11" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="12" Text="Система" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel x:Name="SysRow" Grid.Row="12" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5"/>
            <TextBlock Grid.Row="13" Text="Обновление" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <StackPanel Grid.Row="13" Grid.Column="1" Orientation="Horizontal" Margin="0,0,0,5">
              <Button x:Name="UpdFile" Style="{StaticResource B}" Content="Из файла" FontSize="11" Padding="9,3" Margin="0,0,6,0"/>
              <Button x:Name="UpdBtn" Style="{StaticResource B}" Content="Обновить" FontSize="11" Padding="9,3" Margin="0,0,8,0"/>
              <TextBlock x:Name="UpdText" Foreground="#8b8b93" FontSize="11" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBlock Grid.Row="14" Text="Адрес" Foreground="#8b8b93" FontSize="12" VerticalAlignment="Center"/>
            <Border Grid.Row="14" Grid.Column="1" Background="#17171a" CornerRadius="9" Margin="0,0,10,8">
              <TextBox x:Name="UpdUrl" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="11" Padding="8,4"/>
            </Border>
          </Grid>
          </ScrollViewer>

          <!-- программы -->
          <Grid x:Name="AppsView" Grid.Row="1" Visibility="Collapsed">
            <ScrollViewer x:Name="AppsScroll" VerticalScrollBarVisibility="Hidden">
              <WrapPanel x:Name="AppsPanel" Margin="0,2,0,0"/>
            </ScrollViewer>
          </Grid>

          <!-- управление -->
          <UniformGrid x:Name="CtlView" Grid.Row="1" Columns="3" Rows="2" Visibility="Collapsed">
            <Button x:Name="BWifi" Style="{StaticResource T}" Margin="0,0,6,6"/>
            <Button x:Name="BBt" Style="{StaticResource T}" Margin="0,0,6,6"/>
            <Button x:Name="BLock" Style="{StaticResource T}" Margin="0,0,0,6"/>
            <Button x:Name="BSleep" Style="{StaticResource T}" Margin="0,0,6,0"/>
            <Button x:Name="BRestart" Style="{StaticResource T}" Margin="0,0,6,0"/>
            <Button x:Name="BOff" Style="{StaticResource T}"/>
          </UniformGrid>

          <!-- утилиты: нагрузка, диктофон, файлы с телефона -->
          <Grid x:Name="ToolsView" Grid.Row="1" Visibility="Collapsed">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <StackPanel x:Name="TlHead" Orientation="Horizontal" Margin="0,0,0,8">
              <Button x:Name="TlBack" Style="{StaticResource B}" Content="&#x2039;  Назад" FontSize="11" Padding="10,3" Background="#14FFFFFF"/>
              <Image x:Name="TlHeadImg" Width="20" Height="20" Margin="10,0,6,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
              <TextBlock x:Name="TlHeadText" FontSize="13" FontWeight="SemiBold" Foreground="White" VerticalAlignment="Center"/>
            </StackPanel>
            <Grid x:Name="HubPage" Grid.Row="1">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <Button x:Name="TlPerf" Grid.Row="0" Grid.Column="0" Grid.ColumnSpan="2" Style="{StaticResource B}" Background="#14FFFFFF" Margin="3" Padding="6,4">
                <StackPanel Orientation="Horizontal">
                  <Image x:Name="TlImgPerf" Width="42" Height="42" Margin="0,0,8,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Нагрузка" FontSize="12.5" FontWeight="SemiBold" Foreground="White"/>
                    <TextBlock Text="CPU и память" FontSize="10.5" Foreground="#8b8b93" Margin="0,1,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Button>
              <Button x:Name="TlRec" Grid.Row="0" Grid.Column="2" Grid.ColumnSpan="2" Style="{StaticResource B}" Background="#14FFFFFF" Margin="3" Padding="6,4">
                <StackPanel Orientation="Horizontal">
                  <Image x:Name="TlImgRec" Width="42" Height="42" Margin="0,0,8,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Диктофон" FontSize="12.5" FontWeight="SemiBold" Foreground="White"/>
                    <TextBlock Text="Запись голоса" FontSize="10.5" Foreground="#8b8b93" Margin="0,1,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Button>
              <Button x:Name="TlTxt" Grid.Row="0" Grid.Column="4" Grid.ColumnSpan="2" Style="{StaticResource B}" Background="#14FFFFFF" Margin="3" Padding="6,4">
                <StackPanel Orientation="Horizontal">
                  <Image x:Name="TlImgTxt" Width="42" Height="42" Margin="0,0,8,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Текст" FontSize="12.5" FontWeight="SemiBold" Foreground="White"/>
                    <TextBlock Text="Быстрые правки" FontSize="10.5" Foreground="#8b8b93" Margin="0,1,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Button>
              <Button x:Name="TlPhone" Grid.Row="1" Grid.Column="0" Grid.ColumnSpan="3" Style="{StaticResource B}" Background="#14FFFFFF" Margin="3" Padding="6,4">
                <StackPanel Orientation="Horizontal">
                  <Image x:Name="TlImgPhone" Width="42" Height="42" Margin="0,0,8,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="С телефона" FontSize="12.5" FontWeight="SemiBold" Foreground="White"/>
                    <TextBlock Text="Файлы по QR-коду" FontSize="10.5" Foreground="#8b8b93" Margin="0,1,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Button>
              <Button x:Name="TlRem" Grid.Row="1" Grid.Column="3" Grid.ColumnSpan="3" Style="{StaticResource B}" Background="#14FFFFFF" Margin="3" Padding="6,4">
                <StackPanel Orientation="Horizontal">
                  <Image x:Name="TlImgRem" Width="42" Height="42" Margin="0,0,8,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="Напоминания" FontSize="12.5" FontWeight="SemiBold" Foreground="White"/>
                    <TextBlock Text="Дела ко времени" FontSize="10.5" Foreground="#8b8b93" Margin="0,1,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Button>
            </Grid>
            <UniformGrid x:Name="PerfPage" Grid.Row="1" Columns="3" Rows="2" Visibility="Collapsed"/>
            <Grid x:Name="RecPage" Grid.Row="1" Visibility="Collapsed">
              <Grid.ColumnDefinitions><ColumnDefinition Width="140"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                <Border x:Name="RecDot" Width="60" Height="60" CornerRadius="30" Background="#FF453A" Cursor="Hand" HorizontalAlignment="Center">
                  <TextBlock x:Name="RecDotIcon" FontSize="24" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <TextBlock x:Name="RecTime" Text="00:00" FontSize="15" FontWeight="SemiBold" Foreground="White" HorizontalAlignment="Center" Margin="0,8,0,0"/>
              </StackPanel>
              <Grid Grid.Column="1">
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                <Grid Margin="0,0,0,6">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <Border Background="#14FFFFFF" BorderBrush="#1CFFFFFF" BorderThickness="1" CornerRadius="10">
                    <Grid>
                      <TextBlock x:Name="RecNameHint" Text="Название (лекция, идея...)" Foreground="#55555f" FontSize="11.5" VerticalAlignment="Center" Margin="10,0,0,0" IsHitTestVisible="False"/>
                      <TextBox x:Name="RecName" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="12" Padding="8,5" MaxLength="40"/>
                    </Grid>
                  </Border>
                  <Button x:Name="RecFolder" Grid.Column="1" Style="{StaticResource B}" Content="Папка" FontSize="11" Padding="10,4" Margin="6,0,0,0" Background="#14FFFFFF"/>
                </Grid>
                <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="RecList"/></ScrollViewer>
                <TextBlock x:Name="RecEmpty" Grid.Row="1" Text="Записей пока нет" Foreground="#6f6f78" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
            </Grid>
            <Grid x:Name="PhonePage" Grid.Row="1" Visibility="Collapsed">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="PhoneQrBox" Width="128" Height="128" CornerRadius="14" Background="White" Margin="4,0,14,0" VerticalAlignment="Center" Visibility="Collapsed">
                <Image x:Name="PhoneQr" Margin="6" Stretch="Uniform"/>
              </Border>
              <StackPanel Grid.Column="1" VerticalAlignment="Center">
                <TextBlock x:Name="PhoneHelp" Text="Отправляй фото и файлы с телефона на ПК без проводов и облака." Foreground="#C4C4CE" FontSize="12.5" TextWrapping="Wrap" Margin="0,0,0,10"/>
                <TextBlock x:Name="PhoneStatus" Foreground="#8b8b93" FontSize="11.5" TextWrapping="Wrap" Margin="0,0,0,4"/>
                <TextBlock x:Name="PhoneUrl" Foreground="#55555f" FontSize="9.5" TextWrapping="Wrap" Margin="0,0,0,10"/>
                <StackPanel Orientation="Horizontal">
                  <Button x:Name="PhoneBtn" Style="{StaticResource B}" Content="Включить приём" FontWeight="SemiBold" Padding="16,6" Margin="0,0,6,0" Background="#9aa6ff" Foreground="Black"/>
                  <Button x:Name="PhoneFolder" Style="{StaticResource B}" Content="Папка" Padding="12,6" Background="#14FFFFFF"/>
                </StackPanel>
              </StackPanel>
            </Grid>
            <Grid x:Name="TxtPage" Grid.Row="1" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <Border x:Name="TxtCard" Background="#14FFFFFF" BorderBrush="#1CFFFFFF" BorderThickness="1" CornerRadius="14" Margin="0,0,0,8">
                <Grid>
                  <StackPanel x:Name="TxtHintBox" Margin="14,10,96,0" IsHitTestVisible="False" VerticalAlignment="Top">
                    <TextBlock x:Name="TxtHint" Text="Вставь текст и выбери действие" Foreground="#8b8b93" FontSize="12.5"/>
                    <TextBlock x:Name="TxtHint2" Text="Результат сразу окажется в буфере" Foreground="#55555f" FontSize="11" Margin="0,2,0,0"/>
                  </StackPanel>
                  <TextBox x:Name="TxtBox" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Hidden" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="13" Padding="12,9,92,20"/>
                  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,5,6,0">
                    <Button x:Name="TxtPaste" Style="{StaticResource B}" Content="&#xE77F;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" Padding="0" Width="26" Height="24" Margin="0,0,2,0" Background="Transparent" Foreground="#C4C4CE" ToolTip="Вставить из буфера"/>
                    <Button x:Name="TxtCopy" Style="{StaticResource B}" Content="&#xE8C8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="13" Padding="0" Width="26" Height="24" Margin="0,0,2,0" Background="Transparent" Foreground="#C4C4CE" ToolTip="Копировать"/>
                    <Button x:Name="TxtClear" Style="{StaticResource B}" Content="&#xE711;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Padding="0" Width="26" Height="24" Background="Transparent" Foreground="#C4C4CE" ToolTip="Очистить"/>
                  </StackPanel>
                  <TextBlock x:Name="TxtStatus" Foreground="#6f6f78" FontSize="10" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,10,4" IsHitTestVisible="False"/>
                </Grid>
              </Border>
              <StackPanel x:Name="TxtCats" Grid.Row="1" Orientation="Horizontal" Margin="0,0,0,6"/>
              <WrapPanel x:Name="TxtBtns" Grid.Row="2"/>
            </Grid>
            <Grid x:Name="RemPage" Grid.Row="1" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <Grid Margin="0,0,0,6">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                <Border Background="#14FFFFFF" BorderBrush="#1CFFFFFF" BorderThickness="1" CornerRadius="10">
                  <Grid>
                    <TextBlock x:Name="RemHint" Text="завтра в 9 позвонить маме" Foreground="#55555f" FontSize="11.5" VerticalAlignment="Center" Margin="10,0,0,0" IsHitTestVisible="False"/>
                    <TextBox x:Name="RemBox" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="12" Padding="8,5" MaxLength="120"/>
                  </Grid>
                </Border>
                <Button x:Name="RemAdd" Grid.Column="1" Style="{StaticResource B}" Content="Добавить" FontSize="11" FontWeight="SemiBold" Padding="12,4" Margin="6,0,0,0" Background="#9aa6ff" Foreground="Black"/>
              </Grid>
              <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden"><StackPanel x:Name="RemList"/></ScrollViewer>
              <TextBlock x:Name="RemEmpty" Grid.Row="1" Text="Напоминаний нет&#10;Пиши по-русски: через 20 минут выключить плиту" TextAlignment="Center" Foreground="#6f6f78" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              <TextBlock x:Name="RemMsg" Grid.Row="1" Foreground="#FF9F0A" FontSize="11" VerticalAlignment="Top" HorizontalAlignment="Left" Margin="3,0,0,0" Visibility="Collapsed"/>
            </Grid>
          </Grid>
        </Grid>

        <!-- волна по нижнему краю -->
        <Canvas x:Name="WaveCanvas" Height="16" Width="500" HorizontalAlignment="Left" VerticalAlignment="Bottom" IsHitTestVisible="False" Visibility="Collapsed" Panel.ZIndex="50">
          <Polyline x:Name="Wave" StrokeThickness="2.5" StrokeLineJoin="Round" Opacity="0.95" Stroke="#9aa6ff"/>
        </Canvas>
        <Canvas x:Name="SigCanvas" Height="16" Width="500" HorizontalAlignment="Left" VerticalAlignment="Bottom" IsHitTestVisible="False" Visibility="Collapsed" Panel.ZIndex="49">
          <Polyline x:Name="SigLine" StrokeThickness="2" StrokeLineJoin="Round" Opacity="0.95" Stroke="#FF453A"/>
        </Canvas>
      </Grid>
    </Border>
    <Path x:Name="EarL" Data="M0,0 L16,0 A16,16 0 0 0 0,16 Z" Fill="Black" Width="16" Height="16" HorizontalAlignment="Center" VerticalAlignment="Top" Visibility="Collapsed" IsHitTestVisible="False" RenderTransformOrigin="0.5,0.5">
      <Path.RenderTransform><TransformGroup><ScaleTransform ScaleX="-1"/><TranslateTransform x:Name="EarLT"/></TransformGroup></Path.RenderTransform>
    </Path>
    <Path x:Name="EarR" Data="M0,0 L16,0 A16,16 0 0 0 0,16 Z" Fill="Black" Width="16" Height="16" HorizontalAlignment="Center" VerticalAlignment="Top" Visibility="Collapsed" IsHitTestVisible="False">
      <Path.RenderTransform><TranslateTransform x:Name="EarRT"/></Path.RenderTransform>
    </Path>
  </Grid>
</Window>
"@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))

# все элементы с x:Name попадают в $ui автоматически
$xns = 'http://schemas.microsoft.com/winfx/2006/xaml'
$nsm = New-Object System.Xml.XmlNamespaceManager($xaml.NameTable)
$nsm.AddNamespace('x', $xns)
$ui = @{}
foreach ($node in $xaml.SelectNodes('//*[@x:Name]', $nsm)) {
  $n = $node.GetAttribute('Name', $xns)
  $el = $window.FindName($n)
  if ($el) { $ui[$n] = $el }
}
$window.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $window.Width) / 2
$window.Top = 6

$script:expanded = $false
$script:collW = 176
$script:baseW = 176
$script:openAt = [DateTime]::UtcNow.AddSeconds(-5)
$script:collH = 34
$script:playing = $false
$script:dur = 0.0
$script:alert = $false
$script:tab = 'Home'

# ---------- плавное раскрытие ----------
$openEase = New-Object System.Windows.Media.Animation.BackEase
$openEase.EasingMode = 'EaseOut'
$openEase.Amplitude = 0.3
$closeEase = New-Object System.Windows.Media.Animation.CubicEase
$closeEase.EasingMode = 'EaseInOut'
$fadeEase = New-Object System.Windows.Media.Animation.QuadraticEase
$fadeEase.EasingMode = 'EaseOut'
$toastEase = New-Object System.Windows.Media.Animation.BackEase
$toastEase.EasingMode = 'EaseOut'
$toastEase.Amplitude = 0.12
$script:toastIconKey = ''

function Animate($el, $prop, $to, $ms, $e, $delay = 0) {
  $a = New-Object System.Windows.Media.Animation.DoubleAnimation
  $a.To = $to
  $a.Duration = [TimeSpan]::FromMilliseconds($ms)
  $a.BeginTime = [TimeSpan]::FromMilliseconds($delay)
  $a.EasingFunction = $e
  $el.BeginAnimation($prop, $a)
}

# ---------- эффекты погоды ----------
$script:fxItems = New-Object System.Collections.ArrayList
$script:fxKey = ''
$script:fxT = 0.0
$script:fxLast = [DateTime]::UtcNow
$script:fxFlashEl = $null
$script:fxRnd = New-Object System.Random
$script:fxW = 580.0
$script:fxH = 420.0
$script:fxNs = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
$script:fxRun = $false
$script:fxAnim = New-Object System.Collections.ArrayList
$script:fxSine = New-Object System.Windows.Media.Animation.SineEase
$script:fxSine.EasingMode = 'EaseInOut'
$script:pX = [System.Windows.Media.TranslateTransform]::XProperty
$script:pY = [System.Windows.Media.TranslateTransform]::YProperty
$script:pO = [System.Windows.UIElement]::OpacityProperty
$script:pA = [System.Windows.Media.RotateTransform]::AngleProperty
$fxDefer = New-Object System.Windows.Threading.DispatcherTimer
$fxDefer.Interval = [TimeSpan]::FromMilliseconds(300)

function Fx-Parse([string]$xml) { return [System.Windows.Markup.XamlReader]::Parse($xml) }
function Fx-R([double]$a, [double]$b) { return ($a + $script:fxRnd.NextDouble() * ($b - $a)) }
function Fx-Add($cv, $el, $tr, $p) {
  [void]$cv.Children.Add($el)
  $p.el = $el
  $p.tr = $tr
  [void]$script:fxItems.Add($p)
}
function Fx-Lin($obj, $prop, [double]$from, [double]$to, [double]$sec, [double]$begin, [bool]$rev, [bool]$sine) {
  $an = New-Object System.Windows.Media.Animation.DoubleAnimation
  $an.From = $from
  $an.To = $to
  $an.Duration = [TimeSpan]::FromSeconds($sec)
  $an.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
  $an.AutoReverse = $rev
  $an.BeginTime = [TimeSpan]::FromSeconds($begin)
  if ($sine) { $an.EasingFunction = $script:fxSine }
  $obj.BeginAnimation($prop, $an)
  [void]$script:fxAnim.Add(@($obj, $prop))
}
function Fx-Keys($el, $list, [double]$dur, [double]$begin) {
  $ka = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
  $ka.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
  $ka.Duration = [TimeSpan]::FromSeconds($dur)
  $ka.BeginTime = [TimeSpan]::FromSeconds($begin)
  foreach ($kf in $list) {
    $kt = [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds([double]$kf[0]))
    $fr = New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame -ArgumentList @([double]$kf[1], $kt)
    [void]$ka.KeyFrames.Add($fr)
  }
  $el.BeginAnimation($script:pO, $ka)
  [void]$script:fxAnim.Add(@($el, $script:pO))
}
function Fx-One($p) {
  $k = [string]$p.k
  $r = $script:fxRnd
  $tr = $p.tr
  if ($k -eq 'drift') {
    $dur = ([double]$p.w + [double]$p.h) / [math]::Max(1.0, [double]$p.vx)
    Fx-Lin $tr $script:pX (0.0 - [double]$p.h) ([double]$p.w) $dur (0.0 - $r.NextDouble() * $dur) $false $false
  } elseif ($k -eq 'fall') {
    $oy = [double]$p.oy
    $dur = ([double]$p.h - $oy) / [math]::Max(1.0, [double]$p.vy)
    $bg = 0.0 - $r.NextDouble() * $dur
    Fx-Lin $tr $script:pY $oy ([double]$p.h) $dur $bg $false $false
    if ([double]$p.a -gt 0) {
      $per = [math]::PI / [math]::Max(0.2, [double]$p.f)
      Fx-Lin $tr $script:pX ([double]$p.x - [double]$p.a) ([double]$p.x + [double]$p.a) $per (0.0 - $r.NextDouble() * $per) $true $true
    } elseif ([double]$p.vx -ne 0) {
      Fx-Lin $tr $script:pX ([double]$p.x) ([double]$p.x + [double]$p.vx * $dur) $dur $bg $false $false
    } else { $tr.X = [double]$p.x }
  } elseif ($k -eq 'tw') {
    $per = [math]::PI / [math]::Max(0.2, [double]$p.f)
    Fx-Lin $p.el $script:pO ([math]::Max(0.0, [double]$p.b - [double]$p.a)) ([math]::Min(1.0, [double]$p.b + [double]$p.a)) $per (0.0 - $r.NextDouble() * $per) $true $true
  } elseif ($k -eq 'rot') {
    Fx-Lin $tr $script:pA 0.0 360.0 (360.0 / [math]::Max(1.0, [double]$p.vx)) 0.0 $false $false
  } elseif ($k -eq 'bob' -or $k -eq 'icbob') {
    $per = [math]::PI / [math]::Max(0.2, [double]$p.f)
    Fx-Lin $tr $script:pY ([double]$p.y - [double]$p.a) ([double]$p.y + [double]$p.a) $per (0.0 - $r.NextDouble() * $per) $true $true
  } elseif ($k -eq 'bobx') {
    $per = [math]::PI / [math]::Max(0.2, [double]$p.f)
    Fx-Lin $tr $script:pX ([double]$p.x - [double]$p.a) ([double]$p.x + [double]$p.a) $per (0.0 - $r.NextDouble() * $per) $true $true
  } elseif ($k -eq 'flick') {
    Fx-Keys $p.el @(@(0.0, 0.15), @(1.0, 0.15), @(1.05, 1.0), @(1.15, 0.3), @(1.25, 1.0), @(1.4, 0.15), @(2.4, 0.15)) 2.4 (0.0 - $r.NextDouble() * 2.4)
  } elseif ($k -eq 'mstreak') {
    $dur = [double]$p.dur
    $bg = 0.0 - $r.NextDouble() * $dur
    Fx-Lin $tr $script:pX ([double]$p.x0) ([double]$p.x0 + [double]$p.dx) $dur $bg $false $false
    Fx-Lin $tr $script:pY ([double]$p.y0) ([double]$p.y0 + [double]$p.dy) $dur $bg $false $false
    Fx-Keys $p.el @(@(0.0, 0.0), @(($dur * 0.2), 0.85), @(($dur * 0.8), 0.85), @($dur, 0.0)) $dur $bg
  } elseif ($k -eq 'flash') {
    Fx-Keys $p.el @(@(0.0, 0.0), @(5.5, 0.0), @(5.55, 0.34), @(5.65, 0.0), @(5.8, 0.26), @(6.0, 0.0), @(9.0, 0.0)) 9.0 (0.0 - $r.NextDouble() * 9.0)
  }
}
function Fx-Play {
  foreach ($p in $script:fxItems) { Fx-One $p }
  foreach ($p in $script:mapItems) { Fx-One $p }
  foreach ($p in $script:mapItems2) { Fx-One $p }
  $script:fxRun = $true
}
function Fx-Halt {
  foreach ($e in $script:fxAnim) { try { $e[0].BeginAnimation($e[1], $null) } catch { } }
  $script:fxAnim.Clear()
  $script:fxRun = $false
}
function Fx-Grad([string]$c1, [string]$c2, [string]$end) {
  return (Fx-Parse ('<LinearGradientBrush ' + $script:fxNs + ' StartPoint="0,0" EndPoint="' + $end + '"><GradientStop Color="' + $c1 + '" Offset="0"/><GradientStop Color="' + $c2 + '" Offset="0.8"/></LinearGradientBrush>'))
}
function Fx-Radial([string]$c1, [string]$c2) {
  return (Fx-Parse ('<RadialGradientBrush ' + $script:fxNs + '><GradientStop Color="' + $c1 + '" Offset="0"/><GradientStop Color="' + $c2 + '" Offset="1"/></RadialGradientBrush>'))
}
function Fx-Solid([string]$hex) { return ([Windows.Media.BrushConverter]::new().ConvertFromString($hex)) }
function Fx-Cloud([string]$c1, [string]$c2, [double]$sc) {
  $x = '<Path ' + $script:fxNs + ' IsHitTestVisible="False"><Path.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="' + $c1 + '" Offset="0"/><GradientStop Color="' + $c2 + '" Offset="1"/></LinearGradientBrush></Path.Fill><Path.Data><GeometryGroup FillRule="Nonzero"><EllipseGeometry Center="22,30" RadiusX="16" RadiusY="14"/><EllipseGeometry Center="40,20" RadiusX="19" RadiusY="17"/><EllipseGeometry Center="58,29" RadiusX="17" RadiusY="14"/><RectangleGeometry Rect="12,28,56,16" RadiusX="8" RadiusY="8"/></GeometryGroup></Path.Data></Path>'
  $p = Fx-Parse $x
  $tg = New-Object System.Windows.Media.TransformGroup
  $sT = New-Object System.Windows.Media.ScaleTransform($sc, $sc)
  $tT = New-Object System.Windows.Media.TranslateTransform(0, 0)
  [void]$tg.Children.Add($sT)
  [void]$tg.Children.Add($tT)
  $p.RenderTransform = $tg
  return @{ el = $p; tr = $tT }
}
function Fx-Dot($cv, [double]$sz, [string]$hex, $p) {
  $e = New-Object System.Windows.Shapes.Ellipse
  $e.Width = $sz
  $e.Height = $sz
  $e.Fill = Fx-Solid $hex
  $e.IsHitTestVisible = $false
  $tt = New-Object System.Windows.Media.TranslateTransform([double]$p.x, [double]$p.y)
  $e.RenderTransform = $tt
  Fx-Add $cv $e $tt $p
}
function Fx-Streak($cv, [double]$w, [double]$h, [double]$ang, [string]$hex, $p) {
  $r = New-Object System.Windows.Shapes.Rectangle
  $r.Width = $w
  $r.Height = $h
  $r.RadiusX = $w / 2
  $r.RadiusY = $w / 2
  $r.Fill = Fx-Solid $hex
  $r.IsHitTestVisible = $false
  $tg = New-Object System.Windows.Media.TransformGroup
  $rt = New-Object System.Windows.Media.RotateTransform($ang, ($w / 2), ($h / 2))
  $tt = New-Object System.Windows.Media.TranslateTransform([double]$p.x, [double]$p.y)
  [void]$tg.Children.Add($rt)
  [void]$tg.Children.Add($tt)
  $r.RenderTransform = $tg
  Fx-Add $cv $r $tt $p
}
function Get-FxKind([int]$c) {
  if ($c -eq 0 -or $c -eq 1) { return 'clear' }
  if ($c -eq 2) { return 'part' }
  if ($c -eq 3) { return 'cloud' }
  if ($c -eq 45 -or $c -eq 48) { return 'fog' }
  if ($c -ge 95) { return 'storm' }
  if (($c -ge 71 -and $c -le 77) -or $c -eq 85 -or $c -eq 86) { return 'snow' }
  return 'rain'
}
# ---------- 3D-картинки, отрендерены в Blender ----------
$script:artData = @{
  clipboard = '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'
  box = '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'
  stopwatch = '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'
  globe = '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'
  speaker = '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'
  mute = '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'
  mic = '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'
  battery = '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'
  batterylow = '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'
  plug = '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'
  bell = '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'
  alarm = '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'
  camera = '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'
  record = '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'
  download = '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'
  update = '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'
  tomato = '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'
  note = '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'
  music = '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'
  phone = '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'
  gauge = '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'
  palette = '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'
  moon = 'iVBORw0KGgoAAAANSUhEUgAAAKgAAACoCAYAAAB0S6W0AAABRmlDQ1BJQ0MgUHJvZmlsZQAAeJx9kL1LAnEcxj/XVZZYDTk0FBwlTQVRS1OBFzpF4EuoTef5FqhddxfSXA5NRUM0WksQzTbm0B8QBA1REG2tBjWUXPw00IJ6lu+Hh+eBLw9IT3m9YHUrUCjaZijoV2LxhOJ6RsZLP4OMabplLIcDEQBLK1m6beb5obc7JHFvp3NaMbX9crWaWJCqOxPlaOB95Zz/5U6lLR34BHy6YdogKcB4yTYELwFePaelQIoBU2YsngBpV/jZFh8LTrb4QrAZCakg1QAl28HJDi7kt/TvH8T3nnQxGgb6gFEsQgTx/5HpbWZUVGZA7PV7ByszN9tqeRah59FxXifBdQCNQ8f5OHGcxinID1DbbPc3KjBfB3m/7SWP4HIPRu7bnq8CQ2WoXhuaqTUtGejKrEP9DAbiMHwD7rUv4+Jfsbl0Ek8AAKEbSURBVHja7P15tLbrWRcI/q57eIZ32Ht/w/nOOUnOOQmEhCQYIQRiI3hAy7YcFi5tT7qWrVLabVxdwpIlarRa+fIVUgVWAVIg3WClWA6U1Tm2BY5AW4RPQCIIiMoRCDHTGb9h7/1Oz3RP/cd13ffzfgdoEgmTeLIOCd+w97vf936u+7p+128g/Pr+h5566in1xje+kd71rncFIkov/wPvfOc7T40xZ0tj6j7GU1Ob64bomnM+KUWktb4G0EPTMGHy/qNKpQ/EGFJKmmJUW+f6c6VU0Fq757fbqZqm3hgzfPM3f7P/ub4fANy8eVO96U1voqeffhpvfOMb061btxKA9OvyA/r1+DPfvHmTAKiXH8qbN28uxnF8pNb6cV2bG8bY1/vJv40UvQFABdCJVmpJinQCkEICKSCmBO88QgwIPjj57xRTdDGmuwS4mJJLMe4T0nNQ+gWj1EVK6SWl1E+P43i37/uDMWbbdd32b//tv314+YF95pk30Xve81T8+Q71fzqgv4b/SSnRu971LgKAW7duxePf+6qv+su/yTn/JqX0J8eQXpeQXmONeR2AlTEWRIBSCiml/I6lXMtCjIghIAGIMSKEAKREPgSEEOC9R/CB/z6AFCO0ViClYYxCCBHjOA4ppo0P4ZKIzonoeQA/5Vz4iFL4txcXF//+277t2144PqwA8K53vSv9ejis9B/5z5Z+9vX5RQ3w6lc3TfM5ROn/YIz+bUj0Gmv5MIYQ4YMHATHGmGKMIFKUUqIQAgggpXU5tCEEgPhbeefgY0rEDwVSSogxAglpcg4hBFhjk9YK8rUpIWlNhEQKWimACKSA4CMAvGCt/agmep+P9F0Hjfd93a1b5x/rz/qfDuiv0uv7uEp+9Vd/9Tql9BuJ0m9FotcrrT7JaP1wSumVdV1V1lo451MIIQIphRApBK8AQkqJfHBAIpAiKFKorIU2GtPkStV0ziEm/t8xJqQU+fdiBCWAlEIIAdPkYI2BUoQY+XCHGJLW3DFwlSZYa1HXlaqqmuqqQkwRfvKbuq0+0HXTR8ex/5fGmH/Sdd1Pfs3XfM3huLpKZcV/LAf2P4oDyj3aM/T000+HcnX/N//NGwbv/6BS6ndooz5ZKX3VWouqqqC1AhKQkJJSKkWujoTEV7U0BnDOA0jQ2kBpPlQEgjEa4zjBe4cQIkLwSAnw3sM5B2MNtNbwziOlJFd8wjCMIAKMsTBGI/iAKL8/TSO8D9BKA6TQNHWyxiRwi0EpRqqqGotFixAjpsndC8H/uDH2f9nv9+/9yq/8yg8eNTV08+a76OXtzH86oL8CB/O4r3zPe96jf+InfuJTiNLvU6TeQUSvJiJorbn3I4IilZTR0ERIAMWUyv2YUuKDmxKIAK01qsryIYwB3nl47+E995haaxD3AkgJiCnCTQ5ucoiIUKSgFHELkBKU0ty7eo8EgJRGXVloreCl+iIBznsoRWiaBkQk1XdKwzDCWovlYkHGWn7VRIgh/rTW+m+eLpfff7ELP/0X/+KffgEAnnzySfP5n//58dfyQaVfy0NPfuPf+c53vtoY8zbE+Lna6v+8rdvX8k+WkjYGWmlKSFB8QAHFhzb3iuXN4KuRr+wQADlgIUQYY6Sqci+pjYYmDVIE77nSEnEl7PsR0zQihAgr1ZSIoKTHDDEhBR6ebFWBUkKIEdpo2KqGmyZM0wSjDYzRBSXwfFABAIoIICQiRcvlEou2QYxhl0A/okDfRVr/rS/7si97Lj/Iv1ahql/TFfQrvuIrHovR/1+893+AoN60WLYNkQKQIgAyxlBd1yCuMnII+WNywSPFWA5OHmp4Mo+l5zSGq6/3PJXHGKGNRYgBY9+DlMI0Togxliu+aWrUdQ3vuT/VSsFWhg8oFBdUEKJUYW2MTPweWmsYY8rDopTiHtQFBPkeIQQACSHE3Aen4EPURuuTkzViTOj7/p9dXGz/Zkqbf/jud/+vL/1aHaZ+rRxQ4muXYZV3vvOdn9E01R+1Rv8WY6o3t21DRARbVWGaJur7Xmmj0VQ1rDF8nRIhpciQUOAPOveHXAH5H77yCdZqvspjRNs0GMeRD5vWqKoK+/0em+1OrmAH70Oe2GGMRtO2aJsG/TCCAFRVVap0VVkoY0CJEFOA0UYqcUDwHkprGMPV2SiDhAQ3OQzjiOBDqfr8mjx88IgpIfiQiBCNMYqIaLc7jCmFf5VS+nYA7/7Wb/3Wu7/WJn/6tTSVf/M3v8M+//yN/3OMuLlcLF67Wi1grUVKKQQfVIiRpmliOMfaUhmVUuWAcPXBDAHJ/w4xIMVU8M18/U/TBK1NqaJA4goH4ND36LqOD3vk75O/l60svHMYxglKEeqqBkNZBKVIXp8GQCDCg69X838P/YCYpJclkuFoKj/TKK3AODr5NW5HACRFSCEmFWOE8w7jOP5IDOHb9s79w7/3d/7O+wHgqaee0k8//XT81XxQ6VfzAJTB6C/5ki+p1+v1m5ra/lcJ6Q9Xtqqqqkq2sgAfNIpxPnBa6/J1tFQjYyxSipgmVw4pkJD/XkoJVWUBEKZpREp8EFPi6Ttf7yEGELg3NYav7RB4+jbWzAB9CHCTBxSgiAc0W1kQw1eCeUIOP/eoMUUYbWArC2ssYgzY7Q8YxwnW6AJXxRD4tQEYpwluHOF8kJ+X2wjpl1OMCUREzjmMw4hhGp+Jib6xturvvfvd737p5YPmfzqgH+PhzG/YrVt/6Qu8xxdpjd9ZVfUNRYS2bZESw0A8TStorUsVydNyVVXy/ysopdH3PQ6Hw9EETvDBQyuN5XIJIuBw6DCOE4iS9Iz8951zmMYR0AopMNaplAIpPnx1XYHAVS7FWLBOAfoRY4TSBAWFRDzkkEz4VluklDAOI7TVqKuaq6ZRIABd1zO+Cq7oSik0dS3vgWMEIEQ4aVuMMQARUoxwAnXJTZFijHToekzT9N2E+OXf+q3f+i9+NVdT+tU4oRNR+qqveufp2FdfQkr/SVOZR2KIsNbGylpV13XpwVJKfDiREGXaztASX/8RMfJhHscBzrnSCxIRYozlIE/TfFXm6905j6qqeAgKAVrxkENSFfN1a6yRfjQC+TXJQ5QfAkXECIK0ArnndZNjuCox5lpZi4QEgkLTVAAIo+Ck48j/ba2BkZ87owJBDqT3HkiQSiyVdpzk8Oo0TS4N46SmaXw2+PDX6/r0W77pm/6HF/9TBf0YV5N/7uafe9VStX+ZKP1hglIxRV/ZWllrFAA0TVOqWgihHLbj9WOehpXSAvmEIxAepYKmFGGtRdcNGIZBJmeSqpNgjC2DVEpJru8IY7SA/hpa6zLF+xBkWzQfwsk5eOchgzlX3gw7ye/HINir4eqfYgIphbquUFdVBufhnIMgFVKVFaIP2Hcdgvdom1bgKH4Q68rCWAOAMAyDtDIVAIRhnPR+d8DkxveFFL8lTNP/59u+7du2v5oGKP2r5Uq/fft2Eujoc2sy36iU/r3aGKorG5u21UZryteX1hoh+HJo8gENQtJQigBQAdKPr/58OPLXYTiRr1omhvB1vVyv0DaNDFN84Ou6wnLZwhjLh0MpWGuhZTefD98xucQYA634ivfygMQYMUklh1RhIsAHD+c8og9IlIAUMcqhzAuEhCRDViWVmFsJNznw7/JqVSuGsXzkapuiwFQhYBwnaG1UU9dRa02k1avcOP2ufnSf8tjrPuUHPvCTP7nDzZsKt2//uq+gZUr/s3/2z67r2vwxo+0766Z+tLIWbdsmAJT33kQo1+04juUAcEXhbQ4D6pDpOJWBKFe63A/OU3w6gpkUlOKJehwnueIdvPd8jRsLazWWiwV84IlaUAQhjQApoTwUKc4PzzhODBPJbh9IUFrzahPgAU4q7fxa8yhHQExQRsEag5j4faisBSlC8BF938N5L5stQSUCf82qrqEVvwbmDjAstWhbLJeLdDj08N6R8x6bzfbvP3d386ff+53f/oEybf0KVlP9K1w1cfv27fSX/tKff1tt66/W2vxpa+26bZu0XC5JKUXTNEEbBaM1jNaAMI7y4cybGkW8I8+VLKV4dJ0q6UXl1xOgpCKGEKVyaqTkoTVP4peXG0zO8dAj1ZArI2CNLRN+6UGNQbtosV4tUdcNFOkHqHpKK0CqqCIFYxnsDyHw74HgPA88CXy4c3+tNO/yubfkaT+GwC1AVYGkQuebIMXIP1/F1T3KoZymSW4dJrZMzBuguq4opoSmrlLb1J9K0X3OKx5/7P0feP/7P/jUU0/pZ5555tdXBc2D0Dve8Q77xGOveAdI//m6rl41TS5VlUVd15SHEqM1rDWIMR2B63RUJUmusFT26SEE+XAVlDIM0CeusClFmbobGKPR90O5dmMMaJoGKQH3z88xjaP0sQQiBa0VmqaBtRbDwKvM5bJF27SAtA2Lti2boXHklWceXKZpwqHrEIIHQPAuSPvAD9U4TQg+lP403wakCE1dc4XNv0+EmBLqqkJdV4iJd/yTk9smcT+rNTOvumHA0A+lGGY4rG4anJ6clBVvXVfx0A3q2eee+/Dkpi/9jr/39779VxLYp1+pYegrvuIrHtNafblW6ouaprLj5DwBxlpbwPN8+PgApSP6Gn+ZGAOEFgcj8AwPTgIBEW91uPVL5SBqbYT76WX1yPt0Ih7AqqrCMAzY7g+8jpSetqosmqbBOE7oug51XWO1WmIcRrjgYY1B27ao61oqu8U4jhiGASEEDMOAYRyQYoL3XMFC8FL9uD0I8qAw0Vljcrx7Xy8XqJsGXT+U9amSQS/jsVzRGbWIgaukMQZKmFMdw0uIMUjbQogRqKoay2Urw2BE1w9xHAfVdcMd56dv2m8vv+o7v/M7x1+JQ6p/JR6Gmzf/H59fVfW7rdG/RymlY4wxpaSrukJd19xfSWXQ2oBv2ASjrZAySCbqvDGiMqUbM4PlAMlVDGmnZGAioc4JfqmNgZF/M8hfVRVWywWWiwXqukFVWWjNlXEYBiilcHKyQggJ+66DcxO0UqjrBk1dQ2vFUJCx2O93GKdR+mh6oO04rmZKWhVFav555BDybp4wOa6ymZpnjOGfR2AmrRg7DTHDTk4OMQ9vWptyC4TAt1Fe4/LtAgzDQCmluF4tVsGHJ61t3/LWt37Wh3/8x3/sI7/chU3/cvacN27cUH/wD/7BP7lcLr5BKf0pWutkjEGMSdV1jdPT01J9uL9kiCfKGjGlIPAK91QZQnJuQggRVVWDiOGnGBMWi5YrqMBC3BJw5cnsI60USNhNc1/J0zz/ni6D0jhKBUwJdV2hadpCCGnqBk3ToK4rLNoW1tqylx+nCd2hK2QVpuvFQpdTRT7CYHuWjOS+VxsNJGDyDjFE7kFjFKwUcoPwexXy+lb+LgjCgCKslguM44RxclguF7C2KpV3lBVxRjHc5IkURW20Iq1e5737vDe89vUf/Yl/929/CriVfrkO6S/HAaX3vOc9+ou/+IvjH/lDf+hLmqb674nolIhSU1cUYyJbGSwXy7JLTgnSP/JBytANE4N5PWmMxnK5YPAbhMWiRds2ZQLO+GWMoawxbVVBK10Y7xm2SSHJpG/4es3MJ1ktMjFZpt8YoUgL1GNQVTX3nosW2+0O++4ALwx7vqJdaSG4jaAyoMj5hPeCZybeCHnn4bx7ACvNvFVetfLhM5m+5z0IgJVlgZfqS0SwxsA7j0kO5TQ53Lt3H9poxOihtcJqtWTAXyiAWvNDEXwgHkZ1UoqujTH87k993dP2da977Y//1E/91PAfxQFNCfRpn/Z0/Jqv+yt/pKnrryLQioii1Vr5EEDEw0CMQfpDJYcO5cNUaqa85d60ritYa9E2LdpFA2ur0o9ZY48OIeT6tqgFopomJ4MWM5diioIvKgHpBePUBlGuyZQinJswTQ7j2BeYSwmVbtG2MJqHrhQZ4M+rSR6ARvRDj+gTQooIsjs3OrOWuFrHGDH5GW4ysr8XpShiiDPuSlQOq9YaVc3YqPcBiMzc8n6uuDx4aWy2WwAoBOymqbBerRC8x+EwghSBwO8xqwAUWWNSiqmOKX7B5NPq6pXT73322WfDL3UlNb/UwxAR0l//63/tDwWPr40hXpmSS0hQk/fc1x1VubrmCdoFD2s1YiCZvLlq8l5coyrcSsjB0lItpaeL/OEziG4KntgPQxlYjgexeTMzb6Uyvtl1B9y5cxdd14kOyWOauPJ0/QBrLtA0NU7Wa1RVzawjAcO95z/nnC8H10fHB0329SmxzimlhJgSrDEwSmMU5pKxBpqUHHpT+u9CD4wRJDcMgRDzDCPVN/9MGT+2RuP05ATjMMDLAuJw6OCdx+l6jWkK6LsBTV3DWIO6rbG53OHkZEUn60UiQvLO//GzqzcuAHy5fM6/ZMMT/VLCSF//9V9fN03zp7TCf01Ep+M4pmmaKAPjue8zRpeDeMw+Z1xTIwmLSNHx5Kpn9lIWpXkmIftwJPcVQgWL1Jxc00lgJ650+Xtaa2BtJf0qE0fu3LmDl166g/1+L3v8VIavdtGiqZlGp+VgGWtQVRWapsFqtULTNKVtYMB+BFMCuQfN1Soe7dEHeZASEirpE733sBXfApl7mt8ndURyztBUlBVwvkXmgYk1UYfDAcMwwPtQ1qEnJ2ukBLz44h2QItRVBWsrbLc7kCIslwv0/ZB2u44OXd9PU/9nvvMf/8NvOjpH6ddCBT069PFLY3BfqclqH1wcp1GxwQEzfiY3oalrEGpEMAUtDyrHvWdEQm15us8kjrzlYWZ5Qt/3GMbh6C1KWXcu0EoswHjIxGKtUTUVKltDEfdwTbOA1hqbzQb37t3H5eUFuq6H865cy0prOM8ryN7yvj/JYWubFqslg/XTNOHs7AqM4QOWDy4ADOMIRdy6BNHWW2sEtOdqmW8CRQRtNA9q0yQsfA0C8VpT+m6lGKTPq59cOfmqZ1lK3/cIIeLkZI2madD3Pfepsr+/cnaGK1eu4OLiolD66rri1maYoJQia3VsmroF4Wt+/x/4L9q/93f/16/5paqk9EtQPdW73kVYr//K/72q7H/X1M06hJCGYaDJOW7oBaPU0lsabRBlz54HnQxUK6WY8ykNrfceXddhv9+XShRCQNd1GKexDB4JwDSOvLJ0fLhCCDK88NrSaH4A6polGrbiDVHwAZebDS4vLtH1XZGA8AZKQRHLMApJhVRZnRprsFwu0dQ1mqbBtWvX0DYtEpg1RfJnJ9E9VXUFo00ZmvISIiWe6FlZCmFkOUzTKFszW0jYzntkxWoMAS54xJBgjEJTNzzsCUf10PXo+wGVtVgsW4QQsGhb7A89Dt0B69UK0zRhGEaAmMs6jhNAYNaVsL5CCDGEpJx395XWX4IwvUdseuKv2gp68+ZNRUTxr37D1/xBA/3fWlutvXepH0ZiCW4s07k2GtZopMRbkey6ka/+YyLGNE1w44Tgebq9vNzi4uIch0MnMJPDOE7s8kH81PH0Hfi6D8yWd34+BKT4wdBaw1iL1XJZWFLTNGK3P2AYh7LZIeFvkliLZOIxEhBVLHomPwzwzuNgLZq6hvMe6/UKdVXDmBHG8hCXq1vTNPCTx2F/QEoJTVMLOlBhuVximjy6vkeKoQx2skOb79QjwgyRAiWC0dzbWtnXZ5yUidZaSCODPFw8aI3jhGG4D+8cHn74BpQi7HYHGeYMqKJyoPthUECILtC16MNfHYd459atW//7J7qKfiKneLp9+3b6n7/5r31O37u/Zox9OHifnHfMdg9eJm2GMaqqFppaQiKgshUqW8HWFawxhco2jSN2+z2GfsAwjths+eq9f/8+Li4vsd1usdvvMUq1HPoeXT9g7EdM44jJsQw4X9Fe1oHTOPG/01TEc957DOOA7tCh6zqGesAnnmStmqGpY04pkfjhxIR8S2R5xjSO8CHAeY8Ygyg1uS5UdYWmbnC53WC320NphoVmnqnGYtECornXxK2EFfOI/NCFmGRJUMNWhqE6JFSy9CAQnOeHIK9C87IiE5p98NhcbrhFSAlWelJrK+x2BxijYS0PWlWdCTKRnHcJoFVV29d/ymvf+F0/9VM/sflE3szmEzkU/c13/z9/467332SMfrXWOgYklTw37HPVtFgs2sKtzE9v09RF6zNJnzVNE+7du4eu6xmn8wEXFxe4f36OzeUW/dDDl6qoxCOJzRBI9u4x8dovT74Z4EYCAiIQC9ucv7+SwSLOVTJLlDP3FGB7mqy8LDY3iMIDiEJqgRxWJhqPQ4sUk0BCNa8jYwQE0rFVJatbvtKnaYIxBnVTiRLAy7ZHwxoDRx5umkBCfsklVWuF6AK8c9g5DySWP1dS0YkIWtqncRwxTgPqqsXJyRrDMBYTimmcsFgu0C5aeOfQNAagTH7mm6itG5rcFNer1dv6avyaNz755B975vbt/Seqkv6iK+h73vMe/Wmf9mnxb/2t//nzxim9exqnNzvvY11XKhMksohtvVpjvV4xaO2CNP4BRCh9YN/zvthNDvfu38e9e/fQ9z36rsdmu8Xm8hKbi0vs9juZQpk6ViobM0YE22Ti7zFR+fh6lNuRD3ZivDBXyowAMDbLtLj8dUj+T4oJYuJUWFG5ryZSMqjwBJ25qvnAG2H8VxVvnJxzvOaUzZY5ptylhP2BxXlRpMYspFNlY6TNDLWlxGTnaZowTiP2hw6VtWgXi/JAac2HnAV6/FA2TQNtFPfcgjUv2kZ61w62smVf75yHKVIbfj1I+NSr9eL+M8/8m/cdc3x/xQ5oSon4cP5Pr+8P0/9rmsbP6Ic+aK11JkFkdvtyuSiMnK7ry69P04QEcL/mHPqByRC7/R4XFxfY7fc47Pe4uLzE5cUFNtsttrsthnEs25VMQi4V7WXmXaVqynUd86QrzCi+UkUzL7hqkl8IwRfIJiFBsQqugPxioXNUTefxk2ExPkhaya7fGJGHKKlijLmGmND1PXNebQWlIGI/g74fcNgfBC6L5fVlIrOpDBQplh8Lq0spoe85NoSAbJXEpYSJNxmmEtIzAOEeVOXBXC5aOB+x2+5gKwvnhA4oDwG/v4lCjACRIoXf9NbPfutHvv7rvu5fP/nkk+bDH/7wL+qQql9Mz0lE6d3v/qZP6vvpmw/d4bO2u13SWqsoByOD6Ysl/9CHTno756CULofUGoO+77HZbHHYH7Dd7nDv/n1cXFzg4vxCsMiXcP/8HLvdrgDglWUFpNKq9Ik4wjvKacljPaX5ACGBaKbjZo6kC0F4mb4w6bO9IoFEpUkF6inMfPlZ80ln2xv1AHXOGAOjDRQUIlgi0vcD+mHAatniyukpmqpm9r82RbRXFguZTujYIGJy/Dqzp5SbHMZhYBBeSNYxBSSxiey6rsBPNBcZEHFFV4JqLBYLnJ2egpTC3XsX2B8Os/JU+temqXn7RSpb9pAiRIBOg4v/7Rd/8Zf+5tu3b3vxYv2VqaD/+B//43q7vfwqN/nft9vvg7FWpRhJaYWqsnDOwVqLk9UaMfHQ0HW94HZUFIrT5Iricr/fY7PZ8OG84CGI99v+6ArVPIEbLVetSHs1ZMqmIzb6PMwkcZQrfSSRHCyurnlA0EoVqTDJVZp5mRlh0Io/0Fw5mUPAhzgrSY//rDEKtrKoBM+t65oZ8YXqR1itVqibGkFYWSkmDH0v0zcbngXBj3Ofng9NbqWKnEXp8vOitC3cOsQjMnfmNSituHLLtQ0iDOOEzWYL56bCO7DGwE0edVMLZTFgGLMpmqHuMIQY4xVt1Cs/9a2f+Z3f+LVfe/jFDE3mF7PG/NDP/Mxn74f9HxiGKRitNQlEVIu+XGuNs7MThjUGX57qpmkKu3uanJgPjA8c0u1uj77v4EW7Y42GVka0OrOnEh9MWYMSgTSBUoSY1XE1JV4BFngISehqCsaIPFg2SypGxIy/BiBRKDY4+kjTdDwCMNyUZiZUAhJxSclVkOTQZ35rXhjkLZT3zBfNatDtdiv+ULzRqRvGM7k/VRjGiVlcRw8SwKSYqrIgufIzxc5olkizfU4omzrvsuWjKcUiRv46ivhA8xqWBydrLUCA9w5KazRNjRADum6AMQbLVavPzzdBG/3bYox/AcCfAxB/OSsoAcCXfdl/v1Sm/x/GcfqNIQRlrYWRq6yuG5BIMlarFTfZhwOU4h/Ie1e8jvq+Q98P2O/32O/32G13fNUf9kx6IJJqxdVSQYG0mIDRUb93BAflKy9G7pcUKci5lr4pycKApM+UPlV6U5X7Wfl6L6+GuWoe2+UcgZKyftXyZ1XBKbkl0GLYwKrQRduiqiu5auflRMrcA838TkUKtrZYti3atmV7R9lsQXRIRms0TQtb2SIb0fLajRXSiXBPSQ5+JuRk+C8XjQwBlp8tJozTKN+jwTiMwmclGZxYk8UmZlERkRon95Ybjz7xbz/8wff/uyN90y9tD/rUU08pAOnaNfd/VZS+sDI2tU2Dtm2ZzmZ0sRxkJ+EgT14l7JihmF+N44hhHHHouGru9ntsdzuRRQTo/IHJoGHKgEEIshFikoQqo/UxTpmrHhHxvlr6xqqq0Laszgwhlqs995oZGSA+GbmhfeCiIvlPikmggDQPa6AHKyvAmyznZw1UdlQWryiSklzkzpZfZ971K61QyevdbLfY7fa8PrUWq8USy+WCpcWin4+Zcqekasv7kq/3PPQZqZzH4sBcSfMk3zQtLzaE/N3UFZqmFqWqmKqliO1mB+cclosFUoophlRXlf2Lv+N3/L5HpYrSL2kFTSmpt7/97fEv/+Wbb3XOf31d16emskkpRRnLzJhkrjiZXJwnevYW4v7zcDigH3p0XY/ucEB36HDoDogpHu2X56s1V5PsoFF+ne9xUOIhBoSyUTqe7nkTNFfbVCrtjJOSeHlm44cZIZhfR/5zuS0IpfqmeVDLMmbZrZNSMJUtZGZjDJqmLpPwrALAbIIPkgeMYThtNO7eO8fl5SVG6fuyBquy/PUyi4pIIUrL1dSNgPFB2GOp7Pe1YjSBpdA8cDU1vy4fAg9ELX9dAGjbml+ryL5JhlDvPKtGRX0bU6KUUkqgV4x+Wj7xqkdvf/Znf3b4eAV4+uMY2ZFSote//vXm6tWr7yKizzdaR6O12h8OaNu27JrZ2YMHkXyVMwMnFShnmqZSNfuuRydVdBonwQJRyBD5ys0W2TwsHfWCuRcVyIiS/FlxAMl/P/8HNCsjMyiP0tPSz5q89dGEOw9USXiWaSa+HrUFOHIfyf1e27RYLBdo6kaYU7YYikXpDfMBze7LMUUokaB03YC+7+dbQcjFSd7Xtm1ZIyU4ciadaMMVNISARix6SMSImWwCIZTwn6lhjIZzvPmqKiaLeB9KpZ6mSQjRtrwHQR72vhuwbBs4wcG11p9WtasPfcf/9nd/9OPFR/XH65f0+3//7//NQPrzRGq9aFt0fU9KMStbqXmq1NrIlcV9XRDYpqpqKKXQdT02mw0uL5mQ0XUdxmEElOzik6wPX76PoHkwyXY3kEp1bJhAUjHVUb9YAHvhl6YC8M+OH+zzZGDFt7PolIiQzZKzFDmlhBSOyc4qG8sWmClzC5qmwXK5xMn6BIsFu/LVTYO6qpBAGIYRXXfAbrdDd+jR9UyK9s7z4UoJ9+7dxzgOxclEEWG5WLCbnmUJ9mq1RF016PruaFuXitW4Fue8/EMf20YmseFRNKMweeWaFxP5ocoWlkpsIyc3AYmJ2aIOhTGGpmlKAFWIeMUrX/Ha9/6Nv/Et9z+eQ6o/jj07vvEbv3EV/fQXYsKTTVNHpZQexhHL5bIw2rNOPAvZIB5D6ahnzIfz4uICu+1O9ugsKrO2eqBR4akbR1PyEfguhywzighUJCDi7f7AKpLBZTpiL6bCUip+ToXlpAtuiVzNSSEmlNVp6XcVjiZpSP89v7VVbdG2LRaLFifrk7IsYCKHwn6/w+XlBS4uL3BxscF2t2X5yP7AuOY0out63L9/r9jzRIGPmHBSCxZL0NqgXTQYxeGZtVTsjmeEGkiaiqnvNE3sjCeGZjzhkxB3qJhbRHmfvfdQxBU0+MBtgAKGYSrOKE7619VqCa00df3gSalXkQFdOV3+07/zd/7Ox9yPfjwwU1Iq/tmU0h/zfoopVXq320IrjbZti59RJtKG4AsmyWz5GtPksNvtsd1uuWLKkFTsC2vuhXAE48QUgcjUfK24r8pbnwzjULGPoVJlKdERCJ/4Ok+JDRUEF9RaM5SkUdZ1uX/G8SRPmXGVkBAfeBATEn8vmhcDvBfg/2ilUdnqZ1H6cr+53+/x4osv4u7de9gfDrIdSgWWMtagbRrUdY394YAQIoaB6XJN27JjnlhBhhDhrUdLDWpbsf0jUFxHQEDQQWh67GzC6s6A4JlNxnRHVZz5tIgNuY1QMByhw5VfxHZsnmbR94N8H2KCjvNYLhrsdp0OKZHR9EUnVx/6hwC++2M9oB9zBf2Kr/iKx8Zx/MoE3DDapGmcyPtQnl6+OuQapfyEQ8IIVGGo73Y7HA4HdF2HzXaL7tAVgkWSyJZcOWOK0uvl/i73lukBkLxM1UeOdflhyddbfl25Dclfj2ieyZWIxYw20IoJFUY2OnmLU2h2+fserUrzxE7Ig5Sar/aTNVarFYw1aGrW3mcHk5fu3MHlZsMHyU1F1ckVyRWG/TiOOOz3sikKxdzWCH0vxKxX0hiGsawrM6Pf+1DQkFjUCzIoZh2WVFlFgPNBWhiG0pIoZaN8VtpoJIHoYozoh5E1U8UHSxSiPlA/jsEa3TqXVk889ug/+vCHPzx9wmAmvs7cn/POvYmARESKdeFrqQZTyQ0q15pIFXK1GYahEEGGgXHPvutLn5SzhgCudlmSEUWrfTStlUMYg1zzR0D78eHhq3ceYBSJBWLZQctVrg205ev9AbJ0BsEV8UHVSgYX9j6KMSKKKC2L9IAIEOOP1rAGvW0b+W82dchS4M1mg/vn58xUkqsz66tU1rcHZkJ1HS8tkhBHtrsdttutQE477A57lrt4h/vn57jc7MrQY21VFgB54DXSx2ZRYYpJEIAgvTbjEV42RVG8p4ZhAFLC5CaM44S6bYrdDokqgbdOFj54HA49rFFIMemJqX2/K1Lzmz9Wwrz+WFzniNIXEdKXV1Wjif9BI1zDwgiSH957V4gQUZwusqtG13U4HLryxmZMNK/otNHF7rrgiXlyzxDQ8f4c6YEB6pjZnsTwNYkjSZqTMTD/tSRIAZXDeHzFh8KUioUQMlvrzIPFA0wq0StVtkJVWSxXS6xPTrBcLIrWv7KMB9+9dw93791Dt98X23FktIEImlRZLBwfLn4YQnmwOQGPUFnOgNrvOoxuQmWYN1o2YdnkVxCPPCBlt0DnvBj36iITyYSU7FdwEKKPdzwYNU0trHvm42YmFh2JB+u6Zr0Vow0mhBA/8qEPfMfHAtzrX2BqT+985ztPl4vmrxpbvZoFaYGCPHnH/kFaK9n6KOF1zr3ROI643GzQHbqyaz8cOsYz5eAYa+eKJQ4bGRKap3aAaD6U+YqPcojLAJVi0fMcGzFkR4+YYpm+j2+JvIdWSsFNE3MnReeTe+u8pcrVPR23D0dKgOzTdHpygqqqy3Wdr+zD4YDN5SVP5sMoZ5se0MKDUMRwMcRia1PogGK7yFp5tgJiOMhLAREEItsG8UKosPnz3JD9npjiZwQjZuiN3aZRTNp88BgGJoKbIy6Acw5dP4i2S/pa+b78fYCJe+IUQrz6+Ce99n//yAd/5qVfqIr+vFf8m970JgKAa2dnv7Wq6jdyMRLjrjTLMvIh1JrdL/gHZ1A9V9hewga67oBD16EXz/fCS5T0t5+LAHy8ziz94hEuyld8RPRhvnYFNsndZb466Zi+RLnPnc3GkDBXXPmAIC1EGbaSgPLCAT1WWGrhZZKsZ9uWNzBMrOZlxTAMTLq+fx/7w4Ffe+awsv3eXNnl5sgPfyYlZ1A/0wj7rsf5xTnun59ju93xhkiGGy9WiyWakVD0VLV8PupoHTrTD1Pxvc+49TiO/P6I9Y7Y5KDve4YSI38vLXCbFXVsDpIAEkKMpBQ9phO+6Ggz+fEf0KeeeioBSFOYviCldCKOvYQENE1dGPCq+FvyFZunv9z/ML7XCxGkw363L1d7ZuPgKEa4HIyy1XlwtUhESGKXfZR3yfS4I+b88YKBCceq7KwpzR9ClmfElNh2RvKKKKd1WMsTeFMXI9pUgFYqvTKvpefetmkbNE3L1yYY0FZai8Cvx2a7weFwkNenyk2BPHDRzBJksdwEhCNVgBCso/T3h8MBfd9jHIeymcoDYn4w8849a/6z/t9a9neaxklc++bbZ0YIEpxj737+Wl40TGM5lFlrJR7p0EqjtqzSjT5kc44EIgopvv1zP/+3v+3pp58OTz31lP64DmgWv938qnc+7lz4TXI4ExEnox37wOer0RgD0nO5956vsu12i8PhIBP8Hofu8ICy84jbnpc0xVMovUyuMZMiATH7LIe6HO4MC2k1Y6iZUJGDr1Is7m98uGbGez4MMQRUlcVqtcaVq1ewaNsH9uxIkCphQZqKdUzup5umKdEzTdPACLjtnC8OJUUNgNlnlB4gq8zwmTF6Xt/KLlfR3Lpkyl0vFS33pvmBz+1HPj/eefTDwKpaYxBTRD8OstLkn7Fp6tIKcM8bSh/NEJP4p0a2umwXDRvsSnDE5Fx5QPphZAa+0pAB4VUp0pd+zhd+4fqNb3xjShwS/TEdUJLYPFTT8qm2qd+SUk5u04WxlKdvIhQhGMnTzoQIVTwyWYh2QNd3xd23XM8pU+XUPL2q+YJL4sWeiRwxBMTg+cMqB4af1ix7MNqUcCyk9IBffJIrOveusZBEQlE+ZqtslvzGwmjCEfeS2e1BmOpWWp95mLHGYLlasIxCa3g/oes7HLq9PAD8waqc+JE3XEeklXjU+2bv+kwEJzVzWpumLvv2fP1PjgH4GARMF8jLGgPvmVOawfwMk2nZxGW2U3ZxHoapuAVeXGwxjFMhoGTMNyKhMrxlgmjplXB3q8rCxygqU00AUowpEuEL9SH+rlu3bkV6OUXs5zug8ganr//6rz/RVv/W1WqllaJEioh30nrGI5EJFzzVZswwV9ecITSNU3FPy6KMfEXxcEEPqCdzoNYxiQNCyggx5DZt3too9jDK0FYOIeA+Nj1w8JFmkkiR62ayksAlx2C7c+z0kXfWuUoWpEAOzDG4fyybbpsa4zhgt90xHLTdo+u6Mj0rbdgKPA9DmU0VmAmPbCWebwN6EB8umzQ1b7+Ome9t26JuarRtw9Q+Adhj5AVIbmsAXqZozUnOhcAiCMw48kbrxTt30Xc9Vsslqqae6XaTF1yWiuNeVfGmrLIWdcXW5Yu2wXKxUEarRIRF8tP/6Qs/5wvXheTwCx3Qd73rXQQAu935J9mq+kyhApK1tpBXg9CycNSMhxALyH5sZThNbOCa3+Rc9fJqsowC6kjMdrSJySBxyNUzJtmzqwK0c2XXhU0UY0SA7JjjzM8kcP96jAooNT8c+deyHsloM2/HJMe9qqqS4lFIJKTKw2mMLV5Lh8OhOCvv9nt0hw790JcEjpwop4Sp/7MQi7IgEMtzEeMdy50hWGUSsnLeWC2XK6xPVtDGIIUkUmQwcQQoNxkSJGs0FfwyIwT7PXMDgkzul5cb9EMPpYDlku3Oy5xAKLIREJtm9MNQMlKrqipzSV1bVJVRKaYUU/zPttX0lp/vgP6sVeetW7fSzZs3lbbVkzGGh/u+TwQQX1P+yICVinqRm+fZRLZpmgJRxCPibdHo5P4wY3JER0Kio95TMofkTihCLRzpf3IbwDonNeOdxxN5FtYpJfIQQlQKWlaRPnlQ4K+jZVpWpOTN5Q8uX7FNKxE43nOeJik0VQXS/LV5gGwBALs9g+eDmNfmRUZekXoXym77AXZSmt+OceIdt9Gm9KJ5+5OrVa6kRvRdla2wXCwxTQ7b7a7QBrXqYSt7RJxJebIWeC7JRipgu99jc3mJw+EArS1i9LyiHka4s1NoxSK83PfnHCh2eonw0m8vF+18TrwHhiircUUhhqC1ueIRf/eTTz75A7dv3/a/0AElAOkEuOIS/QGWtaZkrFExZBKBnUVnyO68E6qqLleyUoR+6EsuT/ZKL+kVQodTEPCY5ABSkhS3eXeegfWymszEEdkQZTZ35kaCCKRVGYjyB2mthR4HMaUFKHHvnDArT5MYkSHrhFKCtnwb1FWNaAJIK1R2KhUwM+Nz1WulgrHdTCh24ZnlkwkWnKHpy94981AzK18ZCz9NosWiYhOuBM7yPiDztI8x6aqqsFzwA3K52aJtGhlcJzhxaF6tVliJxU2M2QeKfUmVIvSHDucX59hsNtjv96V9GIYRCQldf+D/LT75AGAEYssSHgjXWxGhqitg3wt3lqMlpUCR9w4E9bubdv2NAD7ycj39yw9oAoDO4M0LW32GMToF71V5EaYqmen5Kc72Mlqz2VU2amUIyM/A8tEQlEIqPWE+nFGm6Vw9I+YhiAzjaul4PyZ7+/zBpgSQFYKvomJKm9uBgttqVQRkVWUxTa5MpRARXZCeLFFR3cmf5726E5pZdkNxQt4tdtySg8QQGF/x3aEvBrw+8xTk/wTpNUtfS5wcF8XUgQRQz1c+lYExArKGtbZCVfO/TdsWUjdSwjD0RYdUSau2WCyxl89Vi+BQqwopRYzTiPv3z7Hbbfm1Fnk2w4L73R4v3bmDytYiya7KDZOjGbNDinMOVagLzs2r1HwTkGLUA68/DP2b5YCm//9spps3VdMsfu+1a1eX3eGQsnuvEoF+JkjwB4vSTI/jUK6Kw6ErdLthGDBJZGGeUDP+md/4SJxpxBhqKmQEpCT6I5olvQLFFCKzmvs2njorjBObsCrMtorGaDbMlqvUGsPQT0zFlCEzqZS1xV2P9/MS/iUbIisrxbpmbivGEVaWFc4xNtj1XfGEys53PBNSAduz9KOsMeVnK5srNf98RV2gVfkEQ2bGa0mkq+uCRU7TKL6fUwnDrSoOINvv96wqrSuEwM4nOZonyQPZD31pm1BUsNzve+/x0kt3YKxF2y6ZqSYWl5Nz0DT3a6QIfddzGK6sT2t5HVopxBCTVqRTjL8HwD/8BXvQLzk/t+21K29TRClE9hQ6vvZqCTH1yQtJNQ8mSRY0hHEYcOiZ87k/7JiGJTQycwTO5/21tBLCfp83K3SkC2ddD7sOk7Xzbj7hAVw27509fGEXGWNgK+GZpgjCTAbRSgMK8DEA0gEZa1DbCtoyC14LjKaVRvBO6H5Vec9yMvHce00Yh0GkyGlmDikO5MoE7pRYqMO2iUkIN+EI+2TiRXZV1kdIQllCEPtcLdoWq+UKWhsMwwAnkpphUHLgg+zbJ8TIXqNaz+kgWYodpGKmBHgXYCwKlY9td/iW3G63YrNuZPhB4QzMUm7+uz7EQnSBBDpw7gAhIVFkXu5v/4Iv+IIn3vve9374+Jo3L/dXet3rXvOmdrF8HZAom25V7aKs9UBTuWLK2EVzP+m9wzhN2FxumBAihzNEDqxSORE4zQEA8ws3RYYRJY0jU+RiSvAFBpslvXn9qEgV/06tNdKUxNIwldgWOlJpZnA6Y646JUCLW12IqOsaRky6KjG1zW+yEmFgblm4cqKQdYdhLJN6ZqKT2H0ry21GXgoQMaG7F9J2GWYFSjNldaqKZ344SjNpmgZXr1zByekJmqZhV5bdjj1M3YjdbkRdGaSIkgztnJP1dJ76+bAeh1Ywe2mG+zKyknVlmScxjSOidyBty5kIeYDLQWY+oB/YwrGyBnVdI/iAvh+PJOT0SaNTXwjgG37OCirwUjJV+4Vt21zzInSzOpMVvLgYT7DalGk0Y45TmARDG2V7tCvpwiGGmfVOBCVcT2Ekl/hqlhKIB1LktVy+jvlNmbPXCwtJ/pMPKvxxHCLKYKWFCKEzs1wzdpchJmbBm8JSysKytmlQNxVffdLvGc3twbGCFFIVnXeF+RRiYKscoPjsExGSSaibujCvneRxshXqrKfy0UNFKsyimUCt0dQ1lNa4cuUUD11/CFVdMRFlHNGLg4h3HvvdDl2BpQRmImCz2SAlNotYLRdFt1SWFjE+gGWTfA4FyFcKOrKRb0wJRgyDCfIw0YPBF0RAU1sUVaO8nnwLsmlb+BwA34CbNwmyLDL5qrh161Z8xzveYaMPn7ffH2CNSVprKpxOeYKGrkewFguhj2USQt/3CN5jdA7b7RZ9P2AaJxw6tk2pRBLC0gKUvibSvKmpbIVk2VIwhQSjjOzAuTJnllB+4zLJOBvKZpPavI7LFbWI06SHyxExMUVBFDJyRUDSZTtz5cqVDImIfJfjreu6LvKHknLs+F+WS4uNYszAP/HXl37SagOqUMi+XeiZTykBDpmsDenJtfBQIWToqpp74eVyyRij88y3dROTc/q+TNQsT+YJXyUme+y2OziBgmIMaNt2NkcjdkHxkjRSiX4+twEpzSYcKaMRimU9bVsjoWaWleDW1higrYVEDVmniuSZk57FmIgee/LJJ83tW7f8A0D9l3/5lysA+KRP+qTXphhf3ffD0aYolWly1o6nox4yzRSyvsd2s8F2sy3Oark6FCA8zddzPpjZiCHDJNZaaGWgtWIzq6ZGVdVFelsJH+DY+0iz7005MJVMtXVVS+yhEVaTKQ8WYpb4pqInUoplD2dnZwU+UkqhthXapkG7WJYddV5GFI2S3MxK0jmsrWaPJVGbkvhyBoF3qroqPM7j5ObceuBoWRETf6iLRYvVasUK0aqB8w6H7lBCIsZpYsOxw+EI75z/GZ3DdrcXF5cddrt9IfQMA8c/LpfL0qOW3btkzltrpGh4OMmP6g8HEAHr1Qo2+w0ISmiNkeRoQSyQBN3JLoBFr/+6UC0/U8hKulTQTK27cePam53zN0I/FNLDTACOs4dmgRM8KAFD33NYVd9hc7nBoeMpfhB/eExAUzcMgB8NN1m8lQkeWqSwvTbwFAqTqO+Hsp3SR95CWgzICpczanjy8IGHAH6jggweKOlvRAQXGEpi8q5GSsypbJoGp2enqKyF8x5tw2x4JbIV5ybEQIVJle3BVZJtEgiJFCqrEXWEIt70hBzcEETXL1coRJnpvUOaxjL9Jp/KUqME0qp5Wq+qms0nKot+6NEPfGNlAWLe2rABmmSdSv/KLEL2UB3UhKaZCkxGxKvbK2dnIsfh1zoMI7TWhWBijZWA2hHjMMrtpnG52eL8YoP9vseVsxPYSsMFB8SjIAdrS6QQs/ETxeiTtdX1NPr/8ubNmz8sVuJkANBTT/1EunnzplqtFp+33exXKcXknCP+4I3YT3OFyyRj53zBQvuen779bo/94QDvHfvOZ0mrmNK2i7awaspuPUUEHznEaiE5mopxx8VyCW2MhFqhxCQeurkyKK0Kq0kbDRsttwiR//+c8JEPZlZbpgwpCY81RmC9XuLk5KQ4bRyTTCaJ046CKGQUgR1VbFkM5K+fnUlIKciIO9vIYNbQ52yopmkfuBGC99CG5cpByB2cWd+wCK/iTCTnPKaRbyp2dJ7g/TEaoAoHNHjuJfN7n1JCGhL2e4bMtOCsuYIuFi0O+z28bIdCCNjuO6yWLeyKD+Q0Tuj7DsacwHuPu/dfQNdzHz65EYvlKafxyWDlfYRS/B76kLNXCdGHSASdEN78L/7FM9cA3AWgzM2bN4noVnzP3/pbr48ufb7ggSnGSNlIgMt1KETUEAIiSHa0A/b7A7vQiaAr68KJ02E5jFV+raoqKFIYxpwC7BBDwjAOsJZN/I02mGgSCxUU1lRO17DaAGa2uTmu9HmVF2JAW7eyufFHKszZcDZLa0PwLG5brQquGxNAIWCz3eJw6Hj69QFuGmdTBzECa8SpLqbEAQYy5GXTiiNfXaQjH63ssEwAR8GYWT9vRIjoQ8Bms4V2plijZ3rdoWNVwiiCutxvcjzjnAxdyNgpgURCnAF4IkLXscX3NI2oqlnKwykgHaLjA7ffdwIVKvDG2RbG2nLhEQIHmRFpyRuNqCzDedPkH/AdiJK4kj8/UpokLML2va+F9gmTr/cppf9MK3rdNE3JWkuzJUwsNomZ3pVDS11uyLuONdzjiJASjARPQSlYmbo5/Y0xU2MNtHOg49WeUui6QdoISV+TPJ8Mpzg3YeiHUlkqWxXoI/M68+rOSa5lJfQvniq1gMmM3+bQ1pPTE9RVjaEfUIlHfvRzCIMiJSluuriNZBlGPwyld25qtoXZT67IUNhZLxb/plhkG8K4CgFJJv6UgMpaXL9+DU3dSKrdwOFmkreZgfteFiCjkDIKQTlGaSekgpOac+0fEEGmAgV5H7Df74tJQ16rGmtRVSwXz4a5yyUL/4wWCK6yJbWE/S9VmVe85wVA29SYnGd/fc8R673MJYSjsDY+D58yhc1vAvB3n3nmGTJvf/vb4zs+8x12dMNnnbWnNoYQbGX1INEjeSDKZBAkIIUAn6L0IA7DOAgw7aElbEtrjeQTIvG1nbG/cWRXNGMMmkULt92zZ9BRgJe1FnVVo6osNltX4g0PhwMmN4E8P511VWHRLmBrAzdNSKQQSaISK7YFrOuKfTaHXlarPNQoYd7U4jCXo1bathWiCkdlM7uEb466rgpVrxNSsJb2pqkb9phPKA7FUUXoxGG2xWZcYLXiycRfUNanMyVQG40KCSlVODlZF6XCNHFQBHshjaKUdQ/cJCmGB2DALJWJImEB+LAeU/NSgmDdE5sLyy3TNA1C8Og75jHUlS2buWzgG2PC5eUOtnIgZUpGVVa6LhZtcZDOhKLs4UWJEFRAjElFH0LV1GfRh88F8HeffvrpaAAk92Z3BqRXyVqH3wwfChUu/6A+BKa2WcsAvFDJxoGTLFICFGYg3VpTAPh5nRjQdx6Q0KvlaoG44xzKqpr3yMvlojyF2R48R0vnNeooK9S2baCNhTa2yJdJQGT+/QUefvgGnnj1E/jJn/wpDN2AurI4OzuD0Qbd0Esg7IIVl2FAyiI4MhJkwKz4cRiw33fox4GBd0X883uH2rfi+84VHgPgkpv5AnjQGSUTqks0eMWoQ57mq7pmWEq2YE4GHx+CZH8OnFkUZ1PevM3L2qLjApMZ9SlR4Z8eG17kSR0AJsdk50XbYrlc8Q0knAhjDKqmgiJOIRkGh5A6VEoVsSK3PqxsbdsG4zRh6JkwY6xFXVcg54ToIy4mshdOUK958sknV7dv394bALjxyhuPJODV7PlOxGm805HXERWCb7aH6RJbeWeWTuFV5CyhlF6mMxe3u5QwDgOmgVnpJ+s1Tk9PsdvuYIzB0A/STHPvlfu3YRxnt5HMPZWr8dB10FpjsVhgsVwwNucc6qrCtevX8Glv+jQ89vhjaJsGr37iCex2e/z4j/+4WGIzUbdtW8l51yBqxHNophcqOfCHrkfXd4UfkK9WHxTqmr0+y+rVaAz9gESsd4oyvReZNQnJWQG1qrBYLlDJa6iMhbYzjOWz1FkOW+4zffDlgGVCDSMds3FFAenFaCylUEwb0pFKNV/j/HWD+IQqnJ6e4urVK7jx8MPYXF6iafj9CiHi9PQU290BF9sOWhtMU/+A6ZrO7n5H0TqZP2CSLo4nshBQMUZSRG9MafkYgH9nAKCi6iTFeJ17nhGZOR8kC10pKtN4foNTTPDOY+iHEjmtJfDJHJFvQwgYJ5YILBYL8WBXUGpkpvl+j6tXrsJes+gOB9y7dxdnV65KzLVGP/JhzluHgqWGhKiorE8VEfdpYrNjrcXrXvc6fMZbPh2nJ6eFWPL444/xZAvgB37wB6GVwul6jeVyya3AOJQ249iZhGmFTmJvUuEG5E+ZVEQIDIi3TQsjQV6HqkM9cF+73e7R9z1DK0dpG1qzAnS1XHJsuLVlE1T66zQrVY01spXCTPxWM1zn3ZHXgJ7NKn6+MM0k1dmIHY8XIeHxCrptl7j+0BI3HrrBFMfAt+ejj9wAqft44cX7BcE4Xa9wdnaCcRqFwqgFnVGoBb/OufaZDK6UKbCd0vRogH9VOaBa68eR6PRwOMSu7+nk5ETs9xyOiURa84mfHEMZOXUis1YUeOOSw02z8s+HgGlUiCFhvc7sIo495JyeEdeuXQUAbLc79N0BVgYO1q9HIWoEFosJ1Y1hJwtFkgEPiUrse9y4cQOf+qmvx7Wr18q0mBIhBSacPP74Y3j+hRew3WyxWi+gtcXlhgO1Ms4aQzza9XMPV8xthXiSjUYp5qBYj7OzBqenJzLREhZtI8wnxnnzxE2yXl20LVbrFVvi1FVJJs74rSIFZaj4cc5CwlnlihhB4oqcJd3WZp07Ccw1u/jl6//Yvjy71ZWonqMlRD7wq/UKSRYcVWVx9eoVXFweAGKYbtHWOD1Z4sqVM9y9d79M7hz9GGGkouLoa2ZITpGihJiI7DKEeKUA9TH6x/uhxzS65H1Qh/2h5InzlOeLY4ZzI5zY13RiZVNc4450MwkJPsQ5FjpEHA57xBSwWCyg5cM6OzuDsRZucqjqGm3rcP2hh3Djxg145/AzH/gAT4+rJZZpWWhuOY89eIdpcnBSNbLE4NFHHsZD16/LqjEiMfF0Th5ZLPCKRx/FbrfDNHk418sQ5oAUZ55q4BoTZUicJsZYVc61p3kbnytuVVVYrVaiNhB5h2JIatG2OBx69H0nmKNGu1hgveK4xONIHaUV9JEsNVPzimKz6PeBKK4Mefedk5tVjhqHOKWEAFKM+x7H8VCWMscjJxNCQXG8Z1tGCOE4gRADy0LqstkjvOJVr0BKnKGUt33OB+x2BwzThKq2wnNA+axyEVSsPAxKkQ4pveKYLLLo+xFumhIhoRt6VKaSpypCKfEjCtl8YGQK3TQbXemkELMLXOIPlkSn4hMQiQeDQXLTs6X0MkaslfQi4FXZZ33mW/Ca17ymCO2effZZPPzww6iqqsiC81ou75IzwJzZQhzgmo4wUF1Mb0t/hoTlcilDwVSItCGAlwyBFwkZHivR38kfSYPVkbg5FZZTdltZLhaFgBFCK0ZfkqwnK8Oc+nEsXGTaoAFhTmnO7iVZzpLDx1ISEzSNEl5RqHQSNpbhqRAjxPXpyMuK2FayXLuinzeWIa6MqRLBh4jd4cCHddFiGCfUjcXJCWPIxijU9Rpt26Af+e+dX1zi7t17pXJmmUuIQk7PQx4PekwSUfTIzZs3lbl586ZJlK5O04jgPCltQNEViCBvRyixJIDNpFh7nckSiBHxSM14nGvpJZ+dijmDPLmR13AQ44EMO3zqG16PJx5/vADhb37zb0AIHhcXlxhkhZcjV/KHRKCSJ595l4eOU4qNEfLxsRX4kTOJMaJiFKm01UYOM/ffyBsZIaZwFOBxWNdcAqyxQuTggIN+GIUnQCCloY3IZaiVpLlqdlGRHjPv4RWyNoqQPENTOpvi0pGrHgBFCaTmVLqCh/owS7iP3QGhZhlJtr/KbCSh2GWF59zvslwk+8NxmkvFbRclPHzjOvqO0/DW65VQED1efOkCwzBitztAia6tCP2OUs9iTEdesgnO+3Dr1q1oFotFuzscHvWizbFGCdwwzka08sMmcZ7Lg0+O7wsCl9BR8huLwpjdFCQv6eWJcMcH1nsPbQwevnED7WIhYV2MIb700p2CO4YjXkDhKmZOoZbcz6rG5eUlXnzxJbzmNa8uvM+8edJK43xzie12h92WQxuY5OuKDiobebFuKZWUZC2JyFHCEJKYyTKcxSSOpmGH474fsGhrxJyzJLS7pjElZ8mLB1TetMXIDCtoQINpfUQEXx4uHCXjicHYkZ9Tyo4kKSImgopKfi0deQTM/WeOrzmSnHP6yKJlGUlVFXFg3w9FZnwsuhuGEcu2ZbNfMH56fnGJ555/CZvtTlKuBRsngtUKwxjL1yj+BiSpVmwg98QTTzzZmBgvDKK54XyAc1P5cOYpUBUoIzfL2Zm36/uSO5n9YFJhQOVcork/yy+SmT0QdhHhoevXsVrxU9d1HWIKWK2WGPoB//6DHxQFpSlVMyQ84L/EQ5ctbsPL5QrjOOKn3//TeNWrXom6qcsTqpTCMA548cWXcHp6UowNhnEUsm3O1Jx7o3wDZP9QNofQRVEatIYmxT79NQcOHA6HjAgjSpxibkW09JJBeA0Z26V8QLMqNQ9CShW9zzQ6TG4qeq85sQOFkF38ABMQUijs9fyAcIEIJXWP7YuO7IaI4HyA0lGcoRfFgM2H9ICtJpvfBjgfJIg2ou8HNire78V4rIK1bHNZ1VW51rMnLJBEDi32cHwDPPboo/XCDEP9sFLxNW4K8M4rThvjLUF+ooxmK8WxZxxwclOJ18t8wewPmWEoqNnUNfMp56Q21ucsFgygP3T9IcQUcX5+jo985KP4yZ/8aZycrHH3zl3cuXsXRhuGLKQ3M2RgyRb5slJUMt+1Njh0B2wuNwCA9/3QD+Gh69fw2GOPo2kqnN+7xP379xDkIVuuVnilsKY2m40wsHKUSyzq0kxA9s4XZpWVf7XIHLwY0vb9UABtL4TtGHN1Y+18bnNIaWgtxMco8o/sgz9N5YEZhhF7ybD3E1slZunHHINDxa8gU9vyIVCUNfVz1E2+zvn886ZPKSWKgIDr15kHWjc1jDZCm4xltWuswTiwgwkrVyeQyJg3Oyb0VOIlwBxb7rW7fizr55JOQ4Aiw1JFruyvTNVwzcQYP5mQbnj+ICjzI1lHreZgVflwhmGYe0BpnBURosAdGY4xYHA+Z7Fnv3ctrnfLxQJXr17Fcr3GnTt3sNtv4RxLEn74h/8lzs7O8NJLL8lO3hQi7zRNIJ3tZrjiVJXFcrkCkHDv/j3s93u0Da8vf+Rf/ghOT8/w7LPPi6lqQF3VeOSRh6EU4d69+6gqi4cfvoGqqnBxcYEDgBgHUVjOg0tIAZRm/6lR6IH5hui6HuM44erVq2ibWtjxXM1YVqHKjpvtGBOSsJbYVELcPJxnKEcGG+85gzOrQWOKhbFEwic4vva5EocHLNnZij3OrihlQIoFWsqrUOc8FotaLBwtasGwN1tmNvHiRZXhcppm2Ky2FomAzfYghrqcTrdaLlDX9ojpRaXVKEkrOj9oGgT3aIrqqkl+sElZE2NIKSWio3VZ07TFHST3jrmkZ+cLlhCIWvKB7EuuvFTNMSzZ9P/k9AQn6zVijHj+uefQHXijYzRrZ/q+x8nJCZxnjU/btmLAFYq0gY36gXbRYtEu0A895wcNY/F2H4a+5Pk89+xzINmKrB9dwTnHhJO6wnazRds2pc3ImxivPWhi/NFHP7viIZUAWi9xMYgJxtIDa0XO5zRFIqwfEAxqhn1EmptdS5xzbL2NWNqk7L6HozUpSn5YkMldzVzSo4OYDwL/2uw6+EBSXlRHDtEMF9ZVhbZtGGfWqrDE3DSJPz2Ef+rK+rWRLVo2X8v+BlrxA2q0xjhNPFQf9cBEqaAUXMsVSClDidaGSIWsxNN5LyvM7XGaUFkr9ChXNhohZDOEOXdS5aQ3wdZ88oUxnmP9qipLFCx2EnvIeZLcw7rIDJeQAg6Hjq/2OM7hrAC8bK2WS45f8SHg3j322szyaC2Vu+8HLBfLEuxVGQ0IrscQlcPJ+gQE4oymiYkpV69ehdYam+1WAlwDNHRZ4bJwLpv3UokE5PdKo6krXL12dSZFaEIslS4b82VjXc1YZ5FkG1gTRMYbgWxAIR94OEqQyxN4sc7J3v5iGqSywRio8DmL/Fu+hjpa14ZiT4SS+Vk2Ufl7pySwU8QwTiJblgfVcqhCHrDbpsFq1eJktUQ8cqPO2PADujYUpWomOBkoumrI0HUFo9Q0JRKHCQJgSaEfB2EnKXHCkD2tiKaMtXOiLikkCmWtlvFRJX5ORmtUNTOMNpcb1mqLW0nxABXDhdGPmNwkyRb7kp6W099qrcVW2mF3eclUMcl518QDDDfs7AyixBOzadg8axwnVJVDSgZta7Fer+Gcx3a7Qdf1MBKytVwsC0WOtzj0wBubQ2o1cRjsNE2oPZMh1iv2w8rbJKQo1ojDAzxWJY4cbpowjWMxqU2yVlZiWWitxShLEVVS+PQD8T7HEp1slJEdp2OYFwrZII0HPcxTeQogZXGyWGK5Wsx5TFqX6htTwjCNoCnJ8KVnP6wQEAJb+jRNjfVqhfV6yeG4ux1qYi2X8/E4HG5+L0vSioYxUfngr5vo1SdVlVzVIhdFrlhGFXuX7AXKxAVXbKPzKJj94L28gQVwzkRhCQ7IBrElTjAkxOAYY4wok/EwDFi0CwQf0PmO+5jVknfmANuJH/bwzsMIqQKQ5AkhOTNvUbNMQhKDS3iWvK5xnGCtxXq9QohMK3PeFXeRqqqREooxBY4cT3LAgyb2d4Jc13fv3IW1FlfOzpiSJxKJnLxXmP2KidFZHBdjlDYsFitGhFg8Rp1jKM7Kg+ocx0o+SOqZNfXzdguzjaVc+8ceWyVYwRhUxmCxbLFcLrFcLGEsozSHbkA3DJhGN2/ztObh0KP0sdPEWHkeGre7DloTDpKG7H0oN0m+07NyND9YRJSMqcj7+ArjnLsHQqqtneWk2ehLyMXW8HWvSEFpabjzFZFd5ZQqdi2Ud6syaOU3wcm2hor518yRpGxjKBiqmxxiE4u7m1IkdtpDUTB68ZBXUDIBczUaBCBnoy8NH7hlmJzHop2wXC2xkJbDGouYIlarJYwx2JhNCXvwYUJElMpd8VTtQ1GiRkRYbVE3nLPeDz32uwOIFE5OT9C2LfquF1ePCkYb1HXFQ+bRAiAIphVTQnC8So1hjsy21mLRNtK2dIghYHLcGjExft4I5Q88D6u5bz02e8ha/qMVo7QIVMSA/Nnz0mG763A4HDAOIybn0TY1jFFIiUqfazXn0/sQ5jWwqFm7rocT/uqhmwWZzG6LUEkVG8wQAyo5MMaot5hhmp4npWLTGEX5QMnWJMtsIcydLCMtQVNSKZWwgyAy1OxMkW9E9rMUtpxsSbIKUnwfeCgIMwQyiUlCduzVmql4+8OetdciN86GY1HgjyD4Wl1XUETouk726yj0t91+h9VyhYceuo4rV67wBz65koKcd//GGux2W0yyMdNKI6qZzaWUgmmMCPsmnJ9vis1N1/UY+r4cir7veCgThvowDEXzn01n80aJTRpmeUcIES5EJCK0iwWiWCPywiA8oLzNJrQu23jnxcnxoSjDk4K1s0JWS2zOcrEEQNgfOmilWFIe5mQ/voK5oE0jL08mH+A8T/JtVYsdoxHaHq82x8mX7x2jn4e6EiCh5CaWn4V0a1RKhxC8HydVG6MTKUU58aFerfgaFPnwJJHNBV5S88lPACiGUh1TCAw9HXmkP5AofLS5wJE7cQpB0nNZG6+0KsnIOf6Zq7DJxhf8MMkaMU5RzLRs4TVqrRFSQpx4teqDkQPGS4NGwlIXixZN2xTnucraIkjLDCelFBDYEjvLYC42G9y5cw/TNGG1WkjO5YSLi0s0bYPFcoEgqc/WVtDGIBwC2weNvEmqqqqEGtRNDTd5yTAd5PtSUWuSohIL49yEEI42MoqKl70+WibkDRIncPBDVuK+5fsaY1niXde8yy9tDA/EUdSz1po5xypyb82cXIOT9YoVscHLQiFK8Bq3CtVyif2hwzj6I9tzKmcqZtMMvjE/YALwLPm0qSp1Q8mAAUASHgRWChERs/Pcy0MK6CjtDUcuGClGwAfx9KGScOYzbndEqM15nPm8hhTgA/sg9cNQrK+tMeK0EZCin72UdM1gfmQEIn8fzlrXGLquTKLsCjJHNl67dhVNU6PrBsb9mhpVrGCFchhCgNvtCqM/DxesGvW4e+8+Dt0BCwnqquuGTSSEa0ASPJEVlxn/G8dRMtuZdW7EypGIcHmxxd1795GQcLJeywPnZPhkcWDbLphRH4YH0k+M0SAwsz8vGpjhxCvMvJUqHgQCq2Uj3vz5acE6dcu+AouYCoHHZX96JHkNEXUliwCaiSdGMN6QIqsxjAF1+DlY/vz3sjshK3/xhFkotY9W76va3uCgBLb6ds5h6PvCjD7u13hVlQAKxRK7rqvZK9JocY1TCM6xBp0Irawlc4gCjiysIfxEEvuX4KNQ+biaRck6TzJVWjns+VA7od2VuOw0Z/1kGIWKRU2Ac8BkJpiRBXZLvYSPHmmMaBctqoavvr4fOe/Hz9hi7g2rusI08lZHS259EYvJlJyEBdY0LdzkCxrhAxuzLRe8Hj2O9jk/v8TFZlNS2xaLhsOySjQ5tz7r9Uq4rjPOmiMIi/iNCCpFJBDaRYuT9RpB4nDyEib7fmZnQLFiKsRt5xxX8kLOVvA+FriI3UOscIi98C4IEOJHxqKdNcWBhejB+YS3i/NAzr0JlqY+bVSMppJGm5S1R8Zc4t4rT1TdVNKTCh4qbYR3roDQ2cJFS48aY4SBfFAxwsjXjFKNUjZPwLz3zoAIh0hx8mUofVZ2lTKSG8/Ei2lyhWBttC2VPb+mbPWdRAQfAxUYJ7vrqZLwppnMUani0NY0NZtRDEO56o02SBVvT6zVhZjctg0Wi/YBgzFex+qyD88Hsm7YMtFKdemHEecXl2z8Kux6Y0wJhuUPH6hrHmj6foAPS/m6R20XKZE9u6LjryuWRk/FliZbZzqQkllCTCmcOOsppfDc83dw//wCq9USq2WL9XolPqITm2PEyL4D0gMrmREIShz7EkKQ28tYkFZQmBOorbE8FJKY+WaFQKTnzOHgV8tVVfO2gfHLvLbnBGBTps22ZfghZ5kzZkUPsLKjLJ2NALzKcKIwMPt80hFeRwBC3g8nUa3KIZ6E4GrFia7Q0WSjlfFKTlybhIyriitbZkpldw4UcgQVInYQXbfazwTbhIQ2NqJu5CUEa+BTgW+MYZmG9xHd2cBbraYuwQlVNeOubFPIPRhT8fg1LaoWbdNI0AAPRTljM7va1TXnbDpybJloNFJiPDEI9ZAXJlQAe2aH8Tq078U7KkR0h76I4o4Fc1pTwaujJJwksGr3/vk9PPfCS6itQV2JQW9WGoQEl5yEx1IJb4vSCiqForogYhWEsRo4yDmRRYExGpEIPvj8GSdSRD74+0ZCAYzSCkM3YIqJ98ZqxjL1UcbOcrlC1/U8xGSScElAi7MMIWctkhKpdI60juVglmteUIK8azZaw4hOxlb89ZXnib0kDGs+cDnIa+ZIzvzGEguTZmtvRXM6cRAZ736/xzjxYiA74Q1Nw+D4MJYtUSuRMrnlYUhr4qZZLBGhgNrYYuqVe0IlOn9jNIbhIBHl3APyn7Gl/ciMLyty63yQsrqVSMFYLgBN0+DO3Xvo+x51VYEUYRwnhDCUBzCbOaQYYdJsvqZIws1SQpicYKSqCCRfunMPzz73EpAirlw5Rds2JZnPyIq760fxUzWi4woYJ19UrF3PycxZQ5VfS8ZrcwuWvVrTEY0sefcvjfd+1EpN1lYYaIRS0kPpOUmjhHWB5aJNU6PrORA1v5ExBrky581QSEkIwPHBmJuj5jjy2HaEg0V4+ftsnhCP1KJiBZ744Bsxd+W8ITYhy76bOTe05C6VnkfMqsQqMAhGikPHvaetimDOSBvRSnAC66haLJcL3jzt91gulzg9PZnTiJFQW8vWNGJpWDYysnrsur5M2YXMcZSxpDQPq3VTwVZWDgS3Hblfr6wpbZg+Gq7yRmsYOF3F5cOZIop1g6Qxhxix2W5xudmxwVfbcGRMzVHh9+7fQ4gBZ6drcWfmhQIMsFy02O07jOOEk/USTVOJAQRjvFZuAC8qDCWivrGfypSet1/Be8AYKGNE059UCHHSWn/EtK0aidTeavNwU9fJOU/xyEco944kfZQ2Of+nYbJDjEfhp8wcR4wldJVMKvSyMqxIJSv5myLRJSKoGBBDKv1pElKr0RohpqKBwtGKLAfWzGI39kKyQi5+ML1jBrB57eYxjNMcAyNfNzfFdV0hBh6kMjzjnMcwjgjOo13XOF2foG0aHA77o6EPhZJHijCN/NB0hw5dzwZcZYDDTBTWSkErQts2XD2FxlhWgbJIqetGBHhTof/1XVcWGcPQy0IgFRPg/IBq4kp1//wS9+9fCPwkeKxSWFe2LA6unp2gbhp5L9jTXxslYD3fDNbwwz+Gka2JLKshpmnCNDgxMGPDsMmFcgsprQs9U2sDTYTAHEBKKW0c9B2zWl1beDcuh3GE1oaC57QNozWC4GBsWMvMk8rWaNsFnHeSaPZgTjwPNCj0OMbBwuxDdLQeRZwDVDNnVEWFoGbntyxLBSl4PxZLch+C2M7oI91+3l7pwuLJ4D3puQJRkt43RIwDG+Mao49MFQJU0hKEO+De/Qt459j87JJtcE5O1jBaw00O3TCINWMjbQc/VDxYKVlRJlxebnApWv+8kuUKEuGmOeiARYEGESjDZAbbc3FYrRlMP7/czIl+0yRGGjwjMJJChe10vD3adx3u3TuHUoTVsi32lDZHoks/a6zB4dDjVa98GKcna9w/v+TWQ6Qt2iiAlDjXMdLCK09XUpxzZHfXjXASqZNvJC9Gb/kBjDElrRVRShfK+gtjjNn7adoeDodHjLVJa01QKOwYRYw9esksspVl/6Ke3YrT5IR4O28FsusdkoI7wuEywTkxnlXcj2PiuUYrBWgFpaKoEXFkBT439Vn05gXmyKSVTP/Lhq/DNKHOuuzscCxZSZOs3qIA1jhKkcqsrRgjLjdb3Lt3j7kIMUBXnHQSA2+avPcsG9kf0C5brBYruZZZ5juN7Fe/2x3w0t178N5j0TaIkcpqmSvLBOc8qroSJ48jMgUxAoAEVLbC+nSNRdtiu90VP6ts251d42YMMn8mSvq+AJciLi42iCli2baylTu6ciNzZrXqcHGxhTUaVloMZjmJoHLyMMaKJNxLW6RLet3kfLHI8Y6tH1+eap1NhvNcAEQQaUDRZVTqYC4v47Zp1IdJqdd5H5KyLMeYtUNzYq4ihbqq0TQOfd1A0WH+/YAH7LAhA5FPEVCmXNdRAHl9HB+o5kgZpRSsskfa81RiYPLaM/uk56tNERAI8jXFDjwGJJcQnGcrGjFzyIsEvv6i5COxfurYDjxHWecpORMjrGRPas3XGtvr8Ne8vNyI5Q+D3/zB+Nnp2DmWjMjgBJIwBeGXOjmwq9WymMYy1phQl5hzzkudpgnnF5dw04Q2tzKy3eHBa97Rpzjv47XWMhw6tE0thOcErVH0ZzlDtKktdvsDTk6uCLYdigHHNDls9gc0dQWohP4wFkb+NAmnVdoLzjyVzVY285UbIcOMOXeLJ2ECQf9466ed/t7v/a7xn7/vn781xvg2N7molFKTm6CtOSLFznlD+UrOETPDOInWJj3Q6GcGTc4mylVwniDnCsrgsnow7ItQnDIKvS3H1gjbpxBbROOTYaIZJZiZ4g/EHApJpWRy5t9PeMBaJh6xbmzF1jRZo9O2LSbn0I9DqQJMSwxlUs0DS4aNjOarsa4q4VmqYpBQ0t7klmHg25QHOW/EFBEm53B+cYnNZlvWkLy3F3uhOE/K+fPI+34l/knjMBb/ZqUIdeF+cpW2leWsp5hw5ewEq9UCShvUdYP1aoUX757jzp17uHb1FEQK+z1bvU9uwuHA7P+cPpcwM/3TkXiQRJuWH2bRWCWltUrR/83v/q5/9M8NgLRaNOfTOM7hrSXAFLPZbAj8BmgNKzrupmmg1R4uTbOIbb4ny6EzskpDCGUTlCP/klD8lFLQVhyKkZhhnKunVNrKVsXJw1PgdDPS0tvO1EAe7ITQIQOZEZms0loogLPHPJOsCUmnYs6gdURUCrausVqaktrb1DUWC1YaZI0/X8Nc2RTZYsiABARF8IpDdJXVRatfqQqkubeOedgUhKHre9nP25KW7CTUIvhQnKvzwx5ThJsYBD89PRX+gkcIwyxsk1bLy6GLEsxb6wq2MrOSQM5AzqBfL1dYtAteYxBhsWiwO3R4/oU7RTi433f8GUTFpmOig/Il7UNBa0LkHahUUbnWpZoSKYQ4JU2aYgyBlPkIABgiSl/7tV/7rPAKFRElIlXoemyVaGGETGCkB4k+4LLawFqNceI0h2MJaTzSced12jSNJdfICmM7w01MJjBQIp2NeWIvaRO8Xais5SoyjbwtiQHRsRUj61og3kES260155RrBVOxmao6umJCDCXfPMWISa7CZtFCgVe1RrZDWSiWEjCMDM5bYfUQZedkCAWR1ZzeOx7iBF3If4eNGcSyJwR+aMwcKOa8K+8nH9BQGECZAM6CugRNClNyRZNPBOx3e/GS8iXWJ9s9EviB1YqlHRxMpkWByV/j0LGt43LB1b3rBgzDhH6ccH6xgXcOp6crTM7JQBaFoujnDKQYEZWGUSgJgzmALeOwKvtJcfFKSZOKge6R8s8VZ5HLy8tdCAHaaMrNqw9Z6suN9WKxELtBhXEcUNVcTaq6hhlHeJ/tnVGu+xAjTJyDRWVwhw8Bvued7GKxYLA4BESlQDntLMM9RxunGNj7MgiZ141jgV5CigX/NNIr+kyKToBzAdZ51FUtakIe7II4x4EUoiAS1lpYH6FVKuasqlel3QkyMGbKWYyRw3AMVwIcxTsWeqJW5efnNR4QKRRb7hzxkmlzlbFo2hqaFEJCcXUpKX0EGNKF0JPXoryeZPvH/X4/7+NF1Oh8LL5YMYqdpkA+WvP61gUvdD7mDGy3O7FYTDg5WUKBsF4tUFmLrutLT+uyTXllxQgilQEshyqoo5x7pRUsKnYplAdZlAT95P14fEDvVVW1Wy4Xa+dd8sHDdb6kWRQZQcUTG/P3FJq25d6I2G9yVnqq4sKRpM8xRgFJ+H5HgrNxGtlLMw9bmQEuQ1Iomemx+NuTiK6CUN7yUFI2MceNuEBgzjv0PWd5Zo5rnunYqc+JVieVzKMUNZRhtMJHD+WF1qdRoK1w5N8/5zMRc2NlIPPBw+ZJWQgd7I+URJXKPV+ueJnPYCSPKj84xfxVkjOQ153eY9G27JOqebuV/auOTRay1WIIQShzWhhGuhA8nPO43O6glMZKoobGacQwjLB1jbauxGbRSbrLhElsIPmzYOyXITNI9mmURGQl6A3mB0cr5Ewu0UQjpbjTIXblgDrnnq+q6p4xds3+9Imc49VXJkoQWMseEWQro0tej9IGWia44AOiwEQ5BEwpVRzbuCcS4Z2mB7J5kljo5M84HGGnpHS22IMCyqABmVqVMWwpfiRhyB8G5f7S+WICwRicn815fZjJwmK3pTRvqzj/na8/kk3ZDMNpqCq7goj/paYHhq6C+wkLS2mNfhyx3x2QhM1f1aw9zzyEKMl+7NgXHogFyq1JEC5mjAmhqoS1zo4vdd3g7MoZlCLsdjt0XSf4LEQ2nX92A2MYITh0PTabHYy1OFmv0TQNqy5DRNPWLAHJUpKU0I8TetlWEQFKqHVI3NL4EEDywDONTh15PqYCM/ng81o8CQXyX7lxO1/x0zS91DSLnx5H92prTco0qiTB9HVVQVfsMAIfGe6pK5jeMmCrNYL4t+e0i2OdS578k1QVrQI8zfpo3sUSPACTPZDkh8pRgkGQApPjapom9y0zIkBHwasCN6WjJUIoqshQvNvLvl6iZLIgTZMuVuT5EGcwm47QhURs6xhSglIJet4mitnv/IHmjdlu3+Nys0ElqthhHGH2B1RNXQgubOuNAgsxcaQ+csvj6730xtqUlTC7GgubSjIFnPNHwQo8GxiJJQQRxtFhHB2apsZq2ZabJPM5SWtOMxEOqPcc+Zh9RHOW6ChDWIhZVJfKtjCyKxQPwUdY6MwJTop5E/rHv+997+sh5mHq1q1b53/qT/2pH0op/o6UVAHVk1bSvzkYaxB8gDYGhgBr+c3PnpZZQAbp2VJkZzxrIaSEGerJT4YPoXggFY+m5KCThhbTKkTABVdItHkaZ9ZMLFbk6oEdP806Itn1clUS2QrAf15kylWJNTzStMtVpY6gEX4zRV8lEhiWm7CTXWFDJRTX4JwMnbIuXjFvYbVcwFo2GcsE6lTcmkMhd1OIQIrQ8hrL4RLg3Fq+4XwI2O07pMg93snJGt43LEAcB/QdZyllAd6ibWEEjclpcXXTlDZNG1sMxEChGFBYSW0x2mIceZPonYPRFdtNjiNUM3s/ZVFfYbAhFXtyRBxJs1UCoGKKEyKeA4Anv/d7lXnmmWcIAE1T/GFj9IVz7sz7EFNKqu9YN+MlySFl9pDW4k++wNnpKfquY8qaSIt5sPAI0SOBs8LDkeFXps1lvyU68kkvjHF+0Q9IajMVLFdJTVqqaywk6CyR9uJ7VMx1sxY9BCDyxJyB+75IdalgjlogtRxOH6PYeIc4V1mtWRaBJBaKlSS5MfqQYpLoGjdDQsLyJ+ItEy8/+O9qxUFZKosRQ0DvGa/MLtaVbLJItkukFC42O7zwwh1cXG6xaBssFg2unJ2grvla3lRbUcWuUFtWt1bCDV20nADHXq8sxMvarFq8PGPXg0jh2tUztlXsR+y7La++qwp+cqw+8Bw7w/zc6UjqM9t/s2KVjnBzDjtjMrKiGNJmxPgsB8vdSOY973lPJKL03HOH733slQ//KBF+2zCkSEoheiaz1rVHiqkEVmXM0cgPvT45xcUla8q536xl5RbKEJC8n6W0NB9SJRjpNE4I4mScX7gVhk6WenhJ683e55n4y9oXPughCLs8Gd74qLpM2iEGtudRzLMcpwm7/R7b7a4whpq64b6zsmUnjsSS6VxKiTguRouLhgK/N9npLlunp5hAiXg1nIF2OQDeOZZ5GGYPtW0j4Poc7304dBjGnnkMIaBuapys1myqMY7QyuDu/fv46PMvIYaE05MltxgpSVw280QX7QKr1RqtLBgqy4YX7FVgsd93zKInjbq2WK+XHEMufXpKwOkp96Qv3rmPl+7cQ991HC5RV1guF2gai9iPqGxT4meQY3CygTAStLVsmhbibHImyxKmONNLLekXAeCNb3xjMkSU3vOe9+i3v/3tu7e97Su/Hwm/VSmltQa0ZmyTV1e+7Lm1GBHwLpyvkxs3rgNI2O/3nOJAFUjydZRiNn70fEiiRAMyPIMivEoJaNta9vOzRbQuW6aZH5lpZlHgnnGcytWdEqCOdFBK876bApWkYlLEhlyHA/dSYg2e0++apsXVq2aOpZFeid3t9Oy1SQwJaQmIyCm/OcGjqm1JcIPQFlfNEtM0whqD1WpVerhh2MoVG7Hd7rDf7zEMA7wQc6qqQnfohP6ncXG5xQc/9FG4yeHVr34Mp2vOEc1bJKUU2gWndOz2HaqK/fNBDAHV4lVFBJnkOd15uVhCSXI1EWG9XMBogw9/9AW89NJdiYPk4nN6usY0EqbJl3WtLxLn+fYra7uYihNiFh7SURozFP7Ve//pd/00ALp161YyxwK4vu//rVLoiGgpLDbSAlO4yaOqojzdUfTiXEmXqwXOpjPBTPmDt7Yqg4gRY1fn2VPJAagtM2b8xJO1tZwVn4qXOrOYrDHlwVBypWZ/0jx8aMWOcW6a2OCLCCEyomBtBQXAOc6ydMZLKIIT0wbW9ozDUOQiKYIDVoehWNjkyTnDP5n43IiBQc4QDT6gIa6YXqiBQYx8jTUC1BvhXXJq9DiyY/Th0GGaOPvo8vISwzA8sIbNjnyV1dgPHT74oY/gsD/g0UevwxrCdrthfdVigatXrgrPgM1oF4sWlbXF5ML7AfuuK4nJWZ/UtBxXOYwj/ywNx34/98Id3Lt3Xj4XkMKiabBctFAEbLZjicdMOW5bVtPH+3eBkwrdUXo3kDYkQ/OzANJTTz2ln3766WAA4Omnn5YAg/7DJydtr7Ve5sPmQ4SxVCofKlvgmaqqi09T0zRYr1eIMXAWuYjmeEgJGOO8ZdFiB95UbTEuqKqqeHUyqJ+T2SpZCFQldptJypKAJ5SwhWoxKMyQjGxkvGeTh91uL4pPjcvNDvv9AbayOF2vGOSurLQxpgwR2aHZiEdqcHwtZtVoHv4KEygCSSUoa2AB9DGKcpOzjhaLFlYLqiH2lLst+2j2/YCu60Sg1hWJcd60sbkYGzhUVYO79y/hfMDjj78CV85OMI0TdqKXOj05xfMv3sU4jTg9WRf9e26t+n7Ecy+8iLaqcO3aVbSLVgSHkMS/HuPksFrxILffDzi/vGTVpWamVm0tzq6ciItfwmazK3NG2bMXDx9xm8l4ttLZdDHfQgkESjFdaK2+/7ho5gMaU0r0J/7En/iJCP9vrl89+4JxdMSY4eznw3F3wmoPjHfmoCn2N3KFMeMcWwZGWXPudjsoUmgE6A1ugguhSAxiBt/lyuGNzCzPGIepOKCZoygTJdWzshaaFKeZZdkzuBLm9iETafthZFJwzRKJ3CdnkgabXvF1GUIoeZPJSHgtUdGMs/owFbwvHwKlSHpoJaG3PFRqozD2I6bRYewHOB9Ye+89nCg9RzHlMtZAy2YqhyJUdY1EwDjyYDKOE+7cuQ+I0nOaHH7mZz6I7eGAx1/1KCprsNsfME0BqxVvA88vNoghYrFoYKwWswcubD4E7LsOlbFQxBu4y80WbgogzuAQfgW3ecZoLJctYkSRdjDaw6b5icQJMM6YdjEwO6qiklbyQdfQD+QzeRyikADQt3zLt3R/+I/+0a89WS4+01pzkleHPgRM3sMEK3gks32MmXuMk9WqCNc4MjBhu91JxuSDeBcn1Hns913ZVhERA/yiNcpXOgBsd7uj1AmIAMuyxjt7umuDqqLiSKKFrT2OQ1FD6iwxSUlgIc1UNWIeaVWxQG+xYA+o1XIJLZUue6snAnwMRzxLKh9u5h3EFKGJhx+lCVHWi1oxtW1yTvzeGc7zR7hx3/WY3Hg0oM39dmVtwTutMZjGCefjhNWSAxnqqkIIHofDAU+86pX45E9+Alob9JLzXtdWduoDzk5XaBo2fyClBCUA4Jzwfo3cWMA4udnnCUyM4SrJw6vrBranJMyfk0iOs5I2Byco8XrN/qViLkGJ19n/6vZ3fMdGoM8HDihIqPYf+fePf+fp8vz7m6b5XcvlQgxDArxz8NbyVknYz5PjHfA4TdBmgfV6LXmeokUJAVNdC6ZpjuL5YqmqbJbK/VH2n49le6RKInL+gJSI+fJVqI1GlawYwzJENI0TkmIOAOXdvNGszz6KU8xVtW1bcQBuBC5qip34ar0SGhgJThtKOl1m4ZMccH4QA4KPIAoCQymQ4Wrqw+xw55wTixslkJHlHnTk7PVKvLIOhw7j5Mo6dbVcCn+BH8amMoIG6CJ2bNoabVuxLCemGXfVGt5PuHK2xnLJyXrGWNy7f4Gu62RzREeCulmJe2zNwYrWBuv1EooIF5stt3RFezUbgCTMCSkv7z3nopUQAkZj1d8HkG7dmm0EzctDx27fvuXf/OYv+X7v/e+yVQVKKANJnjBjJEisovR8TMptW6bgTc4jTCNsVaNdGCwXCyzaOUjUi62MtQbDMBY9TkxzGkcWv43ypGXGUF3Pu/dhGNAfBlTGstFV4U2qIzsYXqG64EVVmsr+PoP+p6enaJsGi8VSDospsoamaTBNXtqPCBd9qZpaHJa1ZjJElPXjnGUUi3co4MRH05c1qTVa/JBquZE0lquFtFMe9+6dY7vbw1gDpdjcNytnO7F1tJUpkT7WsBtKTKnYtp9fXCD4gPasERvLgFYUq0SEO3fuY7s7cBy4JKTEyJUzowExZq5rAiJ7h169corTkzUuLrfcMsTZMC5nb+b9f04ayTon4uSqeenJlqA/1O/oe/iXbqWf74Bmx90frSryWmntJk7yyCTcyflCdPXec1C9TGfDwGrF/f5QrGUWbYvTkzXGaYlpZHe0w+FQwlIXC88emopfjJGVmnNse6PVhKRmj87ZmY09z2NgGMyKK1sj2xAeOPzcv8QEXRloa0AhwigLWzNAvloucXblDASF7W7HQ9diyUOCMdjvOjlYrL8xQg1kFxQUBn+BxXLK3jAKDKaLdaPVGiSbo+zaksRS5vT0FM5N2IjX0/nlBstFi8ViyZE9AIzmEAgg4uEb13i5IMpaPuArNAu2/7l//xLbzQ6nJysQEbabHfq+R4zA/tBht99jv+9x7eppIYtYY+BjKuEZMTCDCTtmj9nG4Ma1K3jo+lVsdwc8+/yL7Kic9WbieR8jihdByWpKM8uNp3vBPxnJv/3P//nf3wEPJja+/IASgDSOh59o2yvvXzTNGy6nMSbWwsG5CdPIlU+TQiRg8D6/mtmFN4aSvDtME05OVkXqoBTb2RjNlWMcmc00jkNxkEuJo2JWy2XJ5ynW41JN+YqtECOTPKZxZOC4qkCrJSMO4vPkJUacwKRnrzyaqpLpnUFyAuHi8pIlHkJ9OzlZF1vuvBzQsuGq6qr0V7mHzpIHpIRxIATlS782u/RiVrZm6xciLBYtFm2DoTvgQx/6MO7dP0fb1litGAJiTwOhHooUuKlrOXABjQx2V66cgZTm3Pp9h+VyAWsqvHTnHra7ffHX74cBXTditVyIC4oqVt5EbKgwOI/KVrjx0FWsFi32+wMWywZnJyfouhEfffbFYm6Wf/ZjI93MWuOkkkyGjkUTnxISKaIE7FSi/+8x3f3nveIB4P3vf/+Ln/EZb/nBkPAGIkpBdthimyA945xmO3qPymj2L4oSnpU9fJzDMDqslgs5YBFE/IZkihgzcBZcgYkk4IsrbNMyr7EfBkwk/pzS59RyMFzwxX1Yn5zwjrriTZFSGloodSlFGOEqOs8CtayDN8agqSssFy1OTtaoawsClaGCJLqPPTwn0SrZB7yr6op75Gma4DQvNpg5ZcU7aoIfA29UZHevtUZSPBRaa6BthcOhR11XODk5QdPU5bVHCdoiGZLqquJJ2zOvdrlcICZgt9lju+sQgsd6tQD2B04eyb6vwpFdLhZoW963e+9llrBQYlfeD6MQm/nKz/++cOcezs8vsd8fhPcZjlxKdEEust055ZTqOAvk2OIGiXgw+Z4YFz/6c2Xd/pxX/O3bt/0b3vCGHzDW/pfGGNofujQOI2ViweQmLBdMWCWBfdjkQGESN4scSU1E2EhIwcnJGl1vihw1wztN06Lre4kiOXL8tRbLRcMDyGYDIiCYIF5GRvyiGqRhQN8NYisesV6uinPbEIZCBgkhoDIWVlv0ErQ1jlOp2rlVORw6jKND140lCpz9jLy4JPvSNxsZDKrKIiXCOLniMFxXNeqGD0DqIjwpKJOK91DejuXBkOXBBpXgvicna1D2qAIVryQtvUVMUbwCHIZxxP7FEeOUv062bJyEUNIUju04OYlhnBPnvGcCeQxJ4D1IO9bhYrND3/N7sd0fOE59Ggs8mKRgzE6Hac6XksOZbSOp5DllbnKMyqhvv3376f0M0s3/6Jcfzps3b6rbt2+nN7zhbR9pG/PWuq4+eRzH6H1QvNNOZX2Z/THzdJ4xzSA7c64UDEyP44T1eo2FDARJ7AsXixbtYiGhBoENC6QyApCA2baoGvlAN2jaBo1IMYhUIdBm0krbtuwMPTJxI9MC8/6YIawkJriEl+7ew/1757i8vMRmu8V+fxD8NB39Gx8Q1jEsxchG07S43Oyw3W4LR7Vpagngdej7vmR0ZsOyDCVl5WVev3Zdj7OzK1gtlxjHochbKhkAcyWMIeLu/Utstgd2JFAa169fwSMPP4ST9aJQ/bQxYgtZSYrghLwhZEtuvvYHeRCq2syE8nHC/jCUwzi5OcFjnsJn4WNOUS5+sKJ+LH0o5bYG0Wqrgfg9Jk1f/cEPfvBwdMX//Af09u3bAKD+9b/+4e7T3/LpyxjTb/fOaWFwE8RIi2hOkIgp8YpVtjtBzBaM0WgadkMbxxHDOKJt2yIzWDQLKFKcpgG2mAneiwRBla+9XCywWi35TZYJVIudtrUVxmGQhLpUwmbz4c4MobwpMUJPy4BxPww4v7gsoVM5pmW5aHF6up4Z8ASkEIuWyRjea9dNw32e2BQuWu4Fl4sFS3DHsWyFsnHENLmC5zrncDgc0PV9UYLGCJydnaGuKtkqTcVIIYmF5XKxYOgqJjzy6KN49OEbeOSRh7BeLYtZbuaU1iL2izHi0PXlSnZuKtxdRgWApUg5+kOPrh8YkRG2fEkPJFVS7SDhavnnQZanlMQYErJIKgG3WqnsnuWUwl/53u/5p98nnh/4BQ+oVFG6fft2ev1v/I0vNqb63KqqHh+nMRlrSJESJwjWO2fHn+z/k91FSKpEZlHnwAKeJAcEqcTb/R7PP/8iUoo4OzmRGD7P+nNhAGWSxXK5lNz1uY+6d/8c98/P5fujYKTeh1Jt2X/pUNLZxsnx+nWcMI0TtFZ45JEbuHrlrFj85Pz27ETMlDdfvIZy/11Zg6ZlZ+amqkrAQNs2GKcJXTcUyUVMHPbFaAS3FeM0Yb/vsN3tmeWuNVbrEywXbdndK4GTtNZo2hbXrl3DtevXQUpjtVrjoevXypDTDyP2+w7DMM19uTaIMeFw6HAQv/hpmsphz/BQ/p7jOGGz3Rf8NSUccV2PA2BjkfDQUUZTsUEiKjUxQ2FKGMxKa5VS/AdTn7762Wf/0Hjz5ufj9u3b6WM6oLdv3043b95U3/B1X7d5y2e89TVVZX8LP5UOWivKPUsWQrGEOGKafOn9VI48TFFIBLMNzeHQYb8/YLvbYRxGafapiK9yVAspjUqq9TAOxWty6FkSe35+ifv3z+cJvraoJO46Y7YsJGPJBrsNczqz1uIvqlVh3fAHGUqqciZrLBaLYoSlKOuPdAmZaOoaWrQ9+fPrhxGXlxuM0zhjurLRya8nP1Tb/QExBJycnGC9XuP69asyhKrCjl+uVjg7O8Wjjz6MK2dn8D5iu+uhiD1Lh2GElyvb+wA3Tei6sUSED+OI3aErjndaEU5P1lgtl6ywFWw5xYjdoUfXj0VpyzbhvNVCjPBlGp81UtnzYo7IUaUVYoMNW658bQzF4LdE9OU/8P3f/a+eeuqG+qZv+qb4c53Fn3NIAgAhMqObuu+2tfnjV87OHtpshQSiUfJ3UswuH6pAQEmqpxZJA1PcDJMMxOFjHNinJ8VY+qPJORFfMUkF41iMXQFgGAYEHzGMbCWz222L3Nk5cQCxFpYBmeIMcnJyIsyqKAwnBuEVVeh7JkYc9ns04tAxDEOhteVomRxW9YC+CsBi0Uomp8dhnLAXL/0EvmG8JJtkf/+6acQ0KxXBmNGE0yvXsFqvOMFtmjgOMaXiP5BhLICw2e5x/2Jb+j1O/GCWFVmSYIaIumFKnSKFII52lTWoK841ZTMwj6n3fCBllsgao5yDWteG9U6Cd6ajKEV1dENmWQzn188ivSKvwXEbEH90l4bvA0B57/4xX/FyQAGAXvfa175w5ezK29q2fYPWCt5HCoEtnEmmziQeTka4knmQqiUYQBtT4rjzFufQ8VqvspYFcgL0Nk2NuuI1Ys5EZ7iKxVWZv+i9k0Z+HtwykJ+Z8qwb97DGopYYFyfqTd4NS+SN48q8XC6wWi4LTshRjMzMH0eH/X5fvkffd7DW4OzslJUAjuUP3EqIFj7FEs0yDANIaSzaRTHDdZLKZrQWLHhC13XYbre42Gyx3/Oac+hHbHd7vHjnPg77vniLLhbcVgBMFNGafadyXpHSCou2YahKZDyr1RInJ+vCJ33xzn3cu7/Bbn/AME6YXCitEIlnPPsazGENc0rebExmjBHN+1E8OOUQW3Zy0dqIRi1QivGv/cvv/97vuYmb6jZ+9tX+C1ZQxloTEdH0xV/6pV8zTtNvJlI3lCJEkPg4UnkRSmCVbHPjnEeICVa2Q4sF54mHmIpt3/n5Oe+Om4oTygI39iqvG0kXEyqGdkiGkfSASnQcx5ID5Itqk9n/fT8ipUvcsBYna6GlyUGbJo+6zr6aDn3fcWCBpH4MwwhjOu7PlkwyhoDlq+US69UKTkjZuf+qZec+TmwaRoorUkwJq7ZhToDkPDnHAWZ1XZefk1uiCdMwSXxNQN/36PsR7WKBq6dMcWMh3ITR803GZhlUkIa6tuLup8XFb4StKqxWK3T9gGefexFdJ2z96AW/5VuizgZpckt2g5fFRyqCPT6gmA2Lj/ICykZJmFjeeyjNsKHWhmIM/0JB/b8B4NbRWvPjqqAAcOvWLQCgH3rf+z7y1s/87Git+a3OOQ0Q3MQ+kMUXSWuMzuHifANIhHOOIzRGwxqLYRxxOPRYr9j0tSR9CGY2OVeMp5hJk4psJOOOlSQFD8NQVosQzml+o3xxIWaCSggeBIXlask2gMPwAOAPqHLYa5HaZm5mOoKMotDL2naBqjaS4xlFLcoEmH5kMsjhwIa2fE1qrFcLnKxWXI0nnuy1MThZrzlEAWDnkBSZWWUtFguOgwGA5XLB26OmKukkWZee4aEM9mdWlhIAnlfJhLOTNZwP+NCHn8Vuf5BkZVfShr0w0R575cPwkTdRuZcvyYFHioGM59KxqjaHg8kwDYmotNpmPm9wEX/m+29/5w/+XLjnx3VAj0op/YN/8Pf/TSL1VmPMa0OIMcZIUfDFGPlNzXHdmT2tdc6KBO6fX+KFF17CxcUGh67DjRvXcXZ6IpNsNlwVPqnYt+RDYwTH04JdZnwur0dzL5alEU6EcUzm4Kk/43dVxZuZTMMrXvbiX8TeS5xrNE1TCbiqqqpkyLPpAWHyrig7uSoOxb80mxjUdY1F2+D07AxN25SEjRQjlsslK09jmm1x8rAih947D6U56aOuKyAmDCM7KHNw6wQn0zbrtdiOmxQhePZQ9d5jvV5Ba4WPPvcidvtDSf57cEWZcPXKCa5fu4Lziy0Oh06GVZJClMNrc5JdlAeQ9WHa6NliUxYJ+UD74IIyRsWY/ka/VX/1hRd+2v9Ch/NjPqC3bt2iH/7hH57e9MY3X2itfk9KqQ2B47t9CJxZkI0NiJ/kECKWywXqqsI4TLi4ZDlC2zRw04T75xdoG47Z7rrskjcnfGSXjdxTWpnmnQvFkjzGWByXc5JG1uBHISVkA67JTdhu92XHbq2VzPVYWFD5w1iuOK57t9tLwCkxxU2u8WO77exz30s4LovSrLh3cP7RUlzxYkpsonDopB+ritzZ+9moNpsvZC7uMW+1H3liH/oBXT+g78ci+WaxWioD6WbHyoFcSO7fv8Tdu/cLMTzfIIpU8ahaLVskEM7P+fOiY+pcikdGuFTyBCAHPOfDi3dRUdR67xJxee0oxD/zvvf9kw/8XKD8f/ABzSHiP/ZjP/Izn/lZb601qc8LISatSeWksBADqsKJFAmvYrY1u9JxI8/TY4W+6/HcCy+h7wcmXsg1kSf6mI5kvmpe8+WrJkuEc9+Z1YfHib+5H7KW15tJqkbT1Dg5OZWtF/es2Zd+GAbYiiXAeeDRSqGp2Z4nURI7IAg7ycD5o+xQUhjGETGGcjDZ/poJ2rvdFkQaZ6dnbK2dEpwbyyEfhhFQJMYLCn0/wrlJVp4jDl1XBrIcMzNJuFb+qEKMuLi4xJ2797EvIjuFl166i3HKw6UrwrZ8ONu2xsM3rrFz88UlguC1hfUuToWyR2emvzi8pJiKRXpOpzsicMe6ahRi+t+G4eJ/eu6556aP8dx9zAe0rEBf9ymf/tOk4qdrbV4LIFpjSOnsUGcEdmHmeNavZ//KDG6TGD+AFMZxFL5oDUJiIdZyiVYyh3Dk354DwujIRSRXWKV0cc/IMpC8f2dzBC1WhrzdaRct1iuWqUzjxFxUpcpEnyGnEHzpQ40xxa46D04r6SuRohzGmbSbDXa99+gHTkZp6gZXr12R9OIJfc+kjryvVoqwlGp9cXGB8/NLJtgoQn/oCuQVvIcLHJc4ja6YOcQYsd8fcPfeBfphQl1VuH7tDOPocHG5RZQt03F6S36YX/PEq/DIww/hYrPD5WZXkl4gPq8mE6wzrHT0OURBTIJErOdNI5CSNZUiUh9ItfnSH/xn7/1QPkuf0ANawPtv+Nrdm37Dp20p0e+sm7qNIcSUIjVNIz0eO/DmxDXvWctE4BwhJb6gmWBR5Wz25UKgoQhjFNq25dxLW81BqzHwFipEYQrpohpl6cgczJqZQnxoJ4n+43iYGCLGacTZlTNYa7HZbEu4q1KKXYvbFqvVEqPomXKsTHa/M4Z/Tn4QuLe9enYmvqCpcCvz1ZdEZlLXLYKPuNxscO/ePQzDwK9nHBGFBD05x4fzYsOy3/USWjEPtB8mXmaMA7cgQYZQq8UwY8L+0Es/eYqT9QJaG+wPvK3KdMi8cOD8KuAVj1zHE4+/Ct4HPP/CHYyTYzVtJoEopsyV/btU1OM0P+emGWICIaWYiBSsNQdl7Dtvf/c/+M5jOccn9IDmPf1N3FTp8+IHY8RvMta+TqAhItmlp5RkMmXgPaYEKx8su1VUR9Ss2YceEUL4yO7EHoAqHqL5+p17zjkhNIRUPCqbpuEhCyh+mXnVWJzwjGbveDmIKUZ0fV+AceccjDG4cuWKkHEDlssltHhP1XWDpmkYViMlVZv9i1hkZ7Far1BVDcZ+RN93SCGiqthP6uLigjdg01jcVCCtiJsm3Lt3jr7vYcqNZOCdK4czxlDshRYLVqD6mI1tPUDAldNTLJdtCblw3ov+P5QbKEY+xK/95CfwmiceA0D46HMv4P7FprgA5h45Kx2yHSbowRiZ3GIcb5BSSsmYShFw+6Gri//6mWeeyVyP9EtyQAHgNm7jh37oh/ynf/qbX/A+/k6laaWUSkigTBJxPmDRNCKRrUTCyxEkTVUXd+UYE29/FNP0RnkDM/upl0Q7BqXbkmmerV+miXVJmXtYUjDaFrVEF+ZKp7VG3w/Y7znPva5qHLoDuq7Her0WPf9wtA1JWK1WUJoPYF03qGuOY2mahj2pqkp8SX3pt3JvRkrjcOhYchEiTk5OYG2Fy80Gl5eXnGff1GiEk5pSQt/xrjxG1nrNZBLOr+fBiVlgJbGEFC8RDoyrcp/flogaN7mSCVDXlhn6kod09eoJHn/Vo3jk4Ydw6Ee8/wMfwp2752XyTnEWt70c56Sc3Cd26vnQFxI2UiJSSik6TxT/1D/5R//gZ4CbBNyOH895+7gPaE6b+bEf+7EPvvZTP/WMQL+lsjYZo4nlsnwNb7Y7ADx1b0Td6STJYrVcsKe64Har5QpNXZfrOfsguWkSxngqh5MZPSSpHfoBjLQWB2QjOGJVVaIVikzEFX925xg+auoaowwny8UKpAj7/V5CUPkqPzu9Ii2DxVJ4pm3blmSQTO/Likom/gYcDj222y20UnjooYegjcVzzz+P555/sfgz1RXb5zjnsN3tsN3u+QGo60K9Oxz2oiXyxbCsRNeIZWSITG+sRR2QCciZIjeMjJWGmDguW6x2uAcPeP75O/jQR57DZncobQ5v6tKs5kyziihzfVP2rQrxKAxBIoiY20AgfOv3vfe7/xo/trfTx3vQzH/gAU0AsHXj1ytSb60r+zuAFFOMyknGe0pRNjZ8QLXWWC/bolm/ceM6rp+eIFvBHQ4d633EuURpDa1yIofD/fsXkmDG+nBjNFbrFdbrFfq+L9Uvr/SUeDctlgsAVKh+i0UrPpqM156cnKIfOjg/4eEbD0Nrg+1mA4Cw3e1w9eo1nJyegohw5cqZYH94MLBBZCnZLymK0LBtW1y9ehWkFJ57/gU8//wLcgC5Yh66Hn7aiGFaKMylaZowOSeMdSa05G1azv3UUoEL1iyseyfTebbB7PsB+0MPH7jnZ0OOzPvYFedmDnU1hUgujnM/uzIJcpKv+dyuZTyUmV42Evu1/RCdNF/1chnHL0cFBQD6mWeeObzhU9/4UefD71FaN95HGseJig5dK9SVxXq15KgY0aTnTQuJF2iMCeeXG7jJoWkqGNGsE6kSqlquFvHNz79mbcV2LaTkzc49L/jQR6Cqubo2ghCs1ytmmMckHM4FqqaG0QrXrl0TpabYL2qLk5MzhMBK1ByPmA9KxjuZUTRBG+63T9ZLPPTQdQDAS3fu4OL8EnVtce3aVayWLUthhhFeYmiiZAjlKu+FSKPFIylGbhNO1is0bXMUhcgEmMk7ZmuJpbkPstDIaXMSUe68ZxRADmFWEmRoLh35fear/HhQyg7bJH3psf+qcEI5pSOEHXT6k9//T/7xj36smOcn+oACAH3u537Oc7t9Z0KIv43dLzRUJjbLlJcKUbgpLiXOsw/6+cUGm+0eCQnLRYPTkxM0MkxZawvGlyluRkgROZiU4ZuAdtGgrppiCdj1PS4uNwgxsWXMgvVPjeiclsslVuul9K0ajz7yCJbLJQ8YZ9ewXq+xWjEn9KEb10qCWt6W5Dx2EEsy/v2Hn8MwOGhNuPHQQ3jFKx6Bcw6XlxcY+h7rkzUeeugqjES1zElwCgnMdppGJ27DObc0lRbi9OSE8eE4p3b0Qy8cVZapkLgY5zibhDlGSGlOCdSSJEcqJ7vF4omVtRhG8Zr0QV/UNJui5X182c3nSsvRMDH4Q1LqL7zpU179d3/kR37kP7h64hdzsvPfTynh9/7e37syzfJrFnX7x+vGJs2VheqahWTMsmcoJvMXc2BUdqdbLheSx7PC+cUlLs630FbjZLUok3g2dw0iAdYSuDCNnDjc1i1szea24ziKQcKI6Nm60EhiXiWbFhLM0YiLSV3XvDioLFarNQ6Hg6xueSDYH/YgEMaxh9I5RyrihTvnCD7gsVc9ikcfeQhXr13HdrvBCy+8iGl0siokDEOP7Y6JwN6xYyAirwTZrTiIOa8Vml8oyXRaawzjwPCQ5jS30TlUhvOMdvsOV66cIsi0zg+PKgGV2szwXhTaHiti+ZhpoqJuU0pL+Fc42sGT+K9qSTtPsmXjgxpCSJw4qCmk9LU/8Fve9mdxqxBB0q9UBQUA9S3f8i3jJ736DT+6WNS/AcAnk6JUVxVNIiDL5vxuYvaOFvZ3iFHCU3XR5ez2Bzz3/EvYHzpJ4t0KFrjiBArnSjqbE0OFJNmQee+slMJ6tcbZ2QlOTk7YA76qSkLdKLqfzGDXkmbRdT2ahjVRjchJ7t69j81mA62YidX1HTN+xLffhYDVcoVXP/EqPPbKR3D9+nUMfYc7d+5iv+/KwHE4HGYidnbWkBRgJTEtbcM9Mm+1Emcd5YgbqXZNwzHgk+zf65r7ShDgJs9qgcA6B0W6eEnFNMNBuSJmo4yMW0I4oHMg7hyuy5ojKsy17A+QGU9EiMZYlWL6PlTpT3/k3e/eAU9p4Jn4izlcv+gDevv27fTUU0/pb//2pzdvfdtn/btpCr/PObeq6io2TU37fYcEKmvQY++kHO2njZbf87N2SCu0TXYQ6eF95Om/ZBbVZTAoGxxxT+v6HodDL657Fc5OT3F6elqMVVkoxtXDTSMOfV8IyZvtDl3H/Mvzy41wI32xwem6ToK+eBOmSeHKlTNcv3YFZ1dOsd9usdnuOEceaY5kybyAii20M6GklQMJMNEjpYh+GIs9jjW6RHLzFo3ZWF3XCx8gciZ7ELxSQs8yRMTJd45NY6VaRwlTyBN7+ZdUsRYizEkcM4TEHN1sbx6RsoAuaaVU8P4DPqb/6ge+57v+3VNPPaWfeebp8Is9X4RP3D8EIL39v/iiL1MqfQVA7dnpKoGI9ocOtTCCErI+Oh0DumJFkzN+qqLTzsNVCAF1zdsdY9glz5iq6LKddyXzMSWW4kYxiMiitxDF31QUmsPADHgnUhJ1lLPphI63aBlcPxw6NE1bsjNZ2qKxaBtcObuC1WqFYRwEgJ/KxkkLQ38SaMt7L9KTVJjm2+0Wh66Xfi8Kfsky3cWyFV4oA/eVrcRePUrmVJxNEiS6O0tM8vYtH64HyG0EjsAWq5pCfWR1oMh55krKfksz6FNsMIUYEoL/sA/uj/zg9733n30Cz9Qn5Io/PqDqJ97wun/xlna1SzF9Xtd1lXMuGTEn7Xpu6rPNd8zUOnlOSMJMAcLJauY+ZuY7URLTsIHZQ24qQ8Dp6Ql7XbYtjLVYL1eoa+akXm42xbF4u9tj6Mc5o7KusGgXZU+fYReOpQYO3QG7PXM8QcDpyRpXzs6wXi0li9Ohbirs9ge89NJddN2hSHm5jeG1ohZ1KJvQMsFjmpgxdTh0gglrAPwaMrG7sgYckc4tgBZlgguSAxAiYvScqicS4Hk/HmVjZx6QZiitC6iu9VwVc6BrVmgWosjR1iilWG4qIuJ5I3rv3PRnfvD73/sdoplMn8hD9Yn+hwDgD//hP/Z/G6fxv+v76Vq7qOLJeqVCiOj7HikCpmJibZtTiGnO7/GBDa6uXjllW+6ipDToepYJZ5J00zQ4PVljvVpid+jxwov3cOh7VltWFa5dvYKr105Z373dY3/YC+O8Kv6eVVUV7VE2z83Vjoj359pwglrbzKnJ2dBhGEe4aSrbnyBbs5SSRM0cTd79UJxSnOObpKlrNE0tX1PiHwXOglhdkmS5d8Udj7VVxqjSNybMBr4xosiFs1gtC8Uh1MTinYQ5cDaTlzPhIwlOrRRLwPM2KQHJGkMhRox9/42X5y982VNPPeU/nj37L3cFLQf05s2b9D/+j3/1R970Gz49xBT/j4REMaaojaEcYp89J0nWltYywJ0SJPyA8yLzajFLkL1njyb2leTso7atcegG/NT7/z3O75+XDdR+v4cPzGq/cuUUTVP9/9o7m1g7r+oMv2vt7+f8Xd/r6wSDk1BoEhChdEBSGhSKgxqiAGkHldxWqtRM2g4q0SqtGEAHkWdtBxXtoB1VIi1S1YZJCmlD4oRcEipA1AIhHEHsxAYTx47/7s/5/vdeHay19zlOoGqlxLEDn+RMbEfH99tn773Wet/n1cxLm3SUJk6OthGAFGFo/ciu69APASsrM8wmI6Uwi6r3mckU+5ya6c4x5lWFumoQvHUamBI1esdsv8MgyIsy9WVH47ElbbRGjebkGtWdVn+pE1YnS5CAUanE5TxhKSllFMVecWSYOuN5apHqUsJeENvpTSWVoAxLskV2HDEgcX16ZuYg0nVd9w/w1WcOHz5c25z9td/tXvPHbH3333//+OgLL/6lSPhDgowdc1hZmXJZ5tjZmWN7p4ZzjNlsgul4bIFSnUWmTJPX27kMRaGytbZt044Ro77HozHmdY0fnTwFJsJsOrYdaZFpNBmPsLa6iu3tbWUQWZuqLEqLgg6LuBsb3bWtZk+ura0pLcNMZGojsbjroMEKQQLOnDmHqm6wvraKyWQEdkCZ5yByqOoa5y9cQFO1GlMjosmURBi6TpFBPiSGvXP6BW0atUBHAbYEGDjWYW11lmJ/2k6b+zFNzg/erkUL6duiqS4pdUNHoj4d+XEX1Z1Wf4LRGGlCEV8UhfM+nBMJn9l7+oefe+jIke7/Yt+4chboJTBs4Nfv/sTvBY+/znO3bzoZhbW1Fc6zDE3bYnNrGyI6f445QyJkQFaFyAbjmmeZQ8aZGrHCAHidGoF0lNn1A8b2d9hlmqRrY85o34jkkHjEiS1IGJTWe53MBBF0XQsRTTGZGGgry3OEQY1s2/M6YX6iXO+6fW/DtdesAxBUVYWqqrFp99+6apLGoG27hIKJC8R7ATlCxg5102I+ryw+JyQrc5blyMz6PJmMlL/UezRJWa/tn6gLiBOhKOSRpSopRKCvW1LV+5BYs8tJHcaDDVmWMRGfkkE+/dRTjzz4ynd9NS3QSxbqR+76+G+L4LNFkb3NMQdAeGU2QVnk6AePtlPuqMscxqMCRa4mtdgohr2c2WyizCOnd7uq1p5mEMHq6irWVmc6wvQDHDFGI82YH/oBQ/CoqhZNU6dwrNiPZcOKB0vKi2PYMs9RlAVmsynWd++2yBtlyicqXKM9VVWXqzRuZz7Xa0ZlBZZF2IxHJZwJQaLHiizjtKpqA8iKdQIEbdcmOolOcjJMJ2ojgQj6IWA+rzH4XokuJiqOcI04pkxpG1boaBLgYFeASJ9btJWimdFZmFkIQXKXEzF9Owg+tfHEI4esIAqv5+Jxl2GBYv/+/dlTXzn03ZtvevcRZvfesize1nZdOHduk9quU+EvOzvmxIxiWn3WTYu6aTXO0IqoWEgMg0djVouu71FXinwZj0qMiiz1GmPWEhNha3uOCxcu6nFnc+ahV4VT5pwa73o99pzB0Kq6QtO0ICa0rebej0pdaAgB09kUVd3hB0eP4/vPPY/nnjuGHxw9hheO/xBnzpxVksq8wtaWXi/yzEHEq4VjXqNuamxtz1E3neUrIc3iq7oxllOIkRmYTbTdNbeerDd6NLssFZuXZBNhoXoPQcN1F8JlCwle+juRIL0UYOvzPGchfA+c/dHGoS89rX3OI+Fy7G6X63EA/F0fO/C+Mgt/m+f5R9qulc3NLeRZRmurK4hiSoV7acEU7Qnj8SghF6MPqSwLOKPTxbmyY2XO7969C7tXNQ4wTk3Onr+AEydOGsKHLIVtbC5NFWZEZ2nX9WitOGEirK1ps7+3pnfEGY5HY2RFju8deQ6nTr1kYbm8wJh3ii2Mg4WicNh77Tq893j57AXzIGlqsnMZcqOxxPganbBZUgsTJqMSzA4788r+f3rtcEvWjZhPFCt0IrK0ut6a+EjYmsjr935p97TepgpFnDjnCKBnhwF/8szGI4f2738g29g46F+vY/2y76DLY9Hnjx45/dZ3vv2x0PhfLIr8PUVZUNf3UjctlWWBosiSl4lAdvRmZunQF9F71TjOlyKmE3fSdpC6brC9o3lDVdPi3NlzOPniaW24l7lqVU2dv5werONZzUSKnvCh12STpmmxubmJ7W2l0TE5lKMCp0+fxanTZ6wXaeqivkWWFxhPpijyQts2tqPNZlNkLsdO1ZgBcMGxiiz89JnSaNQwNpyh6TqD2SLS4lLzPMoMKQG7FrYMif3mJdVkHBZEy7JYppFzThy7wOw4iDzjcn/fV5/4z2/ggQf4xIMH/eXc1S7no0kix45t33DDTRvN0K6Ll/cWZZmNRrm4zNFkop6dzrLdg/HSiZzhU1wiq8XLf9t1qOsGTdunxR0ZoG3bqjGu7w09rh75CH6IWfGRXOL9gPl2haqp4f0i8z06Hbd3KvRdr6lzALI8R98pRdpbA3s81gS2stDWmJjqXJVZQdX2lY0yTVidUtdsx+Po9zG3gAWy6eJdSj1OeEi2YAuTzGnvWI9zitRqG4XGL2UsoCKQISV8OCdscv0Q/L8PIn/8zBOPfR8AYWNDcJmP3TfkOXHiuZ1b3n3zl+tB2Ad/x6gs3agsJQShpu3TzB6GclRwwoC6bhNtJDagU68vc0Zp06raS5yFaxO6a/XY9j6kgNrMRrBFYXGLRNipaswrxc2wY+zZs55m6ioDzFK8ymQyTQEEu1Zm2HvtOq7btxc33fgLmIxHOPPyWVRVhfFohNXVXVjfreLni5tbSZ00mU61tcSqGMpN/R8Gv8TeRModivfKyDpiR6qOMpaAOix1F3bsFvdSm8oBApct4hydc0mITERBAA4h9F7kc6Ub7n/6qUM/ej0r9SvlDvqq415E5M477yyRjT4pAZ8uimJ3nmXq3TYJ2Gik8jNncjgg2LjQjtMglhyn4ujxuEyZliuzWWpd9YNakhfjvxgYtmBdRmgWiFA3PS5e3MJoVGI6naAoMuTWQA8i8CY4mU5nAGmy3p49u7AynZr9NuCHJ1/C9vYWVndNLXpc0FiAmWoLctRNowGvBtNl2z37foAXAS9NoZYVR1HfqYS83uzI1mT3cRChyc0++EVevY2NYTSVuGhDCGKTJ+qH/jQIB0O787mvf/3r9eWo1q+4HdS+jfzggw8OJ1449l/vuOldmxDcFkRmFsAaiBjEIGKG+ICmbdG0PYgzE1YYuMxw3BHJ7YOGeDGrJ9/7gLbtzerRmZLdw1nDXVEyeqfVfmrAzrwCsc74mVWdz+ywvnsNpY00dabeYzQeaUtpPtfixfAwdd1oMeUFFy9u4/TZ87h44SIEwN637MH1+96K3au7UFW1Xh2i533pXr2AUEiKVIwSwchbDTFdZGnbyY3TGvE06tEvErl6YXzTakpIKPhA3ocNdvjTr20c+reTJ08Ob+TifKN30Fc19Pfv/9htcHS/SPhNZjdjtYz4EIIDGGyBWZEqUpY6G2drzcDCbyMRoywLG6UCbTdg21AwgGBlZYpRWSZbRBRShCCobHpTFAXecs0eFLkDEDS5zQu2tncAEvMDCSbjCXbmDc68fBZEhOl0gr17r0XXdSogqeskbnbMWN01VXjsygr6PuDF02e0lxstF/FoxiI+MiqNNPEZKb5x8EOyEocl6+8yWOESz5D1QI1eF4IEAogG71+ADwcnI3zh8ccfn7/eDfiraYFe8tx66635rt17f0NAfy4iH8yznJjZZ5njsiwpWFEUgmA8KjAbjzCZKiamqhtsbc+TDXgyGcExo5rP0ZmCPcKtlD/KJhkLqVhp2w79MGDXygrW1lbN6Kd237Ic4cVTL+PFl04rcMLupbkr4PISTdugbeoUnZ1H8cgwILPACAU7GEm6adG2fQKkObM7p6PYFF8xJCyINetBqcCJivho21hmdIr2mWyWvogklBBERLwPPtMvBT3KWf4XTz/5pcNX2npwV9jnoVOnTvnjzz/37PXvuvGLuWSnvAzvZHbXZs5RUeShyHMiI7EFr+hDsoo0yc0gia7mB4+m69DUOv2RIHYvVSdpVTfoB23v9JYUEsO5ilztFPOqxuZWhXPnL+LCxS2l3AlMydShbRX8NZvNTLmkXiVvAWLRmtLULbZ35tjZqVBVDdquXajbzcQWk56d5RM5W7gxuIDNfhIjaAh65wzBL8aYS9tOyt20XTcgBBEwCDz0/XkJw9/LiD71tScePfpaS+XelDsoAMQwewDY/9FP/BIF/BkR/W6W5+Msc3BMqljUmHEtWry2ffIiB9lCjR6kplV5msrget39olvU0nwjohsAimKElZVZgnMpZhwYj8epVaRWiwV/3zmH2WwXQMDO9laicXjvU8qvpuX1ZkZbOFVT4Rb95mIkD6aUUicC9QJFtDbUrhEDsmL0SwLI0pI9IyaqSyDxAd3QXwTJw303/Os37nryyziIADzAwGsrlXvTLtD45T9w4AA99NBD/sDtB8anZ9VHEfwnHWd3xckJM4smbThSbHebJk9EwGSsApTBB3Rtj7rrtMI1bWVuoNc4Ku17na9Pxlq1i6G960bvkHnkvQedNKnKCGkGnmcFRhNdxHVVJTxPSgDOMhDpmDPOwXmJxhHbSVEgAiK4JYEHmXdoMV+3xr71O+P0h+33ABY76okA9EMvgx8eD5DPnpsUTx599NE2uerewELoal2gAJSqF0Wwt99993rRu3vZ8X3MfIdzWWnR1WEYeha720V/PC3NpcNCy5j6fjHhbZEjqgLosswVr21hsNHzPfhg+fEaHxNVUGx2Xw33UpSNhjM0C08/KOXWZ3meaHZ+WQlvCnZvTKtlCSBdkvHpktYzFkavKGdERAIxOWaH4H1LzIeH3v/dy93mfxz95je37IfL5ryUK/X9X/EL9BWfUwDg1nvvncza8Fss/PvMdGdRljmIvWgx4SJVwwhrCd0S80Pjy01HZ5w+WUhY3/fKnjfH4qLCD+b1CYlNtAhLXVTK09mKFm3zHVPlmyaTGRSCWa2zFLRQV/NEqY4O1+U89biAl+VvkXq8HAMT1C8jzOycy+DD0EPkGQr0j1vcPvKdjY2LP+nneTW8+KvpSXvF7bffvV6O+XcA+oOsKN7v2CGoKlckeBYhYrfItg82gYp9xXjXc1mGvChRmqmv7VqI1/m7BtvqLhkkYOj1DsmaHnFJJEu0aBRFgfFkAhEoptxU6iCC+IDBD2lYQLrDpbl/TNJY3hKJeHlrtBOAF78nEoJ4yVzusjxH8GFLIN9CCF9AKP9lY+Phi1dK2+hqr+L/X4XUY499sTpx/Oi3brj+3YfAw+mhH9ZAuI4dMzOTc4QsK/QeFoQkKcgXmJmiKDEaj5FZAJgEn3Ill7/ByYgmfin+79KFaeofC4rNNYrRvOPDoPI5YVhhp65IPwwKQzNbhfKOlr9IWErX4BSJSEazYaW2cFGM2BGfzzj7ZxL3Vwz3N1958ktfPXHi+40BY3G1Lc6rdQe95PMfOHCAY8V/x133vh3D8FFA7smduw3E12cWkxFC5LgPEiwy3GVMEEoArqg6d5b35AeFIMTwVgjMWNcthNSmNSVe/JmYZFwUZUIodm1rqG2/kMKZLXhZixmjW2DN9SVZpyT8jPFnssxZYl72bXL8T0T+a+yb7zxqxY91Q8LVuDDfLAt0qZACYpvk9tsPjMtye48IflkIdzPzh4P49zjnRrGVo/YHBJEgEoRC8BREiLS0NhGGA9vOGHuVwS8QiMl+a/bdaI+GhetmtkjZhNBd25ivfpFgsszfVIs1RYWSxGqHmYmdI7K4HkACu+xk5vgbhPzh3NFTjzzy0I8vbdPdIldi2+hncoEut6bS0Hrpueeee3bNW7oNQT7uMvo1ctl1jviteVG4WM33fSeis79IcCZiR7pjgeJkJ+EKw6sX16V2CbIs0AzFKJKYbfe1pLsIgXDOCRELM4s3jo1z+gmih12CryB8DIRnyfETOfDkBz/4/uMHDx4clr6qDFzZVfnP+gL9Sf+uS17Whz70id15jrcj5w87dncQ5EaXZTcAtFcBB5Tuf7bwAkCitnKhaLrz0c+j/yEBAZbyJoi4Q7HhQSEqk4PExnvf9ei6Nh7b5JzjuAO7PIf4AO+H8+zcjwly2IGfaNk99fRjD//ofysc38wv8s3+RHNOWJ77z2Z79zhHN4dC3ldweWMAbpbgbyDh3URYJ+dW1KAXEg4mCoLFjnJS2XvcTckU7BJFGSCiKEKGKZ2CqL9fSCBeQKCTzHRYCGeYWRBwQuC+xcLHNu58//NYABHoATxAB99kO+XPF+grwBJHjhyhWFwtPx/4wD27aFyvlzLejYzXHNE7yblfdcS/IiLvEMJIgvQE1EH8xIsfSZCMiClIEPFhEEtfWcjmpIPQuRDCJiCO2XXE1GeZe3YI4b8phNODyHfXV/a98OhKN8er74+xGJQrdeLz8wX6Oi9WAPhpFe999903On586xousYeGbldwrusH2XHUrftBRgDPJAzXIJMtBNrGAHgMK4GCY+GWBTve00tEYZOZJcuGkOdr3b59qzuf//zn5z+t8Dty5AjdcsstcvDgz8Zu+ZOe/wFL8SMtsUKMVgAAAABJRU5ErkJggg=='
  clear = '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'
  night = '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'
  partday = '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'
  partnight = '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'
  cloud = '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'
  fog = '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'
  rain = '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'
  snow = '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'
  storm = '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'
}
$script:artCache = @{}
function Get-Art([string]$name) {
  if ($script:artCache.ContainsKey($name)) { return $script:artCache[$name] }
  $bytes = [Convert]::FromBase64String([string]$script:artData[$name])
  $ms = New-Object System.IO.MemoryStream(, $bytes)
  $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
  $bmp.BeginInit()
  $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
  $bmp.StreamSource = $ms
  $bmp.EndInit()
  $bmp.Freeze()
  $ms.Dispose()
  $script:artCache[$name] = $bmp
  return $bmp
}
function Get-WxArtName([int]$code, [bool]$isDay) {
  $k = Get-FxKind $code
  if ($k -eq 'clear') { if ($isDay) { return 'clear' } else { return 'night' } }
  if ($k -eq 'part') { if ($isDay) { return 'partday' } else { return 'partnight' } }
  return $k
}
function New-ArtImg([string]$name, [double]$size) {
  $im = New-Object System.Windows.Controls.Image
  $im.Source = Get-Art $name
  $im.Width = $size
  $im.Height = $size
  $im.IsHitTestVisible = $false
  [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($im, [System.Windows.Media.BitmapScalingMode]::HighQuality)
  return $im
}
function Fx-Build($d) {
  $code = [int]$d.code
  $day = [bool]$d.isDay
  $kind = Get-FxKind $code
  $wind = [double]$d.wind
  Fx-Halt
  if ($script:mapOpen) { foreach ($p in $script:mapItems2) { Fx-One $p } }
  $cv = $ui.WFx
  $ic = $ui.WIconCv
  $cv.Children.Clear()
  $ic.Children.Clear()
  $script:fxItems.Clear()
  $script:fxFlashEl = $null
  $W = $script:fxW
  $H = $script:fxH
  # фон
  $bg = '#55FF9F3A'
  $bg2 = '#00FF9F3A'
  if ($kind -eq 'clear') { if ($day) { $bg = '#55FF9F3A'; $bg2 = '#00FF9F3A' } else { $bg = '#552B3A8F'; $bg2 = '#00181F4D' } } elseif ($kind -eq 'part') { if ($day) { $bg = '#4A3D7BD1'; $bg2 = '#003D7BD1' } else { $bg = '#4A2B3470'; $bg2 = '#00202850' } } elseif ($kind -eq 'cloud') { $bg = '#5568748A'; $bg2 = '#0068748A' } elseif ($kind -eq 'fog') { $bg = '#4D8E99A6'; $bg2 = '#008E99A6' } elseif ($kind -eq 'rain') { $bg = '#55285C8F'; $bg2 = '#00285C8F' } elseif ($kind -eq 'snow') { $bg = '#4D6FA9D6'; $bg2 = '#006FA9D6' } else { $bg = '#66442F8A'; $bg2 = '#00442F8A' }
  $cv.Background = Fx-Grad $bg $bg2 '0.5,1'
  # солнечное свечение
  if (($kind -eq 'clear' -or $kind -eq 'part') -and $day) {
    $g = New-Object System.Windows.Shapes.Ellipse
    $g.Width = 340
    $g.Height = 340
    $g.Fill = Fx-Radial '#99FFC24D' '#00FFC24D'
    $g.IsHitTestVisible = $false
    $gt = New-Object System.Windows.Media.TranslateTransform(-100, -75)
    $g.RenderTransform = $gt
    Fx-Add $cv $g $gt @{ k = 'tw'; b = 0.8; a = 0.2; f = 1.0; ph = 0.0 }
  }
  # звёзды
  if (($kind -eq 'clear' -or $kind -eq 'part') -and -not $day) {
    $ns = if ($kind -eq 'clear') { 30 } else { 14 }
    for ($i = 0; $i -lt $ns; $i++) {
      Fx-Dot $cv (Fx-R 1.4 3.2) '#FFFFFF' @{ k = 'tw'; x = (Fx-R 4 ($W - 4)); y = (Fx-R 4 230); b = 0.5; a = 0.45; f = (Fx-R 1.2 3.4); ph = (Fx-R 0 6) }
    }
  }
  # облака на фоне
  $nc = 0
  $cc1 = '#33FFFFFF'
  $cc2 = '#1FFFFFFF'
  $s1 = 1.3
  $s2 = 2.0
  $y2 = 130.0
  if ($kind -eq 'clear') { if ($code -eq 1) { $nc = 1 } } elseif ($kind -eq 'part') { $nc = 3; if (-not $day) { $cc1 = '#26AFC3FF'; $cc2 = '#14AFC3FF' } } elseif ($kind -eq 'cloud') { $nc = 6; $cc1 = '#40AEB6C4'; $cc2 = '#2A8B94A3'; $s1 = 1.5; $s2 = 2.6; $y2 = 250 } elseif ($kind -eq 'fog') { $nc = 4; $cc1 = '#26D5DCE6'; $cc2 = '#14B8C2CF'; $s1 = 3.2; $s2 = 4.4; $y2 = 330 } elseif ($kind -eq 'rain') { $nc = 5; $cc1 = '#552A3342'; $cc2 = '#3A1E2530'; $s1 = 1.6; $s2 = 2.6; $y2 = 170 } elseif ($kind -eq 'snow') { $nc = 4; $cc1 = '#33E8F0FF'; $cc2 = '#22C9D6EE'; $s1 = 1.5; $s2 = 2.4; $y2 = 150 } elseif ($kind -eq 'storm') { $nc = 6; $cc1 = '#66222035'; $cc2 = '#4A141225'; $s1 = 1.8; $s2 = 2.8; $y2 = 170 }
  $wk = 1.0 + [math]::Min($wind, 20.0) / 8.0
  for ($i = 0; $i -lt $nc; $i++) {
    $sc = Fx-R $s1 $s2
    $cl = Fx-Cloud $cc1 $cc2 $sc
    $yy = if ($kind -eq 'fog') { 150 + $i * 45 } else { Fx-R (-10) $y2 }
    $xx = Fx-R (-150) $W
    $cl.tr.X = $xx
    $cl.tr.Y = $yy
    Fx-Add $cv $cl.el $cl.tr @{ k = 'drift'; x = $xx; vx = ((Fx-R 5 13) * $wk); w = ($W + 20); h = (80 * $sc + 20) }
  }
  # осадки
  $rn = 0
  $snow = 0
  $vmin = 480.0
  $vmax = 720.0
  if ($kind -eq 'rain') {
    if ($code -ge 51 -and $code -le 57) { $rn = 20; $vmin = 260; $vmax = 380 } elseif ($code -eq 61 -or $code -eq 80) { $rn = 34 } elseif ($code -eq 63 -or $code -eq 81) { $rn = 44 } else { $rn = 56 }
  } elseif ($kind -eq 'storm') { $rn = 60 } elseif ($kind -eq 'snow') {
    if ($code -eq 71 -or $code -eq 77) { $snow = 26 } elseif ($code -eq 73 -or $code -eq 85) { $snow = 38 } else { $snow = 52 }
  }
  $sl = 0.12 + [math]::Min($wind / 25.0, 0.4)
  $ang = 0.0 - [math]::Atan($sl) * 180.0 / [math]::PI
  for ($i = 0; $i -lt $rn; $i++) {
    $vy = Fx-R $vmin $vmax
    Fx-Streak $cv 1.5 (Fx-R 12 20) $ang '#99B7D4FF' @{ k = 'fall'; x = (Fx-R (-200) $W); y = (Fx-R (-20) $H); vx = ($vy * $sl); vy = $vy; w = ($W + 200); ox = (-200.0); h = $H; oy = (-24.0) }
  }
  for ($i = 0; $i -lt $snow; $i++) {
    Fx-Dot $cv (Fx-R 2 4.6) '#D9FFFFFF' @{ k = 'fall'; x = (Fx-R 0 $W); y = (Fx-R (-10) $H); vx = (Fx-R 0 8); vy = (Fx-R 30 75); a = (Fx-R 8 20); f = (Fx-R 0.7 1.6); ph = (Fx-R 0 6); w = $W; ox = 0.0; h = $H; oy = (-8.0) }
  }
  if ($kind -eq 'storm') {
    $fl = New-Object System.Windows.Shapes.Rectangle
    $fl.Width = $W
    $fl.Height = $H
    $fl.Fill = [Windows.Media.Brushes]::White
    $fl.Opacity = 0
    $fl.IsHitTestVisible = $false
    Fx-Add $cv $fl $null @{ k = 'flash' }
    $script:fxFlashEl = $fl
  }
  # иконка
  $rt0 = New-Object System.Windows.Media.TranslateTransform(0, 0)
  $ic.RenderTransform = $rt0
  [void]$script:fxItems.Add(@{ k = 'icbob'; el = $ic; tr = $rt0; y = 0.0; a = 2.6; f = 1.3; ph = 0.0 })
  $art = New-ArtImg (Get-WxArtName $code $day) 92
  [System.Windows.Controls.Canvas]::SetLeft($art, 2)
  [System.Windows.Controls.Canvas]::SetTop($art, -4)
  [void]$ic.Children.Add($art)
  $script:fxLast = [DateTime]::UtcNow
}
function Fx-Go {
  $fxDefer.Stop()
  try {
    if (-not $script:expanded -or [string]$script:tab -ne 'Weather') { return }
    $d = $script:wxData
    if (-not $d) { return }
    $key = [string]$d.code + '|' + [string]$d.isDay + '|' + [string][int]([double]$d.wind / 4.0)
    if ($key -ne $script:fxKey) { Fx-Build $d; $script:fxKey = $key }
    if (-not $script:fxRun -and -not $script:mapOpen) { Fx-Play }
    $ui.WFx.Visibility = 'Visible'
    Animate $ui.WFx ([System.Windows.UIElement]::OpacityProperty) 1 450 $fadeEase
  } catch { Log ('fx go: ' + $_.Exception.Message) }
}
$fxDefer.Add_Tick({ Fx-Go })
function Fx-Start {
  $fxDefer.Stop()
  $fxDefer.Start()
}
function Fx-Stop {
  $fxDefer.Stop()
  if ($script:mapOpen) { $script:mapOpen = $false; $ui.WMapView.Visibility = 'Collapsed'; $script:mapGen++; $script:mapItems2.Clear(); $ui.WMapBigCv.Children.Clear(); $ui.WMapMk.Children.Clear() }
  Fx-Halt
  if ($ui.WFx.Visibility -ne 'Collapsed') {
    Animate $ui.WFx ([System.Windows.UIElement]::OpacityProperty) 0 120 $fadeEase
    $ui.WFx.Visibility = 'Collapsed'
  }
}

$script:panelH = 210
$script:panelW = 464
function Get-ExpH {
  if ([string]$script:tab -eq 'Weather') { return 410 }
  return 236
}
function Get-ExpW {
  if ([string]$script:tab -eq 'Weather') { return 580 }
  return 500
}
function Set-PanelH([double]$ph) {
  if ([math]::Abs($script:panelH - $ph) -lt 0.5) { return }
  $script:panelH = $ph
  Animate $ui.Panel ([System.Windows.FrameworkElement]::HeightProperty) $ph 280 $openEase
}
function Set-PanelW([double]$pw) {
  if ([math]::Abs($script:panelW - $pw) -lt 0.5) { return }
  $script:panelW = $pw
  Animate $ui.Panel ([System.Windows.FrameworkElement]::WidthProperty) $pw 280 $openEase
}
function Fit-IslandToTab {
  $h = Get-ExpH
  $w = Get-ExpW
  Set-PanelH ($h - 26)
  Set-PanelW ($w - 36)
  Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) $h 280 $openEase
  Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $w 280 $openEase
}
function SetExpanded($v) {
  $script:expanded = $v
  $script:trimDone = $false
  $script:collAt = [DateTime]::UtcNow
  $w = if ($v) { Get-ExpW } else { $script:collW }
  $h = if ($v) { Get-ExpH } else { $script:collH }
  $e = if ($v) { $openEase } else { $closeEase }
  $ms = if ($v) { 520 } else { 220 }
  Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $w $ms $e
  Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) $h $ms $e
  if ($v) { Set-PanelH ($h - 26); Set-PanelW ($w - 36) }
  if (-not $v) { Fx-Stop }
  if ($v) {
    Animate $ui.Pill ([System.Windows.UIElement]::OpacityProperty) 0 120 $fadeEase
    Animate $ui.Panel ([System.Windows.UIElement]::OpacityProperty) 1 260 $fadeEase 140
  } else {
    Animate $ui.Panel ([System.Windows.UIElement]::OpacityProperty) 0 90 $fadeEase
    Animate $ui.Pill ([System.Windows.UIElement]::OpacityProperty) 1 180 $fadeEase 80
  }
  $ui.Panel.IsHitTestVisible = $v
  if ($v) {
    $script:toast = $false
    $toastTimer.Stop()
    Animate $ui.Toast ([System.Windows.UIElement]::OpacityProperty) 0 80 $fadeEase
    Animate $ui.PillLyric ([System.Windows.UIElement]::OpacityProperty) 0 80 $fadeEase
    $script:pillTxt = ''
  }
  Set-MediaInterval
  if ($v) { if ($script:sigOn) { Clear-Signal }; Kick-Liquid 1.0 } else { Kick-Liquid 0.7 }
  $script:openAt = [DateTime]::UtcNow
  $openDefer.Stop()
  if ($v) { $openDefer.Start() } else { UpdateWave }
  if (-not $v) { Update-SideLyr }
}

# тяжёлые операции (медиа-запросы, волна) откладываем до конца анимации раскрытия: открытие не дёргается
$openDefer = New-Object System.Windows.Threading.DispatcherTimer
$openDefer.Interval = [TimeSpan]::FromMilliseconds(460)
$openDefer.Add_Tick({
  $openDefer.Stop()
  if ($script:expanded) {
    try { UpdateMedia } catch { Log ('open media: ' + $_.Exception.Message) }
    Update-OutDev
    UpdateWave
    Update-SideLyr
    if ([string]$script:tab -eq 'Weather') { Fx-Go; if (([DateTime]::UtcNow - $script:wxFetchedAt).TotalMinutes -gt 5) { StartWeather } }
  }
})

# наведение раскрывает (режим "Наведение"); в режиме "Клик" остров только тянется к курсору
$ui.Island.Add_MouseEnter({
  if ($script:alert) { $script:alert = $false; $ui.Clock.Foreground = [Windows.Media.Brushes]::White; RefreshClock }
  if ($script:sigOn) { Clear-Signal }
  if ($cfg.open -eq 'hover' -and -not $script:expanded) { SetExpanded $true }
})
# сворачивание: сразу, как только курсор ушёл за край острова; если сбоку открыт текст, ждём - вдруг курсор перешёл на него
$script:sideHover = $false
$script:collGrace = New-Object System.Windows.Threading.DispatcherTimer
$script:collGrace.Interval = [TimeSpan]::FromMilliseconds(170)
$script:collGrace.Add_Tick({
  $script:collGrace.Stop()
  if ($script:expanded -and -not $ui.Island.IsMouseOver -and -not $script:sideHover) { SetExpanded $false }
})
$ui.Island.Add_MouseLeave({
  if (-not $script:expanded) { return }
  if ($script:sideShown) { $script:collGrace.Stop(); $script:collGrace.Start() } else { SetExpanded $false }
})
# колесо над островом меняет громкость: свёрнутый остров с музыкой или плеер на главной
$ui.Island.Add_MouseWheel({
  param($s, $e)
  try {
    if ($e.Handled) { return }
    if ($script:expanded) {
      if ([string]$script:tab -ne 'Home' -or -not $ui.HomeView.IsMouseOver) { return }
    } elseif ($script:noMedia) { return }
    $d = if ($e.Delta -gt 0) { 0.03 } else { -0.03 }
    if ($script:expanded) {
      $v = [math]::Max(0.0, [math]::Min(1.0, [double][Audio]::Volume + $d))
      Set-Vol $v
      $script:updatingVol = $true
      try { $ui.Vol.Value = [math]::Round($v * 100); $ui.VolVal.Text = [string][math]::Round($v * 100) } finally { $script:updatingVol = $false }
    } else { Vol-Step $d }
    $e.Handled = $true
  } catch { Log ('wheel vol: ' + $_.Exception.Message) }
})
# режим "Клик": щелчок по глазкам - эмоция, по остальному - раскрыть
$ui.Island.Add_PreviewMouseLeftButtonUp({
  param($sender, $e)
  if ($cfg.open -eq 'click' -and -not $script:expanded) {
    if ($e.GetPosition($ui.Pill).X -lt 44) { Next-Emotion } else { SetExpanded $true }
  }
})

# ---------- вкладки ----------
$tabMap = [ordered]@{
  Home    = @($ui.TabHome, $ui.HomeView)
  Weather = @($ui.TabWeather, $ui.WeatherView)
  Timer   = @($ui.TabTimer, $ui.TimerView)
  Clip    = @($ui.TabClip, $ui.ClipView)
  Shelf   = @($ui.TabShelf, $ui.ShelfView)
  Apps    = @($ui.TabApps, $ui.AppsView)
  Lyr     = @($ui.TabLyr, $ui.LyrView)
  Act     = @($ui.TabAct, $ui.ActGrid)
  Cmd     = @($ui.TabCmd, $ui.CmdView)
  Ctl     = @($ui.TabCtl, $ui.CtlView)
  Tools   = @($ui.TabTools, $ui.ToolsView)
  Style   = @($ui.TabStyle, $ui.StyleView)
}
$tabOn = [Windows.Media.BrushConverter]::new().ConvertFromString('#34343b')

$tabInfo = @{
  Home = @(0xE80F, 'Плеер'); Lyr = @(0xE720, 'Текст'); Weather = @(0xE753, 'Погода'); Timer = @(0xE916, 'Таймер')
  Clip = @(0xE77F, 'Буфер'); Shelf = @(0xE838, 'Полка'); Apps = @(0xE71D, 'Программы'); Act = @(0xE945, 'Быстро'); Ctl = @(0xE9E9, 'Система'); Tools = @(0xE9D9, 'Утилиты'); Style = @(0xE713, 'Настройки')
}
$script:fluentFont = New-Object System.Windows.Media.FontFamily('Segoe Fluent Icons, Segoe MDL2 Assets')

# плавное появление вкладки: прозрачность и лёгкий подъём
function Animate-Tab($v) {
  try {
    $v.Opacity = 0
    $tt = New-Object System.Windows.Media.TranslateTransform(0, 10)
    $v.RenderTransform = $tt
    Animate $v ([System.Windows.UIElement]::OpacityProperty) 1 200 $fadeEase
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = 0
    $a.Duration = [TimeSpan]::FromMilliseconds(240)
    $a.EasingFunction = $closeEase
    $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $a)
  } catch { }
}
# ---------- свой оттенок у каждой вкладки ----------
$script:homeTint = $null
$script:tabTint = @{ Timer = '#8B7CFF'; Clip = '#38BDF8'; Shelf = '#34D399'; Apps = '#F59E0B'; Act = '#F472B6'; Cmd = '#A3A3B5'; Ctl = '#64748B'; Tools = '#22D3EE'; Weather = '#6B8CB5' }
function New-TintBrush($hex) {
  $c = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
  return (New-Object System.Windows.Media.LinearGradientBrush($c, [System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B), 90))
}
$script:accColor = $null
function Get-TimeHex {
  $h = (Get-Date).Hour
  if ($h -ge 5 -and $h -lt 11) { return '#FFB86B' }
  if ($h -ge 11 -and $h -lt 17) { return '#5AA9FF' }
  if ($h -ge 17 -and $h -lt 22) { return '#C77DFF' }
  return '#5B6CFF'
}
function Get-TabColor($k) {
  try {
    $mode = [string]$cfg.tintmode
    if ($mode -eq 'single' -and $script:accColor) { return $script:accColor }
    if ($mode -eq 'time') { return [System.Windows.Media.ColorConverter]::ConvertFromString((Get-TimeHex)) }
    $hex = $script:tabTint[[string]$k]
    if ($hex) { return [System.Windows.Media.ColorConverter]::ConvertFromString([string]$hex) }
    if ($script:accColor) { return $script:accColor }
  } catch { }
  return [System.Windows.Media.Color]::FromRgb(154, 166, 255)
}
function Apply-TabTint($name) {
  try {
    $mode = [string]$cfg.tintmode
    if ($mode -eq 'time') { $ui.Tint.Background = New-TintBrush (Get-TimeHex) } elseif ($mode -eq 'single') { if ($script:homeTint) { $ui.Tint.Background = $script:homeTint } } elseif ($script:tabTint.ContainsKey([string]$name)) { $ui.Tint.Background = New-TintBrush ([string]$script:tabTint[[string]$name]) } elseif ($script:homeTint) { $ui.Tint.Background = $script:homeTint }
  } catch { }
}

# главная без музыки: часы, дата и погода вместо пустого плеера
$script:noMedia = $false
$script:ruCulture = [Globalization.CultureInfo]::GetCultureInfo('ru-RU')
# загрузка процессора и памяти для главного экрана (счётчик создаётся один раз)
$script:cpuCtr = $null
$script:cpuFail = $false
function Get-SysLoad {
  $cpu = -1
  $ram = -1
  try {
    if (-not $script:cpuCtr -and -not $script:cpuFail) {
      $script:cpuCtr = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total')
      [void]$script:cpuCtr.NextValue()
    } elseif ($script:cpuCtr) {
      $cpu = [int][math]::Round([double]$script:cpuCtr.NextValue())
    }
  } catch { $script:cpuFail = $true; $script:cpuCtr = $null; Log ('cpu counter: ' + $_.Exception.Message) }
  try {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $ci = New-Object Microsoft.VisualBasic.Devices.ComputerInfo
    $tot = [double]$ci.TotalPhysicalMemory
    if ($tot -gt 0) { $ram = [int][math]::Round(100.0 * (1.0 - [double]$ci.AvailablePhysicalMemory / $tot)) }
  } catch { }
  $parts = @()
  if ($cpu -ge 0) { $parts += ('CPU ' + [math]::Min(100, $cpu) + '%') }
  if ($ram -ge 0) { $parts += ('RAM ' + $ram + '%') }
  return ($parts -join '  ')
}

function Update-Idle {
  try {
    $onHome = ([string]$script:tab -eq 'Home')
    $idle = ($script:noMedia -and $onHome -and [bool]$cfg.idlehome)
    if ($onHome) { $ui.HomeView.Visibility = if ($idle) { 'Collapsed' } else { 'Visible' } }
    $ui.IdleView.Visibility = if ($idle) { 'Visible' } else { 'Collapsed' }
    if (-not $idle) { return }
    $now = Get-Date
    $ui.IdleHH.Text = $now.ToString('HH')
    $ui.IdleMM.Text = $now.ToString('mm')
    $hr = $now.Hour
    $gr = if ($hr -lt 5) { 'Доброй ночи' } elseif ($hr -lt 12) { 'Доброе утро' } elseif ($hr -lt 18) { 'Добрый день' } else { 'Добрый вечер' }
    $nm = ([string]$cfg.uname).Trim()
    $ui.IdleGreet.Text = if ($nm) { $gr + ', ' + $nm } else { $gr }
    $d = $now.ToString('dddd, d MMMM', $script:ruCulture)
    $ui.IdleDate.Text = $d.Substring(0, 1).ToUpper() + $d.Substring(1)
    $ui.IdleHintIcon.FontFamily = $script:fluentFont
    $ui.IdleHintIcon.Text = [char]::ConvertFromUtf32(0xE8D6)
    $rec = ([string]$cfg.lastrec).Trim()
    $ui.IdleRecent.Text = if ($rec) { 'Недавно: ' + $rec } else { 'Включи музыку - она появится здесь' }
    try { $ui.IdleSys.Text = Get-SysLoad } catch { }
    $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
    $hasBat = ((([int]$ps.BatteryChargeStatus) -band 128) -eq 0)
    if ($hasBat) {
      $pct = [int][math]::Round([double]$ps.BatteryLifePercent * 100)
      $ui.IdleBatIcon.FontFamily = $script:fluentFont
      $ui.IdleBatIcon.Text = [char]::ConvertFromUtf32($(if ($ps.PowerLineStatus -eq 'Online') { 0xE83E } else { 0xE83F }))
      $ui.IdleBat.Text = ('{0}%' -f $pct)
      $ui.IdleBatIcon.Visibility = 'Visible'
      $ui.IdleBat.Visibility = 'Visible'
    } else {
      $ui.IdleBatIcon.Visibility = 'Collapsed'
      $ui.IdleBat.Visibility = 'Collapsed'
    }
    $ui.IdleVolIcon.FontFamily = $script:fluentFont
    try {
      $v = [double][Audio]::Volume
      $mu = [bool][Audio]::Mute
      $ui.IdleVolIcon.Text = [char]::ConvertFromUtf32($(if ($mu) { 0xE74F } else { 0xE767 }))
      $ui.IdleVol.Text = if ($mu) { 'выкл' } else { ('{0}%' -f [int][math]::Round($v * 100)) }
    } catch {
      $ui.IdleVolIcon.Text = ''
      $ui.IdleVol.Text = ''
    }
  } catch { }
}

$ui.IdleTimeTile.Add_MouseLeftButtonUp({ ShowTab 'Timer' })
$ui.IdleWxTile.Add_MouseLeftButtonUp({ ShowTab 'Weather' })
$ui.IdleStrip.Add_MouseLeftButtonUp({ ShowTab 'Lyr' })

$idleTick = New-Object System.Windows.Threading.DispatcherTimer
$idleTick.Interval = [TimeSpan]::FromSeconds(5)
$idleTick.Add_Tick({ if ($script:expanded -and $ui.IdleView.Visibility -eq 'Visible') { Update-Idle } })
$idleTick.Start()

# подсказки вкладок возвращаются чуть позже: старая подсказка не «зависает» после переключения
$ttTimer = New-Object System.Windows.Threading.DispatcherTimer
$ttTimer.Interval = [TimeSpan]::FromMilliseconds(450)
$ttTimer.Add_Tick({
  $ttTimer.Stop()
  foreach ($k in $tabMap.Keys) {
    if ($tabInfo.ContainsKey($k) -and $k -ne $script:tab) { $tabMap[$k][0].ToolTip = [string]$tabInfo[$k][1] }
  }
})

function ShowTab($name) {
  $prevTab = [string]$script:tab
  $script:tab = $name
  if (-not $script:tabDimFg) { $script:tabDimFg = [Windows.Media.BrushConverter]::new().ConvertFromString('#9A9AA5') }
  # полная перерисовка кнопок только при первом показе или обновлении той же вкладки (смена цвета и т.п.)
  $fullTabs = ((-not $prevTab) -or ($prevTab -eq $name))
  $updTabs = @($prevTab, [string]$name, 'Home')
  foreach ($k in $tabMap.Keys) {
    $sel = ($k -eq $name)
    $tabMap[$k][1].Visibility = if ($sel) { 'Visible' } else { 'Collapsed' }
    if (-not $fullTabs -and ($updTabs -notcontains [string]$k)) { continue }
    $selBtn = ($sel -or ($k -eq 'Home' -and $name -eq 'Lyr' -and [string]$cfg.lyrmode -ne 'tab'))
    $tcol = Get-TabColor $k
    $selFg = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb([byte][math]::Min(255, $tcol.R + 80), [byte][math]::Min(255, $tcol.G + 80), [byte][math]::Min(255, $tcol.B + 80)))
    if ($tabInfo.ContainsKey($k)) {
      $row = New-Object System.Windows.Controls.StackPanel
      $row.Orientation = 'Horizontal'
      $ic = New-Object System.Windows.Controls.TextBlock
      $ic.Text = [char]::ConvertFromUtf32($tabInfo[$k][0])
      $ic.FontFamily = $script:fluentFont
      $ic.FontSize = 15
      $ic.VerticalAlignment = 'Center'
      $ic.Foreground = if ($selBtn) { $selFg } else { $script:tabDimFg }
      [void]$row.Children.Add($ic)
      if ($selBtn -and $k -ne 'Style') {
        $lb = New-Object System.Windows.Controls.TextBlock
        $lb.Text = [string]$tabInfo[$k][1]
        $lb.FontSize = 12
        $lb.Margin = New-Object System.Windows.Thickness(7, 0, 0, 0)
        $lb.VerticalAlignment = 'Center'
        $lb.Foreground = [Windows.Media.Brushes]::White
        [void]$row.Children.Add($lb)
      }
      $tabMap[$k][0].Content = $row
      $tabMap[$k][0].ToolTip = $null
    }
    if ($selBtn -and $cfg.animtab -and $prevTab -and $prevTab -ne $name -and $prevTab -ne 'Lyr' -and $name -ne 'Lyr') {
      try {
        $nb = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(0, $tcol.R, $tcol.G, $tcol.B))
        $tabMap[$k][0].Background = $nb
        $ca = New-Object System.Windows.Media.Animation.ColorAnimation
        $ca.To = [System.Windows.Media.Color]::FromArgb(70, $tcol.R, $tcol.G, $tcol.B)
        $ca.Duration = [TimeSpan]::FromMilliseconds(200)
        $nb.BeginAnimation([System.Windows.Media.SolidColorBrush]::ColorProperty, $ca)
      } catch { $tabMap[$k][0].Background = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(70, $tcol.R, $tcol.G, $tcol.B)) }
    } else {
      $tabMap[$k][0].Background = if ($selBtn) { New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(70, $tcol.R, $tcol.G, $tcol.B)) } else { [Windows.Media.Brushes]::Transparent }
    }
  }
  $ttTimer.Stop()
  $ttTimer.Start()
  Apply-TabTint $name
  Update-Idle
  if ($name -eq 'Clip') { RenderClips }
  if ($name -eq 'Shelf') { RenderShelf }
  if ($name -eq 'Apps' -and $script:appsDirty -ne $false) { Render-Apps }
  if ($name -eq 'Tools') { Show-ToolPage $null }
  if ($name -eq 'Timer') { Show-TmrPage $null }
  if ($name -ne 'Weather' -and $ui.WPick.Visibility -eq 'Visible') { Close-WxPick }
  if ($name -ne 'Weather' -and $ui.WMapView.Visibility -eq 'Visible') { Close-WxMap }
  if ($name -eq 'Weather') { Fx-Start; if ($cfg.animtab) { Rise-Cards }; if (([DateTime]::UtcNow - $script:wxFetchedAt).TotalMinutes -gt 5) { StartWeather } } else { Fx-Stop }
  if ($cfg.animtab -and $prevTab -and $prevTab -ne $name -and $tabMap.Contains($name)) { Animate-Tab $tabMap[$name][1] }
  if ($script:expanded) { Fit-IslandToTab; UpdateWave }
}
$ui.TabHome.Add_Click({ ShowTab 'Home' })
$ui.TabWeather.Add_Click({ ShowTab 'Weather' })
$ui.TabTimer.Add_Click({ ShowTab 'Timer' })
$ui.TabClip.Add_Click({ ShowTab 'Clip' })
$ui.TabLyr.Add_Click({ ShowTab 'Lyr' })
$ui.LyrOpen.Add_Click({
  $cfg.sidelyr = -not [bool]$cfg.sidelyr
  Update-LyrOpenBtn
  $saveTimer.Stop()
  $saveTimer.Start()
  Update-SideLyr
})
$ui.LyrOpen.Add_MouseRightButtonUp({ ShowTab 'Lyr' })
$ui.LyrBack.Add_Click({ ShowTab 'Home' })
$ui.TabAct.Add_Click({ ShowTab 'Act' })
$ui.TabShelf.Add_Click({ ShowTab 'Shelf' })
$ui.TabApps.Add_Click({ ShowTab 'Apps' })
$ui.TabCtl.Add_Click({ ShowTab 'Ctl' })
$ui.TabTools.Add_Click({ ShowTab 'Tools' })
$ui.TabStyle.Add_Click({ Show-Settings })
# закрепить / открепить остров (перетаскивание мышью)
function Update-PinBtn {
  try {
    $locked = [bool]$cfg.locked
    $ui.PinBtn.FontFamily = $script:fluentFont
    $ui.PinBtn.Content = [string][char]$(if ($locked) { 0xE718 } else { 0xE77A })
    $ui.PinBtn.Foreground = if ($locked) { [Windows.Media.Brushes]::White } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#FFB340') }
    $ui.PinBtn.ToolTip = if ($locked) { 'Закреплён. Нажми, чтобы можно было двигать' } else { 'Можно двигать мышью. Нажми, чтобы закрепить' }
  } catch { }
}
$ui.PinBtn.Add_Click({
  $cfg.locked = -not [bool]$cfg.locked
  Render-StyleChoices
  $saveTimer.Stop()
  $saveTimer.Start()
  try { Refresh-Settings } catch { }
})
Update-PinBtn
ShowTab 'Home'

# ---------- волна ----------
$script:phase = 0.0
$waveTimer = New-Object System.Windows.Threading.DispatcherTimer
$waveTimer.Interval = [TimeSpan]::FromMilliseconds(50)
$script:waveLogged = $false
$waveTimer.Add_Tick({
  try {
    $script:phase += 0.31
    $w = [double]$ui.Island.ActualWidth
    if ($w -lt 50) { $w = 500 }
    $ui.WaveCanvas.Width = $w
    $amp = 2.5 + 2.5 * [math]::Abs([math]::Sin($script:phase * 0.45))
    $pts = New-Object System.Windows.Media.PointCollection
    for ($px = 0; $px -le $w; $px += 6) {
      $py = 8 + $amp * [math]::Sin($px / 26.0 + $script:phase) + 1.2 * [math]::Sin($px / 11.0 - $script:phase * 1.7)
      $pts.Add([System.Windows.Point]::new([double]$px, [double]$py))
    }
    $pts.Freeze()
    $ui.Wave.Points = $pts
    if (-not $script:waveLogged) { $script:waveLogged = $true; Log ('wave: running, width ' + $w) }
  } catch { Log ('wave: ' + $_.Exception.Message) }
})

function UpdateWave {
  $on = $script:expanded -and $script:playing -and $cfg.wave -and ([string]$script:tab -ne 'Weather') -and (([DateTime]::UtcNow - $script:openAt).TotalMilliseconds -gt 400)
  $ui.WaveCanvas.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
  if ($on) { if (-not $waveTimer.IsEnabled) { $waveTimer.Start() } } else { $waveTimer.Stop() }
}

# ---------- жидкий край и сигнальные плашки ----------
$script:liqKick = 0.0
$script:liqPh = 0.0
$script:liqClipOn = $false
$script:liqBroken = $false
$script:sigOn = $false
$script:sigHold = $false
$script:sigUntil = [DateTime]::MinValue
$script:sigAmp = 1.7
$script:sigKind = ''

# контур капсулы: верх ровный, бока и низ «плывут» внутрь (clip не может выйти за границы элемента)
function Build-LiquidGeo([double]$w, [double]$h, [double]$tr, [double]$br, [double]$amp, [double]$ph) {
  $half = [math]::Min($w, $h) / 2.0
  if ($tr -gt $half) { $tr = $half }
  if ($br -gt $half) { $br = $half }
  $base = New-Object 'System.Collections.Generic.List[double[]]'
  $step = 6.0
  $base.Add([double[]]@($tr, 0.0, 0.0, -1.0))
  $base.Add([double[]]@(($w - $tr), 0.0, 0.0, -1.0))
  for ($i = 1; $i -le 4; $i++) {
    $a = -[math]::PI / 2 + ([math]::PI / 2) * $i / 4.0
    $base.Add([double[]]@(($w - $tr + $tr * [math]::Cos($a)), ($tr + $tr * [math]::Sin($a)), [math]::Cos($a), [math]::Sin($a)))
  }
  for ($y = $tr + $step; $y -lt ($h - $br); $y += $step) { $base.Add([double[]]@($w, $y, 1.0, 0.0)) }
  for ($i = 0; $i -le 6; $i++) {
    $a = ([math]::PI / 2) * $i / 6.0
    $base.Add([double[]]@(($w - $br + $br * [math]::Cos($a)), ($h - $br + $br * [math]::Sin($a)), [math]::Cos($a), [math]::Sin($a)))
  }
  for ($x = $w - $br - $step; $x -gt $br; $x -= $step) { $base.Add([double[]]@($x, $h, 0.0, 1.0)) }
  for ($i = 0; $i -le 6; $i++) {
    $a = [math]::PI / 2 + ([math]::PI / 2) * $i / 6.0
    $base.Add([double[]]@(($br + $br * [math]::Cos($a)), ($h - $br + $br * [math]::Sin($a)), [math]::Cos($a), [math]::Sin($a)))
  }
  for ($y = $h - $br - $step; $y -gt $tr; $y -= $step) { $base.Add([double[]]@(0.0, $y, -1.0, 0.0)) }
  for ($i = 0; $i -le 4; $i++) {
    $a = [math]::PI + ([math]::PI / 2) * $i / 4.0
    $base.Add([double[]]@(($tr + $tr * [math]::Cos($a)), ($tr + $tr * [math]::Sin($a)), [math]::Cos($a), [math]::Sin($a)))
  }
  $pts = New-Object 'System.Collections.Generic.List[System.Windows.Point]'
  $k = 0
  foreach ($b in $base) {
    $s = $k * $step
    $k++
    $ev = [math]::Min(1.0, [math]::Max(0.0, $b[1] / 30.0))
    $d = $amp * $ev * (0.5 + 0.5 * [math]::Sin($s * 0.09 + $ph) + 0.35 * (0.5 + 0.5 * [math]::Sin($s * 0.21 - $ph * 1.4)))
    $pts.Add([System.Windows.Point]::new([double]($b[0] - $d * $b[2]), [double]($b[1] - $d * $b[3])))
  }
  $sg = New-Object System.Windows.Media.StreamGeometry
  $ctx = $sg.Open()
  try {
    $ctx.BeginFigure($pts[0], $true, $true)
    $rest = New-Object 'System.Collections.Generic.List[System.Windows.Point]'
    for ($i = 1; $i -lt $pts.Count; $i++) { $rest.Add($pts[$i]) }
    $ctx.PolyLineTo($rest, $true, $false)
  } finally { $ctx.Close() }
  $sg.Freeze()
  return $sg
}

$liqTimer = New-Object System.Windows.Threading.DispatcherTimer
$liqTimer.Interval = [TimeSpan]::FromMilliseconds(33)
$liqTimer.Add_Tick({
  try {
    $script:liqPh += 0.42
    $script:liqKick = $script:liqKick * 0.88
    if ($script:liqKick -lt 0.03) { $script:liqKick = 0.0 }
    if ($script:sigOn -and -not $script:sigHold -and [DateTime]::UtcNow -gt $script:sigUntil) { Clear-Signal }
    $amp = 3.4 * $script:liqKick
    if ($script:sigOn) { $amp = [math]::Max($amp, $script:sigAmp) }
    if (-not $cfg.liquid) { $amp = 0.0 }
    $w = [double]$ui.Island.ActualWidth
    $h = [double]$ui.Island.ActualHeight
    if ($amp -gt 0.05 -and $w -gt 60 -and $h -gt 24) {
      $cr = $ui.Island.CornerRadius
      $ui.Island.Clip = Build-LiquidGeo $w $h ([double]$cr.TopLeft) ([double]$cr.BottomLeft) $amp $script:liqPh
      $script:liqClipOn = $true
    } elseif ($script:liqClipOn) {
      $script:liqClipOn = $false
      Update-IslandClip
    }
    if ($script:sigOn) {
      $sw = if ($w -gt 50) { $w } else { 320.0 }
      $ui.SigCanvas.Width = $sw
      $pc = New-Object System.Windows.Media.PointCollection
      for ($px = 0; $px -le $sw; $px += 5) {
        $py = 11 + $script:sigAmp * [math]::Sin($px / 17.0 + $script:liqPh * 1.3) + 0.8 * [math]::Sin($px / 7.0 - $script:liqPh * 2.0)
        $pc.Add([System.Windows.Point]::new([double]$px, [double]$py))
      }
      $pc.Freeze()
      $ui.SigLine.Points = $pc
    }
    if ($script:liqKick -eq 0.0 -and -not $script:sigOn) {
      $liqTimer.Stop()
      if ($script:liqClipOn) { $script:liqClipOn = $false; Update-IslandClip }
    }
  } catch {
    Log ('liquid: ' + $_.Exception.Message)
    $script:liqBroken = $true
    $liqTimer.Stop()
    $script:liqClipOn = $false
    try { Update-IslandClip } catch { }
  }
})

function Kick-Liquid($k) {
  if (-not $cfg.liquid -or $script:liqBroken) { return }
  if ([double]$k -gt $script:liqKick) { $script:liqKick = [double]$k }
  if (-not $liqTimer.IsEnabled) { $liqTimer.Start() }
}

function Set-Signal($kind, $ms) {
  if (-not $cfg.signals -or $script:expanded -or $script:liqBroken) { return }
  if ($script:sigOn -and $script:sigKind -eq 'alarm' -and $kind -ne 'alarm' -and [DateTime]::UtcNow -lt $script:sigUntil) { return }
  try {
    $script:sigKind = [string]$kind
    $col = '#5AA9FF'
    if ($kind -eq 'alarm') { $col = '#FF453A' } elseif ($kind -eq 'warn') { $col = '#FF9F0A' } elseif ($kind -eq 'ok') { $col = '#30D158' }
    $br = ToBrush $col
    $ui.SigGlow.Background = $br
    $ui.SigLine.Stroke = $br
    $ui.SigCanvas.Visibility = 'Visible'
    $script:sigAmp = if ($kind -eq 'alarm') { 2.6 } else { 1.7 }
    $script:sigOn = $true
    $script:sigHold = $false
    $script:sigUntil = [DateTime]::UtcNow.AddMilliseconds($(if ([double]$ms -le 0) { 90000.0 } else { [math]::Max(900.0, [double]$ms) }))
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.From = 0.25
    $a.To = 0.9
    $a.Duration = [TimeSpan]::FromMilliseconds($(if ($kind -eq 'alarm') { 450 } else { 800 }))
    $a.AutoReverse = $true
    $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $ui.SigGlow.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    if (-not $liqTimer.IsEnabled) { $liqTimer.Start() }
  } catch { Log ('signal: ' + $_.Exception.Message) }
}

function Clear-Signal {
  $script:sigOn = $false
  $script:sigHold = $false
  try {
    $cur = [double]$ui.SigGlow.Opacity
    $ui.SigGlow.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
    $ui.SigGlow.Opacity = $cur
    Animate $ui.SigGlow ([System.Windows.UIElement]::OpacityProperty) 0 350 $fadeEase
    $ui.SigCanvas.Visibility = 'Collapsed'
  } catch { }
}

# ---------- часы ----------
function Fmt($t) { '{0}:{1:00}' -f [int][math]::Floor($t / 60), [int]($t % 60) }

$script:runActive = $false
# бегущий таймер или секундомер в капсуле: часы остаются на месте, рядом появляется отдельная метка
function Update-RunTxt {
  $txt = ''
  if ($script:tRun) {
    $txt = [string][char]0x23F3 + ' ' + (Fmt $script:tSecs)
  } elseif ($null -ne $script:sw -and $script:sw.IsRunning) {
    $el = $script:sw.Elapsed
    $txt = [string][char]0x23F1 + ' ' + $(if ($el.TotalHours -ge 1) { '{0}:{1:00}:{2:00}' -f [int][math]::Floor($el.TotalHours), $el.Minutes, $el.Seconds } else { '{0:00}:{1:00}' -f $el.Minutes, $el.Seconds })
  }
  $act = ($txt.Length -gt 0)
  if ($ui.RunTxt.Text -ne $txt) { $ui.RunTxt.Text = $txt }
  $ui.RunTxt.Visibility = if ($act) { 'Visible' } else { 'Collapsed' }
  if ($act -ne $script:runActive) { $script:runActive = $act; Refresh-Pill }
}
function RefreshClock {
  Update-RunTxt
  if ($script:alert) { return }
  if ($script:recOn) { $ui.Clock.Text = [string][char]0x23FA + ' ' + (Fmt ([int]([DateTime]::UtcNow - $script:recStart).TotalSeconds)) } elseif ($script:vrOn) { $ui.Clock.Text = [string][char]0x25CF + ' ' + (Fmt ([int]([DateTime]::UtcNow - $script:vrStart).TotalSeconds)) } else { $ui.Clock.Text = (Get-Date).ToString($(if ($cfg.seconds) { 'HH:mm:ss' } else { 'HH:mm' })) }
}
$clockTimer = New-Object System.Windows.Threading.DispatcherTimer
$clockTimer.Interval = [TimeSpan]::FromSeconds(10)
$clockTimer.Add_Tick({ RefreshClock })
$clockTimer.Start()

# ---------- цвет по обложке ----------
function Set-Accent($color) {
  if (-not $color -or $color.Count -lt 3) { $color = @(124, 140, 255) }
  $c1 = [System.Windows.Media.Color]::FromRgb($color[0], $color[1], $color[2])
  $c2 = [System.Windows.Media.Color]::FromRgb([byte][math]::Min(255, $color[0] + 60), [byte][math]::Min(255, $color[1] + 60), [byte][math]::Min(255, $color[2] + 60))
  $ui.Wave.Stroke = New-Object System.Windows.Media.LinearGradientBrush($c1, $c2, 0)
  $script:homeTint = New-Object System.Windows.Media.LinearGradientBrush($c1, [System.Windows.Media.Color]::FromArgb(0, $c1.R, $c1.G, $c1.B), 90)
  if ([string]$cfg.tintmode -eq 'single' -or ([string]$cfg.tintmode -ne 'time' -and -not $script:tabTint.ContainsKey([string]$script:tab))) { $ui.Tint.Background = $script:homeTint }
  $ui.Note.Foreground = New-Object System.Windows.Media.SolidColorBrush($c2)
  $script:ringBrush = New-Object System.Windows.Media.SolidColorBrush($c2)
  $script:accColor = $c2
  try { $ui.IdleColon.Foreground = New-Object System.Windows.Media.SolidColorBrush($c2) } catch { }
  $ui.TStart.Background = $script:ringBrush
  $ui.RunTxt.Foreground = $script:ringBrush
  $ui.SwStart.Background = $script:ringBrush
  $ui.AlAdd.Background = $script:ringBrush
  $ui.TRing.Stroke = $script:ringBrush
  $ui.CoverGlow.Color = $c1
  $script:kaCur = New-Object System.Windows.Media.SolidColorBrush($c2)
}

function Get-AccentColor($bmp) {
  try {
    $tb = New-Object System.Windows.Media.Imaging.TransformedBitmap($bmp, (New-Object System.Windows.Media.ScaleTransform((1.0 / $bmp.PixelWidth), (1.0 / $bmp.PixelHeight))))
    $fc = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap($tb, [System.Windows.Media.PixelFormats]::Bgra32, $null, 0)
    $px = New-Object byte[] 4
    $fc.CopyPixels($px, 4, 0)
    $r = [double]$px[2]; $g = [double]$px[1]; $b = [double]$px[0]
    $m = [math]::Max($r, [math]::Max($g, $b))
    if ($m -lt 1) { return $null }
    $k = 230.0 / $m
    return @([byte][math]::Min(255, $r * $k), [byte][math]::Min(255, $g * $k), [byte][math]::Min(255, $b * $k))
  } catch { return $null }
}

# ---------- плеер ----------
$script:lastKey = ''
$script:coverOk = $false
$script:coverTries = 0
$script:coverAccent = $null
$script:eyeH = 9
$script:updatingVol = $false
$script:ownPos = 0.0
$script:repKey = ''
$script:lastTick = [DateTime]::UtcNow
$script:coverJob = $null
$script:coverJobStart = [DateTime]::UtcNow
$script:lookupKey = ''
$script:lastVol = 0.5

# если играет несколько плееров - берём тот, что реально играет (Spotify, Яндекс Музыка, браузер с SoundCloud)
function Get-MediaSession {
  try {
    $cur = $mgr.GetCurrentSession()
    $best = $null
    foreach ($x in $mgr.GetSessions()) {
      if ($x.GetPlaybackInfo().PlaybackStatus -eq 'Playing') {
        if ($cur -and $x.SourceAppUserModelId -eq $cur.SourceAppUserModelId) { return $x }
        if (-not $best) { $best = $x }
      }
    }
    if ($best) { return $best }
    return $cur
  } catch { return $mgr.GetCurrentSession() }
}

function Source-Name($id) {
  $l = ([string]$id).ToLower()
  if ($l -match 'spotify') { return 'Spotify' }
  if ($l -match 'chrome|msedge|firefox|opera|brave|vivaldi|browser') { return 'Браузер' }
  if ($l -match 'yandex') { return 'Яндекс Музыка' }
  return ''
}

function New-Bitmap([byte[]]$bytes) {
  $ms = New-Object System.IO.MemoryStream(, $bytes)
  $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
  $bmp.BeginInit()
  $bmp.CacheOption = 'OnLoad'
  $bmp.StreamSource = $ms
  $bmp.EndInit()
  $bmp.Freeze()
  return $bmp
}

function Get-CoverImage($props) {
  try {
    $ref = $props.Thumbnail
    if ($null -eq $ref) {
      if ($script:coverTries -le 2) { Log 'cover: Thumbnail is null' }
      return $null
    }
    $st = Await ($ref.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
    $bytes = $null
    try {
      $net = [System.IO.WindowsRuntimeStreamExtensions]::AsStream($st)
      $ms = New-Object System.IO.MemoryStream
      $net.CopyTo($ms)
      $bytes = $ms.ToArray()
    } catch { Log ('cover AsStream failed: ' + $_.Exception.Message) }
    if (-not $bytes -or $bytes.Length -eq 0) {
      $size = [int]$st.Size
      if ($size -gt 0) {
        $bytes = New-Object byte[] $size
        $dr = [Windows.Storage.Streams.DataReader]::new($st.GetInputStreamAt(0))
        $null = Await ($dr.LoadAsync([uint32]$size)) ([uint32])
        $dr.ReadBytes($bytes)
      }
    }
    if (-not $bytes -or $bytes.Length -eq 0) {
      if ($script:coverTries -le 2) { Log 'cover: no bytes' }
      return $null
    }
    $bmp = New-Bitmap $bytes
    Log ('cover ok, bytes=' + $bytes.Length)
    return $bmp
  } catch {
    if ($script:coverTries -le 2) { Log ('cover error: ' + $_.Exception.Message) }
    return $null
  }
}

# запасной вариант: если плеер не отдал обложку, ищем по названию (iTunes / Deezer) в фоновом процессе.
# Наружу уходит только «исполнитель + название трека».
$coverPoll = New-Object System.Windows.Threading.DispatcherTimer
$coverPoll.Interval = [TimeSpan]::FromSeconds(1)

function Start-CoverLookup($title, $artist, $key) {
  if ($script:coverJob) { return }
  $script:coverJobKey = $key
  $script:coverJobStart = [DateTime]::UtcNow
  $script:coverJob = Start-Job -ArgumentList ([string]$title), ([string]$artist) -ScriptBlock {
    param($title, $artist)
    $ErrorActionPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = $null
    $clean = ($title -replace '\(.*?\)|\[.*?\]', '').Trim()
    foreach ($t in @($title, $clean)) {
      if ($url -or -not $t) { continue }
      $q = [uri]::EscapeDataString("$artist $t")
      $r = (Invoke-WebRequest -UseBasicParsing "https://itunes.apple.com/search?term=$q&entity=song&limit=1").Content | ConvertFrom-Json
      if ($r.resultCount -gt 0) { $url = $r.results[0].artworkUrl100 -replace '100x100bb', '400x400bb' }
    }
    if (-not $url) {
      $q = [uri]::EscapeDataString("$artist $clean")
      $r = (Invoke-WebRequest -UseBasicParsing "https://api.deezer.com/search?q=$q&limit=1").Content | ConvertFrom-Json
      if ($r.data.Count -gt 0) { $url = $r.data[0].album.cover_big }
    }
    if ($url) { [Convert]::ToBase64String((New-Object System.Net.WebClient).DownloadData($url)) }
  }
  $coverPoll.Start()
}

$coverPoll.Add_Tick({
  $j = $script:coverJob
  if (-not $j) { $coverPoll.Stop(); return }
  if ($j.State -eq 'Running' -or $j.State -eq 'NotStarted') {
    if (([DateTime]::UtcNow - $script:coverJobStart).TotalSeconds -gt 25) {
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      $script:coverJob = $null
      $coverPoll.Stop()
    }
    return
  }
  $coverPoll.Stop()
  $script:coverJob = $null
  try {
    $b64 = Receive-Job $j -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($b64) {
      $img = New-Bitmap ([Convert]::FromBase64String([string]$b64))
      if (-not $script:coverOk -and $script:coverJobKey -eq $script:lastKey) {
        Set-Cover $img $script:coverJobKey
        Log 'cover: found online'
      } else {
        $script:coverCache[$script:coverJobKey] = @{ img = $img; acc = (Get-AccentColor $img) }
      }
    } else { Log 'cover: online lookup found nothing' }
  } catch { Log ('cover lookup: ' + $_.Exception.Message) }
  Remove-Job $j -Force -ErrorAction SilentlyContinue
})

$script:coverCache = @{}
$script:burstUntil = [DateTime]::MinValue
$script:trackStart = [DateTime]::UtcNow

# частота опроса: после команды (след./пред.) - часто, пока играет - раз в секунду, иначе реже
function Set-MediaInterval {
  $ms = 2000
  if ([DateTime]::UtcNow -lt $script:burstUntil) { $ms = 250 } elseif ($script:expanded) { $ms = 500 } elseif ($script:playing) { $ms = 1000 }
  $mediaTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
}

function Burst {
  $script:burstUntil = [DateTime]::UtcNow.AddSeconds(4)
  Set-MediaInterval
}

function Set-Cover($img, $key) {
  $script:coverOk = $true
  $ui.Cover.ImageSource = $img
  $ui.CoverNote.Visibility = 'Collapsed'
  $acc = Get-AccentColor $img
  $script:coverAccent = $acc
  if ($script:coverCache.Count -gt 40) { $script:coverCache.Clear() }
  $script:coverCache[$key] = @{ img = $img; acc = $acc }
  Refresh-Accent
}

function UpdateMedia {
  Set-MediaInterval
  try {
    $now = [DateTime]::UtcNow
    $dt = ($now - $script:lastTick).TotalSeconds
    $script:lastTick = $now
    if ($dt -lt 0 -or $dt -gt 10) { $dt = 0 }

    $s = Get-MediaSession
    if (-not $s) {
      $script:playing = $false
      $script:lastKey = ''
      if (-not $script:noMedia) { $script:noMedia = $true; Update-Idle }
      $ui.Note.Visibility = 'Collapsed'
      if ($script:expanded) {
        $ui.Title.Text = 'Ничего не играет'
        $ui.Artist.Text = '-'
        $ui.Cover.ImageSource = $null
        $ui.CoverNote.Visibility = 'Visible'
        $ui.Seek.Value = 0
      }
      UpdateWave
      return
    }
    if ($script:noMedia) { $script:noMedia = $false; Update-Idle }
    $playing = ($s.GetPlaybackInfo().PlaybackStatus -eq 'Playing')
    if ($playing) { $script:ownPos += $dt }
    if ($playing -ne $script:playing) {
      $script:playing = $playing
      $ui.Note.Visibility = if ($playing) { 'Visible' } else { 'Collapsed' }
      UpdateWave
    }

    $props = Await ($s.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
    $key = "$($s.SourceAppUserModelId)|$($props.Title)|$($props.Artist)"
    if ($key -ne $script:lastKey) {
      $script:lastKey = $key
      $script:ownPos = 0.0
      $script:repKey = ''
      $script:coverOk = $false
      $script:coverTries = 0
      $script:coverAccent = $null
      $script:trackStart = $now
      $src = Source-Name $s.SourceAppUserModelId
      $artist = if ($props.Artist) { [string]$props.Artist } else { '-' }
      $ui.Title.Text = if ($props.Title) { $props.Title } else { 'Без названия' }
      $ui.Artist.Text = if ($src) { $artist + ' · ' + $src } else { $artist }
      try {
        $cfg.lastrec = $(if ($artist -ne '-') { [string]$ui.Title.Text + ' - ' + $artist } else { [string]$ui.Title.Text })
        $saveTimer.Stop()
        $saveTimer.Start()
      } catch { }
      $cached = $script:coverCache[$key]
      if ($cached) {
        $script:coverOk = $true
        $ui.Cover.ImageSource = $cached.img
        $ui.CoverNote.Visibility = 'Collapsed'
        $script:coverAccent = $cached.acc
      } else {
        $ui.Cover.ImageSource = $null
        $ui.CoverNote.Visibility = 'Visible'
      }
      Refresh-Accent
      $script:toastKey = $key
      if ($cfg.lyrics) { Start-Lyrics ([string]$props.Title) ([string]$props.Artist) }
      Log ('track: ' + $key + ' | thumbnail=' + ($null -ne $props.Thumbnail) + ' | cached=' + [bool]$cached)
    }

    # обложка грузится сразу при смене трека (даже в свёрнутом виде), чтобы к раскрытию была готова
    if (-not $script:coverOk) {
      if ($script:coverTries -lt 40) {
        $script:coverTries++
        $img = Get-CoverImage $props
        if ($img) { Set-Cover $img $key }
      }
      if (-not $script:coverOk -and ($now - $script:trackStart).TotalSeconds -ge 1.5 -and $script:lookupKey -ne $key -and $props.Title) {
        $script:lookupKey = $key
        Start-CoverLookup $props.Title $props.Artist $key
      }
    }
    # плашка "сейчас играет": когда остров свёрнут и обложка готова (или прошло 2 с)
    if ($script:toastKey -eq $key -and $playing -and -not $script:expanded -and -not $script:toast) {
      if ($script:coverOk -or ($now - $script:trackStart).TotalSeconds -ge 2) {
        $script:toastKey = ''
        $tArtist = if ($props.Artist) { [string]$props.Artist } else { '' }
        $tImg = if ($script:coverOk) { $ui.Cover.ImageSource } else { $null }
        Show-Toast ([string][char]0x266B) $(if ($props.Title) { [string]$props.Title } else { 'Без названия' }) $tArtist $tImg
      }
    }
    if (-not $script:expanded) { return }

    $ui.Play.Content = if ($playing) { [string][char]0x23F8 } else { [string][char]0x25B6 }

    # позиция: плеер отдаёт снимок, поэтому досчитываем время сами
    $tl = $s.GetTimelineProperties()
    $dur = ($tl.EndTime - $tl.StartTime).TotalSeconds
    $rep = ($tl.Position - $tl.StartTime).TotalSeconds
    $age = 0.0
    try { $age = ([DateTimeOffset]::UtcNow - $tl.LastUpdatedTime).TotalSeconds } catch { }
    if ($age -lt 0 -or $age -gt 86400) { $age = 0.0 }
    $rk = '{0:N1}|{1}' -f $rep, $tl.LastUpdatedTime.UtcTicks
    if ($rk -ne $script:repKey) {
      $script:repKey = $rk
      $snap = if ($playing) { $rep + $age } else { $rep }
      # небольшие расхождения сглаживаем (не дёргаем текст), большие - это перемотка
      if (-not $playing -or [math]::Abs($snap - $script:ownPos) -gt 1.5) { $script:ownPos = $snap } else { $script:ownPos += 0.3 * ($snap - $script:ownPos) }
    }
    $pos = $script:ownPos
    if ($dur -gt 0) { $pos = [math]::Min($pos, $dur) }
    $script:dur = $dur
    $ui.TDur.Text = if ($dur -gt 0) { Fmt $dur } else { '--:--' }
    if (-not $ui.Seek.IsMouseCaptureWithin) {
      $ui.Seek.Value = if ($dur -gt 0) { [math]::Min(1000, $pos / $dur * 1000) } else { 0 }
      $ui.TPos.Text = Fmt $pos
    }
  } catch {
    Log ('UpdateMedia: ' + $_.Exception.Message + ' @line ' + $_.InvocationInfo.ScriptLineNumber)
  }

  # громкость - отдельно, чтобы сбой в медиа не ломал ползунок
  if ($script:expanded -and -not $ui.Vol.IsMouseCaptureWithin) {
    $script:updatingVol = $true
    try {
      $v = [Audio]::Volume
      $script:lastVol = $v
      $ui.Vol.Value = [math]::Round($v * 100)
      $ui.VolVal.Text = [string][math]::Round($v * 100)
      $ui.Mute.Content = if ([Audio]::Mute -or $v -eq 0) { [char]::ConvertFromUtf32(0x1F507) } else { [char]::ConvertFromUtf32(0x1F50A) }
    } catch {
      Log ('volume read: ' + $_.Exception.Message)
    } finally {
      $script:updatingVol = $false
    }
  }
}

$mediaTimer = New-Object System.Windows.Threading.DispatcherTimer
$mediaTimer.Interval = [TimeSpan]::FromMilliseconds(2000)
$mediaTimer.Add_Tick({ UpdateMedia })
$mediaTimer.Start()

function MediaCmd($name) {
  try {
    $s = Get-MediaSession
    if (-not $s) { return }
    switch ($name) {
      'toggle' { $null = Await ($s.TryTogglePlayPauseAsync()) ([bool]) }
      'next'   { $null = Await ($s.TrySkipNextAsync()) ([bool]) }
      'prev'   { $null = Await ($s.TrySkipPreviousAsync()) ([bool]) }
    }
    Burst
    UpdateMedia
  } catch { Log ('MediaCmd: ' + $_.Exception.Message) }
}

function SeekTo($sec) {
  try {
    $s = Get-MediaSession
    if (-not $s) { return }
    $sec = [math]::Max(0, [math]::Min($script:dur, $sec))
    $ok = Await ($s.TryChangePlaybackPositionAsync([long]($sec * 10000000))) ([bool])
    if ($ok) { $script:ownPos = $sec; $script:repKey = '' }
  } catch { Log ('SeekTo: ' + $_.Exception.Message) }
}

function SeekBy($delta) { SeekTo ($script:ownPos + $delta) }

# громкость: основной путь - Core Audio, запасной - клавиши громкости
function Set-Vol($frac) {
  $frac = [math]::Max(0.0, [math]::Min(1.0, [double]$frac))
  try {
    [Audio]::Volume = [float]$frac
    $script:lastVol = $frac
    return
  } catch { Log ('volume set: ' + $_.Exception.Message) }
  $steps = [int][math]::Round(($frac - $script:lastVol) * 50)
  $vk = if ($steps -gt 0) { 0xAF } else { 0xAE }
  for ($i = 0; $i -lt [math]::Min(50, [math]::Abs($steps)); $i++) { [NativeKeys]::Press([byte]$vk) }
  $script:lastVol = $frac
}

function Toggle-Mute {
  try { [Audio]::Mute = -not [Audio]::Mute } catch { Log ('mute: ' + $_.Exception.Message); [NativeKeys]::Press([byte]0xAD) }
  UpdateMedia
}

$ui.Play.Add_Click({ MediaCmd 'toggle' })
$ui.Next.Add_Click({ MediaCmd 'next' })
$ui.Prev.Add_Click({ MediaCmd 'prev' })
$ui.Back.Add_Click({ SeekBy -10 })
$ui.Fwd.Add_Click({ SeekBy 10 })
$ui.Mute.Add_Click({ Toggle-Mute })

$ui.Seek.Add_ValueChanged({ $ui.TPos.Text = Fmt ($ui.Seek.Value / 1000 * $script:dur) })
$ui.Seek.Add_PreviewMouseLeftButtonUp({ SeekTo ($ui.Seek.Value / 1000 * $script:dur) })

$ui.Vol.Add_ValueChanged({
  $ui.VolVal.Text = [string][math]::Round($ui.Vol.Value)
  if (-not $script:updatingVol) { Set-Vol ($ui.Vol.Value / 100) }
})
$ui.Vol.Add_PreviewMouseLeftButtonUp({ Set-Vol ($ui.Vol.Value / 100) })
$ui.Vol.Add_MouseWheel({
  param($sender, $e)
  $d = if ($e.Delta -gt 0) { 2 } else { -2 }
  $ui.Vol.Value = [math]::Max(0, [math]::Min(100, $ui.Vol.Value + $d))
})

# ---------- HTTP без фоновых процессов ----------
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
$script:httpReqs = New-Object System.Collections.ArrayList
$httpTimer = New-Object System.Windows.Threading.DispatcherTimer
$httpTimer.Interval = [TimeSpan]::FromMilliseconds(150)
function Http-Get([string]$url, [string]$tag, $ctx) {
  try {
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'IsleLite/1.0')
    $task = $wc.DownloadStringTaskAsync([Uri]$url)
    [void]$script:httpReqs.Add(@{ task = $task; wc = $wc; tag = $tag; ctx = $ctx; t0 = [DateTime]::UtcNow })
    $httpTimer.Start()
  } catch {
    Log ('http start: ' + $_.Exception.Message)
    Http-Done $tag $null 'start' $ctx
  }
}
$httpTimer.Add_Tick({
  foreach ($r in @($script:httpReqs)) {
    $task = $r.task
    $timeout = (([DateTime]::UtcNow - $r.t0).TotalSeconds -gt 20)
    if (-not $task.IsCompleted -and -not $timeout) { continue }
    [void]$script:httpReqs.Remove($r)
    $json = $null
    $err = ''
    if (-not $task.IsCompleted) {
      try { $r.wc.CancelAsync() } catch { }
      $err = 'timeout'
    } elseif ($task.IsFaulted -or $task.IsCanceled) {
      $err = 'net'
    } else {
      try { $json = ConvertFrom-Json ([string]$task.Result) } catch { $err = 'parse' }
    }
    try { $r.wc.Dispose() } catch { }
    try { Http-Done ([string]$r.tag) $json $err $r.ctx } catch { Log ('http done ' + [string]$r.tag + ': ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber) }
  }
  if ($script:httpReqs.Count -eq 0) { $httpTimer.Stop() }
})
function Http-Done([string]$tag, $j, [string]$err, $ctx) {
  if ($tag -eq 'wx_ip') { Wx-OnIp $j $err $ctx; return }
  if ($tag -eq 'wx_geo') { Wx-OnGeo $j $err $ctx; return }
  if ($tag -eq 'wx_fc') { Wx-OnForecast $j $err $ctx; return }
  if ($tag -eq 'wx_aq') { Wx-OnAir $j $err $ctx; return }
  if ($tag -eq 'wx_grid') { Wx-OnGrid $j $err $ctx; return }
  if ($tag -eq 'wx_map') { Wx-OnMap $j $err $ctx; return }
  if ($tag -eq 'wx_search') { Wx-OnSearch $j $err $ctx; return }
}

# ---------- погода (open-meteo, без ключей) ----------
$script:weatherJob = $null
$script:wxGen = 0
$script:wxBusy = $false
$script:wxFile = Join-Path $dataDir 'weather.json'
$script:wxCities = New-Object System.Collections.ArrayList
$script:wxActive = -1
$script:wxLegacyDone = ''
$script:wxFetchedAt = [DateTime]::MinValue
$script:wxGrid = $null
$script:wxHrSig = ''
$script:mapItems = New-Object System.Collections.ArrayList
$script:mapW = 328.0
$script:mapH = 150.0
$script:wxCur = $null
$script:wxResults = @()
$script:wxState = 'idle'
$script:wxDirs = @('С', 'СВ', 'В', 'ЮВ', 'Ю', 'ЮЗ', 'З', 'СЗ')
$script:wxDays = @('Вс', 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб')

function Save-Wx {
  try {
    $o = @{ active = $script:wxActive; legacy = $script:wxLegacyDone; cities = @($script:wxCities) }
    [IO.File]::WriteAllText($script:wxFile, (ConvertTo-Json -InputObject $o -Depth 4 -Compress), (New-Object Text.UTF8Encoding($false)))
  } catch { Log ('wx save: ' + $_.Exception.Message) }
}
function Load-Wx {
  $script:wxCities.Clear()
  try {
    if (Test-Path $script:wxFile) {
      $j = Get-Content $script:wxFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($x in @($j.cities)) {
        if ($x -and $x.n) { [void]$script:wxCities.Add(@{ n = [string]$x.n; a = [string]$x.a; c = [string]$x.c; lat = [double]$x.lat; lon = [double]$x.lon }) }
      }
      $script:wxActive = [int]$j.active
      $script:wxLegacyDone = [string]$j.legacy
      if ($script:wxActive -ge $script:wxCities.Count) { $script:wxActive = -1 }
    }
  } catch { Log ('wx load: ' + $_.Exception.Message) }
}
function Add-WxCity([string]$n, [string]$a, [string]$c, [double]$lat, [double]$lon) {
  for ($i = 0; $i -lt $script:wxCities.Count; $i++) {
    $x = $script:wxCities[$i]
    if ([math]::Abs([double]$x.lat - $lat) -lt 0.02 -and [math]::Abs([double]$x.lon - $lon) -lt 0.02) { return $i }
  }
  if ($script:wxCities.Count -ge 12) {
    $rm = if ($script:wxActive -eq 0) { 1 } else { 0 }
    $script:wxCities.RemoveAt($rm)
    if ($script:wxActive -gt $rm) { $script:wxActive-- }
  }
  [void]$script:wxCities.Add(@{ n = $n; a = $a; c = $c; lat = $lat; lon = $lon })
  return ($script:wxCities.Count - 1)
}

function Get-WxColor($code, $isDay = $true) {
  $c = [int]$code
  $hex = if ($c -eq 0) { if ($isDay) { '#FFC93C' } else { '#C7D2FE' } } elseif ($c -le 2) { if ($isDay) { '#FFD479' } else { '#C7D2FE' } } elseif ($c -eq 3) { '#CBD5E1' } elseif ($c -eq 45 -or $c -eq 48) { '#A8B3C0' } elseif (($c -ge 71 -and $c -le 77) -or $c -eq 85 -or $c -eq 86) { '#CFE8FF' } elseif ($c -ge 95) { '#B794F6' } elseif ($c -ge 51) { '#5AA9FF' } else { '#CBD5E1' }
  return (New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.ColorConverter]::ConvertFromString($hex)))
}

function WeatherInfo($code, $isDay = $true) {
  $c = [int]$code
  $u = { param($n) [char]::ConvertFromUtf32($n) }
  if ($c -eq 0) { return @((& $u $(if ($isDay) { 0x2600 } else { 0x1F319 })), 'Ясно') }
  if ($c -eq 1) { return @((& $u $(if ($isDay) { 0x1F324 } else { 0x1F319 })), 'Преимущественно ясно') }
  if ($c -eq 2) { return @((& $u $(if ($isDay) { 0x26C5 } else { 0x2601 })), 'Переменная облачность') }
  if ($c -eq 3) { return @((& $u 0x2601), 'Пасмурно') }
  if ($c -eq 45) { return @((& $u 0x1F32B), 'Туман') }
  if ($c -eq 48) { return @((& $u 0x1F32B), 'Изморозь') }
  if ($c -eq 51) { return @((& $u 0x1F326), 'Лёгкая морось') }
  if ($c -eq 53) { return @((& $u 0x1F326), 'Морось') }
  if ($c -eq 55) { return @((& $u 0x1F327), 'Сильная морось') }
  if ($c -eq 56 -or $c -eq 57) { return @((& $u 0x1F327), 'Ледяная морось') }
  if ($c -eq 61) { return @((& $u 0x1F326), 'Небольшой дождь') }
  if ($c -eq 63) { return @((& $u 0x1F327), 'Дождь') }
  if ($c -eq 65) { return @((& $u 0x1F327), 'Сильный дождь') }
  if ($c -eq 66 -or $c -eq 67) { return @((& $u 0x1F327), 'Ледяной дождь') }
  if ($c -eq 71) { return @((& $u 0x1F328), 'Небольшой снег') }
  if ($c -eq 73) { return @((& $u 0x2744), 'Снег') }
  if ($c -eq 75) { return @((& $u 0x2744), 'Сильный снег') }
  if ($c -eq 77) { return @((& $u 0x2744), 'Снежные зёрна') }
  if ($c -eq 80) { return @((& $u 0x1F326), 'Небольшой ливень') }
  if ($c -eq 81) { return @((& $u 0x1F327), 'Ливень') }
  if ($c -eq 82) { return @((& $u 0x1F327), 'Сильный ливень') }
  if ($c -eq 85) { return @((& $u 0x1F328), 'Снегопад') }
  if ($c -eq 86) { return @((& $u 0x1F328), 'Сильный снегопад') }
  if ($c -eq 95) { return @((& $u 0x26C8), 'Гроза') }
  if ($c -ge 96) { return @((& $u 0x26C8), 'Гроза с градом') }
  return @((& $u 0x2601), 'Облачно')
}

function Parse-WxTime($v) {
  if ($null -eq $v -or [string]$v -eq '') { return $null }
  if ($v -is [DateTime]) { return $v }
  return [DateTime]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture)
}
function Fmt-WxNum($v, [int]$dec = 0) {
  return ([math]::Round([double]$v, $dec)).ToString('0.' + ('#' * $dec), [Globalization.CultureInfo]::InvariantCulture)
}
function WxEmo([int]$n) { return [char]::ConvertFromUtf32($n) }
function Get-TempBg([double]$t) {
  if ($t -le -15) { return '#131A2E' }
  if ($t -le -5) { return '#151B2A' }
  if ($t -le 5) { return '#171B24' }
  if ($t -le 15) { return '#1A1C1E' }
  if ($t -le 25) { return '#221E17' }
  return '#2A1C16'
}
function Get-WxTip($d) {
  $c = [int]$d.code
  if ($c -ge 95) { return (WxEmo 0x26C8) + ' Лучше остаться дома' }
  if (($c -ge 51 -and $c -le 67) -or ($c -ge 80 -and $c -le 82) -or ($d.pop -ge 60 -and $d.t -gt 1)) { return (WxEmo 0x2602) + ' Возьми зонт' }
  if ($d.wind -ge 12) { return (WxEmo 0x1F32C) + ' Сильный ветер, держи шапку' }
  if ($c -eq 45 -or $c -eq 48) { return (WxEmo 0x1F32B) + ' Туман, осторожнее на дороге' }
  if (($c -ge 71 -and $c -le 77) -or $c -eq 85 -or $c -eq 86) { return (WxEmo 0x1F9E3) + ' Идёт снег. Тепло оденься' }
  if ($d.isDay -and $d.uv -ge 6) { return (WxEmo 0x1F576) + ' Яркое солнце: очки и крем' }
  $f = [double]$d.feels
  if ($f -le -25) { return (WxEmo 0x1F976) + ' Мороз. Одевайся в несколько слоёв' }
  if ($f -le -10) { return (WxEmo 0x1F9E4) + ' Холодно: шапка и перчатки' }
  if ($f -le 0) { return (WxEmo 0x1F9E3) + ' Шарф и тёплая куртка' }
  if ($f -le 10) { return (WxEmo 0x1F9E5) + ' Куртка в самый раз' }
  if ($f -le 18) { return (WxEmo 0x1F9F6) + ' Лёгкая кофта пригодится' }
  if ($f -le 27) { return (WxEmo 0x1F60E) + ' Отличная погода для прогулки' }
  return (WxEmo 0x1F4A6) + ' Жарко. Пей больше воды'
}
function Set-WxBar([int]$i, [double]$frac, [string]$hex) {
  $f = [math]::Max(0.0, [math]::Min(1.0, $frac))
  $ui['WtBa' + $i].Width = New-Object System.Windows.GridLength($f, [System.Windows.GridUnitType]::Star)
  $ui['WtBb' + $i].Width = New-Object System.Windows.GridLength((1.0 - $f), [System.Windows.GridUnitType]::Star)
  $ui['WtBf' + $i].Background = [Windows.Media.BrushConverter]::new().ConvertFromString($hex)
}
function Fmt-T($v) {
  $r = [int][math]::Round([double]$v)
  if ($r -lt 0) { return ([string][char]0x2212 + [math]::Abs($r) + '°') }
  return ([string]$r + '°')
}
function Fmt-Deg($v) {
  $r = [int][math]::Round([double]$v)
  if ($r -eq 0) { return '0°' }
  if ($r -gt 0) { return ('+' + $r + '°') }
  return ([string][char]0x2212 + [math]::Abs($r) + '°')
}

$weatherPoll = New-Object System.Windows.Threading.DispatcherTimer
$weatherPoll.Interval = [TimeSpan]::FromSeconds(1)
$weatherRefresh = New-Object System.Windows.Threading.DispatcherTimer
$weatherRefresh.Interval = [TimeSpan]::FromMinutes(10)

function Wx-Fail([string]$msg) {
  $script:wxBusy = $false
  $ui.WCity.Text = if ($script:wxCur) { [string]$script:wxCur.n } else { 'Нет данных' }
  $ui.WDesc.Text = $msg
  $ui.IdleDesc.Text = $msg
  $weatherRefresh.Interval = [TimeSpan]::FromMinutes(2)
}

function StartWeather {
  param([switch]$Force)
  if ($script:wxBusy -and -not $Force) { return }
  $script:wxGen++
  $gen = $script:wxGen
  $script:wxBusy = $true
  $legacy = ([string]$cfg.city).Trim()
  if ($legacy -and $legacy -ne $script:wxLegacyDone) {
    Http-Get ('https://geocoding-api.open-meteo.com/v1/search?count=1&language=ru&format=json&name=' + [uri]::EscapeDataString($legacy)) 'wx_geo' @{ gen = $gen; q = $legacy }
    return
  }
  if ($script:wxActive -ge 0 -and $script:wxActive -lt $script:wxCities.Count) {
    $c = $script:wxCities[$script:wxActive]
    $script:wxCur = $c
    Wx-Fetch $c $gen
  } else {
    Http-Get 'https://ipwho.is/' 'wx_ip' @{ gen = $gen }
  }
}
function Wx-OnGeo($j, $err, $ctx) {
  if ([int]$ctx.gen -ne $script:wxGen) { return }
  if ($err) { Wx-Fail 'Нет данных'; return }
  $script:wxLegacyDone = [string]$ctx.q
  if ($j -and $j.results) {
    $r = @($j.results)[0]
    $ad = if ($r.admin1) { [string]$r.admin1 } else { '' }
    $idx = Add-WxCity ([string]$r.name) $ad ([string]$r.country) ([double]$r.latitude) ([double]$r.longitude)
    $script:wxActive = $idx
    Save-Wx
    $script:wxCur = $script:wxCities[$idx]
    Wx-Fetch $script:wxCur ([int]$ctx.gen)
  } else {
    Save-Wx
    StartWeather -Force
  }
}
function Wx-OnIp($j, $err, $ctx) {
  if ([int]$ctx.gen -ne $script:wxGen) { return }
  if ($err -or -not $j -or -not $j.latitude) { Wx-Fail 'Нет данных'; return }
  $script:wxCur = @{ n = [string]$j.city; a = ''; c = [string]$j.country; lat = [double]$j.latitude; lon = [double]$j.longitude }
  Wx-Fetch $script:wxCur ([int]$ctx.gen)
}
function Wx-Fetch($c, [int]$gen) {
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $lat = ([double]$c.lat).ToString($inv)
  $lon = ([double]$c.lon).ToString($inv)
  $u = 'https://api.open-meteo.com/v1/forecast?latitude=' + $lat + '&longitude=' + $lon + '&current=temperature_2m,apparent_temperature,relative_humidity_2m,is_day,precipitation,weather_code,cloud_cover,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m&hourly=temperature_2m,weather_code,precipitation_probability,uv_index,visibility,pressure_msl&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,precipitation_sum,precipitation_probability_max&timezone=auto&forecast_days=7&wind_speed_unit=ms'
  Http-Get $u 'wx_fc' @{ gen = $gen; lat = $lat; lon = $lon }
}
function Get-UvText([double]$u) {
  if ($u -lt 3) { return 'Низкий' }
  if ($u -lt 6) { return 'Умеренный' }
  if ($u -lt 8) { return 'Высокий' }
  if ($u -lt 11) { return 'Очень высокий' }
  return 'Экстремальный'
}
function Wx-OnForecast($j, $err, $ctx) {
  if ([int]$ctx.gen -ne $script:wxGen) { return }
  if ($err -or -not $j -or -not $j.current) { Wx-Fail 'Нет данных'; return }
  try {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $cur = $j.current
    $hr = $j.hourly
    $dy = $j.daily
    $ht = @(@($hr.time) | ForEach-Object { Parse-WxTime $_ })
    $curT = Parse-WxTime $cur.time
    $idx = 0
    for ($k = 0; $k -lt $ht.Count; $k++) { if ($ht[$k] -le $curT) { $idx = $k } else { break } }
    $dd = @(@($dy.time) | ForEach-Object { Parse-WxTime $_ })
    $sr = @(@($dy.sunrise) | ForEach-Object { Parse-WxTime $_ })
    $ss = @(@($dy.sunset) | ForEach-Object { Parse-WxTime $_ })
    $isDay = ([int]$cur.is_day -eq 1)
    $d = @{}
    $d.city = [string]$script:wxCur.n
    $d.t = [double]$cur.temperature_2m
    $d.feels = [double]$cur.apparent_temperature
    $d.hum = [double]$cur.relative_humidity_2m
    $d.press = [double]$cur.pressure_msl * 0.750062
    $d.wind = [double]$cur.wind_speed_10m
    $d.wdir = [double]$cur.wind_direction_10m
    $d.gust = [double]$cur.wind_gusts_10m
    $d.code = [int]$cur.weather_code
    $d.isDay = $isDay
    $d.cloud = [double]$cur.cloud_cover
    $d.uv = if ($null -ne $hr.uv_index[$idx]) { [double]$hr.uv_index[$idx] } else { 0.0 }
    $d.uvmax = if ($null -ne $dy.uv_index_max[0]) { [double]$dy.uv_index_max[0] } else { 0.0 }
    $d.vis = if ($null -ne $hr.visibility[$idx]) { [double]$hr.visibility[$idx] / 1000.0 } else { -1.0 }
    $d.tmax = [double]$dy.temperature_2m_max[0]
    $d.tmin = [double]$dy.temperature_2m_min[0]
    $d.pop = if ($null -ne $dy.precipitation_probability_max[0]) { [double]$dy.precipitation_probability_max[0] } else { -1.0 }
    $d.psum = if ($null -ne $dy.precipitation_sum[0]) { [double]$dy.precipitation_sum[0] } else { 0.0 }
    $d.sunrise = $sr[0]
    $d.sunset = $ss[0]
    $d.sunrise2 = if ($sr.Count -gt 1) { $sr[1] } else { $null }
    $d.sunFrac = 0.0
    if ($null -ne $d.sunrise -and $null -ne $d.sunset) {
      $sl = ($d.sunset - $d.sunrise).TotalSeconds
      if ($sl -gt 60) { $d.sunFrac = [math]::Max(0.0, [math]::Min(1.0, ($curT - $d.sunrise).TotalSeconds / $sl)) }
    }
    $hours = New-Object System.Collections.ArrayList
    for ($k = $idx + 1; $k -lt $ht.Count -and $hours.Count -lt 48; $k++) {
      $day = $ht[$k].Date
      $di = [array]::IndexOf(@($dd | ForEach-Object { $_.Date }), $day)
      $dayFlag = $true
      if ($di -ge 0 -and $null -ne $sr[$di] -and $null -ne $ss[$di]) { $dayFlag = ($ht[$k] -ge $sr[$di] -and $ht[$k] -lt $ss[$di]) }
      [void]$hours.Add(@{ dt = $ht[$k]; h = $ht[$k].ToString('HH:mm', $inv); lbl = $(if ($ht[$k].Hour -eq 0) { [string]$script:wxDays[[int]$ht[$k].DayOfWeek] } else { $ht[$k].ToString('HH:mm', $inv) }); t = [double]$hr.temperature_2m[$k]; code = [int]$hr.weather_code[$k]; pop = $(if ($null -ne $hr.precipitation_probability[$k]) { [double]$hr.precipitation_probability[$k] } else { -1.0 }); day = $dayFlag })
    }
    $d.hours = $hours
    $d.now = $curT
    $d.ptrend = $null
    if ($idx -ge 3 -and $null -ne $hr.pressure_msl[$idx] -and $null -ne $hr.pressure_msl[$idx - 3]) { $d.ptrend = ([double]$hr.pressure_msl[$idx] - [double]$hr.pressure_msl[$idx - 3]) * 0.750062 }
    $script:wxFetchedAt = [DateTime]::UtcNow
    $days = New-Object System.Collections.ArrayList
    for ($k = 0; $k -lt $dd.Count; $k++) {
      [void]$days.Add(@{ d = $dd[$k]; code = [int]$dy.weather_code[$k]; tmax = [double]$dy.temperature_2m_max[$k]; tmin = [double]$dy.temperature_2m_min[$k]; pop = $(if ($null -ne $dy.precipitation_probability_max[$k]) { [double]$dy.precipitation_probability_max[$k] } else { -1.0 }) })
    }
    $d.days = $days
    $script:wxData = $d
    Apply-Weather $d
    $script:wxBusy = $false
    $weatherRefresh.Interval = [TimeSpan]::FromMinutes(10)
    if (-not [string]$ui.WcV9.Text -or [string]$ui.WcV9.Text -eq '--') { $ui.WcV9.Text = '...' }
    Wx-FetchGrid ([double]$ctx.lat) ([double]$ctx.lon) ([int]$ctx.gen)
    Http-Get ('https://air-quality-api.open-meteo.com/v1/air-quality?latitude=' + $ctx.lat + '&longitude=' + $ctx.lon + '&current=european_aqi,pm2_5&timezone=auto') 'wx_aq' @{ gen = [int]$ctx.gen }
  } catch {
    Log ('wx parse: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    Wx-Fail 'Нет данных'
  }
}
function Wx-OnAir($j, $err, $ctx) {
  if ([int]$ctx.gen -ne $script:wxGen) { return }
  if ($err -or -not $j -or -not $j.current -or $null -eq $j.current.european_aqi) {
    Set-WxT $ui.WcV9 'н/д'
    Set-WxT $ui.WcB9 ''
    Set-WxT $ui.WcS9 ''
    return
  }
  $a = [double]$j.current.european_aqi
  $txt = if ($a -le 20) { 'Отличное' } elseif ($a -le 40) { 'Хорошее' } elseif ($a -le 60) { 'Умеренное' } elseif ($a -le 80) { 'Плохое' } elseif ($a -le 100) { 'Очень плохое' } else { 'Опасное' }
  Set-WxT $ui.WcV9 $txt
  Set-WxT $ui.WcB9 $('AQI ' + (Fmt-WxNum $a))
  Set-WxT $ui.WcS9 $(if ($null -ne $j.current.pm2_5) { 'PM2.5: ' + (Fmt-WxNum $j.current.pm2_5) + ' мкг/м³' } else { '' })
  $ui.WAirDot.Margin = New-Object System.Windows.Thickness(([math]::Min(1.0, $a / 100.0) * 134.0), 0, 0, 0)
}

function Get-WxTint($c) {
  if ($c -eq 0) { return '#F5B83D' }
  if ($c -le 3) { return '#8A9BB5' }
  if ($c -eq 45 -or $c -eq 48) { return '#9AA5B1' }
  if (($c -ge 71 -and $c -le 77) -or $c -eq 85 -or $c -eq 86) { return '#BFE3FF' }
  if ($c -ge 95) { return '#8B5CF6' }
  return '#4C8DFF'
}

function Pulse-Wx($el) {
  $an = New-Object System.Windows.Media.Animation.DoubleAnimation
  $an.From = 0.15
  $an.To = 1.0
  $an.Duration = [TimeSpan]::FromMilliseconds(520)
  $an.EasingFunction = $fadeEase
  $el.BeginAnimation($script:pO, $an)
}
function Set-WxT($el, [string]$txt) {
  $old = [string]$el.Text
  if ($old -ceq $txt) { return }
  $el.Text = $txt
  if ($old -ne '' -and $old -ne '--' -and $old -ne '...') { Pulse-Wx $el }
}
function Rise-In($el, [double]$delay) {
  $tt = $el.RenderTransform -as [System.Windows.Media.TranslateTransform]
  if (-not $tt) {
    $tt = New-Object System.Windows.Media.TranslateTransform(0, 0)
    $el.RenderTransform = $tt
  }
  $a1 = New-Object System.Windows.Media.Animation.DoubleAnimation
  $a1.From = 0.0
  $a1.To = 1.0
  $a1.Duration = [TimeSpan]::FromMilliseconds(420)
  $a1.BeginTime = [TimeSpan]::FromSeconds($delay)
  $a1.EasingFunction = $fadeEase
  $a2 = New-Object System.Windows.Media.Animation.DoubleAnimation
  $a2.From = 18.0
  $a2.To = 0.0
  $a2.Duration = [TimeSpan]::FromMilliseconds(480)
  $a2.BeginTime = [TimeSpan]::FromSeconds($delay)
  $a2.EasingFunction = $fadeEase
  $el.BeginAnimation($script:pO, $a1)
  $tt.BeginAnimation($script:pY, $a2)
}
function Rise-Cards {
  try {
    $n = 0
    foreach ($c in @($ui.WCards.Children)) {
      Rise-In $c ($n * 0.05)
      $n++
    }
  } catch { Log ('rise: ' + $_.Exception.Message) }
}

# лента по часам: колесо и перетаскивание
$script:hrDrag = $false
$script:hrX0 = 0.0
$script:hrOff0 = 0.0
$ui.WHrScroll.Add_PreviewMouseWheel({
  param($s, $e)
  if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0) {
    $e.Handled = $true
    $s.ScrollToHorizontalOffset($s.HorizontalOffset - $e.Delta)
  } else {
    $e.Handled = $true
    $ui.WScroll.ScrollToVerticalOffset($ui.WScroll.VerticalOffset - $e.Delta)
  }
})
$ui.WHrScroll.Add_PreviewMouseLeftButtonDown({
  param($s, $e)
  $script:hrDrag = $true
  $script:hrX0 = $e.GetPosition($s).X
  $script:hrOff0 = $s.HorizontalOffset
})
$ui.WHrScroll.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
$ui.WHrScroll.Add_PreviewMouseMove({
  param($s, $e)
  if (-not $script:hrDrag) { return }
  if ($e.LeftButton -ne 'Pressed') {
    $script:hrDrag = $false
    if ($s.IsMouseCaptured) { $s.ReleaseMouseCapture() }
    return
  }
  $dx = $e.GetPosition($s).X - $script:hrX0
  if ([math]::Abs($dx) -gt 4 -and -not $s.IsMouseCaptured) { [void]$s.CaptureMouse() }
  if ($s.IsMouseCaptured) { $s.ScrollToHorizontalOffset($script:hrOff0 - $dx) }
})
$ui.WHrScroll.Add_PreviewMouseLeftButtonUp({
  param($s, $e)
  $script:hrDrag = $false
  if ($s.IsMouseCaptured) { $s.ReleaseMouseCapture() }
})

# фаза луны
function Get-MoonPhase {
  $ref = New-Object DateTime(2000, 1, 6, 18, 14, 0, [DateTimeKind]::Utc)
  $syn = 29.530588853
  $f = (([DateTime]::UtcNow - $ref).TotalDays % $syn) / $syn
  if ($f -lt 0) { $f += 1.0 }
  return $f
}
function Set-Moon {
  $p = Get-MoonPhase
  $ill = (1.0 - [math]::Cos(2.0 * [math]::PI * $p)) / 2.0
  $name = if ($p -lt 0.03 -or $p -ge 0.97) { 'Новолуние' } elseif ($p -lt 0.22) { 'Молодая луна' } elseif ($p -lt 0.28) { 'Первая четверть' } elseif ($p -lt 0.47) { 'Прибывающая' } elseif ($p -lt 0.53) { 'Полнолуние' } elseif ($p -lt 0.72) { 'Убывающая' } elseif ($p -lt 0.78) { 'Последняя четверть' } else { 'Старая луна' }
  Set-WxT $ui.WcV10 $name
  Set-WxT $ui.WcS10 ('Освещено ' + [string][int][math]::Round($ill * 100) + '%')
  $mr = 39.0
  $mc = 39.0
  if (-not $ui.WMoonImg.Source) { $ui.WMoonImg.Source = Get-Art 'moon'; $ui.WMoonImgDark.Source = Get-Art 'moon' }
  $lit = $ui.WMoonLitCv
  if ($ill -lt 0.02) { $lit.Visibility = 'Collapsed'; return }
  $lit.Visibility = 'Visible'
  if ($ill -gt 0.985) { $lit.Clip = $null; return }
  $wax = ($p -lt 0.5)
  $cs = [math]::Cos(2.0 * [math]::PI * $p)
  $rx = [math]::Max(0.5, $mr * [math]::Abs($cs))
  $g = New-Object System.Windows.Media.StreamGeometry
  $gc = $g.Open()
  $cw = [System.Windows.Media.SweepDirection]::Clockwise
  $ccw = [System.Windows.Media.SweepDirection]::Counterclockwise
  $first = if ($wax) { $cw } else { $ccw }
  $back = if ($wax) { if ($cs -gt 0) { $ccw } else { $cw } } else { if ($cs -gt 0) { $cw } else { $ccw } }
  $gc.BeginFigure((New-Object System.Windows.Point($mc, ($mc - $mr))), $true, $true)
  $gc.ArcTo((New-Object System.Windows.Point($mc, ($mc + $mr))), (New-Object System.Windows.Size($mr, $mr)), 0, $false, $first, $true, $false)
  $gc.ArcTo((New-Object System.Windows.Point($mc, ($mc - $mr))), (New-Object System.Windows.Size($rx, $mr)), 0, $false, $back, $true, $false)
  $gc.Close()
  $g.Freeze()
  $lit.Clip = $g
}

$script:wxCityDb = $null
$script:wxCityRaw = @'
Москва|55.75|37.62
Санкт-Петербург|59.93|30.34
Новосибирск|55.03|82.92
Екатеринбург|56.84|60.61
Казань|55.79|49.12
Нижний Новгород|56.33|44.0
Челябинск|55.16|61.4
Самара|53.2|50.15
Омск|54.99|73.37
Ростов-на-Дону|47.24|39.72
Уфа|54.74|55.97
Красноярск|56.01|92.85
Пермь|58.01|56.23
Воронеж|51.67|39.18
Волгоград|48.71|44.51
Краснодар|45.04|38.98
Саратов|51.53|46.03
Тюмень|57.15|65.53
Барнаул|53.35|83.77
Иркутск|52.29|104.3
Хабаровск|48.48|135.08
Владивосток|43.12|131.89
Якутск|62.03|129.73
Кемерово|55.35|86.09
Томск|56.5|84.97
Новокузнецк|53.76|87.11
Оренбург|51.77|55.1
Мурманск|68.97|33.09
Архангельск|64.54|40.54
Калининград|54.71|20.51
Сочи|43.6|39.73
Магадан|59.56|150.8
Петропавловск-Камчатский|53.04|158.65
Южно-Сахалинск|46.96|142.73
Чита|52.03|113.5
Улан-Удэ|51.83|107.61
Сургут|61.25|73.4
Норильск|69.35|88.2
Абакан|53.72|91.43
Кызыл|51.72|94.44
Горно-Алтайск|51.96|85.96
Братск|56.15|101.63
Вологда|59.22|39.89
Ярославль|57.63|39.87
Тверь|56.86|35.9
Смоленск|54.78|32.05
Курск|51.73|36.19
Тула|54.19|37.62
Рязань|54.63|39.74
Пенза|53.2|45.0
Ульяновск|54.31|48.4
Киров|58.6|49.66
Сыктывкар|61.67|50.81
Петрозаводск|61.79|34.36
Псков|57.82|28.33
Астрахань|46.35|48.04
Ставрополь|45.04|41.97
Махачкала|42.98|47.5
Грозный|43.32|45.69
Симферополь|44.95|34.1
Салехард|66.53|66.6
Ханты-Мансийск|61.0|69.0
Минск|53.9|27.57
Киев|50.45|30.52
Харьков|49.99|36.23
Одесса|46.48|30.73
Алматы|43.24|76.89
Астана|51.17|71.43
Караганда|49.8|73.1
Павлодар|52.29|76.97
Шымкент|42.32|69.59
Актобе|50.28|57.21
Усть-Каменогорск|49.95|82.61
Ташкент|41.3|69.24
Бишкек|42.87|74.59
Душанбе|38.56|68.77
Ашхабад|37.95|58.38
Баку|40.41|49.87
Тбилиси|41.72|44.79
Ереван|40.18|44.51
Кишинёв|47.01|28.86
Лондон|51.51|-0.13
Париж|48.86|2.35
Берлин|52.52|13.4
Мадрид|40.42|-3.7
Рим|41.9|12.5
Варшава|52.23|21.01
Прага|50.08|14.44
Вена|48.21|16.37
Будапешт|47.5|19.04
Стокгольм|59.33|18.07
Осло|59.91|10.75
Хельсинки|60.17|24.94
Копенгаген|55.68|12.57
Амстердам|52.37|4.9
Брюссель|50.85|4.35
Лиссабон|38.72|-9.14
Афины|37.98|23.73
Стамбул|41.01|28.98
Бухарест|44.43|26.1
София|42.7|23.32
Белград|44.79|20.45
Рига|56.95|24.11
Вильнюс|54.69|25.28
Таллин|59.44|24.75
Дублин|53.35|-6.26
Цюрих|47.38|8.54
Мюнхен|48.14|11.58
Милан|45.46|9.19
Барселона|41.39|2.17
Эдинбург|55.95|-3.19
Рейкьявик|64.15|-21.94
Тромсё|69.65|18.96
Пекин|39.9|116.4
Шанхай|31.23|121.47
Гонконг|22.32|114.17
Токио|35.68|139.69
Осака|34.69|135.5
Сеул|37.57|126.98
Бангкок|13.76|100.5
Сингапур|1.35|103.82
Дели|28.61|77.21
Мумбаи|19.08|72.88
Дубай|25.2|55.27
Тегеран|35.69|51.39
Багдад|33.31|44.37
Эр-Рияд|24.71|46.68
Иерусалим|31.77|35.22
Карачи|24.86|67.01
Дакка|23.81|90.41
Джакарта|-6.21|106.85
Манила|14.6|120.98
Ханой|21.03|105.85
Куала-Лумпур|3.14|101.69
Улан-Батор|47.89|106.91
Урумчи|43.83|87.62
Харбин|45.8|126.53
Чэнду|30.57|104.07
Кабул|34.53|69.17
Катманду|27.72|85.32
Доха|25.29|51.53
Нью-Йорк|40.71|-74.0
Лос-Анджелес|34.05|-118.24
Чикаго|41.88|-87.63
Торонто|43.65|-79.38
Мехико|19.43|-99.13
Майами|25.76|-80.19
Хьюстон|29.76|-95.37
Сиэтл|47.61|-122.33
Сан-Франциско|37.77|-122.42
Ванкувер|49.28|-123.12
Вашингтон|38.91|-77.04
Денвер|39.74|-104.99
Анкоридж|61.22|-149.9
Монреаль|45.5|-73.57
Гавана|23.11|-82.37
Богота|4.71|-74.07
Лима|-12.05|-77.04
Сантьяго|-33.45|-70.67
Буэнос-Айрес|-34.6|-58.38
Сан-Паулу|-23.55|-46.63
Рио-де-Жанейро|-22.91|-43.17
Каракас|10.48|-66.9
Каир|30.04|31.24
Лагос|6.52|3.38
Найроби|-1.29|36.82
Йоханнесбург|-26.2|28.05
Кейптаун|-33.92|18.42
Касабланка|33.57|-7.59
Алжир|36.75|3.06
Аддис-Абеба|9.03|38.74
Тунис|36.81|10.18
Аккра|5.6|-0.19
Сидней|-33.87|151.21
Мельбурн|-37.81|144.96
Окленд|-36.85|174.76
Перт|-31.95|115.86
Брисбен|-27.47|153.03
'@
function Ensure-CityDb {
  if ($script:wxCityDb) { return }
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $l = New-Object System.Collections.ArrayList
  foreach ($ln in [regex]::Split($script:wxCityRaw, '\r?\n')) {
    $p = $ln.Trim().Split('|')
    if ($p.Count -eq 3) { [void]$l.Add(@{ n = $p[0]; lat = [double]::Parse($p[1], $inv); lon = [double]::Parse($p[2], $inv) }) }
  }
  $script:wxCityDb = $l
}

$script:bigW = 512.0
$script:bigH = 268.0
$script:mapGen = 0
$script:mapOpen = $false
$script:mapReg = $null
$script:mapItems2 = New-Object System.Collections.ArrayList

function New-WxMarker([string]$name, [double]$kmh, [double]$dir, [double]$x, [double]$y, [bool]$big) {
  $sp = New-Object System.Windows.Controls.StackPanel
  $sp.Width = 80
  $gr = New-Object System.Windows.Controls.Grid
  $gr.Width = 38
  $gr.Height = 38
  $cv = New-Object System.Windows.Controls.Canvas
  $cv.Width = 38
  $cv.Height = 38
  $ar = New-Object System.Windows.Shapes.Polygon
  $ar.Points = [System.Windows.Media.PointCollection]::Parse('15,6 23,6 19,0')
  $ar.Fill = [Windows.Media.Brushes]::White
  $ar.RenderTransform = New-Object System.Windows.Media.RotateTransform((($dir + 180.0) % 360.0), 19, 19)
  [void]$cv.Children.Add($ar)
  $el = New-Object System.Windows.Shapes.Ellipse
  $el.Width = 26
  $el.Height = 26
  $el.Fill = if ($big) { Fx-Solid '#F20F4F8F' } else { Fx-Solid '#E6104A8A' }
  $el.Stroke = [Windows.Media.Brushes]::White
  $el.StrokeThickness = 1.5
  $tn = New-Object System.Windows.Controls.TextBlock
  $tn.Text = [string][int][math]::Round($kmh)
  $tn.FontSize = 11.5
  $tn.FontWeight = [System.Windows.FontWeights]::SemiBold
  $tn.Foreground = [Windows.Media.Brushes]::White
  $tn.HorizontalAlignment = 'Center'
  $tn.VerticalAlignment = 'Center'
  [void]$gr.Children.Add($cv)
  [void]$gr.Children.Add($el)
  [void]$gr.Children.Add($tn)
  $tb = New-Object System.Windows.Controls.TextBlock
  $tb.Text = $name
  $tb.FontSize = 10.5
  $tb.Foreground = Fx-Solid '#F2F7FF'
  $tb.TextAlignment = 'Center'
  $tb.TextTrimming = 'CharacterEllipsis'
  $tb.Margin = New-Object System.Windows.Thickness(0, -1, 0, 0)
  [void]$sp.Children.Add($gr)
  [void]$sp.Children.Add($tb)
  [System.Windows.Controls.Canvas]::SetLeft($sp, $x - 40)
  [System.Windows.Controls.Canvas]::SetTop($sp, $y - 19)
  return $sp
}
function Show-WxMap {
  try {
    if (-not $script:wxCur) { return }
    Ensure-CityDb
    $lat0 = [double]$script:wxCur.lat
    $lon0 = [double]$script:wxCur.lon
    $bw = $script:bigW
    $bh = $script:bigH
    $cl = [math]::Max(0.25, [math]::Cos($lat0 * [math]::PI / 180.0))
    $all = New-Object System.Collections.ArrayList
    foreach ($c in @($script:wxCities)) { [void]$all.Add(@{ n = [string]$c.n; lat = [double]$c.lat; lon = [double]$c.lon }) }
    foreach ($c in $script:wxCityDb) { [void]$all.Add($c) }
    $hl = 3.0
    $hlon = 5.0
    $cand = New-Object System.Collections.ArrayList
    for ($it = 0; $it -lt 4; $it++) {
      $hlon = [math]::Min(85.0, $hl * ($bw / $bh) / $cl)
      $cand = New-Object System.Collections.ArrayList
      foreach ($c in $all) {
        $dla = [double]$c.lat - $lat0
        $dlo = [double]$c.lon - $lon0
        if ($dlo -gt 180) { $dlo -= 360 } elseif ($dlo -lt -180) { $dlo += 360 }
        if ([math]::Abs($dla) -gt $hl * 0.88 -or [math]::Abs($dlo) -gt $hlon * 0.88) { continue }
        $px = ($dlo + $hlon) / (2.0 * $hlon) * $bw
        $py = ($hl - $dla) / (2.0 * $hl) * $bh
        if ([math]::Abs($px - $bw / 2.0) -lt 56 -and [math]::Abs($py - $bh / 2.0) -lt 30) { continue }
        $ok = $true
        foreach ($q in $cand) { if ([math]::Abs($q.x - $px) -lt 84 -and [math]::Abs($q.y - $py) -lt 40) { $ok = $false; break } }
        if ($ok) { [void]$cand.Add(@{ n = [string]$c.n; lat = [double]$c.lat; lon = [double]$c.lon; x = $px; y = $py }) }
        if ($cand.Count -ge 8) { break }
      }
      if ($cand.Count -ge 4 -or $it -eq 3) { break }
      $hl = $hl * 1.9
    }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $la = New-Object System.Collections.ArrayList
    $lo = New-Object System.Collections.ArrayList
    for ($row = 0; $row -lt 4; $row++) {
      for ($col = 0; $col -lt 7; $col++) {
        $glat = [math]::Max(-89.0, [math]::Min(89.0, $lat0 + $hl - ($row + 0.5) * (2.0 * $hl / 4.0)))
        $glon = (($lon0 - $hlon + ($col + 0.5) * (2.0 * $hlon / 7.0)) + 540.0) % 360.0 - 180.0
        [void]$la.Add($glat.ToString('0.####', $inv))
        [void]$lo.Add($glon.ToString('0.####', $inv))
      }
    }
    foreach ($c in $cand) {
      [void]$la.Add(([double]$c.lat).ToString('0.####', $inv))
      [void]$lo.Add(([double]$c.lon).ToString('0.####', $inv))
    }
    [void]$la.Add($lat0.ToString('0.####', $inv))
    [void]$lo.Add($lon0.ToString('0.####', $inv))
    $script:mapGen++
    $script:mapReg = @{ cand = $cand; hl = $hl; hlon = $hlon; city = [string]$script:wxCur.n }
    Fx-Halt
    $ui.WMapBigCv.Children.Clear()
    $ui.WMapMk.Children.Clear()
    $script:mapItems2.Clear()
    $ui.WMapTitle.Text = 'Ветер рядом: ' + [string]$script:wxCur.n
    $ui.WMapNote.Text = 'Загружаю ветер...'
    $script:mapOpen = $true
    $ui.WMapView.Visibility = 'Visible'
    Http-Get ('https://api.open-meteo.com/v1/forecast?latitude=' + ($la -join ',') + '&longitude=' + ($lo -join ',') + '&current=wind_speed_10m,wind_direction_10m&wind_speed_unit=ms&timezone=auto') 'wx_map' @{ gen = $script:mapGen }
  } catch { Log ('show map: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber) }
}
function Close-WxMap {
  if (-not $script:mapOpen -and $ui.WMapView.Visibility -ne 'Visible') { return }
  $script:mapOpen = $false
  $script:mapGen++
  $ui.WMapView.Visibility = 'Collapsed'
  Fx-Halt
  $ui.WMapBigCv.Children.Clear()
  $ui.WMapMk.Children.Clear()
  $script:mapItems2.Clear()
  if ($script:expanded -and [string]$script:tab -eq 'Weather') { Fx-Play }
}
function Wx-OnMap($j, $err, $ctx) {
  if (-not $script:mapOpen -or [int]$ctx.gen -ne $script:mapGen) { return }
  try {
    $reg = $script:mapReg
    $arr = @($j)
    $need = 28 + $reg.cand.Count + 1
    if ($err -or $arr.Count -ne $need) { $ui.WMapNote.Text = 'Не удалось загрузить ветер. Проверь сеть.'; return }
    $ui.WMapNote.Text = ''
    $bw = $script:bigW
    $bh = $script:bigH
    $nodes = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt 28; $i++) {
      $o = $arr[$i]
      $s0 = 0.0
      $d0 = 0.0
      if ($o.current -and $null -ne $o.current.wind_speed_10m) { $s0 = [double]$o.current.wind_speed_10m * 3.6; $d0 = [double]$o.current.wind_direction_10m }
      $rad = $d0 * [math]::PI / 180.0
      [void]$nodes.Add(@{ u = (0.0 - [math]::Sin($rad) * $s0); v = ([math]::Cos($rad) * $s0) })
    }
    $cv = $ui.WMapBigCv
    for ($n = 0; $n -lt 85; $n++) {
      $x = Fx-R 0 $bw
      $y = Fx-R 0 $bh
      $gx = [math]::Max(0.0, [math]::Min(6.0, $x / $bw * 7.0 - 0.5))
      $gy = [math]::Max(0.0, [math]::Min(3.0, $y / $bh * 4.0 - 0.5))
      $c0 = [math]::Min(5, [int][math]::Floor($gx))
      $r0 = [math]::Min(2, [int][math]::Floor($gy))
      $tx = $gx - $c0
      $ty = $gy - $r0
      $n00 = $nodes[$r0 * 7 + $c0]
      $n10 = $nodes[$r0 * 7 + $c0 + 1]
      $n01 = $nodes[($r0 + 1) * 7 + $c0]
      $n11 = $nodes[($r0 + 1) * 7 + $c0 + 1]
      $uu = ($n00.u * (1 - $tx) + $n10.u * $tx) * (1 - $ty) + ($n01.u * (1 - $tx) + $n11.u * $tx) * $ty
      $vv = ($n00.v * (1 - $tx) + $n10.v * $tx) * (1 - $ty) + ($n01.v * (1 - $tx) + $n11.v * $tx) * $ty
      $sp = [math]::Sqrt($uu * $uu + $vv * $vv)
      $vel = [math]::Max(12.0, [math]::Min(120.0, $sp * 2.2))
      $dur = Fx-R 1.6 3.0
      $dx = 0.0
      $dy = 0.0
      $ang = 0.0
      if ($sp -ge 0.5) {
        $dx = $uu / $sp * $vel * $dur
        $dy = $vv / $sp * $vel * $dur
        $ang = [math]::Atan2($vv, $uu) * 180.0 / [math]::PI
      }
      $len = [math]::Max(9.0, [math]::Min(26.0, 7.0 + $sp * 0.6))
      $rc = New-Object System.Windows.Shapes.Rectangle
      $rc.Width = $len
      $rc.Height = 1.5
      $rc.RadiusX = 0.75
      $rc.RadiusY = 0.75
      $rc.Fill = Fx-Solid '#E6FFFFFF'
      $rc.Opacity = 0
      $rc.IsHitTestVisible = $false
      $tg = New-Object System.Windows.Media.TransformGroup
      [void]$tg.Children.Add((New-Object System.Windows.Media.RotateTransform($ang, ($len / 2.0), 0.75)))
      $tt = New-Object System.Windows.Media.TranslateTransform($x, $y)
      [void]$tg.Children.Add($tt)
      $rc.RenderTransform = $tg
      [void]$cv.Children.Add($rc)
      $it2 = @{ k = 'mstreak'; el = $rc; tr = $tt; x0 = $x; y0 = $y; dx = $dx; dy = $dy; dur = $dur }
      [void]$script:mapItems2.Add($it2)
      Fx-One $it2
    }
    $k = 0
    foreach ($c in $reg.cand) {
      $o = $arr[28 + $k]
      if ($o.current -and $null -ne $o.current.wind_speed_10m) {
        $mk = New-WxMarker ([string]$c.n) ([double]$o.current.wind_speed_10m * 3.6) ([double]$o.current.wind_direction_10m) ([double]$c.x) ([double]$c.y) $false
        [void]$ui.WMapMk.Children.Add($mk)
      }
      $k++
    }
    $o = $arr[28 + $reg.cand.Count]
    if ($o.current -and $null -ne $o.current.wind_speed_10m) {
      $mk = New-WxMarker ([string]$reg.city) ([double]$o.current.wind_speed_10m * 3.6) ([double]$o.current.wind_direction_10m) ($bw / 2.0) ($bh / 2.0) $true
      [void]$ui.WMapMk.Children.Add($mk)
    }
  } catch { Log ('map2: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber) }
}
$ui.WMapCard.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
$ui.WMapCard.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Show-WxMap })
$ui.WMapClose.Add_Click({ Close-WxMap })

# карта ветра
function Wx-FetchGrid([double]$lat, [double]$lon, [int]$gen) {
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $cl = [math]::Max(0.25, [math]::Cos($lat * [math]::PI / 180.0))
  $half = [math]::Min(25.0, 1.5 * ($script:mapW / $script:mapH) / $cl)
  $la = New-Object System.Collections.ArrayList
  $lo = New-Object System.Collections.ArrayList
  for ($row = 0; $row -lt 3; $row++) {
    for ($col = 0; $col -lt 5; $col++) {
      [void]$la.Add(([math]::Max(-89.0, [math]::Min(89.0, $lat + 1.5 - $row * 1.5))).ToString('0.####', $inv))
      $lv = $lon - $half + $col * ($half / 2.0)
      $lv = (($lv + 540.0) % 360.0) - 180.0
      [void]$lo.Add($lv.ToString('0.####', $inv))
    }
  }
  $u = 'https://api.open-meteo.com/v1/forecast?latitude=' + ($la -join ',') + '&longitude=' + ($lo -join ',') + '&current=wind_speed_10m,wind_direction_10m&wind_speed_unit=ms&timezone=auto'
  Http-Get $u 'wx_grid' @{ gen = $gen }
}
function Wx-OnGrid($j, $err, $ctx) {
  if ([int]$ctx.gen -ne $script:wxGen) { return }
  $g = $null
  if (-not $err -and $j) {
    $arr = @($j)
    if ($arr.Count -eq 15) {
      $g = New-Object System.Collections.ArrayList
      foreach ($o in $arr) {
        if ($null -eq $o.current -or $null -eq $o.current.wind_speed_10m) { $g = $null; break }
        [void]$g.Add(@{ s = ([double]$o.current.wind_speed_10m * 3.6); d = [double]$o.current.wind_direction_10m })
      }
    }
  }
  $script:wxGrid = $g
  try { Map-Build } catch { Log ('map: ' + $_.Exception.Message) }
}
function Map-Build {
  $d = $script:wxData
  $was = $script:fxRun
  Fx-Halt
  $cv = $ui.WMapCv
  $cv.Children.Clear()
  $script:mapItems.Clear()
  $mw = $script:mapW
  $mh = $script:mapH
  $nodes = New-Object System.Collections.ArrayList
  for ($i = 0; $i -lt 15; $i++) {
    $s0 = 0.0
    $d0 = 0.0
    if ($script:wxGrid) {
      $s0 = [double]$script:wxGrid[$i].s
      $d0 = [double]$script:wxGrid[$i].d
    } elseif ($d) {
      $s0 = [double]$d.wind * 3.6
      $d0 = [double]$d.wdir
    }
    $rad = $d0 * [math]::PI / 180.0
    [void]$nodes.Add(@{ u = (0.0 - [math]::Sin($rad) * $s0); v = ([math]::Cos($rad) * $s0) })
  }
  for ($n = 0; $n -lt 46; $n++) {
    $x = Fx-R 0 $mw
    $y = Fx-R 0 $mh
    $gx = $x / $mw * 4.0
    $gy = $y / $mh * 2.0
    $c0 = [math]::Min(3, [int][math]::Floor($gx))
    $r0 = [math]::Min(1, [int][math]::Floor($gy))
    $tx = $gx - $c0
    $ty = $gy - $r0
    $n00 = $nodes[$r0 * 5 + $c0]
    $n10 = $nodes[$r0 * 5 + $c0 + 1]
    $n01 = $nodes[($r0 + 1) * 5 + $c0]
    $n11 = $nodes[($r0 + 1) * 5 + $c0 + 1]
    $uu = ($n00.u * (1 - $tx) + $n10.u * $tx) * (1 - $ty) + ($n01.u * (1 - $tx) + $n11.u * $tx) * $ty
    $vv = ($n00.v * (1 - $tx) + $n10.v * $tx) * (1 - $ty) + ($n01.v * (1 - $tx) + $n11.v * $tx) * $ty
    $sp = [math]::Sqrt($uu * $uu + $vv * $vv)
    $vel = [math]::Max(10.0, [math]::Min(110.0, $sp * 2.0))
    $dur = Fx-R 1.4 2.6
    $dx = 0.0
    $dy = 0.0
    $ang = 0.0
    if ($sp -ge 0.5) {
      $dx = $uu / $sp * $vel * $dur
      $dy = $vv / $sp * $vel * $dur
      $ang = [math]::Atan2($vv, $uu) * 180.0 / [math]::PI
    }
    $len = [math]::Max(8.0, [math]::Min(22.0, 6.0 + $sp * 0.55))
    $rc = New-Object System.Windows.Shapes.Rectangle
    $rc.Width = $len
    $rc.Height = 1.4
    $rc.RadiusX = 0.7
    $rc.RadiusY = 0.7
    $rc.Fill = Fx-Solid '#E6FFFFFF'
    $rc.Opacity = 0
    $rc.IsHitTestVisible = $false
    $tg = New-Object System.Windows.Media.TransformGroup
    [void]$tg.Children.Add((New-Object System.Windows.Media.RotateTransform($ang, ($len / 2.0), 0.7)))
    $tt = New-Object System.Windows.Media.TranslateTransform($x, $y)
    [void]$tg.Children.Add($tt)
    $rc.RenderTransform = $tg
    [void]$cv.Children.Add($rc)
    [void]$script:mapItems.Add(@{ k = 'mstreak'; el = $rc; tr = $tt; x0 = $x; y0 = $y; dx = $dx; dy = $dy; dur = $dur })
  }
  if ($was) { Fx-Play }
  if ($script:mapOpen) { foreach ($p in $script:mapItems2) { Fx-One $p } }
}

function Get-WxDirName([double]$deg) {
  $names = @('Северный', 'Северо-восточный', 'Восточный', 'Юго-восточный', 'Южный', 'Юго-западный', 'Западный', 'Северо-западный')
  return [string]$names[([int][math]::Round($deg / 45.0)) % 8]
}
function Get-WindText([double]$kmh) {
  if ($kmh -lt 2) { return 'Штиль' }
  if ($kmh -lt 6) { return 'Тихий ветер' }
  if ($kmh -lt 12) { return 'Лёгкий ветер' }
  if ($kmh -lt 20) { return 'Слабый ветер' }
  if ($kmh -lt 29) { return 'Умеренный ветер' }
  if ($kmh -lt 39) { return 'Свежий ветер' }
  if ($kmh -lt 50) { return 'Сильный ветер' }
  if ($kmh -lt 62) { return 'Крепкий ветер' }
  if ($kmh -lt 75) { return 'Очень крепкий ветер' }
  return 'Шторм'
}
function Apply-Weather($d) {
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $info = WeatherInfo $d.code $d.isDay
  $ui.Temp.Text = (Fmt-T $d.t)
  try { $ui.TempIco.Text = [string]$info[0] } catch { }
  Set-WxT $ui.WCity $($d.city)
  Set-WxT $ui.WTemp $((Fmt-T $d.t))
  Set-WxT $ui.WDesc $($info[1])
  Set-WxT $ui.WHL $('Макс. ' + (Fmt-T $d.tmax) + ', мин. ' + (Fmt-T $d.tmin))
  Set-WxT $ui.WFeels $('Ощущается как ' + (Fmt-T $d.feels))
  $wxCol = Get-WxColor $d.code $d.isDay
  $ui.IdleIcon.Foreground = $wxCol
  $ui.IdleIcon.Text = $info[0]
  $ui.IdleTemp.Text = (Fmt-T $d.t)
  $ui.IdleDesc.Text = $info[1]
  $ui.IdleRange.Text = (Fmt-T $d.tmax) + ' / ' + (Fmt-T $d.tmin)
  Set-WxT $ui.WTip $(Get-WxTip $d)
  # ветер
  $kmh = [double]$d.wind * 3.6
  $gk = [double]$d.gust * 3.6
  Set-WxT $ui.WWindNum $([string][int][math]::Round($kmh))
  Set-WxT $ui.WWindDir $(Get-WxDirName $d.wdir)
  Set-WxT $ui.WWindDeg $('С ' + [string][int][math]::Round($d.wdir) + '° (дует ' + (Fmt-WxNum $kmh) + ' км/ч)')
  Set-WxT $ui.WWindGust $('Порывы до ' + [string][int][math]::Round($gk) + ' км/ч')
  Set-WxT $ui.WWindDesc $(Get-WindText $kmh)
  $cur0 = [double]$ui.WNeedleRot.Angle
  $dl0 = ((([double]$d.wdir - $cur0 + 540.0) % 360.0) - 180.0)
  Animate $ui.WNeedleRot ([System.Windows.Media.RotateTransform]::AngleProperty) ($cur0 + $dl0) 700 $openEase
  # рассвет и закат
  if ($null -ne $d.sunrise -and $null -ne $d.sunset) {
    $len = $d.sunset - $d.sunrise
    if ($d.isDay) {
      Set-WxT $ui.WcT2 'ЗАКАТ'
      Set-WxT $ui.WcV2 $($d.sunset.ToString('HH:mm', $inv))
      Set-WxT $ui.WcS2 $('Восход в ' + $d.sunrise.ToString('HH:mm', $inv) + '.')
    } elseif ($d.sunFrac -ge 1.0 -and $null -ne $d.sunrise2) {
      Set-WxT $ui.WcT2 'ВОСХОД'
      Set-WxT $ui.WcV2 $($d.sunrise2.ToString('HH:mm', $inv))
      Set-WxT $ui.WcS2 $('Закат был в ' + $d.sunset.ToString('HH:mm', $inv) + '.')
    } else {
      Set-WxT $ui.WcT2 'ВОСХОД'
      Set-WxT $ui.WcV2 $($d.sunrise.ToString('HH:mm', $inv))
      Set-WxT $ui.WcS2 $('Закат в ' + $d.sunset.ToString('HH:mm', $inv) + '.')
    }
    $fr = [double]$d.sunFrac
    $px = 72.0 - 68.0 * [math]::Cos([math]::PI * $fr) - 6.0
    $py = 52.0 - 44.0 * [math]::Sin([math]::PI * $fr) - 6.0
    [System.Windows.Controls.Canvas]::SetLeft($ui.WSunDot, $px)
    [System.Windows.Controls.Canvas]::SetTop($ui.WSunDot, $py)
    $ui.WSunDot.Opacity = if ($d.isDay) { 1.0 } else { 0.45 }
  } else {
    Set-WxT $ui.WcT2 'СОЛНЦЕ'
    Set-WxT $ui.WcV2 '--'
    Set-WxT $ui.WcS2 'Полярный день или ночь.'
    $ui.WSunDot.Opacity = 0.0
  }
  # УФ
  Set-WxT $ui.WcV3 $([string][int][math]::Round($d.uv))
  Set-WxT $ui.WcB3 (Get-UvText $d.uv)
  Set-WxT $ui.WcS3 $(if ($d.uvmax -lt 3) { 'Останется низким до конца дня.' } else { 'Максимум сегодня: ' + [string][int][math]::Round($d.uvmax) + '.' })
  $ui.WUvDot.Margin = New-Object System.Windows.Thickness(([math]::Min(1.0, $d.uv / 11.0) * 134.0), 0, 0, 0)
  # осадки
  Set-WxT $ui.WcV4 $((Fmt-WxNum $d.psum 1) + ' мм')
  Set-WxT $ui.WcB4 'Сегодня'
  $nr = 'В ближайшие 2 дня осадков не ожидается.'
  if ($d.code -ge 51) { $nr = 'Сейчас идут осадки.' } else {
    foreach ($hh in @($d.hours)) {
      if ($hh.code -ge 51 -or $hh.pop -ge 60) {
        $tm = ([DateTime]$hh.dt).ToString('HH:mm', $inv)
        if (([DateTime]$hh.dt).Date -eq ([DateTime]$d.now).Date) { $nr = 'Следующие осадки сегодня около ' + $tm + '.' } else { $nr = 'Следующие осадки: ' + [string]$script:wxDays[[int]([DateTime]$hh.dt).DayOfWeek] + ' около ' + $tm + '.' }
        break
      }
    }
  }
  Set-WxT $ui.WcS4 $nr
  # ощущается
  Set-WxT $ui.WcV5 (Fmt-T $d.feels)
  Set-WxT $ui.WcB5 $('Фактически: ' + (Fmt-T $d.t))
  $df = [double]$d.feels - [double]$d.t
  Set-WxT $ui.WcS5 $(if ([math]::Abs($df) -lt 1.0) { 'Как и показывает термометр.' } elseif ($df -lt 0) { if ($d.wind -ge 3) { 'Холоднее из-за ветра.' } else { 'Ощущается холоднее.' } } else { 'Теплее из-за влажности.' })
  $dfc = [math]::Max(-10.0, [math]::Min(10.0, $df))
  $ui.WFeelPill.Margin = New-Object System.Windows.Thickness((($dfc + 10.0) / 20.0 * 98.0), 0, 0, 0)
  $ui.WFeelPill.Background = Fx-Solid $(if ($df -lt -0.9) { '#3B82F6' } elseif ($df -gt 0.9) { '#F59E0B' } else { '#6B7280' })
  $ui.WFeelTxt.Text = $(if ([math]::Abs($df) -lt 0.9) { '=' } elseif ($df -lt 0) { [string][char]0x2193 + ' ' + [string][int][math]::Round([math]::Abs($df)) + '°' } else { [string][char]0x2191 + ' ' + [string][int][math]::Round($df) + '°' })
  # влажность
  Set-WxT $ui.WcV6 $([string][int][math]::Round($d.hum) + ' %')
  $dew = $null
  if ($d.hum -gt 0) {
    $gm = [math]::Log($d.hum / 100.0) + (17.62 * $d.t) / (243.12 + $d.t)
    $dew = 243.12 * $gm / (17.62 - $gm)
  }
  Set-WxT $ui.WcS6 $(if ($null -ne $dew) { 'Точка росы сейчас: ' + (Fmt-T $dew) + '.' } else { '' })
  Set-WxBar 6 ($d.hum / 100.0) '#38BDF8'
  # видимость
  if ($d.vis -ge 0) {
    Set-WxT $ui.WcV7 $((Fmt-WxNum $d.vis $(if ($d.vis -lt 10) { 1 } else { 0 })) + ' км')
    Set-WxT $ui.WcS7 $(if ($d.vis -ge 20) { 'Идеальная видимость.' } elseif ($d.vis -ge 10) { 'Отличная видимость.' } elseif ($d.vis -ge 5) { 'Хорошая видимость.' } elseif ($d.vis -ge 2) { 'Умеренная видимость.' } elseif ($d.vis -ge 1) { 'Слабая видимость.' } else { 'Очень плохая видимость.' })
  } else {
    Set-WxT $ui.WcV7 'н/д'
    Set-WxT $ui.WcS7 ''
  }
  # давление
  $hp = [double]$d.press / 0.750062
  Set-WxT $ui.WcV8 $([string][int][math]::Round($hp))
  $pa = ([math]::Max(0.0, [math]::Min(1.0, ($hp - 980.0) / 60.0)) - 0.5) * 240.0
  $cur0 = [double]$ui.WPrRot.Angle
  Animate $ui.WPrRot ([System.Windows.Media.RotateTransform]::AngleProperty) $pa 700 $openEase
  $ui.WPrUp.Opacity = 0.3
  $ui.WPrDn.Opacity = 0.3
  if ($null -ne $d.ptrend) { if ($d.ptrend -gt 0.7) { $ui.WPrUp.Opacity = 1.0 } elseif ($d.ptrend -lt -0.7) { $ui.WPrDn.Opacity = 1.0 } }
  # облачность
  Set-WxT $ui.WcV11 $([string][int][math]::Round($d.cloud) + ' %')
  Set-WxT $ui.WcS11 $(if ($d.cloud -lt 10) { 'Почти безоблачно.' } elseif ($d.cloud -lt 40) { 'Малооблачно.' } elseif ($d.cloud -lt 70) { 'Облачно с прояснениями.' } elseif ($d.cloud -lt 90) { 'Облачно.' } else { 'Сплошная облачность.' })
  Set-WxBar 11 ($d.cloud / 100.0) '#A5B4FC'
  Set-Moon
  Set-WxT $ui.WMapNum $([string][int][math]::Round($kmh))
  # часы
  $hmin = 1000.0
  $hmax = -1000.0
  $rainAt = ''
  $hn = 0
  foreach ($hh in @($d.hours)) {
    $hn++
    if ($hn -gt 16) { break }
    if ($hh.t -lt $hmin) { $hmin = $hh.t }
    if ($hh.t -gt $hmax) { $hmax = $hh.t }
    if (-not $rainAt -and $hh.pop -ge 50) { $rainAt = [string]$hh.h }
  }
  $ui.WHrSum.Text = 'Ближайшие 16 часов: от ' + (Fmt-T $hmin) + ' до ' + (Fmt-T $hmax) + $(if ($rainAt) { ', осадки около ' + $rainAt } else { ', без заметных осадков' })
  $sig = [string]$d.isDay + '|' + [string]@($d.hours)[0].h + '|' + [string][int][math]::Round($d.t) + ':' + [string]$d.code + ';'
  foreach ($hh in @($d.hours)) { $sig += [string][int][math]::Round($hh.t) + ':' + [string]$hh.code + ':' + [string][int]$hh.pop + ';' }
  if ($sig -ne $script:wxHrSig) {
    $script:wxHrSig = $sig
    $ui.WHours.Children.Clear()
    $cells = New-Object System.Collections.ArrayList
    [void]$cells.Add(@{ h = 'Сейчас'; t = $d.t; code = $d.code; day = $d.isDay; pop = $d.pop; now = $true })
    foreach ($hr in @($d.hours)) { [void]$cells.Add(@{ h = [string]$hr.lbl; t = $hr.t; code = $hr.code; day = $hr.day; pop = $hr.pop; now = $false }) }
    foreach ($hr in $cells) {
      $bd = New-Object System.Windows.Controls.Border
      $bd.Width = 52
      $bd.CornerRadius = New-Object System.Windows.CornerRadius(12)
      $bd.Padding = New-Object System.Windows.Thickness(0, 5, 0, 4)
      $bd.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
      $bd.Background = if ($hr.now) { [Windows.Media.BrushConverter]::new().ConvertFromString('#26FFFFFF') } else { [Windows.Media.BrushConverter]::new().ConvertFromString((Get-TempBg $hr.t)) }
      $sp = New-Object System.Windows.Controls.StackPanel
      $t1 = New-Object System.Windows.Controls.TextBlock
      $t1.Text = [string]$hr.h
      $t1.FontSize = 10.5
      $t1.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString($(if ($hr.h.Length -le 3 -and -not $hr.now) { '#FFD479' } else { '#9a9aa4' }))
      $t1.HorizontalAlignment = 'Center'
      $t2 = New-ArtImg (Get-WxArtName $hr.code $hr.day) 30
      $t2.HorizontalAlignment = 'Center'
      $t3 = New-Object System.Windows.Controls.TextBlock
      $t3.Text = (Fmt-T $hr.t)
      $t3.FontSize = 13.5
      $t3.FontWeight = [System.Windows.FontWeights]::SemiBold
      $t3.Foreground = [Windows.Media.Brushes]::White
      $t3.HorizontalAlignment = 'Center'
      $t4 = New-Object System.Windows.Controls.TextBlock
      $t4.Text = if ($hr.pop -ge 10) { [string][int]$hr.pop + '%' } else { ' ' }
      $t4.FontSize = 10
      $t4.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#7CB8FF')
      $t4.HorizontalAlignment = 'Center'
      [void]$sp.Children.Add($t1)
      [void]$sp.Children.Add($t2)
      [void]$sp.Children.Add($t3)
      [void]$sp.Children.Add($t4)
      $bd.Child = $sp
      [void]$ui.WHours.Children.Add($bd)
    }
  }
  # неделя
  $ui.WDays.Children.Clear()
  $wmin = 100.0
  $wmax = -100.0
  foreach ($x in @($d.days)) { if ($x.tmin -lt $wmin) { $wmin = $x.tmin }; if ($x.tmax -gt $wmax) { $wmax = $x.tmax } }
  $wspan = [math]::Max(1.0, $wmax - $wmin)
  $n = 0
  foreach ($x in @($d.days)) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = 25
    foreach ($w in @(66, 26, 36, 38, 108, 40)) {
      $cd = New-Object System.Windows.Controls.ColumnDefinition
      $cd.Width = New-Object System.Windows.GridLength($w)
      [void]$g.ColumnDefinitions.Add($cd)
    }
    $nm = if ($n -eq 0) { 'Сегодня' } elseif ($n -eq 1) { 'Завтра' } else { [string]$script:wxDays[[int]$x.d.DayOfWeek] + ' ' + $x.d.Day }
    $c0 = New-Object System.Windows.Controls.TextBlock
    $c0.Text = $nm
    $c0.FontSize = 12
    $c0.Foreground = if ($n -eq 0) { [Windows.Media.Brushes]::White } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#C9C9D1') }
    $c0.VerticalAlignment = 'Center'
    $c1 = New-ArtImg (Get-WxArtName $x.code $true) 23
    $c1.HorizontalAlignment = 'Left'
    $c1.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($c1, 1)
    $c2 = New-Object System.Windows.Controls.TextBlock
    $c2.Text = if ($x.pop -ge 10) { [string][int]$x.pop + '%' } else { '' }
    $c2.FontSize = 10.5
    $c2.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#7CB8FF')
    $c2.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($c2, 2)
    $c3 = New-Object System.Windows.Controls.TextBlock
    $c3.Text = (Fmt-Deg $x.tmin)
    $c3.FontSize = 12
    $c3.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
    $c3.HorizontalAlignment = 'Right'
    $c3.VerticalAlignment = 'Center'
    $c3.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
    [System.Windows.Controls.Grid]::SetColumn($c3, 3)
    $trk = New-Object System.Windows.Controls.Grid
    $trk.VerticalAlignment = 'Center'
    $bg = New-Object System.Windows.Controls.Border
    $bg.Height = 5
    $bg.CornerRadius = New-Object System.Windows.CornerRadius(2.5)
    $bg.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#26FFFFFF')
    $fl = New-Object System.Windows.Controls.Border
    $fl.Height = 5
    $fl.CornerRadius = New-Object System.Windows.CornerRadius(2.5)
    $fl.HorizontalAlignment = 'Left'
    $left = [math]::Round(($x.tmin - $wmin) / $wspan * 108.0)
    $wd = [math]::Max(8.0, [math]::Round(($x.tmax - $x.tmin) / $wspan * 108.0))
    if ($left + $wd -gt 108) { $left = 108 - $wd }
    $fl.Margin = New-Object System.Windows.Thickness($left, 0, 0, 0)
    $fl.Width = $wd
    $fl.Background = New-Object System.Windows.Media.LinearGradientBrush([System.Windows.Media.Color]::FromRgb(90, 169, 255), [System.Windows.Media.Color]::FromRgb(255, 169, 77), 0)
    [void]$trk.Children.Add($bg)
    [void]$trk.Children.Add($fl)
    [System.Windows.Controls.Grid]::SetColumn($trk, 4)
    $c5 = New-Object System.Windows.Controls.TextBlock
    $c5.Text = (Fmt-Deg $x.tmax)
    $c5.FontSize = 12
    $c5.FontWeight = [System.Windows.FontWeights]::SemiBold
    $c5.Foreground = [Windows.Media.Brushes]::White
    $c5.VerticalAlignment = 'Center'
    $c5.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
    [System.Windows.Controls.Grid]::SetColumn($c5, 5)
    foreach ($el in @($c0, $c1, $c2, $c3, $trk, $c5)) { [void]$g.Children.Add($el) }
    $rb = New-Object System.Windows.Controls.Border
    $rb.CornerRadius = New-Object System.Windows.CornerRadius(9)
    $rb.Padding = New-Object System.Windows.Thickness(8, 0, 4, 0)
    $rb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 1)
    if ($n -eq 0) { $rb.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1AFFFFFF') }
    $rb.Child = $g
    [void]$ui.WDays.Children.Add($rb)
    $n++
  }
  $script:tabTint['Weather'] = Get-WxTint ([int]$d.code)
  if ([string]$script:tab -eq 'Weather') { Apply-TabTint 'Weather' }
  Fx-Start
}


# ---------- выбор города ----------
$script:wxSearchTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:wxSearchTimer.Interval = [TimeSpan]::FromMilliseconds(450)
function Add-WxRow([string]$title, [string]$sub, [string]$tag, [string]$kind, [bool]$active, [bool]$canDel) {
  $bs = $window.FindResource('B')
  $g = New-Object System.Windows.Controls.Grid
  $g.Margin = New-Object System.Windows.Thickness(0, 0, 0, 3)
  $c0 = New-Object System.Windows.Controls.ColumnDefinition
  $c1 = New-Object System.Windows.Controls.ColumnDefinition
  $c1.Width = [System.Windows.GridLength]::Auto
  [void]$g.ColumnDefinitions.Add($c0)
  [void]$g.ColumnDefinitions.Add($c1)
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $bs
  $b.HorizontalContentAlignment = 'Stretch'
  $b.Padding = New-Object System.Windows.Thickness(12, 5, 12, 5)
  $b.Background = if ($active) { $script:ringBrush } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23') }
  $sp = New-Object System.Windows.Controls.StackPanel
  $t1 = New-Object System.Windows.Controls.TextBlock
  $t1.Text = $title
  $t1.FontSize = 13
  $t1.FontWeight = [System.Windows.FontWeights]::SemiBold
  $t1.Foreground = if ($active) { [Windows.Media.Brushes]::Black } else { [Windows.Media.Brushes]::White }
  $t1.TextTrimming = 'CharacterEllipsis'
  [void]$sp.Children.Add($t1)
  if ($sub) {
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = $sub
    $t2.FontSize = 10.5
    $t2.Foreground = if ($active) { [Windows.Media.BrushConverter]::new().ConvertFromString('#33384D') } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93') }
    $t2.TextTrimming = 'CharacterEllipsis'
    [void]$sp.Children.Add($t2)
  }
  $b.Content = $sp
  $b.Tag = $tag
  $b.Uid = $kind
  $b.Add_Click($script:onWxRow)
  [void]$g.Children.Add($b)
  if ($canDel) {
    $x = New-Object System.Windows.Controls.Button
    $x.Style = $bs
    $x.Content = [string][char]0x2715
    $x.FontSize = 12
    $x.Padding = New-Object System.Windows.Thickness(11, 4, 11, 4)
    $x.Margin = New-Object System.Windows.Thickness(3, 0, 0, 0)
    $x.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#14FFFFFF')
    $x.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
    $x.Tag = $tag
    $x.Uid = 'del'
    $x.Add_Click($script:onWxRow)
    [System.Windows.Controls.Grid]::SetColumn($x, 1)
    [void]$g.Children.Add($x)
  }
  [void]$ui.WPickList.Children.Add($g)
}
function Add-WxNote([string]$text) {
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = $text
  $t.FontSize = 12
  $t.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#6f6f78')
  $t.HorizontalAlignment = 'Center'
  $t.Margin = New-Object System.Windows.Thickness(0, 14, 0, 0)
  [void]$ui.WPickList.Children.Add($t)
}
function Render-WxPick {
  $ui.WPickList.Children.Clear()
  $q = ([string]$ui.WSBox.Text).Trim()
  if ($q.Length -lt 2) {
    Add-WxRow 'Определять автоматически' 'по IP-адресу' 'auto' 'auto' ($script:wxActive -lt 0) $false
    for ($i = 0; $i -lt $script:wxCities.Count; $i++) {
      $c = $script:wxCities[$i]
      $sub = (@([string]$c.a, [string]$c.c) | Where-Object { $_ }) -join ', '
      Add-WxRow ([string]$c.n) $sub ([string]$i) 'saved' ($i -eq $script:wxActive) $true
    }
    return
  }
  if ($script:wxState -eq 'loading') { Add-WxNote 'Ищу...'; return }
  if ($script:wxState -eq 'error') { Add-WxNote 'Нет сети или сервис не отвечает'; return }
  $rs = @($script:wxResults)
  if ($rs.Count -eq 0) { Add-WxNote 'Ничего не найдено'; return }
  for ($i = 0; $i -lt $rs.Count; $i++) {
    $r = $rs[$i]
    $sub = (@([string]$r.admin1, [string]$r.country) | Where-Object { $_ }) -join ', '
    Add-WxRow ([string]$r.name) $sub ([string]$i) 'res' $false $false
  }
}
function Show-WxPick {
  $ui.WSBox.Text = ''
  $script:wxState = 'idle'
  $script:wxResults = @()
  Render-WxPick
  $ui.WPick.Visibility = 'Visible'
  $null = $ui.WSBox.Focus()
}
function Close-WxPick {
  $script:wxSearchTimer.Stop()
  $ui.WPick.Visibility = 'Collapsed'
}
function Wx-Choose([int]$idx) {
  $script:wxActive = $idx
  $c = $script:wxCities[$idx]
  $cfg.city = [string]$c.n
  $script:wxLegacyDone = [string]$c.n
  Save-Wx
  $saveTimer.Stop()
  $saveTimer.Start()
  Close-WxPick
  $ui.WCity.Text = [string]$c.n
  $ui.WDesc.Text = 'Загрузка...'
  StartWeather -Force
}
$script:onWxRow = {
  param($s, $e)
  try {
    $kind = [string]$s.Uid
    if ($kind -eq 'auto') {
      $script:wxActive = -1
      $cfg.city = ''
      $script:wxLegacyDone = ''
      Save-Wx
      $saveTimer.Stop()
      $saveTimer.Start()
      Close-WxPick
      $ui.WCity.Text = 'Определяю...'
      $ui.WDesc.Text = 'Загрузка...'
      StartWeather -Force
    } elseif ($kind -eq 'saved') {
      Wx-Choose ([int]$s.Tag)
    } elseif ($kind -eq 'res') {
      $r = @($script:wxResults)[[int]$s.Tag]
      $ad = if ($r.admin1) { [string]$r.admin1 } else { '' }
      $idx = Add-WxCity ([string]$r.name) $ad ([string]$r.country) ([double]$r.latitude) ([double]$r.longitude)
      Wx-Choose $idx
    } elseif ($kind -eq 'del') {
      $i = [int]$s.Tag
      if ($i -ge 0 -and $i -lt $script:wxCities.Count) {
        $script:wxCities.RemoveAt($i)
        if ($script:wxActive -eq $i) { $script:wxActive = -1; $cfg.city = ''; $script:wxLegacyDone = '' } elseif ($script:wxActive -gt $i) { $script:wxActive-- }
        Save-Wx
        $saveTimer.Stop()
        $saveTimer.Start()
        Render-WxPick
        if ($script:wxActive -lt 0) { StartWeather -Force }
      }
    }
  } catch { Log ('wx row: ' + $_.Exception.Message) }
}
function Wx-OnSearch($j, $err, $ctx) {
  if ([string]$ctx.q -ne ([string]$ui.WSBox.Text).Trim()) { return }
  if ($err) { $script:wxState = 'error'; $script:wxResults = @() } else {
    $script:wxState = 'done'
    $script:wxResults = if ($j -and $j.results) { @($j.results) } else { @() }
  }
  Render-WxPick
}
$script:wxSearchTimer.Add_Tick({
  $script:wxSearchTimer.Stop()
  $q = ([string]$ui.WSBox.Text).Trim()
  if ($q.Length -lt 2) { return }
  $script:wxState = 'loading'
  Http-Get ('https://geocoding-api.open-meteo.com/v1/search?count=8&language=ru&format=json&name=' + [uri]::EscapeDataString($q)) 'wx_search' @{ q = $q }
})
$ui.WSBox.Add_TextChanged({
  $raw = [string]$ui.WSBox.Text
  $ui.WSHint.Visibility = if ($raw.Length -eq 0) { 'Visible' } else { 'Collapsed' }
  $script:wxSearchTimer.Stop()
  if ($raw.Trim().Length -lt 2) { $script:wxState = 'idle'; Render-WxPick } else { $script:wxState = 'loading'; Render-WxPick; $script:wxSearchTimer.Start() }
})
$ui.WCityBtn.Add_Click({ Show-WxPick })
$ui.WPickClose.Add_Click({ Close-WxPick })
Load-Wx
$weatherRefresh.Add_Tick({ StartWeather })
$weatherRefresh.Start()

# ---------- таймер ----------
$script:tTotal = 25 * 60
$script:tSecs = 25 * 60
$script:tRun = $false
$script:ringBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb(154, 166, 255))
$script:breakBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb(52, 211, 153))
$script:pomo = $false
$script:pomoPhase = 'work'
$script:pomoCount = 0

function ShowTimer {
  $ui.TimerText.Text = Fmt $script:tSecs
  try {
    $frac = if ($script:tTotal -gt 0) { [double]$script:tSecs / [double]$script:tTotal } else { 0.0 }
    $len = [math]::Max(0.001, $frac * [math]::PI * 126.0 / 8.0)
    $dc = New-Object System.Windows.Media.DoubleCollection
    $dc.Add($len)
    $dc.Add(100.0)
    $ui.TRing.StrokeDashArray = $dc
    $ui.TRing.Stroke = if ($script:pomo -and $script:pomoPhase -ne 'work') { $script:breakBrush } else { $script:ringBrush }
  } catch { }
  $ui.PomoLbl.Text = if (-not $script:pomo) { if ($script:tRun) { '' } else { 'нажми на время' } } elseif ($script:pomoPhase -eq 'work') { 'Работа  ' + (($script:pomoCount % 4) + 1) + '/4' } elseif ($script:pomoPhase -eq 'long') { 'Длинный отдых' } else { 'Отдых' }
  $ui.PomoBtn.Foreground = if ($script:pomo) { [Windows.Media.Brushes]::White } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93') }
  $ui.PomoTxt.Text = if ($script:pomo) { 'Фокус: вкл' } else { 'Фокус' }
  $ui.TStart.Content = if ($script:tRun) { 'Пауза' } else { 'Старт' }
  RefreshClock
}

# режим «Фокус»: работа 25, отдых 5, каждый 4-й отдых 15; следующий этап запускается сам
function Pomo-Next {
  $msg = ''
  if ($script:pomoPhase -eq 'work') {
    $script:pomoCount++
    if (($script:pomoCount % 4) -eq 0) { $script:pomoPhase = 'long'; $sec = 15 * 60; $msg = 'Длинный отдых 15 минут' } else { $script:pomoPhase = 'break'; $sec = 5 * 60; $msg = 'Отдых 5 минут' }
  } else {
    $script:pomoPhase = 'work'; $sec = 25 * 60; $msg = 'Время работать: 25 минут'
  }
  $script:tTotal = $sec
  $script:tSecs = $sec
  $script:tRun = $true
  $timerTick.Start()
  Show-Toast ([char]::ConvertFromUtf32(0x1F345)) 'Фокус' $msg $null 5000 (-1.0) $(if ($script:pomoPhase -eq 'work') { 'info' } else { 'ok' })
}

$timerTick = New-Object System.Windows.Threading.DispatcherTimer
$timerTick.Interval = [TimeSpan]::FromSeconds(1)
$timerTick.Add_Tick({
  $script:tSecs--
  if ($script:tSecs -le 0) {
    $timerTick.Stop()
    $script:tRun = $false
    $script:tSecs = $script:tTotal
    try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
    if ($script:pomo) {
      Pomo-Next
    } else {
      $script:alert = $true
      $ui.Clock.Text = 'Время вышло'
      $ui.Clock.Foreground = [Windows.Media.Brushes]::Orange
      Show-Toast ([char]::ConvertFromUtf32(0x23F0)) 'Таймер' 'Время вышло' $null 4000 (-1.0) 'alarm'
    }
  }
  ShowTimer
})

# ---------- вкладки таймера: Таймер, Секундомер, Будильник, Мир ----------
$script:tmrPage = 'tmr'
$script:tmrPages = @{ tmr = $ui.TmrPage; sw = $ui.StopPage; al = $ui.AlmPage; wl = $ui.WldPage }
$script:tmrBtns = @{ tmr = $ui.TTabTmr; sw = $ui.TTabSw; al = $ui.TTabAl; wl = $ui.TTabWl }
$script:tmrDim = [Windows.Media.BrushConverter]::new().ConvertFromString('#9A9AA5')

function Show-TmrPage($k) {
  if (-not $k) { $k = $script:tmrPage }
  $script:tmrPage = [string]$k
  $ac = if ($script:accColor) { $script:accColor } else { [System.Windows.Media.Color]::FromRgb(154, 166, 255) }
  foreach ($n in @($script:tmrPages.Keys)) {
    $on = ($n -eq $k)
    $script:tmrPages[$n].Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    $b = $script:tmrBtns[$n]
    $b.Background = if ($on) { New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(70, $ac.R, $ac.G, $ac.B)) } else { [Windows.Media.Brushes]::Transparent }
    $b.Foreground = if ($on) { [Windows.Media.Brushes]::White } else { $script:tmrDim }
  }
  if ($k -eq 'sw') { Update-Sw } elseif ($k -eq 'al') { Render-Alarms } elseif ($k -eq 'wl') { Render-World }
}
$script:onTmrTab = { param($s, $e) Show-TmrPage ([string]$s.Tag) }
foreach ($kk in @('tmr', 'sw', 'al', 'wl')) {
  $script:tmrBtns[$kk].Tag = $kk
  $script:tmrBtns[$kk].Add_Click($script:onTmrTab)
}

# --- секундомер ---
$script:sw = New-Object System.Diagnostics.Stopwatch
$script:swLast = [TimeSpan]::Zero
$script:swLapN = 0
function Fmt-Sw([TimeSpan]$t) {
  if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
  return ('{0:00}:{1:00}.{2:00}' -f $t.Minutes, $t.Seconds, [int][math]::Floor($t.Milliseconds / 10))
}
function Update-Sw {
  $el = $script:sw.Elapsed
  $ui.SwText.Text = Fmt-Sw $el
  $ui.SwLapCur.Text = if ($script:swLapN -gt 0) { 'Круг ' + ($script:swLapN + 1) + ': ' + (Fmt-Sw ($el - $script:swLast)) } else { '' }
  $ui.SwStart.Content = if ($script:sw.IsRunning) { 'Пауза' } elseif ($el.TotalMilliseconds -gt 0) { 'Дальше' } else { 'Старт' }
}
$swTimer = New-Object System.Windows.Threading.DispatcherTimer
$swTimer.Interval = [TimeSpan]::FromMilliseconds(50)
$swTimer.Add_Tick({
  if ($script:expanded) {
    if ([string]$script:tab -eq 'Timer' -and $script:tmrPage -eq 'sw') { Update-Sw }
  } else { Update-RunTxt }
})
$ui.SwStart.Add_Click({
  if ($script:sw.IsRunning) { $script:sw.Stop(); $swTimer.Stop() } else { $script:sw.Start(); $swTimer.Start() }
  Update-Sw
  Update-RunTxt
})
$ui.SwLap.Add_Click({
  if (-not $script:sw.IsRunning) { return }
  $el = $script:sw.Elapsed
  $lap = $el - $script:swLast
  $script:swLast = $el
  $script:swLapN++
  $g = New-Object System.Windows.Controls.Grid
  $g.Margin = New-Object System.Windows.Thickness(0, 0, 0, 3)
  foreach ($w in @(26, 0, 0)) {
    $cd = New-Object System.Windows.Controls.ColumnDefinition
    if ($w -gt 0) { $cd.Width = New-Object System.Windows.GridLength($w) } else { $cd.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star) }
    [void]$g.ColumnDefinitions.Add($cd)
  }
  $t0 = New-Object System.Windows.Controls.TextBlock
  $t0.Text = [string]$script:swLapN
  $t0.FontSize = 11
  $t0.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
  $t1 = New-Object System.Windows.Controls.TextBlock
  $t1.Text = Fmt-Sw $lap
  $t1.FontSize = 12
  $t1.Foreground = [Windows.Media.Brushes]::White
  [System.Windows.Controls.Grid]::SetColumn($t1, 1)
  $t2 = New-Object System.Windows.Controls.TextBlock
  $t2.Text = Fmt-Sw $el
  $t2.FontSize = 10.5
  $t2.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
  $t2.HorizontalAlignment = 'Right'
  $t2.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($t2, 2)
  [void]$g.Children.Add($t0)
  [void]$g.Children.Add($t1)
  [void]$g.Children.Add($t2)
  $ui.SwLaps.Children.Insert(0, $g)
  if ($ui.SwLaps.Children.Count -gt 60) { $ui.SwLaps.Children.RemoveAt(60) }
  $ui.SwHint.Visibility = 'Collapsed'
  Update-Sw
})
$ui.SwReset.Add_Click({
  $script:sw.Reset()
  $swTimer.Stop()
  $script:swLast = [TimeSpan]::Zero
  $script:swLapN = 0
  $ui.SwLaps.Children.Clear()
  $ui.SwHint.Visibility = 'Visible'
  Update-Sw
  Update-RunTxt
})

# --- будильник ---
$script:alarmsFile = Join-Path $dataDir 'alarms.json'
$script:alarms = New-Object System.Collections.ArrayList
$script:alHour = 7
$script:alMin = 30
$script:alDays = '0000000'
$script:dayNames = @('Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс')
function Save-Alarms {
  try { [IO.File]::WriteAllText($script:alarmsFile, (ConvertTo-Json -InputObject @($script:alarms) -Compress), (New-Object Text.UTF8Encoding($false))) } catch { Log ('alarms save: ' + $_.Exception.Message) }
}
function Load-Alarms {
  $script:alarms.Clear()
  try {
    if (Test-Path $script:alarmsFile) {
      $j = Get-Content $script:alarmsFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($x in @($j)) {
        if ([string]$x.t -notmatch '^\d{2}:\d{2}$') { continue }
        $mask = '0000000'
        if ($x.d -and ([string]$x.d) -match '^[01]{7}$') { $mask = [string]$x.d } elseif ($x.rep) { $mask = '1111111' }
        [void]$script:alarms.Add(@{ t = [string]$x.t; on = [bool]$x.on; d = $mask; last = [string]$x.last })
      }
    }
  } catch { Log ('alarms load: ' + $_.Exception.Message) }
}
function Fmt-DayMask([string]$m) {
  if ($m -eq '0000000') { return 'Один раз' }
  if ($m -eq '1111111') { return 'Каждый день' }
  if ($m -eq '1111100') { return 'Будни' }
  if ($m -eq '0000011') { return 'Выходные' }
  $p = New-Object System.Collections.ArrayList
  for ($i = 0; $i -lt 7; $i++) { if ($m.Substring($i, 1) -eq '1') { [void]$p.Add($script:dayNames[$i]) } }
  return ($p -join ' ')
}
function Get-AlarmNextText {
  if ($script:alarms.Count -eq 0) { return '' }
  $now = Get-Date
  $best = $null
  foreach ($a in $script:alarms) {
    if (-not $a.on) { continue }
    $p = ([string]$a.t).Split(':')
    $m = [string]$a.d
    for ($k = 0; $k -lt 8; $k++) {
      $d = $now.Date.AddDays($k).AddHours([int]$p[0]).AddMinutes([int]$p[1])
      if ($d -le $now) { continue }
      $idx = ([int]$d.DayOfWeek + 6) % 7
      if ($m -eq '0000000' -or $m.Substring($idx, 1) -eq '1') {
        if ($null -eq $best -or $d -lt $best) { $best = $d }
        break
      }
    }
  }
  if ($null -eq $best) { return 'Все будильники выключены' }
  $diff = $best - $now
  $txt = if ($diff.Days -gt 0) { $diff.Days.ToString() + ' д ' + $diff.Hours.ToString() + ' ч' } elseif ($diff.Hours -gt 0) { $diff.Hours.ToString() + ' ч ' + $diff.Minutes.ToString() + ' мин' } else { [math]::Max(1, $diff.Minutes).ToString() + ' мин' }
  return 'Ближайший через ' + $txt
}
$script:onAlBtn = {
  param($s, $e)
  try {
    $i = [int]$s.Tag
    if ($i -lt 0 -or $i -ge $script:alarms.Count) { return }
    $a = $script:alarms[$i]
    switch ([string]$s.Uid) {
      'on' { $a.on = -not [bool]$a.on; $a.last = 'x' }
      'del' { $script:alarms.RemoveAt($i) }
    }
    Save-Alarms
    Render-Alarms
  } catch { Log ('alarm btn: ' + $_.Exception.Message) }
}
function Render-Alarms {
  $ui.AlList.Children.Clear()
  $ui.AlEmpty.Visibility = if ($script:alarms.Count -eq 0) { 'Visible' } else { 'Collapsed' }
  $bs = $window.FindResource('B')
  for ($i = 0; $i -lt $script:alarms.Count; $i++) {
    $a = $script:alarms[$i]
    $row = New-Object System.Windows.Controls.Border
    $row.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23')
    $row.CornerRadius = New-Object System.Windows.CornerRadius(12)
    $row.Padding = New-Object System.Windows.Thickness(12, 4, 6, 4)
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    $g = New-Object System.Windows.Controls.Grid
    foreach ($w in @(0, 1, 1)) {
      $cd = New-Object System.Windows.Controls.ColumnDefinition
      if ($w -eq 0) { $cd.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star) } else { $cd.Width = [System.Windows.GridLength]::Auto }
      [void]$g.ColumnDefinitions.Add($cd)
    }
    $l = New-Object System.Windows.Controls.StackPanel
    $l.VerticalAlignment = 'Center'
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = [string]$a.t
    $tb.FontSize = 24
    $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
    $tb.Foreground = if ($a.on) { [Windows.Media.Brushes]::White } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#5A5A66') }
    $sb = New-Object System.Windows.Controls.TextBlock
    $sb.Text = Fmt-DayMask ([string]$a.d)
    $sb.FontSize = 10.5
    $sb.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
    [void]$l.Children.Add($tb)
    [void]$l.Children.Add($sb)
    [void]$g.Children.Add($l)
    $defs = @(
      @('on', $(if ($a.on) { 'Вкл' } else { 'Выкл' }), 1, $(if ($a.on) { '#2234D399' } else { '#14FFFFFF' }), $(if ($a.on) { '#34D399' } else { '#8b8b93' })),
      @('del', [string][char]0x2715, 2, 'Transparent', '#8b8b93')
    )
    foreach ($d in $defs) {
      $b = New-Object System.Windows.Controls.Button
      $b.Style = $bs
      $b.Content = [string]$d[1]
      $b.FontSize = 11
      $b.Padding = New-Object System.Windows.Thickness(10, 4, 10, 4)
      $b.Margin = New-Object System.Windows.Thickness(3, 0, 0, 0)
      $b.VerticalAlignment = 'Center'
      $b.Background = [Windows.Media.BrushConverter]::new().ConvertFromString([string]$d[3])
      $b.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString([string]$d[4])
      $b.Uid = [string]$d[0]
      $b.Tag = $i
      $b.Add_Click($script:onAlBtn)
      [System.Windows.Controls.Grid]::SetColumn($b, [int]$d[2])
      [void]$g.Children.Add($b)
    }
    $row.Child = $g
    [void]$ui.AlList.Children.Add($row)
  }
  $ui.AlNext.Text = Get-AlarmNextText
}
function Set-AlTime {
  $ui.AlH.Text = '{0:00}' -f $script:alHour
  $ui.AlM.Text = '{0:00}' -f $script:alMin
}
$ui.AlHUp.Add_Click({ $script:alHour = ($script:alHour + 1) % 24; Set-AlTime })
$ui.AlHDn.Add_Click({ $script:alHour = ($script:alHour + 23) % 24; Set-AlTime })
$ui.AlMUp.Add_Click({ $script:alMin = ($script:alMin + 5) % 60; Set-AlTime })
$ui.AlMDn.Add_Click({ $script:alMin = ($script:alMin + 55) % 60; Set-AlTime })
$ui.AlHCol.Add_MouseWheel({
  param($s, $e)
  $script:alHour = ($script:alHour + $(if ($e.Delta -gt 0) { 1 } else { 23 })) % 24
  Set-AlTime
  $e.Handled = $true
})
$ui.AlMCol.Add_MouseWheel({
  param($s, $e)
  $script:alMin = ($script:alMin + $(if ($e.Delta -gt 0) { 1 } else { 59 })) % 60
  Set-AlTime
  $e.Handled = $true
})
$script:onAlDay = {
  param($s, $e)
  $c = ([string]$script:alDays).ToCharArray()
  $i = [int]$s.Tag
  $c[$i] = if ($c[$i] -eq '1') { '0' } else { '1' }
  $script:alDays = -join $c
  Render-AlDays
}
function Render-AlDays {
  $ui.AlDays.Children.Clear()
  $bs = $window.FindResource('B')
  for ($i = 0; $i -lt 7; $i++) {
    $on = ($script:alDays.Substring($i, 1) -eq '1')
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $bs
    $b.Content = [string]$script:dayNames[$i]
    $b.FontSize = 10.5
    $b.Width = 29
    $b.Height = 25
    $b.Padding = New-Object System.Windows.Thickness(0)
    $b.Margin = New-Object System.Windows.Thickness(0, 0, 2, 0)
    $b.Background = if ($on) { $script:ringBrush } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23') }
    $b.Foreground = if ($on) { [Windows.Media.Brushes]::Black } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#9A9AA5') }
    $b.Tag = $i
    $b.Add_Click($script:onAlDay)
    [void]$ui.AlDays.Children.Add($b)
  }
}
$ui.AlAdd.Add_Click({
  try {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $t = '{0:00}:{1:00}' -f $script:alHour, $script:alMin
    $found = $false
    foreach ($a in $script:alarms) {
      if ([string]$a.t -eq $t) { $a.on = $true; $a.d = [string]$script:alDays; $a.last = 'x'; $found = $true }
    }
    if (-not $found) {
      $nowI = Get-Date
      $lastK = if ($t -eq $nowI.ToString('HH:mm', $inv)) { $nowI.ToString('yyyyMMdd', $inv) + $t } else { '' }
      [void]$script:alarms.Add(@{ t = $t; on = $true; d = [string]$script:alDays; last = $lastK })
      $sorted = @($script:alarms | Sort-Object { [string]$_.t })
      $script:alarms.Clear()
      foreach ($a in $sorted) { [void]$script:alarms.Add($a) }
    }
    Save-Alarms
    Render-Alarms
  } catch { Log ('alarm add: ' + $_.Exception.Message) }
})
Set-AlTime
Render-AlDays
$script:alarmBeepN = 0
$alarmBeep = New-Object System.Windows.Threading.DispatcherTimer
$alarmBeep.Interval = [TimeSpan]::FromMilliseconds(900)
$alarmBeep.Add_Tick({
  try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
  $script:alarmBeepN--
  if ($script:alarmBeepN -le 0) { $alarmBeep.Stop() }
})
$alarmTimer = New-Object System.Windows.Threading.DispatcherTimer
$alarmTimer.Interval = [TimeSpan]::FromSeconds(15)
$alarmTimer.Add_Tick({
  try {
    if ($script:alarms.Count -eq 0) { return }
    $now = Get-Date
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $hm = $now.ToString('HH:mm', $inv)
    $key = $now.ToString('yyyyMMdd', $inv) + $hm
    $fired = ''
    $widx = ([int]$now.DayOfWeek + 6) % 7
    foreach ($a in $script:alarms) {
      if ($a.on -and [string]$a.t -eq $hm -and [string]$a.last -ne $key) {
        $dm = [string]$a.d
        if ($dm -eq '0000000' -or $dm.Substring($widx, 1) -eq '1') {
          $a.last = $key
          if ($dm -eq '0000000') { $a.on = $false }
          $fired = $hm
        }
      }
    }
    if ($fired) {
      Save-Alarms
      $script:alarmBeepN = 5
      $alarmBeep.Start()
      if ($script:expanded) { SetExpanded $false }
      $oldT = $cfg.toasts
      $cfg.toasts = $true
      try { Show-Toast ([char]::ConvertFromUtf32(0x23F0)) 'Будильник' $fired $null 9000 (-1.0) 'alarm' } finally { $cfg.toasts = $oldT }
      if ($script:tmrPage -eq 'al' -and [string]$script:tab -eq 'Timer') { Render-Alarms }
    }
  } catch { Log ('alarm tick: ' + $_.Exception.Message) }
})

# --- мировое время ---
$script:worldFile = Join-Path $dataDir 'world.json'
$script:worldCat = @(
  @('msk', 'Москва', 'Russian Standard Time', 'ru'),
  @('spb', 'Санкт-Петербург', 'Russian Standard Time', 'ru'),
  @('kzn', 'Казань', 'Russian Standard Time', 'ru'),
  @('sch', 'Сочи', 'Russian Standard Time', 'ru'),
  @('kgd', 'Калининград', 'Kaliningrad Standard Time', 'ru'),
  @('sam', 'Самара', 'Russia Time Zone 3', 'ru'),
  @('ekb', 'Екатеринбург', 'Ekaterinburg Standard Time', 'ru'),
  @('ufa', 'Уфа', 'Ekaterinburg Standard Time', 'ru'),
  @('tum', 'Тюмень', 'Ekaterinburg Standard Time', 'ru'),
  @('oms', 'Омск', 'Omsk Standard Time', 'ru'),
  @('nsk', 'Новосибирск', 'N. Central Asia Standard Time', 'ru'),
  @('brl', 'Барнаул', 'Altai Standard Time', 'ru'),
  @('tsk', 'Томск', 'Tomsk Standard Time', 'ru'),
  @('krs', 'Красноярск', 'North Asia Standard Time', 'ru'),
  @('irk', 'Иркутск', 'North Asia East Standard Time', 'ru'),
  @('chi2', 'Чита', 'Transbaikal Standard Time', 'ru'),
  @('yak', 'Якутск', 'Yakutsk Standard Time', 'ru'),
  @('vvo', 'Владивосток', 'Vladivostok Standard Time', 'ru'),
  @('khv', 'Хабаровск', 'Vladivostok Standard Time', 'ru'),
  @('skh', 'Сахалин', 'Sakhalin Standard Time', 'ru'),
  @('mag', 'Магадан', 'Magadan Standard Time', 'ru'),
  @('kam', 'Камчатка', 'Russia Time Zone 11', 'ru'),
  @('kiv', 'Киев', 'FLE Standard Time', 'cis'),
  @('mns', 'Минск', 'Belarus Standard Time', 'cis'),
  @('alm', 'Алматы', 'Central Asia Standard Time', 'cis'),
  @('ast', 'Астана', 'Central Asia Standard Time', 'cis'),
  @('bsk', 'Бишкек', 'Central Asia Standard Time', 'cis'),
  @('tas', 'Ташкент', 'West Asia Standard Time', 'cis'),
  @('dsh', 'Душанбе', 'West Asia Standard Time', 'cis'),
  @('ash', 'Ашхабад', 'West Asia Standard Time', 'cis'),
  @('bak', 'Баку', 'Azerbaijan Standard Time', 'cis'),
  @('evn', 'Ереван', 'Caucasus Standard Time', 'cis'),
  @('tbs', 'Тбилиси', 'Georgian Standard Time', 'cis'),
  @('kis', 'Кишинёв', 'E. Europe Standard Time', 'cis'),
  @('lon', 'Лондон', 'GMT Standard Time', 'eu'),
  @('dub', 'Дублин', 'GMT Standard Time', 'eu'),
  @('lis', 'Лиссабон', 'GMT Standard Time', 'eu'),
  @('rey', 'Рейкьявик', 'Greenwich Standard Time', 'eu'),
  @('par', 'Париж', 'Romance Standard Time', 'eu'),
  @('mad', 'Мадрид', 'Romance Standard Time', 'eu'),
  @('bru', 'Брюссель', 'Romance Standard Time', 'eu'),
  @('cop', 'Копенгаген', 'Romance Standard Time', 'eu'),
  @('ber', 'Берлин', 'W. Europe Standard Time', 'eu'),
  @('rom', 'Рим', 'W. Europe Standard Time', 'eu'),
  @('ams', 'Амстердам', 'W. Europe Standard Time', 'eu'),
  @('vie', 'Вена', 'W. Europe Standard Time', 'eu'),
  @('sto', 'Стокгольм', 'W. Europe Standard Time', 'eu'),
  @('osl', 'Осло', 'W. Europe Standard Time', 'eu'),
  @('zur', 'Цюрих', 'W. Europe Standard Time', 'eu'),
  @('war', 'Варшава', 'Central European Standard Time', 'eu'),
  @('pra', 'Прага', 'Central Europe Standard Time', 'eu'),
  @('bud', 'Будапешт', 'Central Europe Standard Time', 'eu'),
  @('bel', 'Белград', 'Central Europe Standard Time', 'eu'),
  @('hel', 'Хельсинки', 'FLE Standard Time', 'eu'),
  @('rig', 'Рига', 'FLE Standard Time', 'eu'),
  @('vil', 'Вильнюс', 'FLE Standard Time', 'eu'),
  @('tal', 'Таллин', 'FLE Standard Time', 'eu'),
  @('ath', 'Афины', 'GTB Standard Time', 'eu'),
  @('buc', 'Бухарест', 'GTB Standard Time', 'eu'),
  @('ist', 'Стамбул', 'Turkey Standard Time', 'eu'),
  @('dxb', 'Дубай', 'Arabian Standard Time', 'as'),
  @('doh', 'Доха', 'Arab Standard Time', 'as'),
  @('ruh', 'Эр-Рияд', 'Arab Standard Time', 'as'),
  @('tlv', 'Тель-Авив', 'Israel Standard Time', 'as'),
  @('thr', 'Тегеран', 'Iran Standard Time', 'as'),
  @('kbl', 'Кабул', 'Afghanistan Standard Time', 'as'),
  @('khi', 'Карачи', 'Pakistan Standard Time', 'as'),
  @('del', 'Дели', 'India Standard Time', 'as'),
  @('bom', 'Мумбаи', 'India Standard Time', 'as'),
  @('dac', 'Дакка', 'Bangladesh Standard Time', 'as'),
  @('ktm', 'Катманду', 'Nepal Standard Time', 'as'),
  @('bkk', 'Бангкок', 'SE Asia Standard Time', 'as'),
  @('han', 'Ханой', 'SE Asia Standard Time', 'as'),
  @('jkt', 'Джакарта', 'SE Asia Standard Time', 'as'),
  @('sin', 'Сингапур', 'Singapore Standard Time', 'as'),
  @('kul', 'Куала-Лумпур', 'Singapore Standard Time', 'as'),
  @('mnl', 'Манила', 'Singapore Standard Time', 'as'),
  @('hkg', 'Гонконг', 'China Standard Time', 'as'),
  @('pek', 'Пекин', 'China Standard Time', 'as'),
  @('sha', 'Шанхай', 'China Standard Time', 'as'),
  @('tpe', 'Тайбэй', 'Taipei Standard Time', 'as'),
  @('sel', 'Сеул', 'Korea Standard Time', 'as'),
  @('tyo', 'Токио', 'Tokyo Standard Time', 'as'),
  @('uln', 'Улан-Батор', 'Ulaanbaatar Standard Time', 'as'),
  @('nyc', 'Нью-Йорк', 'Eastern Standard Time', 'am'),
  @('was', 'Вашингтон', 'Eastern Standard Time', 'am'),
  @('tor', 'Торонто', 'Eastern Standard Time', 'am'),
  @('chi', 'Чикаго', 'Central Standard Time', 'am'),
  @('hou', 'Хьюстон', 'Central Standard Time', 'am'),
  @('den', 'Денвер', 'Mountain Standard Time', 'am'),
  @('phx', 'Финикс', 'US Mountain Standard Time', 'am'),
  @('lax', 'Лос-Анджелес', 'Pacific Standard Time', 'am'),
  @('sfo', 'Сан-Франциско', 'Pacific Standard Time', 'am'),
  @('van', 'Ванкувер', 'Pacific Standard Time', 'am'),
  @('anc', 'Анкоридж', 'Alaskan Standard Time', 'am'),
  @('hnl', 'Гонолулу', 'Hawaiian Standard Time', 'am'),
  @('mex', 'Мехико', 'Central Standard Time (Mexico)', 'am'),
  @('hav', 'Гавана', 'Cuba Standard Time', 'am'),
  @('bog', 'Богота', 'SA Pacific Standard Time', 'am'),
  @('lim', 'Лима', 'SA Pacific Standard Time', 'am'),
  @('scl', 'Сантьяго', 'Pacific SA Standard Time', 'am'),
  @('bue', 'Буэнос-Айрес', 'Argentina Standard Time', 'am'),
  @('sao', 'Сан-Паулу', 'E. South America Standard Time', 'am'),
  @('car', 'Каракас', 'Venezuela Standard Time', 'am'),
  @('hfx', 'Галифакс', 'Atlantic Standard Time', 'am'),
  @('cai', 'Каир', 'Egypt Standard Time', 'af'),
  @('nbo', 'Найроби', 'E. Africa Standard Time', 'af'),
  @('add', 'Аддис-Абеба', 'E. Africa Standard Time', 'af'),
  @('los', 'Лагос', 'W. Central Africa Standard Time', 'af'),
  @('jnb', 'Йоханнесбург', 'South Africa Standard Time', 'af'),
  @('cas', 'Касабланка', 'Morocco Standard Time', 'af'),
  @('syd', 'Сидней', 'AUS Eastern Standard Time', 'oc'),
  @('mel', 'Мельбурн', 'AUS Eastern Standard Time', 'oc'),
  @('bne', 'Брисбен', 'E. Australia Standard Time', 'oc'),
  @('per', 'Перт', 'W. Australia Standard Time', 'oc'),
  @('adl', 'Аделаида', 'Cen. Australia Standard Time', 'oc'),
  @('akl', 'Окленд', 'New Zealand Standard Time', 'oc'),
  @('suv', 'Фиджи', 'Fiji Standard Time', 'oc')
)
$script:worldSel = New-Object System.Collections.ArrayList
$script:worldTiles = New-Object System.Collections.ArrayList
function Save-World {
  try { [IO.File]::WriteAllText($script:worldFile, (ConvertTo-Json -InputObject @($script:worldSel) -Compress), (New-Object Text.UTF8Encoding($false))) } catch { Log ('world save: ' + $_.Exception.Message) }
}
function Load-World {
  $script:worldSel.Clear()
  $ok = $false
  try {
    if (Test-Path $script:worldFile) {
      $j = Get-Content $script:worldFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($x in @($j)) { [void]$script:worldSel.Add([string]$x) }
      $ok = $true
    }
  } catch { Log ('world load: ' + $_.Exception.Message) }
  if (-not $ok) { foreach ($k in @('msk', 'lon', 'nyc', 'tyo')) { [void]$script:worldSel.Add($k) } }
}
$script:worldTz = @{}
function Get-WorldTz([string]$id) {
  if ($script:worldTz.ContainsKey($id)) { return $script:worldTz[$id] }
  $tz = $null
  try { $tz = [TimeZoneInfo]::FindSystemTimeZoneById($id) } catch { }
  $script:worldTz[$id] = $tz
  return $tz
}
function Find-WorldCity([string]$key) {
  foreach ($c in $script:worldCat) { if ([string]$c[0] -eq $key) { return $c } }
  return $null
}
function Update-World {
  $utc = [DateTime]::UtcNow
  $loc = [TimeZoneInfo]::Local
  $lnow = [TimeZoneInfo]::ConvertTimeFromUtc($utc, $loc)
  foreach ($t in $script:worldTiles) {
    try {
      $tz = $t.tz
      $now = [TimeZoneInfo]::ConvertTimeFromUtc($utc, $tz)
      $t.time.Text = $now.ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
      if ($t.local) { $t.sub.Text = 'сегодня'; continue }
      $dd = ($now.Date - $lnow.Date).Days
      $day = if ($dd -gt 0) { 'завтра' } elseif ($dd -lt 0) { 'вчера' } else { 'сегодня' }
      $off = $tz.GetUtcOffset($utc) - $loc.GetUtcOffset($utc)
      $sign = if ($off.TotalMinutes -lt 0) { '-' } else { '+' }
      $ah = [math]::Abs($off.Hours)
      $am = [math]::Abs($off.Minutes)
      $os = if ($am -eq 0) { $sign + $ah + ' ч' } else { $sign + $ah + ':' + ('{0:00}' -f $am) }
      $t.sub.Text = $day + ', ' + $os
    } catch { }
  }
}
$script:onWorldTile = {
  param($s, $e)
  if ([string]$s.Tag -eq '+') { Show-WorldPick }
}
$script:onWorldRemove = {
  param($s, $e)
  $k = [string]$s.Tag
  if ($k -and $k -ne '+' -and $k -ne 'here') {
    $script:worldSel.Remove($k)
    Save-World
    Render-World
  }
}
function New-WorldTile($name, $key, $tz, $isLocal) {
  $b = New-Object System.Windows.Controls.Border
  $b.Width = 146
  $b.Height = 54
  $b.CornerRadius = New-Object System.Windows.CornerRadius(12)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
  $b.Padding = New-Object System.Windows.Thickness(11, 0, 10, 0)
  $b.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23')
  $b.Cursor = [System.Windows.Input.Cursors]::Hand
  $b.Tag = $key
  $g = New-Object System.Windows.Controls.Grid
  $l = New-Object System.Windows.Controls.StackPanel
  $l.VerticalAlignment = 'Center'
  $l.HorizontalAlignment = 'Left'
  $n = New-Object System.Windows.Controls.TextBlock
  $n.Text = [string]$name
  $n.FontSize = 12.5
  $n.FontWeight = [System.Windows.FontWeights]::Medium
  $n.Foreground = [Windows.Media.Brushes]::White
  $n.TextTrimming = 'CharacterEllipsis'
  $n.MaxWidth = 72
  $sub = New-Object System.Windows.Controls.TextBlock
  $sub.FontSize = 10
  $sub.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8b8b93')
  [void]$l.Children.Add($n)
  [void]$l.Children.Add($sub)
  $tm = New-Object System.Windows.Controls.TextBlock
  $tm.FontSize = 22
  $tm.FontWeight = [System.Windows.FontWeights]::SemiBold
  $tm.Foreground = if ($script:accColor) { New-Object System.Windows.Media.SolidColorBrush($script:accColor) } else { [Windows.Media.Brushes]::White }
  $tm.HorizontalAlignment = 'Right'
  $tm.VerticalAlignment = 'Center'
  [void]$g.Children.Add($l)
  [void]$g.Children.Add($tm)
  $b.Child = $g
  $b.Add_MouseRightButtonUp($script:onWorldRemove)
  if (-not $isLocal) { $b.ToolTip = 'Правый клик: убрать город' }
  [void]$script:worldTiles.Add(@{ tz = $tz; time = $tm; sub = $sub; local = $isLocal })
  return $b
}
function Render-World {
  try {
    $ui.WldPick.Visibility = 'Collapsed'
    $ui.WldList.Children.Clear()
    $script:worldTiles.Clear()
    [void]$ui.WldList.Children.Add((New-WorldTile 'Здесь' 'here' ([TimeZoneInfo]::Local) $true))
    foreach ($k in @($script:worldSel)) {
      $c = Find-WorldCity ([string]$k)
      if ($null -eq $c) { continue }
      $tz = Get-WorldTz ([string]$c[2])
      if ($null -eq $tz) { continue }
      [void]$ui.WldList.Children.Add((New-WorldTile ([string]$c[1]) ([string]$k) $tz $false))
    }
    $add = New-Object System.Windows.Controls.Border
    $add.Width = 146
    $add.Height = 54
    $add.CornerRadius = New-Object System.Windows.CornerRadius(12)
    $add.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
    $add.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#33FFFFFF')
    $add.BorderThickness = New-Object System.Windows.Thickness(1.5)
    $add.Background = [Windows.Media.Brushes]::Transparent
    $add.Cursor = [System.Windows.Input.Cursors]::Hand
    $add.Tag = '+'
    $at = New-Object System.Windows.Controls.TextBlock
    $at.Text = 'Добавить город'
    $at.FontSize = 12.5
    $at.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#9A9AA5')
    $at.HorizontalAlignment = 'Center'
    $at.VerticalAlignment = 'Center'
    $ar = New-Object System.Windows.Controls.StackPanel
    $ar.Orientation = 'Horizontal'
    $ar.HorizontalAlignment = 'Center'
    $ar.VerticalAlignment = 'Center'
    $gi = New-ArtImg 'globe' 26
    $gi.Margin = New-Object System.Windows.Thickness(0, 0, 7, 0)
    [void]$ar.Children.Add($gi)
    [void]$ar.Children.Add($at)
    $add.Child = $ar
    $add.Add_MouseLeftButtonUp($script:onWorldTile)
    [void]$ui.WldList.Children.Add($add)
    Update-World
  } catch { Log ('render world: ' + $_.Exception.Message) }
}
$script:wldRegion = 'all'
$script:wldRegions = @(@('all', 'Все'), @('ru', 'РФ'), @('cis', 'СНГ'), @('eu', 'Европа'), @('as', 'Азия'), @('am', 'Америка'), @('af', 'Африка'), @('oc', 'Океания'))
function Set-WorldChip($b) {
  $on = $script:worldSel.Contains([string]$b.Tag)
  $b.Background = if ($on) { $script:ringBrush } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23') }
  $b.Foreground = if ($on) { [Windows.Media.Brushes]::Black } else { [Windows.Media.Brushes]::White }
}
function Apply-WorldFilter {
  $raw = [string]$ui.WldBox.Text
  $q = $raw.Trim().ToLower()
  $ui.WldHint.Visibility = if ($raw.Length -eq 0) { 'Visible' } else { 'Collapsed' }
  foreach ($c in $ui.WldPickList.Children) {
    $okR = ($script:wldRegion -eq 'all') -or ([string]$c.Uid -eq $script:wldRegion)
    $c.Visibility = if ($okR -and ($q.Length -eq 0 -or ([string]$c.DataContext).Contains($q))) { 'Visible' } else { 'Collapsed' }
  }
  foreach ($r in $ui.WldRegions.Children) {
    $sel = ([string]$r.Tag -eq $script:wldRegion)
    $r.Background = if ($sel) { $script:ringBrush } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#1C1C23') }
    $r.Foreground = if ($sel) { [Windows.Media.Brushes]::Black } else { [Windows.Media.BrushConverter]::new().ConvertFromString('#C4C4CE') }
  }
}
$script:onWorldPick = {
  param($s, $e)
  $k = [string]$s.Tag
  if ($script:worldSel.Contains($k)) { $script:worldSel.Remove($k) } else { [void]$script:worldSel.Add($k) }
  Save-World
  Set-WorldChip $s
}
$script:onWorldRegion = {
  param($s, $e)
  $script:wldRegion = [string]$s.Tag
  Apply-WorldFilter
}
function Show-WorldPick {
  $ui.WldPickList.Children.Clear()
  $ui.WldRegions.Children.Clear()
  $bs = $window.FindResource('B')
  foreach ($r in $script:wldRegions) {
    $rb = New-Object System.Windows.Controls.Button
    $rb.Style = $bs
    $rb.Content = [string]$r[1]
    $rb.FontSize = 10.5
    $rb.Padding = New-Object System.Windows.Thickness(9, 3, 9, 3)
    $rb.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
    $rb.Tag = [string]$r[0]
    $rb.Add_Click($script:onWorldRegion)
    [void]$ui.WldRegions.Children.Add($rb)
  }
  foreach ($c in $script:worldCat) {
    if ($null -eq (Get-WorldTz ([string]$c[2]))) { continue }
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $bs
    $b.Content = [string]$c[1]
    $b.FontSize = 12
    $b.Padding = New-Object System.Windows.Thickness(11, 5, 11, 5)
    $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 5)
    $b.Tag = [string]$c[0]
    $b.Uid = [string]$c[3]
    $b.DataContext = ([string]$c[1]).ToLower()
    $b.Add_Click($script:onWorldPick)
    Set-WorldChip $b
    [void]$ui.WldPickList.Children.Add($b)
  }
  $script:wldRegion = 'all'
  $ui.WldBox.Text = ''
  Apply-WorldFilter
  $ui.WldPick.Visibility = 'Visible'
  $null = $ui.WldBox.Focus()
}
$ui.WldBox.Add_TextChanged({ Apply-WorldFilter })
$ui.WldPickClose.Add_Click({ Render-World })
$worldTimer = New-Object System.Windows.Threading.DispatcherTimer
$worldTimer.Interval = [TimeSpan]::FromSeconds(5)
$worldTimer.Add_Tick({
  if ($script:expanded -and [string]$script:tab -eq 'Timer' -and $script:tmrPage -eq 'wl') { Update-World } elseif ($script:expanded -and [string]$script:tab -eq 'Timer' -and $script:tmrPage -eq 'al') { $ui.AlNext.Text = Get-AlarmNextText }
})
Load-Alarms
Load-World
$alarmTimer.Start()
$worldTimer.Start()

function SetTimer($sec) {
  $timerTick.Stop()
  $script:tRun = $false
  $script:tTotal = $sec
  $script:tSecs = $sec
  try {
    $ui.TMin.Text = [string][int][math]::Floor($sec / 60)
    $ui.TSec.Text = ('{0:00}' -f [int]($sec % 60))
  } catch { }
  ShowTimer
}
function Open-TimerEdit {
  try {
    $t = [int]$script:tSecs
    $ui.TMin.Text = [string][int][math]::Floor($t / 60)
    $ui.TSec.Text = ('{0:00}' -f [int]($t % 60))
    $script:tEditSnap = [string]$ui.TMin.Text + ':' + [string]$ui.TSec.Text
    $ui.TimerText.Visibility = 'Collapsed'
    $ui.TimerEdit.Visibility = 'Visible'
    [void]$ui.TMin.Focus()
    $ui.TMin.SelectAll()
  } catch { Log ('timer edit: ' + $_.Exception.Message) }
}
function Close-TimerEdit($apply) {
  if ($ui.TimerEdit.Visibility -ne 'Visible') { return }
  $ui.TimerEdit.Visibility = 'Collapsed'
  $ui.TimerText.Visibility = 'Visible'
  if ($apply -and (([string]$ui.TMin.Text + ':' + [string]$ui.TSec.Text) -ne [string]$script:tEditSnap)) { Set-CustomTimer }
}
function Set-CustomTimer {
  $m = 0
  $sc = 0
  [void][int]::TryParse(([string]$ui.TMin.Text).Trim(), [ref]$m)
  [void][int]::TryParse(([string]$ui.TSec.Text).Trim(), [ref]$sc)
  $sec = $m * 60 + $sc
  if ($sec -lt 1) { return }
  if ($sec -gt 359999) { $sec = 359999 }
  $script:pomo = $false
  SetTimer $sec
}
foreach ($p in 'P5', 'P10', 'P25', 'P50') {
  $ui[$p].Tag = [int]($p.Substring(1))
  $ui[$p].Add_Click({ param($s, $e) $script:pomo = $false; SetTimer ([int]$s.Tag * 60) })
}
foreach ($tb in @($ui.TMin, $ui.TSec)) {
  $tb.Add_PreviewTextInput({ param($s, $e) if ($e.Text -notmatch '^[0-9]+$') { $e.Handled = $true } })
  $tb.Add_GotKeyboardFocus({ param($s, $e) $s.SelectAll() })
  $tb.Add_KeyDown({ param($s, $e)
    if ($e.Key -eq 'Return') { Close-TimerEdit $true; $e.Handled = $true } elseif ($e.Key -eq 'Escape') { Close-TimerEdit $false; $e.Handled = $true }
  })
}
$ui.TimerEdit.Add_IsKeyboardFocusWithinChanged({ if (-not $ui.TimerEdit.IsKeyboardFocusWithin) { Close-TimerEdit $true } })
$ui.TimerText.Add_MouseLeftButtonUp({ Open-TimerEdit })
$ui.PomoBtn.Add_Click({
  $script:pomo = -not $script:pomo
  $script:pomoPhase = 'work'
  $script:pomoCount = 0
  if ($script:pomo) { SetTimer (25 * 60) } else { ShowTimer }
})
$ui.TStart.Add_Click({
  if ($script:tRun) { $timerTick.Stop(); $script:tRun = $false } else { $script:tRun = $true; $timerTick.Start() }
  ShowTimer
})
$ui.TReset.Add_Click({ SetTimer $script:tTotal })

# ---------- буфер обмена (история только в памяти, на диск не пишется) ----------
$script:clips = New-Object System.Collections.Generic.List[string]
$script:lastClip = $null

$script:clipTimes = @{}
$script:clipPins = New-Object System.Collections.Generic.HashSet[string]
$script:clipFont = New-Object System.Windows.Media.FontFamily('Segoe UI, Segoe UI Emoji')

function RenderClips {
  $ui.ClipList.Children.Clear()
  $ui.ClipEmpty.Visibility = if ($script:clips.Count -eq 0) { 'Visible' } else { 'Collapsed' }
  $ui.ClipClear.Visibility = if ($script:clips.Count -eq 0) { 'Collapsed' } else { 'Visible' }
  $ui.ClipHead.Text = if ($script:clips.Count -eq 0) { 'ИСТОРИЯ' } else { 'ИСТОРИЯ  ·  ' + $script:clips.Count }
  $ordered = New-Object System.Collections.Generic.List[string]
  foreach ($c in $script:clips) { if ($script:clipPins.Contains($c)) { $ordered.Add($c) } }
  foreach ($c in $script:clips) { if (-not $script:clipPins.Contains($c)) { $ordered.Add($c) } }
  foreach ($c in $ordered) {
    $line = ($c -replace '\s+', ' ').Trim()
    if ($line.Length -gt 90) { $line = $line.Substring(0, 90) + '...' }
    $pinned = $script:clipPins.Contains($c)
    $g = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition
    $c0.Width = New-Object System.Windows.GridLength(30)
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $c2.Width = [System.Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($c0)
    [void]$g.ColumnDefinitions.Add($c1)
    [void]$g.ColumnDefinitions.Add($c2)
    $icon = $null
    if ($c.Trim() -match '^#[0-9A-Fa-f]{6}$') {
      $icon = New-Object System.Windows.Controls.Border
      $icon.Width = 18
      $icon.Height = 18
      $icon.CornerRadius = New-Object System.Windows.CornerRadius(6)
      $icon.Background = ToBrush ($c.Trim())
      $icon.HorizontalAlignment = 'Left'
    } else {
      $icon = New-Object System.Windows.Controls.TextBlock
      $icon.FontFamily = $script:fluentFont
      $icon.FontSize = 16
      $icon.Foreground = ToBrush '#8B8B97'
      $icon.Text = [char]::ConvertFromUtf32($(if ($c.Trim() -match '^https?://') { 0xE71B } else { 0xE8C8 }))
    }
    $icon.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($icon, 0)
    [void]$g.Children.Add($icon)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $line
    $tb.FontFamily = $script:clipFont
    $tb.FontSize = 12.5
    $tb.TextTrimming = 'CharacterEllipsis'
    $tb.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($tb, 1)
    [void]$g.Children.Add($tb)
    $tm = New-Object System.Windows.Controls.TextBlock
    $tm.FontSize = 10.5
    $tm.Foreground = ToBrush '#6f6f78'
    $tm.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $tm.VerticalAlignment = 'Center'
    $tm.Text = ($(if ($pinned) { [string][char]0x2605 + ' ' } else { '' }) + [string]$script:clipTimes[$c])
    [System.Windows.Controls.Grid]::SetColumn($tm, 2)
    [void]$g.Children.Add($tm)
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $window.FindResource('T')
    $b.Background = ToBrush '#17FFFFFF'
    $b.Content = $g
    $b.Tag = $c
    $b.HorizontalContentAlignment = 'Stretch'
    $b.Padding = New-Object System.Windows.Thickness(12, 7, 12, 7)
    $b.Margin = New-Object System.Windows.Thickness(0, 0, 0, 5)
    $cm = New-Object System.Windows.Controls.ContextMenu
    $mp = New-Object System.Windows.Controls.MenuItem
    $mp.Header = $(if ($pinned) { 'Открепить' } else { 'Закрепить' })
    $mp.Tag = $c
    $mp.Add_Click({
      param($s, $e)
      $t = [string]$s.Tag
      if ($script:clipPins.Contains($t)) { [void]$script:clipPins.Remove($t) } else { [void]$script:clipPins.Add($t) }
      RenderClips
    })
    $md = New-Object System.Windows.Controls.MenuItem
    $md.Header = 'Удалить'
    $md.Tag = $c
    $md.Add_Click({
      param($s, $e)
      $t = [string]$s.Tag
      [void]$script:clips.Remove($t)
      [void]$script:clipPins.Remove($t)
      RenderClips
    })
    [void]$cm.Items.Add($mp)
    [void]$cm.Items.Add($md)
    $b.ContextMenu = $cm
    $b.Add_Click({
      param($s, $e)
      try {
        $t = [string]$s.Tag
        [System.Windows.Clipboard]::SetText($t)
        $script:lastClip = $t
        AddClip $t
      } catch { }
    })
    $null = $ui.ClipList.Children.Add($b)
  }
}

function AddClip($t) {
  $null = $script:clips.Remove($t)
  $script:clips.Insert(0, $t)
  $script:clipTimes[$t] = (Get-Date).ToString('HH:mm')
  while ($script:clips.Count -gt 12) {
    $drop = -1
    for ($i = $script:clips.Count - 1; $i -ge 0; $i--) { if (-not $script:clipPins.Contains($script:clips[$i])) { $drop = $i; break } }
    if ($drop -lt 0) { break }
    $script:clips.RemoveAt($drop)
  }
  if ($script:tab -eq 'Clip' -and $script:expanded) { RenderClips }
}

$ui.ClipClear.Add_Click({
  $keep = @($script:clips | Where-Object { $script:clipPins.Contains($_) })
  $script:clips.Clear()
  foreach ($k in $keep) { $script:clips.Add($k) }
  RenderClips
})
$ui.ClipIcon.Source = Get-Art 'clipboard'
$ui.ShelfIcon.Source = Get-Art 'box'
$ui.SwImg.Source = Get-Art 'stopwatch'
$ui.AlImg.Source = Get-Art 'alarm'
$ui.PomoImg.Source = Get-Art 'tomato'
$ui.LyrArt.Source = Get-Art 'music'

$clipTimer = New-Object System.Windows.Threading.DispatcherTimer
$clipTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
$clipTimer.Add_Tick({
  try {
    if ([System.Windows.Clipboard]::ContainsText()) {
      $t = [System.Windows.Clipboard]::GetText()
      if ($t -and $t.Length -le 20000 -and $t -ne $script:lastClip) {
        $script:lastClip = $t
        AddClip $t
      }
    }
  } catch { }
})
$clipTimer.Start()

# ---------- настройки дизайна ----------
$bgPresets = [ordered]@{
  black    = @('Чёрный', '#000000')
  graphite = @('Графит', '#1B1B20')
  navy     = @('Синий', '#0B1432')
  purple   = @('Пурпур', '#1E0B2E')
  forest   = @('Лес', '#0A2018')
}
$accents = @('#7C8CFF', '#5AA9FF', '#38BDF8', '#22D3EE', '#2DD4BF', '#38D9A9', '#69DB7C', '#A3E635', '#FFD43B', '#FFA94D', '#FB923C', '#FF6B6B', '#F43F5E', '#FF7AA8', '#F472B6', '#DA77F2', '#C084FC', '#A78BFA', '#E5E7EB', '#94A3B8', '#D4A373', '#FFB4A2', '#B5EAD7', '#FFFFFF')
$eyeDefs = @{
  round   = @(7, 9, 4.5, '#FFFFFF', 4)
  pixel   = @(6, 6, 1, '#FFFFFF', 5)
  sleepy  = @(8, 4, 2, '#B9C0FF', 4)
  robot   = @(8, 8, 2, '#5DFFB0', 3)
  cat     = @(5, 11, 2.5, '#FFD166', 4)
  cyclops = @(14, 10, 5, '#FF7A7A', 0)
}
$eyeNames = [ordered]@{ round = 'Круг'; pixel = 'Пиксель'; sleepy = 'Сон'; robot = 'Робот'; cat = 'Кот'; cyclops = 'Циклоп'; none = 'Нет' }

function ToBrush($hex) { New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.ColorConverter]::ConvertFromString($hex)) }

function Set-Character($id) {
  if ($id -eq 'none') { $ui.EyeL.Visibility = 'Collapsed'; $ui.EyeR.Visibility = 'Collapsed'; return }
  $d = $eyeDefs[$id]
  if (-not $d) { $d = $eyeDefs['round'] }
  foreach ($e in $ui.EyeL, $ui.EyeR) {
    $e.Visibility = 'Visible'
    $e.Width = $d[0]
    $e.Height = $d[1]
    $e.CornerRadius = New-Object System.Windows.CornerRadius([double]$d[2])
    $e.Background = ToBrush $d[3]
  }
  $script:eyeH = $d[1]
  $script:eyeGap = [double]$d[4]
  $ui.EyeL.Margin = New-Object System.Windows.Thickness(0)
  $ui.TL.X = 0; $ui.TL.Y = 0; $ui.TR.X = 0; $ui.TR.Y = 0
  Layout-Eyes
  if ($id -eq 'cyclops') { $ui.EyeR.Visibility = 'Collapsed' }
}

$script:eyeGap = 4.0
function Layout-Eyes {
  $ui.EyeR.Margin = New-Object System.Windows.Thickness(([double]$ui.EyeL.Width + $script:eyeGap), 0, 0, 0)
}

function Refresh-Accent {
  $hex = $null
  if ($cfg.accent -ne 'auto') { $hex = [string]$cfg.accent }
  $c = $null
  if ($hex) {
    $col = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $c = @($col.R, $col.G, $col.B)
  } elseif ($script:coverAccent) {
    $c = $script:coverAccent
  } else {
    $c = @([byte]124, [byte]140, [byte]255)
  }
  Set-Accent $c
}

function Update-Ears {
  try {
    $half = [double]$ui.Island.ActualWidth / 2 + 8
    $ui.EarLT.X = -$half
    $ui.EarRT.X = $half
  } catch { }
}
# пока остров меняет размер, обрезку убираем, а после остановки возвращаем (без лишней работы на каждом кадре)
$clipTimer = New-Object System.Windows.Threading.DispatcherTimer
$clipTimer.Interval = [TimeSpan]::FromMilliseconds(90)
$clipTimer.Add_Tick({ $clipTimer.Stop(); Update-IslandClip })
$ui.Island.Add_SizeChanged({
  if ([string]$cfg.shape -eq 'notch') { Update-Ears }
  $ui.Island.Clip = $null
  $clipTimer.Stop()
  $clipTimer.Start()
})

# обрезка содержимого по скруглённой форме (волна и подсветка не вылезают за углы)
function Update-IslandClip {
  try {
    $w = [double]$ui.Island.ActualWidth
    $h = [double]$ui.Island.ActualHeight
    if ($w -lt 8 -or $h -lt 8) { return }
    $cr = $ui.Island.CornerRadius
    $tl = [double]$cr.TopLeft; $tr = [double]$cr.TopRight; $br = [double]$cr.BottomRight; $bl = [double]$cr.BottomLeft
    $f = 1.0
    foreach ($pair in @(@($tl, $tr, $w), @($bl, $br, $w), @($tl, $bl, $h), @($tr, $br, $h))) {
      $sum = $pair[0] + $pair[1]
      if ($sum -gt $pair[2]) { $f = [math]::Min($f, $pair[2] / $sum) }
    }
    $tl *= $f; $tr *= $f; $br *= $f; $bl *= $f
    $g = New-Object System.Windows.Media.StreamGeometry
    $ctx = $g.Open()
    $cw = [System.Windows.Media.SweepDirection]::Clockwise
    $ctx.BeginFigure((New-Object System.Windows.Point($tl, 0)), $true, $true)
    $ctx.LineTo((New-Object System.Windows.Point(($w - $tr), 0)), $true, $false)
    if ($tr -gt 0.5) { $ctx.ArcTo((New-Object System.Windows.Point($w, $tr)), (New-Object System.Windows.Size($tr, $tr)), 0, $false, $cw, $true, $false) }
    $ctx.LineTo((New-Object System.Windows.Point($w, ($h - $br))), $true, $false)
    if ($br -gt 0.5) { $ctx.ArcTo((New-Object System.Windows.Point(($w - $br), $h)), (New-Object System.Windows.Size($br, $br)), 0, $false, $cw, $true, $false) }
    $ctx.LineTo((New-Object System.Windows.Point($bl, $h)), $true, $false)
    if ($bl -gt 0.5) { $ctx.ArcTo((New-Object System.Windows.Point(0, ($h - $bl))), (New-Object System.Windows.Size($bl, $bl)), 0, $false, $cw, $true, $false) }
    $ctx.LineTo((New-Object System.Windows.Point(0, $tl)), $true, $false)
    if ($tl -gt 0.5) { $ctx.ArcTo((New-Object System.Windows.Point($tl, 0)), (New-Object System.Windows.Size($tl, $tl)), 0, $false, $cw, $true, $false) }
    $ctx.Close()
    $g.Freeze()
    $ui.Island.Clip = $g
  } catch { Log ('clip: ' + $_.Exception.Message) }
}

# положение окна: по центру или сохранённое (с ограничением по экрану)
function Place-Window {
  try {
    $sw = [double][System.Windows.SystemParameters]::PrimaryScreenWidth
    $sh = [double][System.Windows.SystemParameters]::PrimaryScreenHeight
    $notch = ([string]$cfg.shape -eq 'notch')
    $l = ($sw - $window.Width) / 2
    if ($null -ne $cfg.left -and [string]$cfg.left -ne '') { $l = [double]$cfg.left }
    $l = [math]::Max(40 - $window.Width / 2, [math]::Min($l, $sw - 40 - $window.Width / 2))
    $t = if ($notch) { 0.0 } else { [double]$cfg.top }
    $t = [math]::Max(0, [math]::Min($t, $sh - 60))
    $window.Left = $l
    $window.Top = $t
  } catch { Log ('place: ' + $_.Exception.Message) }
}

function Save-Pos {
  try {
    $cfg.left = [int][math]::Round($window.Left)
    if ([string]$cfg.shape -ne 'notch') { $cfg.top = [int][math]::Round($window.Top) } else { $window.Top = 0 }
    $saveTimer.Stop(); $saveTimer.Start()
  } catch { Log ('savepos: ' + $_.Exception.Message) }
}

# перетаскивание острова (когда он не закреплён)
$ui.Island.Add_MouseLeftButtonDown({
  param($sender, $e)
  if ([bool]$cfg.locked) { return }
  try { $window.DragMove() } catch { }
  Save-Pos
})

function Refresh-Pill {
  try {
    $ui.LangTxt.Visibility = if ($cfg.lang) { 'Visible' } else { 'Collapsed' }
    $bw = 176
    if ($cfg.lang) { $bw += 34 }
    if ($cfg.seconds) { $bw += 22 }
    if ($script:runActive) { $bw += 62 }
    $script:baseW = $bw
    $clockTimer.Interval = [TimeSpan]::FromSeconds($(if ($cfg.seconds) { 1 } else { 10 }))
    RefreshClock
    $target = if ($script:collLyr) { $bw + 104 } else { $bw }
    if ($script:collW -ne $target) {
      $script:collW = $target
      if (-not $script:expanded -and -not $script:toast) { Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $target 260 $closeEase }
    }
  } catch { Log ('pill: ' + $_.Exception.Message) }
}

$script:langLast = ''
$script:langNames = @{}
$langTimer = New-Object System.Windows.Threading.DispatcherTimer
$langTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$langTimer.Add_Tick({
  try {
    if (-not $cfg.lang -or $script:expanded) { return }
    $id = [HotKey]::Lang()
    if ($id -ne 0 -and -not $script:langNames.ContainsKey($id)) {
      $nm = ''
      try { $nm = (New-Object System.Globalization.CultureInfo($id)).TwoLetterISOLanguageName.ToUpper() } catch { $nm = '??' }
      $script:langNames[$id] = $nm
    }
    $t = if ($id -ne 0) { [string]$script:langNames[$id] } else { 'EN' }
    if ([HotKey]::Caps()) { $t += [string][char]0x21EA }
    if ($t -ne $script:langLast) { $script:langLast = $t; $ui.LangTxt.Text = $t }
  } catch { }
})
$langTimer.Start()

function Apply-Home {
  try {
    $sz = switch ([string]$cfg.player) { 'compact' { 64 } 'big' { 124 } default { 96 } }
    $ui.CoverBox.Width = $sz
    $ui.CoverBox.Height = $sz
    $ui.CoverNote.FontSize = [math]::Round($sz * 0.4)
    $ui.HomeTop.ColumnDefinitions[0].Width = New-Object System.Windows.GridLength(($sz + 12))
    $ui.Tint.Opacity = switch ([string]$cfg.tint) { 'off' { 0.0 } 'bright' { 0.6 } default { 0.28 } }
  } catch { Log ('home: ' + $_.Exception.Message) }
}

function Apply-Style {
  $p = $bgPresets[[string]$cfg.bg]
  if (-not $p) { $p = $bgPresets['black'] }
  $col = [System.Windows.Media.ColorConverter]::ConvertFromString($p[1])
  $a = [byte][math]::Round(255 * [double]$cfg.alpha / 100)
  $ui.Island.Background = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb($a, $col.R, $col.G, $col.B))
  $notch = ([string]$cfg.shape -eq 'notch')
  $cr = if ($notch) { New-Object System.Windows.CornerRadius(0, 0, [double]$cfg.radius, [double]$cfg.radius) } else { New-Object System.Windows.CornerRadius([double]$cfg.radius) }
  $ui.Island.CornerRadius = $cr
  $ui.Tint.CornerRadius = $cr
  $ui.Island.BorderThickness = if ($notch) { New-Object System.Windows.Thickness(1, 0, 1, 1) } else { New-Object System.Windows.Thickness(1) }
  $ui.EarL.Fill = $ui.Island.Background
  $ui.EarR.Fill = $ui.Island.Background
  $ui.EarL.Visibility = if ($notch) { 'Visible' } else { 'Collapsed' }
  $ui.EarR.Visibility = if ($notch) { 'Visible' } else { 'Collapsed' }
  Update-Ears
  Set-Character ([string]$cfg.eyes)
  Refresh-Accent
  Place-Window
  Update-IslandClip
  Apply-Home
  Refresh-Pill
  UpdateWave
}

$saveTimer = New-Object System.Windows.Threading.DispatcherTimer
$saveTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$saveTimer.Add_Tick({
  $saveTimer.Stop()
  try { $cfg | ConvertTo-Json | Set-Content -Path $cfgFile -Encoding UTF8 } catch { Log ('settings save: ' + $_.Exception.Message) }
})

function New-Chip($text) {
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $window.FindResource('B')
  $b.Content = $text
  $b.FontSize = 11
  $b.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
  $b
}

$chipOn = ToBrush '#4A4A55'
$chipOff = ToBrush '#202025'

$script:runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
function Get-Autostart {
  try { return [bool](Get-ItemProperty -Path $script:runKey -Name 'Isle' -ErrorAction Stop).Isle } catch { return $false }
}
function Set-Autostart($on) {
  try {
    if ($on) {
      Ensure-Launcher
      $ws = Join-Path $env:SystemRoot 'System32\wscript.exe'
      Set-ItemProperty -Path $script:runKey -Name 'Isle' -Value ('"' + $ws + '" //B //Nologo "' + $script:launcherPath + '"')
    } else { Remove-ItemProperty -Path $script:runKey -Name 'Isle' -ErrorAction SilentlyContinue }
  } catch { Log ('autostart: ' + $_.Exception.Message) }
}

function Render-StyleChoices {
  foreach ($c in $ui.AccentRow.Children) {
    $sel = ([string]$c.Tag -eq [string]$cfg.accent)
    if ($c.Tag -eq 'auto') { $c.Background = if ($sel) { $chipOn } else { $chipOff } } else { $c.Content = if ($sel) { [string][char]0x2713 } else { '' } }
  }
  foreach ($c in $ui.BgRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.bg) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.EyeRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.eyes) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.OpenRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.open) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.OptRow.Children) { $c.Background = if ([bool]$cfg[[string]$c.Tag]) { $chipOn } else { $chipOff } }
  Refresh-LyrPillBtn
  foreach ($c in $ui.ThemeRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.theme) { $chipOn } else { ToBrush '#1c1c20' } }
  foreach ($c in $ui.ShapeRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.shape) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.HkRow.Children) {
    $on = if ([string]$c.Tag -eq 'hotkeys') { [bool]$cfg.hotkeys } else { [string]$c.Tag -eq [string]$cfg.hkmod }
    $c.Background = if ($on) { $chipOn } else { $chipOff }
  }
  foreach ($c in $ui.SysRow.Children) { $c.Background = if (Get-Autostart) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.PlayerRow.Children) { $kv = ([string]$c.Tag) -split ':'; $c.Background = if ([string]$cfg[$kv[0]] -eq $kv[1]) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.FontRow.Children) { $c.Background = if ([string]$c.Tag -eq [string]$cfg.font) { $chipOn } else { $chipOff } }
  foreach ($c in $ui.PosRow.Children) {
    if ([string]$c.Tag -eq 'lock') {
      $c.Content = if ([bool]$cfg.locked) { 'Закреплено' } else { 'Свободно: тяни остров' }
      $c.Background = if ([bool]$cfg.locked) { $chipOff } else { $chipOn }
    }
  }
  $ui.Island.Cursor = if ([bool]$cfg.locked) { [System.Windows.Input.Cursors]::Arrow } else { [System.Windows.Input.Cursors]::SizeAll }
  Update-PinBtn
}

function Changed { $cfg.theme = ''; Apply-Style; Render-StyleChoices; $saveTimer.Stop(); $saveTimer.Start() }

$auto = New-Chip 'Обложка'
$auto.Tag = 'auto'
$auto.Add_Click({ param($s, $e) $cfg.accent = 'auto'; Changed })
$null = $ui.AccentRow.Children.Add($auto)
foreach ($hex in $accents) {
  $b = New-Chip ''
  $b.Width = 24; $b.Height = 24
  $b.Padding = New-Object System.Windows.Thickness(0)
  $b.Foreground = [Windows.Media.Brushes]::Black
  $b.Background = ToBrush $hex
  $b.Tag = $hex
  $b.Add_Click({ param($s, $e) $cfg.accent = [string]$s.Tag; Changed })
  $null = $ui.AccentRow.Children.Add($b)
}
foreach ($k in $bgPresets.Keys) {
  $b = New-Chip $bgPresets[$k][0]
  $b.Tag = $k
  $b.Add_Click({ param($s, $e) $cfg.bg = [string]$s.Tag; Changed })
  $null = $ui.BgRow.Children.Add($b)
}
foreach ($k in $eyeNames.Keys) {
  $b = New-Chip $eyeNames[$k]
  $b.Tag = $k
  $b.Add_Click({ param($s, $e) $cfg.eyes = [string]$s.Tag; Changed })
  $null = $ui.EyeRow.Children.Add($b)
}
foreach ($pair in @(@('hover', 'Наведение'), @('click', 'Клик'))) {
  $b = New-Chip $pair[1]
  $b.Tag = $pair[0]
  $b.Add_Click({ param($s, $e) $cfg.open = [string]$s.Tag; Changed })
  $null = $ui.OpenRow.Children.Add($b)
}
foreach ($pair in @(@('wave', 'Волна'), @('toasts', 'Уведомления'), @('lyrics', 'Тексты'), @('pilllyric', 'В капсуле'), @('karaoke', 'Караоке'), @('lang', 'Раскладка'), @('seconds', 'Секунды'))) {
  $b = New-Chip $pair[1]
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 5)
  $b.Tag = $pair[0]
  $b.Add_Click({ param($s, $e) $cfg[[string]$s.Tag] = -not [bool]$cfg[[string]$s.Tag]; Changed })
  $null = $ui.OptRow.Children.Add($b)
}
foreach ($pair in @(@('pill', 'Капсула'), @('notch', 'Вырез'))) {
  $b = New-Chip $pair[1]
  $b.Tag = $pair[0]
  $b.Add_Click({ param($s, $e) $cfg.shape = [string]$s.Tag; Changed })
  $null = $ui.ShapeRow.Children.Add($b)
}

foreach ($pair in @(@('player:compact', 'Компакт'), @('player:normal', 'Обычный'), @('player:big', 'Крупная обложка'), @('tint:off', 'Без подсветки'), @('tint:soft', 'Мягкая'), @('tint:bright', 'Заливка'))) {
  $b = New-Chip $pair[1]
  $b.Tag = $pair[0]
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 5)
  $b.Add_Click({
    param($s, $e)
    $kv = ([string]$s.Tag) -split ':'
    $cfg[$kv[0]] = $kv[1]
    Apply-Style
    Render-StyleChoices
    $saveTimer.Stop(); $saveTimer.Start()
  })
  $null = $ui.PlayerRow.Children.Add($b)
}

function Apply-Font {
  try {
    $n = [string]$cfg.font
    if (-not $n) { $n = 'Segoe UI Variable Text' }
    $window.FontFamily = New-Object System.Windows.Media.FontFamily($n + ', Segoe UI, Segoe UI Emoji')
  } catch { Log ('font: ' + $_.Exception.Message) }
}

$installedFonts = New-Object 'System.Collections.Generic.HashSet[string]'
try { foreach ($ff in [System.Windows.Media.Fonts]::SystemFontFamilies) { [void]$installedFonts.Add([string]$ff.Source) } } catch { }
foreach ($fn in @('Segoe UI Variable Text', 'Bahnschrift', 'Calibri', 'Verdana', 'Georgia', 'Consolas', 'Trebuchet MS', 'Comic Sans MS')) {
  if ($fn -ne 'Segoe UI Variable Text' -and -not $installedFonts.Contains($fn)) { continue }
  $b = New-Chip $(if ($fn -eq 'Segoe UI Variable Text') { 'Стандарт' } else { $fn })
  $b.Tag = $fn
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 5)
  try { $b.FontFamily = New-Object System.Windows.Media.FontFamily($fn + ', Segoe UI') } catch { }
  $b.Add_Click({ param($s, $e) $cfg.font = [string]$s.Tag; Apply-Font; Render-StyleChoices; $saveTimer.Stop(); $saveTimer.Start() })
  $null = $ui.FontRow.Children.Add($b)
}

$b = New-Chip 'Закреплено'
$b.Tag = 'lock'
$b.Add_Click({ param($s, $e) $cfg.locked = -not [bool]$cfg.locked; Render-StyleChoices; $saveTimer.Stop(); $saveTimer.Start() })
$null = $ui.PosRow.Children.Add($b)
$b = New-Chip 'По центру'
$b.Tag = 'reset'
$b.Add_Click({ param($s, $e) $cfg.left = $null; $cfg.top = 6; Place-Window; $saveTimer.Stop(); $saveTimer.Start() })
$null = $ui.PosRow.Children.Add($b)

$themes = [ordered]@{
  classic = @('Классика', 'black', 'auto', 100, 22, 'pill')
  minimal = @('Минимал', 'graphite', '#FFFFFF', 100, 20, 'pill')
  neon    = @('Неон', 'black', '#00E5FF', 100, 24, 'pill')
  soft    = @('Мягкий', 'navy', '#DA77F2', 96, 28, 'pill')
  forest  = @('Лес', 'forest', '#69DB7C', 100, 22, 'pill')
  sunset  = @('Закат', 'purple', '#FFA94D', 100, 26, 'pill')
  ocean   = @('Океан', 'navy', '#38D9A9', 96, 24, 'pill')
  notch   = @('Вырез', 'black', 'auto', 100, 26, 'notch')
}

function Apply-Theme($key) {
  $t = $themes[$key]
  if (-not $t) { return }
  $cfg.bg = [string]$t[1]
  $cfg.accent = [string]$t[2]
  $cfg.alpha = [int]$t[3]
  $cfg.radius = [int]$t[4]
  $cfg.shape = [string]$t[5]
  $cfg.theme = $key
  $script:updatingTheme = $true
  try { $ui.AlphaSl.Value = [double]$cfg.alpha; $ui.RadSl.Value = [double]$cfg.radius } finally { $script:updatingTheme = $false }
  Apply-Style
  Render-StyleChoices
  $saveTimer.Stop()
  $saveTimer.Start()
}

foreach ($k in $themes.Keys) {
  $t = $themes[$k]
  $bgHex = $bgPresets[[string]$t[1]][1]
  $acHex = if ($t[2] -eq 'auto') { '#7C8CFF' } else { [string]$t[2] }
  $prev = New-Object System.Windows.Controls.Border
  $prev.Width = 58
  $prev.Height = 24
  $prev.Background = ToBrush $bgHex
  $prev.BorderBrush = ToBrush '#40FFFFFF'
  $prev.BorderThickness = New-Object System.Windows.Thickness(1)
  $prev.CornerRadius = if ($t[5] -eq 'notch') { New-Object System.Windows.CornerRadius(0, 0, 12, 12) } else { New-Object System.Windows.CornerRadius(12) }
  $dot = New-Object System.Windows.Shapes.Ellipse
  $dot.Width = 8; $dot.Height = 8
  $dot.Fill = ToBrush $acHex
  $dot.HorizontalAlignment = 'Left'
  $dot.Margin = New-Object System.Windows.Thickness(9, 0, 0, 0)
  $bar = New-Object System.Windows.Shapes.Rectangle
  $bar.Width = 18; $bar.Height = 3
  $bar.RadiusX = 1.5; $bar.RadiusY = 1.5
  $bar.Fill = ToBrush $acHex
  $bar.HorizontalAlignment = 'Right'
  $bar.Margin = New-Object System.Windows.Thickness(0, 0, 9, 0)
  $g = New-Object System.Windows.Controls.Grid
  $null = $g.Children.Add($dot)
  $null = $g.Children.Add($bar)
  $prev.Child = $g
  $lb = New-Object System.Windows.Controls.TextBlock
  $lb.Text = [string]$t[0]
  $lb.FontSize = 10.5
  $lb.Foreground = ToBrush '#b0b0b8'
  $lb.HorizontalAlignment = 'Center'
  $lb.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
  $sp = New-Object System.Windows.Controls.StackPanel
  $null = $sp.Children.Add($prev)
  $null = $sp.Children.Add($lb)
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $window.FindResource('B')
  $b.Content = $sp
  $b.Tag = [string]$k
  $b.Padding = New-Object System.Windows.Thickness(4, 5, 4, 4)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 5, 5)
  $b.Add_Click({ param($s, $e) Apply-Theme ([string]$s.Tag) })
  $null = $ui.ThemeRow.Children.Add($b)
}

foreach ($pair in @(@('hotkeys', 'Горячие клавиши'), @('ca', 'Ctrl+Alt'), @('cs', 'Ctrl+Shift'))) {
  $b = New-Chip $pair[1]
  $b.Tag = $pair[0]
  $b.Add_Click({
    param($s, $e)
    $t = [string]$s.Tag
    if ($t -eq 'hotkeys') { $cfg.hotkeys = -not [bool]$cfg.hotkeys } else { $cfg.hkmod = $t }
    Changed
  })
  $null = $ui.HkRow.Children.Add($b)
}
$b = New-Chip 'Автозапуск'
$b.Tag = 'autostart'
$b.Add_Click({ param($s, $e) Set-Autostart (-not (Get-Autostart)); Render-StyleChoices })
$null = $ui.SysRow.Children.Add($b)

$ui.AlphaSl.Value = [double]$cfg.alpha
$ui.RadSl.Value = [double]$cfg.radius
$ui.AlphaSl.Add_ValueChanged({ $cfg.alpha = [int]$ui.AlphaSl.Value; Apply-Style; $saveTimer.Stop(); $saveTimer.Start() })
$ui.RadSl.Add_ValueChanged({ $cfg.radius = [int]$ui.RadSl.Value; Apply-Style; $saveTimer.Stop(); $saveTimer.Start() })

# ---------- центр управления ----------
$ui.BWifi.Add_Click({ Start-Process 'ms-settings:network-wifi' })
$ui.BBt.Add_Click({ Start-Process 'ms-settings:bluetooth' })
$ui.BLock.Add_Click({ Start-Process rundll32.exe 'user32.dll,LockWorkStation' })

function New-TileContent($glyph, $label, $hex, $emoji) {
  $sp = New-Object System.Windows.Controls.StackPanel
  $sp.VerticalAlignment = 'Center'
  $ic = New-Object System.Windows.Controls.TextBlock
  $ic.Text = [char]::ConvertFromUtf32($glyph)
  if ($emoji) { $ic.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI Emoji, Segoe UI Symbol'); $ic.FontSize = 26 } else { $ic.FontFamily = $script:fluentFont; $ic.FontSize = 28 }
  $ic.Foreground = ToBrush $hex
  $ic.Tag = $hex
  $ic.HorizontalAlignment = 'Center'
  $lb = New-Object System.Windows.Controls.TextBlock
  $lb.Text = $label
  $lb.FontSize = 11.5
  $lb.Foreground = ToBrush '#c4c4cc'
  $lb.HorizontalAlignment = 'Center'
  $lb.TextTrimming = 'CharacterEllipsis'
  $lb.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
  [void]$sp.Children.Add($ic)
  [void]$sp.Children.Add($lb)
  return @($sp, $ic, $lb)
}
$script:ctlLbl = @{}
foreach ($d in @(@('BWifi', 0xE701, 'Wi-Fi', '#5AA9FF', $false), @('BBt', 0xE702, 'Bluetooth', '#5AA9FF', $false), @('BLock', 0xE72E, 'Блокировка', '#C9C9D2', $false), @('BSleep', 0xE708, 'Сон', '#9A8CFF', $false), @('BRestart', 0xE72C, 'Перезагрузка', '#FFB340', $false), @('BOff', 0xE7E8, 'Выключение', '#FF453A', $false))) {
  $tc = New-TileContent $d[1] $d[2] $d[3] $d[4]
  $ui[$d[0]].Content = $tc[0]
  $ui[$d[0]].Padding = New-Object System.Windows.Thickness(4, 8, 4, 8)
  $script:ctlLbl[$d[0]] = $tc[2]
}
$ui.BRestart.Background = ToBrush '#241a14'
$ui.BOff.Background = ToBrush '#2a1517'

function Arm($btn, $label, $action) {
  $btn.Tag = $null
  $btn.Add_Click({
    param($sender, $e)
    if ($sender.Tag -eq 'armed') {
      $sender.Tag = $null
      & $sender.DataContext
    } else {
      $sender.Tag = 'armed'
      $script:ctlLbl[$sender.Name].Text = 'Точно?'
      $script:ctlLbl[$sender.Name].Foreground = ToBrush '#FF453A'
      $t = New-Object System.Windows.Threading.DispatcherTimer
      $t.Interval = [TimeSpan]::FromSeconds(3)
      $t.Tag = $sender
      $t.Add_Tick({ param($ts, $te) $ts.Stop(); $ts.Tag.Tag = $null; $script:ctlLbl[$ts.Tag.Name].Text = $ts.Tag.Uid; $script:ctlLbl[$ts.Tag.Name].Foreground = ToBrush '#c4c4cc' })
      $t.Start()
    }
  })
  $btn.DataContext = $action
  $btn.Uid = $label
}
Arm $ui.BSleep 'Сон' { Start-Process rundll32.exe 'powrprof.dll,SetSuspendState 0,1,0' }
Arm $ui.BRestart 'Перезагрузка' { Start-Process shutdown '/r /t 0' }
Arm $ui.BOff 'Выключение' { Start-Process shutdown '/s /t 0' }

# ---------- уведомления в капсуле ----------
$script:toast = $false
$script:toastKey = ''
$toastTimer = New-Object System.Windows.Threading.DispatcherTimer
$toastTimer.Interval = [TimeSpan]::FromSeconds(4)

function Hide-Toast {
  $script:toast = $false
  Animate $ui.Toast ([System.Windows.UIElement]::OpacityProperty) 0 160 $fadeEase
  Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $script:collW 320 $closeEase
  Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) $script:collH 320 $closeEase
  Animate $ui.Pill ([System.Windows.UIElement]::OpacityProperty) 1 180 $fadeEase 100
  Kick-Liquid 0.6
}
$toastTimer.Add_Tick({ $toastTimer.Stop(); if ($script:toast -and -not $script:expanded) { Hide-Toast } })

# плавное появление значка плашки (лёгкий «пружинящий» масштаб)
function Pop-ToastIcon {
  try {
    $sc = New-Object System.Windows.Media.ScaleTransform(0.6, 0.6)
    $ui.ToastIcon.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
    $ui.ToastIcon.RenderTransform = $sc
    $ui.ToastArt.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
    $ui.ToastArt.RenderTransform = $sc
    $be = New-Object System.Windows.Media.Animation.BackEase
    $be.EasingMode = 'EaseOut'
    $be.Amplitude = 0.5
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = 1.0
    $a.Duration = [TimeSpan]::FromMilliseconds(300)
    $a.EasingFunction = $be
    $sc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $a)
    $sc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $a)
  } catch { }
}

function Get-ToastArt([string]$icon, [string]$title) {
  if (-not $icon) { return $null }
  $cp = [int]$icon[0]
  if ([char]::IsHighSurrogate($icon[0]) -and $icon.Length -gt 1) { $cp = [char]::ConvertToUtf32($icon, 0) }
  switch ($cp) {
    0x1F50A { return 'speaker' }
    0x1F509 { return 'speaker' }
    0x1F507 { return 'mute' }
    0x1F3A4 { return 'mic' }
    0x1F50C { return 'plug' }
    0x1F50B { if ($title -eq 'Низкий заряд') { return 'batterylow' } else { return 'battery' } }
    0x1F514 { return 'bell' }
    0x23F0 { return 'alarm' }
    0x23F1 { return 'alarm' }
    0x1F4F7 { return 'camera' }
    0x23FA { return 'record' }
    0x2B07 { return 'download' }
    0x2728 { return 'update' }
    0x1F345 { return 'tomato' }
    0x1F4DD { return 'note' }
    0x266B { return 'music' }
    0x1F4F2 { return 'phone' }
    0x1F3A8 { return 'palette' }
  }
  return $null
}
function Show-Toast($icon, $title, $text, $img, $ms = 4000, $frac = -1.0, $sig = '') {
  if (-not $cfg.toasts -or $script:expanded) { return }
  # повторный вызов (например, громкость при нажатии клавиш): остров уже раскрыт, обновляем только содержимое
  $fresh = (-not $script:toast)
  if ($frac -ge 0) {
    $ui.ToastText.Visibility = 'Collapsed'
    $ui.ToastBarBg.Visibility = 'Visible'
    Animate $ui.ToastBar ([System.Windows.FrameworkElement]::WidthProperty) ([math]::Max(0.0, [math]::Min(1.0, [double]$frac)) * 230.0) 160 $fadeEase
  } else {
    $ui.ToastBarBg.Visibility = 'Collapsed'
    $ui.ToastText.Visibility = 'Visible'
  }
  $ui.ToastTitle.Text = [string]$title
  $ui.ToastText.Text = [string]$text
  $key = ''
  if ($img) {
    $ui.ToastImg.ImageSource = $img
    $ui.ToastCover.Visibility = 'Visible'
    $ui.ToastIcon.Visibility = 'Collapsed'
    $ui.ToastArt.Visibility = 'Collapsed'
    $key = 'img'
  } else {
    $ui.ToastIcon.Text = [string]$icon
    $ui.ToastIcon.Foreground = [Windows.Media.Brushes]::White
    $ui.ToastIcon.Visibility = 'Visible'
    $ui.ToastCover.Visibility = 'Collapsed'
    $key = [string]$icon
    $an = Get-ToastArt ([string]$icon) ([string]$title)
    if ($an) {
      $ui.ToastArt.Source = Get-Art $an
      $ui.ToastArt.Visibility = 'Visible'
      $ui.ToastIcon.Visibility = 'Collapsed'
    } else { $ui.ToastArt.Visibility = 'Collapsed' }
  }
  $script:toast = $true
  $script:pillTxt = ''
  $toastTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
  if ($fresh) {
    Animate $ui.PillLyric ([System.Windows.UIElement]::OpacityProperty) 0 90 $fadeEase
    Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) 320 420 $toastEase
    Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) 48 420 $toastEase
    Animate $ui.Pill ([System.Windows.UIElement]::OpacityProperty) 0 120 $fadeEase
    Animate $ui.Toast ([System.Windows.UIElement]::OpacityProperty) 1 220 $fadeEase 110
    Kick-Liquid 0.8
  }
  if ($sig) { Set-Signal $sig $(if ($sig -eq 'alarm') { 0 } else { $ms }) }
  if ($fresh -or $key -ne $script:toastIconKey) { if ($key -ne 'img') { Pop-ToastIcon } }
  $script:toastIconKey = $key
  $toastTimer.Stop()
  $toastTimer.Start()
}

# ---------- эмоции (7 штук) ----------
function Emo($cp) { [char]::ConvertFromUtf32($cp) }
$emotions = [ordered]@{
  love      = @(0x1F60D, ([string][char]0x2665 + [char]0x2665), '#FF5A7A')
  star      = @(0x1F929, ([string][char]0x2605 + [char]0x2605), '#FFD43B')
  sleepy    = @(0x1F634, $null, '#B9C0FF')
  surprised = @(0x1F62E, $null, '#FFFFFF')
  angry     = @(0x1F620, $null, '#FF5A5A')
  sad       = @(0x1F622, $null, '#7FB2FF')
  wink      = @(0x1F609, $null, '#FFFFFF')
}
$emoNames = @($emotions.Keys)
$script:emoIdx = -1
$script:emoActive = $false
$ui.EmoBtn.Content = Emo 0x1F642

$emoTimer = New-Object System.Windows.Threading.DispatcherTimer
$emoTimer.Interval = [TimeSpan]::FromMilliseconds(2600)
$emoTimer.Add_Tick({
  $emoTimer.Stop()
  $script:emoActive = $false
  $ui.EmoText.Visibility = 'Collapsed'
  Set-Character ([string]$cfg.eyes)
  $ui.EmoBtn.Content = Emo 0x1F642
})

function Show-Emotion($name) {
  $e = $emotions[$name]
  if (-not $e) { return }
  $script:emoActive = $true
  $ui.EmoBtn.Content = Emo $e[0]
  $brush = ToBrush $e[2]
  if ($e[1]) {
    $ui.EyeL.Visibility = 'Collapsed'
    $ui.EyeR.Visibility = 'Collapsed'
    $ui.EmoText.Text = [string]$e[1]
    $ui.EmoText.Foreground = $brush
    $ui.EmoText.Visibility = 'Visible'
  } else {
    $ui.EmoText.Visibility = 'Collapsed'
    $ui.EyeL.Visibility = 'Visible'
    $ui.EyeR.Visibility = 'Visible'
    foreach ($x in $ui.EyeL, $ui.EyeR) { $x.Background = $brush; $x.Width = 7; $x.Height = 9 }
    switch ($name) {
      'sleepy'    { foreach ($x in $ui.EyeL, $ui.EyeR) { $x.Width = 8; $x.Height = 2 } }
      'surprised' { foreach ($x in $ui.EyeL, $ui.EyeR) { $x.Width = 10; $x.Height = 13 } }
      'angry'     { foreach ($x in $ui.EyeL, $ui.EyeR) { $x.Width = 9; $x.Height = 5 } }
      'sad'       { foreach ($x in $ui.EyeL, $ui.EyeR) { $x.Width = 6; $x.Height = 7 } }
      'wink'      { $ui.EyeL.Height = 1 }
    }
    Layout-Eyes
  }
  $emoTimer.Stop()
  $emoTimer.Start()
}

function Next-Emotion {
  $script:emoIdx = ($script:emoIdx + 1) % $emoNames.Count
  Show-Emotion $emoNames[$script:emoIdx]
}
$ui.EmoBtn.Add_Click({ Next-Emotion })

# ---------- загрузки: уведомление, когда файл докачался ----------
function Get-DownloadsDir {
  try {
    $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($v) { $p = [Environment]::ExpandEnvironmentVariables($v); if (Test-Path $p) { return $p } }
  } catch { }
  return (Join-Path $env:USERPROFILE 'Downloads')
}
$script:dlDir = Get-DownloadsDir
$script:dlSeen = New-Object 'System.Collections.Generic.HashSet[string]'
$script:dlSizes = @{}
$script:dlFirst = $true
$dlTemp = @('.crdownload', '.part', '.tmp', '.opdownload', '.download', '.partial', '.!qb')

function Scan-Downloads {
  if (-not (Test-Path $script:dlDir)) { return }
  $done = $null
  foreach ($f in (New-Object System.IO.DirectoryInfo($script:dlDir)).EnumerateFiles()) {
    $n = $f.FullName
    if ($script:dlSeen.Contains($n)) { continue }
    if ($script:dlFirst) { [void]$script:dlSeen.Add($n); continue }
    if ($dlTemp -contains $f.Extension.ToLower()) { continue }
    $prev = $script:dlSizes[$n]
    if ($null -ne $prev -and $prev -eq $f.Length -and $f.Length -gt 0) {
      [void]$script:dlSeen.Add($n)
      $script:dlSizes.Remove($n)
      $done = $f.Name
    } else {
      $script:dlSizes[$n] = $f.Length
    }
  }
  $script:dlFirst = $false
  if ($done) { Show-Toast ([char]::ConvertFromUtf32(0x2B07)) 'Загрузка завершена' $done $null 4000 (-1.0) 'ok' }
}
$dlTimer = New-Object System.Windows.Threading.DispatcherTimer
$dlTimer.Interval = [TimeSpan]::FromSeconds(2)
$dlTimer.Add_Tick({ try { Scan-Downloads } catch { Log ('downloads: ' + $_.Exception.Message) } })
$dlTimer.Start()

# ---------- курсор: глазки следят, остров тянется к курсору ----------
$script:lastCur = $null
$script:sx = 0.0
$script:tx = 0.0
$cursorTimer = New-Object System.Windows.Threading.DispatcherTimer
$cursorTimer.Interval = [TimeSpan]::FromMilliseconds(33)
$cursorTimer.Add_Tick({
  try {
    $c = [System.Windows.Forms.Cursor]::Position
    $moved = -not ($script:lastCur -and $script:lastCur.X -eq $c.X -and $script:lastCur.Y -eq $c.Y)
    if (-not $moved -and $script:sx -eq 0 -and $script:tx -eq 0) {
      if (-not $script:curSlow) { $script:curSlow = $true; $cursorTimer.Interval = [TimeSpan]::FromMilliseconds(120) }
      return
    }
    if ($script:curSlow) { $script:curSlow = $false; $cursorTimer.Interval = [TimeSpan]::FromMilliseconds(33) }
    $script:lastCur = $c
    $tgtS = 0.0
    $tgtT = 0.0
    if (-not $script:expanded -and -not $script:toast) {
      $p = $window.PointFromScreen((New-Object System.Windows.Point($c.X, $c.Y)))
      $dx = $p.X - $window.Width / 2
      $dy = $p.Y - 17
      # глазки
      $ex = [math]::Max(-1, [math]::Min(1, $dx / 200)) * 3
      $ey = [math]::Max(-1, [math]::Min(1, $dy / 200)) * 2
      if (-not $cfg.eyefollow) { $ex = 0; $ey = 0 }
      $ui.TL.X = $ex; $ui.TL.Y = $ey; $ui.TR.X = $ex; $ui.TR.Y = $ey
      # притяжение: чем ближе курсор, тем сильнее остров растягивается и сдвигается к нему
      $dist = [math]::Sqrt([math]::Pow($dx * 0.45, 2) + [math]::Pow([math]::Max(0, $dy), 2))
      $f = [math]::Max(0.0, 1.0 - $dist / 80.0)
      if ([string]$cfg.shape -ne 'notch' -and $cfg.attract) {
        $tgtS = $f
        $tgtT = [math]::Max(-1, [math]::Min(1, $dx / 120.0)) * $f
      }
    }
    $script:sx += ($tgtS - $script:sx) * 0.25
    $script:tx += ($tgtT - $script:tx) * 0.25
    if ([math]::Abs($tgtS - $script:sx) -lt 0.003) { $script:sx = $tgtS }
    if ([math]::Abs($tgtT - $script:tx) -lt 0.003) { $script:tx = $tgtT }
    $ui.IScale.ScaleX = 1 + 0.11 * $script:sx
    $ui.IScale.ScaleY = 1 + 0.2 * $script:sx
    $ui.ITrans.X = 14 * $script:tx
  } catch { }
})
$cursorTimer.Start()

$rnd = New-Object System.Random
$blinkTimer = New-Object System.Windows.Threading.DispatcherTimer
$blinkTimer.Interval = [TimeSpan]::FromSeconds(3)
$blinkTimer.Add_Tick({
  $blinkTimer.Interval = [TimeSpan]::FromMilliseconds(2500 + $rnd.Next(4000))
  if ($script:expanded -or $script:emoActive -or $script:toast -or -not $cfg.blink) { return }
  $ui.EyeL.Height = 1; $ui.EyeR.Height = 1
  $open = New-Object System.Windows.Threading.DispatcherTimer
  $open.Interval = [TimeSpan]::FromMilliseconds(120)
  $open.Add_Tick({ param($t, $a) $t.Stop(); if (-not $script:emoActive) { $ui.EyeL.Height = $script:eyeH; $ui.EyeR.Height = $script:eyeH } })
  $open.Start()
})
$blinkTimer.Start()

# ---------- заметки ----------
$notesFile = Join-Path $dataDir 'notes.txt'
$script:noteIdx = 0
$script:noteFiles = @($notesFile, (Join-Path $dataDir 'notes2.txt'), (Join-Path $dataDir 'notes3.txt'))
try { if (Test-Path $notesFile) { $ui.NotesBox.Text = [IO.File]::ReadAllText($notesFile, [Text.Encoding]::UTF8) } } catch { Log ('notes load: ' + $_.Exception.Message) }
$notesTimer = New-Object System.Windows.Threading.DispatcherTimer
$notesTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$notesTimer.Add_Tick({
  $notesTimer.Stop()
  try { [IO.File]::WriteAllText([string]$script:noteFiles[$script:noteIdx], $ui.NotesBox.Text, (New-Object Text.UTF8Encoding($false))) } catch { Log ('notes save: ' + $_.Exception.Message) }
})
$ui.NotesBox.Add_TextChanged({
  $notesTimer.Stop()
  $notesTimer.Start()
  $ui.NotesHint.Visibility = if ($ui.NotesBox.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' }
})
$ui.NotesHint.Visibility = if ($ui.NotesBox.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' }

# вкладки заметок и пункты с галочкой
$script:cbOff = [string][char]0x2610
$script:cbOn = [string][char]0x2611
function Update-NoteTabs {
  $i = 0
  foreach ($n in 'NTab0', 'NTab1', 'NTab2') {
    $sel = ($i -eq $script:noteIdx)
    $ui[$n].Background = if ($sel) { ToBrush '#33FFFFFF' } else { [Windows.Media.Brushes]::Transparent }
    $ui[$n].Foreground = if ($sel) { [Windows.Media.Brushes]::White } else { ToBrush '#8b8b93' }
    $i++
  }
}
function Switch-Note($i) {
  $i = [int]$i
  if ($i -eq $script:noteIdx) { return }
  $notesTimer.Stop()
  try { [IO.File]::WriteAllText([string]$script:noteFiles[$script:noteIdx], $ui.NotesBox.Text, (New-Object Text.UTF8Encoding($false))) } catch { Log ('notes save: ' + $_.Exception.Message) }
  $script:noteIdx = $i
  $t = ''
  try { $f = [string]$script:noteFiles[$i]; if ([IO.File]::Exists($f)) { $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) } } catch { Log ('notes load: ' + $_.Exception.Message) }
  $ui.NotesBox.Text = $t
  $notesTimer.Stop()
  Update-NoteTabs
}
$i = 0
foreach ($n in 'NTab0', 'NTab1', 'NTab2') {
  $ui[$n].Tag = $i
  $ui[$n].Add_Click({ param($s, $e) Switch-Note ([int]$s.Tag) })
  $i++
}
Update-NoteTabs

# начало логической строки (TextBox считает визуальные строки, поэтому ищем перевод строки сами)
function Note-LineStart([string]$txt, [int]$ci) {
  if ($ci -le 0) { return 0 }
  return ($txt.LastIndexOf("`n", $ci - 1) + 1)
}
function Note-LineEnd([string]$txt, [int]$start) {
  $nl = $txt.IndexOf("`n", $start)
  if ($nl -lt 0) { return $txt.Length }
  if ($nl -gt $start -and $txt[$nl - 1] -eq [char]13) { return ($nl - 1) }
  return $nl
}
$ui.NChk.Add_Click({
  try {
    $tb = $ui.NotesBox
    $txt = [string]$tb.Text
    $ci = [math]::Min([int]$tb.CaretIndex, $txt.Length)
    $st = Note-LineStart $txt $ci
    if ($st -lt $txt.Length -and ($txt.Substring($st, 1) -eq $script:cbOff -or $txt.Substring($st, 1) -eq $script:cbOn)) {
      $len = 1
      if ($st + 1 -lt $txt.Length -and $txt.Substring($st + 1, 1) -eq ' ') { $len = 2 }
      $tb.Select($st, $len)
      $tb.SelectedText = ''
    } else {
      $tb.Select($st, 0)
      $tb.SelectedText = $script:cbOff + ' '
    }
    $null = $tb.Focus()
  } catch { Log ('note chk: ' + $_.Exception.Message) }
})
# щелчок по значку галочки переключает пункт
$ui.NotesBox.Add_PreviewMouseLeftButtonUp({
  param($s, $e)
  try {
    if ($s.SelectionLength -gt 0) { return }
    $ix = $s.GetCharacterIndexFromPoint($e.GetPosition($s), $true)
    $txt = [string]$s.Text
    if ($ix -lt 0 -or $ix -ge $txt.Length) { return }
    $st = Note-LineStart $txt $ix
    if ($ix -ne $st) { return }
    $ch = $txt.Substring($st, 1)
    if ($ch -eq $script:cbOff) { $s.Select($st, 1); $s.SelectedText = $script:cbOn; $s.CaretIndex = $st + 1 } elseif ($ch -eq $script:cbOn) { $s.Select($st, 1); $s.SelectedText = $script:cbOff; $s.CaretIndex = $st + 1 }
  } catch { Log ('note click: ' + $_.Exception.Message) }
})
# Enter на пункте создаёт следующий, Enter на пустом пункте завершает список
$ui.NotesBox.Add_PreviewKeyDown({
  param($s, $e)
  try {
    if ($e.Key -ne 'Return') { return }
    $txt = [string]$s.Text
    $ci = [math]::Min([int]$s.CaretIndex, $txt.Length)
    $st = Note-LineStart $txt $ci
    if ($st -ge $txt.Length) { return }
    $first = $txt.Substring($st, 1)
    if ($first -ne $script:cbOff -and $first -ne $script:cbOn) { return }
    $en = Note-LineEnd $txt $st
    $whole = $txt.Substring($st, $en - $st)
    $e.Handled = $true
    if ($whole.Trim().Length -le 1) {
      $s.Select($st, $whole.Length)
      $s.SelectedText = ''
    } else {
      $s.SelectedText = "`r`n" + $script:cbOff + ' '
      $s.CaretIndex = $s.SelectionStart + $s.SelectionLength
    }
  } catch { Log ('note enter: ' + $_.Exception.Message) }
})

# ---------- полка для файлов ----------
$shelfFile = Join-Path $dataDir 'shelf.json'
$script:shelf = New-Object 'System.Collections.Generic.List[string]'
$script:dragFrom = $null
try {
  if (Test-Path $shelfFile) {
    foreach ($p in @(Get-Content $shelfFile -Raw -Encoding UTF8 | ConvertFrom-Json)) {
      if ($p -and (Test-Path -LiteralPath ([string]$p))) { $script:shelf.Add([string]$p) }
    }
  }
} catch { Log ('shelf load: ' + $_.Exception.Message) }

function Save-Shelf {
  try { ConvertTo-Json -InputObject @($script:shelf) | Set-Content -Path $shelfFile -Encoding UTF8 } catch { Log ('shelf save: ' + $_.Exception.Message) }
}

function Add-ToShelf($paths) {
  foreach ($p in $paths) {
    if ($p -and -not $script:shelf.Contains([string]$p) -and $script:shelf.Count -lt 30) { $script:shelf.Insert(0, [string]$p) }
  }
  Save-Shelf
  RenderShelf
}

function RenderShelf {
  $ui.ShelfList.Children.Clear()
  $ui.ShelfEmpty.Visibility = if ($script:shelf.Count -eq 0) { 'Visible' } else { 'Collapsed' }
  foreach ($p in @($script:shelf)) {
    $row = New-Object System.Windows.Controls.Grid
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $c1.Width = New-Object System.Windows.GridLength(1, 'Star')
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $c2.Width = New-Object System.Windows.GridLength(1, 'Auto')
    $row.ColumnDefinitions.Add($c1)
    $row.ColumnDefinitions.Add($c2)
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 3)

    $name = [IO.Path]::GetFileName($p)
    if (-not $name) { $name = $p }
    $isDir = Test-Path -LiteralPath $p -PathType Container
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = [char]::ConvertFromUtf32($(if ($isDir) { 0x1F4C1 } else { 0x1F4C4 })) + '  ' + $name
    $tb.TextTrimming = 'CharacterEllipsis'
    $tb.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI, Segoe UI Emoji')

    $b = New-Object System.Windows.Controls.Button
    $b.Style = $window.FindResource('B')
    $b.Content = $tb
    $b.Tag = $p
    $b.ToolTip = $p
    $b.FontSize = 12
    $b.HorizontalContentAlignment = 'Left'
    $b.Padding = New-Object System.Windows.Thickness(8, 5, 8, 5)
    $b.Add_Click({ param($s, $e) try { Start-Process -FilePath ([string]$s.Tag) } catch { Log ('shelf open: ' + $_.Exception.Message) } })
    $b.Add_PreviewMouseLeftButtonDown({ param($s, $e) $script:dragFrom = $e.GetPosition($window) })
    $b.Add_PreviewMouseMove({
      param($s, $e)
      if ($e.LeftButton -eq 'Pressed' -and $script:dragFrom) {
        $cur = $e.GetPosition($window)
        if ([math]::Abs($cur.X - $script:dragFrom.X) -gt 8 -or [math]::Abs($cur.Y - $script:dragFrom.Y) -gt 8) {
          $script:dragFrom = $null
          try {
            $data = New-Object System.Windows.DataObject
            $data.SetData([System.Windows.DataFormats]::FileDrop, [string[]]@([string]$s.Tag))
            [void][System.Windows.DragDrop]::DoDragDrop($s, $data, [System.Windows.DragDropEffects]::Copy)
          } catch { Log ('shelf drag: ' + $_.Exception.Message) }
        }
      }
    })

    $x = New-Object System.Windows.Controls.Button
    $x.Style = $window.FindResource('B')
    $x.Content = [string][char]0x2715
    $x.Tag = $p
    $x.FontSize = 11
    $x.Padding = New-Object System.Windows.Thickness(8, 5, 8, 5)
    $x.Margin = New-Object System.Windows.Thickness(3, 0, 0, 0)
    $x.Background = [Windows.Media.Brushes]::Transparent
    $x.Add_Click({ param($s, $e) $null = $script:shelf.Remove([string]$s.Tag); Save-Shelf; RenderShelf })
    [System.Windows.Controls.Grid]::SetColumn($x, 1)
    $null = $row.Children.Add($b)
    $null = $row.Children.Add($x)
    $null = $ui.ShelfList.Children.Add($row)
  }
}

# файлы, брошенные на остров: он раскрывается сам и открывает полку
$ui.Island.AllowDrop = $true
$ui.Island.Add_DragEnter({
  param($s, $e)
  if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
    $e.Effects = [System.Windows.DragDropEffects]::Copy
    if ($script:tab -ne 'Shelf') { ShowTab 'Shelf' }
    if (-not $script:expanded) { SetExpanded $true }
  } else { $e.Effects = [System.Windows.DragDropEffects]::None }
  $e.Handled = $true
})
$ui.Island.Add_DragOver({
  param($s, $e)
  $e.Effects = if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { [System.Windows.DragDropEffects]::Copy } else { [System.Windows.DragDropEffects]::None }
  $e.Handled = $true
})
$ui.Island.Add_Drop({
  param($s, $e)
  try {
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
      Add-ToShelf ([string[]]$e.Data.GetData([System.Windows.DataFormats]::FileDrop))
    }
  } catch { Log ('drop: ' + $_.Exception.Message) }
  $e.Handled = $true
})

# ---------- командная строка (Ctrl+Alt+Space) ----------
Add-Type -AssemblyName System.Data
$script:apps = @{
  'калькулятор' = 'calc.exe'; 'calc' = 'calc.exe'; 'блокнот' = 'notepad.exe'; 'notepad' = 'notepad.exe'
  'проводник' = 'explorer.exe'; 'explorer' = 'explorer.exe'; 'диспетчер' = 'taskmgr.exe'; 'taskmgr' = 'taskmgr.exe'
  'настройки' = 'ms-settings:'; 'settings' = 'ms-settings:'; 'снимок' = 'ms-screenclip:'; 'snip' = 'ms-screenclip:'
}
$script:engines = @{
  'g' = 'https://www.google.com/search?q='; 'я' = 'https://yandex.ru/search/?text='; 'y' = 'https://yandex.ru/search/?text='
  'yt' = 'https://www.youtube.com/results?search_query='; 'sc' = 'https://soundcloud.com/search?q='; 'м' = 'https://music.yandex.ru/search?text='
}

function Parse-Cmd($text) {
  $t = ([string]$text).Trim()
  if (-not $t) { return @{ kind = 'none'; label = '' } }
  $low = $t.ToLower()
  if ($t -match '^[\d\s\+\-\*/\(\)\.,%]+$' -and $t -match '[\+\-\*/%]' -and $t -match '\d') {
    try {
      $r = (New-Object System.Data.DataTable).Compute($t.Replace(',', '.'), $null)
      $d = [double]$r
      if (-not [double]::IsNaN($d) -and -not [double]::IsInfinity($d)) {
        $txt = [math]::Round($d, 10).ToString([Globalization.CultureInfo]::InvariantCulture)
        return @{ kind = 'calc'; label = '= ' + $txt + '   (Enter - скопировать)'; arg = $txt }
      }
    } catch { }
    return @{ kind = 'none'; label = '...' }
  }
  if ($t -match '^(?:t|т|timer|таймер)\s+(\d{1,3})$') {
    $m = [int]$matches[1]
    if ($m -ge 1) { return @{ kind = 'timer'; label = 'Таймер на ' + $m + ' мин'; arg = $m } }
  }
  if ($t -match '^(?:n|н|note|заметка)\s+(.+)$') {
    $n = $matches[1]
    return @{ kind = 'note'; label = 'В заметки: ' + $n; arg = $n }
  }
  if ($t -match '^(?:напомни(?:ть)?|remind)\s+(.+)$') {
    $rp = $null
    try { $rp = Parse-Reminder ([string]$matches[1]) (Get-Date) } catch { }
    if ($rp) { return @{ kind = 'remind'; label = ('Напомнить ' + (Fmt-RemTime $rp.at) + ': ' + $rp.text); arg = $rp } }
    return @{ kind = 'none'; label = 'Не понял время. Пример: напомни завтра в 9 позвонить' }
  }
  if ($low -eq 'lock' -or $low -eq 'блок') { return @{ kind = 'lock'; label = 'Заблокировать компьютер' } }
  if ($low -eq 'загрузки' -or $low -eq 'downloads') { return @{ kind = 'dl'; label = 'Открыть папку загрузок' } }
  if ($script:apps.ContainsKey($low)) { return @{ kind = 'app'; label = 'Открыть: ' + $t; arg = $script:apps[$low] } }
  if ($t -match '^(\S+)\s+(.+)$' -and $script:engines.ContainsKey($matches[1])) {
    $url = $script:engines[$matches[1]] + [uri]::EscapeDataString($matches[2])
    return @{ kind = 'url'; label = 'Поиск: ' + $matches[2]; arg = $url }
  }
  if ($t -match '^(https?://\S+|www\.\S+|[\w-]+(\.[\w-]+)*\.(com|ru|org|net|io|dev|app|me|tv|ai|gg|by|ua|kz|su|xyz|co|ly)(/\S*)?)$') {
    $u = if ($t -match '^https?://') { $t } else { 'https://' + $t }
    return @{ kind = 'url'; label = 'Открыть сайт: ' + $t; arg = $u }
  }
  return @{ kind = 'url'; label = 'Поиск в Google: ' + $t; arg = ('https://www.google.com/search?q=' + [uri]::EscapeDataString($t)) }
}

function Run-Cmd {
  $c = Parse-Cmd $ui.CmdBox.Text
  if ($c.kind -eq 'none') { return }
  $ui.CmdBox.Text = ''
  SetExpanded $false
  try {
    switch ($c.kind) {
      'calc' {
        [System.Windows.Clipboard]::SetText([string]$c.arg)
        $script:lastClip = [string]$c.arg
        Show-Toast ([char]::ConvertFromUtf32(0x1F9EE)) ([string]$c.arg) 'Скопировано' $null
      }
      'timer' {
        SetTimer ([int]$c.arg * 60)
        $script:tRun = $true
        $timerTick.Start()
        ShowTimer
        Show-Toast ([char]::ConvertFromUtf32(0x23F1)) 'Таймер запущен' ([string]$c.arg + ' мин') $null
      }
      'note' {
        if ($script:noteIdx -ne 0) { Switch-Note 0 }
        $cur = [string]$ui.NotesBox.Text
        $ui.NotesBox.Text = if ($cur.Trim()) { $cur.TrimEnd() + "`r`n" + $c.arg } else { [string]$c.arg }
        Show-Toast ([char]::ConvertFromUtf32(0x1F4DD)) 'Заметка добавлена' ([string]$c.arg) $null
      }
      'remind' {
        Add-Reminder ([DateTime]$c.arg.at) ([string]$c.arg.text)
        Show-Toast ([char]::ConvertFromUtf32(0x1F514)) 'Напоминание добавлено' ((Fmt-RemTime ([DateTime]$c.arg.at)) + ': ' + [string]$c.arg.text) $null
      }
      'lock' { Start-Process rundll32.exe 'user32.dll,LockWorkStation' }
      'dl' { Start-Process -FilePath $script:dlDir }
      'app' { Start-Process -FilePath ([string]$c.arg) }
      'url' { Start-Process -FilePath ([string]$c.arg) }
    }
  } catch { Log ('cmd: ' + $_.Exception.Message) }
}

function Open-Cmd {
  ShowTab 'Cmd'
  if (-not $script:expanded) { SetExpanded $true }
  $ui.CmdBox.Text = ''
  $ui.CmdHint.Text = ''
  $ui.CmdHelp.Visibility = 'Visible'
  try {
    $h = (New-Object System.Windows.Interop.WindowInteropHelper($window)).Handle
    [HotKey]::Focus($h)
    $window.Activate()
  } catch { Log ('cmd focus: ' + $_.Exception.Message) }
  $null = $ui.CmdBox.Focus()
  [System.Windows.Input.Keyboard]::Focus($ui.CmdBox) | Out-Null
}

$ui.CmdBox.Add_TextChanged({
  $c = Parse-Cmd $ui.CmdBox.Text
  $ui.CmdHint.Text = [string]$c.label
  $ui.CmdHelp.Visibility = if ($ui.CmdBox.Text) { 'Collapsed' } else { 'Visible' }
})
$ui.CmdBox.Add_KeyDown({
  param($s, $e)
  if ($e.Key -eq 'Return') { Run-Cmd; $e.Handled = $true } elseif ($e.Key -eq 'Escape') { $ui.CmdBox.Text = ''; SetExpanded $false; $e.Handled = $true }
})

$script:hkDown = $false
$script:hkNext = @{}

function Hk-Fire($vk, $repeat) {
  if ([HotKey]::Down($vk)) {
    $now = [DateTime]::UtcNow
    if (-not $script:hkNext.ContainsKey($vk)) { $script:hkNext[$vk] = $now.AddMilliseconds(380); return $true }
    if ($repeat -and $now -ge $script:hkNext[$vk]) { $script:hkNext[$vk] = $now.AddMilliseconds(110); return $true }
    return $false
  }
  $script:hkNext.Remove($vk)
  return $false
}

function Vol-Step($delta) {
  try {
    $v = [math]::Max(0.0, [math]::Min(1.0, [double][Audio]::Volume + $delta))
    Set-Vol $v
    $script:volHkAt = [DateTime]::UtcNow
    $n = [int][math]::Round($v * 10)
    $bar = (([string][char]0x25AE) * $n) + (([string][char]0x25AF) * (10 - $n))
    Show-Toast ([char]::ConvertFromUtf32(0x1F50A)) ('Громкость ' + [int][math]::Round($v * 100) + '%') $bar $null 1400
  } catch { Log ('hk vol: ' + $_.Exception.Message) }
}

$hkTimer = New-Object System.Windows.Threading.DispatcherTimer
$hkTimer.Interval = [TimeSpan]::FromMilliseconds(60)
$hkTimer.Add_Tick({
  try {
    $mod2 = if ($cfg.hkmod -eq 'cs') { [HotKey]::Down(0x10) } else { [HotKey]::Down(0x12) }
    $mods = [HotKey]::Down(0x11) -and $mod2
    $d = $mods -and [HotKey]::Down(0x20)
    if ($d -and -not $script:hkDown) { Open-Cmd }
    $script:hkDown = $d
    if ($mods -and $cfg.hotkeys -and -not $d) {
      if (Hk-Fire 0x27 $false) { MediaCmd 'next' } elseif (Hk-Fire 0x25 $false) { MediaCmd 'prev' } elseif (Hk-Fire 0x26 $true) { Vol-Step 0.04 } elseif (Hk-Fire 0x28 $true) { Vol-Step -0.04 } elseif (Hk-Fire 0x50 $false) { MediaCmd 'toggle'; Show-Toast ([char]::ConvertFromUtf32(0x23EF)) 'Плеер' 'Пауза / воспроизведение' $null 1300 } elseif (Hk-Fire 0x4D $false) { Toggle-Mute } elseif (Hk-Fire 0x4C $false) {
        $cfg.pilllyric = -not [bool]$cfg.pilllyric
        Refresh-LyrPillBtn
        $saveTimer.Stop()
        $saveTimer.Start()
        Show-Toast ([char]::ConvertFromUtf32(0x1F3A4)) 'Текст в капсуле' $(if ($cfg.pilllyric) { 'включён' } else { 'выключен' }) $null 1300
      }
    } else { $script:hkNext.Clear() }
  } catch { }
})
$hkTimer.Start()

# ---------- строка текста в свёрнутом острове ----------
$script:collLyr = $false
$script:pillTxt = ''
function Update-PillLyric {
  if ($script:expanded -or $script:toast) { return }
  $L = $script:lyr
  $txt = ''
  if ($cfg.pilllyric -and $cfg.lyrics -and $script:playing -and $L.state -eq 'sync') {
    $pos = [double]$script:ownPos + $script:lyrOff + ([DateTime]::UtcNow - $script:lastTick).TotalSeconds
    $i = -1
    for ($k = 0; $k -lt $L.t.Count; $k++) { if ($L.t[$k] -le $pos) { $i = $k } else { break } }
    if ($i -ge 0) { $txt = [string]$L.l[$i] }
  }
  if ($txt) {
    if ($txt -ne $script:pillTxt) {
      $script:pillTxt = $txt
      $ui.PillLyric.Text = $txt
      $ui.PillLyric.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
      $ui.PillLyric.Opacity = 0.15
      Animate $ui.PillLyric ([System.Windows.UIElement]::OpacityProperty) 1 220 $fadeEase
    }
    if (-not $script:collLyr) {
      $script:collLyr = $true
      $script:collW = $script:baseW + 104
      $script:collH = 56
      Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $script:collW 420 $openEase
      Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) 56 420 $openEase
    }
  } else {
    if ($script:pillTxt) { $script:pillTxt = ''; Animate $ui.PillLyric ([System.Windows.UIElement]::OpacityProperty) 0 160 $fadeEase }
    if ($script:collLyr) {
      $script:collLyr = $false
      $script:collW = $script:baseW
      $script:collH = 34
      Animate $ui.Island ([System.Windows.FrameworkElement]::WidthProperty) $script:collW 300 $closeEase
      Animate $ui.Island ([System.Windows.FrameworkElement]::HeightProperty) 34 300 $closeEase
    }
  }
}
$pillTimer = New-Object System.Windows.Threading.DispatcherTimer
$pillTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:pillErr = $false
$pillTimer.Add_Tick({ try { Update-PillLyric } catch { if (-not $script:pillErr) { $script:pillErr = $true; Log ('pill lyric: ' + $_.Exception.Message) } } })
$pillTimer.Start()

# ---------- запуск без окна консоли ----------
$script:launcherPath = Join-Path (Split-Path -Parent $script:selfPath) 'Isle.vbs'
function Ensure-Launcher {
  try {
    $lines = @(
      'Set fso = CreateObject("Scripting.FileSystemObject")',
      'd = fso.GetParentFolderName(WScript.ScriptFullName)',
      'If WScript.Arguments.Count > 0 Then WScript.Sleep 2500',
      'CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & d & "\isle.ps1""", 0, False'
    )
    $txt = ($lines -join "`r`n") + "`r`n"
    $cur = $null
    if (Test-Path $script:launcherPath) { $cur = [IO.File]::ReadAllText($script:launcherPath) }
    if ($cur -ne $txt) { [IO.File]::WriteAllText($script:launcherPath, $txt, [Text.Encoding]::ASCII) }
  } catch { Log ('launcher: ' + $_.Exception.Message) }
}
try {
  if (Get-Autostart) {
    $curRun = [string](Get-ItemProperty -Path $script:runKey -Name 'Isle').Isle
    if ($curRun -notlike '*Isle.vbs*') { Set-Autostart $true }
  } else { Ensure-Launcher }
} catch { Log ('autostart migrate: ' + $_.Exception.Message) }

# ---------- обновление из архива или файла ----------
function Read-UpdateZip($zip) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $z = [System.IO.Compression.ZipFile]::OpenRead($zip)
  try {
    $e = $z.Entries | Where-Object { $_.Name -eq 'isle.ps1' } | Select-Object -First 1
    if (-not $e) { return $null }
    $ms = New-Object System.IO.MemoryStream
    $st = $e.Open()
    try { $st.CopyTo($ms) } finally { $st.Dispose() }
    $bytes = $ms.ToArray()
    $ms.Dispose()
    $sha = $null
    $ve = $z.Entries | Where-Object { $_.Name -eq 'version.json' } | Select-Object -First 1
    if ($ve) {
      $rd = New-Object System.IO.StreamReader($ve.Open(), [Text.Encoding]::UTF8)
      try { $sha = [string](($rd.ReadToEnd() | ConvertFrom-Json).sha256) } finally { $rd.Dispose() }
    }
    return @{ bytes = $bytes; sha = $sha }
  } finally { $z.Dispose() }
}

function Get-BytesVersion($bytes) {
  $txt = [Text.Encoding]::UTF8.GetString($bytes)
  if ($txt -match "appVersion = '([\d\.]+)'") { return $matches[1] }
  return $null
}

# возвращает текст ошибки или $null (тогда остров перезапускается)
function Install-IsleBytes($bytes, $sha) {
  $txt = [Text.Encoding]::UTF8.GetString($bytes)
  if ($bytes.Length -lt 50000 -or $txt -notmatch 'IsleLiteSingleInstance') { return 'Это не isle.ps1' }
  if ($sha) {
    $h = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes))).Replace('-', '').ToLower()
    if ($h -ne ([string]$sha).ToLower()) { return 'Файл повреждён: хэш не совпал' }
  }
  if (-not $script:selfPath -or -not (Test-Path $script:selfPath)) { return 'Не найден путь к isle.ps1' }
  Copy-Item -Path $script:selfPath -Destination ($script:selfPath + '.bak') -Force
  [IO.File]::WriteAllBytes($script:selfPath, $bytes)
  try { $cfg.lastver = $script:appVersion; $cfg | ConvertTo-Json | Set-Content -Path $cfgFile -Encoding UTF8 } catch { }
  Restart-Self
  return $null
}

# новый Isle*.zip в Загрузках: остров обновляется сам
function Get-DownloadsDirX {
  try {
    $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-ACA1A0AF4C32}'
    if ($v) { return [Environment]::ExpandEnvironmentVariables([string]$v) }
  } catch { }
  return (Join-Path $env:USERPROFILE 'Downloads')
}
$script:updSeen = @{}
$dlScan = New-Object System.Windows.Threading.DispatcherTimer
$dlScan.Interval = [TimeSpan]::FromSeconds(20)
$dlScan.Add_Tick({
  try {
    if (-not $cfg.autoupd -or $script:updJob) { return }
    $dir = Get-DownloadsDirX
    if (-not (Test-Path $dir)) { return }
    $now = [DateTime]::Now
    $files = @(Get-ChildItem -Path $dir -Filter 'Isle*.zip' -File -ErrorAction SilentlyContinue | Where-Object { ($now - $_.LastWriteTime).TotalMinutes -lt 30 -and ($now - $_.LastWriteTime).TotalSeconds -gt 3 } | Sort-Object LastWriteTime -Descending)
    foreach ($f in $files) {
      $key = $f.FullName + '|' + $f.LastWriteTime.Ticks
      if ($script:updSeen.ContainsKey($key)) { continue }
      $script:updSeen[$key] = $true
      $r = $null
      try { $r = Read-UpdateZip $f.FullName } catch { continue }
      if (-not $r) { continue }
      $ver = Get-BytesVersion $r.bytes
      if (-not $ver -or [version]$ver -le [version]$script:appVersion) { continue }
      Upd-Status ('Устанавливаю ' + $ver + '...')
      $err = Install-IsleBytes $r.bytes $r.sha
      if ($err) { Upd-Status $err; Log ('auto update: ' + $err) }
      return
    }
  } catch { Log ('dl scan: ' + $_.Exception.Message) }
})
$dlScan.Start()

# после обновления показываем, что оно прошло
$script:verTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:verTimer.Interval = [TimeSpan]::FromSeconds(3)
$script:verTimer.Add_Tick({
  $script:verTimer.Stop()
  try {
    if ($cfg.lastver -and ([string]$cfg.lastver -ne $script:appVersion)) {
      Show-Toast ([char]::ConvertFromUtf32(0x2728)) 'Isle обновлён' ('Версия ' + $script:appVersion) $null 3500
    }
    if ([string]$cfg.lastver -ne $script:appVersion) { $cfg.lastver = $script:appVersion; $saveTimer.Stop(); $saveTimer.Start() }
  } catch { }
})
$script:verTimer.Start()

# ---------- обновление в один клик ----------
$script:updJob = $null
$script:updStage = ''
$script:updInfo = $null
$script:updStart = [DateTime]::UtcNow
$ui.UpdUrl.Text = [string]$cfg.updurl
$ui.UpdUrl.Add_TextChanged({ $cfg.updurl = $ui.UpdUrl.Text.Trim(); $saveTimer.Stop(); $saveTimer.Start() })
$ui.UpdText.Text = 'Версия ' + $script:appVersion
$updPoll = New-Object System.Windows.Threading.DispatcherTimer
$updPoll.Interval = [TimeSpan]::FromMilliseconds(400)

function Upd-Status($t) {
  $ui.UpdText.Text = [string]$t
  try { if ($script:setUpdText) { $script:setUpdText.Text = [string]$t } } catch { }
}

function Start-UpdJob($stage, $url) {
  if ($script:updJob) { return }
  $script:updStage = $stage
  $script:updStart = [DateTime]::UtcNow
  Log ('update ' + $stage + ' GET ' + $url)
  $script:updJob = Start-Job -ArgumentList ($url + '?t=' + [DateTime]::UtcNow.Ticks), $stage -ScriptBlock {
    param($u, $st)
    $ErrorActionPreference = 'Stop'
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $wc = New-Object Net.WebClient
      $wc.Encoding = [Text.Encoding]::UTF8
      $wc.Headers['User-Agent'] = 'IsleLite'
      if ($st -eq 'check') { $wc.DownloadString($u) } else { [Convert]::ToBase64String($wc.DownloadData($u)) }
    } catch {
      'ERR:' + $_.Exception.Message
    }
  }
  $updPoll.Start()
}

function Restart-Self {
  Ensure-Launcher
  Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wscript.exe') -ArgumentList ('//B //Nologo "' + $script:launcherPath + '" wait')
  $tray.Visible = $false
  $tray.Dispose()
  $window.Close()
}

function Uninstall-Isle {
  try {
    $nl = [Environment]::NewLine
    $a1 = [System.Windows.Forms.MessageBox]::Show('Удалить Isle с этого компьютера?' + $nl + 'Будут удалены автозапуск, ярлыки и программа.', 'Isle', 'YesNo', 'Question')
    if ($a1 -ne 'Yes') { return }
    $a2 = [System.Windows.Forms.MessageBox]::Show('Удалить также настройки, заметки и лог?' + $nl + $dataDir, 'Isle', 'YesNo', 'Question')
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Isle' -ErrorAction SilentlyContinue
    Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Isle' -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Isle.lnk') -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Isle.lnk') -Force -ErrorAction SilentlyContinue
    $dir = Split-Path -Parent $script:selfPath
    $inst = Join-Path $env:LOCALAPPDATA 'Programs\Isle'
    $targets = @()
    if ($dir -ieq $inst) { $targets += $dir }
    if ($a2 -eq 'Yes') { $targets += $dataDir }
    if ($targets.Count -gt 0) {
      $cmd = '/c ping 127.0.0.1 -n 4 >nul'
      foreach ($t in $targets) { $cmd += ' & rmdir /s /q "' + $t + '"' }
      Start-Process -FilePath cmd.exe -ArgumentList $cmd -WindowStyle Hidden
    }
    if ($dir -ine $inst) { [void][System.Windows.Forms.MessageBox]::Show('Isle запущен не из папки установки. Папку с файлами удали вручную:' + $nl + $dir, 'Isle', 'OK', 'Information') }
    $tray.Visible = $false
    $tray.Dispose()
    $window.Close()
  } catch { Log ('uninstall: ' + $_.Exception.Message) }
}

function Apply-Update($b64) {
  $info = $script:updInfo
  $bytes = [Convert]::FromBase64String([string]$b64)
  if (-not $info.sha256) { Upd-Status 'В version.json нет sha256'; return }
  $h = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes))).Replace('-', '').ToLower()
  if ($h -ne ([string]$info.sha256).ToLower()) { Upd-Status 'Файл повреждён: хэш не совпал'; return }
  $txt = [Text.Encoding]::UTF8.GetString($bytes)
  if ($bytes.Length -lt 50000 -or $txt -notmatch 'IsleLiteSingleInstance') { Upd-Status 'Файл не похож на Isle'; return }
  if (-not $script:selfPath -or -not (Test-Path $script:selfPath)) { Upd-Status 'Не найден путь к isle.ps1'; return }
  Copy-Item -Path $script:selfPath -Destination ($script:selfPath + '.bak') -Force
  [IO.File]::WriteAllBytes($script:selfPath, $bytes)
  Upd-Status 'Перезапуск...'
  Restart-Self
}

$updPoll.Add_Tick({
  $j = $script:updJob
  if (-not $j) { $updPoll.Stop(); return }
  if ($j.State -eq 'Running' -or $j.State -eq 'NotStarted') {
    if (([DateTime]::UtcNow - $script:updStart).TotalSeconds -gt 40) {
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      $script:updJob = $null
      $updPoll.Stop()
      Upd-Status 'Нет ответа'
    }
    return
  }
  $updPoll.Stop()
  $script:updJob = $null
  $one = $script:updOne
  $script:updOne = $false
  $st = $j.State
  $out = Receive-Job $j -ErrorAction SilentlyContinue | Select-Object -Last 1
  Remove-Job $j -Force -ErrorAction SilentlyContinue
  try {
    if ($out -and ([string]$out).StartsWith('ERR:')) {
      $m = ([string]$out).Substring(4)
      if ($m -match '404') { $m = '404: файла нет по этому адресу' } elseif ($m.Length -gt 60) { $m = $m.Substring(0, 60) }
      Upd-Status ('Ошибка: ' + $m)
      Log ('update: ' + $out)
      return
    }
    if ($st -eq 'Failed' -or -not $out) { Upd-Status 'Нет ответа: проверь сеть'; return }
    if ($script:updStage -eq 'check') {
      $info = ([string]$out) | ConvertFrom-Json
      if ([version][string]$info.version -gt [version]$script:appVersion) {
        $script:updInfo = $info
        Upd-Status ('Доступна ' + $info.version)
        $ui.UpdBtn.Content = 'Обновить'
        if ($one -and -not $script:updAuto) {
          $uu1 = ([string]$cfg.updurl).Trim()
          if (-not $uu1) { $uu1 = $script:defUpdUrl }
          $ff1 = if ($info.file) { [string]$info.file } else { 'isle.ps1' }
          Upd-Status ('Скачиваю ' + $info.version + '...')
          Start-UpdJob 'apply' ($uu1.Substring(0, $uu1.LastIndexOf('/') + 1) + $ff1)
        } elseif ($script:updAuto) {
          $script:updAuto = $false
          if ($cfg.autoupd) {
            $uu = ([string]$cfg.updurl).Trim()
            if (-not $uu) { $uu = $script:defUpdUrl }
            $ff = if ($info.file) { [string]$info.file } else { 'isle.ps1' }
            Upd-Status ('Скачиваю ' + $info.version + '...')
            Start-UpdJob 'apply' ($uu.Substring(0, $uu.LastIndexOf('/') + 1) + $ff)
          } else { Show-Toast ([char]::ConvertFromUtf32(0x2728)) ('Доступна версия ' + $info.version) 'Настройки - Обновления' $null 5000 }
        }
      } else { $script:updAuto = $false; Upd-Status ('Последняя версия ' + $script:appVersion) }
    } else { Apply-Update $out }
  } catch { Upd-Status 'Ошибка обновления'; Log ('update: ' + $_.Exception.Message) }
})

$ui.UpdFile.Add_Click({
  try {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Isle: архив или isle.ps1 (*.zip;*.ps1)|*.zip;*.ps1'
    $dlg.Title = 'Выбери Isle-Release.zip или isle.ps1'
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $bytes = $null
    $sha = $null
    if ($dlg.FileName -like '*.zip') {
      $r = Read-UpdateZip $dlg.FileName
      if (-not $r) { Upd-Status 'В архиве нет isle.ps1'; return }
      $bytes = $r.bytes
      $sha = $r.sha
    } else { $bytes = [IO.File]::ReadAllBytes($dlg.FileName) }
    $v = Get-BytesVersion $bytes
    Upd-Status ('Устанавливаю ' + $v + '...')
    $err = Install-IsleBytes $bytes $sha
    if ($err) { Upd-Status $err }
  } catch { Upd-Status 'Ошибка обновления'; Log ('update file: ' + $_.Exception.Message) }
})

$ui.UpdBtn.Add_Click({
  $u = ([string]$cfg.updurl).Trim()
  if (-not $u) { $u = $script:defUpdUrl }
  if ($u -match '^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$') { $u = 'https://raw.githubusercontent.com/' + $matches[1] + '/' + $matches[2] + '/' + $matches[3] }
  $u = $u -replace '^(https?://)?(raw\.)?githubusercontent\.com', 'https://raw.githubusercontent.com'
  if ($u -match '^github') { $u = 'https://' + $u }
  if ($u -ne ([string]$cfg.updurl).Trim()) { $ui.UpdUrl.Text = $u }
  if (-not $u) { Upd-Status 'Вставь ссылку на version.json'; return }
  if ($u -notmatch '^https://') { Upd-Status 'Нужна ссылка https://'; return }
  $base = $u.Substring(0, $u.LastIndexOf('/') + 1)
  if ($script:updInfo) {
    $f = if ($script:updInfo.file) { [string]$script:updInfo.file } else { 'isle.ps1' }
    Upd-Status 'Скачиваю...'
    Start-UpdJob 'apply' ($base + $f)
  } else {
    Upd-Status 'Проверяю...'
    $script:updOne = $true
    Start-UpdJob 'check' $u
  }
})

# автопроверка новой версии: через 20 с после запуска и каждые 6 часов
$updAutoTimer = New-Object System.Windows.Threading.DispatcherTimer
$updAutoTimer.Interval = [TimeSpan]::FromSeconds(20)
$updAutoTimer.Add_Tick({
  $updAutoTimer.Interval = [TimeSpan]::FromHours(6)
  try {
    if ($script:updJob) { return }
    $u = ([string]$cfg.updurl).Trim()
    if (-not $u) { $u = $script:defUpdUrl }
    if ($u -notmatch '^https://') { return }
    $script:updAuto = $true
    $script:updInfo = $null
    Start-UpdJob 'check' $u
  } catch { Log ('auto check: ' + $_.Exception.Message) }
})
$updAutoTimer.Start()

# ---------- текст песни (LRCLIB + NetEase) ----------
$script:lyr = @{ state = 'none'; t = [double[]]@(); l = [string[]]@(); plain = ''; idx = -2; durChecked = $false; synced = '' }
$script:lyrCache = @{}
$script:lyrKey = ''
$script:lyrTitle = ''
$script:lyrArtist = ''
$script:lyrOff = 0.3
$script:lyrCands = @()
$script:lyrOffFile = Join-Path $dataDir 'lyroffs.json'
$script:lyrOffs = @{}
try {
  if (Test-Path $script:lyrOffFile) {
    $o = Get-Content $script:lyrOffFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in $o.PSObject.Properties) { $script:lyrOffs[$p.Name] = [double]$p.Value }
  }
} catch { }
function Save-LyrOff {
  try {
    if ($script:lyrKey) { $script:lyrOffs[$script:lyrKey] = $script:lyrOff }
    if ($script:lyrOffs.Count -gt 400) { $script:lyrOffs.Clear(); $script:lyrOffs[$script:lyrKey] = $script:lyrOff }
    [IO.File]::WriteAllText($script:lyrOffFile, ($script:lyrOffs | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
  } catch { }
}
$lyrPoll = New-Object System.Windows.Threading.DispatcherTimer

function Parse-Lrc($text) {
  $t = New-Object 'System.Collections.Generic.List[double]'
  $l = New-Object 'System.Collections.Generic.List[string]'
  foreach ($line in ($text -split "`n")) {
    $m = [regex]::Matches($line, '\[(\d+):(\d+(?:[\.,]\d+)?)\]')
    if ($m.Count -eq 0) { continue }
    $txt = ($line -replace '\[[^\]]*\]', '' -replace '<[^>]*>', '').Trim()
    foreach ($x in $m) {
      $sec = [double]::Parse($x.Groups[2].Value.Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture)
      $t.Add([double]$x.Groups[1].Value * 60 + $sec)
      $l.Add($txt)
    }
  }
  $ta = $t.ToArray()
  $la = $l.ToArray()
  [Array]::Sort($ta, $la)
  return @{ t = $ta; l = $la }
}

# ---------- текст песни сбоку от острова (отдельная карточка, выезжает вправо) ----------
$script:sideWin = $null
$script:sideUi = $null
$script:sideShown = $false
$script:sideFail = $false
$script:sideW = 250.0

$script:sideXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="{x:Null}" Topmost="True" ShowInTaskbar="False"
        ResizeMode="NoResize" ShowActivated="False" Focusable="False" Width="250" Height="236"
        FontFamily="Segoe UI Variable Text, Segoe UI, Segoe UI Emoji">
  <Border x:Name="SRoot" Background="Black" CornerRadius="22" BorderThickness="1" ClipToBounds="True">
    <Border.BorderBrush>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#42FFFFFF" Offset="0"/><GradientStop Color="#0FFFFFFF" Offset="1"/></LinearGradientBrush>
    </Border.BorderBrush>
    <Grid>
      <Border x:Name="STint" Opacity="0.28" CornerRadius="22"/>
      <TextBlock Text="ТЕКСТ" Foreground="#55555f" FontSize="9.5" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,14,0,0"/>
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Width="218" Margin="0,8,0,0">
        <TextBlock x:Name="SPrev2" Foreground="#34343a" FontSize="12" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,0,6"/>
        <TextBlock x:Name="SPrev" Foreground="#5a5a62" FontSize="13" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,0,9"/>
        <TextBlock x:Name="SCur" Foreground="White" FontSize="18" FontWeight="SemiBold" TextAlignment="Center" TextWrapping="Wrap" MaxHeight="92" TextTrimming="CharacterEllipsis">
          <TextBlock.RenderTransform><TranslateTransform x:Name="SShift"/></TextBlock.RenderTransform>
        </TextBlock>
        <TextBlock x:Name="SNext" Foreground="#7a7a84" FontSize="13" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,9,0,0"/>
        <TextBlock x:Name="SNext2" Foreground="#44444b" FontSize="12" TextAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,6,0,0"/>
      </StackPanel>
    </Grid>
  </Border>
</Window>
'@

function Ensure-SideWin {
  if ($script:sideWin) { return }
  $w = [Windows.Markup.XamlReader]::Parse([string]$script:sideXaml)
  $u = @{}
  foreach ($n in 'STint', 'SPrev2', 'SPrev', 'SCur', 'SNext', 'SNext2', 'SShift', 'SRoot') { $u[$n] = $w.FindName($n) }
  $script:sideUi = $u
  $script:sideWin = $w
  $w.Add_MouseEnter({ $script:sideHover = $true })
  $w.Add_MouseLeave({ $script:sideHover = $false; if ($script:expanded) { $script:collGrace.Stop(); $script:collGrace.Start() } })
}

function Set-SideText($p2, $p1, $cur, $n1, $n2, $dim) {
  $u = $script:sideUi
  if (-not $u) { return }
  $u.SPrev2.Text = [string]$p2
  $u.SPrev.Text = [string]$p1
  $u.SNext.Text = [string]$n1
  $u.SNext2.Text = [string]$n2
  $u.SCur.Text = [string]$cur
  $u.SCur.Foreground = if ($dim) { ToBrush '#8b8b93' } else { [Windows.Media.Brushes]::White }
  $u.SCur.FontSize = if ($dim) { 14 } elseif (([string]$cur).Length -gt 44) { 15 } else { 18 }
  try { $u.SShift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $lyrShiftAnim) } catch { }
}

function Show-Side {
  if ($script:sideShown) { return }
  try {
    Ensure-SideWin
    $w = $script:sideWin
    $sw = [double][System.Windows.SystemParameters]::PrimaryScreenWidth
    $cx = [double]$window.Left + [double]$window.Width / 2.0
    $gap = 8.0
    $dir = 1
    if ($cx + 250.0 + $gap + $script:sideW -gt $sw) { $dir = -1 }
    $endLeft = if ($dir -eq 1) { $cx + 250.0 + $gap } else { $cx - 250.0 - $gap - $script:sideW }
    $startLeft = if ($dir -eq 1) { $endLeft - 60.0 } else { $endLeft + 60.0 }
    $script:sideU.Stop()
    $w.BeginAnimation([System.Windows.Window]::LeftProperty, $null)
    $w.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
    $w.Top = [double]$window.Top
    $w.Height = 236
    $w.Width = $script:sideW
    $w.Left = $startLeft
    $w.Opacity = 0
    try { $script:sideUi.STint.Background = $ui.Tint.Background } catch { }
    try { $script:sideUi.SRoot.CornerRadius = New-Object System.Windows.CornerRadius([double]$ui.Island.CornerRadius.TopLeft) } catch { }
    $w.Show()
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $endLeft
    $a.Duration = [TimeSpan]::FromMilliseconds(420)
    $a.EasingFunction = $openEase
    $w.BeginAnimation([System.Windows.Window]::LeftProperty, $a)
    $o = New-Object System.Windows.Media.Animation.DoubleAnimation
    $o.To = 1.0
    $o.Duration = [TimeSpan]::FromMilliseconds(300)
    $o.EasingFunction = $fadeEase
    $w.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $o)
    $script:sideShown = $true
    Set-LyrView
  } catch { $script:sideFail = $true; Log ('side show: ' + $_.Exception.Message) }
}

function Hide-Side {
  if (-not $script:sideShown) { return }
  $script:sideShown = $false
  $script:sideHover = $false
  try {
    $o = New-Object System.Windows.Media.Animation.DoubleAnimation
    $o.To = 0.0
    $o.Duration = [TimeSpan]::FromMilliseconds(150)
    $o.EasingFunction = $fadeEase
    $script:sideWin.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $o)
    $script:sideU.Stop()
    $script:sideU.Start()
  } catch { Log ('side hide: ' + $_.Exception.Message) }
}

$script:sideU = New-Object System.Windows.Threading.DispatcherTimer
$script:sideU.Interval = [TimeSpan]::FromMilliseconds(200)
$script:sideU.Add_Tick({
  $script:sideU.Stop()
  if (-not $script:sideShown -and $script:sideWin) { try { $script:sideWin.Hide() } catch { } }
})

function Side-On { return ([string]$cfg.lyrmode -ne 'tab' -and [bool]$cfg.sidelyr) }
function Side-Want { return ($script:expanded -and (Side-On) -and -not $script:noMedia -and -not $script:sideFail -and (([DateTime]::UtcNow - $script:openAt).TotalMilliseconds -gt 440)) }

# режим текста: мини-остров сбоку или отдельная вкладка
function Apply-LyrMode {
  $side = ([string]$cfg.lyrmode -ne 'tab')
  $ui.TabLyr.Visibility = if ($side) { 'Collapsed' } else { 'Visible' }
  $ui.LyrOpen.Visibility = if ($side) { 'Visible' } else { 'Collapsed' }
  $ui.LyrBack.Visibility = if ($side) { 'Visible' } else { 'Collapsed' }
  Update-SideLyr
}

function Update-SideLyr {
  $want = Side-Want
  if ($want) { Show-Side } else { Hide-Side }
}

function Update-LyrOpenBtn {
  $on = [bool]$cfg.sidelyr
  $ui.LyrOpen.Background = if ($on) { ToBrush '#33FFFFFF' } else { ToBrush '#14FFFFFF' }
  $ui.LyrOpen.Foreground = if ($on) { [Windows.Media.Brushes]::White } else { ToBrush '#C4C4CE' }
  $ui.LyrOpen.ToolTip = if ($on) { 'Скрыть текст песни' } else { 'Показать текст песни сбоку. Правый клик: на всю панель' }
}

function Show-LyrText($p2, $p1, $cur, $n1, $n2, $dim) {
  Set-SideText $p2 $p1 $cur $n1 $n2 $dim
  $ui.LyrPrev2.Text = [string]$p2
  $ui.LyrPrev.Text = [string]$p1
  $ui.LyrNext.Text = [string]$n1
  $ui.LyrNext2.Text = [string]$n2
  $ui.LyrArt.Visibility = if ($dim) { 'Visible' } else { 'Collapsed' }
  $ui.LyrCur.Text = [string]$cur
  $ui.LyrCur.Foreground = if ($dim) { ToBrush '#8b8b93' } else { [Windows.Media.Brushes]::White }
  $ui.LyrCur.FontSize = if ($dim) { 15 } elseif (([string]$cur).Length -gt 46) { 17 } else { 21 }
}

function Show-LyrOffset { $ui.LyrOffText.Text = ('{0:+0.00;-0.00;0.00}' -f $script:lyrOff) + ' c' }

function Set-LyrView {
  $L = $script:lyr
  $ui.LyrPlainBox.Visibility = if ($L.state -eq 'plain') { 'Visible' } else { 'Collapsed' }
  if ($L.state -eq 'plain') { $ui.LyrArt.Visibility = 'Collapsed'; $ui.LyrPlain.Text = [string]$L.plain; Set-SideText '' '' 'Текст без синхронизации' '' '' $true; return }
  if ($L.state -eq 'loading') { $ui.LyrInfo.Text = ''; Show-LyrText '' '' 'Ищу текст...' '' '' $true } elseif ($L.state -eq 'none') { Show-LyrText '' '' 'Текст не найден' '' '' $true } else { $L.idx = -2 }
}

function Pick-Lyrics($cands) {
  $dur = [double]$script:dur
  $sync = @($cands | Where-Object { $_.synced })
  if ($sync.Count -gt 0) {
    $best = $sync[0]
    $diff = -1.0
    if ($dur -gt 0) {
      $best = $sync | Sort-Object { [math]::Abs([double]$_.dur - $dur) } | Select-Object -First 1
      $diff = [math]::Abs([double]$best.dur - $dur)
    }
    return @{ synced = [string]$best.synced; plain = [string]$best.plain; diff = $diff }
  }
  $pl = @($cands | Where-Object { $_.plain }) | Select-Object -First 1
  if ($pl) { return @{ synced = ''; plain = [string]$pl.plain } }
  return @{ synced = ''; plain = ''; diff = -1.0 }
}

function Show-LyrInfo($diff) {
  if ($diff -lt 0) { $ui.LyrInfo.Text = ''; return }
  if ($diff -le 2) { $ui.LyrInfo.Text = 'Версия совпадает'; $ui.LyrInfo.Foreground = ToBrush '#69DB7C' } elseif ($diff -le 6) { $ui.LyrInfo.Text = 'Версия отличается на ' + [math]::Round($diff) + ' c'; $ui.LyrInfo.Foreground = ToBrush '#FFD43B' } else { $ui.LyrInfo.Text = 'Другая версия (' + [math]::Round($diff) + ' c): подстрой сдвиг'; $ui.LyrInfo.Foreground = ToBrush '#FFA94D' }
}

function Apply-Lyrics($cands) {
  $L = $script:lyr
  $script:lyrCands = @($cands)
  $L.idx = -2
  $L.durChecked = ($script:dur -gt 0)
  $d = Pick-Lyrics $script:lyrCands
  $L.synced = [string]$d.synced
  Show-LyrInfo ([double]$d.diff)
  if ($d.synced) {
    $p = Parse-Lrc ([string]$d.synced)
    if ($p.t.Count -gt 0) { $L.t = $p.t; $L.l = $p.l; $L.state = 'sync'; Set-LyrView; return }
  }
  if ($d.plain) { $L.plain = [string]$d.plain; $L.state = 'plain'; Set-LyrView; return }
  $L.state = 'none'
  Set-LyrView
}

Add-Type -AssemblyName System.Net.Http
function New-LyrClient($useProxy) {
  $h = New-Object System.Net.Http.HttpClientHandler
  $h.UseProxy = $useProxy
  $c = New-Object System.Net.Http.HttpClient($h)
  $c.Timeout = [TimeSpan]::FromSeconds(7)
  [void]$c.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 IsleLite/0.11')
  [void]$c.DefaultRequestHeaders.TryAddWithoutValidation('Referer', 'https://music.163.com/')
  return $c
}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
$script:lyrClient = New-LyrClient $false
$script:lyrProxy = $false
$script:lyrQueue = New-Object System.Collections.ArrayList
$script:lyrTask = $null
$script:lyrCurQ = ''
$script:lyrFallback = @()
$script:lyrNetErr = $false
$script:lyrT0 = [DateTime]::UtcNow

function Build-LyrQueries($title, $artist) {
  $clean = $title -replace '\(.*?\)|\[.*?\]', ''
  $clean = $clean -replace '\s+(feat\.?|ft\.?|featuring)\s+.*$', ''
  $clean = $clean -replace '\s+-\s+(remaster|live|version|radio|remix|edit|mono|stereo|deluxe|bonus|from|official|lyric|audio|video).*$', ''
  $clean = ($clean -replace '\s+', ' ').Trim()
  $art1 = (($artist -split '\s*[,&;/]\s*|\s+(feat\.?|ft\.?|x)\s+')[0]).Trim()
  $qs = New-Object System.Collections.ArrayList
  [void]$qs.Add('L|track_name=' + [uri]::EscapeDataString($clean) + '&artist_name=' + [uri]::EscapeDataString($art1))
  [void]$qs.Add('L|q=' + [uri]::EscapeDataString($art1 + ' ' + $clean))
  if ($clean -match '^(.+?)\s+-\s+(.+)$') {
    $pa = $matches[1]; $pt = $matches[2]
    [void]$qs.Add('L|track_name=' + [uri]::EscapeDataString($pt) + '&artist_name=' + [uri]::EscapeDataString($pa))
    [void]$qs.Add('L|q=' + [uri]::EscapeDataString($pa + ' ' + $pt))
  }
  [void]$qs.Add('L|q=' + [uri]::EscapeDataString($clean))
  [void]$qs.Add('S|' + [uri]::EscapeDataString($art1 + ' ' + $clean))
  [void]$qs.Add('S|' + [uri]::EscapeDataString($clean))
  return ,$qs
}

function Finish-Lyrics($cands) {
  $lyrPoll.Stop()
  $script:lyrTask = $null
  Log ('lyrics: ' + $script:lyrKey + ' -> ' + @($cands).Count + ' variants, ' + [int]([DateTime]::UtcNow - $script:lyrT0).TotalMilliseconds + ' ms')
  if (@($cands).Count -gt 0) {
    if ($script:lyrCache.Count -gt 30) { $script:lyrCache.Clear() }
    $script:lyrCache[$script:lyrKey] = @($cands)
    Apply-Lyrics @($cands)
  } else {
    $script:lyr.state = 'none'
    $ui.LyrInfo.Text = if ($script:lyrNetErr) { 'Нет связи с LRCLIB' } else { '' }
    Set-LyrView
  }
}

function Next-LyrQuery {
  if ($script:lyrQueue.Count -eq 0) { Finish-Lyrics $script:lyrFallback; return }
  $script:lyrCurQ = [string]$script:lyrQueue[0]
  [void]$script:lyrQueue.RemoveAt(0)
  try {
    $kind = $script:lyrCurQ.Substring(0, 1)
    $pl = $script:lyrCurQ.Substring(2)
    $url = if ($kind -eq 'L') { 'https://lrclib.net/api/search?' + $pl } elseif ($kind -eq 'S') { 'https://music.163.com/api/search/get?type=1&limit=8&s=' + $pl } else { 'https://music.163.com/api/song/lyric?lv=1&kv=1&tv=-1&id=' + ($pl -split ';')[0] }
    $script:lyrTask = $script:lyrClient.GetStringAsync($url)
    $lyrPoll.Start()
  } catch {
    $script:lyrNetErr = $true
    Log ('lyrics req: ' + $_.Exception.Message)
    Next-LyrQuery
  }
}

function Start-Lyrics($title, $artist, $force = $false) {
  if (-not $title) { return }
  $script:lyrTitle = $title
  $script:lyrArtist = $artist
  $key = $artist + '|' + $title
  $script:lyrKey = $key
  $script:lyrOff = if ($script:lyrOffs.ContainsKey($key)) { [double]$script:lyrOffs[$key] } else { 0.3 }
  Show-LyrOffset
  if ($force) { $script:lyrCache.Remove($key) }
  if ($script:lyrCache.ContainsKey($key)) { Apply-Lyrics $script:lyrCache[$key]; return }
  $script:lyr.state = 'loading'
  Set-LyrView
  $script:lyrQueue = New-Object System.Collections.ArrayList
  try { foreach ($q in (Build-LyrQueries $title $artist)) { [void]$script:lyrQueue.Add([string]$q) } } catch { Log ('lyrics build: ' + $_.Exception.Message) }
  $script:lyrFallback = @()
  $script:lyrNetErr = $false
  $script:lyrT0 = [DateTime]::UtcNow
  $script:lyrTask = $null
  try { Next-LyrQuery } catch { Log ('lyrics start: ' + $_.Exception.Message); $script:lyr.state = 'none'; Set-LyrView }
}

$lyrPoll.Interval = [TimeSpan]::FromMilliseconds(120)
$lyrPoll.Add_Tick({
  $t = $script:lyrTask
  if (-not $t) { $lyrPoll.Stop(); return }
  if (-not $t.IsCompleted) {
    if (([DateTime]::UtcNow - $script:lyrT0).TotalSeconds -gt 25) { $script:lyrNetErr = $true; $script:lyrQueue.Clear(); Finish-Lyrics $script:lyrFallback }
    return
  }
  $script:lyrTask = $null
  try {
    if ($t.IsFaulted -or $t.IsCanceled) {
      $msg = if ($t.Exception) { $t.Exception.GetBaseException().Message } else { 'cancelled' }
      Log ('lyrics net: ' + $msg)
      if (-not $script:lyrProxy) {
        # прямое соединение не прошло: пробуем через системный прокси и повторяем этот же запрос
        $script:lyrProxy = $true
        $script:lyrClient = New-LyrClient $true
        [void]$script:lyrQueue.Insert(0, $script:lyrCurQ)
      } elseif ($script:lyrCurQ.Substring(0, 1) -eq 'L') { $script:lyrNetErr = $true }
      Next-LyrQuery
      return
    }
    $kind = $script:lyrCurQ.Substring(0, 1)
    if ($kind -eq 'S') {
      $j = ([string]$t.Result) | ConvertFrom-Json
      $songs = @($j.result.songs)
      if ($songs.Count -gt 0 -and $songs[0]) {
        $d0 = [double]$script:dur
        $top = @($songs | Sort-Object { if ($d0 -gt 0) { [math]::Abs([double]$_.duration / 1000 - $d0) } else { 0 } } | Select-Object -First 3)
        for ($i = $top.Count - 1; $i -ge 0; $i--) { [void]$script:lyrQueue.Insert(0, 'G|' + $top[$i].id + ';' + ([double]$top[$i].duration / 1000).ToString([Globalization.CultureInfo]::InvariantCulture)) }
      }
      Next-LyrQuery
      return
    }
    if ($kind -eq 'G') {
      $j = ([string]$t.Result) | ConvertFrom-Json
      $lrc = [string]$j.lrc.lyric
      if ($lrc -match '\[\d+:\d+') {
        $gd = [double]::Parse(($script:lyrCurQ -split ';')[1], [Globalization.CultureInfo]::InvariantCulture)
        Finish-Lyrics @(@{ synced = $lrc; plain = ''; dur = $gd })
        return
      }
      Next-LyrQuery
      return
    }
    $r = @(([string]$t.Result) | ConvertFrom-Json)
    $cands = @()
    foreach ($x in ($r | Select-Object -First 12)) {
      if ($x.syncedLyrics -or $x.plainLyrics) { $cands += @{ synced = [string]$x.syncedLyrics; plain = [string]$x.plainLyrics; dur = [double]$x.duration } }
    }
    if (@($cands | Where-Object { $_.synced }).Count -gt 0) { Finish-Lyrics $cands; return }
    if ($script:lyrFallback.Count -eq 0 -and $cands.Count -gt 0) { $script:lyrFallback = $cands }
    Next-LyrQuery
  } catch {
    Log ('lyrics: ' + $_.Exception.Message)
    Next-LyrQuery
  }
})

$lyrShiftAnim = New-Object System.Windows.Media.Animation.DoubleAnimation
$lyrShiftAnim.From = 9
$lyrShiftAnim.To = 0
$lyrShiftAnim.Duration = [TimeSpan]::FromMilliseconds(260)
$lyrShiftAnim.EasingFunction = $fadeEase

$script:kRuns = @()
$script:kEnds = @()
$script:kTotal = 0
$script:kaSung = [System.Windows.Media.Brushes]::White
$script:kaDim = ToBrush '#656570'
$script:kaCur = ToBrush '#9aa6ff'

function Build-Karaoke($text) {
  $ui.LyrCur.Inlines.Clear()
  $runs = New-Object System.Collections.ArrayList
  $ends = New-Object System.Collections.ArrayList
  $acc = 0
  foreach ($w in ([string]$text -split '(?<=\s)')) {
    if (-not $w) { continue }
    $r = New-Object System.Windows.Documents.Run($w)
    $r.Foreground = $script:kaDim
    $ui.LyrCur.Inlines.Add($r)
    $acc += $w.Length
    [void]$runs.Add($r)
    [void]$ends.Add($acc)
  }
  $script:kRuns = @($runs)
  $script:kEnds = @($ends)
  $script:kTotal = $acc
}

function Update-Karaoke($pos, $i) {
  $L = $script:lyr
  $start = [double]$L.t[$i]
  $next = if ($i + 1 -lt $L.t.Count) { [double]$L.t[$i + 1] } else { $start + 4 }
  $len = [math]::Max(1, $script:kTotal)
  $dur = [math]::Min($next - $start, [math]::Max(1.4, $len * 0.07))
  if ($dur -lt 0.2) { $dur = 0.2 }
  $p = [math]::Max(0.0, [math]::Min(1.0, ($pos - $start) / $dur))
  $cut = $p * $len
  for ($j = 0; $j -lt $script:kRuns.Count; $j++) {
    $endc = $script:kEnds[$j]
    $startc = if ($j -eq 0) { 0 } else { $script:kEnds[$j - 1] }
    $br = if ($cut -ge $endc) { $script:kaSung } elseif ($cut -gt $startc) { $script:kaCur } else { $script:kaDim }
    if (-not [object]::ReferenceEquals($script:kRuns[$j].Foreground, $br)) { $script:kRuns[$j].Foreground = $br }
  }
}

$lyrTimer = New-Object System.Windows.Threading.DispatcherTimer
$lyrTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$lyrTimer.Add_Tick({
  $wantSide = Side-Want
  if ($wantSide -ne [bool]$script:sideShown) { Update-SideLyr }
  if (-not $script:expanded -or ($script:tab -ne 'Lyr' -and -not $wantSide)) { return }
  $L = $script:lyr
  if ($L.state -ne 'sync') { return }
  try {
    # длительность стала известна: выбираем версию текста, которая ближе по времени
    if (-not $L.durChecked -and $script:dur -gt 0) {
      $L.durChecked = $true
      $d = Pick-Lyrics $script:lyrCands
      if ($d.synced -and $d.synced -ne $L.synced) {
        $p = Parse-Lrc ([string]$d.synced)
        if ($p.t.Count -gt 0) { $L.t = $p.t; $L.l = $p.l; $L.synced = [string]$d.synced; $L.idx = -2 }
      }
      Show-LyrInfo ([double]$d.diff)
    }
    $pos = [double]$script:ownPos + $script:lyrOff
    if ($script:playing) { $pos += ([DateTime]::UtcNow - $script:lastTick).TotalSeconds }
    $i = -1
    for ($k = 0; $k -lt $L.t.Count; $k++) { if ($L.t[$k] -le $pos) { $i = $k } else { break } }
    if ($i -ne $L.idx) {
      $L.idx = $i
      $n = $L.l.Count
      $cur = if ($i -ge 0) { $L.l[$i] } else { '' }
      if (-not $cur) { $cur = [string][char]0x266A }
      $p1 = if ($i -ge 1) { $L.l[$i - 1] } else { '' }
      $p2 = if ($i -ge 2) { $L.l[$i - 2] } else { '' }
      $n1 = if ($i + 1 -lt $n) { $L.l[$i + 1] } else { '' }
      $n2 = if ($i + 2 -lt $n) { $L.l[$i + 2] } else { '' }
      Show-LyrText $p2 $p1 $cur $n1 $n2 $false
      $script:kRuns = @()
      if ($cfg.karaoke -and $i -ge 0 -and $cur -ne [string][char]0x266A) { Build-Karaoke $cur }
      $ui.LyrShift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $lyrShiftAnim)
    }
    if ($cfg.karaoke -and $i -ge 0 -and $script:kRuns.Count -gt 0) { Update-Karaoke $pos $i }
  } catch { }
})
$lyrTimer.Start()

$ui.LyrMinus.Add_Click({ $script:lyrOff = [math]::Round($script:lyrOff - 0.25, 2); Save-LyrOff; Show-LyrOffset; $script:lyr.idx = -2 })
$ui.LyrPlus.Add_Click({ $script:lyrOff = [math]::Round($script:lyrOff + 0.25, 2); Save-LyrOff; Show-LyrOffset; $script:lyr.idx = -2 })
function Refresh-LyrPillBtn {
  $ui.LyrPill.Foreground = if ($cfg.pilllyric) { [Windows.Media.Brushes]::White } else { ToBrush '#8b8b93' }
  $ui.LyrPill.Content = if ($cfg.pilllyric) { 'В капсуле: вкл' } else { 'В капсуле: выкл' }
}
$ui.LyrPill.Add_Click({
  $cfg.pilllyric = -not [bool]$cfg.pilllyric
  Refresh-LyrPillBtn
  Render-StyleChoices
  $saveTimer.Stop()
  $saveTimer.Start()
})
Refresh-LyrPillBtn
$ui.LyrRetry.Add_Click({ if ($script:lyrTitle) { Start-Lyrics $script:lyrTitle $script:lyrArtist $true } })
Show-LyrOffset
Set-LyrView
Update-LyrOpenBtn
Apply-LyrMode

# ---------- быстрые действия ----------
$script:awake = $false
$script:qrJob = $null
$script:qrWin = $null
$script:qrStart = [DateTime]::UtcNow
$script:tiles = @{}

function Refresh-Tiles {
  $t = $script:tiles['awake']
  if ($t) {
    $t[0].Background = if ($script:awake) { [Windows.Media.Brushes]::White } else { ToBrush '#17FFFFFF' }
    $t[1].Foreground = if ($script:awake) { [Windows.Media.Brushes]::Black } else { ToBrush ([string]$t[1].Tag) }
    $t[2].Foreground = if ($script:awake) { [Windows.Media.Brushes]::Black } else { ToBrush '#b0b0b8' }
  }
}

$pickTimer = New-Object System.Windows.Threading.DispatcherTimer
$pickTimer.Interval = [TimeSpan]::FromSeconds(3)
$pickTimer.Add_Tick({
  $pickTimer.Stop()
  try {
    $pt = [System.Windows.Forms.Cursor]::Position
    $bmp = New-Object System.Drawing.Bitmap(1, 1)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($pt.X, $pt.Y, 0, 0, (New-Object System.Drawing.Size(1, 1)))
    $c = $bmp.GetPixel(0, 0)
    $g.Dispose(); $bmp.Dispose()
    $hex = '#{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B
    [System.Windows.Clipboard]::SetText($hex)
    $script:lastClip = $hex
    $script:toast = $false
    Show-Toast ([string][char]0x25A0) $hex 'Цвет скопирован' $null
    $ui.ToastIcon.Foreground = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb($c.R, $c.G, $c.B))
  } catch { Log ('pick: ' + $_.Exception.Message) }
})

function Show-QrWindow($img) {
  if ($script:qrWin) { try { $script:qrWin.Close() } catch { } }
  $w = New-Object System.Windows.Window
  $w.WindowStyle = 'None'
  $w.ResizeMode = 'NoResize'
  $w.Topmost = $true
  $w.ShowInTaskbar = $false
  $w.Width = 300
  $w.Height = 300
  $w.Background = [Windows.Media.Brushes]::White
  $w.WindowStartupLocation = 'CenterScreen'
  $im = New-Object System.Windows.Controls.Image
  $im.Source = $img
  $im.Margin = New-Object System.Windows.Thickness(10)
  $w.Content = $im
  $w.Add_MouseLeftButtonDown({ param($s, $e) $s.Close() })
  $w.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { $s.Close() } })
  $script:qrWin = $w
  $w.Show()
  $w.Activate()
}

$qrPoll = New-Object System.Windows.Threading.DispatcherTimer
$qrPoll.Interval = [TimeSpan]::FromMilliseconds(400)
$qrPoll.Add_Tick({
  $j = $script:qrJob
  if (-not $j) { $qrPoll.Stop(); return }
  if ($j.State -eq 'Running' -or $j.State -eq 'NotStarted') {
    if (([DateTime]::UtcNow - $script:qrStart).TotalSeconds -gt 15) {
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      $script:qrJob = $null
      $qrPoll.Stop()
      Show-Toast ([char]::ConvertFromUtf32(0x1F533)) 'QR' 'Нет сети' $null
    }
    return
  }
  $qrPoll.Stop()
  $script:qrJob = $null
  try {
    $b64 = Receive-Job $j -ErrorAction SilentlyContinue | Select-Object -Last 1
    Remove-Job $j -Force -ErrorAction SilentlyContinue
    if ($b64) { Show-QrWindow (New-Bitmap ([Convert]::FromBase64String([string]$b64))) } else { Show-Toast ([char]::ConvertFromUtf32(0x1F533)) 'QR' 'Не удалось создать' $null }
  } catch { Log ('qr: ' + $_.Exception.Message) }
})

function Start-Qr {
  SetExpanded $false
  $txt = ''
  try { if ([System.Windows.Clipboard]::ContainsText()) { $txt = [System.Windows.Clipboard]::GetText() } } catch { }
  if (-not $txt -or $txt.Length -gt 800) {
    Show-Toast ([char]::ConvertFromUtf32(0x1F533)) 'QR' 'Скопируй ссылку или короткий текст' $null
    return
  }
  if ($script:qrJob) { return }
  Show-Toast ([char]::ConvertFromUtf32(0x1F533)) 'QR' 'Создаю...' $null
  $script:qrStart = [DateTime]::UtcNow
  $script:qrJob = Start-Job -ArgumentList $txt -ScriptBlock {
    param($t)
    $ErrorActionPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Convert]::ToBase64String((New-Object Net.WebClient).DownloadData('https://api.qrserver.com/v1/create-qr-code/?size=400x400&margin=12&data=' + [uri]::EscapeDataString($t)))
  }
  $qrPoll.Start()
}

# ---------- скриншот: выделение области + рисование (как в Windows 11) ----------
$script:annWin = $null
$script:annTool = 'arrow'
$script:annColor = '#FF3B30'
$script:annW = 4
$script:annItems = New-Object System.Collections.ArrayList
$script:annBtns = New-Object System.Collections.ArrayList
$script:annCur = $null
$script:annStart = $null
$script:annPhase = 'select'
$script:annMode = ''
$script:annSel = $null
$script:annImg = $null
$script:annSx = 1.0
$script:annSy = 1.0
$script:annDipW = 0.0
$script:annDipH = 0.0
$script:annCan = $null
$script:annDraw = $null

$annXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" ResizeMode="NoResize" Topmost="True" ShowInTaskbar="False" Background="Black"
        WindowStartupLocation="Manual" Left="0" Top="0" Cursor="Cross"
        FontFamily="Segoe UI Variable Text, Segoe UI, Segoe UI Emoji">
  <Grid>
    <Grid x:Name="AStage">
      <Image x:Name="AImg" Stretch="Fill"/>
      <Path x:Name="ADim" Fill="#99000000" IsHitTestVisible="False"/>
      <Canvas x:Name="ADraw" IsHitTestVisible="False"/>
      <Canvas x:Name="AOver" IsHitTestVisible="False">
        <Rectangle x:Name="ASel" Stroke="White" StrokeThickness="1.5" Visibility="Collapsed"/>
        <Border x:Name="ALbl" Background="#CC1C1C22" CornerRadius="8" Padding="8,3" Visibility="Collapsed">
          <TextBlock x:Name="ALblTx" Foreground="White" FontSize="12"/>
        </Border>
      </Canvas>
      <Canvas x:Name="ACan" Background="#01000000"/>
    </Grid>
    <Border x:Name="ABar" Background="#F01C1C22" CornerRadius="20" Padding="8" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,18,0,0" Cursor="Arrow">
      <Border.Effect><DropShadowEffect BlurRadius="24" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
      <StackPanel x:Name="ABarSp" Orientation="Horizontal"/>
    </Border>
    <Border x:Name="AEdit" Visibility="Collapsed" Background="#F01C1C22" CornerRadius="18" Padding="7" HorizontalAlignment="Left" VerticalAlignment="Top" Cursor="Arrow">
      <Border.Effect><DropShadowEffect BlurRadius="24" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
      <StackPanel x:Name="AEditSp" Orientation="Horizontal"/>
    </Border>
    <Border x:Name="AHint" Background="#CC1C1C22" CornerRadius="12" Padding="14,6" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,22" IsHitTestVisible="False">
      <TextBlock x:Name="AHintTx" Foreground="#B4B4C0" FontSize="12" Text="Выдели область мышью.  Esc: выход"/>
    </Border>
  </Grid>
</Window>
'@

function Ann-Pt($x, $y) { New-Object System.Windows.Point([double]$x, [double]$y) }

function Set-ArrowGeo($path, $p0, $p1, $w) {
  $dx = $p1.X - $p0.X
  $dy = $p1.Y - $p0.Y
  $len = [math]::Sqrt($dx * $dx + $dy * $dy)
  if ($len -lt 1) { return }
  $ux = $dx / $len; $uy = $dy / $len
  $nx = -$uy; $ny = $ux
  $hl = [math]::Min($len * 0.9, 12 + $w * 2.4)
  $hw = 6 + $w * 1.5
  $bx = $p1.X - $ux * $hl
  $by = $p1.Y - $uy * $hl
  $g = New-Object System.Windows.Media.StreamGeometry
  $c = $g.Open()
  $c.BeginFigure($p0, $false, $false)
  $c.LineTo((Ann-Pt $bx $by), $true, $false)
  $c.BeginFigure($p1, $true, $true)
  $c.LineTo((Ann-Pt ($bx + $nx * $hw) ($by + $ny * $hw)), $true, $false)
  $c.LineTo((Ann-Pt ($bx - $nx * $hw) ($by - $ny * $hw)), $true, $false)
  $c.Close()
  $g.Freeze()
  $path.Data = $g
}

function Ann-UpdateDim {
  $w = $script:annWin
  if (-not $w) { return }
  $full = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, $script:annDipW, $script:annDipH)))
  $geo = $full
  if ($script:annSel) {
    $hole = New-Object System.Windows.Media.RectangleGeometry($script:annSel)
    $geo = New-Object System.Windows.Media.CombinedGeometry([System.Windows.Media.GeometryCombineMode]::Exclude, $full, $hole)
  }
  $w.FindName('ADim').Data = $geo
}

function Ann-SetSel($r) {
  $w = $script:annWin
  $script:annSel = $r
  $sel = $w.FindName('ASel')
  $sel.Visibility = 'Visible'
  [System.Windows.Controls.Canvas]::SetLeft($sel, $r.X)
  [System.Windows.Controls.Canvas]::SetTop($sel, $r.Y)
  $sel.Width = $r.Width
  $sel.Height = $r.Height
  $lbl = $w.FindName('ALbl')
  $lbl.Visibility = 'Visible'
  $w.FindName('ALblTx').Text = [string][int][math]::Round($r.Width * $script:annSx) + ' x ' + [string][int][math]::Round($r.Height * $script:annSy)
  $ly = $r.Y - 30
  if ($ly -lt 4) { $ly = $r.Y + 6 }
  [System.Windows.Controls.Canvas]::SetLeft($lbl, [math]::Max(4, $r.X))
  [System.Windows.Controls.Canvas]::SetTop($lbl, $ly)
  Ann-UpdateDim
}

function Ann-ClearSel {
  $w = $script:annWin
  if (-not $w) { return }
  $script:annSel = $null
  $script:annPhase = 'select'
  $w.FindName('ASel').Visibility = 'Collapsed'
  $w.FindName('ALbl').Visibility = 'Collapsed'
  $w.FindName('AEdit').Visibility = 'Collapsed'
  $w.FindName('ABar').Visibility = 'Visible'
  $w.FindName('AHintTx').Text = 'Выдели область мышью.  Esc: выход'
  $script:annDraw.Clip = $null
  Ann-UpdateDim
}

function Ann-ClearAll {
  if ($script:annDraw) { $script:annDraw.Children.Clear() }
  $script:annItems.Clear()
  Ann-ClearSel
}

function Ann-EnterEdit {
  $w = $script:annWin
  $r = $script:annSel
  $script:annPhase = 'edit'
  $script:annDraw.Clip = New-Object System.Windows.Media.RectangleGeometry($r)
  $w.FindName('ABar').Visibility = 'Collapsed'
  $w.FindName('AHintTx').Text = 'Рисуй внутри области.  Ctrl+Z: отмена   Enter: копировать   Esc: выход'
  $bar = $w.FindName('AEdit')
  $bar.Visibility = 'Visible'
  $bar.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
  $bw = $bar.DesiredSize.Width
  $bh = $bar.DesiredSize.Height
  $x = $r.X + ($r.Width - $bw) / 2
  $x = [math]::Max(8, [math]::Min($x, $script:annDipW - $bw - 8))
  $y = $r.Bottom + 12
  if ($y + $bh -gt $script:annDipH - 8) { $y = $r.Y - $bh - 12 }
  if ($y -lt 8) { $y = $r.Bottom - $bh - 12 }
  $y = [math]::Max(8, $y)
  $bar.Margin = New-Object System.Windows.Thickness($x, $y, 0, 0)
  Ann-Refresh
}

function Ann-StartDraw($p) {
  $script:annStart = $p
  $script:annMode = 'draw'
  $tool = $script:annTool
  $brush = ToBrush $script:annColor
  $w = [double]$script:annW
  $el = $null
  if ($tool -eq 'rect') {
    $el = New-Object System.Windows.Shapes.Rectangle
    $el.Stroke = $brush
    $el.StrokeThickness = $w
    $el.RadiusX = 5
    $el.RadiusY = 5
  } elseif ($tool -eq 'pen') {
    $el = New-Object System.Windows.Shapes.Polyline
    $el.Stroke = $brush
    $el.StrokeThickness = $w
    $el.StrokeLineJoin = 'Round'
    $el.StrokeStartLineCap = 'Round'
    $el.StrokeEndLineCap = 'Round'
    $el.Points.Add($p)
  } else {
    $el = New-Object System.Windows.Shapes.Path
    $el.Stroke = $brush
    $el.Fill = $brush
    $el.StrokeThickness = $w
    $el.StrokeLineJoin = 'Round'
    $el.StrokeStartLineCap = 'Round'
  }
  [void]$script:annDraw.Children.Add($el)
  $script:annCur = $el
  [void]$script:annCan.CaptureMouse()
}

function Ann-Down($can, $e) {
  $p = $e.GetPosition($can)
  if ($script:annPhase -eq 'edit' -and $script:annSel -and $script:annSel.Contains($p)) { Ann-StartDraw $p; return }
  Ann-ClearAll
  $script:annStart = $p
  $script:annMode = 'sel'
  [void]$can.CaptureMouse()
}

function Ann-Move($can, $e) {
  $p = $e.GetPosition($can)
  $s = $script:annStart
  if ($script:annMode -eq 'sel') {
    $r = New-Object System.Windows.Rect([math]::Max(0, [math]::Min($p.X, $s.X)), [math]::Max(0, [math]::Min($p.Y, $s.Y)), [math]::Min([math]::Abs($p.X - $s.X), $script:annDipW), [math]::Min([math]::Abs($p.Y - $s.Y), $script:annDipH))
    Ann-SetSel $r
    return
  }
  $el = $script:annCur
  if ($script:annMode -ne 'draw' -or -not $el) { return }
  $tool = $script:annTool
  if ($tool -eq 'rect') {
    [System.Windows.Controls.Canvas]::SetLeft($el, [math]::Min($p.X, $s.X))
    [System.Windows.Controls.Canvas]::SetTop($el, [math]::Min($p.Y, $s.Y))
    $el.Width = [math]::Abs($p.X - $s.X)
    $el.Height = [math]::Abs($p.Y - $s.Y)
  } elseif ($tool -eq 'pen') {
    $el.Points.Add($p)
  } else {
    Set-ArrowGeo $el $s $p ([double]$script:annW)
  }
}

function Ann-Up($can, $e) {
  $mode = $script:annMode
  $script:annMode = ''
  $can.ReleaseMouseCapture()
  if ($mode -eq 'sel') {
    $r = $script:annSel
    if (-not $r -or $r.Width -lt 8 -or $r.Height -lt 8) { Ann-ClearSel; return }
    Ann-EnterEdit
    return
  }
  if ($mode -ne 'draw') { return }
  $el = $script:annCur
  $script:annCur = $null
  if (-not $el) { return }
  $p = $e.GetPosition($can)
  $s = $script:annStart
  $dist = [math]::Sqrt([math]::Pow($p.X - $s.X, 2) + [math]::Pow($p.Y - $s.Y, 2))
  if ($script:annTool -ne 'pen' -and $dist -lt 5) { $script:annDraw.Children.Remove($el); return }
  [void]$script:annItems.Add($el)
}

function Ann-Undo {
  if (-not $script:annDraw) { return }
  if ($script:annItems.Count -gt 0) {
    $el = $script:annItems[$script:annItems.Count - 1]
    $script:annItems.RemoveAt($script:annItems.Count - 1)
    $script:annDraw.Children.Remove($el)
  }
}

function Ann-Refresh {
  foreach ($b in $script:annBtns) {
    $t = [string]$b.Tag
    if ($t.StartsWith('tool:')) {
      $b.Background = if ($t -eq ('tool:' + $script:annTool)) { ToBrush '#4A4A57' } else { [System.Windows.Media.Brushes]::Transparent }
    } elseif ($t.StartsWith('col:')) {
      $hex = $t.Substring(4)
      $b.Content = if ($hex -eq $script:annColor) { [string][char]0x2713 } else { '' }
      $b.Foreground = if ($hex -eq '#FFFFFF' -or $hex -eq '#FFCC00' -or $hex -eq '#34C759') { [System.Windows.Media.Brushes]::Black } else { [System.Windows.Media.Brushes]::White }
    } elseif ($t -eq 'width') {
      $b.Content = [string]$script:annW + ' px'
    }
  }
}

function Close-Annotator {
  try { if ($script:annWin) { $script:annWin.Close() } } catch { }
}

# распознавание текста встроенным OCR Windows (без интернета); языки берутся из настроек Windows
function Get-OcrText($bmp) {
  $null = [Windows.Media.Ocr.OcrEngine, Windows.Media.Ocr, ContentType = WindowsRuntime]
  $null = [Windows.Media.Ocr.OcrResult, Windows.Media.Ocr, ContentType = WindowsRuntime]
  $null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType = WindowsRuntime]
  $null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType = WindowsRuntime]
  $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
  if (-not $engine) { return $null }
  $ms = New-Object System.IO.MemoryStream
  try {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $enc.Save($ms)
    $ms.Position = 0
    $ras = [System.IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($ms)
    $dec = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($ras)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $sb = Await ($dec.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
    $res = Await ($engine.RecognizeAsync($sb)) ([Windows.Media.Ocr.OcrResult])
    return [string]$res.Text
  } finally { $ms.Dispose() }
}

function Finish-Annotation($save, $ocr = $false) {
  try {
    $w = $script:annWin
    if (-not $w) { return }
    $r = $script:annSel
    if (-not $r) { $r = New-Object System.Windows.Rect(0, 0, $script:annDipW, $script:annDipH) }
    foreach ($n in 'ADim', 'ASel', 'ALbl', 'ABar', 'AEdit', 'AHint') { $w.FindName($n).Visibility = 'Collapsed' }
    $script:annDraw.Clip = $null
    $stage = $w.FindName('AStage')
    $bi = $script:annImg
    $pw = [int]$bi.PixelWidth
    $ph = [int]$bi.PixelHeight
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($pw, $ph, (96.0 * $script:annSx), (96.0 * $script:annSy), [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($stage)
    $x = [int][math]::Max(0, [math]::Round($r.X * $script:annSx))
    $y = [int][math]::Max(0, [math]::Round($r.Y * $script:annSy))
    $cw = [int][math]::Min($pw - $x, [math]::Round($r.Width * $script:annSx))
    $ch = [int][math]::Min($ph - $y, [math]::Round($r.Height * $script:annSy))
    $out = $rtb
    if ($cw -gt 2 -and $ch -gt 2) { $out = New-Object System.Windows.Media.Imaging.CroppedBitmap($rtb, (New-Object System.Windows.Int32Rect($x, $y, $cw, $ch))) }
    $out.Freeze()
    if ($ocr) {
      $txt = $null
      $err = $null
      try { $txt = Get-OcrText $out } catch { $err = $_.Exception.Message; Log ('ocr: ' + $err) }
      Close-Annotator
      $ic = [char]::ConvertFromUtf32(0x1F520)
      $bad = $null
      if ($err) { $bad = 'Не удалось распознать' } elseif ($null -eq $txt) { $bad = 'Нет языка OCR: добавь язык в Windows' } elseif ($txt.Trim().Length -eq 0) { $bad = 'Текст не найден' }
      if ($bad) { Show-Toast $ic 'Текст' $bad $null } else {
        $t = $txt.Trim()
        try { [System.Windows.Clipboard]::SetText($t); $script:lastClip = $t; AddClip $t } catch { }
        Show-Toast $ic 'Текст скопирован' ($t -replace '\s+', ' ') $null
      }
      return
    }
    $copied = $false
    for ($i = 0; $i -lt 3 -and -not $copied; $i++) {
      try { [System.Windows.Clipboard]::SetImage($out); $copied = $true } catch { Start-Sleep -Milliseconds 80 }
    }
    $saved = $false
    if ($save) {
      try {
        $dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Isle'
        New-Item -ItemType Directory -Force $dir | Out-Null
        $file = Join-Path $dir ('Isle_' + (Get-Date).ToString('yyyyMMdd_HHmmss') + '.png')
        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($out))
        $fs = [IO.File]::Create($file)
        try { $enc.Save($fs) } finally { $fs.Dispose() }
        $saved = $true
      } catch { Log ('ann save: ' + $_.Exception.Message) }
    }
    $msg = if ($saved -and $copied) { 'Скопировано и сохранено в Изображения\Isle' } elseif ($saved) { 'Сохранено в Изображения\Isle' } elseif ($copied) { 'Скопировано в буфер' } else { 'Не удалось скопировать' }
    Close-Annotator
    Show-Toast ([char]::ConvertFromUtf32(0x1F4F7)) 'Скриншот' $msg $null
  } catch {
    Log ('ann finish: ' + $_.Exception.Message)
    Close-Annotator
  }
}

$script:onAnnBtn = {
  param($s, $e)
  $t = [string]$s.Tag
  if ($t.StartsWith('tool:')) { $script:annTool = $t.Substring(5); Ann-Refresh }
  if ($t.StartsWith('col:')) { $script:annColor = $t.Substring(4); Ann-Refresh }
  if ($t -eq 'width') { $script:annW = if ($script:annW -eq 3) { 5 } elseif ($script:annW -eq 5) { 8 } else { 3 }; Ann-Refresh }
  if ($t -eq 'undo') { Ann-Undo }
  if ($t -eq 'cancel') { Close-Annotator }
  if ($t -eq 'copy') { Finish-Annotation $false }
  if ($t -eq 'save') { Finish-Annotation $true }
  if ($t -eq 'ocr') { Finish-Annotation $false $true }
  if ($t -eq 'mode:full') {
    Ann-SetSel (New-Object System.Windows.Rect(0, 0, $script:annDipW, $script:annDipH))
    Ann-EnterEdit
  }
}

function Add-AnnBtn($sp, $text, $tag, $tip, $accent = $false) {
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $window.FindResource('B')
  $b.Content = $text
  $b.Tag = $tag
  $b.ToolTip = $tip
  $b.FontSize = 13
  $b.Padding = New-Object System.Windows.Thickness(11, 6, 11, 6)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 3, 0)
  $b.Background = [System.Windows.Media.Brushes]::Transparent
  if ($accent) { $b.Background = ToBrush '#34C759'; $b.Foreground = [System.Windows.Media.Brushes]::Black; $b.FontWeight = [System.Windows.FontWeights]::SemiBold }
  $b.Add_Click($script:onAnnBtn)
  [void]$sp.Children.Add($b)
  [void]$script:annBtns.Add($b)
  return $b
}

function Add-AnnSep($sp) {
  $r = New-Object System.Windows.Shapes.Rectangle
  $r.Width = 1
  $r.Height = 22
  $r.Fill = ToBrush '#3A3A47'
  $r.Margin = New-Object System.Windows.Thickness(6, 0, 8, 0)
  [void]$sp.Children.Add($r)
}

function Show-Annotator {
  if ($script:annWin) { return }
  $hidden = $false
  try {
    SetExpanded $false
    $window.Hide()
    $hidden = $true
    $window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    Start-Sleep -Milliseconds 220
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap($scr.Width, $scr.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($scr.X, $scr.Y, 0, 0, $bmp.Size)
    $g.Dispose()
    $ms = New-Object IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Bmp)
    $ms.Position = 0
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.CacheOption = 'OnLoad'
    $bi.StreamSource = $ms
    $bi.EndInit()
    $bi.Freeze()
    $ms.Dispose()
    $bmp.Dispose()
    $script:annImg = $bi

    $dipW = [double][System.Windows.SystemParameters]::PrimaryScreenWidth
    $dipH = [double][System.Windows.SystemParameters]::PrimaryScreenHeight
    $script:annDipW = $dipW
    $script:annDipH = $dipH
    $script:annSx = [double]$bi.PixelWidth / $dipW
    $script:annSy = [double]$bi.PixelHeight / $dipH

    $w = [Windows.Markup.XamlReader]::Parse($annXaml)
    $w.Width = $dipW
    $w.Height = $dipH
    $w.FindName('AImg').Source = $bi
    $script:annWin = $w
    $script:annCan = $w.FindName('ACan')
    $script:annDraw = $w.FindName('ADraw')
    $script:annItems.Clear()
    $script:annBtns.Clear()
    $script:annCur = $null
    $script:annMode = ''
    $script:annSel = $null
    $script:annPhase = 'select'
    Ann-UpdateDim

    $top = $w.FindName('ABarSp')
    [void](Add-AnnBtn $top ([string][char]0x25AD + '  Область') 'mode:rect' 'Выдели область мышью')
    [void](Add-AnnBtn $top ([char]::ConvertFromUtf32(0x1F5A5) + '  Весь экран') 'mode:full' 'Снять весь экран')
    [void](Add-AnnBtn $top ([string][char]0x2715) 'cancel' 'Закрыть (Esc)')
    $top.Children[0].Background = ToBrush '#4A4A57'

    $sp = $w.FindName('AEditSp')
    [void](Add-AnnBtn $sp ([string][char]0x2197 + ' Стрелка') 'tool:arrow' 'Стрелка')
    [void](Add-AnnBtn $sp ([string][char]0x25AD + ' Рамка') 'tool:rect' 'Рамка')
    [void](Add-AnnBtn $sp ([string][char]0x270E + ' Кисть') 'tool:pen' 'Рисование от руки')
    Add-AnnSep $sp
    foreach ($hex in @('#FF3B30', '#FFCC00', '#34C759', '#0A84FF', '#FFFFFF', '#000000')) {
      $c = Add-AnnBtn $sp '' ('col:' + $hex) 'Цвет'
      $c.Width = 26
      $c.Height = 26
      $c.Padding = New-Object System.Windows.Thickness(0)
      $c.Background = ToBrush $hex
    }
    $wb = Add-AnnBtn $sp '' 'width' 'Толщина линии'
    $wb.Margin = New-Object System.Windows.Thickness(8, 0, 3, 0)
    Add-AnnSep $sp
    [void](Add-AnnBtn $sp ([string][char]0x21B6) 'undo' 'Отменить (Ctrl+Z)')
    [void](Add-AnnBtn $sp 'Текст' 'ocr' 'Распознать текст в области и скопировать (Ctrl+T)')
    [void](Add-AnnBtn $sp 'Копировать' 'copy' 'В буфер обмена (Enter)' $true)
    [void](Add-AnnBtn $sp 'Сохранить' 'save' 'Сохранить PNG и скопировать (Ctrl+S)')
    [void](Add-AnnBtn $sp ([string][char]0x2715) 'cancel' 'Закрыть без сохранения (Esc)')
    Ann-Refresh

    $script:annCan.Add_MouseLeftButtonDown({ param($s, $e) Ann-Down $s $e })
    $script:annCan.Add_MouseMove({ param($s, $e) Ann-Move $s $e })
    $script:annCan.Add_MouseLeftButtonUp({ param($s, $e) Ann-Up $s $e })
    $w.Add_KeyDown({
      param($s, $e)
      $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0
      if ($e.Key -eq 'Escape') { Close-Annotator }
      if ($e.Key -eq 'Return') { Finish-Annotation $false }
      if ($ctrl -and $e.Key -eq 'Z') { Ann-Undo }
      if ($ctrl -and $e.Key -eq 'C') { Finish-Annotation $false }
      if ($ctrl -and $e.Key -eq 'S') { Finish-Annotation $true }
      if ($ctrl -and $e.Key -eq 'T') { Finish-Annotation $false $true }
    })
    $w.Add_Closed({
      $script:annWin = $null
      $script:annCan = $null
      $script:annDraw = $null
      $script:annImg = $null
      try { $window.Show() } catch { }
    })
    $w.Show()
    $w.Activate()
    [void]$w.Focus()
  } catch {
    Log ('annotator: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    $script:annWin = $null
    if ($hidden) { try { $window.Show() } catch { } }
    try { Start-Process 'ms-screenclip:' } catch { }
  }
}

# ---------- запись экрана (ffmpeg) ----------
$script:ffPath = ''
$script:recProc = $null
$script:recFile = ''
$script:recOn = $false
$script:recStopping = $false
$script:recStart = [DateTime]::UtcNow
$script:recStopAt = [DateTime]::UtcNow

function Find-Ffmpeg {
  try {
    $c = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
    if ($c -and $c.Source) { return [string]$c.Source }
  } catch { }
  foreach ($cand in @((Join-Path $dataDir 'ffmpeg.exe'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\ffmpeg.exe'))) {
    if (Test-Path $cand) { return $cand }
  }
  try {
    $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path $wg) {
      $f = Get-ChildItem -Path $wg -Filter ffmpeg.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($f) { return [string]$f.FullName }
    }
  } catch { }
  return ''
}

function Get-RecDir {
  $d = Join-Path ([Environment]::GetFolderPath('MyVideos')) 'Isle'
  New-Item -ItemType Directory -Force $d | Out-Null
  return $d
}

function Refresh-RecUi {
  RefreshClock
  $t = $script:tiles['rec']
  if ($t) {
    $t[0].Background = if ($script:recOn) { ToBrush '#FF453A' } else { ToBrush '#17FFFFFF' }
    $t[2].Text = if ($script:recOn) { 'Остановить' } else { 'Запись экрана' }
    $t[2].Foreground = if ($script:recOn) { [Windows.Media.Brushes]::White } else { ToBrush '#c4c4cc' }
    $t[1].Foreground = if ($script:recOn) { [Windows.Media.Brushes]::White } else { ToBrush ([string]$t[1].Tag) }
  }
  $ui.Clock.Foreground = if ($script:recOn) { ToBrush '#FF453A' } else { [Windows.Media.Brushes]::White }
}

$recTimer = New-Object System.Windows.Threading.DispatcherTimer
$recTimer.Interval = [TimeSpan]::FromSeconds(1)
$recTimer.Add_Tick({
  try {
    $p = $script:recProc
    if ($script:recOn -and $p -and $p.HasExited -and -not $script:recStopping) {
      Log ('rec: ffmpeg exited early, code ' + $p.ExitCode)
      $script:recOn = $false
      $script:recProc = $null
      $recTimer.Stop()
      Refresh-RecUi
      Show-Toast ([char]::ConvertFromUtf32(0x23FA)) 'Запись' 'Не получилась, смотри log.txt' $null
      return
    }
    RefreshClock
  } catch { }
})

$recPoll = New-Object System.Windows.Threading.DispatcherTimer
$recPoll.Interval = [TimeSpan]::FromMilliseconds(250)
$recPoll.Add_Tick({
  try {
    $p = $script:recProc
    $done = (-not $p) -or $p.HasExited
    if (-not $done -and ([DateTime]::UtcNow - $script:recStopAt).TotalSeconds -gt 10) {
      try { $p.Kill() } catch { }
      $done = $true
      Log 'rec: ffmpeg killed after timeout'
    }
    if (-not $done) { return }
    $recPoll.Stop()
    $recTimer.Stop()
    $script:recOn = $false
    $script:recStopping = $false
    $script:recProc = $null
    $ok = (Test-Path $script:recFile) -and ((Get-Item $script:recFile).Length -gt 1000)
    Refresh-RecUi
    if ($ok) { Show-Toast ([char]::ConvertFromUtf32(0x23FA)) 'Запись сохранена' 'Видео\Isle' $null 5000 (-1.0) 'ok' } else { Show-Toast ([char]::ConvertFromUtf32(0x23FA)) 'Запись' 'Файл не создан, смотри log.txt' $null }
  } catch { Log ('recpoll: ' + $_.Exception.Message) }
})

function Start-Rec {
  if ($script:recOn) { return }
  $ff = $script:ffPath
  if (-not $ff -or -not (Test-Path $ff)) { $ff = Find-Ffmpeg; $script:ffPath = $ff }
  SetExpanded $false
  if (-not $ff) {
    Show-Toast ([char]::ConvertFromUtf32(0x23FA)) 'Запись Windows' 'ffmpeg не найден: открываю Win+Shift+R' $null 5000
    [HotKey]::Chord3([byte]0x5B, [byte]0x10, [byte]0x52)
    return
  }
  try {
    $dir = Get-RecDir
    $file = Join-Path $dir ('Isle_' + (Get-Date).ToString('yyyyMMdd_HHmmss') + '.mp4')
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $a = '-y -loglevel quiet -nostats -f gdigrab -framerate 30 -draw_mouse 1 -offset_x ' + $scr.X + ' -offset_y ' + $scr.Y + ' -video_size ' + $scr.Width + 'x' + $scr.Height + ' -i desktop -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" -c:v libx264 -preset ultrafast -crf 24 -pix_fmt yuv420p -movflags +faststart "' + $file + '"'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ff
    $psi.Arguments = $a
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $script:recProc = $p
    $script:recFile = $file
    $script:recStart = [DateTime]::UtcNow
    $script:recOn = $true
    $script:recStopping = $false
    $recTimer.Start()
    Refresh-RecUi
    Log ('rec: start ' + $file)
  } catch {
    Log ('rec start: ' + $_.Exception.Message)
    $script:recOn = $false
    Show-Toast ([char]::ConvertFromUtf32(0x23FA)) 'Запись' 'Не удалось запустить ffmpeg' $null
  }
}

function Stop-Rec {
  if (-not $script:recOn -or $script:recStopping) { return }
  $script:recStopping = $true
  $script:recStopAt = [DateTime]::UtcNow
  try { $script:recProc.StandardInput.WriteLine('q'); $script:recProc.StandardInput.Flush() } catch { Log ('rec stop: ' + $_.Exception.Message) }
  $recPoll.Start()
}

function Stop-RecNow {
  try {
    if ($script:recProc -and -not $script:recProc.HasExited) {
      try { $script:recProc.StandardInput.WriteLine('q'); $script:recProc.StandardInput.Flush() } catch { }
      if (-not $script:recProc.WaitForExit(4000)) { $script:recProc.Kill() }
    }
  } catch { }
}

# ---------- плашки в капсуле: Caps Lock, зарядка, громкость, звук ----------
$script:plInit = $false
$script:plCaps = $false
$script:plMute = $false
$script:plVol = 0.0
$script:plLine = ''
$script:plLow = $false
$script:volHkAt = [DateTime]::UtcNow.AddSeconds(-10)
$script:plErr = $false

$plaqueTimer = New-Object System.Windows.Threading.DispatcherTimer
$plaqueTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$plaqueTimer.Add_Tick({
  try {
    $caps = [HotKey]::Caps()
    $vol = $script:plVol
    $mute = $script:plMute
    try { $vol = [double][Audio]::Volume; $mute = [bool][Audio]::Mute } catch { if (-not $script:plAudErr) { $script:plAudErr = $true; Log ('plaque audio: ' + $_.Exception.Message) } }
    $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
    $line = [string]$ps.PowerLineStatus
    $pct = [int][math]::Round([double]$ps.BatteryLifePercent * 100)
    $hasBat = ((([int]$ps.BatteryChargeStatus) -band 128) -eq 0)
    if (-not $script:plInit) {
      $script:plInit = $true
      $script:plCaps = $caps; $script:plVol = $vol; $script:plMute = $mute; $script:plLine = $line
      return
    }
    $on = [bool]$cfg.plaques
    if ($caps -ne $script:plCaps) {
      $script:plCaps = $caps
      if ($on -and $cfg.plCaps) { Show-Toast ([char]::ConvertFromUtf32(0x1F520)) 'Caps Lock' $(if ($caps) { 'Включён' } else { 'Выключен' }) $null 1500 }
    }
    if ($mute -ne $script:plMute) {
      $script:plMute = $mute
      if ($on -and $cfg.plMute -and (([DateTime]::UtcNow - $script:volHkAt).TotalSeconds -gt 1.5)) { Show-Toast ([char]::ConvertFromUtf32($(if ($mute) { 0x1F507 } else { 0x1F50A }))) 'Звук' $(if ($mute) { 'Выключен' } else { 'Включён' }) $null 1500 $(if ($mute) { 0.0 } else { $vol }) }
    }
    if ([math]::Abs($vol - $script:plVol) -ge 0.01) {
      $script:plVol = $vol
      if ($on -and $cfg.plVol -and (([DateTime]::UtcNow - $script:volHkAt).TotalSeconds -gt 1.5)) {
        $fr = if ($mute) { 0.0 } else { $vol }
        Show-Toast ([char]::ConvertFromUtf32($(if ($mute -or $vol -lt 0.005) { 0x1F507 } elseif ($vol -lt 0.5) { 0x1F509 } else { 0x1F50A }))) ('Громкость ' + [int][math]::Round($fr * 100) + '%') '' $null 1400 $fr
      }
    }
    if ($hasBat -and $line -ne $script:plLine) {
      $script:plLine = $line
      if ($on -and $cfg.plPower -and $line -eq 'Online') { Show-Toast ([char]::ConvertFromUtf32(0x1F50C)) 'Зарядка' ('Подключена' + $(if ($pct -le 100) { ' · ' + $pct + '%' } else { '' })) $null 2500 }
      if ($on -and $cfg.plPower -and $line -eq 'Offline') { Show-Toast ([char]::ConvertFromUtf32(0x1F50B)) 'Питание от батареи' $(if ($pct -le 100) { [string]$pct + '%' } else { '' }) $null 2500 }
    }
    if ($hasBat -and $pct -le 100) {
      if ($line -eq 'Offline' -and $pct -le 20 -and -not $script:plLow) {
        $script:plLow = $true
        if ($on -and $cfg.plLow) { Show-Toast ([char]::ConvertFromUtf32(0x1F50B)) 'Низкий заряд' ([string]$pct + '%. Подключи зарядку') $null 5000 (-1.0) 'warn' }
      }
      if ($line -eq 'Online' -or $pct -gt 25) { $script:plLow = $false }
    }
  } catch {
    if (-not $script:plErr) { $script:plErr = $true; Log ('plaque: ' + $_.Exception.Message) }
  }
})
$plaqueTimer.Start()

function Run-Action($id) {
  try {
    switch ($id) {
      'shot' { Show-Annotator }
      'pick' {
        SetExpanded $false
        Show-Toast ([char]::ConvertFromUtf32(0x1F3A8)) 'Пипетка' 'Наведи курсор на цвет: 3 с' $null
        $pickTimer.Stop()
        $pickTimer.Start()
      }
      'qr' { Start-Qr }
      'awake' {
        $script:awake = -not $script:awake
        [HotKey]::Awake($script:awake)
        Refresh-Tiles
      }
      'theme' {
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $cur = (Get-ItemProperty -Path $k -ErrorAction Stop).AppsUseLightTheme
        $new = if ($cur -eq 1) { 0 } else { 1 }
        Set-ItemProperty -Path $k -Name AppsUseLightTheme -Value $new -Type DWord
        Set-ItemProperty -Path $k -Name SystemUsesLightTheme -Value $new -Type DWord
      }
      'desk' { SetExpanded $false; [HotKey]::Chord([byte]0x5B, [byte]0x44) }
      'rec' { if ($script:recOn) { Stop-Rec } else { Start-Rec } }
      'mute' { try { [Audio]::Mute = -not [Audio]::Mute } catch { [NativeKeys]::Press([byte]0xAD) } }
      'lock' { Start-Process rundll32.exe 'user32.dll,LockWorkStation' }
    }
  } catch { Log ('action ' + $id + ': ' + $_.Exception.Message) }
}

$tileDefs = @(
  @('shot', 0xE722, 'Скриншот', '#5AA9FF', $false), @('pick', 0xE790, 'Пипетка', '#FF8AD8', $false), @('qr', 0x1F533, 'QR из буфера', '#C9C9D2', $true), @('awake', 0x2615, 'Не спать', '#FFB340', $true),
  @('theme', 0xE706, 'Тема Windows', '#FFD60A', $false), @('rec', 0x23FA, 'Запись экрана', '#FF453A', $true), @('mute', 0xE74F, 'Звук вкл/выкл', '#9A8CFF', $false), @('lock', 0xE72E, 'Блокировка', '#C9C9D2', $false)
)
foreach ($d in $tileDefs) {
  $tc = New-TileContent $d[1] $d[2] $d[3] $d[4]
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $window.FindResource('T')
  $b.Content = $tc[0]
  $b.Tag = [string]$d[0]
  $b.Padding = New-Object System.Windows.Thickness(4, 8, 4, 8)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
  if ($d[0] -eq 'qr') { $b.ToolTip = 'Текст из буфера отправляется на api.qrserver.com' }
  if ($d[0] -eq 'shot') { $b.ToolTip = 'Выдели область, нарисуй стрелки и рамки, скопируй' }
  $b.Add_Click({ param($s, $e) Run-Action ([string]$s.Tag) })
  $script:tiles[[string]$d[0]] = @($b, $tc[1], $tc[2])
  $null = $ui.ActGrid.Children.Add($b)
}

# ---------- скрывать в полноэкранных приложениях ----------
$fsTimer = New-Object System.Windows.Threading.DispatcherTimer
$fsTimer.Interval = [TimeSpan]::FromSeconds(3)
$script:hiddenByFs = $false
$fsTimer.Add_Tick({
  $qs = 0
  $null = [Shell]::SHQueryUserNotificationState([ref]$qs)
  $fs = ($qs -eq 3 -or $qs -eq 4)
  if ($fs -and -not $script:hiddenByFs) { $script:hiddenByFs = $true; $window.Hide() } elseif (-not $fs -and $script:hiddenByFs) { $script:hiddenByFs = $false; $window.Show() }
})
$fsTimer.Start()

# ---------- трей (выход) ----------
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.SystemIcons]::Application
try {
  $icoFile = Join-Path $dataDir 'isle.ico'
  if (Test-Path $icoFile) { $tray.Icon = New-Object System.Drawing.Icon($icoFile) }
} catch { Log ('tray icon: ' + $_.Exception.Message) }
$tray.Text = 'Isle'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$exit = $menu.Items.Add('Выйти')
$exit.Add_Click({ $tray.Visible = $false; $tray.Dispose(); $window.Close() })
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

$window.Add_Closed({
  try { Stop-VRec } catch { }
  try { Stop-Phone } catch { }
  Stop-RecNow
  $tray.Dispose()
  if ($script:weatherJob) { Remove-Job $script:weatherJob -Force -ErrorAction SilentlyContinue }
  [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown()
})

# ---------- программы (быстрый запуск) ----------
$script:appsFile = Join-Path $dataDir 'apps.json'
$script:apps = New-Object System.Collections.ArrayList
$script:appIcons = @{}
function Save-Apps {
  try { [IO.File]::WriteAllText($script:appsFile, (ConvertTo-Json -InputObject @($script:apps) -Compress), (New-Object Text.UTF8Encoding($false))) } catch { Log ('apps save: ' + $_.Exception.Message) }
}
function Load-Apps {
  $script:apps.Clear()
  $loaded = $false
  try {
    if (Test-Path $script:appsFile) {
      $j = Get-Content $script:appsFile -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($x in @($j)) { if ($x.path) { [void]$script:apps.Add(@{ name = [string]$x.name; path = [string]$x.path }) } }
      $loaded = $true
    }
  } catch { Log ('apps load: ' + $_.Exception.Message) }
  if (-not $loaded) {
    $sys = [Environment]::GetFolderPath('System')
    $win = $env:SystemRoot
    foreach ($d in @(@('Проводник', (Join-Path $win 'explorer.exe')), @('Блокнот', (Join-Path $sys 'notepad.exe')), @('Калькулятор', (Join-Path $sys 'calc.exe')), @('Paint', (Join-Path $sys 'mspaint.exe')), @('Диспетчер', (Join-Path $sys 'taskmgr.exe')))) {
      if (Test-Path $d[1]) { [void]$script:apps.Add(@{ name = $d[0]; path = $d[1] }) }
    }
    Save-Apps
  }
}

function Get-AppIcon($path) {
  if ($script:appIcons.ContainsKey($path)) { return $script:appIcons[$path] }
  $src = $null
  try {
    $ic = [System.Drawing.Icon]::ExtractAssociatedIcon($path)
    if ($ic) {
      $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ic.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
      $src.Freeze()
      $ic.Dispose()
    }
  } catch { }
  $script:appIcons[$path] = $src
  return $src
}

# ---------- свой выбор программ (вместо окна проводника) ----------
$script:appPickItems = $null
function Get-StartApps {
  $res = New-Object System.Collections.ArrayList
  $seen = @{}
  foreach ($root in @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))) {
    if (-not [IO.Directory]::Exists($root)) { continue }
    try {
      foreach ($f in [IO.Directory]::EnumerateFiles($root, '*.lnk', [IO.SearchOption]::AllDirectories)) {
        $n = [IO.Path]::GetFileNameWithoutExtension($f)
        if ($n -match '(?i)^(uninstall|удалить|деинсталл|readme|help|справка|website|сайт|license|лицензи)' -or $n -match '(?i)uninstall|удаление') { continue }
        $k = $n.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $rel = ([string]$f).Substring($root.Length).TrimStart('\')
        $parts = $rel.Split('\')
        $folder = if ($parts.Count -gt 1) { [string]$parts[0] } else { '' }
        $cat = 'app'
        if ($folder -match '(?i)^(windows |administrative|accessibility|accessories|system tools|maintenance|startup|.*sdk|.*kits|стандартные|служебные|средства|специальные|администрир)') { $cat = 'sys' } elseif ($n -match '(?i)administrative tools|windows tools|local security|verifier|component services|computer management|character map|command prompt|control panel|developer (command|powershell)|odbc|event viewer|disk cleanup|defragment|iscsi|memory diagnostic|registry editor|resource monitor|performance monitor|print management|system configuration|system information|task scheduler|recovery drive|steps recorder|math input|quick assist|wordpad|remote desktop|narrator|magnifier|on-screen keyboard|windows powershell|^powershell|^cmd$|documentation|release notes|samples|readme|manual|changelog|tutorial|командная строка|панель управления|просмотр событий|управление компьютером|таблица символов|монитор ресурсов|планировщик заданий|сведения о системе|документац|руководство|службы компонентов|источники данных') { $cat = 'sys' }
        [void]$res.Add(@{ name = $n; path = [string]$f; cat = $cat })
      }
    } catch { Log ('startapps: ' + $_.Exception.Message) }
  }
  return @($res | Sort-Object { $_.name })
}
function Test-AppAdded([string]$p) {
  foreach ($a in $script:apps) { if ([string]$a.path -eq $p) { return $true } }
  return $false
}
$script:appPickWin = $null
$appPickXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Isle - программы" Width="640" Height="600" WindowStartupLocation="CenterScreen" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" Topmost="True"
        FontFamily="Segoe UI Variable Text, Segoe UI, Segoe UI Emoji">
  <Window.Resources>
    <Style x:Key="Act" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#2A2A34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="16,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="10" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Tile" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#1C1C23"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="14" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1.5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border Margin="14" CornerRadius="24" Background="#141418" BorderBrush="#2A2A33" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
    <Grid Margin="22,18,22,18">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <Grid x:Name="PHead" Background="Transparent" Margin="0,0,0,12">
        <StackPanel>
          <TextBlock Text="Добавить программы" FontSize="22" FontWeight="SemiBold" Foreground="White"/>
          <TextBlock x:Name="PCount" FontSize="12" Foreground="#8B8B97" Margin="0,2,0,0"/>
        </StackPanel>
        <Button x:Name="PClose" Style="{StaticResource Act}" Content="&#x2715;" Background="Transparent" Foreground="#8B8B97" Width="34" Height="34" Padding="0" HorizontalAlignment="Right" VerticalAlignment="Top" FontSize="14"/>
      </Grid>
      <StackPanel Grid.Row="1">
      <Border Background="#1C1C23" CornerRadius="12" Margin="0,0,0,8">
        <Grid>
          <TextBlock x:Name="PHint" Text="Поиск по названию..." Foreground="#5A5A66" FontSize="14" VerticalAlignment="Center" Margin="14,0,0,0" IsHitTestVisible="False"/>
          <TextBox x:Name="PBox" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White" FontSize="14" Padding="12,10" MaxLength="60"/>
        </Grid>
      </Border>
      <StackPanel Orientation="Horizontal" Margin="0,0,0,12">
        <Button x:Name="PTabApp" Style="{StaticResource Act}" Content="Мои программы" FontSize="12" Padding="14,6" Margin="0,0,6,0"/>
        <Button x:Name="PTabSys" Style="{StaticResource Act}" Content="Системные" FontSize="12" Padding="14,6" Margin="0,0,6,0"/>
        <Button x:Name="PTabAll" Style="{StaticResource Act}" Content="Все" FontSize="12" Padding="14,6"/>
      </StackPanel>
      </StackPanel>
      <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Hidden">
        <WrapPanel x:Name="PGrid"/>
      </ScrollViewer>
      <TextBlock x:Name="PEmpty" Grid.Row="2" Text="Ничего не найдено" Foreground="#6f6f78" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
      <TextBlock x:Name="PLoad" Grid.Row="2" Text="Ищу программы..." Foreground="#6f6f78" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      <Grid Grid.Row="3" Margin="0,12,0,0">
        <Button x:Name="PBrowse" Style="{StaticResource Act}" Content="Выбрать файл вручную..." HorizontalAlignment="Left" FontSize="12"/>
        <Button x:Name="PDone" Style="{StaticResource Act}" Content="Готово" Background="#9aa6ff" Foreground="Black" FontWeight="SemiBold" HorizontalAlignment="Right"/>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

function Add-AppEntry([string]$p) {
  if (Test-AppAdded $p) { return }
  [void]$script:apps.Add(@{ name = [IO.Path]::GetFileNameWithoutExtension($p); path = $p })
  Save-Apps
  $script:appsDirty = $true
}
function Remove-AppEntry([string]$p) {
  for ($i = $script:apps.Count - 1; $i -ge 0; $i--) {
    if ([string]$script:apps[$i].path -eq $p) { $script:apps.RemoveAt($i) }
  }
  Save-Apps
  $script:appsDirty = $true
}
function Update-AppPickCount {
  if ($script:appPickWin) { $script:appPickWin.FindName('PCount').Text = 'Добавлено: ' + $script:apps.Count + '. Нажми на значок, чтобы добавить или убрать.' }
}
function Set-AppTileState($b) {
  $on = Test-AppAdded ([string]$b.Tag)
  $b.Background = ToBrush $(if ($on) { '#262B4A' } else { '#1C1C23' })
  $b.BorderBrush = ToBrush $(if ($on) { '#9aa6ff' } else { '#1C1C23' })
  $b.Content.Children[2].Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
}
$script:appPickTab = 'app'
function Apply-AppPickFilter {
  $pw = $script:appPickWin
  if (-not $pw) { return }
  $raw = [string]$pw.FindName('PBox').Text
  $q = $raw.Trim().ToLower()
  $pw.FindName('PHint').Visibility = if ($raw.Length -eq 0) { 'Visible' } else { 'Collapsed' }
  $shown = 0
  foreach ($c in $pw.FindName('PGrid').Children) {
    $okTab = ($script:appPickTab -eq 'all') -or ([string]$c.Uid -eq [string]$script:appPickTab)
    $vis = ($okTab -and ($q.Length -eq 0 -or ([string]$c.DataContext).Contains($q)))
    $c.Visibility = if ($vis) { 'Visible' } else { 'Collapsed' }
    if ($vis) { $shown++ }
  }
  $pw.FindName('PEmpty').Visibility = if ($shown -eq 0 -and $pw.FindName('PLoad').Visibility -ne 'Visible') { 'Visible' } else { 'Collapsed' }
  foreach ($t in @('app', 'sys', 'all')) {
    $btn = $pw.FindName('PTab' + (Get-Culture).TextInfo.ToTitleCase($t))
    if ($t -eq $script:appPickTab) { $btn.Background = ToBrush '#9aa6ff'; $btn.Foreground = [Windows.Media.Brushes]::Black } else { $btn.Background = ToBrush '#2A2A34'; $btn.Foreground = [Windows.Media.Brushes]::White }
  }
}
function Fill-AppPick {
  try {
    $w = $script:appPickWin
    if (-not $w) { return }
    if ($null -eq $script:appPickItems) { $script:appPickItems = @(Get-StartApps) }
    $grid = $w.FindName('PGrid')
    $grid.Children.Clear()
    foreach ($it in $script:appPickItems) {
      $b = New-Object System.Windows.Controls.Button
      $b.Style = $w.FindResource('Tile')
      $b.Width = 96
      $b.Height = 98
      $b.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
      $b.Tag = [string]$it.path
      $b.Uid = [string]$it.cat
      $b.DataContext = ([string]$it.name).ToLower()
      $b.ToolTip = [string]$it.name
      $g = New-Object System.Windows.Controls.Grid
      $sp = New-Object System.Windows.Controls.StackPanel
      $sp.HorizontalAlignment = 'Center'
      $img = New-Object System.Windows.Controls.Image
      $img.Width = 36
      $img.Height = 36
      $img.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
      $ico = Get-AppIcon ([string]$it.path)
      if ($ico) { $img.Source = $ico }
      $tn = New-Object System.Windows.Controls.TextBlock
      $tn.Text = [string]$it.name
      $tn.FontSize = 11
      $tn.Foreground = ToBrush '#E6E6EE'
      $tn.TextAlignment = 'Center'
      $tn.TextWrapping = 'Wrap'
      $tn.MaxHeight = 30
      $tn.Width = 84
      $tn.TextTrimming = 'CharacterEllipsis'
      [void]$sp.Children.Add($img)
      [void]$sp.Children.Add($tn)
      $mk = New-Object System.Windows.Controls.TextBlock
      $mk.Text = [string][char]0x2713
      $mk.FontSize = 13
      $mk.FontWeight = [System.Windows.FontWeights]::Bold
      $mk.Foreground = ToBrush '#9aa6ff'
      $mk.HorizontalAlignment = 'Right'
      $mk.VerticalAlignment = 'Top'
      $mk.Margin = New-Object System.Windows.Thickness(0, 6, 8, 0)
      $mk.Visibility = 'Collapsed'
      # порядок: [0] контент-панель (в Grid), [1] пусто, [2] галочка
      $sp2 = New-Object System.Windows.Controls.Border
      $sp2.Child = $sp
      [void]$g.Children.Add($sp2)
      [void]$g.Children.Add((New-Object System.Windows.Controls.Border))
      [void]$g.Children.Add($mk)
      $b.Content = $g
      Set-AppTileState $b
      $b.Add_Click({
        param($s, $e)
        try {
          $p = [string]$s.Tag
          if (Test-AppAdded $p) { Remove-AppEntry $p } else { Add-AppEntry $p }
          Set-AppTileState $s
          Update-AppPickCount
        } catch { Log ('app pick click: ' + $_.Exception.Message) }
      })
      [void]$grid.Children.Add($b)
    }
    $w.FindName('PLoad').Visibility = 'Collapsed'
    Update-AppPickCount
    Apply-AppPickFilter
  } catch { Log ('app pick fill: ' + $_.Exception.Message) }
}
function Show-AppPick {
  try {
    if ($script:appPickWin) { $script:appPickWin.Activate(); return }
    $w = [Windows.Markup.XamlReader]::Parse($appPickXaml)
    $script:appPickWin = $w
    $w.FindName('PClose').Add_Click({ if ($script:appPickWin) { $script:appPickWin.Close() } })
    $w.FindName('PDone').Add_Click({ if ($script:appPickWin) { $script:appPickWin.Close() } })
    $w.FindName('PHead').Add_MouseLeftButtonDown({ try { $script:appPickWin.DragMove() } catch { } })
    $w.Add_Closed({
      $script:appPickWin = $null
      if ($script:appsDirty -ne $false) { Render-Apps }
    })
    $w.FindName('PBox').Add_TextChanged({ Apply-AppPickFilter })
    foreach ($tn in @('PTabApp', 'PTabSys', 'PTabAll')) {
      $tb = $w.FindName($tn)
      $tb.Tag = $tn.Substring(4).ToLower()
      $tb.Add_Click({ param($s, $e) $script:appPickTab = [string]$s.Tag; Apply-AppPickFilter })
    }
    $w.FindName('PBrowse').Add_Click({
      try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = 'Программы и ярлыки (*.exe;*.lnk)|*.exe;*.lnk|Все файлы (*.*)|*.*'
        $dlg.Title = 'Выбери программу'
        if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        Add-AppEntry ([string]$dlg.FileName)
        Update-AppPickCount
      } catch { Log ('app add: ' + $_.Exception.Message) }
    })
    $script:appPickTab = 'app'
    Update-AppPickCount
    $w.Show()
    $w.Activate()
    $null = $w.FindName('PBox').Focus()
    # плитки строим после показа окна, чтобы оно открылось мгновенно
    $script:appPickT = New-Object System.Windows.Threading.DispatcherTimer
    $script:appPickT.Interval = [TimeSpan]::FromMilliseconds(40)
    $script:appPickT.Add_Tick({
      $script:appPickT.Stop()
      Fill-AppPick
    })
    $script:appPickT.Start()
  } catch {
    Log ('app pick show: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    $script:appPickWin = $null
  }
}
function Render-Apps {
  try {
    $ui.AppsPanel.Children.Clear()
    foreach ($a in $script:apps) {
      $b = New-Object System.Windows.Controls.Button
      $b.Style = $window.FindResource('T')
      $b.Width = 84
      $b.Height = 70
      $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
      $b.Padding = New-Object System.Windows.Thickness(2, 6, 2, 4)
      $b.Tag = [string]$a.path
      $b.ToolTip = [string]$a.path
      $sp = New-Object System.Windows.Controls.StackPanel
      $img = New-Object System.Windows.Controls.Image
      $img.Width = 32
      $img.Height = 32
      $ico = Get-AppIcon ([string]$a.path)
      if ($ico) { $img.Source = $ico }
      $tx = New-Object System.Windows.Controls.TextBlock
      $tx.Text = [string]$a.name
      $tx.FontSize = 10.5
      $tx.Foreground = ToBrush '#C9C9D2'
      $tx.TextAlignment = 'Center'
      $tx.TextTrimming = 'CharacterEllipsis'
      $tx.MaxWidth = 78
      $tx.FontSize = 11
      $tx.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
      [void]$sp.Children.Add($img)
      [void]$sp.Children.Add($tx)
      $b.Content = $sp
      $cm = New-Object System.Windows.Controls.ContextMenu
      $mi = New-Object System.Windows.Controls.MenuItem
      $mi.Header = 'Убрать из списка'
      $mi.Tag = [string]$a.path
      $mi.Add_Click({
        param($s, $e)
        $p = [string]$s.Tag
        for ($i = $script:apps.Count - 1; $i -ge 0; $i--) { if ([string]$script:apps[$i].path -eq $p) { $script:apps.RemoveAt($i) } }
        Save-Apps
        Render-Apps
      })
      [void]$cm.Items.Add($mi)
      $b.ContextMenu = $cm
      $b.Add_Click({
        param($s, $e)
        try { Start-Process -FilePath ([string]$s.Tag) } catch { Log ('app start: ' + $_.Exception.Message) }
      })
      [void]$ui.AppsPanel.Children.Add($b)
    }
    $add = New-Object System.Windows.Controls.Button
    $add.Style = $window.FindResource('T')
    $add.Width = 84
    $add.Height = 70
    $add.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
    $add.Content = '+'
    $add.FontSize = 24
    $add.Foreground = ToBrush '#8B8B97'
    $add.Background = ToBrush '#17FFFFFF'
    $add.ToolTip = 'Добавить программу'
    $add.Add_Click({ Show-AppPick })
    [void]$ui.AppsPanel.Children.Add($add)
    $script:appsDirty = $false
  } catch { Log ('apps render: ' + $_.Exception.Message) }
}
Load-Apps

# ---------- вкладка «Утилиты»: нагрузка, диктофон, файлы с телефона ----------
$script:toolPage = 'Hub'
$script:pc = @{}
$script:perfTiles = @{}
$script:perfBarW = 118.0
$script:vbLoaded = $false
$script:netPrev = $null
$script:netT = [DateTime]::UtcNow
$script:gpuCat = $null
$script:gpuPrev = @{}
$script:gpuLogged = $false
$script:bootTime = $null
$script:procN = 0
$script:procT = [DateTime]::UtcNow.AddMinutes(-1)

function Get-Ctr($cat, $name, $inst) {
  try {
    $c = New-Object System.Diagnostics.PerformanceCounter($cat, $name, $inst)
    [void]$c.NextValue()
    return $c
  } catch { Log ('counter ' + $cat + ': ' + $_.Exception.Message); return $null }
}

function Read-Ctr($key, $cat, $name, $inst) {
  if (-not $script:pc.ContainsKey($key)) { $script:pc[$key] = Get-Ctr $cat $name $inst }
  $c = $script:pc[$key]
  if ($null -eq $c) { return -1.0 }
  try { return [double]$c.NextValue() } catch { return -1.0 }
}

function Get-NetBytes {
  $rx = [long]0
  $tx = [long]0
  foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    $ty = [string]$n.NetworkInterfaceType
    if ($n.OperationalStatus -eq 'Up' -and $ty -ne 'Loopback' -and $ty -ne 'Tunnel') {
      try {
        $st = $n.GetIPv4Statistics()
        $rx += [long]$st.BytesReceived
        $tx += [long]$st.BytesSent
      } catch { }
    }
  }
  return @($rx, $tx)
}

function Fmt-Speed($b) {
  if ($b -ge 1048576) { return ('{0:0.0} МБ/с' -f ($b / 1048576.0)) }
  if ($b -ge 1024) { return ('{0:0} КБ/с' -f ($b / 1024.0)) }
  return ('{0:0} Б/с' -f $b)
}

function Get-GpuLoad {
  try {
    if (-not $script:gpuCat) { $script:gpuCat = New-Object System.Diagnostics.PerformanceCounterCategory('GPU Engine') }
    $cur = $script:gpuCat.ReadCategory()
    $col = $cur['Utilization Percentage']
    if ($null -eq $col) { return -1.0 }
    $by = @{}
    $new = @{}
    foreach ($k in @($col.Keys)) {
      $smp = $col[$k].Sample
      $new[$k] = $smp
      if ($script:gpuPrev.ContainsKey($k) -and ([string]$k) -match 'engtype_(\w+)') {
        $ty = $matches[1]
        $v = [double][System.Diagnostics.CounterSample]::Calculate($script:gpuPrev[$k], $smp)
        if (-not $by.ContainsKey($ty)) { $by[$ty] = 0.0 }
        $by[$ty] += $v
      }
    }
    $hadPrev = ($script:gpuPrev.Count -gt 0)
    $script:gpuPrev = $new
    if (-not $hadPrev) { return -1.0 }
    $mx = 0.0
    foreach ($ty in $by.Keys) { if ($by[$ty] -gt $mx) { $mx = $by[$ty] } }
    return [math]::Min(100.0, $mx)
  } catch {
    if (-not $script:gpuLogged) { $script:gpuLogged = $true; Log ('gpu: ' + $_.Exception.Message) }
    return -2.0
  }
}

function New-PerfTile($key, $title, $hex) {
  $b = New-Object System.Windows.Controls.Border
  $b.Background = ToBrush '#14FFFFFF'
  $b.BorderBrush = ToBrush '#1CFFFFFF'
  $b.BorderThickness = New-Object System.Windows.Thickness(1)
  $b.CornerRadius = New-Object System.Windows.CornerRadius(14)
  $b.Padding = New-Object System.Windows.Thickness(10, 5, 10, 5)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6)
  $sp = New-Object System.Windows.Controls.StackPanel
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = $title
  $t.FontSize = 9.5
  $t.FontWeight = 'SemiBold'
  $t.Foreground = ToBrush '#6f6f78'
  $v = New-Object System.Windows.Controls.TextBlock
  $v.Text = '--'
  $v.FontSize = 19
  $v.FontWeight = 'SemiBold'
  $v.Foreground = [Windows.Media.Brushes]::White
  $bg = New-Object System.Windows.Controls.Border
  $bg.Width = $script:perfBarW
  $bg.Height = 4
  $bg.CornerRadius = New-Object System.Windows.CornerRadius(2)
  $bg.Background = ToBrush '#2a2a31'
  $bg.HorizontalAlignment = 'Left'
  $bg.Margin = New-Object System.Windows.Thickness(0, 2, 0, 3)
  $bar = New-Object System.Windows.Controls.Border
  $bar.Width = 0
  $bar.Height = 4
  $bar.CornerRadius = New-Object System.Windows.CornerRadius(2)
  $bar.Background = ToBrush $hex
  $bar.HorizontalAlignment = 'Left'
  $bg.Child = $bar
  $sub = New-Object System.Windows.Controls.TextBlock
  $sub.FontSize = 10
  $sub.Foreground = ToBrush '#8b8b93'
  $sub.TextTrimming = 'CharacterEllipsis'
  [void]$sp.Children.Add($t)
  [void]$sp.Children.Add($v)
  [void]$sp.Children.Add($bg)
  [void]$sp.Children.Add($sub)
  $b.Child = $sp
  $script:perfTiles[$key] = @{ v = $v; bar = $bar; bg = $bg; sub = $sub }
  return $b
}

function Set-PerfTile($key, $value, $frac, $sub) {
  $t = $script:perfTiles[$key]
  if (-not $t) { return }
  $t.v.Text = [string]$value
  $t.sub.Text = [string]$sub
  if ($frac -lt 0) {
    $t.bg.Visibility = 'Collapsed'
  } else {
    $t.bg.Visibility = 'Visible'
    $w = [math]::Max(0.0, [math]::Min(1.0, [double]$frac)) * $script:perfBarW
    Animate $t.bar ([System.Windows.FrameworkElement]::WidthProperty) $w 350 $fadeEase
  }
}

function Update-Perf {
  try {
    # процессор
    $cpu = Read-Ctr 'cpu' 'Processor' '% Processor Time' '_Total'
    if ($cpu -ge 0) { Set-PerfTile 'cpu' ('{0}%' -f [int][math]::Round([math]::Min(100.0, $cpu))) ($cpu / 100.0) ('ядер: ' + [Environment]::ProcessorCount) } else { Set-PerfTile 'cpu' '--' -1 '' }
    # видеокарта
    $gpu = Get-GpuLoad
    if ($gpu -ge 0) { Set-PerfTile 'gpu' ('{0}%' -f [int][math]::Round($gpu)) ($gpu / 100.0) 'нагрузка 3D / видео' } elseif ($gpu -eq -2.0) { Set-PerfTile 'gpu' 'н/д' -1 'счётчик недоступен' } else { Set-PerfTile 'gpu' '--' -1 '' }
    # память
    if (-not $script:vbLoaded) { Add-Type -AssemblyName Microsoft.VisualBasic; $script:vbLoaded = $true }
    $ci = New-Object Microsoft.VisualBasic.Devices.ComputerInfo
    $tot = [double]$ci.TotalPhysicalMemory
    $av = [double]$ci.AvailablePhysicalMemory
    if ($tot -gt 0) {
      $used = $tot - $av
      Set-PerfTile 'ram' ('{0}%' -f [int][math]::Round(100.0 * $used / $tot)) ($used / $tot) (('{0:0.0} / {1:0.0} ГБ' -f ($used / 1GB), ($tot / 1GB)))
    }
    # диск
    $dk = Read-Ctr 'disk' 'PhysicalDisk' '% Disk Time' '_Total'
    $free = ''
    try { $di = New-Object System.IO.DriveInfo([IO.Path]::GetPathRoot($env:SystemRoot)); $free = ('{0}: свободно {1:0} ГБ' -f $di.Name.Substring(0, 1), ($di.AvailableFreeSpace / 1GB)) } catch { }
    if ($dk -ge 0) { Set-PerfTile 'disk' ('{0}%' -f [int][math]::Round([math]::Min(100.0, $dk))) ($dk / 100.0) $free } else { Set-PerfTile 'disk' '--' -1 $free }
    # сеть
    $nb = Get-NetBytes
    $now = [DateTime]::UtcNow
    if ($script:netPrev) {
      $dt = ($now - $script:netT).TotalSeconds
      if ($dt -gt 0.2) {
        $rd = [math]::Max(0.0, ([double]$nb[0] - [double]$script:netPrev[0]) / $dt)
        $wr = [math]::Max(0.0, ([double]$nb[1] - [double]$script:netPrev[1]) / $dt)
        Set-PerfTile 'net' (([string][char]0x2193) + ' ' + (Fmt-Speed $rd)) ([math]::Min(1.0, $rd / 10485760.0)) (([string][char]0x2191) + ' ' + (Fmt-Speed $wr))
      }
    }
    $script:netPrev = $nb
    $script:netT = $now
    # время работы
    if (-not $script:bootTime) {
      try { $script:bootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { $script:bootTime = (Get-Date).AddMilliseconds(-[double][Environment]::TickCount) }
    }
    $up = (Get-Date) - $script:bootTime
    $upTxt = if ($up.TotalDays -ge 1) { ('{0} д {1} ч' -f [int]$up.Days, [int]$up.Hours) } else { ('{0} ч {1} мин' -f [int]$up.Hours, [int]$up.Minutes) }
    if (([DateTime]::UtcNow - $script:procT).TotalSeconds -gt 10) {
      $pl = [System.Diagnostics.Process]::GetProcesses()
      $script:procN = $pl.Count
      foreach ($pp in $pl) { $pp.Dispose() }
      $script:procT = [DateTime]::UtcNow
    }
    Set-PerfTile 'up' $upTxt -1 ('процессов: ' + $script:procN)
  } catch { Log ('perf: ' + $_.Exception.Message) }
}

$script:perfDefs = @(@('cpu', 'ПРОЦЕССОР', '#8B7CFF'), @('gpu', 'ВИДЕОКАРТА', '#F472B6'), @('ram', 'ПАМЯТЬ', '#38BDF8'), @('disk', 'ДИСК', '#F59E0B'), @('net', 'СЕТЬ', '#34D399'), @('up', 'РАБОТАЕТ', '#A3A3B5'))
foreach ($d in $script:perfDefs) { [void]$ui.PerfPage.Children.Add((New-PerfTile $d[0] $d[1] $d[2])) }

$perfTimer = New-Object System.Windows.Threading.DispatcherTimer
$perfTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
$perfTimer.Add_Tick({ if ($script:expanded -and [string]$script:tab -eq 'Tools' -and $script:toolPage -eq 'Perf') { Update-Perf } })
$perfTimer.Start()


# ---------- утилиты: текст ----------
$script:laRu = 'йцукенгшщзхъфывапролджэячсмитьбюё' + 'ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ'
$script:laEn = 'qwertyuiop[]asdfghjkl;''zxcvbnm,.`' + 'QWERTYUIOP{}ASDFGHJKL:"ZXCVBNM<>~'
$script:laE2R = @{}
$script:laR2E = @{}
if ($script:laRu.Length -eq $script:laEn.Length) {
  for ($i = 0; $i -lt $script:laRu.Length; $i++) {
    $script:laE2R[$script:laEn[$i]] = $script:laRu[$i]
    $script:laR2E[$script:laRu[$i]] = $script:laEn[$i]
  }
  $script:laE2R[[char]'/'] = [char]'.'
  $script:laE2R[[char]'?'] = [char]','
  $script:laR2E[[char]'.'] = [char]'/'
  $script:laR2E[[char]','] = [char]'?'
} else { Log 'layout maps: length mismatch' }
$script:trSrc = 'абвгдеёжзийклмнопрстуфхцчшщъыьэюя'
$script:trDst = @('a', 'b', 'v', 'g', 'd', 'e', 'yo', 'zh', 'z', 'i', 'y', 'k', 'l', 'm', 'n', 'o', 'p', 'r', 's', 't', 'u', 'f', 'kh', 'ts', 'ch', 'sh', 'shch', '', 'y', '', 'e', 'yu', 'ya')

function Txt-Layout([string]$t) {
  $cyr = ([regex]::Matches($t, '[Ѐ-ӿ]')).Count
  $lat = ([regex]::Matches($t, '[A-Za-z]')).Count
  $map = if ($cyr -gt $lat) { $script:laR2E } else { $script:laE2R }
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $t.ToCharArray()) {
    if ($map.ContainsKey($ch)) { [void]$sb.Append([char]$map[$ch]) } else { [void]$sb.Append($ch) }
  }
  return $sb.ToString()
}
function Txt-Translit([string]$t) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $t.ToCharArray()) {
    $ix = $script:trSrc.IndexOf([char]::ToLower($ch))
    if ($ix -ge 0) {
      $r = [string]$script:trDst[$ix]
      if ([char]::IsUpper($ch) -and $r.Length -gt 0) { $r = $r.Substring(0, 1).ToUpper() + $r.Substring(1) }
      [void]$sb.Append($r)
    } else { [void]$sb.Append($ch) }
  }
  return $sb.ToString()
}
function Txt-Sentence([string]$t) {
  $l = $t.ToLower()
  return [regex]::Replace($l, '(^|[.!?…]\s+|\n\s*)(\p{L})', { param($m) $m.Groups[1].Value + $m.Groups[2].Value.ToUpper() })
}
function Txt-Spaces([string]$t) {
  $lines = @($t -split "\r?\n" | ForEach-Object { ([regex]::Replace($_, '[ \t]+', ' ')).Trim() })
  $r = $lines -join "`r`n"
  $r = [regex]::Replace($r, '(\r\n){3,}', "`r`n`r`n")
  return $r.Trim()
}
function Txt-Json([string]$t, [bool]$pretty) {
  try { $null = ConvertFrom-Json -InputObject $t -ErrorAction Stop } catch { return $null }
  $sb = New-Object System.Text.StringBuilder
  $a = $t.ToCharArray()
  $ind = 0
  $inStr = $false
  $esc = $false
  for ($i = 0; $i -lt $a.Length; $i++) {
    $ch = $a[$i]
    if ($inStr) {
      [void]$sb.Append($ch)
      if ($esc) { $esc = $false } elseif ($ch -eq [char]'\') { $esc = $true } elseif ($ch -eq [char]'"') { $inStr = $false }
      continue
    }
    if ($ch -eq [char]'"') { $inStr = $true; [void]$sb.Append($ch); continue }
    if ([char]::IsWhiteSpace($ch)) { continue }
    if ($ch -eq [char]'{' -or $ch -eq [char]'[') {
      $close = if ($ch -eq [char]'{') { [char]'}' } else { [char]']' }
      $j = $i + 1
      while ($j -lt $a.Length -and [char]::IsWhiteSpace($a[$j])) { $j++ }
      if ($j -lt $a.Length -and $a[$j] -eq $close) { [void]$sb.Append($ch); [void]$sb.Append($close); $i = $j; continue }
      [void]$sb.Append($ch)
      if ($pretty) { $ind++; [void]$sb.Append("`r`n"); [void]$sb.Append(' ' * (2 * $ind)) }
      continue
    }
    if ($ch -eq [char]'}' -or $ch -eq [char]']') {
      if ($pretty) { $ind = [math]::Max(0, $ind - 1); [void]$sb.Append("`r`n"); [void]$sb.Append(' ' * (2 * $ind)) }
      [void]$sb.Append($ch)
      continue
    }
    if ($ch -eq [char]',') {
      [void]$sb.Append($ch)
      if ($pretty) { [void]$sb.Append("`r`n"); [void]$sb.Append(' ' * (2 * $ind)) }
      continue
    }
    if ($ch -eq [char]':') { [void]$sb.Append($ch); if ($pretty) { [void]$sb.Append(' ') }; continue }
    [void]$sb.Append($ch)
  }
  return $sb.ToString()
}

function Txt-Counts([string]$t) {
  return ('{0} симв. · {1} сл.' -f $t.Length, ([regex]::Matches($t, '\S+')).Count)
}

function Txt-Apply($name) {
  $t = [string]$ui.TxtBox.Text
  $out = $null
  $msg = ''
  $toClip = $true
  try {
    switch ([string]$name) {
      'clip' {
        $toClip = $false
        if ([System.Windows.Clipboard]::ContainsText()) { $out = [System.Windows.Clipboard]::GetText(); $msg = 'вставлено' } else { $msg = 'в буфере нет текста' }
      }
      'copy' { $out = $t; $msg = 'скопировано' }
      'clear' { $toClip = $false; $out = ''; $msg = '' }
      'upper' { $out = $t.ToUpper() }
      'lower' { $out = $t.ToLower() }
      'title' { $out = (Get-Culture).TextInfo.ToTitleCase($t.ToLower()) }
      'sent' { $out = Txt-Sentence $t }
      'layout' { $out = Txt-Layout $t }
      'translit' { $out = Txt-Translit $t }
      'nobr' { $out = ([regex]::Replace($t, '\s*[\r\n]+\s*', ' ')).Trim() }
      'nosp' { $out = Txt-Spaces $t }
      'jpretty' { $out = Txt-Json $t $true; if ($null -eq $out) { $msg = 'это не JSON' } }
      'jmin' { $out = Txt-Json $t $false; if ($null -eq $out) { $msg = 'это не JSON' } }
      'b64e' { $out = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($t)) }
      'b64d' {
        try { $out = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($t -replace '\s', ''))) } catch { $out = $null; $msg = 'это не Base64' }
      }
    }
  } catch { Log ('txt ' + $name + ': ' + $_.Exception.Message); $out = $null; $msg = 'не получилось' }
  if ($null -eq $out) { $ui.TxtStatus.Text = $msg; return }
  if ($t -cne $out -or $name -eq 'clip') { $ui.TxtBox.Text = $out }
  if ($toClip -and $out.Length -gt 0) {
    try { [System.Windows.Clipboard]::SetText($out); $script:lastClip = $out; if (-not $msg) { $msg = 'в буфере' } } catch { $msg = 'буфер занят' }
  }
  $ui.TxtStatus.Text = $(if ($msg) { $msg + ' · ' } else { '' }) + (Txt-Counts ([string]$ui.TxtBox.Text))
}

$ui.TxtBox.Add_TextChanged({
  $ui.TxtHintBox.Visibility = if ($ui.TxtBox.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' }
  $ui.TxtStatus.Text = if ($ui.TxtBox.Text.Length -eq 0) { '' } else { Txt-Counts ([string]$ui.TxtBox.Text) }
})
# подсветка рамки при вводе
$ui.TxtBox.Add_GotKeyboardFocus({
  try { $c = Get-TabColor 'Tools'; $ui.TxtCard.BorderBrush = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb(150, $c.R, $c.G, $c.B)) } catch { }
})
$ui.TxtBox.Add_LostKeyboardFocus({ try { $ui.TxtCard.BorderBrush = ToBrush '#1CFFFFFF' } catch { } })
$ui.TxtPaste.Add_Click({ Txt-Apply 'clip'; $null = $ui.TxtBox.Focus() })
$ui.TxtCopy.Add_Click({ Txt-Apply 'copy' })
$ui.TxtClear.Add_Click({ Txt-Apply 'clear'; $null = $ui.TxtBox.Focus() })

# действия сгруппированы по темам: показывается один ряд, остальное не мешает
$script:txtCats = @(
  @('Регистр', @(@('upper', 'ВЕРХНИЙ'), @('lower', 'нижний'), @('title', 'Каждое Слово'), @('sent', 'Предложение'))),
  @('Язык', @(@('layout', 'Раскладка en ↔ ru'), @('translit', 'Транслит'))),
  @('Порядок', @(@('nobr', 'Без переносов'), @('nosp', 'Без лишних пробелов'))),
  @('Код', @(@('jpretty', 'JSON красиво'), @('jmin', 'JSON в строку'), @('b64e', '→ Base64'), @('b64d', 'Base64 →')))
)
$script:txtCat = 0
function Show-TxtCat($idx) {
  $script:txtCat = [int]$idx
  $ui.TxtBtns.Children.Clear()
  foreach ($d in $script:txtCats[$script:txtCat][1]) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $window.FindResource('T')
    $b.Content = $d[1]
    $b.Tag = $d[0]
    $b.FontSize = 11.5
    $b.Height = 26
    $b.Padding = New-Object System.Windows.Thickness(12, 0, 12, 0)
    $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
    $b.Add_Click({ param($s, $e) Txt-Apply ([string]$s.Tag) })
    [void]$ui.TxtBtns.Children.Add($b)
  }
  $k = 0
  foreach ($cb in $ui.TxtCats.Children) {
    $sel = ($k -eq $script:txtCat)
    $cb.Background = if ($sel) { ToBrush '#26FFFFFF' } else { [Windows.Media.Brushes]::Transparent }
    $cb.Foreground = if ($sel) { [Windows.Media.Brushes]::White } else { ToBrush '#8b8b93' }
    $k++
  }
}
$ci = 0
foreach ($cat in $script:txtCats) {
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $window.FindResource('B')
  $b.Content = [string]$cat[0]
  $b.Tag = $ci
  $b.FontSize = 11
  $b.Padding = New-Object System.Windows.Thickness(10, 2, 10, 2)
  $b.Margin = New-Object System.Windows.Thickness(0, 0, 2, 0)
  $b.Background = [Windows.Media.Brushes]::Transparent
  $b.Add_Click({ param($s, $e) Show-TxtCat ([int]$s.Tag) })
  [void]$ui.TxtCats.Children.Add($b)
  $ci++
}
Show-TxtCat 0

# ---------- утилиты: напоминания ----------
$script:remFile = Join-Path $dataDir 'reminders.json'
$script:rems = New-Object System.Collections.ArrayList
$script:ruCult = [Globalization.CultureInfo]::GetCultureInfo('ru-RU')

function Cut-Rx([string]$s, [string]$re) {
  $m = [regex]::Match($s, $re, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  if ($m.Success) { return @($m, $s.Remove($m.Index, $m.Length).Insert($m.Index, ' ')) }
  return @($null, $s)
}

# разбор фразы: «завтра в 9 позвонить маме», «через 20 минут выключить плиту», «в пятницу в 18:30 сдать отчёт»
function Parse-Reminder([string]$raw, [DateTime]$now) {
  $s = ' ' + $raw.Trim() + ' '
  $s = [regex]::Replace($s, '^\s*(?:напомни(?:ть)?|remind)(?:\s+мне)?(?=\s)', ' ', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  $at = $null
  $r = Cut-Rx $s '(?<![\p{L}\d])через\s+полчаса(?![\p{L}])'
  if ($r[0]) { $at = $now.AddMinutes(30); $s = $r[1] }
  if (-not $at) {
    $r = Cut-Rx $s '(?<![\p{L}\d])через\s+(?:(\d{1,4})\s*)?(секунд\w*|сек\.?|минут\w*|мин\.?|час\w*|ч(?![\p{L}])|дн\w*|день|недел\w*)'
    if ($r[0]) {
      $n = 1
      if ($r[0].Groups[1].Success) { $n = [int]$r[0].Groups[1].Value }
      $u = $r[0].Groups[2].Value.ToLower()
      if ($u.StartsWith('сек')) { $at = $now.AddSeconds($n) } elseif ($u.StartsWith('мин')) { $at = $now.AddMinutes($n) } elseif ($u.StartsWith('час') -or $u -eq 'ч') { $at = $now.AddHours($n) } elseif ($u.StartsWith('нед')) { $at = $now.AddDays(7 * $n) } else { $at = $now.AddDays($n) }
      $s = $r[1]
    }
  }
  if (-not $at) {
    $months = @('января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря')
    $dayDate = $null
    $wdTarget = $null
    $dayOff = $null
    $hh = $null
    $mm = 0
    $pd = $null
    $r = Cut-Rx $s ('(?<![\p{L}\d])(\d{1,2})\s+(' + ($months -join '|') + ')(?![\p{L}])')
    if ($r[0]) {
      $dd = [int]$r[0].Groups[1].Value
      $mi = [array]::IndexOf($months, $r[0].Groups[2].Value.ToLower()) + 1
      try {
        $dt = New-Object DateTime($now.Year, $mi, $dd)
        if ($dt.Date -lt $now.Date) { $dt = $dt.AddYears(1) }
        $dayDate = [DateTime]::SpecifyKind($dt.Date, [System.DateTimeKind]::Local)
        $s = $r[1]
      } catch { }
    }
    $r = Cut-Rx $s '(?<![\p{L}\d])(?:в|во|на)\s+(понедельник|вторник|сред[ауы]|четверг|пятниц[ауы]|суббот[ауы]|воскресенье)(?![\p{L}])'
    if ($r[0]) {
      $p3 = $r[0].Groups[1].Value.ToLower().Substring(0, 3)
      $wdTarget = switch ($p3) { 'пон' { 1 } 'вто' { 2 } 'сре' { 3 } 'чет' { 4 } 'пят' { 5 } 'суб' { 6 } default { 0 } }
      $s = $r[1]
    }
    $r = Cut-Rx $s '(?<![\p{L}\d])(послезавтра|завтра|сегодня)(?![\p{L}])'
    if ($r[0]) {
      $w = $r[0].Groups[1].Value.ToLower()
      $dayOff = if ($w -eq 'послезавтра') { 2 } elseif ($w -eq 'завтра') { 1 } else { 0 }
      $s = $r[1]
    }
    $r = Cut-Rx $s '(?<![\p{L}\d])(утром|днём|днем|вечером|ночью)(?![\p{L}])'
    if ($r[0]) {
      $pw = $r[0].Groups[1].Value.ToLower()
      $pd = switch ($pw) { 'утром' { 9 } 'вечером' { 19 } 'ночью' { 23 } default { 13 } }
      $s = $r[1]
    }
    $r = Cut-Rx $s '(?<![\p{L}\d])в\s+(полдень|полночь)(?![\p{L}])'
    if ($r[0]) {
      $hh = if ($r[0].Groups[1].Value.ToLower() -eq 'полдень') { 12 } else { 0 }
      $mm = 0
      $s = $r[1]
    }
    if ($null -eq $hh) {
      $r = Cut-Rx $s '(?<![\p{L}\d:.])(?:в|к|около)\s*(\d{1,2})(?:[:.](\d{2}))?(?![\d:])\s*(утра|дня|вечера|ночи)?(?:\s*час(?:ов|а)?(?![\p{L}]))?'
      if ($r[0]) {
        $h = [int]$r[0].Groups[1].Value
        $m = 0
        if ($r[0].Groups[2].Success) { $m = [int]$r[0].Groups[2].Value }
        $pdw = $r[0].Groups[3].Value.ToLower()
        if ($h -le 23 -and $m -le 59) {
          if ($pdw -eq 'дня' -or $pdw -eq 'вечера') { if ($h -lt 12) { $h += 12 } } elseif ($pdw -eq 'ночи') { if ($h -eq 12) { $h = 0 } elseif ($h -ge 6 -and $h -lt 12) { $h += 12 } } elseif ($pdw -eq 'утра') { if ($h -eq 12) { $h = 0 } }
          $hh = $h
          $mm = $m
          $s = $r[1]
        }
      }
    }
    if ($null -eq $hh) {
      $r = Cut-Rx $s '(?<![\d:.])(\d{1,2}):(\d{2})(?![\d:])'
      if ($r[0]) {
        $h = [int]$r[0].Groups[1].Value
        $m = [int]$r[0].Groups[2].Value
        if ($h -le 23 -and $m -le 59) { $hh = $h; $mm = $m; $s = $r[1] }
      }
    }
    $hasTime = ($null -ne $hh)
    if (-not $hasTime -and $null -ne $pd) { $hh = $pd; $mm = 0; $hasTime = $true }
    $base = $null
    if ($null -ne $dayDate) { $base = $dayDate } elseif ($null -ne $wdTarget) { $base = $now.Date.AddDays((([int]$wdTarget - [int]$now.DayOfWeek) + 7) % 7) } elseif ($null -ne $dayOff) { $base = $now.Date.AddDays($dayOff) }
    if ($null -eq $base -and -not $hasTime) { return $null }
    $onlyTime = ($null -eq $base)
    if ($onlyTime) { $base = $now.Date }
    if (-not $hasTime) { $hh = 9; $mm = 0 }
    $at = $base.AddHours($hh).AddMinutes($mm)
    if ($null -ne $wdTarget -and $null -eq $dayDate -and $at -le $now) { $at = $at.AddDays(7) }
    if ($onlyTime -and $at -le $now) { $at = $at.AddDays(1) }
  }
  if ($at -le $now) { return $null }
  $txt = [regex]::Replace($s, '\s+', ' ').Trim()
  $txt = [regex]::Replace($txt, '^(?:что|чтобы|о том,? что)\s+', '', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
  $txt = $txt.Trim(' ', ',', '.', ':', '-', ';')
  if (-not $txt) { $txt = 'Напоминание' }
  $txt = $txt.Substring(0, 1).ToUpper() + $txt.Substring(1)
  return @{ at = $at; text = $txt }
}

function Fmt-RemTime([DateTime]$d) {
  $days = ($d.Date - [DateTime]::Today).Days
  $tm = $d.ToString('HH:mm')
  if ($days -eq 0) { return ('Сегодня ' + $tm) }
  if ($days -eq 1) { return ('Завтра ' + $tm) }
  return ($d.ToString('d MMM', $script:ruCult) + ' ' + $tm)
}

function Save-Rems {
  try {
    $arr = @()
    foreach ($r in $script:rems) { $arr += [pscustomobject]@{ id = [string]$r.id; at = ([DateTime]$r.dt).ToString('o'); text = [string]$r.text } }
    $json = ConvertTo-Json -InputObject $arr -Depth 3
    [IO.File]::WriteAllText($script:remFile, $json, (New-Object Text.UTF8Encoding($false)))
  } catch { Log ('rem save: ' + $_.Exception.Message) }
}
function Load-Rems {
  try {
    if (-not [IO.File]::Exists($script:remFile)) { return }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($script:remFile, [Text.Encoding]::UTF8))
    foreach ($r in @($j)) {
      if (-not $r -or -not $r.at) { continue }
      $dt = [DateTime]::ParseExact([string]$r.at, 'o', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
      if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) { $dt = [DateTime]::SpecifyKind($dt, [System.DateTimeKind]::Local) }
      [void]$script:rems.Add(@{ id = [string]$r.id; dt = $dt.ToLocalTime(); text = [string]$r.text })
    }
  } catch { Log ('rem load: ' + $_.Exception.Message) }
}
function Add-Reminder([DateTime]$at, [string]$text) {
  [void]$script:rems.Add(@{ id = [guid]::NewGuid().ToString('N').Substring(0, 8); dt = $at; text = $text })
  $sorted = @($script:rems | Sort-Object { $_.dt })
  $script:rems.Clear()
  foreach ($r in $sorted) { [void]$script:rems.Add($r) }
  Save-Rems
  if ([string]$script:toolPage -eq 'Rem') { Render-Rems }
}
function Remove-Reminder([string]$id) {
  for ($i = $script:rems.Count - 1; $i -ge 0; $i--) { if ([string]$script:rems[$i].id -eq $id) { $script:rems.RemoveAt($i) } }
  Save-Rems
  Render-Rems
}
function Render-Rems {
  try {
    $ui.RemList.Children.Clear()
    $ui.RemEmpty.Visibility = if ($script:rems.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    foreach ($r in $script:rems) {
      $g = New-Object System.Windows.Controls.Grid
      $g.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
      $bg = New-Object System.Windows.Controls.Border
      $bg.Background = ToBrush '#14FFFFFF'
      $bg.BorderBrush = ToBrush '#1CFFFFFF'
      $bg.BorderThickness = New-Object System.Windows.Thickness(1)
      $bg.CornerRadius = New-Object System.Windows.CornerRadius(10)
      $bg.Padding = New-Object System.Windows.Thickness(10, 5, 4, 5)
      $c0 = New-Object System.Windows.Controls.ColumnDefinition
      $c0.Width = New-Object System.Windows.GridLength(92)
      $c1 = New-Object System.Windows.Controls.ColumnDefinition
      $c2 = New-Object System.Windows.Controls.ColumnDefinition
      $c2.Width = [System.Windows.GridLength]::Auto
      $inner = New-Object System.Windows.Controls.Grid
      [void]$inner.ColumnDefinitions.Add($c0)
      [void]$inner.ColumnDefinitions.Add($c1)
      [void]$inner.ColumnDefinitions.Add($c2)
      $tt = New-Object System.Windows.Controls.TextBlock
      $tt.Text = Fmt-RemTime ([DateTime]$r.dt)
      $tt.FontSize = 11
      $tt.FontWeight = 'SemiBold'
      $tt.Foreground = New-Object System.Windows.Media.SolidColorBrush((Get-TabColor 'Tools'))
      $tt.VerticalAlignment = 'Center'
      $tx = New-Object System.Windows.Controls.TextBlock
      $tx.Text = [string]$r.text
      $tx.FontSize = 12
      $tx.Foreground = [Windows.Media.Brushes]::White
      $tx.TextTrimming = 'CharacterEllipsis'
      $tx.VerticalAlignment = 'Center'
      [System.Windows.Controls.Grid]::SetColumn($tx, 1)
      $x = New-Object System.Windows.Controls.Button
      $x.Style = $window.FindResource('B')
      $x.Content = [string][char]0x2715
      $x.FontSize = 11
      $x.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
      $x.Background = [Windows.Media.Brushes]::Transparent
      $x.Foreground = ToBrush '#8b8b93'
      $x.Tag = [string]$r.id
      $x.Add_Click({ param($s, $e) Remove-Reminder ([string]$s.Tag) })
      [System.Windows.Controls.Grid]::SetColumn($x, 2)
      [void]$inner.Children.Add($tt)
      [void]$inner.Children.Add($tx)
      [void]$inner.Children.Add($x)
      $bg.Child = $inner
      [void]$g.Children.Add($bg)
      [void]$ui.RemList.Children.Add($g)
    }
  } catch { Log ('rem render: ' + $_.Exception.Message) }
}

$script:remMsgTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:remMsgTimer.Interval = [TimeSpan]::FromSeconds(3.5)
$script:remMsgTimer.Add_Tick({ $script:remMsgTimer.Stop(); $ui.RemMsg.Visibility = 'Collapsed' })
function Submit-Reminder {
  $t = [string]$ui.RemBox.Text
  if (-not $t.Trim()) { return }
  $p = $null
  try { $p = Parse-Reminder $t (Get-Date) } catch { Log ('rem parse: ' + $_.Exception.Message) }
  if (-not $p) {
    $ui.RemMsg.Text = 'Не понял время. Пример: завтра в 9 позвонить маме'
    $ui.RemMsg.Visibility = 'Visible'
    $script:remMsgTimer.Stop()
    $script:remMsgTimer.Start()
    return
  }
  Add-Reminder $p.at ([string]$p.text)
  $ui.RemBox.Text = ''
  $ui.RemMsg.Visibility = 'Collapsed'
}
$ui.RemAdd.Add_Click({ Submit-Reminder })
$ui.RemBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Submit-Reminder } })
$ui.RemBox.Add_TextChanged({ $ui.RemHint.Visibility = if ($ui.RemBox.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' } })

# проверка сроков: сработавшее напоминание показывается плашкой, пока остров не раскрыт
$remTimer = New-Object System.Windows.Threading.DispatcherTimer
$remTimer.Interval = [TimeSpan]::FromSeconds(10)
$remTimer.Add_Tick({
  try {
    if ($script:rems.Count -eq 0) { return }
    $now = Get-Date
    $due = $null
    foreach ($r in $script:rems) { if (([DateTime]$r.dt) -le $now) { $due = $r; break } }
    if (-not $due) { return }
    if ($script:expanded -and $cfg.toasts) { return }
    $late = ($now - ([DateTime]$due.dt)).TotalMinutes
    $script:rems.Remove($due)
    Save-Rems
    if ([string]$script:toolPage -eq 'Rem') { Render-Rems }
    try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
    $title = if ($late -gt 60) { 'Пропущено напоминание' } else { 'Напоминание' }
    $script:alert = $true
    $ui.Clock.Text = 'Напоминание'
    $ui.Clock.Foreground = [Windows.Media.Brushes]::Orange
    Show-Toast ([char]::ConvertFromUtf32(0x1F514)) $title ([string]$due.text) $null 9000 (-1.0) 'alarm'
  } catch { Log ('rem tick: ' + $_.Exception.Message) }
})
Load-Rems
$remTimer.Start()

$script:toolBtns = @{ Perf = $ui.TlPerf; Rec = $ui.TlRec; Phone = $ui.TlPhone; Txt = $ui.TlTxt; Rem = $ui.TlRem }
$script:toolPages = @{ Perf = $ui.PerfPage; Rec = $ui.RecPage; Phone = $ui.PhonePage; Txt = $ui.TxtPage; Rem = $ui.RemPage }
$script:toolArt = @{ Perf = 'gauge'; Rec = 'mic'; Phone = 'phone'; Txt = 'note'; Rem = 'bell' }
$script:toolTitle = @{ Perf = 'Нагрузка'; Rec = 'Диктофон'; Phone = 'С телефона'; Txt = 'Текст'; Rem = 'Напоминания' }
function Show-ToolPage($p) {
  if ($p) { $script:toolPage = [string]$p }
  foreach ($k in $script:toolPages.Keys) {
    $script:toolPages[$k].Visibility = if ($k -eq $script:toolPage) { 'Visible' } else { 'Collapsed' }
  }
  $ui.HubPage.Visibility = if ($script:toolPage -eq 'Hub') { 'Visible' } else { 'Collapsed' }
  if ($script:toolPage -eq 'Hub') {
    $ui.TlHead.Visibility = 'Collapsed'
    if (-not $ui.TlImgPerf.Source) {
      foreach ($k in $script:toolArt.Keys) { $ui[('TlImg' + $k)].Source = Get-Art $script:toolArt[$k] }
    }
  } else {
    $ui.TlHead.Visibility = 'Visible'
    $ui.TlHeadImg.Source = Get-Art $script:toolArt[$script:toolPage]
    $ui.TlHeadText.Text = [string]$script:toolTitle[$script:toolPage]
  }
  if ($script:toolPage -eq 'Perf') { Update-Perf }
  if ($script:toolPage -eq 'Rec') { Render-Recs }
  if ($script:toolPage -eq 'Phone') { Update-PhonePage }
  if ($script:toolPage -eq 'Rem') { Render-Rems }
}
foreach ($k in 'Perf', 'Rec', 'Phone', 'Txt', 'Rem') {
  $script:toolBtns[$k].Tag = $k
  $script:toolBtns[$k].Add_Click({ param($s, $e) Show-ToolPage ([string]$s.Tag) })
}
$ui.TlBack.Add_Click({ Show-ToolPage 'Hub' })

# ---------- диктофон (WAV через winmm, ничего не устанавливается) ----------
$script:vrOn = $false
$script:vrStart = [DateTime]::UtcNow
$script:vrReady = $true

function Invoke-Mci($cmd) {
  $sb = New-Object System.Text.StringBuilder 256
  $r = [WinApi]::mciSendString([string]$cmd, $sb, 256, [IntPtr]::Zero)
  if ($r -ne 0) { Log ('mci "' + $cmd + '" -> ' + $r) }
  return [int]$r
}

function Get-VoiceDir {
  $d = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Isle Записи'
  if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
  return $d
}

function Update-VRecUi {
  $ui.RecDotIcon.FontFamily = $script:fluentFont
  $ui.RecDotIcon.Text = [char]::ConvertFromUtf32($(if ($script:vrOn) { 0xE71A } else { 0xE720 }))
  $ui.RecDot.Background = if ($script:vrOn) { ToBrush '#3A3A44' } else { ToBrush '#FF453A' }
  if (-not $script:recOn) { $ui.Clock.Foreground = if ($script:vrOn) { ToBrush '#FF453A' } else { [Windows.Media.Brushes]::White } }
  RefreshClock
}

function Start-VRec {
  if ($script:vrOn) { return }
  if (-not $script:vrReady) { $ui.RecTime.Text = 'недоступно'; return }
  try {
    $r = Invoke-Mci 'open new type waveaudio alias isle_voice'
    if ($r -ne 0) { $ui.RecTime.Text = 'нет микрофона'; return }
    [void](Invoke-Mci 'set isle_voice time format ms')
    [void](Invoke-Mci 'set isle_voice bitspersample 16')
    [void](Invoke-Mci 'set isle_voice samplespersec 44100')
    [void](Invoke-Mci 'set isle_voice channels 1')
    $r = Invoke-Mci 'record isle_voice'
    if ($r -ne 0) { [void](Invoke-Mci 'close isle_voice'); $ui.RecTime.Text = 'нет микрофона'; return }
    $script:vrOn = $true
    $script:vrStart = [DateTime]::UtcNow
    $vrTick.Start()
    Update-VRecUi
  } catch { Log ('vrec start: ' + $_.Exception.Message) }
}

function Stop-VRec {
  if (-not $script:vrOn) { return }
  $vrTick.Stop()
  $script:vrOn = $false
  try {
    [void](Invoke-Mci 'stop isle_voice')
    $nm = ([string]$ui.RecName.Text).Trim()
    foreach ($ch in [IO.Path]::GetInvalidFileNameChars()) { $nm = $nm.Replace([string]$ch, '') }
    if (-not $nm) { $nm = 'Запись' }
    $file = Join-Path (Get-VoiceDir) ($nm + ' ' + (Get-Date).ToString('yyyy-MM-dd HH-mm-ss') + '.wav')
    $r = Invoke-Mci ('save isle_voice "' + $file + '"')
    [void](Invoke-Mci 'close isle_voice')
    $ui.RecName.Text = ''
    $ui.RecTime.Text = if ($r -eq 0) { 'сохранено' } else { 'ошибка записи' }
  } catch { Log ('vrec stop: ' + $_.Exception.Message) }
  Update-VRecUi
  Render-Recs
}

$vrTick = New-Object System.Windows.Threading.DispatcherTimer
$vrTick.Interval = [TimeSpan]::FromMilliseconds(500)
$vrTick.Add_Tick({
  if ($script:vrOn) {
    $ui.RecTime.Text = Fmt ([int]([DateTime]::UtcNow - $script:vrStart).TotalSeconds)
    RefreshClock
  }
})

function Render-Recs {
  try {
    $ui.RecList.Children.Clear()
    $files = @()
    $dir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Isle Записи'
    if (Test-Path $dir) { $files = @(Get-ChildItem -Path $dir -Filter '*.wav' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 8) }
    $ui.RecEmpty.Visibility = if ($files.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    $ui.RecDotIcon.FontFamily = $script:fluentFont
    $ui.RecDotIcon.Text = [char]::ConvertFromUtf32($(if ($script:vrOn) { 0xE71A } else { 0xE720 }))
    foreach ($f in $files) {
      $b = New-Object System.Windows.Controls.Button
      $b.Style = $window.FindResource('T')
      $b.Height = 32
      $b.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
      $b.Padding = New-Object System.Windows.Thickness(10, 2, 10, 2)
      $b.HorizontalContentAlignment = 'Stretch'
      $b.Tag = [string]$f.FullName
      $g = New-Object System.Windows.Controls.Grid
      $c0 = New-Object System.Windows.Controls.ColumnDefinition
      $c1 = New-Object System.Windows.Controls.ColumnDefinition
      $c1.Width = [System.Windows.GridLength]::Auto
      [void]$g.ColumnDefinitions.Add($c0)
      [void]$g.ColumnDefinitions.Add($c1)
      $tn = New-Object System.Windows.Controls.TextBlock
      $tn.Text = [IO.Path]::GetFileNameWithoutExtension($f.Name)
      $tn.FontSize = 11.5
      $tn.Foreground = [Windows.Media.Brushes]::White
      $tn.TextTrimming = 'CharacterEllipsis'
      $tn.VerticalAlignment = 'Center'
      $ti = New-Object System.Windows.Controls.TextBlock
      $ti.Text = ('{0:0.0} МБ' -f ($f.Length / 1048576.0))
      $ti.FontSize = 10
      $ti.Foreground = ToBrush '#8b8b93'
      $ti.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
      $ti.VerticalAlignment = 'Center'
      [System.Windows.Controls.Grid]::SetColumn($ti, 1)
      [void]$g.Children.Add($tn)
      [void]$g.Children.Add($ti)
      $b.Content = $g
      $cm = New-Object System.Windows.Controls.ContextMenu
      $mi = New-Object System.Windows.Controls.MenuItem
      $mi.Header = 'Удалить запись'
      $mi.Tag = [string]$f.FullName
      $mi.Add_Click({
        param($s, $e)
        try { [IO.File]::Delete([string]$s.Tag) } catch { Log ('rec delete: ' + $_.Exception.Message) }
        Render-Recs
      })
      [void]$cm.Items.Add($mi)
      $b.ContextMenu = $cm
      $b.Add_Click({ param($s, $e) try { Start-Process -FilePath ([string]$s.Tag) } catch { Log ('rec play: ' + $_.Exception.Message) } })
      [void]$ui.RecList.Children.Add($b)
    }
  } catch { Log ('recs render: ' + $_.Exception.Message) }
}

$ui.RecDot.Add_MouseLeftButtonUp({ if ($script:vrOn) { Stop-VRec } else { Start-VRec } })
$ui.RecFolder.Add_Click({ try { Start-Process -FilePath (Get-VoiceDir) } catch { Log ('rec folder: ' + $_.Exception.Message) } })
$ui.RecName.Add_TextChanged({ $ui.RecNameHint.Visibility = if ($ui.RecName.Text.Length -eq 0) { 'Visible' } else { 'Collapsed' } })

# ---------- файлы с телефона на ПК по QR (локальная сеть) ----------
$script:phState = $null
$script:phPs = $null
$script:phRs = $null
$script:phUrl = ''
$script:phCount = 0
$script:phQrJob = $null
$script:phQrStart = [DateTime]::UtcNow

$script:phoneHtml = @'
<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Isle</title>
<style>body{margin:0;font-family:system-ui,sans-serif;background:#0b0b0e;color:#fff;display:flex;min-height:100vh;align-items:center;justify-content:center}
.c{width:min(92vw,420px);text-align:center}h1{font-size:20px;font-weight:600;margin:0 0 6px}p{color:#8b8b93;font-size:14px;margin:0 0 20px}
label{display:block;padding:18px;border-radius:18px;background:#9aa6ff;color:#000;font-weight:600;font-size:16px}
input{display:none}#l{margin-top:18px;font-size:14px;color:#c4c4cc;text-align:left}.ok{color:#34d399}.er{color:#ff453a}</style></head>
<body><div class="c"><h1>Отправить на ПК</h1><p>Выбери файлы - они появятся на компьютере</p>
<label>Выбрать файлы<input id="f" type="file" multiple></label><div id="l"></div></div>
<script>
var f=document.getElementById('f'),l=document.getElementById('l');
f.onchange=async function(){for(var i=0;i<f.files.length;i++){var x=f.files[i],d=document.createElement('div');d.textContent=x.name+' ...';l.appendChild(d);
try{var r=await fetch('/@@T@@/up?name='+encodeURIComponent(x.name),{method:'POST',body:x});d.textContent=x.name+(r.ok?' - готово':' - ошибка');d.className=r.ok?'ok':'er'}catch(e){d.textContent=x.name+' - ошибка';d.className='er'}}f.value=''};
</script></body></html>
'@

# серверный поток: принимает файлы без прав администратора (TcpListener)
$script:phoneServer = @'
param($port, $token, $dir, $html, $st)
$ErrorActionPreference = 'Stop'
$l = $null
try {
  $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, [int]$port)
  $l.Start()
  $st['running'] = $true
  while (-not $st['stop']) {
    if (-not $l.Pending()) { Start-Sleep -Milliseconds 80; continue }
    $c = $l.AcceptTcpClient()
    try {
      $c.ReceiveTimeout = 4000
      $c.SendTimeout = 30000
      $ns = $c.GetStream()
      $hb = New-Object System.IO.MemoryStream
      $prev = New-Object byte[] 4
      $one = New-Object byte[] 1
      $n = 0
      while ($hb.Length -lt 16384) {
        $r = $ns.Read($one, 0, 1)
        if ($r -le 0) { break }
        $hb.WriteByte($one[0])
        $prev[0] = $prev[1]; $prev[1] = $prev[2]; $prev[2] = $prev[3]; $prev[3] = $one[0]
        if ($prev[0] -eq 13 -and $prev[1] -eq 10 -and $prev[2] -eq 13 -and $prev[3] -eq 10) { break }
      }
      $head = [System.Text.Encoding]::ASCII.GetString($hb.ToArray())
      $lines = $head -split "`r`n"
      $req = $lines[0].Split(' ')
      $method = $req[0]
      $target = if ($req.Length -gt 1) { $req[1] } else { '/' }
      $clen = [long]0
      foreach ($ln in $lines) { if ($ln -match '^(?i)content-length:\s*(\d+)') { $clen = [long]$matches[1] } }
      $path = $target
      $qs = ''
      $qi = $target.IndexOf('?')
      if ($qi -ge 0) { $path = $target.Substring(0, $qi); $qs = $target.Substring($qi + 1) }
      $respBody = [byte[]]@()
      $code = '404 Not Found'
      $ctype = 'text/plain; charset=utf-8'
      if ($method -eq 'GET' -and $path -eq ('/' + $token)) {
        $code = '200 OK'
        $ctype = 'text/html; charset=utf-8'
        $respBody = [System.Text.Encoding]::UTF8.GetBytes($html)
      } elseif ($method -eq 'POST' -and $path -eq ('/' + $token + '/up') -and $clen -gt 0) {
        $name = 'file'
        foreach ($kv in $qs.Split('&')) { if ($kv.StartsWith('name=')) { $name = [uri]::UnescapeDataString($kv.Substring(5).Replace('+', ' ')) } }
        $name = [IO.Path]::GetFileName($name)
        foreach ($ch in [IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace([string]$ch, '') }
        if (-not $name) { $name = 'file' }
        $dest = Join-Path $dir $name
        $k = 1
        while ([System.IO.File]::Exists($dest)) {
          $dest = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($name) + ' (' + $k + ')' + [IO.Path]::GetExtension($name))
          $k++
        }
        $c.ReceiveTimeout = 30000
        $fs = [System.IO.File]::Create($dest)
        try {
          $buf = New-Object byte[] 65536
          $left = $clen
          while ($left -gt 0) {
            $want = [int][math]::Min([long]$buf.Length, $left)
            $r = $ns.Read($buf, 0, $want)
            if ($r -le 0) { break }
            $fs.Write($buf, 0, $r)
            $left -= $r
          }
        } finally { $fs.Close() }
        if ($left -le 0) {
          $code = '200 OK'
          $respBody = [System.Text.Encoding]::UTF8.GetBytes('ok')
          $st['count'] = [int]$st['count'] + 1
          $st['last'] = [IO.Path]::GetFileName($dest)
        } else {
          try { [System.IO.File]::Delete($dest) } catch { }
          $code = '400 Bad Request'
        }
      }
      $hdr = 'HTTP/1.1 ' + $code + "`r`nContent-Type: " + $ctype + "`r`nContent-Length: " + $respBody.Length + "`r`nConnection: close`r`n`r`n"
      $hbytes = [System.Text.Encoding]::ASCII.GetBytes($hdr)
      $ns.Write($hbytes, 0, $hbytes.Length)
      if ($respBody.Length -gt 0) { $ns.Write($respBody, 0, $respBody.Length) }
      $ns.Flush()
    } catch { $st['conn'] = [string]$_.Exception.Message } finally { try { $c.Close() } catch { } }
  }
} catch { $st['err'] = [string]$_.Exception.Message } finally {
  $st['running'] = $false
  if ($l) { try { $l.Stop() } catch { } }
}
'@

function Get-LanIp {
  try {
    foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($n.OperationalStatus -ne 'Up') { continue }
      $ty = [string]$n.NetworkInterfaceType
      if ($ty -eq 'Loopback' -or $ty -eq 'Tunnel') { continue }
      $ip = $n.GetIPProperties()
      if ($ip.GatewayAddresses.Count -eq 0) { continue }
      foreach ($ua in $ip.UnicastAddresses) {
        if ($ua.Address.AddressFamily -eq 'InterNetwork') { return [string]$ua.Address.ToString() }
      }
    }
  } catch { }
  return ''
}

function Get-PhoneDir {
  $d = Join-Path (Get-DownloadsDirX) 'Isle с телефона'
  if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
  return $d
}

function Start-Phone {
  if ($script:phState) { return }
  $ip = Get-LanIp
  if (-not $ip) { $ui.PhoneStatus.Text = 'Нет подключения к Wi-Fi или сети'; return }
  try {
    $token = ([guid]::NewGuid().ToString('N')).Substring(0, 10)
    $port = 8765 + (Get-Random -Minimum 0 -Maximum 80)
    $st = [hashtable]::Synchronized(@{ stop = $false; running = $false; count = 0; last = ''; err = '' })
    $html = ([string]$script:phoneHtml).Replace('@@T@@', $token)
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript([string]$script:phoneServer).AddArgument($port).AddArgument($token).AddArgument((Get-PhoneDir)).AddArgument($html).AddArgument($st)
    $script:phAsync = $ps.BeginInvoke()
    $script:phPs = $ps
    $script:phRs = $rs
    $script:phState = $st
    $script:phCount = 0
    $script:phStarted = $true
    $script:phUrl = 'http://' + $ip + ':' + $port + '/' + $token
    $script:phQrStart = [DateTime]::UtcNow
    $script:phQrJob = Start-Job -ArgumentList $script:phUrl -ScriptBlock {
      param($t)
      $ErrorActionPreference = 'SilentlyContinue'
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      [Convert]::ToBase64String((New-Object Net.WebClient).DownloadData('https://api.qrserver.com/v1/create-qr-code/?size=300x300&margin=8&data=' + [uri]::EscapeDataString($t)))
    }
    $phonePoll.Start()
  } catch { Log ('phone start: ' + $_.Exception.Message); try { if ($st) { $st['stop'] = $true } } catch { }; $script:phState = $null }
  Update-PhonePage
}

function Stop-Phone {
  try { if ($script:phState) { $script:phState['stop'] = $true } } catch { }
  try { if ($script:phPs) { [void]$script:phPs.BeginStop($null, $null) } } catch { }
  $phonePoll.Stop()
  try { if ($script:phQrJob) { Stop-Job $script:phQrJob -ErrorAction SilentlyContinue; Remove-Job $script:phQrJob -Force -ErrorAction SilentlyContinue } } catch { }
  $script:phQrJob = $null
  $script:phState = $null
  if ($script:phPs) { [void]$script:phOld.Add($script:phPs); [void]$script:phOld.Add($script:phRs); $phoneDisp.Stop(); $phoneDisp.Start() }
  $script:phPs = $null
  $script:phRs = $null
  $script:phUrl = ''
  $ui.PhoneQr.Source = $null
  Update-PhonePage
}

function Update-PhonePage {
  try {
    $on = [bool]$script:phState
    $ui.PhoneBtn.Content = if ($on) { 'Выключить приём' } else { 'Включить приём' }
    $ui.PhoneBtn.Background = if ($on) { ToBrush '#26FFFFFF' } else { ToBrush '#9aa6ff' }
    $ui.PhoneBtn.Foreground = if ($on) { [Windows.Media.Brushes]::White } else { [Windows.Media.Brushes]::Black }
    $ui.PhoneQrBox.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    $ui.PhoneHelp.Visibility = if ($on) { 'Collapsed' } else { 'Visible' }
    if ($on) {
      $ui.PhoneStatus.Text = if ($script:phCount -gt 0) { 'Принято файлов: ' + $script:phCount } else { 'Наведи камеру телефона на QR' }
      $ui.PhoneUrl.Text = $script:phUrl
    } else {
      $ui.PhoneStatus.Text = 'Телефон и ПК должны быть в одной Wi-Fi сети'
      $ui.PhoneUrl.Text = ''
    }
  } catch { Log ('phone ui: ' + $_.Exception.Message) }
}

$script:phOld = New-Object System.Collections.ArrayList
$phoneDisp = New-Object System.Windows.Threading.DispatcherTimer
$phoneDisp.Interval = [TimeSpan]::FromSeconds(2)
$phoneDisp.Add_Tick({
  $phoneDisp.Stop()
  foreach ($o in @($script:phOld)) { try { $o.Dispose() } catch { } }
  $script:phOld.Clear()
})

$phonePoll = New-Object System.Windows.Threading.DispatcherTimer
$phonePoll.Interval = [TimeSpan]::FromMilliseconds(700)
$phonePoll.Add_Tick({
  try {
    $st = $script:phState
    if (-not $st) { $phonePoll.Stop(); return }
    $j = $script:phQrJob
    if ($j -and $j.State -ne 'Running' -and $j.State -ne 'NotStarted') {
      $script:phQrJob = $null
      $b64 = Receive-Job $j -ErrorAction SilentlyContinue | Select-Object -Last 1
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      if ($b64) { $ui.PhoneQr.Source = New-Bitmap ([Convert]::FromBase64String([string]$b64)) } else { $ui.PhoneStatus.Text = 'QR не создан (нет интернета). Открой адрес вручную' }
    } elseif ($j -and ([DateTime]::UtcNow - $script:phQrStart).TotalSeconds -gt 15) {
      Stop-Job $j -ErrorAction SilentlyContinue
      Remove-Job $j -Force -ErrorAction SilentlyContinue
      $script:phQrJob = $null
      $ui.PhoneStatus.Text = 'QR не создан (нет интернета). Открой адрес вручную'
    }
    $cnt = [int]$st['count']
    if ($cnt -ne $script:phCount) {
      $script:phCount = $cnt
      Update-PhonePage
      Show-Toast ([char]::ConvertFromUtf32(0x1F4F2)) 'С телефона' ([string]$st['last']) $null 4000 (-1.0) 'ok'
    }
    if ($st['err'] -and -not $st['running'] -and $script:phAsync -and $script:phAsync.IsCompleted) {
      $em = [string]$st['err']
      Log ('phone server: ' + $em)
      Stop-Phone
      $ui.PhoneStatus.Text = 'Ошибка приёма: ' + $em
    }
  } catch { Log ('phone poll: ' + $_.Exception.Message) }
})

$ui.PhoneBtn.Add_Click({ if ($script:phState) { Stop-Phone } else { Start-Phone } })
$ui.PhoneFolder.Add_Click({ try { Start-Process -FilePath (Get-PhoneDir) } catch { Log ('phone folder: ' + $_.Exception.Message) } })

# ---------- экономия памяти: когда остров давно свёрнут, освобождаем память ----------
$script:trimDone = $false
$script:collAt = [DateTime]::UtcNow
function Trim-Memory {
  try {
    [System.GC]::Collect()
    [System.GC]::WaitForPendingFinalizers()
    [System.GC]::Collect()
    [void][WinApi]::EmptyWorkingSet([System.Diagnostics.Process]::GetCurrentProcess().Handle)
  } catch { Log ('trim: ' + $_.Exception.Message) }
}
$trimTimer = New-Object System.Windows.Threading.DispatcherTimer
$trimTimer.Interval = [TimeSpan]::FromSeconds(15)
$trimTimer.Add_Tick({
  if (-not $script:expanded -and -not $script:toast -and -not $script:vrOn -and -not $script:trimDone -and ([DateTime]::UtcNow - $script:collAt).TotalSeconds -gt 30) {
    $script:trimDone = $true
    Trim-Memory
  }
})
$trimTimer.Start()

# ---------- устройство вывода звука ----------
$script:outId = ''
$script:outErr = $false
function Update-OutDev {
  try {
    $role = [Windows.Media.Devices.AudioDeviceRole]0
    $id = [string][Windows.Media.Devices.MediaDevice]::GetDefaultAudioRenderId($role)
    if (-not $id -or $id -eq $script:outId) { return }
    $op = [Windows.Devices.Enumeration.DeviceInformation]::CreateFromIdAsync($id)
    $t = $asTaskGeneric.MakeGenericMethod([Windows.Devices.Enumeration.DeviceInformation]).Invoke($null, @($op))
    if ($t.Wait(1500)) {
      $script:outId = $id
      $ui.OutName.Text = [string]$t.Result.Name
    }
  } catch {
    if (-not $script:outErr) { $script:outErr = $true; Log ('outdev: ' + $_.Exception.Message) }
  }
}
$ui.OutBtn.Add_Click({ try { Start-Process 'ms-settings:sound' } catch { } })

# ---------- окно настроек ----------
$script:setWin = $null
$script:setHost = $null
$script:setScroll = $null
$script:setTitle = $null
$script:setNav = $null
$script:setPage = 'look'
$script:setItems = New-Object System.Collections.ArrayList
$script:setBusy = $false
$script:setUpdText = $null
$script:segOn = ToBrush '#3A3A47'
$script:plOpen = $false

$setXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Isle - настройки" Width="820" Height="620" WindowStartupLocation="CenterScreen" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Text, Segoe UI, Segoe UI Emoji">
  <Window.Resources>
    <Style x:Key="Sw" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="Track" Width="44" Height="26" CornerRadius="13" Background="#3A3A46">
              <Ellipse x:Name="Knob" Width="20" Height="20" Fill="White" HorizontalAlignment="Left" Margin="3,0,0,0"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#34C759"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="Knob" Property="Margin" Value="0,0,3,0"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Act" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#2A2A34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="14,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="9" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Nav" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="12" Background="{TemplateBinding Background}" Padding="12,10" Margin="0,0,0,4">
              <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Dot" TargetType="Button">
      <Setter Property="Foreground" Value="Black"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Ellipse Fill="{TemplateBinding Background}" Stroke="#40FFFFFF" StrokeThickness="1"/>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Opacity" Value="0.8"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Border Margin="14" CornerRadius="24" Background="#141418" BorderBrush="#2A2A33" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="212"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border Background="#0E0E12" CornerRadius="24,0,0,24">
        <DockPanel Margin="14,24,14,16">
          <StackPanel DockPanel.Dock="Top" Margin="10,0,0,20">
            <TextBlock Text="Isle" FontSize="24" FontWeight="Bold" Foreground="White"/>
            <TextBlock Text="Настройки" FontSize="12" Foreground="#8B8B97"/>
          </StackPanel>
          <TextBlock x:Name="SVer" DockPanel.Dock="Bottom" Foreground="#5A5A66" FontSize="11" Margin="10,0,0,0"/>
          <StackPanel x:Name="SNav"/>
        </DockPanel>
      </Border>
      <Grid Grid.Column="1">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid x:Name="SHead" Background="Transparent" Margin="30,22,16,8">
          <TextBlock x:Name="STitle" FontSize="22" FontWeight="SemiBold" Foreground="White" VerticalAlignment="Center"/>
          <Button x:Name="SClose" Style="{StaticResource Act}" Content="&#x2715;" Background="Transparent" Foreground="#8B8B97" Width="34" Height="34" Padding="0" HorizontalAlignment="Right" FontSize="14"/>
        </Grid>
        <ScrollViewer x:Name="SScroll" Grid.Row="1" VerticalScrollBarVisibility="Hidden" Padding="30,6,26,12">
          <StackPanel x:Name="SHost"/>
        </ScrollViewer>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

function Th($a, $b, $c, $d) { New-Object System.Windows.Thickness([double]$a, [double]$b, [double]$c, [double]$d) }

function New-Txt($text, $size, $hex, $weight = 'Normal') {
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = [string]$text
  $t.FontSize = $size
  $t.Foreground = ToBrush $hex
  $t.TextWrapping = 'Wrap'
  $t.FontWeight = [System.Windows.FontWeights]::$weight
  return $t
}

function New-Card($title) {
  $card = New-Object System.Windows.Controls.Border
  $card.Background = ToBrush '#1C1C23'
  $card.CornerRadius = New-Object System.Windows.CornerRadius(16)
  $card.Padding = Th 18 14 18 4
  $card.Margin = Th 0 0 0 14
  $sp = New-Object System.Windows.Controls.StackPanel
  if ($title) {
    $h = New-Txt ([string]$title).ToUpper() 11 '#8B8B97' 'SemiBold'
    $h.Margin = Th 0 0 0 10
    [void]$sp.Children.Add($h)
  }
  $card.Child = $sp
  [void]$script:setHost.Children.Add($card)
  return $sp
}

# строка: заголовок слева, элемент справа; wide - элемент под заголовком
function Add-Row($sp, $title, $desc, $ctl, $wide = $false) {
  $left = New-Object System.Windows.Controls.StackPanel
  [void]$left.Children.Add((New-Txt $title 14 '#F2F2F7' 'Medium'))
  if ($desc) {
    $d = New-Txt $desc 12 '#8B8B97'
    $d.Margin = Th 0 2 0 0
    [void]$left.Children.Add($d)
  }
  if ($wide) {
    $left.Margin = Th 0 0 0 12
    $ctl.Margin = Th 0 10 0 0
    [void]$left.Children.Add($ctl)
    [void]$sp.Children.Add($left)
    return
  }
  $g = New-Object System.Windows.Controls.Grid
  $g.Margin = Th 0 0 0 14
  $c0 = New-Object System.Windows.Controls.ColumnDefinition
  $c1 = New-Object System.Windows.Controls.ColumnDefinition
  $c1.Width = [System.Windows.GridLength]::Auto
  [void]$g.ColumnDefinitions.Add($c0)
  [void]$g.ColumnDefinitions.Add($c1)
  $left.Margin = Th 0 0 18 0
  $left.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($ctl, 1)
  $ctl.VerticalAlignment = 'Center'
  [void]$g.Children.Add($left)
  [void]$g.Children.Add($ctl)
  [void]$sp.Children.Add($g)
}

function New-Toggle($key, $inv = $false, $clear = $false) {
  $c = New-Object System.Windows.Controls.CheckBox
  $c.Style = $script:setWin.FindResource('Sw')
  $c.Tag = @{ kind = 'toggle'; key = $key; inv = $inv; clear = $clear }
  $c.Add_Click($script:onToggle)
  [void]$script:setItems.Add($c)
  return $c
}

function New-Seg($key, $options, $clear = $false) {
  $outer = New-Object System.Windows.Controls.Border
  $outer.Background = ToBrush '#0E0E12'
  $outer.CornerRadius = New-Object System.Windows.CornerRadius(12)
  $outer.Padding = Th 3 3 3 3
  $outer.HorizontalAlignment = 'Left'
  $panel = New-Object System.Windows.Controls.WrapPanel
  foreach ($o in $options) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $script:setWin.FindResource('Act')
    $b.Content = [string]$o[1]
    $b.FontSize = 12
    $b.Padding = Th 12 6 12 6
    $b.Margin = Th 1 1 1 1
    $b.Background = [System.Windows.Media.Brushes]::Transparent
    if ($o.Count -ge 3) { try { $b.FontFamily = New-Object System.Windows.Media.FontFamily(([string]$o[2]) + ', Segoe UI') } catch { } }
    $b.Tag = @{ kind = 'seg'; key = $key; val = [string]$o[0]; clear = $clear }
    $b.Add_Click($script:onSeg)
    [void]$script:setItems.Add($b)
    [void]$panel.Children.Add($b)
  }
  $outer.Child = $panel
  return $outer
}

function New-Slide($key, $min, $max, $suffix) {
  $g = New-Object System.Windows.Controls.StackPanel
  $g.Orientation = 'Horizontal'
  $sl = New-Object System.Windows.Controls.Slider
  $sl.Minimum = $min
  $sl.Maximum = $max
  $sl.Width = 190
  $sl.Height = 22
  $sl.IsMoveToPointEnabled = $true
  $lb = New-Txt '' 12 '#B4B4C0'
  $lb.Width = 52
  $lb.TextAlignment = 'Right'
  $lb.VerticalAlignment = 'Center'
  $sl.Tag = @{ kind = 'slider'; key = $key; label = $lb; suffix = $suffix }
  $sl.Add_ValueChanged($script:onSlider)
  [void]$script:setItems.Add($sl)
  [void]$g.Children.Add($sl)
  [void]$g.Children.Add($lb)
  return $g
}

function New-Expander($panel) {
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $script:setWin.FindResource('Act')
  $b.Background = [System.Windows.Media.Brushes]::Transparent
  $b.Foreground = ToBrush '#B4B4C0'
  $b.Padding = Th 10 4 10 4
  $b.Margin = Th 0 0 8 0
  $b.Content = if ($script:plOpen) { [string][char]0x25B4 } else { [string][char]0x25BE }
  $b.ToolTip = 'Выбрать плашки'
  $b.Tag = @{ panel = $panel }
  $b.Add_Click($script:onChev)
  return $b
}

function New-ActBtn($text, $handler) {
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $script:setWin.FindResource('Act')
  $b.Content = $text
  $b.Add_Click($handler)
  return $b
}

function New-ThemeTiles {
  $wp = New-Object System.Windows.Controls.WrapPanel
  foreach ($k in $themes.Keys) {
    $t = $themes[$k]
    $bgHex = $bgPresets[[string]$t[1]][1]
    $acHex = if ($t[2] -eq 'auto') { '#7C8CFF' } else { [string]$t[2] }
    $prev = New-Object System.Windows.Controls.Border
    $prev.Width = 84
    $prev.Height = 34
    $prev.Background = ToBrush $bgHex
    $prev.BorderBrush = ToBrush '#40FFFFFF'
    $prev.BorderThickness = Th 1 1 1 1
    $prev.CornerRadius = if ($t[5] -eq 'notch') { New-Object System.Windows.CornerRadius(0, 0, 17, 17) } else { New-Object System.Windows.CornerRadius(17) }
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 9; $dot.Height = 9
    $dot.Fill = ToBrush $acHex
    $dot.HorizontalAlignment = 'Left'
    $dot.Margin = Th 14 0 0 0
    $bar = New-Object System.Windows.Shapes.Rectangle
    $bar.Width = 26; $bar.Height = 4
    $bar.RadiusX = 2; $bar.RadiusY = 2
    $bar.Fill = ToBrush $acHex
    $bar.HorizontalAlignment = 'Right'
    $bar.Margin = Th 0 0 14 0
    $g = New-Object System.Windows.Controls.Grid
    [void]$g.Children.Add($dot)
    [void]$g.Children.Add($bar)
    $prev.Child = $g
    $lb = New-Txt ([string]$t[0]) 11.5 '#C9C9D2'
    $lb.TextAlignment = 'Center'
    $lb.Margin = Th 0 6 0 0
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add($prev)
    [void]$sp.Children.Add($lb)
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $script:setWin.FindResource('Act')
    $b.Background = [System.Windows.Media.Brushes]::Transparent
    $b.Padding = Th 6 6 6 6
    $b.Margin = Th 0 0 6 6
    $b.Content = $sp
    $b.Tag = @{ kind = 'theme'; val = [string]$k; prev = $prev }
    $b.Add_Click($script:onTheme)
    [void]$script:setItems.Add($b)
    [void]$wp.Children.Add($b)
  }
  return $wp
}

function New-Swatches {
  $wp = New-Object System.Windows.Controls.WrapPanel
  $b = New-Object System.Windows.Controls.Button
  $b.Style = $script:setWin.FindResource('Act')
  $b.Content = 'Цвет обложки'
  $b.FontSize = 12
  $b.Padding = Th 12 6 12 6
  $b.Margin = Th 0 0 10 0
  $b.Tag = @{ kind = 'seg'; key = 'accent'; val = 'auto'; clear = $true }
  $b.Add_Click($script:onSeg)
  [void]$script:setItems.Add($b)
  [void]$wp.Children.Add($b)
  foreach ($hex in $accents) {
    $d = New-Object System.Windows.Controls.Button
    $d.Style = $script:setWin.FindResource('Dot')
    $d.Width = 28; $d.Height = 28
    $d.Margin = Th 0 0 8 0
    $d.Background = ToBrush $hex
    $d.FontWeight = [System.Windows.FontWeights]::Bold
    $d.Tag = @{ kind = 'acc'; key = 'accent'; val = [string]$hex; clear = $true }
    $d.Add_Click($script:onSeg)
    [void]$script:setItems.Add($d)
    [void]$wp.Children.Add($d)
  }
  return $wp
}

# --- обработчики ---
$script:onToggle = {
  param($s, $e)
  $t = $s.Tag
  if ($t.kind -eq 'auto') { Set-Autostart ([bool]$s.IsChecked); Refresh-Settings; return }
  $v = [bool]$s.IsChecked
  if ($t.inv) { $v = -not $v }
  Set-Opt $t.key $v $t.clear
}
$script:onSeg = {
  param($s, $e)
  $t = $s.Tag
  Set-Opt $t.key $t.val $t.clear
}
$script:onTheme = {
  param($s, $e)
  Apply-Theme ([string]$s.Tag.val)
  Refresh-Settings
}
$script:onSlider = {
  param($s, $e)
  if ($script:setBusy) { return }
  $t = $s.Tag
  $cfg[[string]$t.key] = [int][math]::Round($s.Value)
  $cfg.theme = ''
  $t.label.Text = [string]$cfg[[string]$t.key] + [string]$t.suffix
  Apply-Style
  Render-StyleChoices
  $saveTimer.Stop(); $saveTimer.Start()
  Refresh-Settings
}
$script:onChev = {
  param($s, $e)
  $script:plOpen = -not $script:plOpen
  $s.Tag.panel.Visibility = if ($script:plOpen) { 'Visible' } else { 'Collapsed' }
  $s.Content = if ($script:plOpen) { [string][char]0x25B4 } else { [string][char]0x25BE }
}
$script:onNav = {
  param($s, $e)
  Show-SetPage ([string]$s.Tag)
}
$script:onUrl = {
  param($s, $e)
  $ui.UpdUrl.Text = $s.Text
}

$script:calmKeys = @('wave', 'liquid', 'signals', 'blink', 'attract', 'animtab', 'eyefollow')
# спокойный режим: одним переключателем гасит волны, свечение, моргание и притяжение, потом возвращает как было
function Apply-Calm {
  if ($cfg.calm) {
    $prev = @()
    foreach ($k in $script:calmKeys) {
      $prev += ($k + '=' + $(if ($cfg[$k]) { '1' } else { '0' }))
      $cfg[$k] = $false
    }
    $cfg.calmprev = ($prev -join ';')
    if ($script:sigOn) { Clear-Signal }
  } else {
    foreach ($p in ([string]$cfg.calmprev -split ';')) {
      if ($p -match '^(\w+)=([01])$' -and $script:calmKeys -contains $matches[1]) { $cfg[$matches[1]] = ($matches[2] -eq '1') }
    }
    $cfg.calmprev = ''
  }
  try { UpdateWave } catch { }
}
function Set-Opt($key, $val, $clear) {
  try {
    $cfg[[string]$key] = $val
    if ($clear) { $cfg.theme = '' }
    if ([string]$key -eq 'calm') { Apply-Calm }
    if ([string]$key -eq 'font') { Apply-Font }
    if ([string]$key -eq 'lyrmode') { Apply-LyrMode; ShowTab ([string]$script:tab) }
    Apply-Style
    Render-StyleChoices
    if ([string]$key -eq 'tintmode' -or [string]$key -eq 'accent') { Refresh-Accent; ShowTab ([string]$script:tab) }
    $saveTimer.Stop(); $saveTimer.Start()
    Refresh-Settings
  } catch { Log ('setopt: ' + $_.Exception.Message) }
}

function Refresh-Settings {
  if (-not $script:setWin) { return }
  $script:setBusy = $true
  try {
    foreach ($it in $script:setItems) {
      $t = $it.Tag
      $kind = [string]$t.kind
      if ($kind -eq 'toggle') {
        $v = [bool]$cfg[[string]$t.key]
        if ($t.inv) { $v = -not $v }
        $it.IsChecked = $v
      } elseif ($kind -eq 'auto') {
        $it.IsChecked = [bool](Get-Autostart)
      } elseif ($kind -eq 'seg') {
        $on = ([string]$cfg[[string]$t.key] -eq [string]$t.val)
        $it.Background = if ($on) { $script:segOn } else { [System.Windows.Media.Brushes]::Transparent }
      } elseif ($kind -eq 'acc') {
        $on = ([string]$cfg[[string]$t.key] -eq [string]$t.val)
        $it.Content = if ($on) { [string][char]0x2713 } else { '' }
      } elseif ($kind -eq 'theme') {
        $on = ([string]$cfg.theme -eq [string]$t.val)
        $t.prev.BorderBrush = if ($on) { ToBrush '#FFFFFF' } else { ToBrush '#40FFFFFF' }
        $t.prev.BorderThickness = if ($on) { Th 2 2 2 2 } else { Th 1 1 1 1 }
      } elseif ($kind -eq 'slider') {
        $it.Value = [double]$cfg[[string]$t.key]
        $t.label.Text = [string]$cfg[[string]$t.key] + [string]$t.suffix
      }
    }
    Update-SetPreview
  } catch { Log ('settings refresh: ' + $_.Exception.Message) } finally { $script:setBusy = $false }
}

# --- предпросмотр острова в настройках ---
$script:prev = $null

function New-SetPreview {
  $wrap = New-Object System.Windows.Controls.Border
  $wrap.CornerRadius = New-Object System.Windows.CornerRadius(14)
  $wrap.Height = 200
  $wrap.Margin = Th 0 0 0 14
  $wrap.ClipToBounds = $true
  $wrap.Background = New-Object System.Windows.Media.LinearGradientBrush([System.Windows.Media.ColorConverter]::ConvertFromString('#2A3F5F'), [System.Windows.Media.ColorConverter]::ConvertFromString('#5A3566'), [double]35)
  $g = New-Object System.Windows.Controls.Grid
  $wrap.Child = $g

  $cap = New-Object System.Windows.Controls.Border
  $cap.Width = 176
  $cap.Height = 30
  $cap.HorizontalAlignment = 'Center'
  $cap.VerticalAlignment = 'Top'
  $cap.Margin = Th 0 14 0 0
  $cap.BorderBrush = ToBrush '#33FFFFFF'
  $cap.BorderThickness = Th 1 1 1 1
  $cg = New-Object System.Windows.Controls.Grid
  $eyes = New-Object System.Windows.Controls.StackPanel
  $eyes.Orientation = 'Horizontal'
  $eyes.HorizontalAlignment = 'Left'
  $eyes.VerticalAlignment = 'Center'
  $eyes.Margin = Th 16 0 0 0
  $eyeList = @()
  foreach ($i in 0, 1) {
    $e = New-Object System.Windows.Shapes.Ellipse
    $e.Width = 6
    $e.Height = 8
    $e.Fill = [System.Windows.Media.Brushes]::White
    $e.Margin = Th 0 0 4 0
    [void]$eyes.Children.Add($e)
    $eyeList += $e
  }
  $clock = New-Txt '12:34' 12 '#FFFFFF' 'SemiBold'
  $clock.HorizontalAlignment = 'Center'
  $clock.VerticalAlignment = 'Center'
  [void]$cg.Children.Add($eyes)
  [void]$cg.Children.Add($clock)
  $cap.Child = $cg

  $exp = New-Object System.Windows.Controls.Border
  $exp.Width = 320
  $exp.Height = 100
  $exp.HorizontalAlignment = 'Center'
  $exp.VerticalAlignment = 'Top'
  $exp.Margin = Th 0 62 0 0
  $exp.BorderBrush = ToBrush '#33FFFFFF'
  $exp.BorderThickness = Th 1 1 1 1
  $eg = New-Object System.Windows.Controls.Grid
  $eg.Margin = Th 14 12 14 12
  $c0 = New-Object System.Windows.Controls.ColumnDefinition
  $c0.Width = [System.Windows.GridLength]::Auto
  $c1 = New-Object System.Windows.Controls.ColumnDefinition
  [void]$eg.ColumnDefinitions.Add($c0)
  [void]$eg.ColumnDefinitions.Add($c1)
  $cover = New-Object System.Windows.Controls.Border
  $cover.Width = 52
  $cover.Height = 52
  $cover.CornerRadius = New-Object System.Windows.CornerRadius(10)
  $cover.VerticalAlignment = 'Top'
  $cover.Margin = Th 0 0 12 0
  $txt = New-Object System.Windows.Controls.StackPanel
  [System.Windows.Controls.Grid]::SetColumn($txt, 1)
  $t1 = New-Txt 'Название трека' 13 '#FFFFFF' 'SemiBold'
  $t2 = New-Txt 'Исполнитель' 11.5 '#9A9AA5'
  $t2.Margin = Th 0 2 0 0
  $track = New-Object System.Windows.Controls.Border
  $track.Height = 5
  $track.CornerRadius = New-Object System.Windows.CornerRadius(2.5)
  $track.Background = ToBrush '#33FFFFFF'
  $track.Margin = Th 0 14 0 0
  $fill = New-Object System.Windows.Controls.Border
  $fill.Height = 5
  $fill.Width = 90
  $fill.CornerRadius = New-Object System.Windows.CornerRadius(2.5)
  $fill.HorizontalAlignment = 'Left'
  $track.Child = $fill
  [void]$txt.Children.Add($t1)
  [void]$txt.Children.Add($t2)
  [void]$txt.Children.Add($track)
  [void]$eg.Children.Add($cover)
  [void]$eg.Children.Add($txt)
  $exp.Child = $eg

  [void]$g.Children.Add($exp)
  [void]$g.Children.Add($cap)
  $script:prev = @{ cap = $cap; exp = $exp; eyes = $eyes; fill = $fill; cover = $cover }
  Update-SetPreview
  return $wrap
}

function Update-SetPreview {
  $p = $script:prev
  if (-not $p) { return }
  try {
    $bp = $bgPresets[[string]$cfg.bg]
    if (-not $bp) { $bp = $bgPresets['black'] }
    $col = [System.Windows.Media.ColorConverter]::ConvertFromString($bp[1])
    $a = [byte][math]::Round(255 * [double]$cfg.alpha / 100)
    $bg = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb($a, $col.R, $col.G, $col.B))
    $acc = if ([string]$cfg.accent -eq 'auto' -or -not $cfg.accent) { '#7C8CFF' } else { [string]$cfg.accent }
    $accCol = [System.Windows.Media.ColorConverter]::ConvertFromString($acc)
    $notch = ([string]$cfg.shape -eq 'notch')
    $r = [double]$cfg.radius
    $rc = [math]::Min($r, 15)
    $re = [math]::Min($r, 40)
    $p.cap.Background = $bg
    $p.exp.Background = $bg
    $p.cap.CornerRadius = if ($notch) { New-Object System.Windows.CornerRadius(0, 0, $rc, $rc) } else { New-Object System.Windows.CornerRadius($rc) }
    $p.exp.CornerRadius = if ($notch) { New-Object System.Windows.CornerRadius(0, 0, $re, $re) } else { New-Object System.Windows.CornerRadius($re) }
    $p.cap.Margin = if ($notch) { Th 0 0 0 0 } else { Th 0 14 0 0 }
    $p.exp.Margin = if ($notch) { Th 0 54 0 0 } else { Th 0 62 0 0 }
    $p.fill.Background = New-Object System.Windows.Media.SolidColorBrush($accCol)
    $p.cover.Background = New-Object System.Windows.Media.LinearGradientBrush($accCol, [System.Windows.Media.ColorConverter]::ConvertFromString('#202025'), [double]45)
    $p.eyes.Visibility = if ([string]$cfg.eyes -eq 'none') { 'Collapsed' } else { 'Visible' }
  } catch { Log ('preview: ' + $_.Exception.Message) }
}

function Build-Page($name) {
  $script:prev = $null
  $script:setHost.Children.Clear()
  $script:setItems.Clear()
  $script:setUpdText = $null
  if ($name -eq 'look') {
    $c = New-Card 'Предпросмотр'
    [void]$c.Children.Add((New-SetPreview))
    $c = New-Card 'Тема'
    [void]$c.Children.Add((New-ThemeTiles))
    $c = New-Card 'Цвета'
    Add-Row $c 'Акцент' 'Цвет волны, подсветки и значков' (New-Swatches) $true
    $hexBd = New-Object System.Windows.Controls.Border
    $hexBd.Background = ToBrush '#0E0E12'
    $hexBd.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $hexBd.Width = 120
    $hexTb = New-Object System.Windows.Controls.TextBox
    $hexTb.Background = [System.Windows.Media.Brushes]::Transparent
    $hexTb.BorderThickness = Th 0 0 0 0
    $hexTb.Foreground = [System.Windows.Media.Brushes]::White
    $hexTb.CaretBrush = [System.Windows.Media.Brushes]::White
    $hexTb.FontSize = 13
    $hexTb.MaxLength = 7
    $hexTb.Padding = Th 10 6 10 6
    $hexTb.Text = $(if ([string]$cfg.accent -ne 'auto') { [string]$cfg.accent } else { '' })
    $hexTb.Add_TextChanged({ param($s, $e) $v = $s.Text.Trim(); if ($v -match '^#[0-9A-Fa-f]{6}$') { Set-Opt 'accent' $v $true } })
    $hexBd.Child = $hexTb
    Add-Row $c 'Свой цвет' 'Впиши код вида #FF6B6B' $hexBd
    Add-Row $c 'Цвет вкладок' 'У каждой вкладки свой оттенок, один общий или по времени суток' (New-Seg 'tintmode' @(@('tabs', 'У каждой'), @('single', 'Один цвет'), @('time', 'По времени')) $false) $true
    $bgOpts = @()
    foreach ($k in $bgPresets.Keys) { $bgOpts += , @([string]$k, [string]$bgPresets[$k][0]) }
    Add-Row $c 'Фон острова' '' (New-Seg 'bg' $bgOpts $true) $true
    $c = New-Card 'Форма'
    Add-Row $c 'Стиль' 'Капсула или вырез, как на телефонах' (New-Seg 'shape' @(@('pill', 'Капсула'), @('notch', 'Вырез')) $true)
    Add-Row $c 'Прозрачность' '' (New-Slide 'alpha' 40 100 '%')
    Add-Row $c 'Скругление' '' (New-Slide 'radius' 14 34 ' px')
    $c = New-Card 'Шрифт'
    $fo = @()
    foreach ($fn in @('Segoe UI Variable Text', 'Bahnschrift', 'Calibri', 'Verdana', 'Georgia', 'Consolas', 'Trebuchet MS', 'Comic Sans MS')) {
      if ($fn -ne 'Segoe UI Variable Text' -and -not $installedFonts.Contains($fn)) { continue }
      $fo += , @($fn, $(if ($fn -eq 'Segoe UI Variable Text') { 'Стандарт' } else { $fn }), $fn)
    }
    Add-Row $c 'Шрифт интерфейса' '' (New-Seg 'font' $fo) $true
  } elseif ($name -eq 'player') {
    $c = New-Card 'Плеер'
    Add-Row $c 'Размер обложки' '' (New-Seg 'player' @(@('compact', 'Компакт'), @('normal', 'Обычный'), @('big', 'Крупная'))) $true
    Add-Row $c 'Подсветка' 'Заливка острова цветом обложки' (New-Seg 'tint' @(@('off', 'Нет'), @('soft', 'Мягкая'), @('bright', 'Заливка'))) $true
    Add-Row $c 'Волна' 'Анимация по нижнему краю, пока играет музыка' (New-Toggle 'wave')
    Add-Row $c 'Уведомления' 'Смена трека и события в капсуле' (New-Toggle 'toasts')
    $c = New-Card 'Текст песни'
    Add-Row $c 'Показывать тексты' 'Поиск текста песни по базам' (New-Toggle 'lyrics')
    Add-Row $c 'Где показывать' 'Мини-остров сбоку от плеера или отдельная вкладка' (New-Seg 'lyrmode' @(@('side', 'Сбоку'), @('tab', 'Вкладка'))) $true
    Add-Row $c 'Строка в капсуле' 'Текущая строка под свёрнутым островом' (New-Toggle 'pilllyric')
    Add-Row $c 'Караоке' 'Подсветка слов по ходу строки' (New-Toggle 'karaoke')
  } elseif ($name -eq 'island') {
    $c = New-Card 'Капсула'
    Add-Row $c 'Раскрытие' 'Как открывается панель' (New-Seg 'open' @(@('hover', 'Наведение'), @('click', 'Клик')))
    $eo = @()
    foreach ($k in $eyeNames.Keys) { $eo += , @([string]$k, [string]$eyeNames[$k]) }
    Add-Row $c 'Персонаж' 'Глазки, которые следят за курсором' (New-Seg 'eyes' $eo) $true
    Add-Row $c 'Раскладка клавиатуры' 'RU/EN и Caps Lock в капсуле' (New-Toggle 'lang')
    $plPanel = New-Object System.Windows.Controls.StackPanel
    $plPanel.Margin = Th 16 4 0 0
    $plPanel.Visibility = if ($script:plOpen) { 'Visible' } else { 'Collapsed' }
    $plCtl = New-Object System.Windows.Controls.StackPanel
    $plCtl.Orientation = 'Horizontal'
    [void]$plCtl.Children.Add((New-Expander $plPanel))
    [void]$plCtl.Children.Add((New-Toggle 'plaques'))
    Add-Row $c 'Плашки' 'Стрелка справа: выбрать, какие показывать' $plCtl
    Add-Row $plPanel 'Caps Lock' '' (New-Toggle 'plCaps')
    Add-Row $plPanel 'Громкость' 'Значение и полоска при смене' (New-Toggle 'plVol')
    Add-Row $plPanel 'Звук вкл/выкл' '' (New-Toggle 'plMute')
    Add-Row $plPanel 'Зарядка' 'Подключение и отключение питания' (New-Toggle 'plPower')
    Add-Row $plPanel 'Низкий заряд' 'Предупреждение при 20% и меньше' (New-Toggle 'plLow')
    [void]$c.Children.Add($plPanel)
    Add-Row $c 'Секунды в часах' '' (New-Toggle 'seconds')
    $c = New-Card 'Главная и погода'
    Add-Row $c 'Часы без музыки' 'Когда ничего не играет: время, дата и погода' (New-Toggle 'idlehome')
    $cityBd = New-Object System.Windows.Controls.Border
    $cityBd.Background = ToBrush '#0E0E12'
    $cityBd.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $cityBd.Width = 170
    $cityTb = New-Object System.Windows.Controls.TextBox
    $cityTb.Background = [System.Windows.Media.Brushes]::Transparent
    $cityTb.BorderThickness = Th 0 0 0 0
    $cityTb.Foreground = [System.Windows.Media.Brushes]::White
    $cityTb.CaretBrush = [System.Windows.Media.Brushes]::White
    $cityTb.FontSize = 13
    $cityTb.Padding = Th 10 6 10 6
    $cityTb.Text = [string]$cfg.city
    $cityTb.Add_TextChanged({ param($s, $e) $cfg.city = $s.Text.Trim(); $saveTimer.Stop(); $saveTimer.Start() })
    $cityTb.Add_LostFocus({ try { StartWeather } catch { } })
    $cityBd.Child = $cityTb
    Add-Row $c 'Город для погоды' 'Любой город мира. Проще выбрать на вкладке «Погода»' $cityBd
    $nameBd = New-Object System.Windows.Controls.Border
    $nameBd.Background = ToBrush '#0E0E12'
    $nameBd.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $nameBd.Width = 170
    $nameTb = New-Object System.Windows.Controls.TextBox
    $nameTb.Background = [System.Windows.Media.Brushes]::Transparent
    $nameTb.BorderThickness = Th 0 0 0 0
    $nameTb.Foreground = [System.Windows.Media.Brushes]::White
    $nameTb.CaretBrush = [System.Windows.Media.Brushes]::White
    $nameTb.FontSize = 13
    $nameTb.Padding = Th 10 6 10 6
    $nameTb.Text = [string]$cfg.uname
    $nameTb.Add_TextChanged({ param($s, $e) $cfg.uname = $s.Text.Trim(); $saveTimer.Stop(); $saveTimer.Start() })
    Add-Row $c 'Твоё имя' 'Для приветствия: «Добрый вечер, Имя»' $nameBd
    $c = New-Card 'Анимации'
    Add-Row $c 'Спокойный режим' 'Без волн, свечения, моргания и лишнего движения' (New-Toggle 'calm')
    Add-Row $c 'Глаза следят за курсором' '' (New-Toggle 'eyefollow')
    Add-Row $c 'Притяжение острова' 'Остров слегка тянется к курсору' (New-Toggle 'attract')
    Add-Row $c 'Моргание' '' (New-Toggle 'blink')
    Add-Row $c 'Анимация вкладок' 'Плавное появление при переключении' (New-Toggle 'animtab')
    Add-Row $c 'Жидкий край' 'Контур капсулы слегка «плывёт» при раскрытии' (New-Toggle 'liquid')
    Add-Row $c 'Сигнальная подсветка' 'Свечение и волна: таймер, загрузки, низкий заряд' (New-Toggle 'signals')
    $c = New-Card 'Положение'
    Add-Row $c 'Двигать мышью' 'Выключено: остров закреплён' (New-Toggle 'locked' $true)
    Add-Row $c 'Вернуть на место' 'Сбросить положение: по центру сверху' (New-ActBtn 'По центру' { param($s, $e) $cfg.left = $null; $cfg.top = 6; Place-Window; $saveTimer.Stop(); $saveTimer.Start() })
  } elseif ($name -eq 'keys') {
    $c = New-Card 'Горячие клавиши'
    Add-Row $c 'Включить' 'Управление плеером с клавиатуры' (New-Toggle 'hotkeys')
    Add-Row $c 'Сочетание' '' (New-Seg 'hkmod' @(@('ca', 'Ctrl + Alt'), @('cs', 'Ctrl + Shift')))
    $c = New-Card 'Список'
    $lines = @('Стрелка вправо / влево: следующий / предыдущий трек', 'Стрелка вверх / вниз: громкость', 'P: пауза      M: выключить звук      L: текст песни', 'Пробел: командная строка (калькулятор, таймер, заметки, поиск)')
    foreach ($l in $lines) { $t = New-Txt $l 13 '#C9C9D2'; $t.Margin = Th 0 0 0 10; [void]$c.Children.Add($t) }
  } elseif ($name -eq 'sys') {
    $c = New-Card 'Система'
    $au = New-Object System.Windows.Controls.CheckBox
    $au.Style = $script:setWin.FindResource('Sw')
    $au.Tag = @{ kind = 'auto' }
    $au.Add_Click($script:onToggle)
    [void]$script:setItems.Add($au)
    Add-Row $c 'Запускать с Windows' 'Isle стартует при входе в систему' $au
    Add-Row $c 'Папка с данными' 'Настройки, лог, заметки' (New-ActBtn 'Открыть' { param($s, $e) try { Start-Process explorer.exe $dataDir } catch { } })
    $c = New-Card 'Запись экрана'
    if (-not $script:ffPath) { $script:ffPath = Find-Ffmpeg }
    $ffTxt = if ($script:ffPath) { 'ffmpeg найден: запись идёт прямо из Isle в MP4' } else { 'ffmpeg не найден. Без него запись откроет Win+Shift+R (Windows 11)' }
    Add-Row $c 'Запись в MP4' $ffTxt (New-ActBtn 'Установить ffmpeg' { param($s, $e) try { Start-Process -FilePath 'winget.exe' -ArgumentList 'install --id Gyan.FFmpeg -e --accept-source-agreements --accept-package-agreements' } catch { Log ('winget: ' + $_.Exception.Message); try { Start-Process 'https://www.gyan.dev/ffmpeg/builds/' } catch { } } })
    Add-Row $c 'Папка записей' 'Видео и скриншоты в Isle' (New-ActBtn 'Открыть' { param($s, $e) try { Start-Process explorer.exe (Get-RecDir) } catch { } })
    $c = New-Card 'Диагностика'
    Add-Row $c 'Лог ошибок' 'Пригодится, если что-то не работает' (New-ActBtn 'Открыть' { param($s, $e) try { Start-Process notepad.exe $script:logFile } catch { } })
    $c = New-Card 'Удаление'
    Add-Row $c 'Удалить Isle' 'Убрать остров с этого компьютера полностью' (New-ActBtn 'Удалить' { param($s, $e) Uninstall-Isle })
  } elseif ($name -eq 'upd') {
    $c = New-Card 'Обновление'
    Add-Row $c 'Автообновление' 'Сам скачивает новые версии с GitHub и из папки Загрузки' (New-Toggle 'autoupd')
    Add-Row $c 'Версия' ('Установлена ' + $script:appVersion) (New-ActBtn 'Из файла' { param($s, $e) $ui.UpdFile.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) })
    Add-Row $c 'Обновить сейчас' 'Проверит GitHub, скачает и перезапустит остров' (New-ActBtn 'Обновить' { param($s, $e) $ui.UpdBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) })
    $st = New-Txt ([string]$ui.UpdText.Text) 12 '#B4B4C0'
    $script:setUpdText = $st
    $st.Margin = Th 0 0 0 12
    [void]$c.Children.Add($st)
    $c2 = New-Card 'Адрес'
    $bd = New-Object System.Windows.Controls.Border
    $bd.Background = ToBrush '#0E0E12'
    $bd.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Background = [System.Windows.Media.Brushes]::Transparent
    $tb.BorderThickness = Th 0 0 0 0
    $tb.Foreground = [System.Windows.Media.Brushes]::White
    $tb.CaretBrush = [System.Windows.Media.Brushes]::White
    $tb.FontSize = 12
    $tb.Padding = Th 10 8 10 8
    $tb.Text = [string]$ui.UpdUrl.Text
    $tb.Add_TextChanged($script:onUrl)
    $bd.Child = $tb
    $bd.Margin = Th 0 0 0 12
    [void]$c2.Children.Add($bd)
  }
  Refresh-Settings
}

function Show-SetPage($name) {
  $script:setPage = $name
  foreach ($b in $script:setNav.Children) {
    $b.Background = if ([string]$b.Tag -eq $name) { ToBrush '#26262F' } else { [System.Windows.Media.Brushes]::Transparent }
  }
  $titles = @{ look = 'Внешний вид'; player = 'Плеер и текст'; island = 'Остров'; keys = 'Управление'; sys = 'Система'; upd = 'Обновления' }
  $script:setTitle.Text = [string]$titles[$name]
  Build-Page $name
  try { $script:setScroll.ScrollToTop() } catch { }
}

function Show-Settings {
  try {
    if ($script:setWin) { $script:setWin.Activate(); return }
    $w = [Windows.Markup.XamlReader]::Parse($setXaml)
    foreach ($k in @($window.Resources.Keys)) { try { $w.Resources.Add($k, $window.Resources[$k]) } catch { } }
    $script:setWin = $w
    $script:setHost = $w.FindName('SHost')
    $script:setScroll = $w.FindName('SScroll')
    $script:setTitle = $w.FindName('STitle')
    $script:setNav = $w.FindName('SNav')
    $w.FindName('SVer').Text = 'Версия ' + $script:appVersion
    $w.FindName('SClose').Add_Click({ if ($script:setWin) { $script:setWin.Close() } })
    $w.FindName('SHead').Add_MouseLeftButtonDown({ try { $script:setWin.DragMove() } catch { } })
    $w.Add_Closed({ $script:setWin = $null; $script:setUpdText = $null; $script:setItems.Clear() })
    $pages = @(@('look', 0x1F3A8, 'Внешний вид'), @('player', 0x1F3B5, 'Плеер и текст'), @('island', 0x1F3DD, 'Остров'), @('keys', 0x2328, 'Управление'), @('sys', 0x1F5A5, 'Система'), @('upd', 0x2B06, 'Обновления'))
    foreach ($p in $pages) {
      $b = New-Object System.Windows.Controls.Button
      $b.Style = $w.FindResource('Nav')
      $b.Tag = [string]$p[0]
      $sp = New-Object System.Windows.Controls.StackPanel
      $sp.Orientation = 'Horizontal'
      $ic = New-Object System.Windows.Controls.TextBlock
      $ic.Text = [char]::ConvertFromUtf32([int]$p[1])
      $ic.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI Emoji, Segoe UI Symbol')
      $ic.FontSize = 15
      $ic.Width = 28
      $ic.VerticalAlignment = 'Center'
      $tx = New-Txt ([string]$p[2]) 14 '#F2F2F7' 'Medium'
      $tx.VerticalAlignment = 'Center'
      [void]$sp.Children.Add($ic)
      [void]$sp.Children.Add($tx)
      $b.Content = $sp
      $b.Add_Click($script:onNav)
      [void]$script:setNav.Children.Add($b)
    }
    Show-SetPage 'look'
    $w.Show()
    $w.Activate()
  } catch {
    Log ('settings: ' + $_.Exception.Message + ' @' + $_.InvocationInfo.ScriptLineNumber)
    $script:setWin = $null
  }
}

Apply-Font
Apply-Style
Render-StyleChoices
RefreshClock
ShowTimer
StartWeather
$window.Show()
UpdateMedia
[System.Windows.Threading.Dispatcher]::Run()
