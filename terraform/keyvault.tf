#############################################
# Key Vault: single source of truth for every SonarQube secret.
# Pods read it through the Secrets Store CSI driver using workload identity (no secrets in Git).
#############################################
variable "keyvault_allowed_ips" {
  description = "Public IPs/CIDRs allowed to the Key Vault data plane (e.g. CI runner egress). Empty = private endpoint only."
  type        = list(string)
  default     = []
}

resource "azurerm_key_vault" "this" {
  name                          = "kv-${local.compact}-${random_string.suffix.result}"
  location                      = azurerm_resource_group.this.location
  resource_group_name           = azurerm_resource_group.this.name
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "premium"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = length(var.keyvault_allowed_ips) > 0

  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices"
    ip_rules       = var.keyvault_allowed_ips
  }

  tags = local.tags
}

resource "azurerm_private_endpoint" "keyvault" {
  name                = "pe-${local.base}-kv"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = "kv"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [local.dns_zone_ids.keyvault]
  }
}

# The identity running Terraform writes the generated secrets.
resource "azurerm_role_assignment" "kv_officer_deployer" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_role_assignment" "kv_officer_extra" {
  for_each             = toset(var.kv_secret_officer_object_ids)
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = each.value
}

# SonarQube workload identity: read-only.
resource "azurerm_role_assignment" "kv_reader_sonarqube" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.sonarqube.principal_id
}

#############################################
# Generated secrets
#############################################
resource "random_password" "sonar_db" {
  length           = 32
  special          = true
  override_special = "!#%*-_=+"
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
}

resource "random_password" "monitoring_passcode" {
  length  = 40
  special = false
}

resource "random_password" "search_password" {
  length  = 32
  special = false
}

resource "random_bytes" "jwt" {
  length = 32 # HS256 key; stored base64-encoded as SonarQube expects
}

locals {
  generated_secrets = {
    "sql-mi-admin-password"      = random_password.sql_mi_admin.result
    "sonar-db-username"          = "sonarqube"
    "sonar-db-password"          = random_password.sonar_db.result
    "sonar-jwt-secret"           = random_bytes.jwt.base64
    "sonar-monitoring-passcode"  = random_password.monitoring_passcode.result
    "sonar-search-user-password" = random_password.search_password.result
  }
}

resource "azurerm_key_vault_secret" "generated" {
  for_each     = local.generated_secrets
  name         = each.key
  value        = each.value
  key_vault_id = azurerm_key_vault.this.id
  content_type = "text/plain"
  tags         = local.tags

  depends_on = [azurerm_role_assignment.kv_officer_deployer, azurerm_private_endpoint.keyvault]

  lifecycle {
    # Rotation happens through the runbook (KV first, then SQL login, then pod restart).
    ignore_changes = [value]
  }
}

# Placeholder for the settings-encryption key. The real value (on-prem sonar-secret.txt) is written by
# migration/scripts/seed-keyvault.sh. If on-prem never used encrypted settings, the script writes a fresh key.
resource "azurerm_key_vault_secret" "sonar_secret_key" {
  name         = "sonar-secret-key"
  value        = "PLACEHOLDER-SEED-WITH-ONPREM-sonar-secret.txt"
  key_vault_id = azurerm_key_vault.this.id
  content_type = "text/plain"
  tags         = local.tags

  depends_on = [azurerm_role_assignment.kv_officer_deployer, azurerm_private_endpoint.keyvault]

  lifecycle {
    ignore_changes = [value]
  }
}

resource "azurerm_monitor_diagnostic_setting" "keyvault" {
  name                       = "diag-to-law"
  target_resource_id         = azurerm_key_vault.this.id
  log_analytics_workspace_id = local.log_analytics_workspace_id

  enabled_log {
    category_group = "audit"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
