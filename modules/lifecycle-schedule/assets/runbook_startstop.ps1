<#
.SYNOPSIS
    Enterprise Start/Stop Runbook basierend auf Tags fuer VMs, SQL Managed Instances,
    Azure Firewalls und Application Gateways.
    Tags: Schedule_Active, Schedule_Pattern, Schedule_Start, Schedule_Stop, Schedule_TimeZone

.DESCRIPTION
    Das Runbook liest die Automation-Variable "WhatIfMode" (bool). Wenn true, werden
    keine echten Aktionen ausgefuehrt. Die Variable kann im Portal ohne IaC-Aenderung
    umgestellt werden.

    Azure Firewall – Stop/Start:
      Stop: Firewall wird dealloziiert. VNet-ID und PIP-IDs werden als Automation-Variablen
            gespeichert (Prafix "afw-{name}-"), damit der naechste Start die Allokation
            wiederherstellen kann.
      Start: Allokationsinfos werden aus Automation-Variablen gelesen; Firewall wird
             re-alloziert und per Set-AzFirewall aktualisiert.

    Application Gateway – Stop/Start:
      Stop:  Stop-AzApplicationGateway
      Start: Start-AzApplicationGateway
#>

param(
    [bool]$whatif = $true
)

# ---------------------------------------------------------------------------
# WhatIf-Modus aus Automation-Variable ueberschreiben
# ---------------------------------------------------------------------------

$whatifOverride = Get-AutomationVariable -Name "WhatIfMode" -ErrorAction SilentlyContinue
if ($null -ne $whatifOverride) {
    try {
        $whatif = [System.Convert]::ToBoolean($whatifOverride)
    }
    catch {
        Write-Warning "WhatIfMode-Variable hat ungueltigen Wert '$whatifOverride'. Verwende param-Default: $whatif"
    }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Zeitzone / Schedule
# ---------------------------------------------------------------------------

function Resolve-TimeZoneInfo {
    param ([string]$TimeZoneId)

    $inputTimeZone = if ([string]::IsNullOrWhiteSpace($TimeZoneId)) { "Europe/Berlin" } else { $TimeZoneId.Trim() }

    $ianaToWindows = @{
        "Europe/Berlin" = "W. Europe Standard Time"
        "Etc/UTC"       = "UTC"
    }
    $windowsToIana = @{
        "W. Europe Standard Time" = "Europe/Berlin"
        "UTC"                     = "Etc/UTC"
    }

    $candidateIds = @($inputTimeZone)
    if ($ianaToWindows.ContainsKey($inputTimeZone)) { $candidateIds += $ianaToWindows[$inputTimeZone] }
    if ($windowsToIana.ContainsKey($inputTimeZone)) { $candidateIds += $windowsToIana[$inputTimeZone] }

    foreach ($candidateId in ($candidateIds | Select-Object -Unique)) {
        try { return [System.TimeZoneInfo]::FindSystemTimeZoneById($candidateId) }
        catch { continue }
    }

    throw "Ungueltige Schedule_TimeZone '$TimeZoneId'. Erwartet eine gueltige IANA- (z.B. Europe/Berlin) oder Windows-Zeitzone."
}

function Get-LocalScheduleContext {
    param ([string]$TimeZoneId)

    $resolvedTimeZone = Resolve-TimeZoneInfo -TimeZoneId $TimeZoneId
    $localNow         = [System.TimeZoneInfo]::ConvertTimeFromUtc((Get-Date).ToUniversalTime(), $resolvedTimeZone)

    return [pscustomobject]@{
        TimeZoneId  = $resolvedTimeZone.Id
        LocalNow    = $localNow
        CurrentDay  = $localNow.DayOfWeek
        CurrentTime = $localNow.TimeOfDay
        IsWeekend   = ($localNow.DayOfWeek -eq "Saturday" -or $localNow.DayOfWeek -eq "Sunday")
    }
}

function Convert-ScheduleTimeToTimeSpan {
    param ([string]$Value, [string]$TagName, [string]$ResourceName)

    $valueText = if ($null -eq $Value) { "" } else { $Value.Trim() }
    if ($valueText -notmatch '^(?:[01]\d|2[0-3]):[0-5]\d$') {
        throw "Ressource '$ResourceName' hat fuer $TagName einen ungueltigen Wert '$Value'. Erwartet wird HH:mm."
    }

    return (New-TimeSpan -Hours ([int]$valueText.Substring(0, 2)) -Minutes ([int]$valueText.Substring(3, 2)))
}

function Get-AutomationStringVariableSafe {
    param ([string]$Name, [string]$DefaultValue)

    try {
        $value = Get-AutomationVariable -Name $Name -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace([string]$value)) { return $DefaultValue }
        return [string]$value
    }
    catch { return $DefaultValue }
}

