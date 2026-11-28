# Окно «iPhone»: подпись своим Apple ID и установка через ipasl.exe.
# Подключается из ipab-gui.ps1 (dot-source), пользуется его стилями, Runner и New-Win.
# Пароль и коды 2FA уходят в ipasl только через stdin, в командную строку не попадают.

function Find-Ipasl {
	$cands = @()
	if ($env:IPAB_IPASL) { $cands += $env:IPAB_IPASL }
	$cands += (Join-Path $PSScriptRoot 'toolchains\bin\ipasl.exe'), (Join-Path $PSScriptRoot 'ipasl.exe'), (Join-Path $PSScriptRoot 'sideload\target\release\ipasl.exe')
	$c = Get-Command ipasl.exe -ErrorAction SilentlyContinue
	if ($c) { $cands += $c.Source }
	foreach ($f in $cands) { if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) { return $f } }
	$null
}

$ROW_STYLE = @'
<Style x:Key="Row" TargetType="ListBoxItem">
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="Cursor" Value="Hand"/>
	<Setter Property="FocusVisualStyle" Value="{x:Null}"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="ListBoxItem">
				<Border x:Name="b" Background="Transparent" CornerRadius="7" Padding="10,5" Margin="0,0,0,2">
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
<DataTemplate x:Key="Two">
	<StackPanel>
		<TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis"/>
		<TextBlock Text="{Binding Path}" Foreground="{StaticResource Dim}" FontSize="11" TextTrimming="CharacterEllipsis"/>
	</StackPanel>
</DataTemplate>
<Style x:Key="List" TargetType="ListBox">
	<Setter Property="Background" Value="Transparent"/>
	<Setter Property="BorderThickness" Value="0"/>
	<Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
	<Setter Property="ItemContainerStyle" Value="{StaticResource Row}"/>
	<Setter Property="ItemTemplate" Value="{StaticResource Two}"/>
</Style>
<Style TargetType="PasswordBox">
	<Setter Property="Background" Value="{StaticResource Field}"/>
	<Setter Property="Foreground" Value="{StaticResource Fg}"/>
	<Setter Property="BorderBrush" Value="{StaticResource Line}"/>
	<Setter Property="CaretBrush" Value="{StaticResource Acc}"/>
	<Setter Property="SelectionBrush" Value="{StaticResource Acc}"/>
	<Setter Property="FontSize" Value="13"/>
	<Setter Property="Padding" Value="8,6"/>
	<Setter Property="Template">
		<Setter.Value>
			<ControlTemplate TargetType="PasswordBox">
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
<Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource Btn}">
	<Setter Property="Padding" Value="10,5"/>
	<Setter Property="FontSize" Value="12"/>
	<Setter Property="Margin" Value="0,0,6,6"/>
</Style>
'@
$SL_STYLES = $STYLES + $ROW_STYLE

