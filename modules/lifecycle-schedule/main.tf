# Terraform Module: lifecycle-schedule
# Steuert den Start/Stop-Lifecycle von Azure-Ressourcen anhand von Tags.
# Unterstuetzte Ressourcentypen:
#   - Microsoft.Compute/virtualMachines
#   - Microsoft.Sql/managedInstances
#   - Microsoft.Network/azureFirewalls      (neu)
#   - Microsoft.Network/applicationGateways (neu)
#
# Provider-Aliase:
#   azurerm        = Subscription des Automation Accounts (HUB)
#   azurerm.target = Ziel-Subscription fuer Policies und RBAC (CUSTOMER)

terraform {
  required_providers {
    azurerm = {
      source                = "hashicorp/azurerm"
      version               = "~> 4.0"
      configuration_aliases = [azurerm.target]
    }
  }
}

# ---------------------------------------------------------------------------
# Automation Account
# ---------------------------------------------------------------------------

resource "azurerm_automation_account" "this" {
  name                = var.automation_account_name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku_name            = "Basic"
  tags                = var.tags

  identity {
    type = "SystemAssigned"
  }
}

# ---------------------------------------------------------------------------
# PowerShell-Module
# ---------------------------------------------------------------------------

resource "azurerm_automation_module" "az_accounts" {
  name                    = "Az.Accounts"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Accounts"
  }
}

resource "azurerm_automation_module" "az_resources" {
  name                    = "Az.Resources"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Resources"
  }

  depends_on = [azurerm_automation_module.az_accounts]
}

resource "azurerm_automation_module" "az_compute" {
  name                    = "Az.Compute"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Compute"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_sql" {
  name                    = "Az.Sql"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Sql"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_network" {
  name                    = "Az.Network"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Network"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_postgresql" {
  name                    = "Az.PostgreSql"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.PostgreSql"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_aks" {
  name                    = "Az.Aks"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Aks"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_mysql" {
  name                    = "Az.MySql"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.MySql"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_synapse" {
  name                    = "Az.Synapse"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Synapse"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_analysis_services" {
  name                    = "Az.AnalysisServices"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.AnalysisServices"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_websites" {
  name                    = "Az.Websites"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.Websites"
  }

  depends_on = [azurerm_automation_module.az_resources]
}

resource "azurerm_automation_module" "az_resource_graph" {
  name                    = "Az.ResourceGraph"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name

  module_link {
    uri = "https://www.powershellgallery.com/api/v2/package/Az.ResourceGraph"
  }

  depends_on = [azurerm_automation_module.az_resources]
}
