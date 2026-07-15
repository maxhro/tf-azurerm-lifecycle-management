# ---------------------------------------------------------------------------
# Runbook
# ---------------------------------------------------------------------------

resource "azurerm_automation_runbook" "startstop" {
  name                    = "rb-startstop-${var.automation_account_name}"
  location                = var.location
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  log_verbose             = true
  log_progress            = true
  description             = "Startet und stoppt VMs, VMSS, SQL MIs, Azure Firewalls, Application Gateways, PostgreSQL/MySQL Flexible Server, AKS, Synapse SQL Pools, Analysis Services und Web Apps anhand von Schedule-Tags."
  runbook_type            = "PowerShell"

  content = file("${path.module}/assets/runbook_startstop.ps1")

  depends_on = [
    azurerm_automation_module.az_accounts,
    azurerm_automation_module.az_resources,
    azurerm_automation_module.az_compute,
    azurerm_automation_module.az_sql,
    azurerm_automation_module.az_network,
    azurerm_automation_module.az_postgresql,
    azurerm_automation_module.az_aks,
    azurerm_automation_module.az_mysql,
    azurerm_automation_module.az_synapse,
    azurerm_automation_module.az_analysis_services,
    azurerm_automation_module.az_websites,
    azurerm_automation_module.az_resource_graph,
  ]
}

# ---------------------------------------------------------------------------
# Automation-Variablen
# ---------------------------------------------------------------------------

resource "azurerm_automation_variable_string" "business_hours_start" {
  name                    = "BusinessHoursStart"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "Startzeit fuer Profil BusinessHours (Format HH:mm)."
  value                   = var.business_hours_start
}

resource "azurerm_automation_variable_string" "business_hours_stop" {
  name                    = "BusinessHoursStop"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "Stopzeit fuer Profil BusinessHours (Format HH:mm)."
  value                   = var.business_hours_stop
}

resource "azurerm_automation_variable_bool" "whatif_mode" {
  name                    = "WhatIfMode"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "Wenn true, fuehrt das Runbook keine echten Aktionen aus (Dry-Run). Aenderbar im Portal ohne IaC-Deployment."
  value                   = var.whatif_mode
}

# Referenz-Variablen fuer das Runbook (Firewall-Allokation)
resource "azurerm_automation_variable_string" "enabled_resource_types" {
  name                    = "EnabledResourceTypes"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "JSON-Array der Ressourcentypen, die vom Runbook verarbeitet werden. Wird durch var.enabled_resource_types gesteuert und beim Deployment aktualisiert."
  value                   = jsonencode(var.enabled_resource_types)
}

resource "azurerm_automation_variable_string" "aa_name" {
  name                    = "AutomationAccountName"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "Name des Automation Accounts. Wird vom Runbook benoetigt, um Firewall-Allokationsinfos als Variablen zu speichern."
  value                   = var.automation_account_name
}

resource "azurerm_automation_variable_string" "aa_resource_group" {
  name                    = "AutomationAccountResourceGroup"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  description             = "Resource Group des Automation Accounts. Wird vom Runbook benoetigt, um Firewall-Allokationsinfos als Variablen zu speichern."
  value                   = var.resource_group_name
}

# ---------------------------------------------------------------------------
# Schedules – 4 versetzte Slots fuer ~15-Minuten-Takt
# ---------------------------------------------------------------------------

resource "azurerm_automation_schedule" "startstop_q15_a" {
  name                    = "sch-startstop-q15-a-${var.location_suffix}"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  frequency               = "Hour"
  interval                = 1
  start_time              = timeadd(timestamp(), "10m")
  timezone                = "Europe/Berlin"
  description             = "Fuehrt das Start/Stop-Runbook alle 15 Minuten aus (Slot A)."

  lifecycle {
    ignore_changes = [start_time]
  }
}

resource "azurerm_automation_schedule" "startstop_q15_b" {
  name                    = "sch-startstop-q15-b-${var.location_suffix}"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  frequency               = "Hour"
  interval                = 1
  start_time              = timeadd(timestamp(), "25m")
  timezone                = "Europe/Berlin"
  description             = "Fuehrt das Start/Stop-Runbook alle 15 Minuten aus (Slot B)."

  lifecycle {
    ignore_changes = [start_time]
  }
}

resource "azurerm_automation_schedule" "startstop_q15_c" {
  name                    = "sch-startstop-q15-c-${var.location_suffix}"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  frequency               = "Hour"
  interval                = 1
  start_time              = timeadd(timestamp(), "40m")
  timezone                = "Europe/Berlin"
  description             = "Fuehrt das Start/Stop-Runbook alle 15 Minuten aus (Slot C)."

  lifecycle {
    ignore_changes = [start_time]
  }
}

resource "azurerm_automation_schedule" "startstop_q15_d" {
  name                    = "sch-startstop-q15-d-${var.location_suffix}"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  frequency               = "Hour"
  interval                = 1
  start_time              = timeadd(timestamp(), "55m")
  timezone                = "Europe/Berlin"
  description             = "Fuehrt das Start/Stop-Runbook alle 15 Minuten aus (Slot D)."

  lifecycle {
    ignore_changes = [start_time]
  }
}

# ---------------------------------------------------------------------------
# Job-Schedule-Verknuepfungen
# ---------------------------------------------------------------------------

resource "azurerm_automation_job_schedule" "startstop_a" {
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  schedule_name           = azurerm_automation_schedule.startstop_q15_a.name
  runbook_name            = azurerm_automation_runbook.startstop.name
}

resource "azurerm_automation_job_schedule" "startstop_b" {
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  schedule_name           = azurerm_automation_schedule.startstop_q15_b.name
  runbook_name            = azurerm_automation_runbook.startstop.name
}

resource "azurerm_automation_job_schedule" "startstop_c" {
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  schedule_name           = azurerm_automation_schedule.startstop_q15_c.name
  runbook_name            = azurerm_automation_runbook.startstop.name
}

resource "azurerm_automation_job_schedule" "startstop_d" {
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  schedule_name           = azurerm_automation_schedule.startstop_q15_d.name
  runbook_name            = azurerm_automation_runbook.startstop.name
}
