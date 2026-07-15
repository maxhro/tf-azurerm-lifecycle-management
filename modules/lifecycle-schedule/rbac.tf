# Policy-Definitionen werden in der primaeren Subscription angelegt (index 0).
# RBAC-Zuweisungen erfolgen in allen Ziel-Subscriptions per for_each.

locals {
  # Normalisierte Subscription-Scopes fuer alle Ziel-Subscriptions
  target_subscription_scopes = [for id in var.target_subscription_ids : "/subscriptions/${id}"]
}

# ---------------------------------------------------------------------------
# Tag-Contributor fuer die Policy-Managed-Identity (Modify-Policy)
# Eine Zuweisung pro Ziel-Subscription
# ---------------------------------------------------------------------------

resource "azurerm_role_assignment" "lifecycle_policy_tag_contributor" {
  provider             = azurerm.target
  for_each             = toset(var.target_subscription_ids)
  scope                = "/subscriptions/${each.value}"
  role_definition_name = "Tag Contributor"
  principal_id         = azurerm_subscription_policy_assignment.lifecycle[each.value].identity[0].principal_id
}

# ---------------------------------------------------------------------------
# Custom-Rolle fuer den Automation Account
# Erweiterung gegenueber bestehender Rolle: Firewall- und AppGW-Aktionen,
# Network-Read (fuer VNet- und PIP-Lookup bei Firewall-Re-Allokation)
# und Automation-Variable-Write (fuer Firewall-Allokationsinfos).
# ---------------------------------------------------------------------------

resource "azurerm_role_definition" "automation_lifecycle_extended_operator" {
  provider = azurerm.target
  name     = "Automation Lifecycle Extended Operator (${var.location_suffix})"
  scope    = "/subscriptions/${var.target_subscription_ids[0]}"

  description = "Minimale Rolle fuer den Automation Account zur Steuerung aller unterstuetzten Ressourcentypen (VMs, VMSS, SQL MIs, Firewall, AppGW, PostgreSQL, MySQL, AKS, Synapse, Analysis Services, Web Apps) via Lifecycle-Tags."

  permissions {
    actions = [
      # Virtual Machines
      "Microsoft.Compute/virtualMachines/read",
      "Microsoft.Compute/virtualMachines/start/action",
      "Microsoft.Compute/virtualMachines/powerOff/action",
      "Microsoft.Compute/virtualMachines/deallocate/action",
      # SQL Managed Instances
      "Microsoft.Sql/managedInstances/read",
      "Microsoft.Sql/managedInstances/start/action",
      "Microsoft.Sql/managedInstances/stop/action",
      # Azure Firewall – deallocate/allocate erfolgt via Set-AzFirewall (write)
      "Microsoft.Network/azureFirewalls/read",
      "Microsoft.Network/azureFirewalls/write",
      # Application Gateway – Start/Stop
      "Microsoft.Network/applicationGateways/read",
      "Microsoft.Network/applicationGateways/start/action",
      "Microsoft.Network/applicationGateways/stop/action",
      # Netzwerk-Lookup fuer Firewall-Re-Allokation (VNet + PIPs)
      "Microsoft.Network/virtualNetworks/read",
      "Microsoft.Network/publicIPAddresses/read",
      # Automation-Variablen schreiben (Firewall-Allokationsinfos)
      "Microsoft.Automation/automationAccounts/variables/read",
      "Microsoft.Automation/automationAccounts/variables/write",
      # PostgreSQL Flexible Server
      "Microsoft.DBforPostgreSQL/flexibleServers/read",
      "Microsoft.DBforPostgreSQL/flexibleServers/start/action",
      "Microsoft.DBforPostgreSQL/flexibleServers/stop/action",
      # MySQL Flexible Server
      "Microsoft.DBforMySQL/flexibleServers/read",
      "Microsoft.DBforMySQL/flexibleServers/start/action",
      "Microsoft.DBforMySQL/flexibleServers/stop/action",
      # AKS
      "Microsoft.ContainerService/managedClusters/read",
      "Microsoft.ContainerService/managedClusters/start/action",
      "Microsoft.ContainerService/managedClusters/stop/action",
      # Virtual Machine Scale Sets
      "Microsoft.Compute/virtualMachineScaleSets/read",
      "Microsoft.Compute/virtualMachineScaleSets/instanceView/read",
      "Microsoft.Compute/virtualMachineScaleSets/start/action",
      "Microsoft.Compute/virtualMachineScaleSets/deallocate/action",
      "Microsoft.Compute/virtualMachineScaleSets/powerOff/action",
      # Synapse Dedicated SQL Pool
      "Microsoft.Synapse/workspaces/read",
      "Microsoft.Synapse/workspaces/sqlPools/read",
      "Microsoft.Synapse/workspaces/sqlPools/pause/action",
      "Microsoft.Synapse/workspaces/sqlPools/resume/action",
      # Analysis Services
      "Microsoft.AnalysisServices/servers/read",
      "Microsoft.AnalysisServices/servers/resume/action",
      "Microsoft.AnalysisServices/servers/suspend/action",
      # App Service / Web App / Function App
      "Microsoft.Web/sites/read",
      "Microsoft.Web/sites/start/action",
      "Microsoft.Web/sites/stop/action",
      # Resource Graph + Subscriptions
      "Microsoft.ResourceGraph/resources/read",
      "Microsoft.Resources/subscriptions/read",
      "Microsoft.Resources/subscriptions/resourceGroups/read",
    ]

    not_actions = []
  }

  assignable_scopes = local.target_subscription_scopes
}

resource "azurerm_role_assignment" "automation_account_lifecycle_operator" {
  provider           = azurerm.target
  for_each           = toset(var.target_subscription_ids)
  scope              = "/subscriptions/${each.value}"
  role_definition_id = azurerm_role_definition.automation_lifecycle_extended_operator.role_definition_resource_id
  principal_id       = azurerm_automation_account.this.identity[0].principal_id
}
