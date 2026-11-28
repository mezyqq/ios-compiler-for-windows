# ipab-gui — окно для ipab: открыть проект, собрать, релиз, watch, info, переподпись.
# Сам ничего не собирает: запускает ipab.ps1 и показывает его вывод.
#
#   ipab-gui [папка проекта]
#
# Для проверки без рук: -Shot out.png [-Run] [-Dialog new|sign] — отрисовать окно в PNG и выйти.

param([string]$Project = '', [string]$Shot = '', [switch]$Run, [string]$Dialog = '')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

$IPAB_PS = Join-Path $PSScriptRoot 'ipab.ps1'
$CONF_DIR = Join-Path $env:APPDATA 'ipab'
$CONF_FILE = Join-Path $CONF_DIR 'gui.json'

Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace IpabGui {
	public class RecentItem {
		public string Name { get; set; }
		public string Path { get; set; }
		public string Key { get; set; }
		public override string ToString() { return Name; }
	}

	// процесс с выводом в очередь; очередь разбирает таймер в UI-потоке
	public class Runner {
		public ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
		public Process Proc;
		public int Code = -1;
		public bool Killed;
		public bool Stdin;
		volatile bool done;
		public bool Done { get { return done; } }

		public void Start(string exe, string args, string cwd) {
			var psi = new ProcessStartInfo(exe, args);
			psi.UseShellExecute = false;
			psi.RedirectStandardOutput = true;
			psi.RedirectStandardError = true;
			psi.CreateNoWindow = true;
			psi.RedirectStandardInput = Stdin;
			psi.EnvironmentVariables["NO_COLOR"] = "1";
			psi.StandardOutputEncoding = Encoding.UTF8;
			psi.StandardErrorEncoding = Encoding.UTF8;
			if (!String.IsNullOrEmpty(cwd)) psi.WorkingDirectory = cwd;
			Proc = new Process();
			Proc.StartInfo = psi;
			Proc.OutputDataReceived += (s, e) => { if (e.Data != null) Lines.Enqueue(e.Data); };
			Proc.ErrorDataReceived += (s, e) => { if (e.Data != null) Lines.Enqueue(e.Data); };
			Proc.Start();
			Proc.BeginOutputReadLine();
			Proc.BeginErrorReadLine();
			var t = new Thread(() => { Proc.WaitForExit(); Code = Proc.ExitCode; done = true; });
			t.IsBackground = true;
			t.Start();
		}

		// строка в stdin процесса (UTF-8 без BOM)
		public void Send(string s) {
			try {
				if (Proc == null || Proc.HasExited || !Stdin) return;
				var b = new UTF8Encoding(false).GetBytes((s ?? "") + "\n");
				Proc.StandardInput.BaseStream.Write(b, 0, b.Length);
				Proc.StandardInput.BaseStream.Flush();
			} catch { }
		}

		public void Kill() {
			Killed = true;
			try {
				if (Proc == null || Proc.HasExited) return;
				var k = new ProcessStartInfo("taskkill.exe", "/T /F /PID " + Proc.Id);
				k.CreateNoWindow = true;
				k.UseShellExecute = false;
				Process.Start(k).WaitForExit(5000);
			} catch { }
		}
	}

	public static class Native {
		[DllImport("dwmapi.dll")]
		public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

		public static void DarkTitle(IntPtr hwnd) {
			int on = 1;
			if (DwmSetWindowAttribute(hwnd, 20, ref on, 4) != 0) DwmSetWindowAttribute(hwnd, 19, ref on, 4);
			int color = 0x00100E0E; // COLORREF 0x00BBGGRR, Windows 11
			DwmSetWindowAttribute(hwnd, 35, ref color, 4);
		}
	}
}
'@

# ---------------------------------------------------------------- стили (общие для всех окон)
$STYLES = @'
<SolidColorBrush x:Key="Bg" Color="#0E0E10"/>
<SolidColorBrush x:Key="Panel" Color="#161618"/>
<SolidColorBrush x:Key="Panel2" Color="#1F1F23"/>
<SolidColorBrush x:Key="Field" Color="#0A0A0B"/>
<SolidColorBrush x:Key="Line" Color="#2A2A30"/>
<SolidColorBrush x:Key="Fg" Color="#ECECEE"/>
<SolidColorBrush x:Key="Dim" Color="#8D8D96"/>
<SolidColorBrush x:Key="Dim2" Color="#5C5C66"/>
<SolidColorBrush x:Key="Acc" Color="#FF7A1A"/>
<SolidColorBrush x:Key="AccHi" Color="#FF9645"/>
<SolidColorBrush x:Key="AccLo" Color="#2E1C0F"/>
<SolidColorBrush x:Key="Red" Color="#FF6464"/>

<Style TargetType="TextBlock">
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
</Style>

<Style x:Key="Btn" TargetType="Button">
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="Background" Value="{StaticResource Panel2}"/>
	<Setter Property="BorderBrush" Value="{StaticResource Line}"/>
	<Setter Property="Padding" Value="14,7"/>
	<Setter Property="FontSize" Value="13"/>
	<Setter Property="Cursor" Value="Hand"/>
	<Setter Property="FocusVisualStyle" Value="{x:Null}"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="Button">
				<Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
						BorderThickness="1" CornerRadius="7" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True">
					<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
				</Border>
				<ControlTemplate.Triggers>
					<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Acc}"/></Trigger>
					<Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Acc}"/></Trigger>
					<Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.75"/></Trigger>
					<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
				</ControlTemplate.Triggers>
			</ControlTemplate>
		</Setter.Value>
	</Setter>
</Style>

<Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource Btn}">
	<Setter Property="Background" Value="{StaticResource Acc}"/>
	<Setter Property="BorderBrush" Value="{StaticResource Acc}"/>
	<Setter Property="Foreground" Value="#140A02"/>
	<Setter Property="FontWeight" Value="SemiBold"/>
	<Style.Triggers>
		<Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{StaticResource AccHi}"/></Trigger>
	</Style.Triggers>
</Style>

<Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource Btn}">
	<Setter Property="Background" Value="Transparent"/>
	<Setter Property="BorderBrush" Value="Transparent"/>
	<Setter Property="Foreground" Value="{StaticResource Dim}"/>
	<Setter Property="Padding" Value="8,5"/>
	<Style.Triggers>
		<Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{StaticResource Acc}"/></Trigger>
	</Style.Triggers>
</Style>

<Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource Btn}">
	<Setter Property="Foreground" Value="{StaticResource Red}"/>
	<Setter Property="Padding" Value="12,5"/>
</Style>

<Style x:Key="Chip" TargetType="ToggleButton">
	<Setter Property="Foreground" Value="{StaticResource Dim}"/>
	<Setter Property="Cursor" Value="Hand"/>
	<Setter Property="FontSize" Value="12"/>
	<Setter Property="Margin" Value="0,0,6,6"/>
	<Setter Property="FocusVisualStyle" Value="{x:Null}"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="ToggleButton">
				<Border x:Name="b" Background="{StaticResource Panel2}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="12" Padding="10,4">
					<ContentPresenter/>
				</Border>
				<ControlTemplate.Triggers>
					<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Dim2}"/></Trigger>
					<Trigger Property="IsChecked" Value="True">
						<Setter TargetName="b" Property="Background" Value="{StaticResource AccLo}"/>
						<Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Acc}"/>
						<Setter Property="Foreground" Value="{StaticResource Acc}"/>
					</Trigger>
					<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
				</ControlTemplate.Triggers>
			</ControlTemplate>
		</Setter.Value>
	</Setter>
</Style>

<Style x:Key="Card" TargetType="RadioButton">
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="Cursor" Value="Hand"/>
	<Setter Property="Margin" Value="0,0,0,6"/>
	<Setter Property="FocusVisualStyle" Value="{x:Null}"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="RadioButton">
				<Border x:Name="b" Background="{StaticResource Panel2}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="8" Padding="12,8">
					<ContentPresenter/>
				</Border>
				<ControlTemplate.Triggers>
					<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Dim2}"/></Trigger>
					<Trigger Property="IsChecked" Value="True">
						<Setter TargetName="b" Property="Background" Value="{StaticResource AccLo}"/>
						<Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Acc}"/>
					</Trigger>
				</ControlTemplate.Triggers>
			</ControlTemplate>
		</Setter.Value>
	</Setter>
