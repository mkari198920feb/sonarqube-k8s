#############################################
# AKS: either a dedicated private cluster, or SonarQube node pools on an existing cluster.
#############################################
data "azurerm_kubernetes_cluster" "existing" {
  count               = var.create_aks_cluster ? 0 : 1
  name                = var.existing_aks.name
  resource_group_name = var.existing_aks.resource_group_name
}

resource "azurerm_user_assigned_identity" "aks_control_plane" {
  count               = var.create_aks_cluster ? 1 : 0
  name                = "id-${local.base}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

# Control-plane identity manages node NICs / route table in the spoke subnet.
resource "azurerm_role_assignment" "aks_network_contributor" {
  count                = var.create_aks_cluster ? 1 : 0
  scope                = local.aks_nodes_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks_control_plane[0].principal_id
}

resource "azurerm_kubernetes_cluster" "this" {
  count               = var.create_aks_cluster ? 1 : 0
  name                = "aks-${local.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = local.base
  kubernetes_version  = var.kubernetes_version
  node_resource_group = "rg-${local.base}-aks-nodes"
  sku_tier            = var.environment == "prod" ? "Standard" : "Free"

  private_cluster_enabled   = true
  local_account_disabled    = true
  oidc_issuer_enabled       = true
  workload_identity_enabled = true
  azure_policy_enabled      = true
  image_cleaner_enabled     = true

  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks_control_plane[0].id]
  }

  azure_active_directory_role_based_access_control {
    tenant_id              = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled     = true
    admin_group_object_ids = var.aks_admin_group_object_ids
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = var.aks_system_pool.vm_size
    vnet_subnet_id               = local.aks_nodes_subnet_id
    zones                        = ["1", "2", "3"]
    auto_scaling_enabled         = true
    min_count                    = var.aks_system_pool.min_count
    max_count                    = var.aks_system_pool.max_count
    only_critical_addons_enabled = true
    os_sku                       = "AzureLinux"
    os_disk_type                 = "Ephemeral"
    temporary_name_for_rotation  = "systemtmp"

    upgrade_settings {
      max_surge = "33%"
    }
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = var.aks_pod_cidr
    service_cidr        = var.aks_service_cidr
    dns_service_ip      = var.aks_dns_service_ip
    outbound_type       = var.egress_firewall_ip != null ? "userDefinedRouting" : "loadBalancer"
  }

  key_vault_secrets_provider {
    secret_rotation_enabled  = true
    secret_rotation_interval = "2m"
  }

  oms_agent {
    log_analytics_workspace_id      = local.log_analytics_workspace_id
    msi_auth_for_monitoring_enabled = true
  }

  maintenance_window_auto_upgrade {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Sunday"
    start_time  = "06:00"
    utc_offset  = "+00:00"
  }

  maintenance_window_node_os {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Sunday"
    start_time  = "10:00"
    utc_offset  = "+00:00"
  }

  tags = local.tags

  depends_on = [azurerm_role_assignment.aks_network_contributor, azurerm_subnet_route_table_association.aks_nodes]

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count, kubernetes_version]
  }
}

locals {
  aks_id          = var.create_aks_cluster ? azurerm_kubernetes_cluster.this[0].id : data.azurerm_kubernetes_cluster.existing[0].id
  aks_oidc_issuer = var.create_aks_cluster ? azurerm_kubernetes_cluster.this[0].oidc_issuer_url : data.azurerm_kubernetes_cluster.existing[0].oidc_issuer_url
}

#############################################
# SonarQube node pools (dedicated + tainted so nothing else lands on them)
#############################################
resource "azurerm_kubernetes_cluster_node_pool" "sonar_app" {
  name                        = "sonarapp"
  kubernetes_cluster_id       = local.aks_id
  vm_size                     = var.sonar_app_pool.vm_size
  vnet_subnet_id              = local.aks_nodes_subnet_id
  zones                       = ["1", "2", "3"]
  auto_scaling_enabled        = true
  min_count                   = var.sonar_app_pool.min_count
  max_count                   = var.sonar_app_pool.max_count
  mode                        = "User"
  os_sku                      = "AzureLinux"
  os_disk_type                = "Ephemeral"
  temporary_name_for_rotation = "sonarapptmp"

  node_labels = { "workload" = "sonarqube-app" }
  node_taints = ["workload=sonarqube:NoSchedule"]

  upgrade_settings {
    max_surge                = "1"
    drain_timeout_in_minutes = 30
  }

  tags = local.tags

  lifecycle {
    ignore_changes = [node_count]
  }
}

resource "azurerm_kubernetes_cluster_node_pool" "sonar_search" {
  name                        = "sonarsearch"
  kubernetes_cluster_id       = local.aks_id
  vm_size                     = var.sonar_search_pool.vm_size
  vnet_subnet_id              = local.aks_nodes_subnet_id
  zones                       = ["1", "2", "3"]
  auto_scaling_enabled        = false
  node_count                  = var.sonar_search_pool.node_count
  mode                        = "User"
  os_sku                      = "AzureLinux"
  os_disk_type                = "Ephemeral"
  temporary_name_for_rotation = "sonarsrchtmp"

  node_labels = { "workload" = "sonarqube-search" }
  node_taints = ["workload=sonarqube:NoSchedule"]

  # AKS caps vm.max_map_count at 262144 here; Elasticsearch in SonarQube needs 524288.
  # The node-tuning DaemonSet in gitops/platform raises it to 524288 on these nodes only.
  linux_os_config {
    sysctl_config {
      vm_max_map_count = 262144
      fs_file_max      = 131072
    }
  }

  upgrade_settings {
    max_surge                = "1"
    drain_timeout_in_minutes = 30
  }

  tags = local.tags
}

#############################################
# Workload identity for SonarQube pods -> Key Vault
#############################################
resource "azurerm_user_assigned_identity" "sonarqube" {
  name                = "id-${local.base}-workload"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "sonarqube" {
  name                      = "fic-${local.base}-${var.k8s_namespace}-${var.k8s_service_account}"
  user_assigned_identity_id = azurerm_user_assigned_identity.sonarqube.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = local.aks_oidc_issuer
  subject                   = "system:serviceaccount:${var.k8s_namespace}:${var.k8s_service_account}"
}