$SL_XAML = @"
<Window $NS Title="iPhone: подпись своим Apple ID" Width="1060" Height="720" MinWidth="900" MinHeight="580"
		Background="#0E0E10" FontFamily="Segoe UI" FontSize="13" AllowDrop="True"
		WindowStartupLocation="CenterOwner" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
	<Window.Resources>$SL_STYLES</Window.Resources>
	<Grid Background="{StaticResource Bg}">
		<Grid Margin="16">
			<Grid.ColumnDefinitions><ColumnDefinition Width="310"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

			<ScrollViewer VerticalScrollBarVisibility="Auto">
			<StackPanel>
				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="12" Margin="0,0,0,12">
					<StackPanel>
						<TextBlock Style="{StaticResource Caption}" Text="APPLE ID" Margin="0,0,0,6"/>
						<TextBlock x:Name="AccEmpty" Text="Пока ни одного. Бесплатный Apple ID подойдёт, лучше не основной." Foreground="{StaticResource Dim2}" TextWrapping="Wrap" FontSize="12" Margin="0,0,0,8"/>
						<ListBox x:Name="Accounts" Style="{StaticResource List}" MaxHeight="130"/>
						<WrapPanel Margin="0,8,0,0">
							<Button x:Name="AccAdd" Style="{StaticResource Small}" Content="Добавить"/>
							<Button x:Name="AccDefault" Style="{StaticResource Small}" Content="Основной" ToolTip="Брать этот аккаунт, когда не выбран другой (и для автопродления)"/>
							<Button x:Name="AccCheck" Style="{StaticResource Small}" Content="Войти" ToolTip="Проверить пароль и 2FA, ничего не ставя"/>
							<Button x:Name="AccRemove" Style="{StaticResource Small}" Content="Забыть"/>
						</WrapPanel>
					</StackPanel>
				</Border>

				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="12" Margin="0,0,0,12">
					<StackPanel>
						<Grid Margin="0,0,0,6">
							<TextBlock Style="{StaticResource Caption}" Text="ТЕЛЕФОН"/>
							<Button x:Name="DevRefresh" Style="{StaticResource Ghost}" Content="обновить" HorizontalAlignment="Right" Padding="4,0" FontSize="11"/>
						</Grid>
						<TextBlock x:Name="DevEmpty" Text="Подключи iPhone кабелем, разблокируй и нажми «Доверять»" Foreground="{StaticResource Dim2}" TextWrapping="Wrap" FontSize="12"/>
						<ListBox x:Name="Devices" Style="{StaticResource List}" MaxHeight="96"/>
						<WrapPanel Margin="0,8,0,0">
							<Button x:Name="DevInfo" Style="{StaticResource Small}" Content="Инфо"/>
							<Button x:Name="DevApps" Style="{StaticResource Small}" Content="Приложения" ToolTip="Поставленные не из App Store: удалить, вытащить документы, положить pairing-файл"/>
							<Button x:Name="DevProfiles" Style="{StaticResource Small}" Content="Профили"/>
							<Button x:Name="DevMode" Style="{StaticResource Small}" Content="Режим разработчика" ToolTip="Нужен на iOS 16+. Кнопка покажет переключатель в Настройках"/>
							<Button x:Name="DevShot" Style="{StaticResource Small}" Content="Скриншот"/>
							<Button x:Name="DevPair" Style="{StaticResource Small}" Content="Pairing-файл" ToolTip="Сохранить файл сопряжения (для SideStore, StikDebug и т.п.)"/>
							<Button x:Name="DevBattery" Style="{StaticResource Small}" Content="Батарея"/>
						</WrapPanel>
					</StackPanel>
				</Border>

				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="12" Margin="0,0,0,12">
					<StackPanel>
						<Grid Margin="0,0,0,6">
							<TextBlock Style="{StaticResource Caption}" Text="ANISETTE"/>
							<Button x:Name="AniPing" Style="{StaticResource Ghost}" Content="пинг" HorizontalAlignment="Right" Padding="4,0" FontSize="11"/>
						</Grid>
						<TextBlock Text="Сервер, через который идёт вход в Apple. Если вход падает с -36607, выбери другой или сбрось." Foreground="{StaticResource Dim2}" TextWrapping="Wrap" FontSize="12" Margin="0,0,0,6"/>
						<ListBox x:Name="Anisette" Style="{StaticResource List}" MaxHeight="150"/>
						<WrapPanel Margin="0,8,0,0">
							<Button x:Name="AniCustom" Style="{StaticResource Small}" Content="Свой адрес…"/>
							<Button x:Name="AniReset" Style="{StaticResource Small}" Content="Сбросить"/>
						</WrapPanel>
					</StackPanel>
				</Border>

				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="12">
					<StackPanel>
						<TextBlock Style="{StaticResource Caption}" Text="ПОДПИСИ" Margin="0,0,0,6"/>
						<TextBlock Text="На бесплатном аккаунте приложения живут 7 дней. Продлевать можно в любой момент." Foreground="{StaticResource Dim2}" TextWrapping="Wrap" FontSize="12" Margin="0,0,0,8"/>
						<WrapPanel>
							<Button x:Name="MyApps" Style="{StaticResource Small}" Content="Мои приложения"/>
							<Button x:Name="RefreshAll" Style="{StaticResource Small}" Content="Продлить что истекает"/>
							<Button x:Name="Schedule" Style="{StaticResource Small}" Content="Автопродление"/>
							<Button x:Name="Certs" Style="{StaticResource Small}" Content="Сертификаты"/>
							<Button x:Name="AppIds" Style="{StaticResource Small}" Content="App ID"/>
						</WrapPanel>
					</StackPanel>
				</Border>
			</StackPanel>
			</ScrollViewer>

			<Grid Grid.Column="2">
				<Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="12"/><RowDefinition Height="*"/></Grid.RowDefinitions>
				<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="14">
					<StackPanel>
						<TextBlock Style="{StaticResource Caption}" Text="ПРИЛОЖЕНИЕ" Margin="0,0,0,6"/>
						<Grid Margin="0,0,0,10">
							<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
							<TextBox x:Name="Src" ToolTip=".ipa, папка .app или ссылка https://… Файл можно перетащить в окно"/>
							<Button x:Name="SrcBrowse" Grid.Column="1" Style="{StaticResource Btn}" Content="Обзор…" Margin="8,0,0,0"/>
						</Grid>
						<Grid>
							<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
							<Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
							<TextBlock Grid.Row="0" Text="Название под иконкой" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,3"/>
							<TextBox Grid.Row="1" x:Name="PName" Margin="0,0,0,8"/>
							<TextBlock Grid.Row="0" Grid.Column="2" Text="Bundle id" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,3"/>
							<TextBox Grid.Row="1" Grid.Column="2" x:Name="PBid" Margin="0,0,0,8" ToolTip="Пусто: как в .ipa. Расширения переименуются вместе с ним"/>
							<TextBlock Grid.Row="2" Text="Иконка (PNG или JPEG)" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,3"/>
							<Grid Grid.Row="3" Margin="0,0,0,8">
								<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
								<TextBox x:Name="PIcon"/>
								<Button x:Name="PIconBrowse" Grid.Column="1" Style="{StaticResource Btn}" Content="…" Margin="6,0,0,0" Padding="10,6"/>
							</Grid>
							<TextBlock Grid.Row="2" Grid.Column="2" Text="Твики: .dylib, .framework, .deb" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,3"/>
							<Grid Grid.Row="3" Grid.Column="2" Margin="0,0,0,8">
								<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
								<TextBox x:Name="PInject" ToolTip="Несколько файлов через ;"/>
								<Button x:Name="PInjectBrowse" Grid.Column="1" Style="{StaticResource Btn}" Content="…" Margin="6,0,0,0" Padding="10,6"/>
							</Grid>
							<Grid Grid.Row="4" Margin="0,0,0,3">
								<Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/></Grid.ColumnDefinitions>
								<TextBlock Text="Мин. iOS" Foreground="{StaticResource Dim}" FontSize="12"/>
								<TextBlock Grid.Column="2" Text="Версия" Foreground="{StaticResource Dim}" FontSize="12"/>
							</Grid>
							<Grid Grid.Row="5" Margin="0,0,0,8">
								<Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="8"/><ColumnDefinition/></Grid.ColumnDefinitions>
								<TextBox x:Name="PMinOs" ToolTip="Понизить MinimumOSVersion, например 14.0"/>
								<TextBox Grid.Column="2" x:Name="PVer"/>
							</Grid>
							<TextBlock Grid.Row="4" Grid.Column="2" Text="Вторая копия рядом (метка)" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,3"/>
							<TextBox Grid.Row="5" Grid.Column="2" x:Name="PClone" Margin="0,0,0,8" ToolTip="Например 2: bundle id получит .2, название тоже. Оригинал останется"/>
						</Grid>
						<WrapPanel Margin="0,2,0,8">
							<ToggleButton x:Name="ORmExt" Style="{StaticResource Chip}" Content="без расширений" ToolTip="Убрать виджеты и прочие расширения: каждое съедает App ID (их 10 в неделю)"/>
							<ToggleButton x:Name="ORmWatch" Style="{StaticResource Chip}" Content="без Watch"/>
							<ToggleButton x:Name="OAnyDev" Style="{StaticResource Chip}" Content="на любую модель" ToolTip="Убрать UISupportedDevices"/>
							<ToggleButton x:Name="OFiles" Style="{StaticResource Chip}" Content="видно в «Файлах»"/>
							<ToggleButton x:Name="OMem" Style="{StaticResource Chip}" Content="больше памяти" ToolTip="Entitlement increased-memory-limit: эмуляторы, тяжёлые игры"/>
							<ToggleButton x:Name="ORevoke" Style="{StaticResource Chip}" Content="старый сертификат отозвать сам" ToolTip="Когда оба сертификата заняты, отозвать старший без вопроса"/>
							<ToggleButton x:Name="OForce" Style="{StaticResource Chip}" Content="ставить несмотря на проверку"/>
						</WrapPanel>
						<WrapPanel>
							<Button x:Name="Install" Style="{StaticResource Primary}" Content="Подписать и поставить" Padding="16,8" Margin="0,0,8,6"/>
							<Button x:Name="SignTo" Style="{StaticResource Btn}" Content="Подписать в файл" Margin="0,0,8,6"/>
							<Button x:Name="PatchTo" Style="{StaticResource Btn}" Content="Только изменить" Margin="0,0,8,6" ToolTip="Сохранить .ipa с изменениями, без подписи"/>
							<Button x:Name="Check" Style="{StaticResource Btn}" Content="Проверить" Margin="0,0,8,6" ToolTip="Зашифрован ли, arm64, минимальная iOS, что внутри"/>
							<Button x:Name="SideStore" Style="{StaticResource Btn}" Content="SideStore" Margin="0,0,8,6" ToolTip="Скачать и поставить SideStore вместе с pairing-файлом"/>
							<Button x:Name="LiveC" Style="{StaticResource Btn}" Content="LiveContainer" Margin="0,0,8,6" ToolTip="LiveContainer со встроенным SideStore: обходит лимит в 3 приложения"/>
						</WrapPanel>
					</StackPanel>
				</Border>

				<Border Grid.Row="2" Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10">
					<Grid>
						<Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
						<Grid Margin="14,8,8,6">
							<TextBlock x:Name="SlStatus" Text="Готово" Foreground="{StaticResource Dim}" FontSize="12" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,180,0"/>
							<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
								<Button x:Name="SlStop" Style="{StaticResource Danger}" Content="Стоп" IsEnabled="False" Margin="0,0,6,0"/>
								<Button x:Name="SlCopy" Style="{StaticResource Ghost}" Content="Копировать"/>
								<Button x:Name="SlClear" Style="{StaticResource Ghost}" Content="Очистить"/>
							</StackPanel>
						</Grid>
						<ProgressBar x:Name="SlProgress" Grid.Row="1" Height="2" Minimum="0" Maximum="100" BorderThickness="0" Background="Transparent" Foreground="{StaticResource Acc}"/>
						<TextBox x:Name="SlLog" Grid.Row="2" IsReadOnly="True" Background="Transparent" BorderThickness="0" Padding="14,10"
								FontFamily="Cascadia Mono, Consolas" FontSize="12" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" VerticalContentAlignment="Top"/>
					</Grid>
				</Border>
			</Grid>
		</Grid>
	</Grid>