</Style>

<Style TargetType="TextBox">
	<Setter Property="Background" Value="{StaticResource Field}"/>
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="BorderBrush" Value="{StaticResource Line}"/>
	<Setter Property="CaretBrush" Value="{StaticResource Acc}"/>
	<Setter Property="SelectionBrush" Value="{StaticResource Acc}"/>
	<Setter Property="FontSize" Value="13"/>
	<Setter Property="Padding" Value="8,6"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="TextBox">
				<Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="7">
					<ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
				</Border>
				<ControlTemplate.Triggers>
					<Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Acc}"/></Trigger>
				</ControlTemplate.Triggers>
			</ControlTemplate>
		</Setter.Value>
	</Setter>
</Style>

<Style TargetType="ToolTip">
	<Setter Property="Background" Value="{StaticResource Panel2}"/>
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="BorderBrush" Value="{StaticResource Line}"/>
	<Setter Property="Padding" Value="8,5"/>
</Style>

<Style TargetType="ScrollBar">
	<Setter Property="Width" Value="10"/>
	<Setter Property="MinWidth" Value="10"/>
	<Setter Property="Background" Value="Transparent"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="ScrollBar">
				<Grid Background="Transparent">
					<Track x:Name="PART_Track" IsDirectionReversed="True">
						<Track.Thumb>
							<Thumb>
								<Thumb.Template>
									<ControlTemplate TargetType="Thumb">
										<Border x:Name="t" CornerRadius="4" Background="#34343B" Margin="2"/>
										<ControlTemplate.Triggers>
											<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="t" Property="Background" Value="#FF7A1A"/></Trigger>
											<Trigger Property="IsDragging" Value="True"><Setter TargetName="t" Property="Background" Value="#FF7A1A"/></Trigger>
										</ControlTemplate.Triggers>
									</ControlTemplate>
								</Thumb.Template>
							</Thumb>
						</Track.Thumb>
					</Track>
				</Grid>
			</ControlTemplate>
		</Setter.Value>
	</Setter>
	<Style.Triggers>
		<Trigger Property="Orientation" Value="Horizontal">
			<Setter Property="Width" Value="Auto"/>
			<Setter Property="MinWidth" Value="0"/>
			<Setter Property="Height" Value="10"/>
			<Setter Property="Template">
				<Setter.Value>
					<ControlTemplate TargetType="ScrollBar">
						<Grid Background="Transparent">
							<Track x:Name="PART_Track">
								<Track.Thumb>
									<Thumb>
										<Thumb.Template>
											<ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="#34343B" Margin="2"/></ControlTemplate>
										</Thumb.Template>
									</Thumb>
								</Track.Thumb>
							</Track>
						</Grid>
					</ControlTemplate>
				</Setter.Value>
			</Setter>
		</Trigger>
	</Style.Triggers>
</Style>

<Style x:Key="Caption" TargetType="TextBlock">
	<Setter Property="Foreground" Value="{StaticResource Dim2}"/>
	<Setter Property="FontSize" Value="11"/>
	<Setter Property="FontWeight" Value="SemiBold"/>
	<Setter Property="Margin" Value="0,0,0,8"/>
</Style>
<Style x:Key="Key" TargetType="TextBlock">
	<Setter Property="Foreground" Value="{StaticResource Dim}"/>
	<Setter Property="FontSize" Value="12"/>
	<Setter Property="Margin" Value="0,2,12,2"/>
</Style>
<Style x:Key="Val" TargetType="TextBlock">
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="FontSize" Value="12"/>
	<Setter Property="Margin" Value="0,2,0,2"/>
	<Setter Property="TextTrimming" Value="CharacterEllipsis"/>
</Style>
'@

$NS = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

