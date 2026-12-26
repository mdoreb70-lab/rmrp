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
$script:appVersion = '0.47.2'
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
<UniformGrid Columns="2" Margin="-3,0,-3,3"><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x1F319;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT10" Text="ЛУНА" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV10" Text="--" FontSize="17" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB10" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Canvas x:Name="WMoonCv" Width="78" Height="78" HorizontalAlignment="Left"><Ellipse Width="78" Height="78" Fill="#232938"/><Canvas x:Name="WMoonDark" Width="78" Height="78" Opacity="0.2"><Ellipse Width="78" Height="78"><Ellipse.Fill><RadialGradientBrush GradientOrigin="0.38,0.34"><GradientStop Color="#F6F7FA" Offset="0"/><GradientStop Color="#CDD2DC" Offset="0.65"/><GradientStop Color="#9CA3B3" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="6" Canvas.Top="22" Width="26" Height="34" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="-10"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="17" Canvas.Top="9" Width="27" Height="22" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="38" Canvas.Top="13" Width="15" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="42" Canvas.Top="26" Width="19" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="15"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="58" Canvas.Top="19" Width="9" Height="9" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="50" Canvas.Top="40" Width="12" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="-20"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="21" Canvas.Top="48" Width="17" Height="12" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="10" Canvas.Top="46" Width="9" Height="9" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="29" Canvas.Top="64" Width="6" Height="6" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="21" Canvas.Top="33" Width="6" Height="6" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="11" Canvas.Top="35" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="26" Canvas.Top="6" Width="5" Height="5" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="44" Canvas.Top="50" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="33" Canvas.Top="41" Width="3" Height="3" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="54" Canvas.Top="53" Width="3" Height="3" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="15" Canvas.Top="56" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="12" Canvas.Top="25" Width="3.5" Height="3.5" Fill="#F5F7FA"/><Ellipse Canvas.Left="28" Canvas.Top="62" Width="12" Height="12"><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#99FFFFFF" Offset="0"/><GradientStop Color="#00FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Canvas.Clip><EllipseGeometry Center="39,39" RadiusX="39" RadiusY="39"/></Canvas.Clip></Canvas><Canvas x:Name="WMoonLitCv" Width="78" Height="78"><Ellipse Width="78" Height="78"><Ellipse.Fill><RadialGradientBrush GradientOrigin="0.38,0.34"><GradientStop Color="#F6F7FA" Offset="0"/><GradientStop Color="#CDD2DC" Offset="0.65"/><GradientStop Color="#9CA3B3" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="6" Canvas.Top="22" Width="26" Height="34" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="-10"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="17" Canvas.Top="9" Width="27" Height="22" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="38" Canvas.Top="13" Width="15" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="42" Canvas.Top="26" Width="19" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="15"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="58" Canvas.Top="19" Width="9" Height="9" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="50" Canvas.Top="40" Width="12" Height="15" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="-20"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="21" Canvas.Top="48" Width="17" Height="12" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="10" Canvas.Top="46" Width="9" Height="9" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform Angle="0"/></Ellipse.RenderTransform><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#9A646C7D" Offset="0"/><GradientStop Color="#00646C7D" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse><Ellipse Canvas.Left="29" Canvas.Top="64" Width="6" Height="6" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="21" Canvas.Top="33" Width="6" Height="6" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="11" Canvas.Top="35" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="26" Canvas.Top="6" Width="5" Height="5" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="44" Canvas.Top="50" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="33" Canvas.Top="41" Width="3" Height="3" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="54" Canvas.Top="53" Width="3" Height="3" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="15" Canvas.Top="56" Width="4" Height="4" Fill="#26000000" Stroke="#40FFFFFF" StrokeThickness="0.6"/><Ellipse Canvas.Left="12" Canvas.Top="25" Width="3.5" Height="3.5" Fill="#F5F7FA"/><Ellipse Canvas.Left="28" Canvas.Top="62" Width="12" Height="12"><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#99FFFFFF" Offset="0"/><GradientStop Color="#00FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse></Canvas><Ellipse Width="78" Height="78"><Ellipse.Fill><RadialGradientBrush><GradientStop Color="#00000000" Offset="0.72"/><GradientStop Color="#70000000" Offset="1"/></RadialGradientBrush></Ellipse.Fill></Ellipse></Canvas></Grid><TextBlock Grid.Row="3" x:Name="WcS10" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border><Border Background="#26FFFFFF" BorderBrush="#16FFFFFF" BorderThickness="1" CornerRadius="18" Margin="3" Padding="12,10,12,10" Height="158"><Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions><StackPanel Orientation="Horizontal"><TextBlock Text="&#x2601;" FontFamily="Segoe UI Emoji" FontSize="11" Margin="0,0,5,0" VerticalAlignment="Center" Foreground="#9a9aa4"/><TextBlock x:Name="WcT11" Text="ОБЛАЧНОСТЬ" FontSize="10" FontWeight="SemiBold" Foreground="#9a9aa4" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Row="1"><TextBlock x:Name="WcV11" Text="--" FontSize="34" Foreground="White" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/><TextBlock x:Name="WcB11" FontSize="13.5" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/></StackPanel><Grid Grid.Row="2" VerticalAlignment="Center"><Grid Height="8" Margin="0,4,0,0"><Grid.ColumnDefinitions><ColumnDefinition x:Name="WtBa11" Width="0.5*"/><ColumnDefinition x:Name="WtBb11" Width="0.5*"/></Grid.ColumnDefinitions><Border Grid.ColumnSpan="2" Height="6" CornerRadius="3" Background="#26FFFFFF"/><Border x:Name="WtBf11" Height="6" CornerRadius="3" Background="#9aa6ff"/></Grid></Grid><TextBlock Grid.Row="3" x:Name="WcS11" FontSize="11.5" Foreground="#D6D6E0" TextWrapping="Wrap" VerticalAlignment="Bottom"/></Grid></Border></UniformGrid>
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
              <Button x:Name="PomoBtn" Style="{StaticResource B}" Content="Фокус" FontSize="12" Padding="16,4" Background="#14FFFFFF" Foreground="#C4C4CE" HorizontalAlignment="Center" Margin="0,8,0,0" ToolTip="25 минут работы, 5 отдыха, каждый 4-й отдых 15 минут"/>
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
                  <TextBlock x:Name="SwHint" Text="Круги появятся здесь" Foreground="#5A5A66" FontSize="11" HorizontalAlignment="Center" VerticalAlignment="Center"/>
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
                  <TextBlock x:Name="AlEmpty" Grid.Row="1" Text="Будильников нет" Foreground="#5A5A66" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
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
              <TextBlock x:Name="ClipIcon" FontSize="30" Foreground="#3a3a44" HorizontalAlignment="Center"/>
              <TextBlock Text="Скопируй текст - он появится здесь" Foreground="#6f6f78" FontSize="12" Margin="0,8,0,0"/>
            </StackPanel>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled">
              <StackPanel x:Name="ClipList"/>
            </ScrollViewer>
          </Grid>

          <!-- текст песни -->
          <Grid x:Name="LyrView" Grid.Row="1" Visibility="Collapsed">
            <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Width="440" Margin="0,0,0,10">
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
                    <TextBlock x:Name="ShelfIcon" FontSize="30" Foreground="#3a3a44" HorizontalAlignment="Center"/>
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
            <Border Background="#141417" CornerRadius="13" Padding="3" HorizontalAlignment="Left" Margin="0,0,0,8">
              <StackPanel Orientation="Horizontal">
                <Button x:Name="TlPerf" Style="{StaticResource B}" Content="Нагрузка" FontSize="11" Padding="9,3" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TlRec" Style="{StaticResource B}" Content="Диктофон" FontSize="11" Padding="9,3" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TlPhone" Style="{StaticResource B}" Content="С телефона" FontSize="11" Padding="9,3" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TlTxt" Style="{StaticResource B}" Content="Текст" FontSize="11" Padding="9,3" Margin="0,0,2,0" Background="Transparent"/>
                <Button x:Name="TlRem" Style="{StaticResource B}" Content="Напоминания" FontSize="11" Padding="9,3" Background="Transparent"/>
              </StackPanel>
            </Border>
            <UniformGrid x:Name="PerfPage" Grid.Row="1" Columns="3" Rows="2"/>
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
function Fx-IcSun($ic, [double]$cx, [double]$cy, [double]$r) {
  $gl = New-Object System.Windows.Shapes.Ellipse
  $gl.Width = $r * 4
  $gl.Height = $r * 4
  $gl.Fill = Fx-Radial '#88FFC857' '#00FFC857'
  $gl.IsHitTestVisible = $false
  $gt = New-Object System.Windows.Media.TranslateTransform(($cx - 2 * $r), ($cy - 2 * $r))
  $gl.RenderTransform = $gt
  Fx-Add $ic $gl $gt @{ k = 'tw'; b = 0.85; a = 0.15; f = 1.6; ph = 0.0 }
  $rc = New-Object System.Windows.Controls.Canvas
  $rc.Width = 96
  $rc.Height = 84
  $rc.IsHitTestVisible = $false
  for ($i = 0; $i -lt 8; $i++) {
    $ag = $i * 45.0
    $rad = $ag * [math]::PI / 180.0
    $dd = $r * 1.38
    $rw = [math]::Max(2.4, $r * 0.2)
    $rh = $r * 0.46
    $ry = New-Object System.Windows.Controls.Border
    $ry.Width = $rw
    $ry.Height = $rh
    $ry.CornerRadius = New-Object System.Windows.CornerRadius($rw / 2)
    $ry.Background = Fx-Solid '#FFD66B'
    $ry.RenderTransform = New-Object System.Windows.Media.RotateTransform($ag, ($rw / 2), ($rh / 2))
    [System.Windows.Controls.Canvas]::SetLeft($ry, $cx + $dd * [math]::Sin($rad) - $rw / 2)
    [System.Windows.Controls.Canvas]::SetTop($ry, $cy - $dd * [math]::Cos($rad) - $rh / 2)
    [void]$rc.Children.Add($ry)
  }
  $rt = New-Object System.Windows.Media.RotateTransform(0, $cx, $cy)
  $rc.RenderTransform = $rt
  Fx-Add $ic $rc $rt @{ k = 'rot'; x = 0.0; vx = 9.0 }
  $dk = New-Object System.Windows.Shapes.Ellipse
  $dk.Width = $r * 2
  $dk.Height = $r * 2
  $dk.Fill = Fx-Radial '#FFF7C9' '#FFB63D'
  $dk.IsHitTestVisible = $false
  $dt2 = New-Object System.Windows.Media.TranslateTransform(($cx - $r), ($cy - $r))
  $dk.RenderTransform = $dt2
  [void]$ic.Children.Add($dk)
}
function Fx-IcMoon($ic, [double]$ox, [double]$oy) {
  $x = '<Path ' + $script:fxNs + ' Fill="#E9EDFF" IsHitTestVisible="False"><Path.Data><CombinedGeometry GeometryCombineMode="Exclude"><CombinedGeometry.Geometry1><EllipseGeometry Center="35,35" RadiusX="20" RadiusY="20"/></CombinedGeometry.Geometry1><CombinedGeometry.Geometry2><EllipseGeometry Center="44,28" RadiusX="17" RadiusY="17"/></CombinedGeometry.Geometry2></CombinedGeometry></Path.Data></Path>'
  $m = Fx-Parse $x
  $mt = New-Object System.Windows.Media.TranslateTransform($ox, $oy)
  $m.RenderTransform = $mt
  Fx-Add $ic $m $mt @{ k = 'bob'; y = $oy; a = 1.6; f = 1.2; ph = 0.0 }
  $mt.X = $ox
  $pos = @(@(70, 14, 2.6), @(78, 34, 1.9), @(60, 6, 1.7))
  $n = 0
  foreach ($q in $pos) {
    Fx-Dot $ic ([double]$q[2]) '#FFFFFF' @{ k = 'tw'; x = [double]$q[0]; y = [double]$q[1]; b = 0.6; a = 0.4; f = (1.8 + $n * 0.7); ph = ($n * 1.9) }
    $n++
  }
}
function Fx-IcCloud($ic, [string]$c1, [string]$c2, [double]$sc, [double]$px, [double]$py, [double]$ph) {
  $cl = Fx-Cloud $c1 $c2 $sc
  $cl.tr.X = $px
  $cl.tr.Y = $py
  Fx-Add $ic $cl.el $cl.tr @{ k = 'bob'; y = $py; a = 1.8; f = 1.15; ph = $ph }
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
  $lc1 = '#FFFFFF'
  $lc2 = '#C3CEE3'
  if ($kind -eq 'clear') {
    if ($day) { Fx-IcSun $ic 48 42 17 } else { Fx-IcMoon $ic 14 8 }
  } elseif ($kind -eq 'part') {
    if ($day) { Fx-IcSun $ic 36 30 13 } else { Fx-IcMoon $ic 4 (-2) }
    Fx-IcCloud $ic $lc1 $lc2 0.95 14 24 0.0
  } elseif ($kind -eq 'cloud') {
    Fx-IcCloud $ic '#B2BCCD' '#7C879B' 0.8 28 8 1.5
    Fx-IcCloud $ic '#E7EBF3' '#A9B4C8' 1.0 6 24 0.0
  } elseif ($kind -eq 'fog') {
    Fx-IcCloud $ic '#E3E8F1' '#AAB5C8' 0.95 10 6 0.0
    $fw = @(52, 44, 36)
    for ($i = 0; $i -lt 3; $i++) {
      $fb = New-Object System.Windows.Controls.Border
      $fb.Width = $fw[$i]
      $fb.Height = 4
      $fb.CornerRadius = New-Object System.Windows.CornerRadius(2)
      $fb.Background = Fx-Solid '#AAD5DCE8'
      $ft = New-Object System.Windows.Media.TranslateTransform((22 + $i * 6), (54 + $i * 9))
      $fb.RenderTransform = $ft
      Fx-Add $ic $fb $ft @{ k = 'bobx'; x = (22.0 + $i * 6); a = 4.0; f = 0.9; ph = ($i * 1.3) }
    }
  } elseif ($kind -eq 'rain' -or $kind -eq 'storm') {
    if ($kind -eq 'storm') { Fx-IcCloud $ic '#8E9AB0' '#525C72' 0.98 8 2 0.0 } else { Fx-IcCloud $ic '#B7C2D6' '#6F7C93' 0.98 8 6 0.0 }
    $dx = if ($kind -eq 'storm') { @(24, 66) } else { @(22, 36, 50, 64) }
    foreach ($q in $dx) {
      $vy = Fx-R 46 64
      Fx-Streak $ic 2.4 8 (-10) '#7CB8FF' @{ k = 'fall'; x = [double]$q; y = (Fx-R 48 78); vx = 8.0; vy = $vy; w = 0.0; ox = [double]$q; h = 80.0; oy = 48.0 }
    }
    if ($kind -eq 'storm') {
      $bx = '<Path ' + $script:fxNs + ' Fill="#FFD43B" IsHitTestVisible="False" Data="M 0,0 L -9,16 L -1,16 L -6,30 L 9,10 L 1,10 L 7,0 Z"/>'
      $bl = Fx-Parse $bx
      $bt = New-Object System.Windows.Media.TranslateTransform(47, 40)
      $bl.RenderTransform = $bt
      Fx-Add $ic $bl $bt @{ k = 'flick'; f = 7.0; ph = 0.0 }
    }
  } elseif ($kind -eq 'snow') {
    Fx-IcCloud $ic '#F2F6FC' '#BCC9E0' 0.98 8 6 0.0
    $dx = @(22, 36, 50, 64)
    $n = 0
    foreach ($q in $dx) {
      Fx-Dot $ic 3.6 '#FFFFFF' @{ k = 'fall'; x = [double]$q; y = (Fx-R 48 78); vx = 0.0; vy = (Fx-R 14 22); a = 3.0; f = (1.4 + $n * 0.3); ph = ($n * 1.7); w = 0.0; ox = [double]$q; h = 80.0; oy = 48.0 }
      $n++
    }
  }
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
      $hi = WeatherInfo $hr.code $hr.day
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
      $t2 = New-Object System.Windows.Controls.TextBlock
      $t2.Text = [string]$hi[0]
      $t2.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI Emoji')
      $t2.FontSize = 18
      $t2.Foreground = Get-WxColor $hr.code $hr.day
      $t2.HorizontalAlignment = 'Center'
      $t2.Margin = New-Object System.Windows.Thickness(0, 3, 0, 2)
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
    $c1 = New-Object System.Windows.Controls.TextBlock
    $c1.Text = [string](WeatherInfo $x.code $true)[0]
    $c1.FontFamily = New-Object System.Windows.Media.FontFamily('Segoe UI Emoji')
    $c1.FontSize = 14
    $c1.Foreground = Get-WxColor $x.code $true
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
  $ui.PomoBtn.Content = if ($script:pomo) { 'Фокус: вкл' } else { 'Фокус' }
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
    $at.Text = '+  Город'
    $at.FontSize = 12.5
    $at.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#9A9AA5')
    $at.HorizontalAlignment = 'Center'
    $at.VerticalAlignment = 'Center'
    $add.Child = $at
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
$ui.ClipIcon.FontFamily = $script:fluentFont
$ui.ClipIcon.Text = [char]::ConvertFromUtf32(0xE77F)
$ui.ShelfIcon.FontFamily = $script:fluentFont
$ui.ShelfIcon.Text = [char]::ConvertFromUtf32(0xE838)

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
    $key = 'img'
  } else {
    $ui.ToastIcon.Text = [string]$icon
    $ui.ToastIcon.Foreground = [Windows.Media.Brushes]::White
    $ui.ToastIcon.Visibility = 'Visible'
    $ui.ToastCover.Visibility = 'Collapsed'
    $key = [string]$icon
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
  $ui.LyrCur.Text = [string]$cur
  $ui.LyrCur.Foreground = if ($dim) { ToBrush '#8b8b93' } else { [Windows.Media.Brushes]::White }
  $ui.LyrCur.FontSize = if ($dim) { 15 } elseif (([string]$cur).Length -gt 46) { 17 } else { 21 }
}

