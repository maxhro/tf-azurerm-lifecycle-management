variable "automation_account_name" {
  type        = string
  description = "Name des Automation Accounts."

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9-]{4,48}[a-zA-Z0-9]$", var.automation_account_name))
    error_message = "automation_account_name muss 6-50 Zeichen lang sein, mit einem Buchstaben beginnen, mit einem Buchstaben oder einer Ziffer enden und darf nur Buchstaben, Ziffern und Bindestriche enthalten."
  }
}

variable "resource_group_name" {
  type        = string
  description = "Name der Resource Group, in der der Automation Account erstellt wird."

  validation {
    condition     = can(regex("^[a-zA-Z0-9._\\-()]{1,90}$", var.resource_group_name))
    error_message = "resource_group_name muss 1-90 Zeichen lang sein und darf nur Buchstaben, Ziffern, Punkte, Unterstriche, Bindestriche und Klammern enthalten."
  }
}

variable "location" {
  type        = string
  description = "Azure Region fuer den Automation Account."
  default     = "germanywestcentral"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]+$", var.location))
    error_message = "location muss ein gueltiger Azure-Regionsname sein (nur Kleinbuchstaben und Ziffern, z.B. 'germanywestcentral')."
  }
}

variable "tags" {
  type        = map(string)
  description = "Tags fuer alle Ressourcen des Moduls."
  default     = {}
}

variable "target_subscription_ids" {
  type        = list(string)
  description = "Liste der Subscription IDs, in denen Policies und RBAC-Zuweisungen angelegt werden. Die erste ID ist die primaere Subscription fuer Policy-Definitionen und die Custom-Rolle."

  validation {
    condition     = length(var.target_subscription_ids) > 0
    error_message = "target_subscription_ids darf nicht leer sein."
  }

  validation {
    condition = alltrue([
      for id in var.target_subscription_ids :
      can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", id))
    ])
    error_message = "Alle Eintraege in target_subscription_ids muessen ein gueltiges UUID-Format haben (xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)."
  }
}

variable "policy_assignment_location" {
  type        = string
  description = "Azure Region fuer die Managed Identity der Policy-Zuweisung."
  default     = "germanywestcentral"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]+$", var.policy_assignment_location))
    error_message = "policy_assignment_location muss ein gueltiger Azure-Regionsname sein (nur Kleinbuchstaben und Ziffern)."
  }
}

variable "business_hours_start" {
  type        = string
  description = "Standardmaessige Startzeit fuer das BusinessHours-Profil (Format HH:mm)."
  default     = "07:00"

  validation {
    condition     = can(regex("^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", var.business_hours_start))
    error_message = "business_hours_start muss im Format HH:mm angegeben werden (z.B. '07:00')."
  }
}

variable "business_hours_stop" {
  type        = string
  description = "Standardmaessige Stopzeit fuer das BusinessHours-Profil (Format HH:mm)."
  default     = "19:00"

  validation {
    condition     = can(regex("^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", var.business_hours_stop))
    error_message = "business_hours_stop muss im Format HH:mm angegeben werden (z.B. '19:00')."
  }
}

variable "whatif_mode" {
  type        = bool
  description = "Wenn true, fuehrt das Runbook keine echten Aktionen aus (Dry-Run). Kann nach dem Deploy im Automation Account auf false geaendert werden."
  default     = true
}

variable "name_prefix" {
  type        = string
  description = "Praefix fuer Policy- und Rollennamen. Muss sich von bestehenden Lifecycle-Policies unterscheiden, um Konflikte zu vermeiden."
  default     = "lifecycle-ext"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,38}$", var.name_prefix))
    error_message = "name_prefix muss mit einem Kleinbuchstaben beginnen, 2-39 Zeichen lang sein und darf nur Kleinbuchstaben, Ziffern und Bindestriche enthalten."
  }
}

variable "enabled_resource_types" {
  type        = list(string)
  description = "Liste der Azure-Ressourcentypen, die durch die Lifecycle-Steuerung erfasst werden. Nur diese Typen erhalten die Schedule-Tags (Policy-Scope) und werden vom Runbook verarbeitet. Standard: alle 11 unterstuetzten Typen."
  default = [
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
    "Microsoft.Web/sites",
  ]

  validation {
    condition     = length(var.enabled_resource_types) > 0
    error_message = "enabled_resource_types darf nicht leer sein."
  }

  validation {
    condition = alltrue([
      for rt in var.enabled_resource_types :
      contains([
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
        "Microsoft.Web/sites",
      ], rt)
    ])
    error_message = "Alle Eintraege in enabled_resource_types muessen unterstuetzte Ressourcentypen sein. Erlaubte Werte: Microsoft.Compute/virtualMachines, Microsoft.Compute/virtualMachineScaleSets, Microsoft.Sql/managedInstances, Microsoft.Network/azureFirewalls, Microsoft.Network/applicationGateways, Microsoft.DBforPostgreSQL/flexibleServers, Microsoft.DBforMySQL/flexibleServers, Microsoft.ContainerService/managedClusters, Microsoft.Synapse/workspaces/sqlPools, Microsoft.AnalysisServices/servers, Microsoft.Web/sites."
  }
}

variable "location_suffix" {
  type        = string
  description = "Regionskuerzel fuer Ressourcennamen."
  default     = "gwc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,8}$", var.location_suffix))
    error_message = "location_suffix muss mit einem Kleinbuchstaben beginnen, 2-9 Zeichen lang sein und darf nur Kleinbuchstaben und Ziffern enthalten."
  }
}