# ---------------------------------------------------------------- главное окно
$MAIN = @"
<Window $NS Title="ipab" Width="1120" Height="720" MinWidth="880" MinHeight="560"
		Background="#0E0E10" FontFamily="Segoe UI" FontSize="13" AllowDrop="True"
		WindowStartupLocation="CenterScreen" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
	<Window.Resources>$STYLES</Window.Resources>
	<Grid x:Name="Root" Background="{StaticResource Bg}">
		<Grid.RowDefinitions>
			<RowDefinition Height="Auto"/>
			<RowDefinition Height="*"/>
			<RowDefinition Height="Auto"/>
		</Grid.RowDefinitions>

		<!-- шапка -->
		<Grid Grid.Row="0" Margin="20,16,20,4">
			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="Auto"/>
				<ColumnDefinition Width="*"/>
				<ColumnDefinition Width="Auto"/>
			</Grid.ColumnDefinitions>
			<StackPanel Orientation="Horizontal" VerticalAlignment="Center">
				<Border Width="38" Height="38" CornerRadius="9" Background="{StaticResource Acc}">
					<TextBlock Text="ipa" Foreground="#140A02" FontWeight="Bold" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,0,0,2"/>
				</Border>
				<StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
					<TextBlock Text="ipab" FontSize="18" FontWeight="SemiBold"/>
					<TextBlock Text="C, C++ и Objective-C в .ipa, без Mac" Foreground="{StaticResource Dim}" FontSize="12"/>
				</StackPanel>
			</StackPanel>
			<StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
				<Button x:Name="BtnNew" Style="{StaticResource Btn}" Content="Новый проект" Margin="0,0,8,0"/>
				<Button x:Name="BtnOpen" Style="{StaticResource Btn}" Content="Открыть…" Margin="0,0,8,0" ToolTip="Выбери ipa.conf в папке проекта. Папку можно просто перетащить в окно"/>
				<Button x:Name="BtnInspect" Style="{StaticResource Btn}" Content="Что внутри .ipa" Margin="0,0,8,0" ToolTip="bundle id, версия, подпись, entitlements любого .ipa, .dylib или бинаря"/>
				<Button x:Name="BtnSign" Style="{StaticResource Btn}" Content="Переподписать" Margin="0,0,8,0" ToolTip="Ad-hoc переподпись чужого .ipa, можно сменить bundle id и entitlements"/>
				<Button x:Name="BtnPhone" Style="{StaticResource Primary}" Content="iPhone (Apple ID)" Margin="0,0,8,0" ToolTip="Подписать своим Apple ID и поставить на телефон без джейлбрейка: аккаунты, твики, иконки, продление"/>
				<Button x:Name="BtnDoctor" Style="{StaticResource Ghost}" Content="Проверка" ToolTip="ipab doctor: всё ли установлено"/>
			</StackPanel>
		</Grid>

		<Grid Grid.Row="1" Margin="20,12,20,0">
			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="300"/>
				<ColumnDefinition Width="16"/>
				<ColumnDefinition Width="*"/>
			</Grid.ColumnDefinitions>

			<!-- левая колонка -->
			<Grid Grid.Column="0">
				<Grid.RowDefinitions>
					<RowDefinition Height="Auto"/>
					<RowDefinition Height="16"/>
					<RowDefinition Height="*"/>
				</Grid.RowDefinitions>
				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="18,16">
					<StackPanel>
						<TextBlock Style="{StaticResource Caption}" Text="ПРОЕКТ"/>
						<TextBlock x:Name="ProjName" Text="Не открыт" FontSize="20" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
						<TextBlock x:Name="ProjPath" Text="Открой папку с ipa.conf или создай новый проект" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,2,0,12" TextTrimming="CharacterEllipsis" TextWrapping="NoWrap"/>
						<Grid x:Name="ProjInfo" Margin="0,0,0,14" Visibility="Collapsed">
							<Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
							<Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
							<TextBlock Style="{StaticResource Key}" Grid.Row="0" Text="Bundle ID"/>
							<TextBlock Style="{StaticResource Val}" Grid.Row="0" Grid.Column="1" x:Name="InfoId"/>
							<TextBlock Style="{StaticResource Key}" Grid.Row="1" Text="Версия"/>
							<TextBlock Style="{StaticResource Val}" Grid.Row="1" Grid.Column="1" x:Name="InfoVer"/>
							<TextBlock Style="{StaticResource Key}" Grid.Row="2" Text="iOS от"/>
							<TextBlock Style="{StaticResource Val}" Grid.Row="2" Grid.Column="1" x:Name="InfoIos"/>
							<TextBlock Style="{StaticResource Key}" Grid.Row="3" Text="Тип"/>
							<TextBlock Style="{StaticResource Val}" Grid.Row="3" Grid.Column="1" x:Name="InfoType"/>
						</Grid>
						<Button x:Name="BtnBuild" Style="{StaticResource Primary}" Content="Собрать" FontSize="14" Padding="14,10" ToolTip="F5"/>
						<Grid Margin="0,8,0,0">
							<Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/></Grid.ColumnDefinitions>
							<Button x:Name="BtnRelease" Style="{StaticResource Btn}" Content="Релиз" Padding="6,7" ToolTip="-Os, версия +1, копия в releases\  (Ctrl+F5)"/>
							<Button x:Name="BtnWatch" Grid.Column="2" Style="{StaticResource Btn}" Content="Следить" Padding="6,7" ToolTip="Пересобирать при каждом сохранении файла"/>
							<Button x:Name="BtnClean" Grid.Column="4" Style="{StaticResource Btn}" Content="Очистить" Padding="6,7" ToolTip="Удалить build\"/>
						</Grid>
						<WrapPanel Margin="0,12,0,0">
							<ToggleButton x:Name="ChkClean" Style="{StaticResource Chip}" Content="с нуля" ToolTip="--clean: пересобрать все файлы"/>
							<ToggleButton x:Name="ChkTipa" Style="{StaticResource Chip}" Content=".tipa" ToolTip="--tipa: рядом положить .tipa для TrollStore"/>
							<ToggleButton x:Name="ChkVerbose" Style="{StaticResource Chip}" Content="команды целиком" ToolTip="-v: печатать команды clang полностью"/>
						</WrapPanel>
						<WrapPanel Margin="-8,4,0,0">
							<Button x:Name="BtnConf" Style="{StaticResource Ghost}" Content="ipa.conf"/>
							<Button x:Name="BtnFolder" Style="{StaticResource Ghost}" Content="Папка"/>
							<Button x:Name="BtnCode" Style="{StaticResource Ghost}" Content="VS Code" ToolTip="ipab vscode: clangd и задачи сборки, потом открыть проект"/>
						</WrapPanel>
					</StackPanel>
				</Border>

				<Border Grid.Row="2" Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="8,14,8,8">
					<Grid>
						<Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
						<TextBlock Style="{StaticResource Caption}" Text="НЕДАВНИЕ" Margin="10,0,0,8"/>
						<TextBlock x:Name="RecentEmpty" Grid.Row="1" Text="Пока пусто" Foreground="{StaticResource Dim2}" Margin="10,0,0,0"/>
						<ListBox x:Name="Recent" Grid.Row="1" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
							<ListBox.ItemContainerStyle>
								<Style TargetType="ListBoxItem">
									<Setter Property="Foreground" Value="{StaticResource Fg}"/>
									<Setter Property="Cursor" Value="Hand"/>
									<Setter Property="FocusVisualStyle" Value="{x:Null}"/>
									<Setter Property="Template">
										<Setter.Value>
											<ControlTemplate TargetType="ListBoxItem">
												<Border x:Name="b" Background="Transparent" CornerRadius="7" Padding="10,6" Margin="0,0,0,2">
													<ContentPresenter/>
												</Border>
												<ControlTemplate.Triggers>
													<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource Panel2}"/></Trigger>
													<Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource AccLo}"/></Trigger>
												</ControlTemplate.Triggers>
											</ControlTemplate>
										</Setter.Value>
									</Setter>
								</Style>
							</ListBox.ItemContainerStyle>
							<ListBox.ItemTemplate>
								<DataTemplate>
									<StackPanel>
										<TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
										<TextBlock Text="{Binding Path}" Foreground="{StaticResource Dim}" FontSize="11" TextTrimming="CharacterEllipsis"/>
									</StackPanel>
								</DataTemplate>
							</ListBox.ItemTemplate>
						</ListBox>
					</Grid>
				</Border>
			</Grid>

			<!-- вывод -->
			<Border Grid.Column="2" Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10">
				<Grid>
					<Grid.RowDefinitions>
						<RowDefinition Height="Auto"/>
						<RowDefinition Height="Auto"/>
						<RowDefinition Height="*"/>
						<RowDefinition Height="Auto"/>
					</Grid.RowDefinitions>
					<Grid Margin="18,12,10,10">
						<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
						<StackPanel Orientation="Horizontal" VerticalAlignment="Center">
							<TextBlock Style="{StaticResource Caption}" Text="ВЫВОД" Margin="0"/>
							<TextBlock x:Name="CmdLine" Foreground="{StaticResource Dim2}" FontFamily="Cascadia Mono, Consolas" FontSize="11" Margin="12,0,0,0" TextTrimming="CharacterEllipsis" MaxWidth="420"/>
						</StackPanel>
						<StackPanel Grid.Column="1" Orientation="Horizontal">
							<Button x:Name="BtnStop" Style="{StaticResource Danger}" Content="Стоп" Margin="0,0,6,0" IsEnabled="False" ToolTip="Shift+F5"/>
							<Button x:Name="BtnCopy" Style="{StaticResource Ghost}" Content="Копировать"/>
							<Button x:Name="BtnClearLog" Style="{StaticResource Ghost}" Content="Очистить"/>
						</StackPanel>
					</Grid>
					<ProgressBar x:Name="Progress" Grid.Row="1" Height="2" Minimum="0" Maximum="100" Value="0" BorderThickness="0"
								 Background="{StaticResource Line}" Foreground="{StaticResource Acc}"/>
					<Grid Grid.Row="2">
						<RichTextBox x:Name="Log" Background="Transparent" BorderThickness="0" IsReadOnly="True" IsDocumentEnabled="True"
									 Foreground="#D4D4D8" FontFamily="Cascadia Mono, Consolas" FontSize="12.5" Padding="14,10,6,10"
									 VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
									 SelectionBrush="{StaticResource Acc}" CaretBrush="Transparent">
							<FlowDocument PagePadding="0" LineHeight="18"/>
						</RichTextBox>
						<StackPanel x:Name="LogEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" IsHitTestVisible="False">
							<TextBlock Text="Здесь будет вывод сборки" Foreground="{StaticResource Dim2}" FontSize="15" HorizontalAlignment="Center"/>
							<TextBlock Text="F5 — собрать, двойной клик по ошибке откроет файл на нужной строке" Foreground="{StaticResource Dim2}" FontSize="12" Margin="0,6,0,0" HorizontalAlignment="Center"/>
						</StackPanel>
					</Grid>
					<Border x:Name="ResultBar" Grid.Row="3" BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0" Padding="18,10,10,10" Visibility="Collapsed">
						<Grid>
							<Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
							<Border Width="8" Height="8" CornerRadius="4" Background="#5FD08A" VerticalAlignment="Center" Margin="0,0,10,0"/>
							<StackPanel Grid.Column="1" VerticalAlignment="Center">
								<TextBlock x:Name="ResultName" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
								<TextBlock x:Name="ResultMeta" Foreground="{StaticResource Dim}" FontSize="11" TextTrimming="CharacterEllipsis"/>
							</StackPanel>
							<StackPanel Grid.Column="2" Orientation="Horizontal">
								<Button x:Name="BtnShow" Style="{StaticResource Btn}" Content="Показать в папке" Padding="12,6" Margin="0,0,6,0"/>
								<Button x:Name="BtnInfo" Style="{StaticResource Btn}" Content="Что внутри" Padding="12,6" Margin="0,0,6,0"/>
								<Button x:Name="BtnInstall" Style="{StaticResource Btn}" Content="На iPhone" Padding="12,6" ToolTip="ipab install: нужен ideviceinstaller и джейлбрейк/TrollStore для ad-hoc подписи"/>
							</StackPanel>
						</Grid>
					</Border>
				</Grid>
			</Border>
		</Grid>

		<!-- строка состояния -->
		<Grid Grid.Row="2" Margin="22,8,22,10">
			<Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
			<Ellipse x:Name="Dot" Width="8" Height="8" Fill="{StaticResource Dim2}" VerticalAlignment="Center" Margin="0,0,8,0"/>
			<TextBlock x:Name="Status" Grid.Column="1" Text="Готов к работе" Foreground="{StaticResource Dim}" FontSize="12" VerticalAlignment="Center"/>
			<TextBlock x:Name="Env" Grid.Column="2" Foreground="{StaticResource Dim2}" FontSize="12" VerticalAlignment="Center"/>
		</Grid>
	</Grid>
