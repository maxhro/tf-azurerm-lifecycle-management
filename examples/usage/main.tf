terraform {
  required_version = "~> 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.2"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {}

  subscription_id = var.target_subscription_id
}

provider "azurerm" {
  alias = "target"

  features {}

  subscription_id = var.target_subscription_id
}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  lower   = true
  numeric = true
  special = false
}

resource "random_password" "sql_admin" {
  length           = 24
  special          = true
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#$%*()-_=+[]{}:?"
}

resource "random_password" "postgres_admin" {
  length           = 24
  special          = true
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#$%*()-_=+[]{}:?"
}

resource "random_password" "mysql_admin" {
  length           = 24
  special          = true
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#$%*()-_=+[]{}:?"
}

locals {
  name_suffix = random_string.suffix.result

  lifecycle_tags = {
    Schedule_Active   = "True"
    Schedule_Pattern  = "BusinessHours"
    Schedule_Start    = "07:00"
    Schedule_Stop     = "19:00"
    Schedule_TimeZone = "Europe/Berlin"
    Environment       = "lifecycle-test"
  }
}

resource "azurerm_resource_group" "hub" {
  name     = "rg-lcs-hub-${local.name_suffix}"
  location = var.location
}

resource "azurerm_resource_group" "target" {
  name     = "rg-lcs-target-${local.name_suffix}"
  location = var.location
}

module "example" {
  source = "../../modules/lifecycle-schedule"

  providers = {
    azurerm        = azurerm
    azurerm.target = azurerm.target
  }

  automation_account_name    = "aa-lcs-${local.name_suffix}"
  resource_group_name        = azurerm_resource_group.hub.name
  location                   = var.location
  policy_assignment_location = var.location
  target_subscription_ids    = [var.target_subscription_id]
  whatif_mode                = true
  location_suffix            = "gwc"
  name_prefix                = "lifecycle-ext"
  enabled_resource_types = [
    "Microsoft.Sql/managedInstances",
    "Microsoft.DBforPostgreSQL/flexibleServers",
    "Microsoft.DBforMySQL/flexibleServers",
  ]

  tags = {
    Environment = "lifecycle-test"
    ManagedBy   = "terraform"
  }
}

resource "azurerm_virtual_network" "managed_instance" {
  name                = "vnet-mi-${local.name_suffix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.target.name
  address_space       = ["10.61.0.0/16"]
}

resource "azurerm_network_security_group" "managed_instance" {
  name                = "nsg-mi-${local.name_suffix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.target.name
}

resource "azurerm_route_table" "managed_instance" {
  name                = "rt-mi-${local.name_suffix}"
  location            = var.location
  resource_group_name = azurerm_resource_group.target.name
}

resource "azurerm_subnet" "managed_instance" {
  name                 = "snet-mi-${local.name_suffix}"
  resource_group_name  = azurerm_resource_group.target.name
  virtual_network_name = azurerm_virtual_network.managed_instance.name
  address_prefixes     = ["10.61.1.0/27"]

  delegation {
    name = "managedinstancedelegation"

    service_delegation {
      name = "Microsoft.Sql/managedInstances"
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "managed_instance" {
  subnet_id                 = azurerm_subnet.managed_instance.id
  network_security_group_id = azurerm_network_security_group.managed_instance.id
}

resource "azurerm_subnet_route_table_association" "managed_instance" {
  subnet_id      = azurerm_subnet.managed_instance.id
  route_table_id = azurerm_route_table.managed_instance.id
}

resource "azurerm_mssql_managed_instance" "target" {
  name                         = "mi-lcs-${local.name_suffix}"
  resource_group_name          = azurerm_resource_group.target.name
  location                     = var.location
  subnet_id                    = azurerm_subnet.managed_instance.id
  administrator_login          = var.sql_admin_username
  administrator_login_password = random_password.sql_admin.result
  license_type                 = "BasePrice"
  sku_name                     = "GP_Gen5"
  storage_size_in_gb           = 32
  vcores                       = 4
  tags                         = local.lifecycle_tags

  depends_on = [
    azurerm_subnet_network_security_group_association.managed_instance,
    azurerm_subnet_route_table_association.managed_instance,
  ]
}

resource "azurerm_postgresql_flexible_server" "target" {
  name                   = "pg-lcs-${local.name_suffix}"
  resource_group_name    = azurerm_resource_group.target.name
  location               = var.location
  version                = "16"
  administrator_login    = var.postgresql_admin_username
  administrator_password = random_password.postgres_admin.result
  zone                   = "1"
  storage_mb             = 32768
  sku_name               = "B_Standard_B1ms"
  backup_retention_days  = 7
  tags                   = local.lifecycle_tags
}

resource "azurerm_mysql_flexible_server" "target" {
  name                   = "mysql-lcs-${local.name_suffix}"
  resource_group_name    = azurerm_resource_group.target.name
  location               = var.location
  version                = "8.0.21"
  administrator_login    = var.mysql_admin_username
  administrator_password = random_password.mysql_admin.result
  zone                   = "1"
  backup_retention_days  = 7
  sku_name               = "B_Standard_B1ms"
  tags                   = local.lifecycle_tags

  storage {
    auto_grow_enabled = true
    iops              = 360
    size_gb           = 20
  }
}

output "automation_account_id" {
  description = "ID des Automation Accounts aus dem lifecycle-schedule Modul."
  value       = module.example.automation_account_id
}

output "policy_set_id" {
  description = "ID des Policy Sets aus dem lifecycle-schedule Modul."
  value       = module.example.policy_set_id
}

output "managed_instance_id" {
  description = "ID der SQL Managed Instance in der Zielumgebung."
  value       = azurerm_mssql_managed_instance.target.id
}

output "postgresql_server_id" {
  description = "ID des PostgreSQL Flexible Servers in der Zielumgebung."
  value       = azurerm_postgresql_flexible_server.target.id
}

output "mysql_server_id" {
  description = "ID des MySQL Flexible Servers in der Zielumgebung."
  value       = azurerm_mysql_flexible_server.target.id
}

output "lifecycle_tag_sample" {
  description = "Schedule-Tagbeispiel von Zielressourcen zur Testvalidierung."
  value       = azurerm_postgresql_flexible_server.target.tags
}
