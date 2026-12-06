#############################################
# Azure SQL Managed Instance
#############################################
resource "random_password" "sql_mi_admin" {
  length           = 32
  special          = true
  override_special = "!#%*-_=+"
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
}

resource "azurerm_mssql_managed_instance" "this" {
  name                = "sqlmi-${local.base}-${random_string.suffix.result}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name

  sku_name               = var.sql_mi.sku_name
  vcores                 = var.sql_mi.vcores
  storage_size_in_gb     = var.sql_mi.storage_size_in_gb
  license_type           = var.sql_mi.license_type
  collation              = var.sql_mi.collation
  timezone_id            = var.sql_mi.timezone_id
  zone_redundant_enabled = var.sql_mi.zone_redundant_enabled
  storage_account_type   = var.sql_mi.backup_storage_type
  database_format        = var.sql_mi.database_format

  subnet_id                    = azurerm_subnet.sql_mi.id
  public_data_endpoint_enabled = false
  proxy_override               = "Redirect" # lower latency; NSG opens 11000-11999 from AKS
  minimum_tls_version          = "1.2"

  administrator_login          = var.sql_mi_admin_login
  administrator_login_password = random_password.sql_mi_admin.result

  azure_active_directory_administrator {
    login_username                      = var.sql_entra_admin.login_username
    object_id                           = var.sql_entra_admin.object_id
    principal_type                      = "Group"
    tenant_id                           = data.azurerm_client_config.current.tenant_id
    azuread_authentication_only_enabled = false # SonarQube's bundled JDBC driver uses SQL auth
  }

  identity {
    type = "SystemAssigned"
  }

  tags = local.tags

  depends_on = [
    azurerm_subnet_network_security_group_association.sql_mi,
    azurerm_subnet_route_table_association.sql_mi,
  ]

  timeouts {
    create = "6h" # first MI in a subnet can take several hours
    update = "6h"
  }

  lifecycle {
    # Collation/subnet changes force replacement (= data loss). Block it; a rebuild must be a deliberate, reviewed change.
    prevent_destroy = true
    # Admin password is rotated out-of-band via Key Vault; do not let a re-plan revert it.
    ignore_changes = [administrator_login_password]
  }
}

# MI identity reads the migration backups (RESTORE ... FROM URL with IDENTITY = 'Managed Identity')
resource "azurerm_role_assignment" "sqlmi_backup_reader" {
  scope                = azurerm_storage_account.migration.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_mssql_managed_instance.this.identity[0].principal_id
}

resource "azurerm_monitor_diagnostic_setting" "sql_mi" {
  name                       = "diag-to-law"
  target_resource_id         = azurerm_mssql_managed_instance.this.id
  log_analytics_workspace_id = local.log_analytics_workspace_id

  enabled_log {
    category_group = "allLogs"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