</Window>
"@

# ---------------------------------------------------------------- маленькие диалоги
function New-SlDialog([string]$Title, [string]$Body, [int]$Width = 440) {
	$x = @"
<Window $NS Title="$Title" Width="$Width" SizeToContent="Height" ResizeMode="NoResize" Background="#0E0E10"
		FontFamily="Segoe UI" FontSize="13" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
	<Window.Resources>$SL_STYLES</Window.Resources>
	<Border Background="{StaticResource Bg}" Padding="20,18,20,18"><StackPanel>$Body</StackPanel></Border>
</Window>
"@
	$d = New-Win $x
	$d.Owner = $script:slWin
	$d
}

function Esc-Xml([string]$s) { [Security.SecurityElement]::Escape($s) }

# текст или пароль; $null — отмена
function Ask-SlText([string]$Title, [string]$Text, [switch]$Password, [string]$Default = '') {
	$field = if ($Password) { '<PasswordBox x:Name="F" Margin="0,0,0,16"/>' } else { '<TextBox x:Name="F" Margin="0,0,0,16"/>' }
	$d = New-SlDialog $Title @"
<TextBlock Text="$(Esc-Xml $Text)" TextWrapping="Wrap" Margin="0,0,0,10"/>
$field
<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
	<Button x:Name="No" Style="{StaticResource Btn}" Content="Отмена" Margin="0,0,8,0" IsCancel="True"/>
	<Button x:Name="Ok" Style="{StaticResource Primary}" Content="Дальше" IsDefault="True"/>
</StackPanel>
"@
	$f = $d.FindName('F')
	if (-not $Password) { $f.Text = $Default; $f.SelectAll() }
	$d.FindName('Ok').Add_Click({ $d.DialogResult = $true }.GetNewClosure())
	$d.Add_ContentRendered({ $f.Focus() | Out-Null }.GetNewClosure())
	if (-not $d.ShowDialog()) { return $null }
	if ($Password) { $f.Password } else { $f.Text.Trim() }
}

