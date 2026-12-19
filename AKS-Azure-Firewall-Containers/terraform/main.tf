data "azurerm_client_config" "current" {}

locals {
  node_resource_group_name = "rg-${var.cluster_name}-nodes"
  # Use the built-in ID so AzureRM does not list role definitions on newly created scopes.
  network_contributor_role_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/4d97b98b-1d4f-4787-a291-c67834d212e7"
}

# ---------------------------------------------------------------------------
# Hub: centrally managed network and Azure Firewall (owned by the platform team)
# ---------------------------------------------------------------------------

resource "azurerm_resource_group" "hub" {
  name     = var.hub_resource_group_name
  location = var.location
  tags     = var.tags
}

resource "azurerm_virtual_network" "hub" {
  name                = var.hub_vnet_name
  address_space       = [var.hub_vnet_cidr]
  location            = azurerm_resource_group.hub.location
  resource_group_name = azurerm_resource_group.hub.name
  tags                = var.tags
}

resource "azurerm_subnet" "firewall" {
  name                            = "AzureFirewallSubnet"
  resource_group_name             = azurerm_resource_group.hub.name
  virtual_network_name            = azurerm_virtual_network.hub.name
  address_prefixes                = [var.firewall_subnet_cidr]
  default_outbound_access_enabled = false
}

resource "azurerm_public_ip" "firewall" {
  name                = "pip-${var.firewall_name}"
  location            = azurerm_resource_group.hub.location
  resource_group_name = azurerm_resource_group.hub.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

# Base (parent) policy owned by the platform team. The controller creates a child
# policy that inherits from it and never modifies this one.
resource "azurerm_firewall_policy" "base" {
  name                     = "afwp-${var.firewall_name}-base"
  location                 = azurerm_resource_group.hub.location
  resource_group_name      = azurerm_resource_group.hub.name
  sku                      = var.firewall_sku_tier
  threat_intelligence_mode = "Alert"
  tags                     = var.tags
}

# Mirrors the base rules the controller would create for a managed firewall:
# AKS egress requirements plus the Azure Firewall for Containers service endpoint.
resource "azurerm_firewall_policy_rule_collection_group" "aks_required" {
  name               = "AKSFirewallBasePolicyRCGName"
  firewall_policy_id = azurerm_firewall_policy.base.id
  priority           = 100

  network_rule_collection {
    name     = "AllowAksControlPlaneNetwork"
    priority = 100
    action   = "Allow"

    rule {
      name                  = "Allow_AKS_ControlPlane_Network"
      protocols             = ["TCP"]
      source_addresses      = ["*"]
      destination_addresses = ["AzureKubernetesService"]
      destination_ports     = ["443"]
    }
  }

  application_rule_collection {
    name     = "AllowAksControlPlaneApp"
    priority = 101
    action   = "Allow"

    rule {
      name                  = "Allow_AKS_ControlPlane_App"
      source_addresses      = ["*"]
      destination_fqdn_tags = ["AzureKubernetesService"]

      protocols {
        type = "Https"
        port = 443
      }
    }

    rule {
      name              = "Allow_AFC_Service"
      source_addresses  = ["*"]
      destination_fqdns = ["*.afc.azure.com"]

      protocols {
        type = "Https"
        port = 443
      }
    }
  }
}

resource "azurerm_firewall" "hub" {
  name                = var.firewall_name
  location            = azurerm_resource_group.hub.location
  resource_group_name = azurerm_resource_group.hub.name
  sku_name            = "AZFW_VNet"
  sku_tier            = var.firewall_sku_tier
  firewall_policy_id  = azurerm_firewall_policy.base.id
  tags                = var.tags

  ip_configuration {
    name                 = "ipconfig"
    subnet_id            = azurerm_subnet.firewall.id
    public_ip_address_id = azurerm_public_ip.firewall.id
  }

  lifecycle {
    # The controller associates its child policy with the firewall after attachment.
    ignore_changes = [firewall_policy_id]
  }

  depends_on = [azurerm_firewall_policy_rule_collection_group.aks_required]
}

resource "azurerm_log_analytics_workspace" "hub" {
  name                = "log-${var.firewall_name}"
  location            = azurerm_resource_group.hub.location
  resource_group_name = azurerm_resource_group.hub.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

# Sends rule hits to resource-specific tables (AZFWApplicationRule, AZFWNetworkRule).
resource "azurerm_monitor_diagnostic_setting" "firewall" {
  name                           = "firewall-logs"
  target_resource_id             = azurerm_firewall.hub.id
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.hub.id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category_group = "allLogs"
  }
}

# ---------------------------------------------------------------------------
# Spoke: application landing zone with the AKS cluster
# ---------------------------------------------------------------------------

resource "azurerm_resource_group" "spoke" {
  name     = var.spoke_resource_group_name
  location = var.location
  tags     = var.tags
}

resource "azurerm_virtual_network" "spoke" {
  name                = var.spoke_vnet_name
  address_space       = [var.spoke_vnet_cidr]
  location            = azurerm_resource_group.spoke.location
  resource_group_name = azurerm_resource_group.spoke.name
  tags                = var.tags
}

# Flat Azure CNI: pods get VNet IPs so the firewall sees pod source addresses.
resource "azurerm_subnet" "aks" {
  name                            = "snet-aks"
  resource_group_name             = azurerm_resource_group.spoke.name
  virtual_network_name            = azurerm_virtual_network.spoke.name
  address_prefixes                = [var.aks_subnet_cidr]
  default_outbound_access_enabled = false
}

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  name                      = "peer-hub-to-spoke"
  resource_group_name       = azurerm_resource_group.hub.name
  virtual_network_name      = azurerm_virtual_network.hub.name
  remote_virtual_network_id = azurerm_virtual_network.spoke.id
  allow_forwarded_traffic   = true
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  name                      = "peer-spoke-to-hub"
  resource_group_name       = azurerm_resource_group.spoke.name
  virtual_network_name      = azurerm_virtual_network.spoke.name
  remote_virtual_network_id = azurerm_virtual_network.hub.id
  allow_forwarded_traffic   = true
}

