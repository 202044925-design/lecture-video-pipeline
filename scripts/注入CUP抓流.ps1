[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ScriptPath,
    [string]$ExpectedOrigin = 'http://oc.cup.edu.cn:88',
    [switch]$Execute
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) { throw "抓流脚本不存在：$ScriptPath" }
$code = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $ScriptPath), [Text.Encoding]::UTF8)
if ([string]::IsNullOrWhiteSpace($code)) { throw '抓流脚本为空，未注入。' }
$expected = [Uri]$ExpectedOrigin
if (-not $expected.IsAbsoluteUri) { throw "ExpectedOrigin 必须是绝对 URL：$ExpectedOrigin" }
$expectedAuthority = $expected.GetLeftPart([UriPartial]::Authority).TrimEnd('/')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms
if (-not ('LpWin32' -as [type])) {
    $source = @(
        'using System;'
        'using System.Runtime.InteropServices;'
        'public static class LpWin32 {'
        '    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);'
        '    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);'
        '    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);'
        '    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, int dx, int dy, uint dwData, IntPtr dwExtraInfo);'
        '}'
    ) -join [Environment]::NewLine
    Add-Type -TypeDefinition $source
}
$editType = [System.Windows.Automation.ControlType]::Edit
$tree = [System.Windows.Automation.TreeScope]::Descendants
$condition = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty, $editType)
$targets = @()
foreach ($proc in [Diagnostics.Process]::GetProcessesByName('chrome')) {
    if ($proc.MainWindowHandle -eq [IntPtr]::Zero) { continue }
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($proc.MainWindowHandle)
    if ($null -eq $root) { continue }
    $edits = $root.FindAll($tree, $condition)
    $address = $null
    $prompt = $null
    foreach ($edit in $edits) {
        if ($edit.Current.ClassName -eq 'OmniboxViewViews') { $address = $edit }
        elseif ($edit.Current.ClassName -like 'cm-content*') { $prompt = $edit }
    }
    if ($null -eq $address) { continue }
    $urlText = ''
    try { $urlText = $address.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch { continue }
    $uriText = $urlText
    if ($uriText -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        $iconCondition = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'LocationIconView')
        $icon = $root.FindFirst($tree, $iconCondition)
        $iconName = if ($null -ne $icon) { $icon.Current.Name } else { '' }
        if ($iconName -match '不安全|Not secure') { $visibleScheme = 'http' }
        elseif ($iconName -match '安全|Secure|锁|lock') { $visibleScheme = 'https' }
        else { throw "无法从 Chrome 地址栏确认 HTTP/HTTPS（状态标签：$iconName）；为避免错误匹配，停止注入。" }
        $uriText = $visibleScheme + '://' + $urlText
    }
    $uri = $null
    if (-not [Uri]::TryCreate($uriText, [UriKind]::Absolute, [ref]$uri)) { continue }
    $actualAuthority = $uri.GetLeftPart([UriPartial]::Authority).TrimEnd('/')
    if ($actualAuthority -ne $expectedAuthority) { continue }
    if ($null -eq $prompt) { throw "当前 Chrome 页面匹配 $actualAuthority，但未发现已打开的 DevTools Console 输入框；请打开 F12 并切到 Console。" }
    $targets += [pscustomobject]@{ Process=$proc; Root=$root; Prompt=$prompt; Url=$uriText; Authority=$actualAuthority }
}
if ($targets.Count -eq 0) { throw "未找到地址属于 $expectedAuthority 且已打开 DevTools Console 的系统 Chrome 窗口；未新开浏览器、未改登录态。" }
if ($targets.Count -gt 1) { throw "发现 $($targets.Count) 个匹配的 Chrome Console；为避免发错标签，停止注入。" }
$target = $targets[0]
$sha = [Security.Cryptography.SHA256]::Create(); $digest = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($code)); $hash = [BitConverter]::ToString($digest).Replace('-','').ToLowerInvariant()
Write-Output "TARGET $($target.Authority) | $($target.Url)"
Write-Output "SCRIPT bytes=$([Text.Encoding]::UTF8.GetByteCount($code)) sha256=$hash"
if (-not $Execute) { Write-Output 'DRYRUN: not injected. Pass -Execute to replace the current Console input and run it.'; exit 0 }
[void][LpWin32]::ShowWindow($target.Process.MainWindowHandle, 9)
[void][LpWin32]::SetForegroundWindow($target.Process.MainWindowHandle)
Start-Sleep -Milliseconds 250
$point = $null
try { $point = $target.Prompt.GetClickablePoint() } catch {
    try {
        $scrollItem = $target.Prompt.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern)
        $scrollItem.ScrollIntoView()
    } catch { }
    try { $point = $target.Prompt.GetClickablePoint() } catch { }
}
if ($null -ne $point) {
    [void][LpWin32]::SetCursorPos([int]$point.X, [int]$point.Y)
    [LpWin32]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
    [LpWin32]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
} else {
    try { $target.Prompt.SetFocus() }
    catch { throw "Chrome Console input has no clickable point and UI Automation could not focus it: $($_.Exception.Message)" }
}
Start-Sleep -Milliseconds 100
$focused = [System.Windows.Automation.AutomationElement]::FocusedElement
if ($focused.Current.ClassName -notlike 'cm-content*') { throw "Console click did not focus its input (focused: $($focused.Current.ClassName))." }
function Normalize-ConsoleText([string]$text) {
    [regex]::Replace($text, "\r\n?", [string][char]10).TrimEnd([char[]]@([char]10))
}
$pattern = $target.Prompt.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
$expectedCode=Normalize-ConsoleText $code
if($code.Length -le 500){
    $pattern.SetValue($code)
    $actualCode=''
    for($attempt=1;$attempt -le 10;$attempt++){
        $actualCode=Normalize-ConsoleText $pattern.Current.Value
        if($actualCode -ceq $expectedCode){break}
        Start-Sleep -Milliseconds 100
    }
    if($actualCode -cne $expectedCode){throw 'DevTools Console did not receive the complete script; execution cancelled.'}
}else{
    $savedClipboard=$null
    try{$savedClipboard=[System.Windows.Forms.Clipboard]::GetDataObject()}catch{}
    try{
        Set-Clipboard -Value $code
        [System.Windows.Forms.SendKeys]::SendWait('^a')
        [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}')
        [System.Windows.Forms.SendKeys]::SendWait('^v')
        Start-Sleep -Milliseconds 250
        [System.Windows.Forms.SendKeys]::SendWait('^a')
        [System.Windows.Forms.SendKeys]::SendWait('^c')
        $copied=''
        for($attempt=1;$attempt -le 20;$attempt++){
            $copied=[System.Windows.Forms.Clipboard]::GetText()
            if((Normalize-ConsoleText $copied) -ceq $expectedCode){break}
            Start-Sleep -Milliseconds 100
        }
        if((Normalize-ConsoleText $copied) -cne $expectedCode){throw 'DevTools Console clipboard readback did not match the full script; execution cancelled.'}
        [System.Windows.Forms.SendKeys]::SendWait('{RIGHT}')
    }finally{
        if($null -ne $savedClipboard){[System.Windows.Forms.Clipboard]::SetDataObject($savedClipboard,$true)}
    }
}
[System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
Write-Output 'INJECTED: replaced prior Console input and sent Enter.'