# 2FA: возвращает строку для ipasl (код, sms:<id>, devices, resend, abort)
function Ask-Sl2fa($p) {
	$hint = if ($p.sms -or $p.unknown) { 'Код придёт по SMS. Можно выбрать другой номер.' } else { 'Код показан на твоём iPhone, iPad или Mac. Если не пришёл, попроси SMS.' }
	$err = if ($p.lastError) { "<TextBlock Text=`"$(Esc-Xml $p.lastError)`" Foreground=`"{StaticResource Red}`" TextWrapping=`"Wrap`" Margin=`"0,0,0,8`"/>" } else { '' }
	$d = New-SlDialog 'Код Apple ID' @"
$err
<TextBlock Text="$(Esc-Xml $hint)" TextWrapping="Wrap" Margin="0,0,0,10"/>
<TextBox x:Name="Code" FontSize="20" Margin="0,0,0,12" HorizontalContentAlignment="Center"/>
<TextBlock x:Name="NumCap" Text="Номера телефона" Foreground="{StaticResource Dim}" FontSize="12" Margin="0,0,0,4"/>
<ListBox x:Name="Nums" Style="{StaticResource List}" MaxHeight="110" Margin="0,0,0,10"/>
<WrapPanel Margin="0,0,0,12">
	<Button x:Name="Sms" Style="{StaticResource Small}" Content="SMS на выбранный"/>
	<Button x:Name="Push" Style="{StaticResource Small}" Content="На мои устройства"/>
	<Button x:Name="Again" Style="{StaticResource Small}" Content="Прислать ещё раз"/>
</WrapPanel>
<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
	<Button x:Name="No" Style="{StaticResource Btn}" Content="Отмена" Margin="0,0,8,0" IsCancel="True"/>
	<Button x:Name="Ok" Style="{StaticResource Primary}" Content="Войти" IsDefault="True"/>
</StackPanel>
"@
	$r = @{ v = 'abort' }
	$code = $d.FindName('Code'); $nums = $d.FindName('Nums')
	foreach ($n in @($p.numbers)) {
		if (-not $n) { continue }
		$it = New-Object IpabGui.RecentItem
		$it.Name = $n.numberWithDialCode; $it.Path = if ($n.id -eq $p.selectedNumberId) { 'код отправлен сюда' } else { '' }; $it.Key = "$($n.id)"
		[void]$nums.Items.Add($it)
		if ($n.id -eq $p.selectedNumberId) { $nums.SelectedItem = $it }
	}
	if (-not $nums.Items.Count) { $nums.Visibility = 'Collapsed'; $d.FindName('NumCap').Visibility = 'Collapsed'; $d.FindName('Sms').Content = 'Прислать SMS' }
	$d.FindName('Ok').Add_Click({ $r.v = ($code.Text -replace '\D', ''); if ($r.v) { $d.DialogResult = $true } }.GetNewClosure())
	$d.FindName('Sms').Add_Click({ $r.v = if ($nums.SelectedItem) { "sms:$($nums.SelectedItem.Key)" } else { 'sms' }; $d.DialogResult = $true }.GetNewClosure())
	$d.FindName('Push').Add_Click({ $r.v = 'devices'; $d.DialogResult = $true }.GetNewClosure())
	$d.FindName('Again').Add_Click({ $r.v = 'resend'; $d.DialogResult = $true }.GetNewClosure())
	$d.Add_ContentRendered({ $code.Focus() | Out-Null }.GetNewClosure())
	if (-not $d.ShowDialog()) { return 'abort' }
	$r.v
}

# список с действиями. Items: RecentItem (Name, Path, Key). Возвращает @{ Action; Items } или $null
function Pick-SlItems([string]$Title, [string]$Hint, [object[]]$Items, [string[]]$Actions, [switch]$Multi) {
	$btns = ($Actions | ForEach-Object -Begin { $i = 0 } -Process { "<Button x:Name=`"A$i`" Style=`"{StaticResource Btn}`" Content=`"$(Esc-Xml $_)`" Margin=`"0,0,8,0`"/>"; $i++ }) -join "`n"
	$d = New-SlDialog $Title @"
<TextBlock Text="$(Esc-Xml $Hint)" Foreground="{StaticResource Dim}" TextWrapping="Wrap" Margin="0,0,0,10"/>
<Border Background="{StaticResource Panel}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="8" Padding="6" Margin="0,0,0,14">
	<ListBox x:Name="L" Style="{StaticResource List}" Height="300"/>
</Border>
<DockPanel LastChildFill="False">
	<StackPanel Orientation="Horizontal" DockPanel.Dock="Left">$btns</StackPanel>
	<Button x:Name="No" DockPanel.Dock="Right" Style="{StaticResource Ghost}" Content="Закрыть" IsCancel="True"/>
</DockPanel>
"@ 620
	$l = $d.FindName('L')
	$l.SelectionMode = if ($Multi) { 'Extended' } else { 'Single' }
	foreach ($it in $Items) { [void]$l.Items.Add($it) }
	$r = @{ a = $null }
	for ($i = 0; $i -lt $Actions.Count; $i++) {
		$name = $Actions[$i]
		$d.FindName("A$i").Add_Click({ $r.a = $name; $d.DialogResult = $true }.GetNewClosure())
	}
	if (-not $d.ShowDialog()) { return $null }
	@{ Action = $r.a; Items = @($l.SelectedItems) }
}

function New-SlItem([string]$Name, [string]$Sub, [string]$Key) {
	$it = New-Object IpabGui.RecentItem
	$it.Name = $Name; $it.Path = $Sub; $it.Key = $Key
	$it
}

function Format-SlTime($t) {
	if (-not $t) { return '—' }
	$d = [DateTimeOffset]::FromUnixTimeSeconds([long]$t).LocalDateTime
	$left = $d - (Get-Date)
	$s = $d.ToString('dd.MM HH:mm')
	if ($left.TotalSeconds -lt 0) { "$s, истекло" }
	elseif ($left.TotalDays -ge 1) { "$s, ещё $([int][Math]::Floor($left.TotalDays)) дн." }
	else { "$s, ещё $([int][Math]::Floor($left.TotalHours)) ч" }
}

function Save-SlFile([string]$Title, [string]$Filter, [string]$Name) {
	$dlg = New-Object Microsoft.Win32.SaveFileDialog
	$dlg.Title = $Title; $dlg.Filter = $Filter; $dlg.FileName = $Name
	if ($dlg.ShowDialog($script:slWin)) { return $dlg.FileName }
	$null
}

# ---------------------------------------------------------------- запуск ipasl
$script:slRunner = $null
$script:slQueue = New-Object Collections.Queue
$script:slSw = New-Object Diagnostics.Stopwatch

function Add-SlLine([string]$s) {
	$b = $script:sl.SlLog
	$atEnd = $b.VerticalOffset + $b.ViewportHeight -ge $b.ExtentHeight - 4
	if ($b.Text.Length -gt 400000) { $b.Text = $b.Text.Substring(200000) }
	$b.AppendText($s + "`r`n")
	if ($atEnd) { $b.ScrollToEnd() }
}

# A — аргументы после глобальных. Opt: NoAccount, NoDevice. OnData получает data при ok
function Run-Sl([string[]]$A, [string]$What, [scriptblock]$OnData = $null, [switch]$NoAccount, [switch]$NoDevice, [switch]$Quiet, $Arg = $null) {
	if ($script:slRunner) { $script:slQueue.Enqueue(@{ A = $A; What = $What; OnData = $OnData; NoAccount = $NoAccount; NoDevice = $NoDevice; Quiet = $Quiet; Arg = $Arg }); return }
	$g = @('--json')
	$acc = $script:sl.Accounts.SelectedItem
	if ($acc -and -not $NoAccount) { $g += '-a', $acc.Key }
	$dev = $script:sl.Devices.SelectedItem
	if ($dev -and -not $NoDevice) { $g += '-u', $dev.Key }
	$all = $g + $A
	$line = ($all | ForEach-Object { Quote-Arg $_ }) -join ' '
	if (-not $Quiet) { Add-SlLine ('› ipasl ' + (($A | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')) }
	$r = New-Object IpabGui.Runner
	$r.Stdin = $true
	try { $r.Start($script:slExe, $line, $PSScriptRoot) } catch { Add-SlLine "не запустить ipasl: $($_.Exception.Message)"; return }
	$script:slRunner = $r
	$script:slWhat = $What; $script:slOnData = $OnData; $script:slArg = $Arg; $script:slData = $null; $script:slErr = $null; $script:slQuiet = [bool]$Quiet
	$script:sl.SlProgress.IsIndeterminate = $true
	$script:sl.SlStatus.Text = "$What…"
	$script:sl.SlStop.IsEnabled = $true
	$script:slSw.Restart()
	$script:slTimer.Start()
}

function On-SlEvent($e) {
	$r = $script:slRunner
	switch ($e.event) {
		'log' { Add-SlLine "  $($e.message)" }
		'progress' {
			$script:sl.SlProgress.IsIndeterminate = $false
			$script:sl.SlProgress.Value = [double]$e.percent
			$script:sl.SlStatus.Text = "$($script:slWhat): $($e.stage) $([int]$e.percent)%"
		}
		'password_required' {
			$p = Ask-SlText 'Пароль Apple ID' "Пароль от $($e.email). Его увидит только Apple: ipasl сохранит его зашифрованным для этого пользователя Windows." -Password
			if ($null -eq $p) { $p = '' ; Add-SlLine '  отменено' }
			$r.Send($p)
			$p = $null
		}
		'2fa_required' { $r.Send((Ask-Sl2fa $e)) }
		'max_certs' {
			$items = @($e.certs | ForEach-Object { New-SlItem "$($_.machine) · $($_.name)" "серийный $($_.serial), до $(Format-SlTime $_.expires)" $_.serial })
			$res = Pick-SlItems 'Оба сертификата заняты' 'На бесплатном аккаунте их два. Отозванный сертификат сломает приложения, подписанные им (например, на другом компьютере), пока их не продлят.' $items @('Отозвать выбранный') -Multi
			if ($res -and $res.Items.Count) { $r.Send((@($res.Items | ForEach-Object { $_.Key }) -join ',')) } else { $r.Send('') }
		}
		'app_info' { Add-SlLine "  $($e.name) $($e.version)  ($($e.bundle_id))" }
		'syslog' { Add-SlLine $e.line }
		default { Add-SlLine "  $(ConvertTo-Json $e -Compress -Depth 4)" }
	}
}

function On-SlLine([string]$s) {
	if ($s.StartsWith('{')) {
		$o = $null
		try { $o = $s | ConvertFrom-Json } catch { }
		if ($o) {
			if ($o.PSObject.Properties['event']) {
				$script:slTimer.Stop()
				try { On-SlEvent $o } finally { $script:slTimer.Start() }
				return
			}
			if ($o.PSObject.Properties['ok']) {
				if ($o.ok) { $script:slData = $o.data } else {
					$script:slErr = $o.error; Add-SlLine "ошибка: $($o.error)"
					$tip = switch -Regex ($o.error) {
						"device service|usbmux" { 'по-русски: нет службы Apple для USB. Поставь iTunes с apple.com или «Apple Devices» из Microsoft Store, подключи телефон и нажми «Доверять».' }
						'-36607|-45061|anisette' { 'по-русски: Apple не принял anisette. Выбери другой сервер слева или нажми «Сбросить».' }
						'0xe8008015|A valid provisioning profile' { 'по-русски: профиль не подошёл. Обычно помогает «Продлить» или перезагрузка телефона.' }
						'Developer Mode|developer mode' { 'по-русски: включи режим разработчика: кнопка «Режим разработчика» слева.' }
						default { $null }
					}
					if ($tip) { Add-SlLine "  $tip" }
				}
				return
			}
		}
	}
	if ($s.Trim()) { Add-SlLine $s }
}

function Show-SlData($d) {
	if ($null -eq $d) { return }
	if ($d -is [string] -or $d -is [ValueType]) { Add-SlLine "  $d"; return }
	$rows = @($d)
	foreach ($x in $rows) {
		if ($x -is [Management.Automation.PSCustomObject]) {
			$parts = foreach ($p in $x.PSObject.Properties) {
				$v = $p.Value
				if ($null -eq $v -or "$v" -eq '') { continue }
				if ($p.Name -match '(^|_)(expires|installed_at|expires_at)$' -and $v -is [ValueType]) { $v = Format-SlTime $v }
				elseif ($v -is [Array] -or $v -is [Management.Automation.PSCustomObject]) { $v = ConvertTo-Json $v -Compress -Depth 3 }
				"$($p.Name): $v"
			}
			Add-SlLine ('  ' + ($parts -join '  ·  '))
		} else { Add-SlLine "  $x" }
	}
}

function Init-SlTimer {
	$script:slTimer = New-Object Windows.Threading.DispatcherTimer
	$script:slTimer.Interval = [TimeSpan]::FromMilliseconds(60)
	$script:slTimer.Add_Tick({
		$r = $script:slRunner
		if (-not $r) { $script:slTimer.Stop(); return }
		$fin = $r.Done
		$l = $null; $n = 0
		while ($n -lt 300 -and $script:slRunner -and $r.Lines.TryDequeue([ref]$l)) { On-SlLine $l; $n++ }
		if (-not $fin) { return }
		if (-not $r.Lines.IsEmpty) { return }
		$script:slTimer.Stop()
		$script:slRunner = $null
		$t = '{0:0.0}' -f $script:slSw.Elapsed.TotalSeconds
		$script:sl.SlProgress.IsIndeterminate = $false
		$script:sl.SlStop.IsEnabled = $false
		if ($r.Killed) { $script:sl.SlStatus.Text = "Остановлено ($t с)"; $script:sl.SlProgress.Value = 0; $script:slQueue.Clear() }
		elseif ($r.Code -eq 0 -or ($r.Code -eq 3 -and $null -ne $script:slData)) {
			$script:sl.SlProgress.Value = 100
			$script:sl.SlStatus.Text = "$($script:slWhat): готово за $t с"
			$cb = $script:slOnData
			if ($cb) { & $cb $script:slData $script:slArg } elseif (-not $script:slQuiet) { Show-SlData $script:slData }
		} else {
			$script:sl.SlProgress.Value = 0
			$script:sl.SlStatus.Text = "$($script:slWhat): не вышло"
			if (-not $script:slErr -and $r.Code -ne 2) { Add-SlLine "код выхода $($r.Code)" }
			if (-not $script:slWin.IsActive) { try { [Media.SystemSounds]::Exclamation.Play() } catch { } }
		}
		if ($script:slQueue.Count) {
			$q = $script:slQueue.Dequeue()
			Run-Sl $q.A $q.What $q.OnData -NoAccount:$q.NoAccount -NoDevice:$q.NoDevice -Quiet:$q.Quiet -Arg $q.Arg
		}
	})
}

# ---------------------------------------------------------------- заполнение списков
function Load-SlAccounts([string]$Select = '') {
	Run-Sl @('account', 'list') 'Аккаунты' {
		param($d, $Select)
		$l = $script:sl.Accounts
		$keep = if ($Select) { $Select } elseif ($l.SelectedItem) { $l.SelectedItem.Key } else { '' }
		$l.Items.Clear()
		foreach ($a in @($d)) {
			if (-not $a) { continue }
			$sub = @(); if ($a.default) { $sub += 'основной' }; $sub += if ($a.password_saved) { 'пароль сохранён' } else { 'пароль спросит' }; if ($a.team) { $sub += "команда $($a.team)" }
			$it = New-SlItem $a.email ($sub -join ' · ') $a.email
			[void]$l.Items.Add($it)
			if ($a.email -eq $keep -or (-not $keep -and $a.default)) { $l.SelectedItem = $it }
		}
		if (-not $l.SelectedItem -and $l.Items.Count) { $l.SelectedIndex = 0 }
		$script:sl.AccEmpty.Visibility = if ($l.Items.Count) { 'Collapsed' } else { 'Visible' }
	} -NoAccount -NoDevice -Quiet -Arg $Select
}

function Load-SlDevices {
	$script:sl.Devices.Items.Clear()
	$script:sl.DevEmpty.Visibility = 'Visible'
	Run-Sl @('devices') 'Поиск телефона' {
		param($d)
		$l = $script:sl.Devices
		foreach ($x in @($d)) {
			if (-not $x) { continue }
			$link = if ($x.connection -match 'net|wifi') { 'Wi-Fi' } else { 'USB' }
			[void]$l.Items.Add((New-SlItem $x.name "iOS $($x.version) · $($x.model) · $link" $x.udid))
		}
		if ($l.Items.Count) { $l.SelectedIndex = 0 }
		$script:sl.DevEmpty.Visibility = if ($l.Items.Count) { 'Collapsed' } else { 'Visible' }
	} -NoAccount -NoDevice -Quiet
}

function Load-SlAnisette {
	Run-Sl @('anisette', 'list') 'Пинг anisette' {
		param($d)
		$l = $script:sl.Anisette
		$script:slAniFill = $true
		$l.Items.Clear()
		$auto = New-SlItem 'Самый быстрый' 'выбирать при каждом входе' 'auto'
		[void]$l.Items.Add($auto)
		$any = $false
		foreach ($x in @($d)) {
			if (-not $x) { continue }
			$ping = if ($x.error) { 'не отвечает' } else { "$($x.ms) мс" }
			$it = New-SlItem ($x.url -replace '^https?://', '') "$($x.about) · $ping" $x.url
			[void]$l.Items.Add($it)
			if ($x.current) { $l.SelectedItem = $it; $any = $true }
		}
		if (-not $any) { $l.SelectedItem = $auto }
		$script:slAniFill = $false
	} -NoAccount -NoDevice -Quiet
}

# ---------------------------------------------------------------- флаги патча
function Get-SlPatchArgs {
	$s = $script:sl
	$a = @()
	if ($s.PName.Text.Trim()) { $a += '--name', $s.PName.Text.Trim() }
	if ($s.PBid.Text.Trim()) { $a += '--bundle-id', $s.PBid.Text.Trim() }
	if ($s.PIcon.Text.Trim()) { $a += '--icon', $s.PIcon.Text.Trim() }
	foreach ($f in ($s.PInject.Text -split ';')) { if ($f.Trim()) { $a += '--inject', $f.Trim() } }
	if ($s.PMinOs.Text.Trim()) { $a += '--min-os', $s.PMinOs.Text.Trim() }
	if ($s.PVer.Text.Trim()) { $a += '--set-version', $s.PVer.Text.Trim() }
	if ($s.PClone.Text.Trim()) { $a += '--clone', $s.PClone.Text.Trim() }
	if ($s.ORmExt.IsChecked) { $a += '--remove-extensions' }
	if ($s.ORmWatch.IsChecked) { $a += '--remove-watch' }
	if ($s.OAnyDev.IsChecked) { $a += '--remove-supported-devices' }
	if ($s.OFiles.IsChecked) { $a += '--file-sharing' }
	if ($s.OMem.IsChecked) { $a += '--increased-memory' }
	$a
}
function Get-SlInstallArgs {
	$a = Get-SlPatchArgs
	if ($script:sl.ORevoke.IsChecked) { $a += '--revoke-oldest' }
	if ($script:sl.OForce.IsChecked) { $a += '--force' }
	$a
}
function Get-SlSrc {
	$v = $script:sl.Src.Text.Trim().Trim('"')
	if (-not $v) { Add-SlLine 'сначала выбери .ipa или вставь ссылку'; return $null }
	$v
}

function Need-Account {
	if ($script:sl.Accounts.SelectedItem) { return $true }
	Add-SlLine 'нужен Apple ID: нажми «Добавить» слева'
	$false
}
function Need-Device {
	if ($script:sl.Devices.SelectedItem) { return $true }
	Add-SlLine 'телефон не найден: подключи кабелем, разблокируй, нажми «Доверять» и «обновить»'
	$false
}

# ---------------------------------------------------------------- окно
function Show-SideloadWindow([switch]$NoShow) {
	if ($script:slWin -and $script:slWin.IsLoaded) { $script:slWin.Activate() | Out-Null; return }
	$script:slExe = Find-Ipasl
	$w = New-Win $SL_XAML
	$w.Owner = $win
	try { $w.Icon = $win.Icon } catch { }
	$script:slWin = $w
	$s = @{}
	foreach ($n in 'AccEmpty', 'Accounts', 'AccAdd', 'AccDefault', 'AccCheck', 'AccRemove', 'DevRefresh', 'DevEmpty', 'Devices', 'DevInfo', 'DevApps', 'DevProfiles', 'DevMode',
		'DevShot', 'DevPair', 'DevBattery', 'AniPing', 'Anisette', 'AniCustom', 'AniReset', 'MyApps', 'RefreshAll', 'Schedule', 'Certs', 'AppIds',
		'Src', 'SrcBrowse', 'PName', 'PBid', 'PIcon', 'PIconBrowse', 'PInject', 'PInjectBrowse', 'PMinOs', 'PVer', 'PClone',
		'ORmExt', 'ORmWatch', 'OAnyDev', 'OFiles', 'OMem', 'ORevoke', 'OForce', 'Install', 'SignTo', 'PatchTo', 'Check', 'SideStore', 'LiveC',
		'SlStatus', 'SlStop', 'SlCopy', 'SlClear', 'SlProgress', 'SlLog') { $s[$n] = $w.FindName($n) }
	$script:sl = $s
	Init-SlTimer
	Restore-WinPlace $w 'sideload'
	if ($script:artifact -like '*.ipa') { $s.Src.Text = $script:artifact }

	if ($NoShow) { return $w }

	if (-not $script:slExe) {
		Add-SlLine 'Не найден ipasl.exe. Он лежит в релизе на GitHub, или его соберёт setup.cmd, если стоит Rust (cargo).'
		Add-SlLine 'Можно положить его рядом с ipab.ps1 или в toolchains\bin\.'
		foreach ($k in $s.Keys) { if ($s[$k] -is [Windows.Controls.Button]) { $s[$k].IsEnabled = $false } }
		$s.SlCopy.IsEnabled = $true; $s.SlClear.IsEnabled = $true
		$w.Show()
		return
	}

	# --- аккаунты
	$s.AccAdd.Add_Click({
		$e = Ask-SlText 'Добавить Apple ID' 'Почта Apple ID. Потом спрошу пароль и код 2FA.'
		if (-not $e) { return }
		Run-Sl @('account', 'add', $e) 'Вход в Apple ID' { param($d, $e) Add-SlLine '  аккаунт сохранён'; Load-SlAccounts $e } -NoAccount -Arg $e
	})
	$s.AccRemove.Add_Click({
		$a = $script:sl.Accounts.SelectedItem; if (-not $a) { return }
		$ok = [Windows.MessageBox]::Show($script:slWin, "Забыть $($a.Key) и его сохранённый пароль?`nСертификаты и приложения на телефоне не тронутся.", 'Забыть аккаунт', 'YesNo', 'Question')
		if ($ok -eq 'Yes') { Run-Sl @('account', 'remove', $a.Key) 'Удаление аккаунта' { Load-SlAccounts } -NoAccount }
	})
	$s.AccDefault.Add_Click({ $a = $script:sl.Accounts.SelectedItem; if ($a) { Run-Sl @('account', 'default', $a.Key) 'Основной аккаунт' { Load-SlAccounts } -NoAccount } })
	$s.AccCheck.Add_Click({ $a = $script:sl.Accounts.SelectedItem; if ($a) { Run-Sl @('account', 'check', $a.Key) 'Проверка входа' { param($d) Add-SlLine '  вход работает'; Show-SlData $d; Load-SlAccounts } -NoAccount } })

	# --- телефон
	$s.DevRefresh.Add_Click({ Load-SlDevices })
	$s.DevInfo.Add_Click({ if (Need-Device) { Run-Sl @('device', 'info') 'Сведения о телефоне' -NoAccount } })
	$s.DevBattery.Add_Click({ if (Need-Device) { Run-Sl @('device', 'battery') 'Батарея' -NoAccount } })
	$s.DevMode.Add_Click({ if (Need-Device) { Run-Sl @('device', 'devmode', 'reveal') 'Режим разработчика' { param($d) Show-SlData $d; Add-SlLine '  на телефоне: Настройки → Конфиденциальность и безопасность → Режим разработчика' } -NoAccount } })
	$s.DevShot.Add_Click({
		if (-not (Need-Device)) { return }
		$f = Save-SlFile 'Скриншот' 'PNG|*.png' "iphone-$(Get-Date -Format 'yyyyMMdd-HHmmss').png"
		if ($f) { Run-Sl @('device', 'screenshot', $f) 'Скриншот' { param($d, $f) Add-SlLine "  сохранено: $f" } -NoAccount -Arg $f }
	})
	$s.DevPair.Add_Click({
		if (-not (Need-Device)) { return }
		$f = Save-SlFile 'Pairing-файл' 'Pairing|*.mobiledevicepairing;*.plist' 'pairing.mobiledevicepairing'
		if ($f) { Run-Sl @('pairing', 'export', $f) 'Pairing-файл' { param($d, $f) Add-SlLine "  сохранено: $f" } -NoAccount -Arg $f }
	})
	$s.DevApps.Add_Click({
		if (-not (Need-Device)) { return }
		Run-Sl @('device', 'apps', '--sideloaded') 'Приложения на телефоне' {
			param($d)
			$items = @(@($d) | Where-Object { $_ } | ForEach-Object { New-SlItem "$($_.name) $($_.version)" $_.bundle_id $_.bundle_id })
			if (-not $items.Count) { Add-SlLine '  поставленных вручную приложений нет'; return }
			$r = Pick-SlItems 'Приложения не из App Store' 'Выбери приложение.' $items @('Удалить с телефона', 'Документы в папку', 'Положить pairing-файл')
			if (-not $r -or -not $r.Items.Count) { return }
			$id = $r.Items[0].Key
			switch ($r.Action) {
				'Удалить с телефона' {
					if ([Windows.MessageBox]::Show($script:slWin, "Удалить $($r.Items[0].Name) вместе с данными?", 'Удаление', 'YesNo', 'Warning') -eq 'Yes') { Run-Sl @('device', 'uninstall', $id) 'Удаление' -NoAccount }
				}
				'Документы в папку' {
					$dir = Pick-Folder 'Куда сохранить Documents' '' $script:slWin
					if ($dir) { Run-Sl @('device', 'backup-docs', $id, $dir) 'Копия документов' -NoAccount }
				}
				'Положить pairing-файл' { Run-Sl @('pairing', 'place', $id) 'Pairing-файл' -NoAccount }
			}
		} -NoAccount
	})
	$s.DevProfiles.Add_Click({
		if (-not (Need-Device)) { return }
		Run-Sl @('device', 'profiles') 'Профили' {
			param($d)
			$items = @(@($d) | Where-Object { $_ } | ForEach-Object { New-SlItem $_.name "$($_.app_id) · до $(Format-SlTime $_.expires)" $_.uuid })
			if (-not $items.Count) { Add-SlLine '  профилей нет'; return }
			$r = Pick-SlItems 'Профили на телефоне' 'Просроченные профили можно спокойно удалять.' $items @('Удалить выбранные', 'Удалить все просроченные') -Multi
			if (-not $r) { return }
			if ($r.Action -eq 'Удалить все просроченные') { Run-Sl @('device', 'clean-profiles') 'Чистка профилей' -NoAccount }
			else { foreach ($it in $r.Items) { Run-Sl @('device', 'rm-profile', $it.Key) "Удаление профиля" -NoAccount } }
		} -NoAccount
	})

	# --- anisette
	$s.AniPing.Add_Click({ Load-SlAnisette })
	$s.Anisette.Add_SelectionChanged({
		if ($script:slAniFill) { return }
		$it = $script:sl.Anisette.SelectedItem
		if ($it) { Run-Sl @('anisette', 'set', $it.Key) 'Anisette' { param($d, $u) Add-SlLine "  anisette: $u" } -NoAccount -NoDevice -Quiet -Arg $it.Key }
	})
	$s.AniCustom.Add_Click({
		$u = Ask-SlText 'Свой anisette-сервер' 'Адрес сервера, например https://ani.example.com' -Default 'https://'
		if ($u -and $u -ne 'https://') { Run-Sl @('anisette', 'set', $u) 'Anisette' { Load-SlAnisette } -NoAccount -NoDevice }
	})
	$s.AniReset.Add_Click({ Run-Sl @('anisette', 'reset') 'Сброс anisette' { Add-SlLine '  готово: при следующем входе будет новая личность' } -NoAccount -NoDevice })

	# --- подписи
	$s.MyApps.Add_Click({
		Run-Sl @('apps') 'Мои приложения' {
			param($d)
			$items = @(@($d) | Where-Object { $_ } | ForEach-Object { New-SlItem "$($_.name) $($_.version)" "$(Format-SlTime $_.expires_at) · $($_.device_name) · $($_.account)" $_.bundle_id })
			if (-not $items.Count) { Add-SlLine '  пока ничего не ставили через ipasl'; return }
			$r = Pick-SlItems 'Поставленные через ipasl' 'Продление переподписывает приложение тем же аккаунтом и с теми же изменениями (иконка, твики), данные остаются.' $items @('Продлить', 'Не следить') -Multi
			if (-not $r -or -not $r.Items.Count) { return }
			if ($r.Action -eq 'Продлить') { Run-Sl (@('refresh', '--all') + @($r.Items | ForEach-Object { $_.Key })) 'Продление' -NoAccount }
			else { foreach ($it in $r.Items) { Run-Sl @('apps', '--forget', $it.Key) 'Забыть' -NoAccount -NoDevice } }
		} -NoAccount -NoDevice
	})
	$s.RefreshAll.Add_Click({ Run-Sl @('refresh') 'Продление' -NoAccount })
	$s.Schedule.Add_Click({
		Run-Sl @('schedule', 'status') 'Автопродление' {
			param($d)
			Show-SlData $d
			$on = $d -and ($d.installed -or $d.enabled)
			$q = if ($on) { "Автопродление включено. Выключить?" } else { "Каждый день в 10:00 Windows будет запускать ipasl refresh: всё, что истекает в ближайшие 2 дня, переподпишется само, если телефон подключён или в той же Wi-Fi сети.`n`nВключить?" }
			if ([Windows.MessageBox]::Show($script:slWin, $q, 'Автопродление', 'YesNo', 'Question') -ne 'Yes') { return }
			if ($on) { Run-Sl @('schedule', 'remove') 'Автопродление' -NoAccount -NoDevice } else { Run-Sl @('schedule', 'install', '--at', '10:00') 'Автопродление' -NoAccount -NoDevice }
		} -NoAccount -NoDevice
	})
	$s.Certs.Add_Click({
		if (-not (Need-Account)) { return }
		Run-Sl @('certs', 'list') 'Сертификаты' {
			param($d)
			$items = @(@($d) | Where-Object { $_ } | ForEach-Object { New-SlItem "$($_.machine) · $($_.name)" "серийный $($_.serial) · до $(Format-SlTime $_.expires)" $_.serial })
			if (-not $items.Count) { Add-SlLine '  сертификатов нет, создастся при первой подписи'; return }
			$r = Pick-SlItems 'Сертификаты разработчика' 'Сертификат с этого компьютера помечен его именем. Отзыв ломает подписанные им приложения до продления.' $items @('Отозвать', 'Сохранить .p12')
			if (-not $r -or -not $r.Items.Count) { return }
			if ($r.Action -eq 'Отозвать') {
				if ([Windows.MessageBox]::Show($script:slWin, "Отозвать $($r.Items[0].Name)?", 'Сертификат', 'YesNo', 'Warning') -eq 'Yes') { Run-Sl @('certs', 'revoke', $r.Items[0].Key) 'Отзыв сертификата' }
			} else {
				$f = Save-SlFile 'Сертификат и ключ' 'PKCS#12|*.p12' 'ipasl.p12'
				if (-not $f) { return }
				$pw = Ask-SlText 'Пароль для .p12' 'Этим паролем будет закрыт файл .p12 (не пароль Apple ID). Можно оставить пустым.' -Password
				if ($null -eq $pw) { return }
				Run-Sl @('certs', 'export-p12', $f, '--p12-password', $pw) 'Экспорт .p12' { param($d, $f) Add-SlLine "  сохранено: $f" } -Quiet -Arg $f
			}
		}
	})
	$s.AppIds.Add_Click({
		if (-not (Need-Account)) { return }
		Run-Sl @('appids', 'list') 'App ID' {
			param($d)
			if ($null -ne $d.available) { Add-SlLine "  свободно App ID: $($d.available) из $($d.max) на эту неделю" }
			$items = @(@($d.app_ids) | Where-Object { $_ } | ForEach-Object { New-SlItem $_.name "$($_.identifier) · до $(Format-SlTime $_.expires)" $_.id })
			if (-not $items.Count) { Add-SlLine '  App ID пока нет'; return }
			$r = Pick-SlItems 'App ID' 'Удаление App ID не возвращает место в недельном лимите (это ограничение Apple), но убирает лишнее из списка.' $items @('Удалить', 'Скачать профиль')
			if (-not $r -or -not $r.Items.Count) { return }
			$id = $r.Items[0].Key
			if ($r.Action -eq 'Удалить') { Run-Sl @('appids', 'delete', $id) 'Удаление App ID' }
			else {
				$f = Save-SlFile 'Профиль' 'Provisioning profile|*.mobileprovision' "$($r.Items[0].Name).mobileprovision"
				if ($f) { Run-Sl @('appids', 'profile', $id, $f) 'Профиль' }
			}
		}
	})

	# --- приложение
	$s.SrcBrowse.Add_Click({ $p = Pick-File 'Какой .ipa подписать' 'iOS-приложение|*.ipa;*.tipa|Все файлы|*.*'; if ($p) { $script:sl.Src.Text = $p } })
	$s.PIconBrowse.Add_Click({ $p = Pick-File 'Картинка для иконки' 'Картинки|*.png;*.jpg;*.jpeg|Все файлы|*.*'; if ($p) { $script:sl.PIcon.Text = $p } })
	$s.PInjectBrowse.Add_Click({
		$dlg = New-Object Microsoft.Win32.OpenFileDialog
		$dlg.Title = 'Твики'; $dlg.Filter = 'Твики|*.dylib;*.deb|Все файлы|*.*'; $dlg.Multiselect = $true
		if ($dlg.ShowDialog($script:slWin)) {
			$cur = @($script:sl.PInject.Text -split ';' | Where-Object { $_.Trim() })
			$script:sl.PInject.Text = (@($cur) + @($dlg.FileNames)) -join ';'
		}
	})
	$s.Install.Add_Click({
		$src = Get-SlSrc; if (-not $src) { return }
		if (-not (Need-Account) -or -not (Need-Device)) { return }
		Run-Sl (@('install', $src) + (Get-SlInstallArgs)) 'Установка' { param($d) Show-SlData $d; Add-SlLine '  готово. Если iOS ругается на разработчика: Настройки → Основные → VPN и управление устройством' }
	})
	$s.SignTo.Add_Click({
		$src = Get-SlSrc; if (-not $src) { return }
		if (-not (Need-Account)) { return }
		$base = [IO.Path]::GetFileNameWithoutExtension(($src -split '[\\/?]' | Where-Object { $_ -like '*.ipa' } | Select-Object -Last 1))
		if (-not $base) { $base = 'app' }
		$f = Save-SlFile 'Куда сохранить подписанный .ipa' 'IPA|*.ipa' "$base-signed.ipa"
		if (-not $f) { return }
		$a = @('sign', $src, '-o', $f) + (Get-SlInstallArgs)
		if ($script:sl.Devices.SelectedItem) { $a += '--for-device' }
		Run-Sl $a 'Подпись' { param($d) Show-SlData $d }
	})
	$s.PatchTo.Add_Click({
		$src = Get-SlSrc; if (-not $src) { return }
		$f = Save-SlFile 'Куда сохранить изменённый .ipa' 'IPA|*.ipa' 'patched.ipa'
		if ($f) { Run-Sl (@('patch', $src, '-o', $f) + (Get-SlPatchArgs)) 'Изменение .ipa' -NoAccount -NoDevice }
	})
	$s.Check.Add_Click({
		$src = Get-SlSrc; if (-not $src) { return }
		$a = @('check', $src); if ($script:sl.Devices.SelectedItem) { $a += '--device' }
		Run-Sl $a 'Проверка .ipa' -NoAccount
	})
	$s.SideStore.Add_Click({ if ((Need-Account) -and (Need-Device)) { Run-Sl (@('sidestore') + (Get-SlInstallArgs)) 'SideStore' } })
	$s.LiveC.Add_Click({ if ((Need-Account) -and (Need-Device)) { Run-Sl (@('sidestore', '--livecontainer') + (Get-SlInstallArgs)) 'LiveContainer' } })

	# --- лог
	$s.SlStop.Add_Click({ if ($script:slRunner) { $script:slRunner.Kill() } })
	$s.SlClear.Add_Click({ $script:sl.SlLog.Clear() })
	$s.SlCopy.Add_Click({ if ($script:sl.SlLog.Text) { [Windows.Clipboard]::SetText($script:sl.SlLog.Text) } })

	$w.Add_DragOver({ param($x, $e) $e.Effects = if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }; $e.Handled = $true })
	$w.Add_Drop({
		param($x, $e)
		$f = @($e.Data.GetData([Windows.DataFormats]::FileDrop))[0]
		if (-not $f) { return }
		if ($f -match '\.(png|jpe?g)$') { $script:sl.PIcon.Text = $f }
		elseif ($f -match '\.(dylib|deb)$' -or $f -match '\.framework$') { $script:sl.PInject.Text = (@($script:sl.PInject.Text -split ';' | Where-Object { $_.Trim() }) + $f) -join ';' }
		else { $script:sl.Src.Text = $f }
	})
	$w.Add_Closing({
		if ($script:slRunner) { $script:slRunner.Kill() }
		$script:slQueue.Clear()
		Save-WinPlace $script:slWin 'sideload'
		Save-Settings
	})

	$w.Show()
	Add-SlLine "ipasl: $($script:slExe)"
	Load-SlAccounts
	Load-SlDevices
	Load-SlAnisette
}