# Forces all spoke egress through the hub firewall, as in a typical landing zone.
resource "azurerm_route_table" "spoke" {
  name                          = "rt-${var.cluster_name}"
  location                      = azurerm_resource_group.spoke.location
  resource_group_name           = azurerm_resource_group.spoke.name
  bgp_route_propagation_enabled = false
  tags                          = var.tags
}

resource "azurerm_route" "default_to_hub_firewall" {
  name                   = "default-to-hub-firewall"
  resource_group_name    = azurerm_resource_group.spoke.name
  route_table_name       = azurerm_route_table.spoke.name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = azurerm_firewall.hub.ip_configuration[0].private_ip_address
}

resource "azurerm_subnet_route_table_association" "aks" {
  subnet_id      = azurerm_subnet.aks.id
  route_table_id = azurerm_route_table.spoke.id
}

resource "azurerm_user_assigned_identity" "aks" {
  name                = "id-${var.cluster_name}"
  location            = azurerm_resource_group.spoke.location
  resource_group_name = azurerm_resource_group.spoke.name
  tags                = var.tags
}

resource "azurerm_user_assigned_identity" "controller" {
  name                = "id-${var.cluster_name}-afc-controller"
  location            = azurerm_resource_group.spoke.location
  resource_group_name = azurerm_resource_group.spoke.name
  tags                = var.tags
}

# AKS needs to join nodes to the spoke subnet and read its route table for UDR egress.
resource "azurerm_role_assignment" "aks_spoke_vnet" {
  scope              = azurerm_virtual_network.spoke.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.aks.principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "aks_route_table" {
  scope              = azurerm_route_table.spoke.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.aks.principal_id
  principal_type     = "ServicePrincipal"
}

# The controller creates the child policy in the hub and associates it with the existing firewall.
resource "azurerm_role_assignment" "controller_hub" {
  scope              = azurerm_resource_group.hub.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.controller.principal_id
  principal_type     = "ServicePrincipal"
}

# The controller resolves the protected AKS workload subnet in the spoke.
resource "azurerm_role_assignment" "controller_spoke_vnet" {
  scope              = azurerm_virtual_network.spoke.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.controller.principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_kubernetes_cluster" "this" {
  name                      = var.cluster_name
  location                  = azurerm_resource_group.spoke.location
  resource_group_name       = azurerm_resource_group.spoke.name
  node_resource_group       = local.node_resource_group_name
  dns_prefix                = var.cluster_name
  kubernetes_version        = var.kubernetes_version
  oidc_issuer_enabled       = true
  workload_identity_enabled = true
  tags                      = var.tags

  default_node_pool {
    name                 = "system"
    vm_size              = var.node_vm_size
    node_count           = var.node_count
    auto_scaling_enabled = true
    min_count            = var.node_count
    max_count            = var.node_max_count
    vnet_subnet_id       = azurerm_subnet.aks.id

    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  # Manual is the AKS default (no node auto-provisioning); stated explicitly for clarity.
  node_provisioning_profile {
    mode = "Manual"
  }

  network_profile {
    network_plugin    = "azure"
    network_policy    = "azure"
    load_balancer_sku = "standard"
    outbound_type     = "userDefinedRouting"
    service_cidr      = var.service_cidr
    dns_service_ip    = var.dns_service_ip
  }

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }

  # Node bootstrap egress goes through the hub firewall, so routing, peering, and
  # the AKS-required firewall rules must all exist before the cluster is created.
  depends_on = [
    azurerm_role_assignment.aks_spoke_vnet,
    azurerm_role_assignment.aks_route_table,
    azurerm_route.default_to_hub_firewall,
    azurerm_subnet_route_table_association.aks,
    azurerm_virtual_network_peering.hub_to_spoke,
    azurerm_virtual_network_peering.spoke_to_hub,
    azurerm_firewall_policy_rule_collection_group.aks_required,
  ]
}

resource "azurerm_federated_identity_credential" "controller" {
  name                      = "afc-controller-federation"
  user_assigned_identity_id = azurerm_user_assigned_identity.controller.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject                   = "system:serviceaccount:firewall-namespace:azurefirewall-controller-sa"
}
