mock_provider "azurerm" {
  alias = "target"
}

mock_provider "azurerm" {}

override_resource {
  target = azurerm_subnet.managed_instance
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet-test/subnets/snet-test"
  }
}

override_resource {
  target = azurerm_network_security_group.managed_instance
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/networkSecurityGroups/nsg-test"
  }
}

override_resource {
  target = azurerm_route_table.managed_instance
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/routeTables/rt-test"
  }
}

override_resource {
  target = module.example.azurerm_policy_definition.lifecycle_defaults
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/policyDefinitions/pd-lifecycle-defaults-test"
  }
}

override_resource {
  target = module.example.azurerm_policy_definition.lifecycle_allowed_values
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/policyDefinitions/pd-lifecycle-allowed-test"
  }
}

override_resource {
  target = module.example.azurerm_policy_definition.lifecycle_custom_requires_times
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/policyDefinitions/pd-lifecycle-custom-times-test"
  }
}

override_resource {
  target = module.example.azurerm_policy_set_definition.lifecycle
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/policySetDefinitions/pset-lifecycle-test"
  }
}

run "test_lifecycle_target_environment" {
  command = apply

  module {
    source = "./examples/usage"
  }

  variables {
    target_subscription_id = "00000000-0000-0000-0000-000000000000"
    location               = "germanywestcentral"
  }

  assert {
    condition     = length(output.automation_account_id) > 0
    error_message = "automation_account_id sollte gesetzt sein."
  }

  assert {
    condition     = length(output.policy_set_id) > 0
    error_message = "policy_set_id sollte gesetzt sein."
  }

  assert {
    condition     = length(output.managed_instance_id) > 0
    error_message = "managed_instance_id sollte gesetzt sein."
  }

  assert {
    condition     = length(output.postgresql_server_id) > 0
    error_message = "postgresql_server_id sollte gesetzt sein."
  }

  assert {
    condition     = length(output.mysql_server_id) > 0
    error_message = "mysql_server_id sollte gesetzt sein."
  }

  assert {
    condition     = output.lifecycle_tag_sample["Schedule_Pattern"] == "BusinessHours"
    error_message = "Lifecycle-Tag Schedule_Pattern muss BusinessHours sein."
  }

  assert {
    condition     = output.lifecycle_tag_sample["Schedule_TimeZone"] == "Europe/Berlin"
    error_message = "Lifecycle-Tag Schedule_TimeZone muss Europe/Berlin sein."
  }
}
