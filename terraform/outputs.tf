output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "aks_cluster_id" {
  value = local.aks_id
}

output "sql_mi_name" {
  value = azurerm_mssql_managed_instance.this.name
}

output "sql_mi_fqdn" {
  description = "Private FQDN used in the JDBC URL."
  value       = azurerm_mssql_managed_instance.this.fqdn
}

output "jdbc_url" {
  description = "Paste into gitops/values/values-<env>.yaml -> jdbcOverwrite.jdbcUrl"
  value = join(";", [
    "jdbc:sqlserver://${azurerm_mssql_managed_instance.this.fqdn}:1433",
    "databaseName=${var.sonar_db_name}",
    "encrypt=true",
    "trustServerCertificate=false",
    "hostNameInCertificate=*.${azurerm_mssql_managed_instance.this.dns_zone}.database.windows.net",
    "loginTimeout=30",
  ])
}

output "key_vault_name" {
  value = azurerm_key_vault.this.name
}

output "key_vault_uri" {
  value = azurerm_key_vault.this.vault_uri
}

output "migration_storage_account" {
  value = azurerm_storage_account.migration.name
}

output "migration_container_url" {
  value = "${azurerm_storage_account.migration.primary_blob_endpoint}${azurerm_storage_container.backups.name}"
}

output "workload_identity_client_id" {
  description = "Paste into gitops/platform overlays (ServiceAccount annotation + SecretProviderClass clientID)."
  value       = azurerm_user_assigned_identity.sonarqube.client_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}
