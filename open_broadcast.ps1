# Press "Manage Broadcast" once OBS is ready, so its dialog opens pre-filled.
# It presses nothing else: creating the broadcast and going live stay with you.
param([int]$TimeoutSeconds = 60)

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$ui = [System.Windows.Automation.AutomationElement]
# Windows sees it as a check box: OBS keeps it pressed once a broadcast is ready.
$isCheckBox = New-Object System.Windows.Automation.PropertyCondition(
    $ui::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox)
$named = New-Object System.Windows.Automation.PropertyCondition($ui::NameProperty, "Manage Broadcast")
$condition = New-Object System.Windows.Automation.AndCondition($isCheckBox, $named)

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 1
    $obs = Get-Process obs64 -ErrorAction SilentlyContinue | Select-Object -First 1
    # Give OBS a few seconds to load the scenes and move into place first.
    if (-not $obs -or $obs.MainWindowHandle -eq 0 -or ((Get-Date) - $obs.StartTime).TotalSeconds -lt 7) {
        continue
    }
    try {
        $window = $ui::FromHandle($obs.MainWindowHandle)
        $button = $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
        # The button shows up only after OBS has logged in to YouTube.
        if ($button -and $button.Current.IsEnabled) {
            $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            "Opened Manage Broadcast."
            exit 0
        }
    } catch {
        # OBS is still building its window. Try again.
    }
}
"Could not find the Manage Broadcast button. Click it in OBS."
exit 1
