locals {
  # Alle Ressourcentypen, die durch diese Modulinstanz per Tag gesteuert werden.
  # Standardmaessig alle 11 unterstuetzten Typen; der Aufrufer kann die Liste einschraenken.
  lifecycle_supported_resource_types = var.enabled_resource_types

  lifecycle_default_tags = {
    Schedule_Active   = "False"
    Schedule_Pattern  = "BusinessHours"
    Schedule_Start    = "07:00"
    Schedule_Stop     = "19:00"
    Schedule_TimeZone = "Europe/Berlin"
  }

  lifecycle_policy_metadata = {
    category = "Tags"
  }
}

# ---------------------------------------------------------------------------
# Policy 1 – Fehlende Tags mit Standardwerten ergaenzen (Modify)
# ---------------------------------------------------------------------------

resource "azurerm_policy_definition" "lifecycle_defaults" {
  provider     = azurerm.target
  name         = "pd-${var.name_prefix}-defaults-${var.location_suffix}"
  policy_type  = "Custom"
  mode         = "Indexed"
  display_name = "Add default lifecycle schedule tags (extended resource types)"
  description  = "Ergaenzt fehlende Lifecycle-Tags auf VMs, SQL Managed Instances, Azure Firewalls, Application Gateways, PostgreSQL Flexible Servers und AKS-Clustern mit Standardwerten."
  metadata     = jsonencode(local.lifecycle_policy_metadata)

  parameters = jsonencode({
    scheduleActiveDefault = {
      type          = "String"
      defaultValue  = local.lifecycle_default_tags.Schedule_Active
      allowedValues = ["True", "False"]
      metadata      = { displayName = "Default Schedule_Active value" }
    }
    schedulePatternDefault = {
      type          = "String"
      defaultValue  = local.lifecycle_default_tags.Schedule_Pattern
      allowedValues = ["BusinessHours", "WeekendOff", "24x7", "Custom", "CustomWeekendOff"]
      metadata      = { displayName = "Default Schedule_Pattern value" }
    }
    scheduleStartDefault = {
      type         = "String"
      defaultValue = local.lifecycle_default_tags.Schedule_Start
      metadata     = { displayName = "Default Schedule_Start value" }
    }
    scheduleStopDefault = {
      type         = "String"
      defaultValue = local.lifecycle_default_tags.Schedule_Stop
      metadata     = { displayName = "Default Schedule_Stop value" }
    }
    scheduleTimeZoneDefault = {
      type         = "String"
      defaultValue = local.lifecycle_default_tags.Schedule_TimeZone
      metadata     = { displayName = "Default Schedule_TimeZone value" }
    }
  })

  policy_rule = jsonencode({
    if = {
      anyOf = [
        for tag_name in ["Schedule_Active", "Schedule_Pattern", "Schedule_Start", "Schedule_Stop", "Schedule_TimeZone"] : {
          allOf = [
            { field = "type", in = local.lifecycle_supported_resource_types },
            { field = "tags['${tag_name}']", exists = "false" }
          ]
        }
      ]
    }
    then = {
      effect = "modify"
      details = {
        roleDefinitionIds = [
          "/providers/Microsoft.Authorization/roleDefinitions/4a9ae827-6dc8-4573-8ac7-8239d42aa03f"
        ]
        conflictEffect = "audit"
        operations = [
          { operation = "add", field = "tags['Schedule_Active']", value = "[parameters('scheduleActiveDefault')]" },
          { operation = "add", field = "tags['Schedule_Pattern']", value = "[parameters('schedulePatternDefault')]" },
          { operation = "add", field = "tags['Schedule_Start']", value = "[parameters('scheduleStartDefault')]" },
          { operation = "add", field = "tags['Schedule_Stop']", value = "[parameters('scheduleStopDefault')]" },
          { operation = "add", field = "tags['Schedule_TimeZone']", value = "[parameters('scheduleTimeZoneDefault')]" },
        ]
      }
    }
  })
}

# ---------------------------------------------------------------------------
# Policy 2 – Ungueltige Tag-Werte blockieren (Deny)
# ---------------------------------------------------------------------------

