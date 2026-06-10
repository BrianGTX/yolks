#############################
### GTXGaming Staff Tools ###
#############################
<#PSScriptInfo
.VERSION 1.9
.GUID 8a9b0c1d-2e3f-4a5b-6c7d-8e9f0a1b2c3d
.AUTHOR GTX Gaming
.DESCRIPTION GTX Gaming Staff Tools with GUI
#>

<#
.SYNOPSIS
    GTX Gaming Staff Tool - GUI launcher for staff utility scripts
.DESCRIPTION
    WinForms GUI application for various staff tools.
    PS2EXE compatible - compile with: ps2exe StaffTool.ps1 StaffTool.exe -noConsole -requireAdmin
.NOTES
    Compile command: ps2exe .\StaffTool.ps1 .\StaffTool.exe -noConsole -requireAdmin -title "GTX Staff Tool" -version "1.9"
#>

#region DevMod
param(
    [switch]$DevMode
)
#endregion

#region Global Variables
$global:CurrentInputCallback = $null
$global:ServerID = $null
$global:ClientFolder = $null
$global:Machine = $null
$global:Location = $null
$global:Region = $null
$global:MaintType = $null
$global:LocalVersion = "1.9"

# ---------- Centralised paths / limits (single place to change machine layout) ----------
$global:TCAdminDir     = "C:\Program Files\TCAdmin2\Monitor"
$global:TCAUserPaths   = @("C:\TCAFiles\Users", "D:\TCAFiles\Users", "E:\TCAFiles\Users")
$global:TCAGamesPaths  = @("C:\TCAFiles\Games", "D:\TCAFiles\Games")
$global:ToolsDir       = "C:\ServerSystem\Tools"
$global:MaxOutputLines = 5000

# Background task state
$global:TaskBusy    = $false
$global:ActiveTasks = [System.Collections.ArrayList]@()

# Update system configuration
$global:TargetExePath      = $null  # Set after path detection
$global:UpdateApiUrl       = "https://api1.gtx.gg"
$global:UpdateToken        = "Crimson2516"
$global:DownloadFileName   = "StaffTool.exe"
$global:MaxDownloadRetries = 3

# PS2EXE compatible path detection - prioritize EXE context
$global:ScriptFullPath = $null
$global:IsCompiledExe = $false

try {
    # Check if running as compiled EXE (PS2EXE sets this)
    $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($exePath -match '\.exe$' -and $exePath -notmatch 'powershell\.exe$|pwsh\.exe$') {
        $global:ScriptFullPath = $exePath
        $global:IsCompiledExe = $true
    }
} catch {}

# Fallback for script mode
if (-not $global:ScriptFullPath) {
    if ($MyInvocation.MyCommand.Path) {
        $global:ScriptFullPath = [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path)
    } elseif ($PSCommandPath) {
        $global:ScriptFullPath = [IO.Path]::GetFullPath($PSCommandPath)
    } else {
        $global:ScriptFullPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    }
}

$global:ScriptDirectory = [IO.Path]::GetDirectoryName($global:ScriptFullPath)
if (-not $global:ScriptDirectory) {
    $global:ScriptDirectory = Get-Location
}
$global:ScriptName = [IO.Path]::GetFileName($global:ScriptFullPath)
$global:TargetExePath = Join-Path $global:ScriptDirectory "StaffTool.exe"

# ---------- Enforce running from correct location (compiled EXE only) ----------
$global:RequiredFolder = "C:\ServerSystem\Scripts"
$global:RequiredExePath = Join-Path $global:RequiredFolder "StaffTool.exe"