# для -Shot -Dialog phone: окно с выдуманными данными, без запуска ipasl
function Show-SlDemo {
	$w = Show-SideloadWindow -NoShow
	$s = $script:sl
	[void]$s.Accounts.Items.Add((New-SlItem 'dev.sideload@icloud.com' 'основной · пароль сохранён · команда 7QK2…' 'a'))
	[void]$s.Accounts.Items.Add((New-SlItem 'second.apple@gmail.com' 'пароль спросит' 'b'))
	$s.Accounts.SelectedIndex = 0; $s.AccEmpty.Visibility = 'Collapsed'
	[void]$s.Devices.Items.Add((New-SlItem 'iPhone' 'iOS 18.1 · iPhone15,2 · USB' 'u')); $s.Devices.SelectedIndex = 0; $s.DevEmpty.Visibility = 'Collapsed'
	$script:slAniFill = $true
	[void]$s.Anisette.Items.Add((New-SlItem 'Самый быстрый' 'выбирать при каждом входе' 'auto'))
	[void]$s.Anisette.Items.Add((New-SlItem 'ani.sidestore.io' 'SideStore · 84 мс' 'x'))
	[void]$s.Anisette.Items.Add((New-SlItem 'ani.npeg.us' 'npeg · 132 мс' 'y'))
	$s.Anisette.SelectedIndex = 0
	$s.Src.Text = 'C:\Users\me\Downloads\SomeApp.ipa'; $s.PName.Text = 'SomeApp+'; $s.PInject.Text = 'C:\tweaks\Flex.deb'
	$s.ORmExt.IsChecked = $true; $s.OFiles.IsChecked = $true
	foreach ($l in '› ipasl install C:\Users\me\Downloads\SomeApp.ipa --name SomeApp+ --inject C:\tweaks\Flex.deb --remove-extensions',
		'  вход: dev.sideload@icloud.com', '  App ID: com.example.someapp.7QK2', '  подпись: 214 файлов', '  отправка на iPhone') { Add-SlLine $l }
	$s.SlProgress.Value = 64; $s.SlStatus.Text = 'Установка: install 64%'
	$w
}
