data "azurerm_client_config" "current" {}

locals {
  base = "${var.name_prefix}-${var.environment}"
  # Storage / Key Vault names: globally unique, alphanumeric, length-limited
  compact = substr(replace("${var.name_prefix}${var.environment}", "-", ""), 0, 14)

  tags = merge(var.tags, {
    application = "sonarqube"
    environment = var.environment
    managed_by  = "terraform"
  })

  log_analytics_workspace_id = coalesce(var.log_analytics_workspace_id, try(azurerm_log_analytics_workspace.this[0].id, null))
}

resource "random_string" "suffix" {
  length  = 4
  upper   = false
  special = false
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.base}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  count               = var.log_analytics_workspace_id == null ? 1 : 0
  name                = "log-${local.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}
