#############################################
# Migration staging storage: on-prem SQL Server writes BACKUP TO URL here, SQL MI restores from it.
# Short-lived by design (lifecycle rule) and private-endpoint only unless on-prem NAT IPs are allowed.
#############################################
variable "onprem_public_egress_ips" {
  description = "On-prem NAT egress IPs allowed to the storage account if on-prem cannot use the private endpoint over ExpressRoute."
  type        = list(string)
  default     = []
}

resource "azurerm_storage_account" "migration" {
  name                            = "st${local.compact}mig${random_string.suffix.result}"
  location                        = azurerm_resource_group.this.location
  resource_group_name             = azurerm_resource_group.this.name
  account_kind                    = "StorageV2"
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = true # user-delegation SAS is used, but SQL Server BACKUP TO URL needs SAS support enabled
  default_to_oauth_authentication = true
  public_network_access           = length(var.onprem_public_egress_ips) > 0 ? "Enabled" : "Disabled"

  network_rules {
    default_action             = "Deny"
    bypass                     = ["AzureServices"]
    ip_rules                   = var.onprem_public_egress_ips
    virtual_network_subnet_ids = compact([try(azurerm_subnet.aks_nodes[0].id, null)])
  }

  blob_properties {
    delete_retention_policy {
      days = 7
    }
  }

  tags = local.tags
}

resource "azurerm_storage_container" "backups" {
  name                  = "sonarqube-migration"
  storage_account_id    = azurerm_storage_account.migration.id
  container_access_type = "private"
}

resource "azurerm_storage_management_policy" "migration" {
  storage_account_id = azurerm_storage_account.migration.id

  rule {
    name    = "expire-migration-backups"
    enabled = true
    filters {
      blob_types   = ["blockBlob"]
      prefix_match = ["sonarqube-migration/"]
    }
    actions {
      base_blob {
        delete_after_days_since_modification_greater_than = 30
      }
    }
  }
}

resource "azurerm_private_endpoint" "blob" {
  name                = "pe-${local.base}-blob"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = "blob"
    private_connection_resource_id = azurerm_storage_account.migration.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [local.dns_zone_ids.blob]
  }
}

# Migration operators (DBA group) can upload backups and mint user-delegation SAS tokens.
resource "azurerm_role_assignment" "dba_blob_contributor" {
  scope                = azurerm_storage_account.migration.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.sql_entra_admin.object_id
}
