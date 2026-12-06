#############################################
# General
#############################################
variable "subscription_id" {
  description = "Target Azure subscription ID."
  type        = string
}

variable "environment" {
  description = "Short environment name (nonprod, prod). Used in resource names."
  type        = string
  validation {
    condition     = contains(["nonprod", "prod"], var.environment)
    error_message = "environment must be nonprod or prod."
  }
}

variable "location" {
  description = "Azure region. Must support Availability Zones for zone-redundant MI and AKS."
  type        = string
  default     = "eastus2"
}

variable "name_prefix" {
  description = "Prefix applied to all resource names (e.g. org/app code)."
  type        = string
  default     = "sonarqube"
}

variable "tags" {
  description = "Tags applied to every resource (cost center, owner, data classification...)."
  type        = map(string)
  default     = {}
}

#############################################
# Networking
#############################################
variable "create_vnet" {
  description = "Create a dedicated spoke VNet. Set false to use an existing VNet (existing_vnet_id)."
  type        = bool
  default     = true
}

variable "existing_vnet_id" {
  description = "Resource ID of an existing VNet when create_vnet = false."
  type        = string
  default     = null
}

variable "vnet_address_space" {
  description = "Address space for the spoke VNet when create_vnet = true."
  type        = list(string)
  default     = ["10.60.0.0/20"]
}

variable "subnet_cidrs" {
  description = <<-EOT
    Subnet CIDRs. aks_nodes hosts the SonarQube node pools (Azure CNI Overlay, so pods do not consume
    VNet IPs). sql_mi must be /27 or larger and is dedicated/delegated to Managed Instance.
    private_endpoints hosts Key Vault / Storage private endpoints.
  EOT
  type = object({
    aks_nodes         = string
    sql_mi            = string
    private_endpoints = string
  })
  default = {
    aks_nodes         = "10.60.0.0/22"
    sql_mi            = "10.60.4.0/26"
    private_endpoints = "10.60.5.0/27"
  }
}

variable "hub_vnet_id" {
  description = "Optional hub VNet ID to peer with (ExpressRoute/VPN to on-prem lives in the hub). Null to skip."
  type        = string
  default     = null
}

variable "egress_firewall_ip" {
  description = "Optional hub firewall private IP. When set, AKS and MI subnets route 0.0.0.0/0 through it (UDR)."
  type        = string
  default     = null
}

variable "onprem_cidrs" {
  description = "On-prem CIDRs allowed to reach SQL MI (for migration tooling / DBAs) and the backup storage account."
  type        = list(string)
  default     = []
}

variable "private_dns_zone_ids" {
  description = <<-EOT
    Existing central private DNS zone IDs (hub-managed). If a key is null, a zone is created and linked locally.
    Keys: keyvault (privatelink.vaultcore.azure.net), blob (privatelink.blob.core.windows.net).
  EOT
  type = object({
    keyvault = optional(string)
    blob     = optional(string)
  })
  default = {}
}

#############################################
# AKS
#############################################
variable "create_aks_cluster" {
  description = "Create a dedicated AKS cluster. Set false to add SonarQube node pools to an existing cluster."
  type        = bool
  default     = true
}

variable "existing_aks" {
  description = "Existing cluster (name + resource group) when create_aks_cluster = false."
  type = object({
    name                = string
    resource_group_name = string
  })
  default = null
}

variable "aks_nodepool_subnet_id" {
  description = "Override subnet for the SonarQube node pools (must be in the existing cluster's VNet when reusing a cluster)."
  type        = string
  default     = null
}

variable "kubernetes_version" {
  description = "AKS control-plane version (null = latest default). Pin in prod."
  type        = string
  default     = null
}

variable "aks_admin_group_object_ids" {
  description = "Entra ID group object IDs granted AKS RBAC Cluster Admin."
  type        = list(string)
  default     = []
}

