#############################################
# VNet (new spoke, or subnets carved into an existing VNet)
#############################################
resource "azurerm_virtual_network" "this" {
  count               = var.create_vnet ? 1 : 0
  name                = "vnet-${local.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = var.vnet_address_space
  tags                = local.tags
}

locals {
  vnet_id      = var.create_vnet ? azurerm_virtual_network.this[0].id : var.existing_vnet_id
  vnet_id_part = split("/", local.vnet_id)
  vnet_rg      = local.vnet_id_part[4]
  vnet_name    = local.vnet_id_part[8]
}

resource "azurerm_subnet" "aks_nodes" {
  count                = var.aks_nodepool_subnet_id == null ? 1 : 0
  name                 = "snet-${local.base}-aks"
  resource_group_name  = local.vnet_rg
  virtual_network_name = local.vnet_name
  address_prefixes     = [var.subnet_cidrs.aks_nodes]
  service_endpoints    = ["Microsoft.Storage"]
}

resource "azurerm_subnet" "sql_mi" {
  name                 = "snet-${local.base}-sqlmi"
  resource_group_name  = local.vnet_rg
  virtual_network_name = local.vnet_name
  address_prefixes     = [var.subnet_cidrs.sql_mi]

  delegation {
    name = "managedinstancedelegation"
    service_delegation {
      name = "Microsoft.Sql/managedInstances"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
        "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
        "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
      ]
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  name                              = "snet-${local.base}-pe"
  resource_group_name               = local.vnet_rg
  virtual_network_name              = local.vnet_name
  address_prefixes                  = [var.subnet_cidrs.private_endpoints]
  private_endpoint_network_policies = "Enabled"
}

locals {
  aks_nodes_subnet_id = coalesce(var.aks_nodepool_subnet_id, try(azurerm_subnet.aks_nodes[0].id, null))
}

#############################################
# NSGs
#############################################
resource "azurerm_network_security_group" "sql_mi" {
  name                = "nsg-${local.base}-sqlmi"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags

  # MI "service-aided subnet configuration" adds its own mandatory management rules (priority 100-200 range).
  # The rules below only open TDS from approved sources. 1433 = proxy/redirect handshake, 11000-11999 = redirect.
  security_rule {
    name                       = "allow-tds-from-aks"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["1433", "11000-11999"]
    source_address_prefix      = var.aks_nodepool_subnet_id == null ? var.subnet_cidrs.aks_nodes : "VirtualNetwork"
    destination_address_prefix = var.subnet_cidrs.sql_mi
  }

  dynamic "security_rule" {
    for_each = length(var.onprem_cidrs) > 0 ? [1] : []
    content {
      name                       = "allow-tds-from-onprem"
      priority                   = 1010
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["1433", "11000-11999"]
      source_address_prefixes    = var.onprem_cidrs
      destination_address_prefix = var.subnet_cidrs.sql_mi
    }
  }

  security_rule {
    name                       = "deny-tds-other"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["1433", "11000-11999"]
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "sql_mi" {
  subnet_id                 = azurerm_subnet.sql_mi.id
  network_security_group_id = azurerm_network_security_group.sql_mi.id
}

resource "azurerm_network_security_group" "aks_nodes" {
  count               = var.aks_nodepool_subnet_id == null ? 1 : 0
  name                = "nsg-${local.base}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_subnet_network_security_group_association" "aks_nodes" {
  count                     = var.aks_nodepool_subnet_id == null ? 1 : 0
  subnet_id                 = azurerm_subnet.aks_nodes[0].id
  network_security_group_id = azurerm_network_security_group.aks_nodes[0].id
}

#############################################
# Route tables
#############################################
# MI requires a route table on its subnet; Azure manages the mandatory routes (service-aided config).
resource "azurerm_route_table" "sql_mi" {
  name                          = "rt-${local.base}-sqlmi"
  location                      = azurerm_resource_group.this.location
  resource_group_name           = azurerm_resource_group.this.name
  bgp_route_propagation_enabled = true
  tags                          = local.tags
}

resource "azurerm_subnet_route_table_association" "sql_mi" {
  subnet_id      = azurerm_subnet.sql_mi.id
  route_table_id = azurerm_route_table.sql_mi.id
}

resource "azurerm_route_table" "aks_nodes" {
  count                         = var.aks_nodepool_subnet_id == null && var.egress_firewall_ip != null ? 1 : 0
  name                          = "rt-${local.base}-aks"
  location                      = azurerm_resource_group.this.location
  resource_group_name           = azurerm_resource_group.this.name
  bgp_route_propagation_enabled = false
  tags                          = local.tags

  route {
    name                   = "default-to-firewall"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = var.egress_firewall_ip
  }
}

resource "azurerm_subnet_route_table_association" "aks_nodes" {
  count          = length(azurerm_route_table.aks_nodes)
  subnet_id      = azurerm_subnet.aks_nodes[0].id
  route_table_id = azurerm_route_table.aks_nodes[0].id
}

#############################################
# Hub peering (spoke side). The hub-side peering is owned by the network team.
#############################################
resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  count                        = var.create_vnet && var.hub_vnet_id != null ? 1 : 0
  name                         = "peer-${local.base}-to-hub"
  resource_group_name          = azurerm_resource_group.this.name
  virtual_network_name         = azurerm_virtual_network.this[0].name
  remote_virtual_network_id    = var.hub_vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  use_remote_gateways          = true
}

#############################################
# Private DNS zones (create locally only if the hub does not provide them)
#############################################
locals {
  dns_zones_to_create = {
    for k, v in {
      keyvault = "privatelink.vaultcore.azure.net"
      blob     = "privatelink.blob.core.windows.net"
    } : k => v if try(var.private_dns_zone_ids[k], null) == null
  }
}

resource "azurerm_private_dns_zone" "this" {
  for_each            = local.dns_zones_to_create
  name                = each.value
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each              = local.dns_zones_to_create
  name                  = "link-${local.base}-${each.key}"
  resource_group_name   = azurerm_resource_group.this.name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.key].name
  virtual_network_id    = local.vnet_id
  registration_enabled  = false
  tags                  = local.tags
}

locals {
  dns_zone_ids = {
    keyvault = coalesce(try(var.private_dns_zone_ids.keyvault, null), try(azurerm_private_dns_zone.this["keyvault"].id, null))
    blob     = coalesce(try(var.private_dns_zone_ids.blob, null), try(azurerm_private_dns_zone.this["blob"].id, null))
  }
}