</Window>
"@

# ---------------------------------------------------------------- диалоги
$NEWDLG = @"
<Window $NS Title="Новый проект" Width="520" SizeToContent="Height" ResizeMode="NoResize" Background="#0E0E10"
		FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" UseLayoutRounding="True">
	<Window.Resources>$STYLES</Window.Resources>
	<Grid x:Name="Root" Background="{StaticResource Bg}" Margin="0">
		<StackPanel Margin="24,20,24,20">
			<TextBlock Text="Новый проект" FontSize="18" FontWeight="SemiBold" Margin="0,0,0,16"/>
			<TextBlock Style="{StaticResource Caption}" Text="ГДЕ"/>
			<Grid Margin="0,0,0,14">
				<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
				<TextBox x:Name="Where"/>
				<Button x:Name="Browse" Grid.Column="1" Style="{StaticResource Btn}" Content="Обзор…" Margin="8,0,0,0"/>
			</Grid>
			<TextBlock Style="{StaticResource Caption}" Text="НАЗВАНИЕ"/>
			<TextBox x:Name="PName" Margin="0,0,0,14"/>
			<TextBlock Style="{StaticResource Caption}" Text="ШАБЛОН"/>
			<RadioButton x:Name="T_objc" Style="{StaticResource Card}" GroupName="t" IsChecked="True">
				<StackPanel><TextBlock Text="Приложение на Objective-C" FontWeight="SemiBold"/><TextBlock Text="UIKit, окно с кнопкой. Самый частый вариант" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_swiftui" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Приложение на SwiftUI" FontWeight="SemiBold"/><TextBlock Text="Swift, App + View, iOS 16+. Нужен Swift: setup.cmd -Swift" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_swift" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Приложение на Swift (UIKit)" FontWeight="SemiBold"/><TextBlock Text="Swift, AppDelegate и UIViewController в коде" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_c" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Приложение на C" FontWeight="SemiBold"/><TextBlock Text="UIKit через objc_msgSend, без Objective-C" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_cpp" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Приложение на C++" FontWeight="SemiBold"/><TextBlock Text="Логика на C++20, интерфейс на Objective-C++" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_dylib" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Твик (.dylib)" FontWeight="SemiBold"/><TextBlock Text="Динамическая библиотека, фильтр для инжекта" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<RadioButton x:Name="T_tool" Style="{StaticResource Card}" GroupName="t">
				<StackPanel><TextBlock Text="Консольная утилита" FontWeight="SemiBold"/><TextBlock Text="Бинарь для джейлбрейка, без бандла" Foreground="{StaticResource Dim}" FontSize="12"/></StackPanel>
			</RadioButton>
			<TextBlock x:Name="Preview" Foreground="{StaticResource Dim2}" FontSize="12" Margin="0,8,0,16" TextTrimming="CharacterEllipsis"/>
			<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
				<Button x:Name="Cancel" Style="{StaticResource Btn}" Content="Отмена" Margin="0,0,8,0" IsCancel="True"/>
				<Button x:Name="Ok" Style="{StaticResource Primary}" Content="Создать" IsDefault="True"/>
			</StackPanel>
		</StackPanel>
	</Grid>
</Window>
"@

$SIGNDLG = @"
<Window $NS Title="Переподписать .ipa" Width="540" SizeToContent="Height" ResizeMode="NoResize" Background="#0E0E10"
		FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" UseLayoutRounding="True">
	<Window.Resources>$STYLES</Window.Resources>
	<Grid x:Name="Root" Background="{StaticResource Bg}">
		<StackPanel Margin="24,20,24,20">
			<TextBlock Text="Переподписать .ipa" FontSize="18" FontWeight="SemiBold" Margin="0,0,0,4"/>
			<TextBlock Text="Ad-hoc подпись. Подойдёт для TrollStore и устройств с AppSync" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,16"/>
			<TextBlock Style="{StaticResource Caption}" Text="ФАЙЛ"/>
			<Grid Margin="0,0,0,14">
				<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
				<TextBox x:Name="Ipa"/>
				<Button x:Name="BrowseIpa" Grid.Column="1" Style="{StaticResource Btn}" Content="Обзор…" Margin="8,0,0,0"/>
			</Grid>
			<TextBlock Style="{StaticResource Caption}" Text="НОВЫЙ BUNDLE ID (НЕОБЯЗАТЕЛЬНО)"/>
			<TextBox x:Name="Bid" Margin="0,0,0,14"/>
			<TextBlock Style="{StaticResource Caption}" Text="ENTITLEMENTS (НЕОБЯЗАТЕЛЬНО)"/>
			<Grid Margin="0,0,0,20">
				<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
				<TextBox x:Name="Ent"/>
				<Button x:Name="BrowseEnt" Grid.Column="1" Style="{StaticResource Btn}" Content="Обзор…" Margin="8,0,0,0"/>
			</Grid>
			<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
				<Button x:Name="Cancel" Style="{StaticResource Btn}" Content="Отмена" Margin="0,0,8,0" IsCancel="True"/>
				<Button x:Name="Ok" Style="{StaticResource Primary}" Content="Переподписать" IsDefault="True"/>
			</StackPanel>
		</StackPanel>
	</Grid>
</Window>
"@

function New-Win([string]$Xaml) {
	$w = [Windows.Markup.XamlReader]::Parse($Xaml)
	$w.Add_SourceInitialized({ param($s) try { [IpabGui.Native]::DarkTitle((New-Object Windows.Interop.WindowInteropHelper($s)).Handle) } catch { } })
	$w
}
function Get-Brush([string]$Hex) { $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($Hex)); $b.Freeze(); $b }

$win = New-Win $MAIN
$ui = @{}
foreach ($n in 'Root', 'BtnNew', 'BtnOpen', 'BtnInspect', 'BtnSign', 'BtnPhone', 'BtnDoctor', 'ProjName', 'ProjPath', 'ProjInfo', 'InfoId', 'InfoVer', 'InfoIos', 'InfoType',
	'BtnBuild', 'BtnRelease', 'BtnWatch', 'BtnClean', 'ChkClean', 'ChkTipa', 'ChkVerbose', 'BtnConf', 'BtnFolder', 'BtnCode', 'Recent', 'RecentEmpty',
	'CmdLine', 'BtnStop', 'BtnCopy', 'BtnClearLog', 'Progress', 'Log', 'LogEmpty', 'ResultBar', 'ResultName', 'ResultMeta', 'BtnShow', 'BtnInfo', 'BtnInstall',
	'Dot', 'Status', 'Env') {
	$ui[$n] = $win.FindName($n)
}

$C_ERR = Get-Brush '#FF6B6B'; $C_WARN = Get-Brush '#F2C14E'; $C_ACC = Get-Brush '#FF8A33'; $C_DIM = Get-Brush '#6E6E78'
$C_NOTE = Get-Brush '#7FAEFF'; $C_OK = Get-Brush '#6FD394'; $C_FG = Get-Brush '#D4D4D8'; $C_CMD = Get-Brush '#A9A9B2'
$C_DOT_IDLE = Get-Brush '#5C5C66'