if ($global:IsCompiledExe) {
    # Check if running from the required folder
    $currentFolder = [IO.Path]::GetDirectoryName($global:ScriptFullPath).TrimEnd('\')
    $requiredFolder = $global:RequiredFolder.TrimEnd('\')

    if ($currentFolder -eq $requiredFolder) {
        # Running from correct location - ensure desktop shortcut exists
        $desktopPath = [Environment]::GetFolderPath("Desktop")
        $shortcutPath = Join-Path $desktopPath "StaffTool.lnk"

        if (-not (Test-Path $shortcutPath)) {
            try {
                $shell = New-Object -ComObject WScript.Shell
                $shortcut = $shell.CreateShortcut($shortcutPath)
                $shortcut.TargetPath = $global:RequiredExePath
                $shortcut.WorkingDirectory = $global:RequiredFolder
                $shortcut.Description = "GTX Gaming Staff Tools"
                $shortcut.Save()
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null
            } catch {
                # Silently ignore shortcut creation errors when running from correct location
            }
        }
    }
    elseif ($currentFolder -ne $requiredFolder) {
        # Load Windows Forms early for MessageBox if needed
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

        # Not running from correct location - need to relocate
        try {
            # Ensure target folder exists
            if (-not (Test-Path $global:RequiredFolder)) {
                New-Item -Path $global:RequiredFolder -ItemType Directory -Force | Out-Null
            }

            # Copy self to correct location (overwrite if exists)
            Copy-Item -Path $global:ScriptFullPath -Destination $global:RequiredExePath -Force

            # Create desktop shortcut if not present
            $desktopPath = [Environment]::GetFolderPath("Desktop")
            $shortcutPath = Join-Path $desktopPath "StaffTool.lnk"

            if (-not (Test-Path $shortcutPath)) {
                $shell = New-Object -ComObject WScript.Shell
                $shortcut = $shell.CreateShortcut($shortcutPath)
                $shortcut.TargetPath = $global:RequiredExePath
                $shortcut.WorkingDirectory = $global:RequiredFolder
                $shortcut.Description = "GTX Gaming Staff Tools"
                $shortcut.Save()
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null
            }

            # Launch from correct location
            Start-Process -FilePath $global:RequiredExePath

            # Schedule deletion of current file and exit
            $currentPath = $global:ScriptFullPath
            Start-Process cmd.exe -ArgumentList "/c timeout /t 2 /nobreak >nul & del `"$currentPath`"" -WindowStyle Hidden

            # Exit immediately
            exit
        } catch {
            # If relocation fails, show error and exit
            [System.Windows.Forms.MessageBox]::Show(
                "Failed to relocate StaffTool to $($global:RequiredFolder).`n`nError: $($_.Exception.Message)`n`nPlease manually copy StaffTool.exe to $($global:RequiredFolder)",
                "Relocation Failed",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
            exit
        }
    }
}

# Update TargetExePath to always point to the required location
$global:TargetExePath = $global:RequiredExePath

# ---------- Single instance enforcement ----------
$global:InstanceMutex = $null
try {
    $createdNew = $false
    $global:InstanceMutex = New-Object System.Threading.Mutex($true, "Global\GTXStaffTool", ([ref]$createdNew))
    if (-not $createdNew) {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        [System.Windows.Forms.MessageBox]::Show(
            "GTX Staff Tool is already running on this machine.",
            "Already Running",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        exit
    }
} catch {
    # Never block startup over mutex problems
}
#endregion

#region Background Functions
# ---------- Hide console window (PS2EXE compatible) ----------
# Skip console hiding if compiled as EXE with -noConsole (already hidden)
if (-not $global:IsCompiledExe) {
    try {
        # Only add type if not already defined
        if (-not ([System.Management.Automation.PSTypeName]'ConsoleWindowHelper').Type) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class ConsoleWindowHelper {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    public const int SW_HIDE = 0;
}
"@ -ErrorAction SilentlyContinue
        }
        $consolePtr = [ConsoleWindowHelper]::GetConsoleWindow()
        if ($consolePtr -ne [IntPtr]::Zero) {
            [void][ConsoleWindowHelper]::ShowWindow($consolePtr, 0)
        }
    } catch {
        # Silently continue
    }
}

# ---------- Dark Mode Scrollbar Support ----------
try {
    if (-not ([System.Management.Automation.PSTypeName]'DarkModeHelper').Type) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class DarkModeHelper {
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    public static extern int SetWindowTheme(IntPtr hwnd, string pszSubAppName, string pszSubIdList);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    [DllImport("user32.dll")]
    public static extern bool HideCaret(IntPtr hWnd);

    public const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;

    public static void EnableDarkMode(IntPtr handle) {
        SetWindowTheme(handle, "DarkMode_Explorer", null);
    }

    public static void EnableDarkTitleBar(IntPtr handle) {
        int value = 1;
        DwmSetWindowAttribute(handle, DWMWA_USE_IMMERSIVE_DARK_MODE, ref value, sizeof(int));
    }
}
"@ -ErrorAction SilentlyContinue
    }
} catch {
    # Dark mode API not available on older Windows
}

function Write-Log {
    param(
        [string]$Message,
        [string]$Path = "C:\ServerSystem\Scripts\Logs\StaffTools.log",
        [int]$MaxSize = 4096KB
    )
    $Content = "[$(Get-Date -Format 'M-d-yyyy HH:mm:ss')] - $Message"
    try {
        if (Test-Path $Path) {
            $CurrentLog = Get-Item $Path -ErrorAction SilentlyContinue
            if ($CurrentLog -and $CurrentLog.Length -gt $MaxSize) {
                $PathRollover = "${Path}.old"
                if (Test-Path $PathRollover) { Remove-Item $PathRollover -Force -ErrorAction SilentlyContinue }
                Rename-Item $Path $PathRollover -ErrorAction SilentlyContinue
            }
        }
        $logDir = Split-Path $Path
        if (-not (Test-Path $logDir)) {
            New-Item -Path $logDir -ItemType Directory -Force | Out-Null
        }
        Add-Content -Path $Path -Value $Content
    } catch {
        Write-Host "Write-Log failed: $($_.Exception.Message)"
    }
}
#endregion

#region WinForms Setup
[void][System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms")
[void][System.Reflection.Assembly]::LoadWithPartialName("System.Drawing")

# === DARK THEME COLOR PALETTE (Orange Accent) ===
$script:ThemeColors = @{
    # Backgrounds (darkest to lightest)
    FormBg          = [System.Drawing.Color]::FromArgb(15,15,17)
    PanelBg         = [System.Drawing.Color]::FromArgb(22,22,26)
    ConsoleBg       = [System.Drawing.Color]::FromArgb(10,10,12)
    InputBg         = [System.Drawing.Color]::FromArgb(28,28,32)
    ButtonBg        = [System.Drawing.Color]::FromArgb(38,38,44)
    ButtonHover     = [System.Drawing.Color]::FromArgb(180,100,40)
    ButtonPressed   = [System.Drawing.Color]::FromArgb(150,80,30)
    StatusBg        = [System.Drawing.Color]::FromArgb(10,10,12)
    # Borders
    BorderDark      = [System.Drawing.Color]::FromArgb(45,45,52)
    BorderLight     = [System.Drawing.Color]::FromArgb(55,55,65)
    Splitter        = [System.Drawing.Color]::FromArgb(35,35,40)
    # Text
    TextPrimary     = [System.Drawing.Color]::FromArgb(230,230,235)
    TextSecondary   = [System.Drawing.Color]::FromArgb(180,180,190)
    TextMuted       = [System.Drawing.Color]::FromArgb(120,120,135)
    TextAccent      = [System.Drawing.Color]::FromArgb(255,165,70)
    TextInput       = [System.Drawing.Color]::FromArgb(255,200,100)
    # Status colors
    StatusReady     = [System.Drawing.Color]::FromArgb(80,200,120)
    StatusWorking   = [System.Drawing.Color]::FromArgb(255,180,50)
    StatusError     = [System.Drawing.Color]::FromArgb(255,90,90)
    StatusSuccess   = [System.Drawing.Color]::FromArgb(80,220,140)
    # Accent (Orange theme)
    AccentOrange    = [System.Drawing.Color]::FromArgb(255,140,50)
    AccentGlow      = [System.Drawing.Color]::FromArgb(220,120,40)
}

# Main Form
$form = New-Object Windows.Forms.Form
$form.Text = "GTX Gaming Staff Tools v$($global:LocalVersion)"
$form.Size = New-Object Drawing.Size(900,580)
$form.StartPosition = "CenterScreen"
$form.BackColor = $script:ThemeColors.FormBg
$form.ForeColor = $script:ThemeColors.TextPrimary
$form.FormBorderStyle = "FixedSingle"
$form.MaximizeBox = $false

# Set window/taskbar icon (extracts from compiled EXE or uses default)
try {
    if ($global:IsCompiledExe -and $global:ScriptFullPath) {
        # Extract icon from the compiled EXE itself
        $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($global:ScriptFullPath)
    } else {
        # Running as .ps1 - try to use PowerShell icon as fallback
        $psExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if (Test-Path $psExe) {
            $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($psExe)
        }
    }
} catch {
    Write-Log "Icon extraction failed: $($_.Exception.Message)"
}

# SplitContainer
$splitContainer = New-Object Windows.Forms.SplitContainer
$splitContainer.Dock = "Fill"
$splitContainer.Orientation = "Vertical"
$splitContainer.BackColor = $script:ThemeColors.Splitter
$splitContainer.Panel1.BackColor = $script:ThemeColors.PanelBg
$splitContainer.Panel2.BackColor = $script:ThemeColors.FormBg
$splitContainer.SplitterWidth = 3
$splitContainer.SplitterDistance = 280
$splitContainer.IsSplitterFixed = $true
[void]$form.Controls.Add($splitContainer)
$splitContainer.Panel1MinSize = 280
$splitContainer.Panel2MinSize = 600

# Menu Panel
$menuPanel = New-Object Windows.Forms.Panel
$menuPanel.Dock = "Fill"
$menuPanel.BackColor = $script:ThemeColors.PanelBg
$menuPanel.Padding = New-Object Windows.Forms.Padding(0)
[void]$splitContainer.Panel1.Controls.Add($menuPanel)

# Output Panel Container (for border effect)
$outputPanel = New-Object Windows.Forms.Panel
$outputPanel.Dock = "Fill"
$outputPanel.BackColor = $script:ThemeColors.ConsoleBg
$outputPanel.Padding = New-Object Windows.Forms.Padding(8,8,8,4)

# Output Box (RichTextBox with hidden caret)
$outputBox = New-Object Windows.Forms.RichTextBox
$outputBox.ReadOnly = $true
$outputBox.Dock = "Fill"
$outputBox.Font = New-Object Drawing.Font("Consolas",11)
$outputBox.BackColor = $script:ThemeColors.ConsoleBg
$outputBox.ForeColor = $script:ThemeColors.TextSecondary
$outputBox.BorderStyle = "None"
$outputBox.DetectUrls = $false
$outputBox.HideSelection = $false
$outputBox.Cursor = [System.Windows.Forms.Cursors]::Arrow

# Hide text cursor (caret) but allow text selection/copying
$outputBox.Add_GotFocus({
    try { [DarkModeHelper]::HideCaret($this.Handle) } catch {}
})
$outputBox.Add_MouseUp({
    try { [DarkModeHelper]::HideCaret($this.Handle) } catch {}
})
$outputBox.Add_TextChanged({
    try { [DarkModeHelper]::HideCaret($this.Handle) } catch {}
})

[void]$outputPanel.Controls.Add($outputBox)

# Input Section Container (label + input box)
$inputSection = New-Object Windows.Forms.Panel
$inputSection.Dock = "Bottom"
$inputSection.Height = 74
$inputSection.BackColor = $script:ThemeColors.FormBg

# Input Label (explanation text)
$inputLabel = New-Object Windows.Forms.Label
$inputLabel.Dock = "Top"
$inputLabel.Height = 24
$inputLabel.Text = "   Enter input when prompted:"
$inputLabel.Font = New-Object Drawing.Font("Segoe UI",9,[Drawing.FontStyle]::Italic)
$inputLabel.ForeColor = $script:ThemeColors.TextMuted
$inputLabel.BackColor = $script:ThemeColors.FormBg
$inputLabel.TextAlign = "BottomLeft"

# Input Box Container
$inputPanel = New-Object Windows.Forms.Panel
$inputPanel.Dock = "Fill"
$inputPanel.BackColor = $script:ThemeColors.FormBg
$inputPanel.Padding = New-Object Windows.Forms.Padding(8,4,8,10)

# Input Box
$inputBox = New-Object Windows.Forms.TextBox
$inputBox.Dock = "Fill"
$inputBox.Font = New-Object Drawing.Font("Consolas",12)
$inputBox.BackColor = $script:ThemeColors.InputBg
$inputBox.ForeColor = $script:ThemeColors.TextInput
$inputBox.BorderStyle = "FixedSingle"
[void]$inputPanel.Controls.Add($inputBox)

[void]$inputSection.Controls.Add($inputPanel)
[void]$inputSection.Controls.Add($inputLabel)

[void]$splitContainer.Panel2.Controls.Add($outputPanel)
[void]$splitContainer.Panel2.Controls.Add($inputSection)

# Status Label (bottom)
$statusLabel = New-Object Windows.Forms.Label
$statusLabel.Dock = "Bottom"
$statusLabel.Height = 34
$statusLabel.Font = New-Object Drawing.Font("Segoe UI",10,[Drawing.FontStyle]::Regular)
$statusLabel.Text = "  Status: Ready"
$statusLabel.BackColor = $script:ThemeColors.StatusBg
$statusLabel.ForeColor = $script:ThemeColors.StatusReady
$statusLabel.TextAlign = "MiddleLeft"
[void]$form.Controls.Add($statusLabel)

# ToolTip
$toolTip = New-Object System.Windows.Forms.ToolTip
$toolTip.AutoPopDelay = 5000
$toolTip.InitialDelay = 500
$toolTip.ReshowDelay = 500
$toolTip.ShowAlways = $true

#endregion

#region Helper Functions
function Write-OutputBox {
    param($Message)
    try {
        $outputBox.Invoke([Action]{
            $outputBox.AppendText("$Message`r`n")
            # Keep the output box from growing without bound in long sessions
            if ($outputBox.Lines.Length -gt $global:MaxOutputLines) {
                $keep = [int]($global:MaxOutputLines * 0.8)
                $outputBox.Lines = $outputBox.Lines[($outputBox.Lines.Length - $keep)..($outputBox.Lines.Length - 1)]
            }
            $outputBox.SelectionStart = $outputBox.Text.Length
            $outputBox.ScrollToCaret()
        })
    } catch { Write-Host $Message }
    Write-Log -Message $Message
}

function Start-BackgroundTask {
    param(
        [scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @()
    )
    $outputCollection = [System.Management.Automation.PSDataCollection[PSObject]]::new()
    $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $runspace.ApartmentState = [System.Threading.ApartmentState]::STA
    $runspace.Open()
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $runspace
    [void]$ps.AddScript($ScriptBlock.ToString())
    foreach ($arg in $ArgumentList) {
        [void]$ps.AddArgument($arg)
    }
    $inputCollection = [System.Management.Automation.PSDataCollection[PSObject]]::new()
    $inputCollection.Complete()
    $handle = $ps.BeginInvoke($inputCollection, $outputCollection)
    $task = @{
        PowerShell       = $ps
        Handle           = $handle
        Runspace         = $runspace
        OutputCollection = $outputCollection
    }
    # Track so still-running tasks can be cleaned up when the form closes
    [void]$global:ActiveTasks.Add($task)
    return $task
}

function Stop-BackgroundTask {
    param($Task)
    try {
        if ($Task.PowerShell) {
            if ($Task.Handle -and -not $Task.Handle.IsCompleted) {
                $Task.PowerShell.Stop()
            }
            try { $Task.PowerShell.EndInvoke($Task.Handle) } catch { }
            $Task.PowerShell.Dispose()
        }
        if ($Task.Runspace) {
            $Task.Runspace.Close()
            $Task.Runspace.Dispose()
        }
    } catch { }
    try { $global:ActiveTasks.Remove($Task) } catch { }
}

function Test-TaskBusy {
    # Returns $true (and tells the user) when a background task is still running.
    # Stops two long-running tools fighting over the output box and status label.
    if ($global:TaskBusy) {
        Write-OutputBox "A task is already running - please wait for it to finish."
        return $true
    }
    return $false
}

function Start-TaskOutputStream {
    # Streams a background task's output into the output box on a timer and
    # updates the status label when the task completes. Replaces the timer
    # boilerplate previously duplicated in every tool function.
    param(
        [hashtable]$Task,
        [int]$Interval = 200,
        [string]$SuccessStatus = "Status: Idle",
        [string]$ErrorPattern = "ERROR",
        [scriptblock]$OnComplete = $null
    )
    $streamTimer = New-Object System.Windows.Forms.Timer
    $streamTimer.Interval = $Interval
    $state = @{ LastLineCount = 0 }
    $global:TaskBusy = $true

    $streamTimer.Add_Tick({
        $output = $Task.OutputCollection
        if ($output.Count -gt $state.LastLineCount) {
            for ($i = $state.LastLineCount; $i -lt $output.Count; $i++) {
                Write-OutputBox "$($output[$i])"
            }
            $state.LastLineCount = $output.Count
        }

        if ($Task.Handle.IsCompleted) {
            $streamTimer.Stop()
            $streamTimer.Dispose()

            $allText = ($output | ForEach-Object { "$_" }) -join "`n"
            if ($allText -match $ErrorPattern -or $Task.PowerShell.Streams.Error.Count -gt 0) {
                Update-StatusLabel "Status: Error" "Red"
            } else {
                Update-StatusLabel $SuccessStatus "Green"
            }
            Stop-BackgroundTask $Task
            $global:TaskBusy = $false
            if ($OnComplete) { & $OnComplete }
        }
    }.GetNewClosure())

    $streamTimer.Start()
}

function Update-StatusLabel {
    param($Text, $Color)
    # Map color names to theme colors
    $actualColor = switch ($Color) {
        "Orange" { $script:ThemeColors.StatusWorking }
        "Green"  { $script:ThemeColors.StatusSuccess }
        "Red"    { $script:ThemeColors.StatusError }
        "Blue"   { $script:ThemeColors.AccentOrange }
        default  { if ($Color -is [System.Drawing.Color]) { $Color } else { $script:ThemeColors.TextPrimary } }
    }
    $statusLabel.Invoke([Action]{
        $statusLabel.Text = "  $Text"
        $statusLabel.ForeColor = $actualColor
    })
}

function Request-Input {
    param(
        [string]$Prompt,
        [scriptblock]$Callback
    )
    Write-OutputBox $Prompt
    $global:CurrentInputCallback = $Callback
    $inputBox.Focus()
}

function Request-Confirmation {
    param(
        [string]$Prompt,
        [scriptblock]$Callback
    )
    $result = [System.Windows.Forms.MessageBox]::Show(
        $Prompt,
        "Confirmation Required",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($result -eq [System.Windows.Forms.DialogResult]::Yes) {
        Write-OutputBox "Confirmation received: Yes"
        & $Callback $true
    } else {
        Write-OutputBox "Confirmation received: No"
        & $Callback $false
    }
}

# ---------- InputBox Event ----------
$inputBox.Add_KeyDown({
    param($sender,$e)
    if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
        $userInput = [string]$inputBox.Text
        $inputBox.Clear()
        if ($global:CurrentInputCallback) {
            $cb = $global:CurrentInputCallback
            $global:CurrentInputCallback = $null
            $form.Invoke([Action]{ & $cb $userInput })
        }
        $e.SuppressKeyPress = $true
    }
})
#endregion

#region TCAOption Functions
function TCAOption1 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Restarting Services..." "Orange"
    Write-OutputBox "Restarting TCAdmin Monitor & ServiceMan..."

    $task = Start-BackgroundTask -ScriptBlock {
        try {
            # Kill any manually running processes first
            $monitorProc = Get-Process -Name "TCAdminMonitor" -ErrorAction SilentlyContinue
            $serviceManProc = Get-Process -Name "TCAdminServiceManager" -ErrorAction SilentlyContinue

            if ($monitorProc) {
                Write-Output "Killing manual TCAdmin Monitor process..."
                $monitorProc | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            if ($serviceManProc) {
                Write-Output "Killing manual TCAdmin ServiceMan process..."
                $serviceManProc | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            Write-Output "Stopping TCAdmin Monitor service..."
            Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 500

            Write-Output "Starting TCAdmin Monitor..."
            Start-Service -Name "TCA2Monitor" -ErrorAction Stop
            Start-Sleep -Milliseconds 500

            Write-Output "Stopping TCAdmin ServiceMan service..."
            Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 500

            Write-Output "Starting TCAdmin ServiceMan..."
            Start-Service -Name "TCA2ServiceMan" -ErrorAction Stop

            Write-Output "Service restart completed successfully."
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    }

    Start-TaskOutputStream -Task $task
}

function TCAOption2 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Restarting Monitor..." "Orange"
    Write-OutputBox "Restarting TCAdmin Monitor..."

    $task = Start-BackgroundTask -ScriptBlock {
        try {
            # Kill any manually running process first
            $monitorProc = Get-Process -Name "TCAdminMonitor" -ErrorAction SilentlyContinue
            if ($monitorProc) {
                Write-Output "Killing manual TCAdmin Monitor process..."
                $monitorProc | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            Write-Output "Stopping TCAdmin Monitor service..."
            Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 500

            Write-Output "Starting TCAdmin Monitor..."
            Start-Service -Name "TCA2Monitor" -ErrorAction Stop

            Write-Output "Monitor restart completed successfully."
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    }

    Start-TaskOutputStream -Task $task
}

function TCAOption3 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Restarting ServiceMan..." "Orange"
    Write-OutputBox "Restarting TCAdmin ServiceMan..."

    $task = Start-BackgroundTask -ScriptBlock {
        try {
            # Kill any manually running process first
            $serviceManProc = Get-Process -Name "TCAdminServiceManager" -ErrorAction SilentlyContinue
            if ($serviceManProc) {
                Write-Output "Killing manual TCAdmin ServiceMan process..."
                $serviceManProc | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            Write-Output "Stopping TCAdmin ServiceMan service..."
            Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 500

            Write-Output "Starting TCAdmin ServiceMan..."
            Start-Service -Name "TCA2ServiceMan" -ErrorAction Stop

            Write-Output "ServiceMan restart completed successfully."
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    }

    Start-TaskOutputStream -Task $task
}

function TCAOption4 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Starting Manual Mode..." "Orange"
    Write-OutputBox "Starting TCAdmin Monitor and ServiceMan Manually..."

    $monitorExe = Join-Path $global:TCAdminDir "TCAdminMonitor.exe"
    $serviceManExe = Join-Path $global:TCAdminDir "TCAdminServiceManager.exe"

    $task = Start-BackgroundTask -ScriptBlock {
        param($monitorPath, $serviceManPath)
        try {
            # Check and stop Monitor service if running
            $monitorService = Get-Service -Name "TCA2Monitor" -ErrorAction SilentlyContinue
            if ($monitorService -and $monitorService.Status -eq 'Running') {
                Write-Output "TCAdmin Monitor service is running, stopping..."
                Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            # Check and stop ServiceMan service if running
            $serviceManService = Get-Service -Name "TCA2ServiceMan" -ErrorAction SilentlyContinue
            if ($serviceManService -and $serviceManService.Status -eq 'Running') {
                Write-Output "TCAdmin ServiceMan service is running, stopping..."
                Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            # Start executables directly
            if (Test-Path $monitorPath) {
                Write-Output "Starting TCAdmin Monitor manually..."
                Start-Process -FilePath $monitorPath -ErrorAction Stop
            } else {
                Write-Output "ERROR: Monitor executable not found at $monitorPath"
            }

            if (Test-Path $serviceManPath) {
                Write-Output "Starting TCAdmin ServiceMan manually..."
                Start-Process -FilePath $serviceManPath -ErrorAction Stop
            } else {
                Write-Output "ERROR: ServiceMan executable not found at $serviceManPath"
            }

            Write-Output "Manual start completed."
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    } -ArgumentList $monitorExe, $serviceManExe

    Start-TaskOutputStream -Task $task
}

function TCAOption5 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Starting Monitor Manually..." "Orange"
    Write-OutputBox "Starting TCAdmin Monitor Manually..."

    $monitorExe = Join-Path $global:TCAdminDir "TCAdminMonitor.exe"

    $task = Start-BackgroundTask -ScriptBlock {
        param($monitorPath)
        try {
            # Check and stop Monitor service if running
            $monitorService = Get-Service -Name "TCA2Monitor" -ErrorAction SilentlyContinue
            if ($monitorService -and $monitorService.Status -eq 'Running') {
                Write-Output "TCAdmin Monitor service is running, stopping..."
                Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            if (Test-Path $monitorPath) {
                Write-Output "Starting TCAdmin Monitor manually..."
                Start-Process -FilePath $monitorPath -ErrorAction Stop
                Write-Output "Monitor started successfully."
            } else {
                Write-Output "ERROR: Monitor executable not found at $monitorPath"
            }
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    } -ArgumentList $monitorExe

    Start-TaskOutputStream -Task $task
}

function TCAOption6 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Starting ServiceMan Manually..." "Orange"
    Write-OutputBox "Starting TCAdmin ServiceMan Manually..."

    $serviceManExe = Join-Path $global:TCAdminDir "TCAdminServiceManager.exe"

    $task = Start-BackgroundTask -ScriptBlock {
        param($serviceManPath)
        try {
            # Check and stop ServiceMan service if running
            $serviceManService = Get-Service -Name "TCA2ServiceMan" -ErrorAction SilentlyContinue
            if ($serviceManService -and $serviceManService.Status -eq 'Running') {
                Write-Output "TCAdmin ServiceMan service is running, stopping..."
                Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            }

            if (Test-Path $serviceManPath) {
                Write-Output "Starting TCAdmin ServiceMan manually..."
                Start-Process -FilePath $serviceManPath -ErrorAction Stop
                Write-Output "ServiceMan started successfully."
            } else {
                Write-Output "ERROR: ServiceMan executable not found at $serviceManPath"
            }
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    } -ArgumentList $serviceManExe

    Start-TaskOutputStream -Task $task
}

function TCAOption7 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Starting..." "Orange"
    Write-OutputBox "Updating TCAdmin"
    Request-Input "Enter the Version for the TCAdmin:" {
        param($version)
        Write-OutputBox "User entered: $version"
        Request-Confirmation "Do you want to proceed with the update to version: $version" {
            param($confirmed)
            if ($confirmed) {
                $exePath = Join-Path $global:TCAdminDir "TCAdminUpdateTool.exe"
                Update-StatusLabel "Status: Running" "Orange"
                $global:TaskBusy = $true
                $task = Start-BackgroundTask -ScriptBlock {
                    param($exe, $ver)
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = $exe
                    $psi.Arguments = $ver
                    $psi.UseShellExecute = $false
                    $psi.RedirectStandardOutput = $true
                    $psi.RedirectStandardError = $true
                    $psi.CreateNoWindow = $true

                    $proc = New-Object System.Diagnostics.Process
                    $proc.StartInfo = $psi
                    $proc.Start() | Out-Null

                    # Drain stderr asynchronously - reading it only after exit can
                    # deadlock if the process fills the stderr buffer first
                    $errTask = $proc.StandardError.ReadToEndAsync()
                    while (-not $proc.StandardOutput.EndOfStream) {
                        $line = $proc.StandardOutput.ReadLine()
                        if ($line) { Write-Output $line }
                    }
                    $proc.WaitForExit()
                    $errOutput = $errTask.Result
                    if ($errOutput) { Write-Output $errOutput }
                    $proc.Dispose()
                } -ArgumentList $exePath, $version
                $streamTimer = New-Object System.Windows.Forms.Timer
                $streamTimer.Interval = 500
                $state = @{ LastLineCount = 0 }
                $streamTimer.Add_Tick({
                    $output = $task.OutputCollection
                    if ($output.Count -gt $state.LastLineCount) {
                        $newLines = @()
                        for ($i = $state.LastLineCount; $i -lt $output.Count; $i++) {
                            $newLines += "$($output[$i])"
                        }
                        $state.LastLineCount = $output.Count
                        $batch = $newLines -join "`r`n"
                        $outputBox.Invoke([Action]{
                            $outputBox.AppendText("$batch`r`n")
                            $outputBox.SelectionStart = $outputBox.Text.Length
                            $outputBox.ScrollToCaret()
                        })
                    }
                    if ($task.Handle.IsCompleted) {
                        $streamTimer.Stop()
                        $streamTimer.Dispose()
                        Update-StatusLabel "Status: Idle" "Green"
                        Stop-BackgroundTask $task
                        $global:TaskBusy = $false
                    }
                }.GetNewClosure())
                $streamTimer.Start()
            } else {
                Write-OutputBox "Update cancelled by user."
                Update-StatusLabel "Status: Cancelled" "Red"
            }
        }
    }
}
#endregion

#region Maint Functions
function Invoke-LargeFileScan {
    # Shared implementation for the "Find Large X Files" maintenance options
    param([string]$Extension)
    if (Test-TaskBusy) { return }

    $extUpper = $Extension.ToUpper()
    Update-StatusLabel "Status: Scanning for large $extUpper files..." "Orange"
    Write-OutputBox "Scanning for large $Extension files..."
    $global:TaskBusy = $true

    $task = Start-BackgroundTask -ScriptBlock {
        param($Extension, $userPaths)
        $paths = $userPaths
        $limit = 85715200  # ~81.7 MB
        $results = @()
        $largeCount = 0

        foreach ($path in $paths) {
            if (Test-Path $path) {
                $files = Get-ChildItem -Path $path -Filter "*.$Extension" -Recurse -File -ErrorAction SilentlyContinue |
                         Where-Object { $_.Length -gt $limit }
                foreach ($file in $files) {
                    $sizeMB = [math]::Round($file.Length / 1MB, 2)
                    $results += "$($file.FullName) - $sizeMB MB"
                    $largeCount++
                }
            } else {
                $results += "Path not found: $path"
            }
        }

        if ($largeCount -eq 0) {
            $results += "No large $Extension files found."
        }

        return $results
    } -ArgumentList $Extension, $global:TCAUserPaths

    $streamTimer = New-Object System.Windows.Forms.Timer
    $streamTimer.Interval = 200

    $streamTimer.Add_Tick({
        if ($task.Handle.IsCompleted) {
            $streamTimer.Stop()
            $streamTimer.Dispose()

            $results = $task.OutputCollection
            if ($results.Count -gt 0) {
                Write-OutputBox "=== Large $extUpper Files Found ==="
                foreach ($line in $results) {
                    Write-OutputBox "$line"
                }
            }
            Update-StatusLabel "Status: Idle" "Green"
            Stop-BackgroundTask $task
            $global:TaskBusy = $false
        }
    }.GetNewClosure())

    $streamTimer.Start()
}


function MaintOption4 {
    if (Test-TaskBusy) { return }
    $folders = $global:TCAUserPaths
    $windirstat = "C:\Program Files\WinDirStat\windirstat.exe"

    Write-OutputBox "Starting WinDirStat check..."
    Update-StatusLabel "Status: Checking WinDirStat..." "Orange"

    if (-not (Test-Path $windirstat)) {
        Write-OutputBox "WinDirStat not found. Installing via Chocolatey..."
        Update-StatusLabel "Status: Installing WinDirStat..." "Orange"
        $global:TaskBusy = $true

        $task = Start-BackgroundTask -ScriptBlock {
            try {
                $result = cmd.exe /c "choco install windirstat -y" 2>&1
                return $result
            } catch {
                return "ERROR: $($_.Exception.Message)"
            }
        }

        $streamTimer = New-Object System.Windows.Forms.Timer
        $streamTimer.Interval = 500

        $streamTimer.Add_Tick({
            if ($task.Handle.IsCompleted) {
                $streamTimer.Stop()
                $streamTimer.Dispose()

                $result = $task.OutputCollection
                Write-OutputBox ($result -join "`r`n")
                Stop-BackgroundTask $task
                $global:TaskBusy = $false

                # Check if installed now
                if (Test-Path $windirstat) {
                    Write-OutputBox "WinDirStat installed. Launching..."
                    foreach ($folder in $folders) {
                        if (Test-Path $folder) {
                            Start-Process -FilePath $windirstat -ArgumentList "`"$folder`""
                        }
                    }
                    Update-StatusLabel "Status: Idle" "Green"
                } else {
                    Write-OutputBox "ERROR: WinDirStat installation failed."
                    Update-StatusLabel "Status: Error" "Red"
                }
            }
        }.GetNewClosure())

        $streamTimer.Start()
    } else {
        Write-OutputBox "WinDirStat already installed. Launching..."
        foreach ($folder in $folders) {
            if (Test-Path $folder) {
                Start-Process -FilePath $windirstat -ArgumentList "`"$folder`""
            }
        }
        Update-StatusLabel "Status: Idle" "Green"
    }
}

function MaintOption5 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Running Maintenance..." "Orange"
    Write-OutputBox "Starting Maintenance cleanup..."

    $task = Start-BackgroundTask -ScriptBlock {
        param($userFolders, $gamesFolders)

        function SafeRemove {
            param($path)
            if ($path -and (Test-Path $path)) {
                try {
                    Remove-Item $path -Recurse -Force -ErrorAction Stop
                    Write-Output "Removed: $path"
                } catch {
                    Write-Output "Warning: Could not remove '$path' - $($_.Exception.Message)"
                }
            }
        }

        $tempFolders = @("C:\Temp", "C:\Windows\Temp", "$env:LOCALAPPDATA\Temp")
        $downloadsFolder = "C:\Users\Administrator\Downloads"
        $recentItems = "C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\Recent Items"
        $workshopFolder = "C:\ServerSystem\Workshop\steamapps"
        $windowsDirs = @("$env:WINDIR\SoftwareDistribution", "$env:WINDIR\Download", "C:\`$WINDOWS.~BT", "C:\Windows.old")

        # Clean steamapps in user folders
        foreach ($folder in $userFolders) {
            if (Test-Path $folder) {
                $steamapps = Get-ChildItem -Path $folder -Directory -Recurse -Force -ErrorAction SilentlyContinue |
                             Where-Object { $_.Name -ieq 'steamapps' }
                foreach ($item in $steamapps) {
                    SafeRemove $item.FullName
                }
            }
        }

        # Clean games folders
        foreach ($folder in $gamesFolders) {
            if (Test-Path $folder) {
                $files = Get-ChildItem -Path $folder -File -Recurse -Force -ErrorAction SilentlyContinue
                foreach ($file in $files) {
                    SafeRemove $file.FullName
                }
            }
        }

        # Clean workshop folder
        SafeRemove $workshopFolder

        # Clean temp folders
        foreach ($folder in $tempFolders) {
            if (Test-Path $folder) {
                SafeRemove "$folder\*"
            }
        }

        # Clean recent items
        if (Test-Path $recentItems) {
            SafeRemove "$recentItems\*"
        }

        # Clean downloads
        if (Test-Path $downloadsFolder) {
            $downloadItems = Get-ChildItem -Path $downloadsFolder -Recurse -Force -ErrorAction SilentlyContinue
            foreach ($item in $downloadItems) {
                SafeRemove $item.FullName
            }
        }

        # Clean Windows directories
        foreach ($dir in $windowsDirs) {
            SafeRemove $dir
        }

        # Empty recycle bin
        try {
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
            Write-Output "Recycle Bin emptied"
        } catch {
            Write-Output "Warning: Could not empty Recycle Bin"
        }

        # Restart Windows Update
        try {
            Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
            Write-Output "Windows Update service stopped"
            Start-Sleep -Seconds 3
            Start-Service -Name wuauserv -ErrorAction SilentlyContinue
            Write-Output "Windows Update service restarted"
        } catch {
            Write-Output "Warning: Could not restart Windows Update service"
        }

        Write-Output "Maintenance Complete"
    } -ArgumentList $global:TCAUserPaths, $global:TCAGamesPaths

    Start-TaskOutputStream -Task $task -Interval 500 -SuccessStatus "Status: Maintenance Complete" -ErrorPattern "ERROR:"
}

function MaintOption6 {
    if (Test-TaskBusy) { return }
    # Kill processes by TCAdmin Service ID
    Update-StatusLabel "Status: Scanning drives..." "Orange"
    Write-OutputBox "Scanning for TCAFiles\Users folders on all drives..."

    # Find all drives with TCAFiles\Users
    $drives = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Used -ne $null }
    $tcaUserPaths = @()

    foreach ($drive in $drives) {
        $testPath = Join-Path $drive.Root "TCAFiles\Users"
        if (Test-Path $testPath) {
            $tcaUserPaths += $testPath
            Write-OutputBox "Found: $testPath"
        }
    }

    if ($tcaUserPaths.Count -eq 0) {
        Write-OutputBox "No TCAFiles\Users folders found on any drive."
        Update-StatusLabel "Status: No TCAFiles found" "Red"
        return
    }

    Write-OutputBox "Found $($tcaUserPaths.Count) TCAFiles\Users location(s)"

    # Store paths as a joined string for passing to the closure/job
    $script:tcaPathsString = $tcaUserPaths -join "|"

    Update-StatusLabel "Status: Awaiting Service ID..." "Orange"

    Request-Input "Enter the TCAdmin Service ID to kill processes for:" {
        param($ServiceID)

        $ServiceID = "$ServiceID".Trim()
        if ($ServiceID -notmatch '^\d+$') {
            Write-OutputBox "Service ID must be a number (e.g. 3881573)."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        Write-OutputBox "Searching for processes with Service ID: $ServiceID"
        Update-StatusLabel "Status: Killing processes..." "Orange"

        # Get the paths string from script scope
        $pathsToSearch = $script:tcaPathsString

        $task = Start-BackgroundTask -ScriptBlock {
            param($pathsString, $ServiceID, $toolsDir)
            $foundPaths = @()

            # Split the paths string back into array
            $tcaUserPaths = $pathsString -split '\|'

            # Build list of possible service paths
            foreach ($basePath in $tcaUserPaths) {
                if (Test-Path $basePath) {
                    # Get all user folders
                    $userFolders = Get-ChildItem -Path $basePath -Directory -ErrorAction SilentlyContinue
                    foreach ($userFolder in $userFolders) {
                        $servicePath = Join-Path $userFolder.FullName $ServiceID
                        if (Test-Path $servicePath) {
                            $foundPaths += $servicePath
                            Write-Output "Found service folder: $servicePath"
                        }
                    }
                }
            }

            if ($foundPaths.Count -eq 0) {
                Write-Output "No service folders found for Service ID: $ServiceID"
                return
            }

            # Build path variants to match against: long path plus 8.3 short path
            # (old game servers are often launched with short paths, which the
            # previous exact-path match missed)
            $matchPaths = New-Object System.Collections.Generic.List[string]
            foreach ($servicePath in $foundPaths) {
                $matchPaths.Add($servicePath.TrimEnd('\'))
                try {
                    $fso = New-Object -ComObject Scripting.FileSystemObject
                    $shortPath = $fso.GetFolder($servicePath).ShortPath
                    if ($shortPath -and $shortPath.TrimEnd('\') -ne $servicePath.TrimEnd('\')) {
                        $matchPaths.Add($shortPath.TrimEnd('\'))
                        Write-Output "Also matching short path: $shortPath"
                    }
                } catch {}
            }

            function Test-PathReference {
                param($Text, $Paths)
                if ([string]::IsNullOrEmpty($Text)) { return $false }
                $normalized = $Text.Replace('/', '\')
                foreach ($p in $Paths) {
                    if ($normalized.IndexOf($p, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
                }
                return $false
            }

            # Stop TCAdmin Monitor + ServiceMan BEFORE killing, so they cannot
            # respawn the server or hold on to its processes while we work
            Write-Output ""
            Write-Output "Stopping TCAdmin Monitor & ServiceMan before process kill..."
            Get-Process -Name "TCAdminMonitor","TCAdminServiceManager" -ErrorAction SilentlyContinue |
                Stop-Process -Force -ErrorAction SilentlyContinue
            Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
            Start-Sleep -Milliseconds 1000

            # Sysinternals handle.exe lets us also catch processes that merely hold
            # open file handles inside the service folder (run from elsewhere, so
            # exe path / command line checks never match them)
            $handleExe = $null
            $handleCandidates = @(
                (Join-Path $toolsDir "handle64.exe"),
                (Join-Path $toolsDir "handle.exe"),
                "C:\Program Files\Sysinternals\handle64.exe"
            )
            foreach ($candidate in $handleCandidates) {
                if (Test-Path $candidate) { $handleExe = $candidate; break }
            }
            if (-not $handleExe) {
                try {
                    if (-not (Test-Path $toolsDir)) {
                        New-Item -Path $toolsDir -ItemType Directory -Force | Out-Null
                    }
                    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                    Invoke-WebRequest -Uri "https://live.sysinternals.com/handle64.exe" -OutFile (Join-Path $toolsDir "handle64.exe") -UseBasicParsing -TimeoutSec 30
                    $handleExe = Join-Path $toolsDir "handle64.exe"
                    Write-Output "Downloaded Sysinternals handle64.exe for open-handle detection."
                } catch {
                    Write-Output "Note: handle64.exe unavailable - skipping open-handle detection."
                }
            }

            $totalKilled = 0
            $protectedNames = @('System','Idle','csrss','wininit','winlogon','services','lsass','smss','svchost','explorer')

            # Multiple passes: children can outlive parents, and some processes only
            # become killable once their parent is gone
            for ($pass = 1; $pass -le 3; $pass++) {
                $processes = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
                $procById = @{}
                $childMap = @{}
                foreach ($proc in $processes) {
                    $procById[[int]$proc.ProcessId] = $proc
                    $parentId = [int]$proc.ParentProcessId
                    if (-not $childMap.ContainsKey($parentId)) { $childMap[$parentId] = New-Object System.Collections.ArrayList }
                    [void]$childMap[$parentId].Add($proc)
                }

                # Seed: processes whose exe path or command line references the service folder
                $seeds = New-Object System.Collections.ArrayList
                foreach ($proc in $processes) {
                    if ((Test-PathReference $proc.ExecutablePath $matchPaths) -or (Test-PathReference $proc.CommandLine $matchPaths)) {
                        [void]$seeds.Add($proc)
                    }
                }

                # Seed: processes holding open file handles inside the service folder
                if ($handleExe) {
                    foreach ($servicePath in $foundPaths) {
                        try {
                            $handleOutput = & $handleExe -accepteula -nobanner "$servicePath" 2>$null
                            foreach ($line in $handleOutput) {
                                if ($line -match '^\s*(\S+)\s+pid:\s*(\d+)') {
                                    $handlePid = [int]$Matches[2]
                                    if ($procById.ContainsKey($handlePid)) {
                                        [void]$seeds.Add($procById[$handlePid])
                                    }
                                }
                            }
                        } catch {}
                    }
                }

                # Expand each seed to its whole process tree (descendants)
                $pidsToKill = @{}
                foreach ($seed in $seeds) {
                    $queue = New-Object System.Collections.Queue
                    $queue.Enqueue($seed)
                    while ($queue.Count -gt 0) {
                        $current = $queue.Dequeue()
                        $currentPid = [int]$current.ProcessId
                        if ($pidsToKill.ContainsKey($currentPid)) { continue }
                        if ($currentPid -eq $PID) { continue }
                        $baseName = ($current.Name -replace '\.exe$','')
                        if ($protectedNames -contains $baseName) { continue }
                        $pidsToKill[$currentPid] = $current
                        if ($childMap.ContainsKey($currentPid)) {
                            foreach ($child in $childMap[$currentPid]) { $queue.Enqueue($child) }
                        }
                    }
                }

                if ($pidsToKill.Count -eq 0) {
                    if ($pass -eq 1) { Write-Output "No matching processes found." }
                    break
                }

                Write-Output ""
                Write-Output "--- Kill pass ${pass}: $($pidsToKill.Count) process(es) matched ---"
                foreach ($entry in $pidsToKill.GetEnumerator()) {
                    $p = $entry.Value
                    $detail = if ($p.ExecutablePath) { $p.ExecutablePath } elseif ($p.CommandLine) { $p.CommandLine } else { "(open handle in service folder)" }
                    Write-Output "Killing: $($p.Name) (PID: $($p.ProcessId)) - $detail"
                    try {
                        Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
                        $totalKilled++
                        Write-Output "  -> Killed successfully"
                    } catch {
                        if ($_.Exception.Message -match 'Cannot find a process') {
                            Write-Output "  -> Already exited"
                        } else {
                            Write-Output "  -> Failed to kill: $($_.Exception.Message)"
                        }
                    }
                }
                Start-Sleep -Milliseconds 750
            }

            Write-Output ""
            Write-Output "===== Summary ====="
            Write-Output "Service folders found: $($foundPaths.Count)"
            Write-Output "Processes killed: $totalKilled"

            # Start TCAdmin services back up to clear any stuck service entries
            Write-Output ""
            Write-Output "Starting TCAdmin Monitor & ServiceMan..."
            try {
                Write-Output "Starting TCAdmin Monitor service..."
                Start-Service -Name "TCA2Monitor" -ErrorAction Stop
                Start-Sleep -Milliseconds 500

                Write-Output "Starting TCAdmin ServiceMan service..."
                Start-Service -Name "TCA2ServiceMan" -ErrorAction Stop

                Write-Output "Service restart completed successfully."
            } catch {
                Write-Output "ERROR during service restart: $($_.Exception.Message)"
            }
        } -ArgumentList $pathsToSearch, $ServiceID, $global:ToolsDir

        Start-TaskOutputStream -Task $task -Interval 300 -SuccessStatus "Status: Process kill complete" -ErrorPattern "ERROR during"
    }
}

function MaintOption7 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Restarting Zabbix Agent..." "Orange"
    Write-OutputBox "Restarting Zabbix Agent..."

    $task = Start-BackgroundTask -ScriptBlock {
        try {
            $services = @(Get-Service -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -match 'zabbix' -or $_.DisplayName -match 'zabbix'
            })

            if ($services.Count -eq 0) {
                Write-Output "ERROR: No Zabbix Agent service found on this machine."
                return
            }

            foreach ($svc in $services) {
                Write-Output "Found service: $($svc.DisplayName) [$($svc.Name)] - Status: $($svc.Status)"

                Write-Output "Stopping $($svc.DisplayName)..."
                Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Start-Sleep -Milliseconds 1000

                # Clear any stuck agent processes the service stop left behind
                $agentProcs = Get-Process -Name "zabbix_agentd","zabbix_agent2" -ErrorAction SilentlyContinue
                if ($agentProcs) {
                    Write-Output "Killing stuck Zabbix agent process(es)..."
                    $agentProcs | Stop-Process -Force -ErrorAction SilentlyContinue
                    Start-Sleep -Milliseconds 500
                }

                Write-Output "Starting $($svc.DisplayName)..."
                Start-Service -Name $svc.Name -ErrorAction Stop
                Write-Output "$($svc.DisplayName) restarted successfully."
            }
        } catch {
            Write-Output "ERROR: $($_.Exception.Message)"
        }
    }

    Start-TaskOutputStream -Task $task
}

#endregion

#region Steam Functions
function SteamOption1 {
    if (Test-TaskBusy) { return }
    Write-OutputBox "Starting SteamCMD server update..."
    Update-StatusLabel "Status: Awaiting Server ID..." "Orange"

    Request-Input "Please provide the Server Files SteamDB ID:" {
        param($ServerID)

        if ([string]::IsNullOrWhiteSpace($ServerID)) {
            Write-OutputBox "Server ID cannot be empty."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        Write-OutputBox "Server Files ID set to: $ServerID"
        $global:ServerID = $ServerID
        Update-StatusLabel "Status: Awaiting server folder..." "Orange"

        Request-Input "Please provide the file path for the customer's server:" {
            param($ClientFolder)

            if ([string]::IsNullOrWhiteSpace($ClientFolder)) {
                Write-OutputBox "Server folder cannot be empty."
                Update-StatusLabel "Status: Error" "Red"
                return
            }

            if (-not (Test-Path $ClientFolder)) {
                Write-OutputBox "Warning: Folder does not exist, it will be created: $ClientFolder"
            }

            Write-OutputBox "Server folder set to: $ClientFolder"
            $global:ClientFolder = $ClientFolder
            Update-StatusLabel "Status: Running SteamCMD..." "Orange"

            $SteamCmdPath = Join-Path $global:TCAdminDir "Tools\SteamCmd\steamcmd.exe"

            if (-not (Test-Path $SteamCmdPath)) {
                Write-OutputBox "ERROR: SteamCMD not found at $SteamCmdPath"
                Update-StatusLabel "Status: Error" "Red"
                return
            }

            # Create temp files for output
            $stdoutFile = [System.IO.Path]::GetTempFileName()
            $stderrFile = [System.IO.Path]::GetTempFileName()

            $argString = "+force_install_dir `"$($global:ClientFolder)`" +login anonymous +app_update $($global:ServerID) validate +quit"
            Write-OutputBox "Running SteamCMD with arguments: $argString"
            $global:TaskBusy = $true

            $process = Start-Process -FilePath $SteamCmdPath `
                              -ArgumentList $argString `
                              -NoNewWindow `
                              -RedirectStandardOutput $stdoutFile `
                              -RedirectStandardError $stderrFile `
                              -PassThru

            # Timer to stream output
            $streamTimer = New-Object System.Windows.Forms.Timer
            $streamTimer.Interval = 200

            try {
                $stdoutStream = [System.IO.File]::Open($stdoutFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                $stderrStream = [System.IO.File]::Open($stderrFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                $stdoutReader = New-Object System.IO.StreamReader($stdoutStream)
                $stderrReader = New-Object System.IO.StreamReader($stderrStream)
            } catch {
                Write-OutputBox "Warning: Could not open output streams"
            }

            $streamTimer.Add_Tick({
                try {
                    # Read stdout
                    while ($stdoutReader -and -not $stdoutReader.EndOfStream) {
                        $line = $stdoutReader.ReadLine()
                        if ($line) {
                            $outputBox.Invoke([Action]{ $outputBox.AppendText("$line`r`n") })
                        }
                    }

                    # Read stderr
                    while ($stderrReader -and -not $stderrReader.EndOfStream) {
                        $line = $stderrReader.ReadLine()
                        if ($line) {
                            $outputBox.Invoke([Action]{ $outputBox.AppendText("$line`r`n") })
                        }
                    }
                } catch {}

                if ($process.HasExited) {
                    $streamTimer.Stop()
                    $streamTimer.Dispose()

                    try {
                        if ($stdoutReader) { $stdoutReader.Close() }
                        if ($stderrReader) { $stderrReader.Close() }
                        if ($stdoutStream) { $stdoutStream.Close() }
                        if ($stderrStream) { $stderrStream.Close() }
                    } catch {}

                    Update-StatusLabel "Status: SteamCMD Complete" "Green"
                    Write-OutputBox "SteamCMD finished."
                    $global:TaskBusy = $false

                    Remove-Item $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue
                    try { $process.Dispose() } catch {}
                }
            }.GetNewClosure())

            $streamTimer.Start()
        }
    }
}

function SteamOption2 {
    if (Test-TaskBusy) { return }
    Write-OutputBox "Starting Workshop mod download..."
    Update-StatusLabel "Status: Awaiting App ID..." "Orange"

    Request-Input "Please provide the Steam App ID (e.g., 346110 for ARK):" {
        param($AppID)

        if ([string]::IsNullOrWhiteSpace($AppID)) {
            Write-OutputBox "App ID cannot be empty."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        Write-OutputBox "App ID set to: $AppID"
        $global:AppID = $AppID
        Update-StatusLabel "Status: Awaiting Workshop Mod ID..." "Orange"

        Request-Input "Please provide the Steam Workshop Mod ID:" {
            param($ModID)

            if ([string]::IsNullOrWhiteSpace($ModID)) {
                Write-OutputBox "Mod ID cannot be empty."
                Update-StatusLabel "Status: Error" "Red"
                return
            }

            Write-OutputBox "Workshop Mod ID set to: $ModID"
            $global:ModID = $ModID
            Update-StatusLabel "Status: Running SteamCMD..." "Orange"

            $SteamCmdPath = Join-Path $global:TCAdminDir "Tools\SteamCmd\steamcmd.exe"

            if (-not (Test-Path $SteamCmdPath)) {
                Write-OutputBox "ERROR: SteamCMD not found at $SteamCmdPath"
                Update-StatusLabel "Status: Error" "Red"
                return
            }

            $stdoutFile = [System.IO.Path]::GetTempFileName()
            $stderrFile = [System.IO.Path]::GetTempFileName()

            $argString = "+login anonymous +workshop_download_item $($global:AppID) $($global:ModID) +quit"
            Write-OutputBox "Running SteamCMD with arguments: $argString"
            $global:TaskBusy = $true

            $process = Start-Process -FilePath $SteamCmdPath `
                              -ArgumentList $argString `
                              -NoNewWindow `
                              -RedirectStandardOutput $stdoutFile `
                              -RedirectStandardError $stderrFile `
                              -PassThru

            $streamTimer = New-Object System.Windows.Forms.Timer
            $streamTimer.Interval = 200

            try {
                $stdoutStream = [System.IO.File]::Open($stdoutFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                $stderrStream = [System.IO.File]::Open($stderrFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                $stdoutReader = New-Object System.IO.StreamReader($stdoutStream)
                $stderrReader = New-Object System.IO.StreamReader($stderrStream)
            } catch {
                Write-OutputBox "Warning: Could not open output streams"
            }

            $streamTimer.Add_Tick({
                try {
                    while ($stdoutReader -and -not $stdoutReader.EndOfStream) {
                        $line = $stdoutReader.ReadLine()
                        if ($line) {
                            $outputBox.Invoke([Action]{ $outputBox.AppendText("$line`r`n") })
                        }
                    }

                    while ($stderrReader -and -not $stderrReader.EndOfStream) {
                        $line = $stderrReader.ReadLine()
                        if ($line) {
                            $outputBox.Invoke([Action]{ $outputBox.AppendText("$line`r`n") })
                        }
                    }
                } catch {}

                if ($process.HasExited) {
                    $streamTimer.Stop()
                    $streamTimer.Dispose()

                    try {
                        if ($stdoutReader) { $stdoutReader.Close() }
                        if ($stderrReader) { $stderrReader.Close() }
                        if ($stdoutStream) { $stdoutStream.Close() }
                        if ($stderrStream) { $stderrStream.Close() }
                    } catch {}

                    Update-StatusLabel "Status: Workshop Download Complete" "Green"
                    Write-OutputBox "SteamCMD workshop download finished."
                    $global:TaskBusy = $false

                    Remove-Item $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue
                    try { $process.Dispose() } catch {}
                }
            }.GetNewClosure())

            $streamTimer.Start()
        }
    }
}
#endregion

#region Sync Functions
function SyncOption1 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Starting Syncthing Setup..." "Orange"
    Write-OutputBox "Starting Syncthing Setup..."

    Request-Input "Enter the Machine Name (e.g., Dallas01):" {
        param($Machine)

        if ([string]::IsNullOrWhiteSpace($Machine)) {
            Write-OutputBox "Machine name cannot be empty."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        Write-OutputBox "Machine Name: $Machine"
        $global:Machine = $Machine

        Request-Input "Enter the Location (London, GTXLondon, ZareLondon, Paris, Germany, Amsterdam, Poland, Sweden, Finland, India, Russia, Dallas, NewYork, LosAngeles, Miami, Oregon, Chicago, Charlotte, Ashburn, Quebec, Vancouver, Singapore, Japan, Thailand, Sydney, Brazil, China, Reseller):" {
            param($Location)

            if ([string]::IsNullOrWhiteSpace($Location)) {
                Write-OutputBox "Location cannot be empty."
                Update-StatusLabel "Status: Error" "Red"
                return
            }

            Write-OutputBox "Location: $Location"
            $global:Location = $Location

            Request-Confirmation "Machine: $($global:Machine)`nLocation: $($global:Location)`nProceed with Syncthing setup?" {
                param($confirmed)
                if (-not $confirmed) {
                    Write-OutputBox "Setup cancelled by user."
                    Update-StatusLabel "Status: Cancelled" "Red"
                    return
                }

                Update-StatusLabel "Status: Installing Syncthing..." "Orange"

                $machineParam = $global:Machine

                $task = Start-BackgroundTask -ScriptBlock {
                    param($MachineParam, $LocationParam, $ApiUrl, $Token)

                    function WriteStep {
                        param($msg)
                        Write-Output $msg
                    }

                    try {
                        # Ensure modern TLS for GitHub / HTTPS downloads (Windows PowerShell 5.1 defaults to TLS 1.0)
                        try {
                            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
                            if ([enum]::GetNames([Net.SecurityProtocolType]) -contains 'Tls13') {
                                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls13
                            }
                        } catch {}

                        # Fetch the scheduled-task password from the API (same endpoint as maintenance install)
                        WriteStep "Fetching scheduled task password from API..."
                        $PassParam = $null
                        try {
                            $apiResponse = Invoke-RestMethod -Uri "$ApiUrl/api/password?location=$LocationParam" `
                                -Headers @{ Authorization = "Bearer $Token" } -TimeoutSec 30 -ErrorAction Stop
                            try {
                                $PassParam = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($apiResponse.password))
                            } catch {
                                $PassParam = $apiResponse.password
                            }
                        } catch {
                            WriteStep "ERROR: Failed to fetch password from API: $($_.Exception.Message)"
                            return
                        }
                        if ([string]::IsNullOrEmpty($PassParam)) {
                            WriteStep "ERROR: API returned an empty password for location '$LocationParam'."
                            return
                        }
                        WriteStep "Password retrieved from API."

                        WriteStep "Downloading Syncthing..."
                        $latestRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/syncthing/syncthing/releases/latest"
                        $zipUrl = ($latestRelease.assets | Where-Object { $_.browser_download_url -match "windows-amd64.*\.zip$" } | Select-Object -First 1 -ExpandProperty browser_download_url)

                        if (-not (Test-Path "C:\ServerSystem\Scripts")) {
                            New-Item -Path "C:\ServerSystem\Scripts" -ItemType Directory -Force | Out-Null
                        }

                        Invoke-WebRequest -Uri $zipUrl -OutFile 'C:\ServerSystem\Scripts\syncthing-windows-amd64.zip' -UseBasicParsing
                        WriteStep "Syncthing downloaded."

                        WriteStep "Downloading Syncthing Configuration..."
                        Invoke-WebRequest 'https://gtx.gg/GTX/Conf/Syncthing.zip' -OutFile 'C:\ServerSystem\Scripts\Syncthing.zip' -UseBasicParsing
                        WriteStep "Configuration downloaded."

                        WriteStep "Expanding Syncthing.zip..."
                        Expand-Archive -LiteralPath 'C:\ServerSystem\Scripts\Syncthing.zip' -DestinationPath 'C:\ServerSystem\Scripts\' -Force
                        WriteStep "Syncthing.zip expanded."

                        WriteStep "Expanding syncthing-windows-amd64.zip..."
                        if (-not (Test-Path "C:\syncthing")) {
                            New-Item -Path "C:\syncthing" -ItemType Directory -Force | Out-Null
                        }
                        Expand-Archive -LiteralPath 'C:\ServerSystem\Scripts\syncthing-windows-amd64.zip' -DestinationPath 'C:\syncthing\' -Force
                        WriteStep "Syncthing binary expanded."

                        $innerFolder = Get-ChildItem 'C:\syncthing\' -Directory | Select-Object -First 1
                        if ($innerFolder) {
                            WriteStep "Moving Syncthing files into correct folder..."
                            xcopy /s /e /y /q /i "$($innerFolder.FullName)\*" "C:\syncthing\" | Out-Null
                            Remove-Item -Path $innerFolder.FullName -Recurse -Force
                            WriteStep "Files moved."
                        }

                        WriteStep "Creating scheduled task..."
                        SCHTASKS /CREATE /TN "Syncthing" /RU Administrator /RP $PassParam /XML "C:\ServerSystem\Scripts\Syncthing.xml" /F | Out-Null
                        WriteStep "Scheduled task created."

                        WriteStep "Running Syncthing task..."
                        SCHTASKS /RUN /TN "Syncthing" | Out-Null
                        Start-Sleep -Seconds 5
                        WriteStep "Syncthing task started."

                        # Get API Key from config.xml
                        # Scheduled task runs as Administrator (/RU Administrator), so config is in that user's profile - not the launching user's
                        $configXmlPath = "C:\Users\Administrator\AppData\Local\Syncthing\config.xml"
                        $retries = 0
                        while (-not (Test-Path $configXmlPath) -and $retries -lt 30) {
                            Start-Sleep -Seconds 2
                            $retries++
                        }

                        if (Test-Path $configXmlPath) {
                            [xml]$xml = Get-Content $configXmlPath
                            $ApiKey = $xml.configuration.gui.apikey
                            $headers = @{ "X-API-Key" = $ApiKey }
                            $syncthingUrl = "http://127.0.0.1:8384"
                            WriteStep "API key retrieved from config.xml"

                            # Set device name via API (modern v1.18+ per-device endpoint)
                            WriteStep "Updating device name via API..."
                            $myId = (Invoke-RestMethod -Uri "$syncthingUrl/rest/system/status" -Headers $headers).myID
                            $device = Invoke-RestMethod -Uri "$syncthingUrl/rest/config/devices/$myId" -Method GET -Headers $headers
                            $device.name = $MachineParam
                            $body = $device | ConvertTo-Json -Depth 10
                            Invoke-RestMethod -Uri "$syncthingUrl/rest/config/devices/$myId" -Method PUT -Headers $headers -Body $body -ContentType "application/json"
                            WriteStep "Device name set to $MachineParam"

                            # Set GUI theme to dark
                            WriteStep "Applying dark theme via API..."
                            $guiConfig = Invoke-RestMethod -Uri "$syncthingUrl/rest/config/gui" -Method GET -Headers $headers
                            $guiConfig.theme = "dark"
                            $body = $guiConfig | ConvertTo-Json -Depth 10
                            Invoke-RestMethod -Uri "$syncthingUrl/rest/config/gui" -Method PUT -Headers $headers -Body $body -ContentType "application/json"
                            WriteStep "Dark theme applied."

                            # Set folder defaults via API
                            WriteStep "Applying folder defaults via API..."
                            $currentDefaults = Invoke-RestMethod -Uri "$syncthingUrl/rest/config/defaults/folder" -Method GET -Headers $headers
                            $currentDefaults.path = "C:\Users\Public\ARK"
                            $currentDefaults.ignorePerms = $true
                            $currentDefaults.rescanIntervalS = 1
                            $currentDefaults.order = "newestFirst"
                            $body = $currentDefaults | ConvertTo-Json -Depth 10
                            Invoke-RestMethod -Uri "$syncthingUrl/rest/config/defaults/folder" -Method PUT -Headers $headers -Body $body -ContentType "application/json"
                            WriteStep "Folder defaults applied."
                        } else {
                            WriteStep "Warning: Could not find Syncthing config.xml for API configuration"
                        }

                        WriteStep "Syncthing Setup Complete."

                        # Cleanup
                        $installerFiles = @(
                            'C:\ServerSystem\Scripts\syncthing-windows-amd64.zip',
                            'C:\ServerSystem\Scripts\Syncthing.zip',
                            'C:\ServerSystem\Scripts\config.xml',
                            'C:\ServerSystem\Scripts\syncthing.xml'
                        )
                        foreach ($file in $installerFiles) {
                            if (Test-Path $file) {
                                Remove-Item -Path $file -Force -ErrorAction SilentlyContinue
                            }
                        }
                    } catch {
                        WriteStep "ERROR: $($_.Exception.Message)"
                    }
                } -ArgumentList $machineParam, $global:Location, $global:UpdateApiUrl, $global:UpdateToken

                Start-TaskOutputStream -Task $task -Interval 300 -SuccessStatus "Status: Syncthing Setup Complete" -ErrorPattern "ERROR:"
            }
        }
    }
}

function SyncOption2 {
    Update-StatusLabel "Status: Restarting Syncthing..." "Orange"
    Write-OutputBox "Restarting Syncthing scheduled task..."

    try {
        SCHTASKS /END /TN "Syncthing" 2>$null | Out-Null
        Start-Sleep -Seconds 2
        SCHTASKS /RUN /TN "Syncthing" | Out-Null
        Write-OutputBox "Syncthing task restarted successfully."
        Update-StatusLabel "Status: Idle" "Green"
    } catch {
        Write-OutputBox "ERROR restarting Syncthing: $($_.Exception.Message)"
        Update-StatusLabel "Status: Error" "Red"
    }
}

function SyncOption3 {
    # Syncthing scheduled task runs as Administrator - config.xml lives there, not in the launching user's profile
    $configXmlPath = "C:\Users\Administrator\AppData\Local\Syncthing\config.xml"
    if (Test-Path $configXmlPath) {
        [xml]$xml = Get-Content $configXmlPath
        $guiAddress = $xml.configuration.gui.address
        $guiAddress = $guiAddress -replace "0.0.0.0", "127.0.0.1"
        Write-OutputBox "Opening Syncthing Web GUI at $guiAddress..."
        Start-Process "http://$guiAddress"
        Update-StatusLabel "Status: Idle" "Green"
    } else {
        Write-OutputBox "ERROR: Syncthing config.xml not found."
        Update-StatusLabel "Status: Error" "Red"
    }
}

function SyncOption4 {
    Update-StatusLabel "Status: Opening default folder..." "Orange"
    Write-OutputBox "Opening Syncthing default folder..."

    try {
        # Syncthing scheduled task runs as Administrator - config.xml lives there, not in the launching user's profile
        $configXmlPath = "C:\Users\Administrator\AppData\Local\Syncthing\config.xml"

        if (-not (Test-Path $configXmlPath)) {
            Write-OutputBox "ERROR: Syncthing config.xml not found."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        [xml]$xml = Get-Content $configXmlPath
        $ApiKey = $xml.configuration.gui.apikey
        $syncthingUrl = "http://127.0.0.1:8384"

        $currentDefaults = Invoke-RestMethod -Uri "$syncthingUrl/rest/config/defaults/folder" -Method GET -Headers @{ "X-API-Key" = $ApiKey }
        $folderPath = $currentDefaults.path

        if ([string]::IsNullOrWhiteSpace($folderPath)) {
            Write-OutputBox "Default folder path not set."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        if (Test-Path $folderPath) {
            Start-Process explorer.exe -ArgumentList $folderPath
            Write-OutputBox "Default folder opened: $folderPath"
        } else {
            Write-OutputBox "Folder does not exist: $folderPath"
        }
        Update-StatusLabel "Status: Idle" "Green"
    } catch {
        Write-OutputBox "ERROR opening default folder: $($_.Exception.Message)"
        Update-StatusLabel "Status: Error" "Red"
    }
}

function SyncOption5 {
    Update-StatusLabel "Status: Preparing to uninstall..." "Orange"
    Write-OutputBox "Preparing to uninstall Syncthing..."

    Request-Confirmation "Are you sure you want to completely uninstall Syncthing?`nThis will stop the task, delete all configs, and remove binaries." {
        param($confirmed)
        if (-not $confirmed) {
            Write-OutputBox "Uninstall cancelled by user."
            Update-StatusLabel "Status: Cancelled" "Red"
            return
        }

        try {
            Write-OutputBox "Stopping scheduled task..."
            SCHTASKS /END /TN "Syncthing" 2>$null | Out-Null

            Write-OutputBox "Deleting scheduled task..."
            SCHTASKS /DELETE /TN "Syncthing" /F 2>$null | Out-Null

            if (Test-Path "C:\syncthing") {
                Write-OutputBox "Removing Syncthing binaries from C:\syncthing..."
                Remove-Item -Path "C:\syncthing" -Recurse -Force -ErrorAction SilentlyContinue
            }

            $configPath = "$env:LOCALAPPDATA\Syncthing"
            if (Test-Path $configPath) {
                Write-OutputBox "Removing Syncthing config from $configPath..."
                Remove-Item -Path $configPath -Recurse -Force -ErrorAction SilentlyContinue
            }

            Write-OutputBox "Syncthing successfully uninstalled."
            Update-StatusLabel "Status: Idle" "Green"
        } catch {
            Write-OutputBox "ERROR uninstalling Syncthing: $($_.Exception.Message)"
            Update-StatusLabel "Status: Error" "Red"
        }
    }
}
#endregion

#region Compress Functions
function CompressOption1 {
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Awaiting folder path..." "Orange"

    Request-Input "Enter the full path of the folder to compress:" {
        param($SourceFolder)

        if ([string]::IsNullOrWhiteSpace($SourceFolder)) {
            Write-OutputBox "Folder path cannot be empty."
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        if (-not (Test-Path $SourceFolder)) {
            Write-OutputBox "ERROR: Source folder does not exist: $SourceFolder"
            Update-StatusLabel "Status: Error" "Red"
            return
        }

        $defaultOutputDir = "C:\Backups"
        if (-not (Test-Path $defaultOutputDir)) {
            New-Item -ItemType Directory -Path $defaultOutputDir -Force | Out-Null
        }

        $zipFileName = "$(Split-Path $SourceFolder -Leaf)_$(Get-Date -Format yyyyMMdd_HHmmss).zip"
        $zipPath = Join-Path $defaultOutputDir $zipFileName

        Write-OutputBox "Compressing $SourceFolder to $zipPath..."
        Update-StatusLabel "Status: Compressing..." "Orange"

        $task = Start-BackgroundTask -ScriptBlock {
            param($SourceFolder, $zipPath, $toolsDir)

            $sevenZip = Join-Path $toolsDir "7za.exe"
            if (-not (Test-Path $sevenZip)) {
                # Try alternative paths
                $altPaths = @(
                    "C:\Program Files\7-Zip\7z.exe",
                    "C:\Program Files (x86)\7-Zip\7z.exe"
                )
                foreach ($alt in $altPaths) {
                    if (Test-Path $alt) {
                        $sevenZip = $alt
                        break
                    }
                }
            }

            if (-not (Test-Path $sevenZip)) {
                Write-Output "ERROR: 7-Zip not found. Please install 7-Zip or place 7za.exe in C:\ServerSystem\Tools\"
                return
            }

            Write-Output "Starting compression of $SourceFolder..."
            Write-Output "Output: $zipPath"
            Write-Output "Using: $sevenZip"

            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $sevenZip
            $psi.Arguments = "a -tzip `"$zipPath`" `"$SourceFolder\*`" -mx=9"
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true

            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $psi
            $proc.Start() | Out-Null

            # Drain stderr asynchronously - reading it only after exit can
            # deadlock if 7-Zip fills the stderr buffer first
            $errTask = $proc.StandardError.ReadToEndAsync()
            while (-not $proc.StandardOutput.EndOfStream) {
                $line = $proc.StandardOutput.ReadLine()
                if ($line) { Write-Output $line }
            }
            $proc.WaitForExit()
            $errOutput = $errTask.Result
            if ($errOutput) { Write-Output $errOutput }

            if ($proc.ExitCode -ne 0) {
                Write-Output "ERROR: 7-Zip exited with code $($proc.ExitCode)"
            } else {
                Write-Output "Compression complete: $zipPath"
            }
            $proc.Dispose()
        } -ArgumentList $SourceFolder, $zipPath, $global:ToolsDir

        Start-TaskOutputStream -Task $task -Interval 300 -SuccessStatus "Status: Compression Complete"
    }
}
#endregion

#region Reboot Functions
function RebootOption1 {
    Request-Confirmation "Are you sure you want to UNSAFELY restart the machine?`nThis will NOT stop game servers first!" {
        param($confirmed)
        if (-not $confirmed) {
            Write-OutputBox "Reboot cancelled by user."
            Update-StatusLabel "Status: Idle" "Green"
            return
        }

        Write-OutputBox "Initiating immediate restart..."
        Update-StatusLabel "Status: Restarting..." "Orange"

        Start-BackgroundTask -ScriptBlock {
            Restart-Computer -Force
        } | Out-Null
    }
}

function RebootOption2 {
    if (Test-TaskBusy) { return }
    Request-Confirmation "Are you sure you want to SAFELY restart the machine?`nThis will stop all game servers first." {
        param($confirmed)
        if (-not $confirmed) {
            Write-OutputBox "Reboot cancelled by user."
            Update-StatusLabel "Status: Idle" "Green"
            return
        }

        Update-StatusLabel "Status: Stopping servers..." "Orange"
        Write-OutputBox "Starting safe reboot sequence..."

        # Runs in a background task: stopping a server can take up to 90 seconds,
        # which froze the UI when it ran on a WinForms timer tick
        $task = Start-BackgroundTask -ScriptBlock {
            param($userPathsString, $tcadminDir, $infoDir)

            $Paths = $userPathsString -split '\|'
            $serversToStop = New-Object System.Collections.ArrayList

            Write-Output "Scanning paths for running servers..."
            foreach ($Path in $Paths) {
                if (Test-Path $Path) {
                    Get-ChildItem -Directory -Path $Path -ErrorAction SilentlyContinue | ForEach-Object {
                        Get-ChildItem -Directory -Path $_.FullName -ErrorAction SilentlyContinue | ForEach-Object {
                            $serviceId = $_.BaseName
                            $serviceDir = Join-Path $tcadminDir "Services\$serviceId"
                            $startedFile = Join-Path $serviceDir "STARTED"
                            if (Test-Path $startedFile) {
                                [void]$serversToStop.Add(@{ ServiceID = $serviceId; ServiceDir = $serviceDir })
                                Write-Output "Server detected: $serviceId"
                            }
                        }
                    }
                }
            }

            $total = $serversToStop.Count
            if ($total -eq 0) {
                Write-Output "No running servers detected. Proceeding with reboot..."
            } else {
                Write-Output "Total servers to stop: $total"
                $stopped = 0
                $tcaBrowser = Join-Path $tcadminDir "TCAdminServiceBrowser.exe"

                foreach ($server in $serversToStop) {
                    $serviceId = $server.ServiceID
                    $serviceDir = $server.ServiceDir

                    Write-Output "Stopping server: $serviceId"

                    # Create restart marker
                    New-Item -Path $serviceDir -Name "STARTED_REBOOT" -ItemType File -Force -ErrorAction SilentlyContinue | Out-Null

                    try {
                        if (Test-Path $tcaBrowser) {
                            $process = Start-Process -FilePath $tcaBrowser `
                                                    -ArgumentList "-service=$serviceId", "-command=stop" `
                                                    -PassThru -NoNewWindow
                            $timeout = 90
                            if (-not $process.WaitForExit($timeout * 1000)) {
                                Write-Output "Service $serviceId did not stop within $timeout seconds. Killing process..."
                                $process.Kill()
                            }
                        } else {
                            Write-Output "WARNING: TCAdminServiceBrowser.exe not found - cannot stop $serviceId gracefully."
                        }

                        $stopped++
                        Write-Output "Stopped server: $serviceId ($stopped/$total)"
                    } catch {
                        Write-Output "ERROR stopping server ${serviceId}: $($_.Exception.Message)"
                    }
                }

                Write-Output "All servers stopped. Stopping TCA services..."
                Stop-Service -Name "TCA2Monitor" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue
                Stop-Service -Name "TCA2ServiceMan" -Force -ErrorAction SilentlyContinue -Confirm:$false -WarningAction SilentlyContinue

                Write-Output "Writing restart flag..."
                if (-not (Test-Path $infoDir)) {
                    New-Item -Path $infoDir -ItemType Directory -Force | Out-Null
                }
                New-Item -ItemType File -Path "$infoDir\RestartEnabled" -Force | Out-Null
            }

            Write-Output "Initiating system reboot..."
            shutdown /r /t 0
        } -ArgumentList ($global:TCAUserPaths -join '|'), $global:TCAdminDir, "C:\ServerSystem\Scripts\Info"

        Start-TaskOutputStream -Task $task -Interval 300 -SuccessStatus "Status: Rebooting..."
    }
}
#endregion

#region Self Updater
function Get-LatestAndDownload {
    param(
        [string]$FileName,
        [string]$ApiUrl,
        [string]$Token,
        [string]$OutputPath,
        [int]$MaxRetries = 3
    )
    $res = @{ Success = $false; Message = ""; Version = $null; FilePath = $null }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $requestUrl = "$ApiUrl/api/latest?filename=$([System.Uri]::EscapeDataString($FileName))"
        Write-Log "Get-LatestAndDownload: Requesting $requestUrl"
        $headers = @{ Authorization = "Bearer $Token" }

        $apiResp = Invoke-RestMethod -Uri $requestUrl -Headers $headers -Method GET -ErrorAction Stop
        if ($null -eq $apiResp) {
            $res.Message = "Empty response from API"
            return $res
        }
        $remoteVersion = $apiResp.Version
        $expectedHash  = $apiResp.Hash
        $downloadUrl   = $apiResp.DownloadUrl
        $res.Version   = $remoteVersion
        if ([string]::IsNullOrEmpty($OutputPath)) {
            $OutputPath = Join-Path -Path $env:TEMP -ChildPath ("$FileName.new")
        }
        $attempt = 0
        while ($attempt -lt $MaxRetries) {
            $attempt++
            try {
                Write-Log "Download attempt $attempt -> $OutputPath"
                # Determine if we download raw file or base64 JSON
                if ($downloadUrl) {
                    # Raw binary download
                    $wc = New-Object System.Net.WebClient
                    $wc.Headers.Add("Authorization", "Bearer $Token")
                    $wc.DownloadFile($downloadUrl, $OutputPath)
                    Write-Log "Downloaded raw file from $downloadUrl"
                } elseif ($apiResp."content_$FileName") {
                    # Base64 content from API JSON
                    $base64 = $apiResp."content_$FileName"
                    $bytes = [System.Convert]::FromBase64String($base64)
                    [System.IO.File]::WriteAllBytes($OutputPath, $bytes)
                    Write-Log "Wrote file from API base64 content"
                } else {
                    throw "No valid download URL or content found in API response."
                }
                # Compute SHA256 hash of downloaded file
                if ($expectedHash) {
                    $sha = [System.Security.Cryptography.SHA256]::Create()
                    $bytesToHash = [System.IO.File]::ReadAllBytes($OutputPath)
                    $computed = [BitConverter]::ToString($sha.ComputeHash($bytesToHash)).Replace("-", "").ToLower()
                    Write-Log "Expected hash: $expectedHash"
                    Write-Log "Computed hash: $computed"
                    if ($computed -ne $expectedHash.ToLower()) {
                        Write-Log "Hash mismatch (attempt $attempt), retrying..."
                        Remove-Item -Path $OutputPath -ErrorAction SilentlyContinue
                        Start-Sleep -Seconds (2 * $attempt)
                        continue
                    }
                }
                $res.Success  = $true
                $res.Message  = "Downloaded successfully"
                $res.FilePath = $OutputPath
                return $res
            } catch {
                Write-Log "Download attempt $attempt failed: $($_.Exception.Message)"
                $res.Message = "Download failed: $($_.Exception.Message)"
                Start-Sleep -Seconds (2 * $attempt)
            }
        }
        return $res
    } catch {
        $res.Message = "Exception: $($_.Exception.Message)"
        return $res
    }
}

function Invoke-SelfUpdate {
    param([switch]$Manual)
    if (Test-TaskBusy) { return }
    Update-StatusLabel "Status: Checking for updates..." "Orange"
    Write-OutputBox "Checking for updates (target: $($global:DownloadFileName))..."
    # Use temp path for download
    $tempOut = Join-Path -Path $env:TEMP -ChildPath ($global:DownloadFileName + ".new")
    $dl = Get-LatestAndDownload -FileName $global:DownloadFileName -ApiUrl $global:UpdateApiUrl -Token $global:UpdateToken -OutputPath $tempOut -MaxRetries $global:MaxDownloadRetries
    if (-not $dl) {
        Write-OutputBox "Update check failed (no result)."
        Update-StatusLabel "Status: Update check failed" "Red"
        return
    }
    if (-not $dl.Success) {
        if ($Manual) {
            Write-OutputBox "Update check result: $($dl.Message)"
            [System.Windows.Forms.MessageBox]::Show(("Update check: {0}" -f $dl.Message), "Update", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } else { Write-Log "Silent update check: $($dl.Message)" }
        Update-StatusLabel "Status: Up-to-date" "Green"
        return
    }
    $remoteVersion = $dl.Version
    $isNewer = $false
    try {
        $isNewer = [version]$remoteVersion -gt [version]$global:LocalVersion
    } catch {
        # Fall back to plain inequality if either version string is non-numeric
        $isNewer = ($remoteVersion -ne $global:LocalVersion)
    }
    if (-not $isNewer) {
        Write-OutputBox "No newer version found. Local: $($global:LocalVersion) Remote: $remoteVersion"
        Update-StatusLabel "Status: Up-to-date" "Green"
        return
    }
    Write-OutputBox "Update available: $remoteVersion (Local: $($global:LocalVersion))"
    Request-Confirmation "Update available (v$remoteVersion). Install and restart now?" {
        param($confirmed)
        if ($confirmed) {
            Update-StatusLabel "Status: Installing update..." "Orange"
            Write-OutputBox "Preparing update..."
            Launch-EmbeddedUpdater -TempFile $dl.FilePath -TargetFile $global:TargetExePath
            Start-Sleep -Seconds 1
            Write-OutputBox "Update scheduled. Closing application..."
            $form.Invoke([Action]{ $form.Close() })
        } else {
            Write-OutputBox "User canceled update."
            Update-StatusLabel "Status: Idle" "Green"
        }
    }
}

function Launch-EmbeddedUpdater {
    param(
        [string]$TempFile,
        [string]$TargetFile
    )
    $logDir = "C:\ServerSystem\Scripts\Logs"
    if (-not (Test-Path $logDir)) { New-Item -Path $logDir -ItemType Directory -Force | Out-Null }
    $logFile = Join-Path $logDir "EmbeddedUpdater.log"

    $tempScript = Join-Path $env:TEMP ("EmbeddedUpdater_{0}.ps1" -f ([guid]::NewGuid()))
    $scriptContent = @"
param(
    [string]`$TempFile,
    [string]`$TargetFile,
    [string]`$LogFile,
    [string]`$ScriptPath
)
function Write-Log {
    param([string]`$Message)
    try { Add-Content -Path `$LogFile -Value "`$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') - `$Message" } catch {}
}
Write-Log "Updater started. TempFile: `$TempFile, TargetFile: `$TargetFile"
try {
    # Wait until target process exits
    `$exeName = [System.IO.Path]::GetFileNameWithoutExtension(`$TargetFile)
    while (Get-Process -Name `$exeName -ErrorAction SilentlyContinue) {
        Write-Log "Waiting for `$TargetFile to exit..."
        Start-Sleep -Milliseconds 250
    }
    # Ensure target directory exists
    `$targetDir = [System.IO.Path]::GetDirectoryName(`$TargetFile)
    if (-not (Test-Path `$targetDir)) { New-Item -Path `$targetDir -ItemType Directory -Force | Out-Null }
    # Backup old file if exists
    if (Test-Path `$TargetFile) {
        `$bakPath = "`$TargetFile.bak"
        if (Test-Path `$bakPath) { Remove-Item -Path `$bakPath -Force -ErrorAction SilentlyContinue }
        Rename-Item `$TargetFile `$bakPath -Force
        Write-Log "Backed up old executable to `$bakPath"
    }
    # Copy new file
    Copy-Item -Path `$TempFile -Destination `$TargetFile -Force
    Write-Log "Copied new executable."
    # Launch new executable
    Start-Process -FilePath `$TargetFile
    Write-Log "Launched new executable successfully."
    # Delete backup immediately after launch
    if (Test-Path `$bakPath) {
        try { Remove-Item -Path `$bakPath -Force -ErrorAction Stop; Write-Log "Old backup deleted: `$bakPath" } catch { Write-Log "Failed to delete backup: `$(`$_.Exception.Message)" }
    }
    # Cleanup temp script and temp file
    Write-Log "Scheduling cleanup of temp script `$ScriptPath and temp file `$TempFile"
    Start-Process cmd.exe -ArgumentList "/c timeout 2 & del `"`$ScriptPath`" & del `"`$TempFile`"" -WindowStyle Hidden
} catch {
    Write-Log "Updater failed: `$(`$_.Exception.Message)"
}
"@
    # Save the temporary updater script
    Set-Content -Path $tempScript -Value $scriptContent -Force -Encoding UTF8
    # Launch detached PowerShell to run updater
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$tempScript`" -TempFile `"$TempFile`" -TargetFile `"$TargetFile`" -LogFile `"$logFile`" -ScriptPath `"$tempScript`"" -WindowStyle Hidden
}

# ---------- Forced startup update check with splash GUI ----------
function Invoke-StartupUpdateCheck {
    # Build splash form
    $splash = New-Object System.Windows.Forms.Form
    $splash.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $splash.StartPosition   = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $splash.Size            = New-Object System.Drawing.Size(440, 170)
    $splash.BackColor       = [System.Drawing.Color]::FromArgb(30, 30, 30)
    $splash.TopMost         = $true
    $splash.ShowInTaskbar   = $false

    $title = New-Object System.Windows.Forms.Label
    $title.Text      = "GTX Gaming Staff Tools"
    $title.ForeColor = [System.Drawing.Color]::FromArgb(255, 140, 0)
    $title.Font      = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
    $title.Size      = New-Object System.Drawing.Size(420, 30)
    $title.Location  = New-Object System.Drawing.Point(10, 18)
    $title.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $splash.Controls.Add($title)

    $status = New-Object System.Windows.Forms.Label
    $status.Text      = "Checking for updates..."
    $status.ForeColor = [System.Drawing.Color]::White
    $status.Font      = New-Object System.Drawing.Font("Segoe UI", 9)
    $status.Size      = New-Object System.Drawing.Size(420, 22)
    $status.Location  = New-Object System.Drawing.Point(10, 60)
    $status.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $splash.Controls.Add($status)

    # Custom orange marquee progress bar (WinForms ProgressBar ignores ForeColor with visual styles on)
    $progressTrack = New-Object System.Windows.Forms.Panel
    $progressTrack.BackColor = [System.Drawing.Color]::FromArgb(60, 60, 60)
    $progressTrack.Size      = New-Object System.Drawing.Size(400, 18)
    $progressTrack.Location  = New-Object System.Drawing.Point(20, 95)
    $splash.Controls.Add($progressTrack)

    $progressBar = New-Object System.Windows.Forms.Panel
    $progressBar.BackColor = [System.Drawing.Color]::FromArgb(255, 140, 0)
    $progressBar.Size      = New-Object System.Drawing.Size(100, 18)
    $progressBar.Location  = New-Object System.Drawing.Point(-100, 0)
    $progressTrack.Controls.Add($progressBar)

    $progressTimer = New-Object System.Windows.Forms.Timer
    $progressTimer.Interval = 30
    $progressTimer.Add_Tick({
        $x = $progressBar.Location.X + 8
        if ($x -gt $progressTrack.Width) { $x = -($progressBar.Width) }
        $progressBar.Location = New-Object System.Drawing.Point($x, 0)
    }.GetNewClosure())
    $progressTimer.Start()

    # Stop the marquee timer when the splash closes (any exit path)
    $splash.Add_FormClosed({
        try { $progressTimer.Stop(); $progressTimer.Dispose() } catch {}
    }.GetNewClosure())

    $versionLbl = New-Object System.Windows.Forms.Label
    $versionLbl.Text      = "Current version: v$($global:LocalVersion)"
    $versionLbl.ForeColor = [System.Drawing.Color]::Gray
    $versionLbl.Font      = New-Object System.Drawing.Font("Segoe UI", 8)
    $versionLbl.Size      = New-Object System.Drawing.Size(420, 16)
    $versionLbl.Location  = New-Object System.Drawing.Point(10, 130)
    $versionLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $splash.Controls.Add($versionLbl)

    $setStatus = {
        param($msg)
        $status.Text = $msg
        $splash.Refresh()
        [System.Windows.Forms.Application]::DoEvents()
    }

    $splash.Show()
    $splash.Refresh()
    [System.Windows.Forms.Application]::DoEvents()

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls

        # Version check
        $requestUrl = "$($global:UpdateApiUrl)/api/latest?filename=$([System.Uri]::EscapeDataString($global:DownloadFileName))"
        $headers    = @{ Authorization = "Bearer $($global:UpdateToken)" }

        $resp = $null
        try {
            $resp = Invoke-RestMethod -Uri $requestUrl -Headers $headers -Method GET -TimeoutSec 5 -ErrorAction Stop
        } catch {
            # API offline / unreachable - skip silently and load main UI
            $splash.Close(); $splash.Dispose()
            return
        }

        $remoteVersion = $resp.Version
        $isNewer = $false
        if ($remoteVersion) {
            try { $isNewer = [version]$remoteVersion -gt [version]$global:LocalVersion }
            catch { $isNewer = ($remoteVersion -ne $global:LocalVersion) }
        }
        if (-not $isNewer) {
            & $setStatus "Up to date (v$($global:LocalVersion))"
            Start-Sleep -Milliseconds 500
            $splash.Close(); $splash.Dispose()
            return
        }

        # Newer version exists - download
        & $setStatus "Update available: v$remoteVersion - downloading..."
        $tempOut = Join-Path -Path $env:TEMP -ChildPath ($global:DownloadFileName + ".new")
        $dl = Get-LatestAndDownload -FileName $global:DownloadFileName -ApiUrl $global:UpdateApiUrl -Token $global:UpdateToken -OutputPath $tempOut -MaxRetries $global:MaxDownloadRetries

        if (-not $dl -or -not $dl.Success) {
            $errMsg = if ($dl) { $dl.Message } else { "no response" }
            & $setStatus "Download failed: $errMsg - launching current version..."
            Start-Sleep -Seconds 2
            $splash.Close(); $splash.Dispose()
            return
        }

        & $setStatus "Installing update v$remoteVersion..."
        Start-Sleep -Milliseconds 400

        Launch-EmbeddedUpdater -TempFile $dl.FilePath -TargetFile $global:TargetExePath

        & $setStatus "Restarting..."
        Start-Sleep -Milliseconds 800

        $splash.Close(); $splash.Dispose()

        # Exit current process so the embedded updater can swap the file and relaunch
        [System.Environment]::Exit(0)
    } catch {
        try { & $setStatus "Update error - launching..." } catch {}
        Start-Sleep -Milliseconds 800
        try { $splash.Close(); $splash.Dispose() } catch {}
    }
}

# ---------- Install Maintenance Function ----------
function Run-MaintenanceInstall {
    if (Test-TaskBusy) { return }
    $maintType = $global:MaintType
    Request-Confirmation "Run $maintType Maintenance for location '$($global:Location)'?" {
        param($confirmed)
        if (-not $confirmed) {
            Write-OutputBox "Maintenance cancelled."
            Show-MaintMenu
            return
        }
        Write-OutputBox "Starting $maintType Maintenance for $($global:Location)..."
        Update-StatusLabel "Status: Running Maintenance" "Orange"

        $loc = $global:Location
        $apiUrl = $global:UpdateApiUrl
        $token = $global:UpdateToken

        $task = Start-BackgroundTask -ScriptBlock {
            param($Location, $ApiUrl, $Token, $MaintType)

            $Username = "Administrator"
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

            # Ensure directories
            $targetDir = "C:\ServerSystem\Scripts"
            foreach ($dir in @($targetDir, "$targetDir\Logs")) {
                if (-not (Test-Path $dir)) {
                    New-Item -ItemType Directory -Path $dir -Force | Out-Null
                }
            }

            # Fetch password from API
            $Password = $null
            try {
                $apiResponse = Invoke-RestMethod -Uri "$ApiUrl/api/password?location=$Location" `
                    -Headers @{ Authorization = "Bearer $Token" } -TimeoutSec 30 -ErrorAction Stop
                try {
                    $Password = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($apiResponse.password))
                    Write-Output "[SUCCESS] Password retrieved from API"
                } catch {
                    $Password = $apiResponse.password
                    Write-Output "[INFO] Password retrieved as plaintext from API"
                }
            } catch {
                Write-Output "[WARNING] Failed to fetch password: $($_.Exception.Message)"
            }

            # Download maintenance tools
            foreach ($file in @("AutoStart.exe", "AutoUpdater.exe", "StaffTool.exe")) {
                $tempFile = Join-Path $env:TEMP $file
                try {
                    $requestUrl = "$ApiUrl/api/latest?filename=$([Uri]::EscapeDataString($file))"
                    $headers = @{ Authorization = "Bearer $Token" }
                    $apiResp = Invoke-RestMethod -Uri $requestUrl -Headers $headers -Method GET -TimeoutSec 30 -ErrorAction Stop

                    $downloaded = $false
                    for ($attempt = 1; $attempt -le 3; $attempt++) {
                        $wc = $null
                        try {
                            if ($apiResp.DownloadUrl) {
                                $wc = New-Object System.Net.WebClient
                                $wc.Headers.Add("Authorization", "Bearer $Token")
                                $wc.DownloadFile($apiResp.DownloadUrl, $tempFile)
                            } elseif ($apiResp."content_$file") {
                                [IO.File]::WriteAllBytes($tempFile, [Convert]::FromBase64String($apiResp."content_$file"))
                            } else { throw "No download URL or content" }

                            if ($apiResp.Hash) {
                                $sha = [Security.Cryptography.SHA256]::Create()
                                try {
                                    $computed = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($tempFile))).Replace("-","").ToLower()
                                    if ($computed -ne $apiResp.Hash.ToLower()) {
                                        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
                                        Start-Sleep -Seconds (2 * $attempt)
                                        continue
                                    }
                                } finally { $sha.Dispose() }
                            }

                            $finalPath = Join-Path $targetDir $file
                            Move-Item $tempFile $finalPath -Force -ErrorAction SilentlyContinue
                            Add-MpPreference -ExclusionPath $finalPath -ErrorAction SilentlyContinue
                            Write-Output "[SUCCESS] Installed: $file (v$($apiResp.Version))"
                            $downloaded = $true
                            break
                        }
                        catch { Start-Sleep -Seconds (2 * $attempt) }
                        finally { if ($wc) { $wc.Dispose() } }
                    }
                    if (-not $downloaded) { Write-Output "[FAILED] Could not download: $file" }
                } catch {
                    Write-Output "[ERROR] $file - $($_.Exception.Message)"
                }
            }

            # Download XML files
            try {
                if ($MaintType -eq "Reseller") {
                    # Reseller uses XMLRS.zip regardless of location
                    $wc = New-Object System.Net.WebClient
                    try { $wc.DownloadFile("https://gtx.gg/Files/XMLRS.zip", "$targetDir\XMLRS.zip") }
                    finally { $wc.Dispose() }
                    Expand-Archive -Path "$targetDir\XMLRS.zip" -DestinationPath $targetDir -Force
                    Write-Output "[SUCCESS] Downloaded and extracted Reseller XML files"
                } else {
                    # Full uses region-specific XML
                    $EURegions = @("London","GTXLondon","ZareLondon","Paris","Germany","Amsterdam","Poland","Sweden","Finland","Russia","Spain","Singapore","Japan","Sydney","India","Thailand","China")
                    $USRegions = @("Brazil","Dallas","NewYork","LosAgneles","LosAngeles","Miami","Charlotte","Oregon","Chicago","Ashburn","Quebec","Denver")

                    if ($Location -in $EURegions) {
                        $wc = New-Object System.Net.WebClient
                        try { $wc.DownloadFile("https://gtx.gg/Files/XMLEU.zip", "$targetDir\XMLEU.zip") }
                        finally { $wc.Dispose() }
                        Expand-Archive -Path "$targetDir\XMLEU.zip" -DestinationPath $targetDir -Force
                        Write-Output "[SUCCESS] Downloaded and extracted EU XML files"
                    } elseif ($Location -in $USRegions) {
                        $wc = New-Object System.Net.WebClient
                        try { $wc.DownloadFile("https://gtx.gg/Files/XMLUS.zip", "$targetDir\XMLUS.zip") }
                        finally { $wc.Dispose() }
                        Expand-Archive -Path "$targetDir\XMLUS.zip" -DestinationPath $targetDir -Force
                        Write-Output "[SUCCESS] Downloaded and extracted US XML files"
                    } else {
                        Write-Output "[WARNING] Location '$Location' not in region list - XML download skipped"
                    }
                }
            } catch {
                Write-Output "[WARNING] XML download failed: $($_.Exception.Message)"
            }

            # Create scheduled tasks
            if ($Password) {
                foreach ($taskDef in @(@{ Name="Auto Starter"; XML="AutoStarter.xml" }, @{ Name="Auto Updater"; XML="AutoUpdater.xml" })) {
                    $xmlPath = Join-Path $targetDir $taskDef.XML
                    if (Test-Path $xmlPath) {
                        SCHTASKS /CREATE /TN $taskDef.Name /RU $Username /RP $Password /XML $xmlPath /F 2>&1 | Out-Null
                        Write-Output "[SUCCESS] Created scheduled task: $($taskDef.Name)"
                    } else {
                        Write-Output "[WARNING] Task XML not found: $($taskDef.XML)"
                    }
                }
            } else {
                Write-Output "[WARNING] Skipping scheduled tasks - no password available"
            }

            # Cleanup downloaded XML and zip files
            $cleanupFiles = @(
                "$targetDir\AutoStarter.xml",
                "$targetDir\AutoUpdater.xml",
                "$targetDir\XMLEU.zip",
                "$targetDir\XMLUS.zip",
                "$targetDir\XMLRS.zip"
            )
            foreach ($cleanFile in $cleanupFiles) {
                if (Test-Path $cleanFile) {
                    Remove-Item $cleanFile -Force -ErrorAction SilentlyContinue
                    Write-Output "[CLEANUP] Removed: $(Split-Path $cleanFile -Leaf)"
                }
            }

            Write-Output "Maintenance installation complete."
        } -ArgumentList @($loc, $apiUrl, $token, $maintType)

        Start-TaskOutputStream -Task $task -SuccessStatus "Status: Maintenance Complete" -ErrorPattern "ERROR|FAILED" -OnComplete { Show-MainMenu }
    }
}
#endregion

#region Menu System
function Show-MenuPanel {
    param([string]$Title, [array]$Buttons)

    # Abandon any pending input prompt so a stale callback can't fire later
    $global:CurrentInputCallback = $null

    # Dispose replaced controls - Controls.Clear() alone leaks window handles over time
    while ($menuPanel.Controls.Count -gt 0) {
        $old = $menuPanel.Controls[0]
        $menuPanel.Controls.RemoveAt(0)
        $old.Dispose()
    }

    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = "Fill"
    $layout.RowCount = 2
    $layout.ColumnCount = 1
    $layout.BackColor = $script:ThemeColors.PanelBg
    $layout.Padding = New-Object Windows.Forms.Padding(6,0,6,0)
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent,100)))
    [void]$menuPanel.Controls.Add($layout)

    # Title Label
    $lbl = New-Object Windows.Forms.Label
    $lbl.Text = $Title
    $lbl.Font = New-Object Drawing.Font("Segoe UI",20,[Drawing.FontStyle]::Bold)
    $lbl.AutoSize = $true
    $lbl.BackColor = $script:ThemeColors.PanelBg
    $lbl.ForeColor = $script:ThemeColors.AccentOrange
    $lbl.Padding = "8,22,8,18"
    [void]$layout.Controls.Add($lbl,0,0)

    # Button Panel
    $panel = New-Object Windows.Forms.FlowLayoutPanel
    $panel.Dock = "Fill"
    $panel.WrapContents = $false
    $panel.FlowDirection = "TopDown"
    $panel.AutoScroll = $true
    $panel.BackColor = $script:ThemeColors.PanelBg
    $panel.Padding = New-Object Windows.Forms.Padding(4,0,4,0)
    [void]$layout.Controls.Add($panel,0,1)

    # Apply dark scrollbar to menu panel
    try {
        if (([System.Management.Automation.PSTypeName]'DarkModeHelper').Type) {
            [DarkModeHelper]::EnableDarkMode($panel.Handle)
        }
    } catch {}

    foreach ($b in $Buttons) {
        $btn = New-Object Windows.Forms.Button
        $btn.Width = 250
        $btn.Height = 36
        $btn.Margin = "4,3,4,3"
        $btn.FlatStyle = "Flat"
        $btn.FlatAppearance.BorderSize = 1
        $btn.FlatAppearance.BorderColor = $script:ThemeColors.BorderDark
        $btn.FlatAppearance.MouseOverBackColor = $script:ThemeColors.ButtonHover
        $btn.FlatAppearance.MouseDownBackColor = $script:ThemeColors.ButtonPressed
        $btn.BackColor = $script:ThemeColors.ButtonBg
        $btn.ForeColor = $script:ThemeColors.TextPrimary
        $btn.Font = New-Object Drawing.Font("Segoe UI",10,[Drawing.FontStyle]::Regular)
        $btn.Cursor = [System.Windows.Forms.Cursors]::Hand

        $btn.Text = "  " + $b.Label
        $btn.TextAlign = "MiddleLeft"
        $btn.Padding = New-Object Windows.Forms.Padding(10,0,0,0)

        if ($b.Tooltip) {
            $toolTip.SetToolTip($btn, $b.Tooltip)
        }
        $btn.Add_Click($b.Action)
        [void]$panel.Controls.Add($btn)
    }
}

function Show-MainMenu {
    Show-MenuPanel "Main Menu" @(
        @{ Label="TCAdmin Tools"; Action={ Show-TCAdminMenu }; Tooltip="TCAdmin service management tools" }
        @{ Label="Maintenance Tools"; Action={ Show-MaintMenu }; Tooltip="System maintenance and cleanup tools" }
        @{ Label="Steam Tools"; Action={ Show-SteamMenu }; Tooltip="SteamCMD server and workshop tools" }
        @{ Label="Cluster Tools"; Action={ Show-SyncMenu }; Tooltip="Syncthing cluster management" }
        @{ Label="Compression Tools"; Action={ Show-CompressMenu }; Tooltip="File compression utilities" }
        @{ Label="Machine Reboot"; Action={ Show-RebootMenu }; Tooltip="Safe and unsafe reboot options" }
        @{ Label="Check For Updates"; Action={ Invoke-SelfUpdate -Manual }; Tooltip="Check for StaffTool updates" }
        @{ Label="Exit"; Action={ $form.Close() }; Tooltip="Exit the application" }
    )
}

function Show-TCAdminMenu {
    Show-MenuPanel "TCAdmin Tools" @(
        @{ Label="[AUTO] Monitor + ServiceMan"; Action={ TCAOption1 }; Tooltip="Restart both TCAdmin Monitor and ServiceMan services" }
        @{ Label="[AUTO] Monitor Only"; Action={ TCAOption2 }; Tooltip="Restart TCAdmin Monitor service only" }
        @{ Label="[AUTO] ServiceMan Only"; Action={ TCAOption3 }; Tooltip="Restart TCAdmin ServiceMan service only" }
        @{ Label="[Manual] Monitor + ServiceMan"; Action={ TCAOption4 }; Tooltip="Start TCAdmin Monitor and ServiceMan on desktop" }
        @{ Label="[Manual] Monitor Only"; Action={ TCAOption5 }; Tooltip="Start TCAdmin Monitor on desktop" }
        @{ Label="[Manual] ServiceMan Only"; Action={ TCAOption6 }; Tooltip="Start TCAdmin ServiceMan on desktop" }
        @{ Label="Update TCAdmin"; Action={ TCAOption7 }; Tooltip="Update TCAdmin to a specific version" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

function Show-MaintMenu {
    Show-MenuPanel "Maintenance Tools" @(
        @{ Label="Install Maintenance"; Action={ Show-InstallMaintMenu }; Tooltip="Install maintenance tools (AutoStart, AutoUpdater, StaffTool)" }
        @{ Label="Find Large LOG Files"; Action={ Invoke-LargeFileScan -Extension "log" }; Tooltip="Find LOG files larger than 80MB" }
        @{ Label="Find Large RPT Files"; Action={ Invoke-LargeFileScan -Extension "rpt" }; Tooltip="Find RPT files larger than 80MB" }
        @{ Label="Find Large TXT Files"; Action={ Invoke-LargeFileScan -Extension "txt" }; Tooltip="Find TXT files larger than 80MB" }
        @{ Label="WinDirStat"; Action={ MaintOption4 }; Tooltip="Open WinDirStat for disk analysis (installs if needed)" }
        @{ Label="Junk Flusher"; Action={ MaintOption5 }; Tooltip="Remove temporary and junk files from system" }
        @{ Label="Kill Service Processes"; Action={ MaintOption6 }; Tooltip="Kill all processes for a TCAdmin Service ID" }
        @{ Label="Restart Zabbix Agent"; Action={ MaintOption7 }; Tooltip="Restart the Zabbix monitoring agent service" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

function Show-SteamMenu {
    Show-MenuPanel "Steam Tools" @(
        @{ Label="Update Server"; Action={ SteamOption1 }; Tooltip="Update a game server via SteamCMD" }
        @{ Label="Download Workshop Mod"; Action={ SteamOption2 }; Tooltip="Download a Steam Workshop mod" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

function Show-SyncMenu {
    Show-MenuPanel "Cluster Tools" @(
        @{ Label="Install Syncthing"; Action={ SyncOption1 }; Tooltip="Install and configure Syncthing" }
        @{ Label="Restart Syncthing"; Action={ SyncOption2 }; Tooltip="Restart the Syncthing scheduled task" }
        @{ Label="Open Syncthing GUI"; Action={ SyncOption3 }; Tooltip="Open Syncthing web interface" }
        @{ Label="Open Sync Folder"; Action={ SyncOption4 }; Tooltip="Open the default Syncthing folder" }
        @{ Label="Uninstall Syncthing"; Action={ SyncOption5 }; Tooltip="Completely remove Syncthing" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

function Show-CompressMenu {
    Show-MenuPanel "Compression Tools" @(
        @{ Label="Compress Folder"; Action={ CompressOption1 }; Tooltip="Compress any folder to ZIP using 7-Zip" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

function Show-RebootMenu {
    Show-MenuPanel "Reboot Tools" @(
        @{ Label="[SAFE] Reboot Machine"; Action={ RebootOption2 }; Tooltip="Stop all game servers before rebooting" }
        @{ Label="[UNSAFE] Reboot Machine"; Action={ RebootOption1 }; Tooltip="Immediate reboot without stopping servers" }
        @{ Label="Back"; Action={ Show-MainMenu } }
    )
}

# ---------- Install Maintenance Menus ----------
function Show-InstallMaintMenu {
    Show-MenuPanel "Maintenance Type" @(
        @{ Label="Full Maintenance"; Action={ $global:MaintType = "Full"; Update-StatusLabel "Status: Full Maintenance Initiating" "Orange"; Show-InstallLocMenu }; Tooltip="Install maintenance from Full prep" }
        @{ Label="Reseller Maintenance"; Action={ $global:MaintType = "Reseller"; Update-StatusLabel "Status: Reseller Maintenance Initiating" "Orange"; Show-InstallLocMenu }; Tooltip="Install maintenance from Reseller prep" }
        @{ Label="Back"; Action={ Show-MaintMenu } }
    )
}
function Show-InstallLocMenu {
    Show-MenuPanel "Region Selection" @(
        @{ Label="UK"; Action={ Show-InstallUKMenu } }
        @{ Label="EU"; Action={ Show-InstallEUMenu } }
        @{ Label="US"; Action={ Show-InstallUSMenu } }
        @{ Label="Canada"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Quebec"; $global:Region = "US"; Write-OutputBox "Location Selected: Canada"; Run-MaintenanceInstall } }
        @{ Label="Brazil"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Brazil"; $global:Region = "EU"; Write-OutputBox "Location Selected: Brazil"; Run-MaintenanceInstall } }
        @{ Label="Asia"; Action={ Show-InstallASMenu } }
        @{ Label="Australia"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Sydney"; $global:Region = "EU"; Write-OutputBox "Location Selected: Australia"; Run-MaintenanceInstall } }
        @{ Label="Back"; Action={ Show-InstallMaintMenu } }
    )
}
function Show-InstallUKMenu {
    Show-MenuPanel "UK Locations" @(
        @{ Label="London"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "London"; $global:Region = "EU"; Write-OutputBox "Location Selected: London"; Run-MaintenanceInstall } }
        @{ Label="GTX DC"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "GTXLondon"; $global:Region = "EU"; Write-OutputBox "Location Selected: GTX DC London"; Run-MaintenanceInstall } }
        @{ Label="Zare"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "ZareLondon"; $global:Region = "EU"; Write-OutputBox "Location Selected: Zare London"; Run-MaintenanceInstall } }
        @{ Label="Back"; Action={ Show-InstallLocMenu } }
    )
}
function Show-InstallEUMenu {
    Show-MenuPanel "EU Locations" @(
        @{ Label="Paris"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Paris"; $global:Region = "EU"; Write-OutputBox "Location Selected: Paris"; Run-MaintenanceInstall } }
        @{ Label="Germany"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Germany"; $global:Region = "EU"; Write-OutputBox "Location Selected: Germany"; Run-MaintenanceInstall } }
        @{ Label="Amsterdam"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Amsterdam"; $global:Region = "EU"; Write-OutputBox "Location Selected: Amsterdam"; Run-MaintenanceInstall } }
        @{ Label="Poland"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Poland"; $global:Region = "EU"; Write-OutputBox "Location Selected: Poland"; Run-MaintenanceInstall } }
        @{ Label="Sweden"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Sweden"; $global:Region = "EU"; Write-OutputBox "Location Selected: Sweden"; Run-MaintenanceInstall } }
        @{ Label="Finland"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Finland"; $global:Region = "EU"; Write-OutputBox "Location Selected: Finland"; Run-MaintenanceInstall } }
        @{ Label="Spain"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Spain"; $global:Region = "EU"; Write-OutputBox "Location Selected: Spain"; Run-MaintenanceInstall } }
        @{ Label="Russia"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Russia"; $global:Region = "EU"; Write-OutputBox "Location Selected: Russia"; Run-MaintenanceInstall } }
        @{ Label="Back"; Action={ Show-InstallLocMenu } }
    )
}
function Show-InstallUSMenu {
    Show-MenuPanel "US Locations" @(
        @{ Label="Dallas"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Dallas"; $global:Region = "US"; Write-OutputBox "Location Selected: Dallas"; Run-MaintenanceInstall } }
        @{ Label="New York"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "NewYork"; $global:Region = "US"; Write-OutputBox "Location Selected: New York"; Run-MaintenanceInstall } }
        @{ Label="Los Angeles"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "LosAgneles"; $global:Region = "US"; Write-OutputBox "Location Selected: Los Angeles"; Run-MaintenanceInstall } }
        @{ Label="Miami"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Miami"; $global:Region = "US"; Write-OutputBox "Location Selected: Miami"; Run-MaintenanceInstall } }
        @{ Label="Chicago"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Chicago"; $global:Region = "US"; Write-OutputBox "Location Selected: Chicago"; Run-MaintenanceInstall } }
        @{ Label="Oregon"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Oregon"; $global:Region = "US"; Write-OutputBox "Location Selected: Oregon"; Run-MaintenanceInstall } }
        @{ Label="Charlotte"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Charlotte"; $global:Region = "US"; Write-OutputBox "Location Selected: Charlotte"; Run-MaintenanceInstall } }
        @{ Label="Denver"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Denver"; $global:Region = "US"; Write-OutputBox "Location Selected: Denver"; Run-MaintenanceInstall } }
        @{ Label="Ashburn"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Ashburn"; $global:Region = "US"; Write-OutputBox "Location Selected: Ashburn"; Run-MaintenanceInstall } }
        @{ Label="Back"; Action={ Show-InstallLocMenu } }
    )
}
function Show-InstallASMenu {
    Show-MenuPanel "AS Locations" @(
        @{ Label="India"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "India"; $global:Region = "EU"; Write-OutputBox "Location Selected: India"; Run-MaintenanceInstall } }
        @{ Label="Singapore"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Singapore"; $global:Region = "EU"; Write-OutputBox "Location Selected: Singapore"; Run-MaintenanceInstall } }
        @{ Label="Thailand"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Thailand"; $global:Region = "EU"; Write-OutputBox "Location Selected: Thailand"; Run-MaintenanceInstall } }
        @{ Label="Hong Kong"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "China"; $global:Region = "EU"; Write-OutputBox "Location Selected: Hong Kong"; Run-MaintenanceInstall } }
        @{ Label="Japan"; Action={ Update-StatusLabel "Status: Location Chosen" "Orange"; $global:Location = "Japan"; $global:Region = "EU"; Write-OutputBox "Location Selected: Japan"; Run-MaintenanceInstall } }
        @{ Label="Back"; Action={ Show-InstallLocMenu } }
    )
}
#endregion

#region GUI Initialization
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---------- Forced update check with splash GUI (before main UI loads) ----------
# Only enforce when running as compiled EXE; skip in -DevMode and when running raw .ps1
if ($global:IsCompiledExe -and -not $DevMode) {
    Invoke-StartupUpdateCheck
}

Show-MainMenu

# Add Defender exclusion for scripts folder (silently fail if not available)
try {
    Add-MpPreference -ExclusionPath "C:\ServerSystem\Scripts" -ErrorAction SilentlyContinue
} catch {
    # Defender might not be available or accessible
}

# Apply dark mode to form and scrollable controls
try {
    if ([System.Management.Automation.PSTypeName]'DarkModeHelper') {
        # Dark title bar
        [DarkModeHelper]::EnableDarkTitleBar($form.Handle)
        # Dark scrollbars for output box
        [DarkModeHelper]::EnableDarkMode($outputBox.Handle)
    }
} catch {
    # Dark mode not available
}

# Stop any still-running background tasks when the window closes
$form.Add_FormClosing({
    foreach ($t in @($global:ActiveTasks)) {
        Stop-BackgroundTask $t
    }
})

# Show the form
$form.ShowDialog() | Out-Null

try {
    if ($global:InstanceMutex) {
        $global:InstanceMutex.ReleaseMutex()
        $global:InstanceMutex.Dispose()
    }
} catch {}

Write-Log "Application exit."
#endregion
