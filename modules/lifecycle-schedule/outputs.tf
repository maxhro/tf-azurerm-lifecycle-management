output "automation_account_id" {
  description = "Resource ID des Automation Accounts."
  value       = azurerm_automation_account.this.id
}

output "automation_account_name" {
  description = "Name des Automation Accounts."
  value       = azurerm_automation_account.this.name
}

output "automation_account_principal_id" {
  description = "Object ID der System-Assigned Managed Identity des Automation Accounts."
  value       = azurerm_automation_account.this.identity[0].principal_id
}

output "policy_set_id" {
  description = "Resource ID der Policy Initiative (Set)."
  value       = azurerm_policy_set_definition.lifecycle.id
}

output "policy_assignment_ids" {
  description = "Map von Subscription-ID zu Resource-ID der jeweiligen Policy-Zuweisung."
  value       = { for k, v in azurerm_subscription_policy_assignment.lifecycle : k => v.id }
}

output "role_definition_id" {
  description = "Resource ID der Custom-Rolle 'Automation Lifecycle Extended Operator'."
  value       = azurerm_role_definition.automation_lifecycle_extended_operator.role_definition_resource_id
}