# иконка окна: оранжевый квадрат с «ipa»
function New-Icon {
	$dv = New-Object Windows.Media.DrawingVisual
	$dc = $dv.RenderOpen()
	$dc.DrawRoundedRectangle((Get-Brush '#FF7A1A'), $null, (New-Object Windows.Rect(0, 0, 64, 64)), 14, 14)
	$ft = New-Object Windows.Media.FormattedText('ipa', [Globalization.CultureInfo]::InvariantCulture, [Windows.FlowDirection]::LeftToRight,
		(New-Object Windows.Media.Typeface((New-Object Windows.Media.FontFamily('Segoe UI')), [Windows.FontStyles]::Normal, [Windows.FontWeights]::Bold, [Windows.FontStretches]::Normal)),
		27, (Get-Brush '#140A02'))
	$dc.DrawText($ft, (New-Object Windows.Point((64 - $ft.Width) / 2, (62 - $ft.Height) / 2)))
	$dc.Close()
	$bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
	$bmp.Render($dv); $bmp.Freeze()
	$bmp
}
try { $win.Icon = New-Icon } catch { }

# ---------------------------------------------------------------- настройки
$script:settings = @{ recent = @(); clean = $false; tipa = $false; verbose = $false; places = @{} }
try {
	if (Test-Path -LiteralPath $CONF_FILE) {
		$j = Get-Content -LiteralPath $CONF_FILE -Raw -Encoding UTF8 | ConvertFrom-Json
		if ($j.recent) { $script:settings.recent = @($j.recent) }
		foreach ($k in 'tipa', 'verbose') { if ($j.$k) { $script:settings[$k] = [bool]$j.$k } }
		if ($j.places) { foreach ($pp in $j.places.PSObject.Properties) { $script:settings.places[$pp.Name] = $pp.Value } }
	}
} catch { }
function Save-Settings {
	try {
		New-Item -ItemType Directory -Force $CONF_DIR | Out-Null
		$o = [ordered]@{ recent = @($script:settings.recent); tipa = [bool]$ui.ChkTipa.IsChecked; verbose = [bool]$ui.ChkVerbose.IsChecked; places = $script:settings.places }
		[IO.File]::WriteAllText($CONF_FILE, (ConvertTo-Json $o -Depth 3), (New-Object Text.UTF8Encoding($false)))
	} catch { }
}
# где было окно: позиция и размер, только если оно влезает в нынешние экраны
function Save-WinPlace($w, [string]$Name) {
	if (-not $w -or $Shot) { return }
	$b = if ($w.WindowState -eq 'Normal') { New-Object Windows.Rect($w.Left, $w.Top, $w.Width, $w.Height) } else { $w.RestoreBounds }
	if ($b.IsEmpty -or $b.Width -lt 200) { return }
	$script:settings.places[$Name] = [ordered]@{ x = [int]$b.Left; y = [int]$b.Top; w = [int]$b.Width; h = [int]$b.Height; max = ($w.WindowState -eq 'Maximized') }
}
function Restore-WinPlace($w, [string]$Name) {
	if ($Shot) { return }
	$p = $script:settings.places[$Name]
	if (-not $p -or -not $p.w) { return }
	$vx = [Windows.SystemParameters]::VirtualScreenLeft; $vy = [Windows.SystemParameters]::VirtualScreenTop
	$vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
	if ($p.x -lt $vx - 50 -or $p.y -lt $vy - 10 -or $p.x + 120 -gt $vx + $vw -or $p.y + 60 -gt $vy + $vh) { return }
	$w.WindowStartupLocation = 'Manual'
	$w.Left = $p.x; $w.Top = $p.y
	$w.Width = [Math]::Max($w.MinWidth, $p.w); $w.Height = [Math]::Max($w.MinHeight, $p.h)
	if ($p.max) { $w.WindowState = 'Maximized' }
}
Restore-WinPlace $win 'main'

$ui.ChkTipa.IsChecked = $script:settings.tipa
$ui.ChkVerbose.IsChecked = $script:settings.verbose

# ---------------------------------------------------------------- ipa.conf (только для показа; собирает ipab.ps1)
function Read-ConfLite([string]$Path) {
	$c = @{ TYPE = 'app'; VERSION = '1.0'; BUILD = '1'; MIN_IOS = '15.0' }
	foreach ($line in [IO.File]::ReadAllLines($Path)) {
		if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
			$k = $Matches[1]; $v = $Matches[2].Trim()
			if ($v -match '^"((?:[^"\\]|\\.)*)"') { $v = $Matches[1] -replace '\\(.)', '$1' }
			elseif ($v -match "^'([^']*)'") { $v = $Matches[1] }
			else { $v = ($v -replace '\s+#.*$', '').Trim() }
			$c[$k] = $v
		}
	}
	$c
}

$script:proj = $null
$script:conf = $null
function Get-Artifact {
	if (-not $script:proj) { return $null }
	$n = $script:conf.NAME
	switch ($script:conf.TYPE) { 'dylib' { Join-Path $script:proj "build\$n.dylib" } 'tool' { Join-Path $script:proj "build\$n" } default { Join-Path $script:proj "build\$n.ipa" } }
}

function Format-Size([long]$b) { if ($b -ge 1MB) { '{0:0.0} МБ' -f ($b / 1MB) } else { '{0} КБ' -f [Math]::Ceiling($b / 1KB) } }

function Show-Result([string]$Path, [string]$Meta) {
	if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { $ui.ResultBar.Visibility = 'Collapsed'; return }
	$script:artifact = $Path
	$ui.ResultName.Text = Split-Path $Path -Leaf
	$ui.ResultMeta.Text = $Meta
	$ui.BtnInstall.Visibility = if ($Path -like '*.ipa') { 'Visible' } else { 'Collapsed' }
	$ui.ResultBar.Visibility = 'Visible'
}

function Update-Recent {
	$items = New-Object Collections.ObjectModel.ObservableCollection[IpabGui.RecentItem]
	foreach ($p in $script:settings.recent) {
		if (-not (Test-Path -LiteralPath (Join-Path $p 'ipa.conf'))) { continue }
		$it = New-Object IpabGui.RecentItem
		$it.Path = $p
		$it.Name = Split-Path $p -Leaf
		$items.Add($it)
	}
	$script:settings.recent = @($items | ForEach-Object { $_.Path })
	$script:fillingRecent = $true
	$ui.Recent.ItemsSource = $items
	$ui.Recent.SelectedIndex = -1
	if ($script:proj) { for ($i = 0; $i -lt $items.Count; $i++) { if ($items[$i].Path -ieq $script:proj) { $ui.Recent.SelectedIndex = $i } } }
	$script:fillingRecent = $false
	$ui.RecentEmpty.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
}

