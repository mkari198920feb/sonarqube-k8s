subscription_id = "00000000-0000-0000-0000-000000000000" # TODO: nonprod subscription
environment     = "nonprod"
location        = "eastus2"
name_prefix     = "sonarqube"

tags = {
  cost_center = "TODO"
  owner       = "platform-engineering"
  data_class  = "internal"
}

# Networking: spoke peered to the hub that carries ExpressRoute to on-prem
create_vnet        = true
vnet_address_space = ["10.60.0.0/20"]
subnet_cidrs = {
  aks_nodes         = "10.60.0.0/22"
  sql_mi            = "10.60.4.0/26"
  private_endpoints = "10.60.5.0/27"
}
hub_vnet_id        = null           # TODO: /subscriptions/.../virtualNetworks/vnet-hub
egress_firewall_ip = null           # TODO: hub Azure Firewall private IP if egress is forced through it
onprem_cidrs       = ["10.0.0.0/8"] # TODO: on-prem DBA/jump host ranges

# Reuse hub-managed private DNS zones if they exist
private_dns_zone_ids = {
  keyvault = null
  blob     = null
}

# AKS: dedicated cluster in nonprod
create_aks_cluster         = true
aks_admin_group_object_ids = ["00000000-0000-0000-0000-000000000000"] # TODO: platform admins group

sonar_app_pool = {
  vm_size   = "Standard_D8ds_v5"
  min_count = 2
  max_count = 3
}

sonar_search_pool = {
  vm_size    = "Standard_E4ds_v5"
  node_count = 3
}

sql_mi = {
  sku_name               = "GP_Gen5"
  vcores                 = 4
  storage_size_in_gb     = 128
  collation              = "SQL_Latin1_General_CP1_CS_AS" # TODO: MUST match on-prem SERVERPROPERTY('Collation')
  license_type           = "BasePrice"
  zone_redundant_enabled = false
  backup_storage_type    = "LRS"
  timezone_id            = "UTC"
  database_format        = "SQLServer2022"
}

sql_entra_admin = {
  login_username = "grp-sonarqube-dba"                    # TODO
  object_id      = "00000000-0000-0000-0000-000000000000" # TODO
}

log_analytics_workspace_id = null
action_group_id            = null