resource "azurerm_policy_definition" "lifecycle_allowed_values" {
  provider     = azurerm.target
  name         = "pd-${var.name_prefix}-allowed-values-${var.location_suffix}"
  policy_type  = "Custom"
  mode         = "Indexed"
  display_name = "Validate lifecycle schedule tag values (extended resource types)"
  description  = "Blockiert Create/Update, wenn Lifecycle-Tags auf ungueltigen Werten gesetzt sind. Gilt fuer VMs, SQL MIs, Azure Firewalls, Application Gateways, PostgreSQL Flexible Servers und AKS-Cluster."
  metadata     = jsonencode(local.lifecycle_policy_metadata)

  policy_rule = jsonencode({
    if = {
      allOf = [
        {
          field = "type"
          in    = local.lifecycle_supported_resource_types
        },
        {
          anyOf = [
            {
              allOf = [
                { field = "tags['Schedule_Active']", exists = "true" },
                { field = "tags['Schedule_Active']", notIn = ["True", "False"] }
              ]
            },
            {
              allOf = [
                { field = "tags['Schedule_Pattern']", exists = "true" },
                { field = "tags['Schedule_Pattern']", notIn = ["BusinessHours", "WeekendOff", "24x7", "Custom", "CustomWeekendOff"] }
              ]
            },
            {
              allOf = [
                { field = "tags['Schedule_Start']", exists = "true" },
                { not = { field = "tags['Schedule_Start']", match = "##:##" } }
              ]
            },
            {
              allOf = [
                { field = "tags['Schedule_Stop']", exists = "true" },
                { not = { field = "tags['Schedule_Stop']", match = "##:##" } }
              ]
            },
            {
              allOf = [
                { field = "tags['Schedule_TimeZone']", exists = "true" },
                { field = "tags['Schedule_TimeZone']", equals = "" }
              ]
            }
          ]
        }
      ]
    }
    then = { effect = "deny" }
  })
}

# ---------------------------------------------------------------------------
# Policy 3 – Custom-Pattern erfordert Start/Stop-Zeiten (Deny)
# ---------------------------------------------------------------------------

resource "azurerm_policy_definition" "lifecycle_custom_requires_times" {
  provider     = azurerm.target
  name         = "pd-${var.name_prefix}-custom-times-${var.location_suffix}"
  policy_type  = "Custom"
  mode         = "Indexed"
  display_name = "Require start and stop times for custom lifecycle schedules (extended resource types)"
  description  = "Blockiert Custom und CustomWeekendOff ohne gueltige Schedule_Start und Schedule_Stop Zeiten. Gilt fuer VMs, SQL MIs, Azure Firewalls, Application Gateways, PostgreSQL Flexible Servers und AKS-Cluster."
  metadata     = jsonencode(local.lifecycle_policy_metadata)

  policy_rule = jsonencode({
    if = {
      allOf = [
        {
          field = "type"
          in    = local.lifecycle_supported_resource_types
        },
        {
          anyOf = [
            { field = "tags['Schedule_Pattern']", equals = "Custom" },
            { field = "tags['Schedule_Pattern']", equals = "CustomWeekendOff" }
          ]
        },
        {
          anyOf = [
            { field = "tags['Schedule_Start']", exists = "false" },
            { field = "tags['Schedule_Stop']", exists = "false" },
            { not = { field = "tags['Schedule_Start']", match = "##:##" } },
            { not = { field = "tags['Schedule_Stop']", match = "##:##" } }
          ]
        }
      ]
    }
    then = { effect = "deny" }
  })
}

# ---------------------------------------------------------------------------
# Policy Initiative (Set)
# ---------------------------------------------------------------------------

resource "azurerm_policy_set_definition" "lifecycle" {
  provider     = azurerm.target
  name         = "pset-${var.name_prefix}-${var.location_suffix}"
  policy_type  = "Custom"
  display_name = "Lifecycle schedule tags for extended resource types"
  description  = "Ergaenzt fehlende Lifecycle-Tags und validiert erlaubte Werte fuer VMs, SQL MIs, Azure Firewalls, Application Gateways, PostgreSQL Flexible Servers und AKS-Cluster."
  metadata     = jsonencode(local.lifecycle_policy_metadata)

  policy_definition_reference {
    policy_definition_id = azurerm_policy_definition.lifecycle_defaults.id
    reference_id         = "lifecycleScheduleDefaults"
  }

  policy_definition_reference {
    policy_definition_id = azurerm_policy_definition.lifecycle_allowed_values.id
    reference_id         = "lifecycleScheduleAllowedValues"
  }

  policy_definition_reference {
    policy_definition_id = azurerm_policy_definition.lifecycle_custom_requires_times.id
    reference_id         = "lifecycleScheduleCustomRequiresTimes"
  }
}

# ---------------------------------------------------------------------------
# Policy-Zuweisung (Subscription-Scope)
# ---------------------------------------------------------------------------

resource "azurerm_subscription_policy_assignment" "lifecycle" {
  provider             = azurerm.target
  for_each             = toset(var.target_subscription_ids)
  name                 = "pa-${var.name_prefix}-${var.location_suffix}"
  subscription_id      = "/subscriptions/${each.value}"
  policy_definition_id = azurerm_policy_set_definition.lifecycle.id
  display_name         = "Lifecycle schedule tags for extended resource types"
  description          = "Stellt sicher, dass Lifecycle-Tags auf VMs, SQL MIs, Azure Firewalls, Application Gateways, PostgreSQL Flexible Servers und AKS-Clustern vorhanden und gueltig sind."
  location             = var.policy_assignment_location

  identity {
    type = "SystemAssigned"
  }
}
