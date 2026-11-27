variable "storage_account_name" { type = string }
variable "resource_group_name" { default = "rg-thisbit" }
variable "location" { default = "westeurope" }
variable "create_resource_group" { default = true }

# Recovery of deleted or overwritten data, on by default. Deleted data stays in your account (and is billed) until it expires.
variable "enable_blob_soft_delete" {
  type        = bool
  default     = true
  nullable    = false
  description = "Keep deleted blobs, versions and containers for retention_days."
}
variable "enable_blob_versioning" {
  type        = bool
  default     = true
  nullable    = false
  description = "Keep overwritten and deleted blobs as previous versions, expired by a lifecycle rule after retention_days."
}
variable "retention_days" {
  type        = number
  default     = 7
  nullable    = false
  description = "Days of recovery. 7 is Azure's own default for blob and container soft delete; Azure accepts 1 to 365."
  validation {
    condition     = var.retention_days >= 1 && var.retention_days <= 365 && floor(var.retention_days) == var.retention_days
    error_message = "Use a whole number of days from 1 to 365."
  }
}

# Global multi-tenant Thisbit Connector app ID (resolved in your tenant automatically unless object_id is set).
variable "thisbit_connector_client_id" { default = "aedc1587-9429-480d-a3b3-03d0a34f0251" }
variable "thisbit_connector_object_id" {
  type        = string
  default     = null
  description = "Object ID of Thisbit Connector in your tenant. Null, empty and blank all mean: resolve it from the client ID."
}

resource "azurerm_resource_group" "thisbit" {
  count    = var.create_resource_group ? 1 : 0
  name     = var.resource_group_name
  location = var.location
}

data "azurerm_resource_group" "thisbit" {
  count = var.create_resource_group ? 0 : 1
  name  = var.resource_group_name
}

locals {
  requested_object_id = var.thisbit_connector_object_id == null ? "" : lower(trimspace(var.thisbit_connector_object_id))
}

resource "azuread_service_principal" "thisbit" {
  count        = local.requested_object_id == "" ? 1 : 0
  client_id    = var.thisbit_connector_client_id
  use_existing = true
}

locals {
  resource_group_name = var.create_resource_group ? azurerm_resource_group.thisbit[0].name : data.azurerm_resource_group.thisbit[0].name
  location            = var.create_resource_group ? azurerm_resource_group.thisbit[0].location : data.azurerm_resource_group.thisbit[0].location
  tags                = var.create_resource_group ? {} : data.azurerm_resource_group.thisbit[0].tags
  connector_object_id = local.requested_object_id != "" ? local.requested_object_id : one(azuread_service_principal.thisbit[*].object_id)
}

resource "azurerm_storage_account" "thisbit" {
  name                            = var.storage_account_name
  resource_group_name             = local.resource_group_name
  location                        = local.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  allow_nested_items_to_be_public = false
  tags                            = local.tags

  blob_properties {
    versioning_enabled = var.enable_blob_versioning
    dynamic "delete_retention_policy" {
      for_each = var.enable_blob_soft_delete ? [var.retention_days] : []
      content { days = delete_retention_policy.value }
    }
    dynamic "container_delete_retention_policy" {
      for_each = var.enable_blob_soft_delete ? [var.retention_days] : []
      content { days = container_delete_retention_policy.value }
    }
  }

  lifecycle { prevent_destroy = true }
}

# Versioning keeps previous versions forever unless a rule expires them.
resource "azurerm_storage_management_policy" "thisbit" {
  count              = var.enable_blob_versioning ? 1 : 0
  storage_account_id = azurerm_storage_account.thisbit.id

  rule {
    name    = "expire-previous-versions"
    enabled = true
    filters {
      blob_types   = ["blockBlob"]
      prefix_match = ["studio-media/", "voice-reviews/", "published-docs/"]
    }
    actions {
      version { delete_after_days_since_creation = var.retention_days }
    }
  }
}

resource "azurerm_storage_container" "thisbit" {
  for_each              = toset(["studio-media", "voice-reviews", "published-docs"])
  name                  = each.key
  storage_account_id    = azurerm_storage_account.thisbit.id
  container_access_type = "private"
  lifecycle { prevent_destroy = true }
}

# The connector gets its containers, not the account.
resource "azurerm_role_assignment" "thisbit" {
  for_each             = azurerm_storage_container.thisbit
  scope                = each.value.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = local.connector_object_id
  principal_type       = "ServicePrincipal"
}

output "storage_account_name" { value = azurerm_storage_account.thisbit.name }
output "thisbit_connector_object_id" { value = local.connector_object_id }