function Get-TargetState {
    param ([pscustomobject]$Resource)

    $schedulePattern  = $Resource.schedulePattern
    $scheduleTimeZone = if ([string]::IsNullOrWhiteSpace($Resource.scheduleTimeZone)) { "Europe/Berlin" } else { $Resource.scheduleTimeZone }
    $context          = Get-LocalScheduleContext -TimeZoneId $scheduleTimeZone
    $applyWeekendStop = $false

    switch ($schedulePattern) {
        "24x7" {
            return [pscustomobject]@{ TargetState = "Start"; Reason = "Profil 24x7"; Context = $context }
        }
        "WeekendOff" {
            $targetState = if ($context.IsWeekend) { "Stop" } else { "Start" }
            return [pscustomobject]@{ TargetState = $targetState; Reason = "Profil WeekendOff"; Context = $context }
        }
        "BusinessHours" {
            $applyWeekendStop = $true
            $businessHoursStart = Get-AutomationStringVariableSafe -Name "BusinessHoursStart" -DefaultValue "07:00"
            $businessHoursStop  = Get-AutomationStringVariableSafe -Name "BusinessHoursStop"  -DefaultValue "19:00"
            $startTime = Convert-ScheduleTimeToTimeSpan -Value $businessHoursStart -TagName "BusinessHoursStart" -ResourceName $Resource.name
            $stopTime  = Convert-ScheduleTimeToTimeSpan -Value $businessHoursStop  -TagName "BusinessHoursStop"  -ResourceName $Resource.name
        }
        "Custom" {
            $startTime = Convert-ScheduleTimeToTimeSpan -Value $Resource.scheduleStart -TagName "Schedule_Start" -ResourceName $Resource.name
            $stopTime  = Convert-ScheduleTimeToTimeSpan -Value $Resource.scheduleStop  -TagName "Schedule_Stop"  -ResourceName $Resource.name
        }
        "CustomWeekendOff" {
            $applyWeekendStop = $true
            $startTime = Convert-ScheduleTimeToTimeSpan -Value $Resource.scheduleStart -TagName "Schedule_Start" -ResourceName $Resource.name
            $stopTime  = Convert-ScheduleTimeToTimeSpan -Value $Resource.scheduleStop  -TagName "Schedule_Stop"  -ResourceName $Resource.name
        }
        default {
            throw "Ressource '$($Resource.name)' hat ein nicht unterstuetztes Schedule_Pattern '$schedulePattern'."
        }
    }

    if ($applyWeekendStop -and $context.IsWeekend) {
        $targetState = "Stop"
    }
    elseif ($context.CurrentTime -ge $startTime -and $context.CurrentTime -lt $stopTime) {
        $targetState = "Start"
    }
    else {
        $targetState = "Stop"
    }

    return [pscustomobject]@{ TargetState = $targetState; Reason = "Profil $schedulePattern"; Context = $context }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Virtual Machine
# ---------------------------------------------------------------------------

function Get-VmPowerState {
    param ([string]$ResourceGroupName, [string]$Name)

    $vm         = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $Name -Status
    $powerState = $vm.Statuses | Where-Object { $_.Code -like "PowerState/*" } | Select-Object -First 1
    if ($null -eq $powerState) { return $null }
    return $powerState.DisplayStatus
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – SQL Managed Instance
# ---------------------------------------------------------------------------

function Test-SqlInstanceReadyForAction {
    param ([string]$ResourceGroupName, [string]$Name)
    return ($null -ne (Get-AzSqlInstance -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue))
}

function Get-SqlInstanceRuntimeState {
    param ([string]$ResourceGroupName, [string]$Name)

    $instance = Get-AzSqlInstance -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $instance) { return $null }

    $resource  = Get-AzResource -ResourceId $instance.Id -ErrorAction SilentlyContinue
    if ($null -eq $resource) { return $null }

    $state = $resource.Properties | Select-Object -ExpandProperty "state" -ErrorAction SilentlyContinue
    $candidateState = if ($null -ne $state -and -not [string]::IsNullOrWhiteSpace([string]$state)) { [string]$state } else { "Unknown" }

    return [pscustomobject]@{ Instance = $instance; RawState = $candidateState; NormalizedState = $candidateState }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Azure Firewall
# ---------------------------------------------------------------------------

function Get-FirewallOperationalState {
    param ([string]$ResourceGroupName, [string]$Name)

    $azFw = Get-AzFirewall -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $azFw) { return $null }

    # Alloziert = mindestens eine IpConfiguration hat eine Subnet-Referenz
    $isAllocated = $azFw.IpConfigurations | Where-Object { $null -ne $_.Subnet } | Select-Object -First 1
    $state = if ($null -ne $isAllocated) { "Allocated" } else { "Deallocated" }

    return [pscustomobject]@{ Firewall = $azFw; State = $state }
}

function Save-FirewallAllocationInfo {
    param (
        [string]$FirewallName,
        [object]$Firewall,
        [string]$AutomationAccountName,
        [string]$AutomationAccountResourceGroup
    )

    $vnetId = $Firewall.IpConfigurations[0].Subnet.Id -replace "/subnets/[^/]+$", ""
    $pipIds = ($Firewall.IpConfigurations |
               Where-Object { $null -ne $_.PublicIpAddress } |
               ForEach-Object { $_.PublicIpAddress.Id }) -join ","
    $mgmtPipId = if ($null -ne $Firewall.ManagementIpConfiguration -and
                     $null -ne $Firewall.ManagementIpConfiguration.PublicIpAddress) {
        $Firewall.ManagementIpConfiguration.PublicIpAddress.Id
    } else { "" }

    $vars = @{
        "afw-$FirewallName-vnet-id"    = $vnetId
        "afw-$FirewallName-pip-ids"    = $pipIds
        "afw-$FirewallName-mgmtpip-id" = $mgmtPipId
    }

    foreach ($varName in $vars.Keys) {
        try {
            # Variable aktualisieren (existiert bereits) oder neu anlegen
            $existing = Get-AzAutomationVariable -ResourceGroupName $AutomationAccountResourceGroup `
                            -AutomationAccountName $AutomationAccountName -Name $varName -ErrorAction SilentlyContinue
            if ($null -ne $existing) {
                Set-AzAutomationVariable -ResourceGroupName $AutomationAccountResourceGroup `
                    -AutomationAccountName $AutomationAccountName -Name $varName `
                    -Value $vars[$varName] -Encrypted $false | Out-Null
            }
            else {
                New-AzAutomationVariable -ResourceGroupName $AutomationAccountResourceGroup `
                    -AutomationAccountName $AutomationAccountName -Name $varName `
                    -Value $vars[$varName] -Encrypted $false | Out-Null
            }
        }
        catch {
            Write-Warning "Konnte Allokationsinfo '$varName' fuer Firewall '$FirewallName' nicht speichern: $_"
        }
    }
}

function Restore-FirewallAllocation {
    param ([string]$FirewallName, [object]$Firewall)

    $vnetId    = Get-AutomationStringVariableSafe -Name "afw-$FirewallName-vnet-id"    -DefaultValue ""
    $pipIdsRaw = Get-AutomationStringVariableSafe -Name "afw-$FirewallName-pip-ids"    -DefaultValue ""
    $mgmtPipId = Get-AutomationStringVariableSafe -Name "afw-$FirewallName-mgmtpip-id" -DefaultValue ""

    if ([string]::IsNullOrWhiteSpace($vnetId) -or [string]::IsNullOrWhiteSpace($pipIdsRaw)) {
        throw "Azure Firewall '$FirewallName': Keine gespeicherten Allokationsinfos gefunden. " +
              "Die Firewall wurde moeglicherweise nicht ueber dieses Runbook gestoppt. Manueller Start erforderlich."
    }

    # VNet laden
    $vnetParts = $vnetId -split "/"
    $vnet      = Get-AzVirtualNetwork -ResourceGroupName $vnetParts[4] -Name $vnetParts[8] -ErrorAction Stop

    # Public IPs laden
    $pips = @()
    foreach ($pipId in ($pipIdsRaw -split "," | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        $pipParts = $pipId -split "/"
        $pips    += Get-AzPublicIpAddress -ResourceGroupName $pipParts[4] -Name $pipParts[8] -ErrorAction Stop
    }

    # Mit oder ohne Management-PIP allozieren
    if (-not [string]::IsNullOrWhiteSpace($mgmtPipId)) {
        $mgmtParts = $mgmtPipId -split "/"
        $mgmtPip   = Get-AzPublicIpAddress -ResourceGroupName $mgmtParts[4] -Name $mgmtParts[8] -ErrorAction Stop
        $Firewall.Allocate($vnet, $pips, $mgmtPip)
    }
    else {
        $Firewall.Allocate($vnet, $pips)
    }

    Set-AzFirewall -AzureFirewall $Firewall -ErrorAction Stop | Out-Null
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Application Gateway
# ---------------------------------------------------------------------------

function Get-AppGwOperationalState {
    param ([string]$ResourceGroupName, [string]$Name)

    $appGw = Get-AzApplicationGateway -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $appGw) { return $null }

    return [pscustomobject]@{ Gateway = $appGw; State = $appGw.OperationalState }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – PostgreSQL Flexible Server
# ---------------------------------------------------------------------------

function Get-PostgresFlexServerState {
    param ([string]$ResourceGroupName, [string]$Name)

    $server = Get-AzPostgreSqlFlexibleServer -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $server) { return $null }

    return [pscustomobject]@{ Server = $server; State = $server.State }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – AKS
# ---------------------------------------------------------------------------

function Get-AksClusterPowerState {
    param ([string]$ResourceGroupName, [string]$Name)

    $cluster = Get-AzAksCluster -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $cluster) { return $null }

    # PowerState.Code: "Running" oder "Stopped"
    # Uebergangszustaende: ProvisioningState = "Updating" / "Starting" / "Stopping"
    $powerCode = if ($null -ne $cluster.PowerState -and -not [string]::IsNullOrWhiteSpace($cluster.PowerState.Code)) {
        $cluster.PowerState.Code
    }
    else {
        # Fallback: Via Resource-Eigenschaften bestimmen
        $res = Get-AzResource -ResourceId $cluster.Id -ExpandProperties -ErrorAction SilentlyContinue
        if ($null -ne $res) {
            $res.Properties.powerState.code
        }
        else { "Unknown" }
    }

    return [pscustomobject]@{
        Cluster          = $cluster
        PowerCode        = $powerCode
        ProvisioningState = $cluster.ProvisioningState
    }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – MySQL Flexible Server
# ---------------------------------------------------------------------------

function Get-MySqlFlexServerState {
    param ([string]$ResourceGroupName, [string]$Name)

    $server = Get-AzMySqlFlexibleServer -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $server) { return $null }

    return [pscustomobject]@{ Server = $server; State = $server.State }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Virtual Machine Scale Set
# ---------------------------------------------------------------------------

function Get-VmssOperationalState {
    param ([string]$ResourceGroupName, [string]$Name)

    $vmss = Get-AzVmss -ResourceGroupName $ResourceGroupName -VMScaleSetName $Name -ErrorAction SilentlyContinue
    if ($null -eq $vmss) { return $null }

    $capacity = [int]$vmss.Sku.Capacity
    if ($capacity -eq 0) {
        return [pscustomobject]@{ ScaleSet = $vmss; State = "Deallocated"; RunningCount = 0; Capacity = 0 }
    }

    # InstanceView fuer Power-Status abrufen
    $view         = Get-AzVmss -ResourceGroupName $ResourceGroupName -VMScaleSetName $Name -InstanceView -ErrorAction SilentlyContinue
    $runningCount = 0

    if ($null -ne $view -and $null -ne $view.VirtualMachine -and $null -ne $view.VirtualMachine.StatusesSummary) {
        $runningSummary = $view.VirtualMachine.StatusesSummary | Where-Object { $_.Code -eq "PowerState/running" } | Select-Object -First 1
        $runningCount   = if ($null -ne $runningSummary) { [int]$runningSummary.Count } else { 0 }
    }

    return [pscustomobject]@{
        ScaleSet     = $vmss
        State        = if ($runningCount -gt 0) { "Running" } else { "Deallocated" }
        RunningCount = $runningCount
        Capacity     = $capacity
    }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Synapse Dedicated SQL Pool
# ---------------------------------------------------------------------------

function Get-SynapseSqlPoolState {
    param ([string]$ResourceGroupName, [string]$WorkspaceName, [string]$Name)

    $pool = Get-AzSynapseSqlPool -ResourceGroupName $ResourceGroupName -WorkspaceName $WorkspaceName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $pool) { return $null }

    return [pscustomobject]@{ Pool = $pool; Status = $pool.Status }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – Analysis Services
# ---------------------------------------------------------------------------

function Get-AnalysisServicesState {
    param ([string]$ResourceGroupName, [string]$Name)

    $server = Get-AzAnalysisServicesServer -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $server) { return $null }

    return [pscustomobject]@{ Server = $server; State = $server.State }
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen – App Service / Web App / Function App
# ---------------------------------------------------------------------------

function Get-WebAppState {
    param ([string]$ResourceGroupName, [string]$Name)

    $app = Get-AzWebApp -ResourceGroupName $ResourceGroupName -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $app) { return $null }

    return [pscustomobject]@{ App = $app; State = $app.State }
}

# ---------------------------------------------------------------------------
# Lifecycle-Aktion ausfuehren
# ---------------------------------------------------------------------------

function Invoke-LifecycleAction {
    param (
        [pscustomobject]$Resource,
        [string]$TargetState,
        [pscustomobject]$ScheduleDecision,
        [bool]$WhatIfMode,
        [string]$AutomationAccountName,
        [string]$AutomationAccountResourceGroup
    )

    $prefix    = if ($WhatIfMode) { "DRYRUN" } else { "EXEC" }
    $logSuffix = "$($ScheduleDecision.Reason) - TZ: $($ScheduleDecision.Context.TimeZoneId)"

    # -----------------------------------------------------------------------
    # Virtual Machine
    # -----------------------------------------------------------------------
    if ($Resource.type -eq "microsoft.compute/virtualmachines") {
        $currentState = Get-VmPowerState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($TargetState -eq "Start") {
            if ($currentState -eq "VM running") {
                "$prefix VM: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START - $logSuffix"
                return
            }
            "$prefix VM: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $currentState - $logSuffix"
            if (-not $WhatIfMode) { Start-AzVM -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -NoWait }
        }
        else {
            if ($currentState -eq "VM deallocated" -or $currentState -eq "VM stopped") {
                "$prefix VM: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP - $logSuffix"
                return
            }
            "$prefix VM: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP (Deallocate) - Aktuell: $currentState - $logSuffix"
            if (-not $WhatIfMode) { Stop-AzVM -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -Force -NoWait }
        }
    }

    # -----------------------------------------------------------------------
    # SQL Managed Instance
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.sql/managedinstances") {
        $instanceState = Get-SqlInstanceRuntimeState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $instanceState -or $instanceState.NormalizedState -eq "Unknown") {
            Write-Error "SQL Managed Instance '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }
        if ($instanceState.NormalizedState -in @("Updating", "Creating", "Deleting")) {
            "$prefix SQL MI: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status: $($instanceState.RawState) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($instanceState.NormalizedState -in @("Starting", "Ready")) {
                "$prefix SQL MI: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START - Status: $($instanceState.RawState) - $logSuffix"
                return
            }
            "$prefix SQL MI: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($instanceState.RawState) - $logSuffix"
            if (-not $WhatIfMode) { Start-AzSqlInstance -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -Force -AsJob }
        }
        else {
            if ($instanceState.NormalizedState -in @("Stopping", "Stopped")) {
                "$prefix SQL MI: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP - Status: $($instanceState.RawState) - $logSuffix"
                return
            }
            "$prefix SQL MI: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - Aktuell: $($instanceState.RawState) - $logSuffix"
            if (-not $WhatIfMode) { Stop-AzSqlInstance -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -Force -AsJob }
        }
    }

    # -----------------------------------------------------------------------
    # Azure Firewall
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.network/azurefirewalls") {
        $fwInfo = Get-FirewallOperationalState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $fwInfo) {
            Write-Error "Azure Firewall '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($TargetState -eq "Start") {
            if ($fwInfo.State -eq "Allocated") {
                "$prefix Firewall: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Allocated) - $logSuffix"
                return
            }
            "$prefix Firewall: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START (Allocate) - Aktuell: $($fwInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Restore-FirewallAllocation -FirewallName $Resource.name -Firewall $fwInfo.Firewall
                    "Firewall '$($Resource.name)' erfolgreich re-alloziert."
                }
                catch {
                    Write-Error "Firewall '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($fwInfo.State -eq "Deallocated") {
                "$prefix Firewall: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Deallocated) - $logSuffix"
                return
            }
            "$prefix Firewall: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP (Deallocate) - Aktuell: $($fwInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    # Allokationsinfos vor dem Stop sichern
                    if (-not [string]::IsNullOrWhiteSpace($AutomationAccountName) -and
                        -not [string]::IsNullOrWhiteSpace($AutomationAccountResourceGroup)) {
                        Save-FirewallAllocationInfo `
                            -FirewallName                  $Resource.name `
                            -Firewall                      $fwInfo.Firewall `
                            -AutomationAccountName         $AutomationAccountName `
                            -AutomationAccountResourceGroup $AutomationAccountResourceGroup
                    }
                    else {
                        Write-Warning "Automation-Account-Infos fehlen – Allokationsinfos koennen nicht gespeichert werden. Start spaeter ggf. manuell."
                    }
                    $fwInfo.Firewall.Deallocate()
                    Set-AzFirewall -AzureFirewall $fwInfo.Firewall -ErrorAction Stop | Out-Null
                    "Firewall '$($Resource.name)' erfolgreich dealloziiert."
                }
                catch {
                    Write-Error "Firewall '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # Application Gateway
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.network/applicationgateways") {
        $appGwInfo = Get-AppGwOperationalState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $appGwInfo) {
            Write-Error "Application Gateway '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        # Uebergangszustaende abfangen
        if ($appGwInfo.State -in @("Starting", "Stopping")) {
            "$prefix AppGW: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status: $($appGwInfo.State) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($appGwInfo.State -eq "Running") {
                "$prefix AppGW: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Running) - $logSuffix"
                return
            }
            "$prefix AppGW: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($appGwInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzApplicationGateway -ApplicationGateway $appGwInfo.Gateway -ErrorAction Stop | Out-Null
                    "Application Gateway '$($Resource.name)' erfolgreich gestartet."
                }
                catch {
                    Write-Error "Application Gateway '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($appGwInfo.State -eq "Stopped") {
                "$prefix AppGW: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Stopped) - $logSuffix"
                return
            }
            "$prefix AppGW: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - Aktuell: $($appGwInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Stop-AzApplicationGateway -ApplicationGateway $appGwInfo.Gateway -ErrorAction Stop | Out-Null
                    "Application Gateway '$($Resource.name)' erfolgreich gestoppt."
                }
                catch {
                    Write-Error "Application Gateway '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # PostgreSQL Flexible Server
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.dbforpostgresql/flexibleservers") {
        $pgInfo = Get-PostgresFlexServerState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $pgInfo) {
            Write-Error "PostgreSQL Flexible Server '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        # Uebergangszustaende abfangen
        if ($pgInfo.State -in @("Starting", "Stopping", "Updating")) {
            "$prefix PostgreSQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status: $($pgInfo.State) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($pgInfo.State -eq "Ready") {
                "$prefix PostgreSQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Ready) - $logSuffix"
                return
            }
            "$prefix PostgreSQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($pgInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzPostgreSqlFlexibleServer -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -NoWait -ErrorAction Stop
                }
                catch {
                    Write-Error "PostgreSQL Flexible Server '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($pgInfo.State -eq "Stopped") {
                "$prefix PostgreSQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Stopped) - $logSuffix"
                return
            }
            "$prefix PostgreSQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - Aktuell: $($pgInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Stop-AzPostgreSqlFlexibleServer -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -NoWait -ErrorAction Stop
                }
                catch {
                    Write-Error "PostgreSQL Flexible Server '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # AKS
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.containerservice/managedclusters") {
        $aksInfo = Get-AksClusterPowerState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $aksInfo) {
            Write-Error "AKS-Cluster '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        # Uebergangszustaende abfangen (ProvisioningState)
        if ($aksInfo.ProvisioningState -in @("Creating", "Updating", "Deleting", "Migrating")) {
            "$prefix AKS: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status (Provisioning): $($aksInfo.ProvisioningState) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($aksInfo.PowerCode -eq "Running") {
                "$prefix AKS: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Running) - $logSuffix"
                return
            }
            "$prefix AKS: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - PowerState: $($aksInfo.PowerCode) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzAksCluster -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "AKS-Cluster '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($aksInfo.PowerCode -eq "Stopped") {
                "$prefix AKS: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Stopped) - $logSuffix"
                return
            }
            "$prefix AKS: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - PowerState: $($aksInfo.PowerCode) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Stop-AzAksCluster -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "AKS-Cluster '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # MySQL Flexible Server
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.dbformysql/flexibleservers") {
        $mysqlInfo = Get-MySqlFlexServerState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $mysqlInfo) {
            Write-Error "MySQL Flexible Server '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($mysqlInfo.State -in @("Starting", "Stopping", "Updating")) {
            "$prefix MySQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status: $($mysqlInfo.State) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($mysqlInfo.State -eq "Ready") {
                "$prefix MySQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Ready) - $logSuffix"
                return
            }
            "$prefix MySQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($mysqlInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzMySqlFlexibleServer -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -NoWait -ErrorAction Stop
                }
                catch {
                    Write-Error "MySQL Flexible Server '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($mysqlInfo.State -eq "Stopped") {
                "$prefix MySQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Stopped) - $logSuffix"
                return
            }
            "$prefix MySQL: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - Aktuell: $($mysqlInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Stop-AzMySqlFlexibleServer -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -NoWait -ErrorAction Stop
                }
                catch {
                    Write-Error "MySQL Flexible Server '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # Virtual Machine Scale Set
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.compute/virtualmachinescalesets") {
        $vmssInfo = Get-VmssOperationalState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $vmssInfo) {
            Write-Error "VMSS '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($TargetState -eq "Start") {
            if ($vmssInfo.State -eq "Running") {
                "$prefix VMSS: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Running: $($vmssInfo.RunningCount)/$($vmssInfo.Capacity)) - $logSuffix"
                return
            }
            "$prefix VMSS: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($vmssInfo.State) ($($vmssInfo.RunningCount)/$($vmssInfo.Capacity)) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzVmss -ResourceGroupName $Resource.resourceGroup -VMScaleSetName $Resource.name -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "VMSS '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($vmssInfo.State -eq "Deallocated") {
                "$prefix VMSS: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Deallocated) - $logSuffix"
                return
            }
            "$prefix VMSS: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP (Deallocate) - Aktuell: $($vmssInfo.State) ($($vmssInfo.RunningCount)/$($vmssInfo.Capacity) laufend) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    # Ohne -StayProvisioned werden alle Instanzen dealloziiert (keine Compute-Kosten)
                    Stop-AzVmss -ResourceGroupName $Resource.resourceGroup -VMScaleSetName $Resource.name -Force -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "VMSS '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # Synapse Dedicated SQL Pool
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.synapse/workspaces/sqlpools") {
        # Workspace-Name aus der Resource-ID extrahieren:
        # /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Synapse/workspaces/{ws}/sqlPools/{pool}
        $idParts       = $Resource.id -split "/"
        $workspaceName = $idParts[8]

        $poolInfo = Get-SynapseSqlPoolState -ResourceGroupName $Resource.resourceGroup -WorkspaceName $workspaceName -Name $Resource.name

        if ($null -eq $poolInfo) {
            Write-Error "Synapse SQL Pool '$($Resource.name)' (Workspace: $workspaceName) in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($poolInfo.Status -in @("Pausing", "Resuming", "Scaling")) {
            "$prefix Synapse Pool: $($Resource.name) - Workspace: $workspaceName - Uebergangs-Status: $($poolInfo.Status) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($poolInfo.Status -eq "Online") {
                "$prefix Synapse Pool: $($Resource.name) - Workspace: $workspaceName - Bereits im Zielzustand START (Online) - $logSuffix"
                return
            }
            "$prefix Synapse Pool: $($Resource.name) - Workspace: $workspaceName - Ziel: START (Resume) - Aktuell: $($poolInfo.Status) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Resume-AzSynapseSqlPool -ResourceGroupName $Resource.resourceGroup -WorkspaceName $workspaceName -Name $Resource.name -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "Synapse SQL Pool '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($poolInfo.Status -eq "Paused") {
                "$prefix Synapse Pool: $($Resource.name) - Workspace: $workspaceName - Bereits im Zielzustand STOP (Paused) - $logSuffix"
                return
            }
            "$prefix Synapse Pool: $($Resource.name) - Workspace: $workspaceName - Ziel: STOP (Pause) - Aktuell: $($poolInfo.Status) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Suspend-AzSynapseSqlPool -ResourceGroupName $Resource.resourceGroup -WorkspaceName $workspaceName -Name $Resource.name -AsJob -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "Synapse SQL Pool '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # Analysis Services
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.analysisservices/servers") {
        $asInfo = Get-AnalysisServicesState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $asInfo) {
            Write-Error "Analysis Services '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($asInfo.State -in @("Pausing", "Resuming", "Updating", "Scaling", "Provisioning", "Preparing")) {
            "$prefix AnalysisServices: $($Resource.name) - RG: $($Resource.resourceGroup) - Uebergangs-Status: $($asInfo.State) - $logSuffix"
            return
        }

        if ($TargetState -eq "Start") {
            if ($asInfo.State -eq "Succeeded") {
                "$prefix AnalysisServices: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Succeeded) - $logSuffix"
                return
            }
            "$prefix AnalysisServices: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START (Resume) - Aktuell: $($asInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Resume-AzAnalysisServicesServer -Name $Resource.name -ResourceGroupName $Resource.resourceGroup -ErrorAction Stop
                }
                catch {
                    Write-Error "Analysis Services '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($asInfo.State -eq "Paused") {
                "$prefix AnalysisServices: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Paused) - $logSuffix"
                return
            }
            "$prefix AnalysisServices: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP (Suspend) - Aktuell: $($asInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Suspend-AzAnalysisServicesServer -Name $Resource.name -ResourceGroupName $Resource.resourceGroup -ErrorAction Stop
                }
                catch {
                    Write-Error "Analysis Services '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # App Service / Web App / Function App / Logic App Standard
    # Hinweis: Stop/Start steuert die Site, nicht den App Service Plan.
    # Der Plan laeuft weiter und wird weiterhin abgerechnet.
    # -----------------------------------------------------------------------
    elseif ($Resource.type -eq "microsoft.web/sites") {
        $appInfo = Get-WebAppState -ResourceGroupName $Resource.resourceGroup -Name $Resource.name

        if ($null -eq $appInfo) {
            Write-Error "Web App '$($Resource.name)' in RG '$($Resource.resourceGroup)' konnte nicht gelesen werden."
            return
        }

        if ($TargetState -eq "Start") {
            if ($appInfo.State -eq "Running") {
                "$prefix WebApp: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand START (Running) - $logSuffix"
                return
            }
            "$prefix WebApp: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: START - Aktuell: $($appInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Start-AzWebApp -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "Web App '$($Resource.name)' konnte nicht gestartet werden: $_"
                }
            }
        }
        else {
            if ($appInfo.State -eq "Stopped") {
                "$prefix WebApp: $($Resource.name) - RG: $($Resource.resourceGroup) - Bereits im Zielzustand STOP (Stopped) - $logSuffix"
                return
            }
            "$prefix WebApp: $($Resource.name) - RG: $($Resource.resourceGroup) - Ziel: STOP - Aktuell: $($appInfo.State) - $logSuffix"
            if (-not $WhatIfMode) {
                try {
                    Stop-AzWebApp -ResourceGroupName $Resource.resourceGroup -Name $Resource.name -ErrorAction Stop | Out-Null
                }
                catch {
                    Write-Error "Web App '$($Resource.name)' konnte nicht gestoppt werden: $_"
                }
            }
        }
    }

    else {
        Write-Warning "Ressourcentyp '$($Resource.type)' wird von diesem Runbook nicht unterstuetzt."
    }
}

# ---------------------------------------------------------------------------
# Resource Graph – Fallback auf Get-AzResource wenn Graph nicht verfuegbar
# ---------------------------------------------------------------------------

function Get-ScheduledResources {
    param (
        [string]$Query,
        [string[]]$ResourceTypes
    )

    $searchAzGraphCommand = Get-Command -Name "Search-AzGraph" -ErrorAction SilentlyContinue
    if ($null -ne $searchAzGraphCommand) {
        return Search-AzGraph -Query $Query
    }

    Write-Warning "Search-AzGraph nicht verfuegbar. Fallback auf Get-AzResource je Subscription."

    # PowerShell -in ist case-insensitive; $ResourceTypes kann lowercase enthalten
    $filterTypes = if ($null -ne $ResourceTypes -and $ResourceTypes.Count -gt 0) {
        $ResourceTypes
    }
    else {
        @(
            "Microsoft.Compute/virtualMachines",
            "Microsoft.Compute/virtualMachineScaleSets",
            "Microsoft.Sql/managedInstances",
            "Microsoft.Network/azureFirewalls",
            "Microsoft.Network/applicationGateways",
            "Microsoft.DBforPostgreSQL/flexibleServers",
            "Microsoft.DBforMySQL/flexibleServers",
            "Microsoft.ContainerService/managedClusters",
            "Microsoft.Synapse/workspaces/sqlPools",
            "Microsoft.AnalysisServices/servers",
            "Microsoft.Web/sites"
        )
    }

    $results        = @()
    $subscriptions  = Get-AzSubscription

    foreach ($subscription in $subscriptions) {
        Select-AzSubscription -SubscriptionId $subscription.Id | Out-Null

        $resourcesInSubscription = Get-AzResource -TagName "Schedule_Active" -TagValue "True" -ErrorAction SilentlyContinue |
            Where-Object { $_.ResourceType -in $filterTypes }

        foreach ($resource in $resourcesInSubscription) {
            $tags = if ($null -eq $resource.Tags) { @{} } else { $resource.Tags }

            $results += [pscustomobject]@{
                id               = $resource.ResourceId
                name             = $resource.Name
                resourceGroup    = $resource.ResourceGroupName
                subscriptionId   = $subscription.Id
                type             = $resource.ResourceType.ToLowerInvariant()
                schedulePattern  = [string]$tags["Schedule_Pattern"]
                scheduleStart    = [string]$tags["Schedule_Start"]
                scheduleStop     = [string]$tags["Schedule_Stop"]
                scheduleTimeZone = [string]$tags["Schedule_TimeZone"]
            }
        }
    }

    return $results
}

# ---------------------------------------------------------------------------
# Hauptprogramm
# ---------------------------------------------------------------------------

# 1. Verbindung zu Azure via Managed Identity
try {
    "Verbindung zu Azure wird hergestellt..."
    Connect-AzAccount -Identity
}
catch {
    Write-Error "Konnte keine Verbindung ueber Managed Identity herstellen."
    return
}

# 2. Automation-Account-Kontext fuer Firewall-Variablen-Verwaltung lesen
$aaName = Get-AutomationStringVariableSafe -Name "AutomationAccountName"         -DefaultValue ""
$aaRg   = Get-AutomationStringVariableSafe -Name "AutomationAccountResourceGroup" -DefaultValue ""

if ([string]::IsNullOrWhiteSpace($aaName) -or [string]::IsNullOrWhiteSpace($aaRg)) {
    Write-Warning "Automation-Account-Metadaten (AutomationAccountName / AutomationAccountResourceGroup) nicht gesetzt. " +
                  "Firewall-Allokationsinfos koennen nicht persistiert werden."
}

"WhatIf-Modus: $whatif"

# 3. Aktivierte Ressourcentypen aus Automation-Variable lesen
$enabledTypesJson = Get-AutomationStringVariableSafe -Name "EnabledResourceTypes" -DefaultValue ""
$enabledTypesList = @()
try {
    if (-not [string]::IsNullOrWhiteSpace($enabledTypesJson)) {
        $parsed = $enabledTypesJson | ConvertFrom-Json
        if ($null -ne $parsed -and $parsed.Count -gt 0) {
            $enabledTypesList = @($parsed | ForEach-Object { $_.ToLowerInvariant() })
        }
    }
}
catch {
    Write-Warning "EnabledResourceTypes konnte nicht geladen werden: $_"
}

if ($enabledTypesList.Count -eq 0) {
    Write-Warning "EnabledResourceTypes ist leer oder nicht gesetzt. Alle 11 unterstuetzten Typen werden verwendet."
    $enabledTypesList = @(
        'microsoft.compute/virtualmachines',
        'microsoft.compute/virtualmachinescalesets',
        'microsoft.sql/managedinstances',
        'microsoft.network/azurefirewalls',
        'microsoft.network/applicationgateways',
        'microsoft.dbforpostgresql/flexibleservers',
        'microsoft.dbformysql/flexibleservers',
        'microsoft.containerservice/managedclusters',
        'microsoft.synapse/workspaces/sqlpools',
        'microsoft.analysisservices/servers',
        'microsoft.web/sites'
    )
}

"Aktivierte Ressourcentypen ($($enabledTypesList.Count)): $($enabledTypesList -join ', ')"

# 4. Ressourcen ueber Resource Graph abfragen
$typeFilterLines = ($enabledTypesList | ForEach-Object { "    '$_'" }) -join ",`n"
$Query = @"
Resources
| where type in~ (
$typeFilterLines
  )
| where tags['Schedule_Active'] == 'True'
| project id, name, resourceGroup, subscriptionId, type,
          schedulePattern  = tostring(tags['Schedule_Pattern']),
          scheduleStart    = tostring(tags['Schedule_Start']),
          scheduleStop     = tostring(tags['Schedule_Stop']),
          scheduleTimeZone = tostring(tags['Schedule_TimeZone'])
"@

$resources = Get-ScheduledResources -Query $Query -ResourceTypes $enabledTypesList

if ($null -eq $resources -or $resources.Count -eq 0) {
    "Keine Ressourcen mit Schedule_Active = True gefunden."
    return
}

"Gefundene Ressourcen: $($resources.Count)"

# 4. Lifecycle-Aktion je Ressource ausfuehren
foreach ($resource in $resources) {
    try {
        $scheduleDecision = Get-TargetState -Resource $resource
    }
    catch {
        Write-Error $_
        continue
    }

    Select-AzSubscription -SubscriptionId $resource.subscriptionId | Out-Null

    Invoke-LifecycleAction `
        -Resource                      $resource `
        -TargetState                   $scheduleDecision.TargetState `
        -ScheduleDecision              $scheduleDecision `
        -WhatIfMode                    $whatif `
        -AutomationAccountName         $aaName `
        -AutomationAccountResourceGroup $aaRg
}