function Open-Project([string]$Dir) {
	$Dir = $Dir.Trim().Trim('"')
	if (Test-Path -LiteralPath $Dir -PathType Leaf) { $Dir = Split-Path $Dir }
	$conf = Join-Path $Dir 'ipa.conf'
	if (-not (Test-Path -LiteralPath $conf)) { Set-Status "В $Dir нет ipa.conf" 'err'; return }
	$Dir = (Resolve-Path -LiteralPath $Dir).ProviderPath.TrimEnd('\')
	$script:proj = $Dir
	Reload-Conf
	$script:settings.recent = @($Dir) + @($script:settings.recent | Where-Object { $_ -ine $Dir }) | Select-Object -First 12
	Update-Recent
	Save-Settings
	$a = Get-Artifact
	if ($a -and (Test-Path -LiteralPath $a)) {
		$fi = Get-Item -LiteralPath $a
		Show-Result $a "$(Format-Size $fi.Length) · собрано $($fi.LastWriteTime.ToString('d MMMM, HH:mm'))"
	} else { $ui.ResultBar.Visibility = 'Collapsed' }
	Set-Status "Открыт $($script:conf.NAME)" 'idle'
	Update-Buttons
}

function Reload-Conf {
	if (-not $script:proj) { return }
	try { $script:conf = Read-ConfLite (Join-Path $script:proj 'ipa.conf') } catch { $script:conf = @{ NAME = (Split-Path $script:proj -Leaf); TYPE = 'app' } }
	$c = $script:conf
	$ui.ProjName.Text = if ($c.DISPLAY_NAME) { $c.DISPLAY_NAME } elseif ($c.NAME) { $c.NAME } else { Split-Path $script:proj -Leaf }
	$ui.ProjPath.Text = $script:proj
	$ui.ProjPath.ToolTip = $script:proj
	$ui.InfoId.Text = if ($c.BUNDLE_ID) { $c.BUNDLE_ID } else { '—' }
	$ui.InfoVer.Text = "$($c.VERSION) ($($c.BUILD))"
	$ui.InfoIos.Text = $c.MIN_IOS
	$ui.InfoType.Text = switch ($c.TYPE) { 'dylib' { 'твик / dylib' } 'tool' { 'утилита' } default { 'приложение' } }
	$ui.ProjInfo.Visibility = 'Visible'
	$ui.BtnInstall.IsEnabled = $c.TYPE -eq 'app'
}

# ---------------------------------------------------------------- лог
$script:logCount = 0
$script:autoScroll = $true
function Add-Line([string]$Text, $Brush = $null) {
	if ($null -eq $Brush) {
		$Brush = $C_FG
		if ($Text -match '(^|\s)(fatal )?error:|^ошибка|^\s+\^ не получилось|^\s*\[!!\]|undefined symbol') { $Brush = $C_ERR }
		elseif ($Text -match '(^|\s)warning:|^внимание|^\s*\[--\]') { $Brush = $C_WARN }
		elseif ($Text -match '(^|\s)note:|^\s+подсказка|^\s+->') { $Brush = $C_NOTE }
		elseif ($Text -match '^==> (готово|релиз|установлено)|всё в порядке|^\s*\[ok\]') { $Brush = $C_OK }
		elseif ($Text -match '^==>') { $Brush = $C_ACC }
		elseif ($Text -match '^\s+(CC|LD|SIGN)\s|^-----|^жду') { $Brush = $C_DIM }
	}
	$p = New-Object Windows.Documents.Paragraph
	$p.Margin = New-Object Windows.Thickness(0)
	$r = New-Object Windows.Documents.Run($Text)
	$r.Foreground = $Brush
	$p.Inlines.Add($r)
	$blocks = $ui.Log.Document.Blocks
	$blocks.Add($p)
	$script:logCount++
	if ($script:logCount -gt 6000) { $blocks.Remove($blocks.FirstBlock); $script:logCount-- }
	$ui.LogEmpty.Visibility = 'Collapsed'
}
function Clear-Log { $ui.Log.Document.Blocks.Clear(); $script:logCount = 0; $ui.LogEmpty.Visibility = 'Visible' }

function Set-Status([string]$Text, [string]$Kind = 'idle') {
	$ui.Status.Text = $Text
	$ui.Dot.Fill = switch ($Kind) { 'run' { $C_ACC } 'ok' { $C_OK } 'err' { $C_ERR } default { $C_DOT_IDLE } }
	$ui.Status.Foreground = if ($Kind -eq 'err') { $C_ERR } else { $ui.Env.Foreground }
	if ($Kind -ne 'err') { $ui.Status.Foreground = (Get-Brush '#8D8D96') }
}

# ---------------------------------------------------------------- запуск ipab.ps1
function Quote-Arg([string]$s) {
	if ($s -and $s -notmatch '[\s"]') { return $s }
	'"' + ($s -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

$script:runner = $null
$script:onDone = $null
$script:sw = New-Object Diagnostics.Stopwatch

function Start-Ipab([string[]]$A, [string]$What, [scriptblock]$OnDone = $null) {
	if ($script:runner) { return }
	$line = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-Arg $IPAB_PS) + ' ' + (($A | ForEach-Object { Quote-Arg $_ }) -join ' ')
	if ($ui.LogEmpty.Visibility -ne 'Visible' -and $script:logCount) { Add-Line '' }
	# путь к проекту в логе не нужен целиком: он и так виден слева
	$shown = foreach ($x in $A) {
		if ($script:proj -and $x -ieq $script:proj) { $x = Split-Path $x -Leaf }
		if ($x -match '\s') { "`"$x`"" } else { $x }
	}
	Add-Line ("› ipab " + ($shown -join ' ')) $C_CMD
	$ui.CmdLine.Text = "ipab $($A[0])"
	$r = New-Object IpabGui.Runner
	$cwd = if ($script:proj) { $script:proj } else { $PSScriptRoot }
	try { $r.Start('powershell.exe', $line, $cwd) } catch { Add-Line "не запустить powershell.exe: $($_.Exception.Message)" $C_ERR; return }
	$script:runner = $r
	$script:onDone = $OnDone
	$script:what = $What
	$script:total = 0; $script:done = 0; $script:errs = 0; $script:warns = 0
	$ui.Progress.IsIndeterminate = $true
	$ui.Progress.Value = 0
	$script:sw.Restart()
	Set-Status "$What…" 'run'
	Update-Buttons
	$timer.Start()
}

function On-Line([string]$s) {
	Add-Line $s
	if ($s -match 'файлов к компиляции (\d+) из (\d+)') {
		$script:total = [int]$Matches[1]; $script:done = 0
		$ui.Progress.IsIndeterminate = $false
		$ui.Progress.Value = if ($script:total) { 3 } else { 80 }
	} elseif ($s -match '^\s+CC\s' -and $script:total) {
		$script:done++
		$ui.Progress.Value = [Math]::Min(90, 3 + 87 * $script:done / $script:total)
	} elseif ($s -match '^\s+LD\s') { $ui.Progress.Value = 93 }
	elseif ($s -match '^-----') { $ui.Progress.IsIndeterminate = $true }
	elseif ($s -match '(^|\s)(fatal )?error:') { $script:errs++ }
	elseif ($s -match '(^|\s)warning:') { $script:warns++ }
	if ($s -match '^==> готово за ([\d.,]+) с: (.+) \((\d+) КБ\)') {
		$ui.Progress.IsIndeterminate = $false
		$ui.Progress.Value = 100
		$meta = "$($Matches[3]) КБ · $($Matches[1]) с · $(Get-Date -Format 'HH:mm:ss')"
		Show-Result $Matches[2].Trim() $meta
	}
	if ($s -match '^==> релиз .*?: (.+)$') {
		$rel = $Matches[1].Trim()
		if (Test-Path -LiteralPath $rel) { Show-Result $rel "релиз · $(Format-Size (Get-Item -LiteralPath $rel).Length) · releases\" }
	}
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(70)
$timer.Add_Tick({
	$r = $script:runner
	if (-not $r) { $timer.Stop(); return }
	$finished = $r.Done
	$line = $null
	$n = 0
	$atEnd = $ui.Log.VerticalOffset + $ui.Log.ViewportHeight -ge $ui.Log.ExtentHeight - 4
	while ($n -lt 500 -and $r.Lines.TryDequeue([ref]$line)) { On-Line $line; $n++ }
	if ($n -and $atEnd) { $ui.Log.ScrollToEnd() }
	if ($script:what -and -not $finished) { $ui.Status.Text = "$($script:what)… $('{0:0.0}' -f $script:sw.Elapsed.TotalSeconds) с" }
	if ($finished -and $r.Lines.IsEmpty) {
		$timer.Stop()
		$script:runner = $null
		$code = $r.Code
		$ui.Progress.IsIndeterminate = $false
		$t = '{0:0.0}' -f $script:sw.Elapsed.TotalSeconds
		if ($r.Killed) { Set-Status "Остановлено ($t с)" 'idle'; $ui.Progress.Value = 0 }
		elseif ($code -eq 0) {
			$ui.Progress.Value = 100
			$w = if ($script:warns) { ", предупреждений: $($script:warns)" } else { '' }
			Set-Status "$($script:what): готово за $t с$w" 'ok'
		} else {
			$ui.Progress.Value = 0
			$e = if ($script:errs) { "ошибок: $($script:errs). Двойной клик по строке с ошибкой откроет файл" } else { "код выхода $code" }
			Set-Status "$($script:what): не вышло, $e" 'err'
			if ($script:what -in 'Сборка', 'Релиз') { $ui.ResultBar.Visibility = 'Collapsed' }
			if (-not $win.IsActive) { try { [Media.SystemSounds]::Exclamation.Play() } catch { } }
		}
		$ui.CmdLine.Text = ''
		Reload-Conf
		Update-Buttons
		$cb = $script:onDone; $script:onDone = $null
		if ($cb) { & $cb $code }
		if ($script:shotAfterRun) { Save-Shot }
	}
})

function Update-Buttons {
	$busy = [bool]$script:runner
	$has = [bool]$script:proj
	foreach ($b in 'BtnBuild', 'BtnRelease', 'BtnWatch', 'BtnClean', 'BtnCode') { $ui[$b].IsEnabled = $has -and -not $busy }
	foreach ($b in 'BtnConf', 'BtnFolder') { $ui[$b].IsEnabled = $has }
	foreach ($b in 'BtnNew', 'BtnInspect', 'BtnSign', 'BtnDoctor', 'BtnInfo', 'BtnInstall') { $ui[$b].IsEnabled = -not $busy }
	if ($has -and $script:conf.TYPE -ne 'app') { $ui.BtnInstall.IsEnabled = $false }
	$ui.Recent.IsEnabled = -not $busy
	$ui.BtnStop.IsEnabled = $busy
}

function Get-BuildFlags {
	$f = @()
	if ($ui.ChkClean.IsChecked) { $f += '--clean' }
	if ($ui.ChkTipa.IsChecked) { $f += '--tipa' }
	if ($ui.ChkVerbose.IsChecked) { $f += '-v' }
	$f
}

# ---------------------------------------------------------------- внешние программы
$script:code = $null
foreach ($n in 'code.cmd', 'code') {
	$cmd = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
	if ($cmd) { $script:code = $cmd.Source; break }
}
if (-not $script:code) {
	$p = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'
	if (Test-Path -LiteralPath $p) { $script:code = $p }
}
function Open-InEditor([string]$File, [int]$Line = 0, [int]$Col = 0) {
	if ($script:code) {
		$target = if ($Line) { "$File`:$Line`:$([Math]::Max(1, $Col))" } else { $File }
		$a = @('-g', (Quote-Arg $target))
		if ($script:proj -and $File.StartsWith($script:proj, [StringComparison]::OrdinalIgnoreCase)) { $a = @('-r', (Quote-Arg $script:proj)) + $a }
		Start-Process -FilePath $script:code -ArgumentList $a -WindowStyle Hidden
	} else {
		Start-Process -FilePath notepad.exe -ArgumentList (Quote-Arg $File)
	}
}

function Pick-File([string]$Title, [string]$Filter, [string]$Dir = '') {
	$d = New-Object Microsoft.Win32.OpenFileDialog
	$d.Title = $Title
	$d.Filter = $Filter
	if ($Dir -and (Test-Path -LiteralPath $Dir)) { $d.InitialDirectory = $Dir }
	if ($d.ShowDialog($win)) { return $d.FileName }
	$null
}
# выбор папки обычным диалогом открытия: имя файла не проверяется, берём папку
function Pick-Folder([string]$Title, [string]$Dir = '', $Owner = $win) {
	$d = New-Object Microsoft.Win32.OpenFileDialog
	$d.Title = $Title
	$d.ValidateNames = $false
	$d.CheckFileExists = $false
	$d.CheckPathExists = $true
	$d.FileName = 'Эта папка'
	$d.Filter = 'Папки|*.папка'
	if ($Dir -and (Test-Path -LiteralPath $Dir)) { $d.InitialDirectory = $Dir }
	if ($d.ShowDialog($Owner)) { return Split-Path $d.FileName }
	$null
}

# ---------------------------------------------------------------- диалоги
function Show-NewDialog([switch]$NoShow) {
	$d = New-Win $NEWDLG
	if (-not $NoShow) { $d.Owner = $win }
	$f = @{}; foreach ($n in 'Where', 'Browse', 'PName', 'Preview', 'Ok', 'Cancel', 'T_objc', 'T_swiftui', 'T_swift', 'T_c', 'T_cpp', 'T_dylib', 'T_tool') { $f[$n] = $d.FindName($n) }
	$base = if ($script:proj) { Split-Path $script:proj } else { [Environment]::GetFolderPath('MyDocuments') }
	$f.Where.Text = $base
	$f.PName.Text = 'MyApp'
	$upd = {
		$full = if ($f.PName.Text.Trim()) { Join-Path $f.Where.Text.Trim() $f.PName.Text.Trim() } else { '' }
		$f.Preview.Text = if (-not $full) { 'Нужно название' } elseif (Test-Path -LiteralPath $full) { "Папка $full уже есть" } else { "Будет создано: $full" }
		$f.Ok.IsEnabled = $full -and -not (Test-Path -LiteralPath $full)
	}.GetNewClosure()
	$f.Where.Add_TextChanged($upd); $f.PName.Add_TextChanged($upd)
	& $upd
	$f.Browse.Add_Click({ $p = Pick-Folder 'Где создать проект' $f.Where.Text $d; if ($p) { $f.Where.Text = $p } }.GetNewClosure())
	$f.Ok.Add_Click({ $d.DialogResult = $true }.GetNewClosure())
	$d.Add_ContentRendered({ $f.PName.Focus(); $f.PName.SelectAll() }.GetNewClosure())
	if ($NoShow) { return $d }
	if (-not $d.ShowDialog()) { return }
	$kind = foreach ($k in 'objc', 'swiftui', 'swift', 'c', 'cpp', 'dylib', 'tool') { if ($f["T_$k"].IsChecked) { $k } }
	$full = Join-Path $f.Where.Text.Trim() $f.PName.Text.Trim()
	Start-Ipab @('new', $full, "$kind") 'Создание проекта' { param($code) if ($code -eq 0) { Open-Project $full } }.GetNewClosure()
}

function Show-SignDialog([string]$Ipa = '', [switch]$NoShow) {
	$d = New-Win $SIGNDLG
	if (-not $NoShow) { $d.Owner = $win }
	$f = @{}; foreach ($n in 'Ipa', 'BrowseIpa', 'Bid', 'Ent', 'BrowseEnt', 'Ok', 'Cancel') { $f[$n] = $d.FindName($n) }
	$f.Ipa.Text = $Ipa
	$f.BrowseIpa.Add_Click({ $p = Pick-File 'Какой .ipa переподписать' 'iOS-приложение|*.ipa;*.tipa|Все файлы|*.*'; if ($p) { $f.Ipa.Text = $p } }.GetNewClosure())
	$f.BrowseEnt.Add_Click({ $p = Pick-File 'Entitlements' 'plist|*.plist;*.entitlements;*.xml|Все файлы|*.*'; if ($p) { $f.Ent.Text = $p } }.GetNewClosure())
	$chk = { $f.Ok.IsEnabled = [bool]$f.Ipa.Text.Trim() }.GetNewClosure()
	$f.Ipa.Add_TextChanged($chk); & $chk
	$f.Ok.Add_Click({ $d.DialogResult = $true }.GetNewClosure())
	if ($NoShow) { return $d }
	if (-not $d.ShowDialog()) { return }
	$a = @('sign', $f.Ipa.Text.Trim())
	if ($f.Ent.Text.Trim()) { $a += '-e', $f.Ent.Text.Trim() }
	if ($f.Bid.Text.Trim()) { $a += '-b', $f.Bid.Text.Trim() }
	Start-Ipab $a 'Переподпись'
}

# ---------------------------------------------------------------- окно iPhone (ipasl)
. (Join-Path $PSScriptRoot 'ipab-gui-sideload.ps1')

# ---------------------------------------------------------------- события
$ui.BtnPhone.Add_Click({ Show-SideloadWindow })
$ui.BtnBuild.Add_Click({ Start-Ipab (@('build', $script:proj) + (Get-BuildFlags)) 'Сборка' })
$ui.BtnRelease.Add_Click({ Start-Ipab (@('build', $script:proj, '--release') + (Get-BuildFlags)) 'Релиз' })
$ui.BtnWatch.Add_Click({ Start-Ipab (@('watch', $script:proj) + (Get-BuildFlags)) 'Слежу за файлами' })
$ui.BtnClean.Add_Click({ Start-Ipab @('clean', $script:proj) 'Очистка' { $ui.ResultBar.Visibility = 'Collapsed' } })
$ui.BtnStop.Add_Click({ if ($script:runner) { $script:runner.Kill() } })
$ui.BtnDoctor.Add_Click({ Start-Ipab @('doctor') 'Проверка' })
$ui.BtnNew.Add_Click({ Show-NewDialog })
$ui.BtnSign.Add_Click({ $x = if ($script:artifact -like '*.ipa') { $script:artifact } else { '' }; Show-SignDialog $x })
$ui.BtnOpen.Add_Click({
	$start = if ($script:proj) { Split-Path $script:proj } else { '' }
	$p = Pick-File 'Открыть проект: выбери ipa.conf' 'Проект ipab|ipa.conf|Все файлы|*.*' $start
	if ($p) { Open-Project $p }
})
$ui.BtnInspect.Add_Click({
	$p = Pick-File 'Что внутри' 'iOS|*.ipa;*.tipa;*.dylib|Все файлы|*.*'
	if ($p) { Start-Ipab @('info', $p) 'Разбор файла' }
})
$ui.BtnConf.Add_Click({ Open-InEditor (Join-Path $script:proj 'ipa.conf') })
$ui.BtnFolder.Add_Click({ Start-Process explorer.exe (Quote-Arg $script:proj) })
$ui.BtnCode.Add_Click({
	Start-Ipab @('vscode', $script:proj) 'Настройка VS Code' {
		param($code)
		if ($code -eq 0 -and $script:code) { Start-Process -FilePath $script:code -ArgumentList (Quote-Arg $script:proj) -WindowStyle Hidden }
		elseif ($code -eq 0) { Add-Line 'VS Code не найден в PATH: открой папку проекта в нём вручную' $C_WARN }
	}
})
$ui.BtnShow.Add_Click({ if ($script:artifact) { Start-Process explorer.exe "/select,$(Quote-Arg $script:artifact)" } })
$ui.BtnInfo.Add_Click({ if ($script:artifact) { Start-Ipab @('info', $script:artifact) 'Разбор файла' } })
$ui.BtnInstall.Add_Click({ if ($script:artifact) { Start-Ipab @('install', $script:artifact) 'Установка' } })
$ui.BtnCopy.Add_Click({
	$t = (New-Object Windows.Documents.TextRange($ui.Log.Document.ContentStart, $ui.Log.Document.ContentEnd)).Text
	if ($t.Trim()) { [Windows.Clipboard]::SetText($t); Set-Status 'Лог скопирован' 'idle' }
})
$ui.BtnClearLog.Add_Click({ Clear-Log })
$ui.Recent.Add_SelectionChanged({
	if ($script:fillingRecent) { return }
	$it = $ui.Recent.SelectedItem
	if ($it -and $it.Path -ine $script:proj) { Open-Project $it.Path }
})
$ui.ChkTipa.Add_Click({ Save-Settings })
$ui.ChkVerbose.Add_Click({ Save-Settings })

# двойной клик по строке file.m:12:5: error … открывает файл на этой строке
$ui.Log.Add_MouseDoubleClick({
	param($s, $e)
	$pos = $ui.Log.GetPositionFromPoint($e.GetPosition($ui.Log), $true)
	if (-not $pos -or -not $pos.Paragraph) { return }
	$t = (New-Object Windows.Documents.TextRange($pos.Paragraph.ContentStart, $pos.Paragraph.ContentEnd)).Text
	if ($t -match '^\s*(?:In file included from )?((?:[A-Za-z]:)?[^:]+):(\d+)(?::(\d+))?') {
		$file = $Matches[1].Trim(); $ln = [int]$Matches[2]; $col = if ($Matches[3]) { [int]$Matches[3] } else { 1 }
		if (-not [IO.Path]::IsPathRooted($file) -and $script:proj) { $file = Join-Path $script:proj $file }
		if (Test-Path -LiteralPath $file -PathType Leaf) { Open-InEditor $file $ln $col; $e.Handled = $true }
	}
})

# перетащить папку проекта или .ipa в окно
$win.Add_DragOver({
	param($s, $e)
	$e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }
	$e.Handled = $true
})
$win.Add_Drop({
	param($s, $e)
	$files = $e.Data.GetData([Windows.DataFormats]::FileDrop)
	if (-not $files) { return }
	$p = $files[0]
	if ($p -match '\.(ipa|tipa|dylib)$') { if (-not $script:runner) { Start-Ipab @('info', $p) 'Разбор файла' } }
	else { Open-Project $p }
})

$win.Add_PreviewKeyDown({
	param($s, $e)
	$k = $e.Key; $m = [Windows.Input.Keyboard]::Modifiers
	if ($k -eq 'F5' -and $m -eq 'Shift') { if ($script:runner) { $script:runner.Kill() }; $e.Handled = $true }
	elseif ($k -eq 'F5' -and $m -eq 'Control') { if ($ui.BtnRelease.IsEnabled) { $ui.BtnRelease.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Button]::ClickEvent))) }; $e.Handled = $true }
	elseif ($k -eq 'F5') { if ($ui.BtnBuild.IsEnabled) { $ui.BtnBuild.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Button]::ClickEvent))) }; $e.Handled = $true }
})

$win.Add_Closing({
	param($s, $e)
	if ($script:runner) { $script:runner.Kill() }
	if ($script:slWin -and $script:slWin.IsLoaded) { $script:slWin.Close() }
	Save-WinPlace $win 'main'
	Save-Settings
})

# окружение в строке состояния
$sdk = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'sdks') -Directory -Filter 'iPhoneOS*.sdk' -ErrorAction SilentlyContinue | Select-Object -Last 1
$ui.Env.Text = if ($env:IPAB_SDK) { "SDK: $(Split-Path $env:IPAB_SDK -Leaf)" } elseif ($sdk) { "SDK: $($sdk.Name -replace '\.sdk$')" } else { 'SDK не найден, запусти setup.cmd' }

# ---------------------------------------------------------------- PNG для проверки
function Save-Shot {
	$target = if ($Dialog) { $script:dlg } else { $win }
	$target.UpdateLayout()
	$el = $target.Content
	$w = [int][Math]::Ceiling($el.ActualWidth); $h = [int][Math]::Ceiling($el.ActualHeight)
	$bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
	$bmp.Render($el)
	$enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
	$enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
	$fs = [IO.File]::Create($Shot); $enc.Save($fs); $fs.Close()
	$target.Close()
	if ($Dialog) { $win.Close() }
}

Update-Recent
Update-Buttons
if ($Project) { Open-Project $Project }
elseif ($script:settings.recent.Count -and -not $Shot) { Open-Project $script:settings.recent[0] }

if ($Shot) {
	$win.ShowActivated = $false
	$win.Left = -4000; $win.Top = 0; $win.WindowStartupLocation = 'Manual'
	$win.Add_ContentRendered({
		if ($Dialog) {
			$script:dlg = if ($Dialog -eq 'sign') { Show-SignDialog 'C:\Users\me\Downloads\SomeApp.ipa' -NoShow }
				elseif ($Dialog -eq 'phone') { if ($Run) { Show-SideloadWindow -NoShow } else { Show-SlDemo } }
				else { Show-NewDialog -NoShow }
			$script:dlg.ShowActivated = $false; $script:dlg.WindowStartupLocation = 'Manual'; $script:dlg.Left = -4000; $script:dlg.Top = 0
			if ($Dialog -eq 'phone' -and $Run) {
				# живой прогон: списки из настоящего ipasl, снимок когда всё отработало
				$script:dlg.Add_ContentRendered({
					Load-SlAccounts; Load-SlDevices; Load-SlAnisette
					$script:shotWait = New-Object Windows.Threading.DispatcherTimer
					$script:shotWait.Interval = [TimeSpan]::FromMilliseconds(300)
					$script:shotWait.Add_Tick({ if (-not $script:slRunner -and -not $script:slQueue.Count) { $script:shotWait.Stop(); Save-Shot } })
					$script:shotWait.Start()
				})
			} else {
				$script:dlg.Add_ContentRendered({ $script:dlg.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action] { Save-Shot }) | Out-Null })
			}
			$script:dlg.Show()
		} elseif ($Run) {
			$script:shotAfterRun = $true
			$ui.BtnBuild.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Button]::ClickEvent)))
		} else {
			$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action] { Save-Shot }) | Out-Null
		}
	})
}

$app = New-Object Windows.Application
$app.ShutdownMode = 'OnMainWindowClose'
[void]$app.Run($win)
