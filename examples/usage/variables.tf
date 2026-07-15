variable "target_subscription_id" {
  description = "Subscription-ID der Zielumgebung (gleichzeitig HUB und TARGET fuer dieses Testbeispiel)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.target_subscription_id))
    error_message = "target_subscription_id muss eine gueltige UUID sein."
  }
}

variable "location" {
  description = "Azure Region fuer die Testumgebung."
  type        = string
  default     = "germanywestcentral"
}

variable "sql_admin_username" {
  description = "Administrator-Benutzername fuer SQL Managed Instance."
  type        = string
  default     = "sqladminuser"
}

variable "postgresql_admin_username" {
  description = "Administrator-Benutzername fuer PostgreSQL Flexible Server."
  type        = string
  default     = "pgadminuser"
}

variable "mysql_admin_username" {
  description = "Administrator-Benutzername fuer MySQL Flexible Server."
  type        = string
  default     = "mysqladmin"
}