variable "aks_system_pool" {
  description = "System node pool sizing (only used when create_aks_cluster = true)."
  type = object({
    vm_size   = string
    min_count = number
    max_count = number
  })
  default = {
    vm_size   = "Standard_D4ds_v5"
    min_count = 3
    max_count = 5
  }
}

variable "sonar_app_pool" {
  description = <<-EOT
    Node pool for SonarQube DCE application nodes (web + compute engine). Each app pod requests ~4 vCPU / 12 GiB
    with the values in gitops/values. Keep min_count >= app replicas so pods spread across zones.
  EOT
  type = object({
    vm_size   = string
    min_count = number
    max_count = number
  })
  default = {
    vm_size   = "Standard_D8ds_v5"
    min_count = 3
    max_count = 6
  }
}

variable "sonar_search_pool" {
  description = <<-EOT
    Node pool for SonarQube DCE search nodes (Elasticsearch). Memory-optimised. DCE requires exactly 3 search nodes,
    so keep this pool at a fixed 3 nodes across 3 zones.
  EOT
  type = object({
    vm_size    = string
    node_count = number
  })
  default = {
    vm_size    = "Standard_E4ds_v5"
    node_count = 3
  }
}

variable "aks_service_cidr" {
  type    = string
  default = "172.16.0.0/16"
}

variable "aks_dns_service_ip" {
  type    = string
  default = "172.16.0.10"
}

variable "aks_pod_cidr" {
  type    = string
  default = "192.168.0.0/16"
}

#############################################
# SQL Managed Instance
#############################################
variable "sql_mi" {
  description = <<-EOT
    SQL Managed Instance settings.
    collation MUST equal the on-prem server collation (SELECT SERVERPROPERTY('Collation')) and MUST be CS_AS.
    It cannot be changed after creation.
  EOT
  type = object({
    sku_name               = string
    vcores                 = number
    storage_size_in_gb     = number
    collation              = string
    license_type           = string
    zone_redundant_enabled = bool
    backup_storage_type    = string
    timezone_id            = string
    database_format        = string
  })
  default = {
    sku_name               = "GP_Gen5"
    vcores                 = 8
    storage_size_in_gb     = 256
    collation              = "SQL_Latin1_General_CP1_CS_AS"
    license_type           = "BasePrice" # Azure Hybrid Benefit; use LicenseIncluded if you have no SA licenses
    zone_redundant_enabled = true
    backup_storage_type    = "GZRS"
    timezone_id            = "UTC"
    database_format        = "SQLServer2022" # keeps backups restorable to on-prem SQL Server 2022 (rollback path)
  }

  validation {
    condition     = can(regex("_CS_AS", var.sql_mi.collation))
    error_message = "SonarQube requires a case-sensitive, accent-sensitive (CS_AS) collation."
  }
}

variable "sql_mi_admin_login" {
  description = "SQL admin login for break-glass access. Password is generated and stored in Key Vault."
  type        = string
  default     = "sqlmiadmin"
}

variable "sql_entra_admin" {
  description = "Entra ID group set as MI administrator (DBA team)."
  type = object({
    login_username = string
    object_id      = string
  })
}

variable "sonar_db_name" {
  description = "Database name restored from on-prem."
  type        = string
  default     = "sonarqube"
}

#############################################
# Monitoring
#############################################
variable "log_analytics_workspace_id" {
  description = "Existing central Log Analytics workspace ID. Null creates one in the SonarQube resource group."
  type        = string
  default     = null
}

variable "action_group_id" {
  description = "Existing Azure Monitor action group for alerts (on-call routing). Null disables alerts."
  type        = string
  default     = null
}

#############################################
# Workload / GitOps
#############################################
variable "k8s_namespace" {
  type    = string
  default = "sonarqube"
}

variable "k8s_service_account" {
  type    = string
  default = "sonarqube"
}

variable "kv_secret_officer_object_ids" {
  description = "Principals (pipeline SP, platform admins) allowed to write Key Vault secrets."
  type        = list(string)
  default     = []
}