function Show-LyrOffset { $ui.LyrOffText.Text = ('{0:+0.00;-0.00;0.00}' -f $script:lyrOff) + ' c' }

function Set-LyrView {
  $L = $script:lyr
  $ui.LyrPlainBox.Visibility = if ($L.state -eq 'plain') { 'Visible' } else { 'Collapsed' }
  if ($L.state -eq 'plain') { $ui.LyrPlain.Text = [string]$L.plain; Set-SideText '' '' 'Текст без синхронизации' '' '' $true; return }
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
$script:toolPage = 'Perf'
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
$script:toolGlyph = @{ Perf = 0xE9D9; Rec = 0xE720; Phone = 0xE8EA; Txt = 0xE8D2; Rem = 0xEA8F }
$script:toolTitle = @{ Perf = 'Нагрузка'; Rec = 'Диктофон'; Phone = 'С телефона'; Txt = 'Текст'; Rem = 'Напоминания' }
function Show-ToolPage($p) {
  if ($p) { $script:toolPage = [string]$p }
  foreach ($k in $script:toolPages.Keys) {
    $sel = ($k -eq $script:toolPage)
    $script:toolPages[$k].Visibility = if ($sel) { 'Visible' } else { 'Collapsed' }
    $btn = $script:toolBtns[$k]
    $btn.Background = if ($sel) { ToBrush '#33FFFFFF' } else { [Windows.Media.Brushes]::Transparent }
    $row = New-Object System.Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $ic = New-Object System.Windows.Controls.TextBlock
    $ic.FontFamily = $script:fluentFont
    $ic.FontSize = 14
    $ic.Text = [char]::ConvertFromUtf32([int]$script:toolGlyph[$k])
    $ic.VerticalAlignment = 'Center'
    $ic.Foreground = if ($sel) { [Windows.Media.Brushes]::White } else { ToBrush '#8b8b93' }
    [void]$row.Children.Add($ic)
    if ($sel) {
      $lb = New-Object System.Windows.Controls.TextBlock
      $lb.Text = [string]$script:toolTitle[$k]
      $lb.FontSize = 11.5
      $lb.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
      $lb.VerticalAlignment = 'Center'
      $lb.Foreground = [Windows.Media.Brushes]::White
      [void]$row.Children.Add($lb)
    }
    $btn.Content = $row
    $btn.ToolTip = [string]$script:toolTitle[$k]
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
