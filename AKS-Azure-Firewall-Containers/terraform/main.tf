data "azurerm_client_config" "current" {}

locals {
  node_resource_group_name = "rg-${var.cluster_name}-nodes"
  # Use the built-in ID so AzureRM does not list role definitions on the newly created VNet.
  network_contributor_role_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/4d97b98b-1d4f-4787-a291-c67834d212e7"
}

# Provides the isolated scope for all infrastructure created by this demo.
resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# Creates the BYO virtual network used by Azure CNI and Azure Firewall.
resource "azurerm_virtual_network" "this" {
  name                = var.vnet_name
  address_space       = [var.vnet_cidr]
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# Provides pod and node addresses from the VNet; Overlay mode is intentionally not used.
resource "azurerm_subnet" "aks" {
  name                            = "aks-subnet"
  resource_group_name             = azurerm_resource_group.this.name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [var.aks_subnet_cidr]
  default_outbound_access_enabled = false
}

# Creates the dedicated data-plane subnet required by Azure Firewall.
resource "azurerm_subnet" "firewall" {
  name                            = "AzureFirewallSubnet"
  resource_group_name             = azurerm_resource_group.this.name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [var.firewall_subnet_cidr]
  default_outbound_access_enabled = false
}

# Creates the dedicated management subnet required by this preview's firewall setup.
resource "azurerm_subnet" "firewall_management" {
  name                            = "AzureFirewallManagementSubnet"
  resource_group_name             = azurerm_resource_group.this.name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [var.firewall_management_subnet_cidr]
  default_outbound_access_enabled = false
}

# Supplies the static data-plane public IP resource consumed by the AzureFirewall CR.
resource "azurerm_public_ip" "firewall" {
  name                = "afc-firewall-ip"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

# Supplies the static management public IP resource consumed by the AzureFirewall CR.
resource "azurerm_public_ip" "firewall_management" {
  name                = "afc-firewall-management-ip"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

# Creates the dedicated controller identity used by AKS workload identity.
resource "azurerm_user_assigned_identity" "controller" {
  name                = "afc-controller-identity"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# Gives AKS a stable control-plane identity before it is created.
resource "azurerm_user_assigned_identity" "aks" {
  name                = "afc-aks-identity"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# Authorizes the AKS control plane to manage networking in the dedicated BYO VNet.
resource "azurerm_role_assignment" "aks_network_contributor" {
  scope              = azurerm_virtual_network.this.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.aks.principal_id
  principal_type     = "ServicePrincipal"
}

# Allows the federated controller identity to manage firewall resources in this demo RG.
resource "azurerm_role_assignment" "controller_network_contributor" {
  scope              = azurerm_resource_group.this.id
  role_definition_id = local.network_contributor_role_id
  principal_id       = azurerm_user_assigned_identity.controller.principal_id
  principal_type     = "ServicePrincipal"
}

# Creates the AKS cluster using custom VNet networking, OIDC, and workload identity.
resource "azurerm_kubernetes_cluster" "this" {
  name                      = var.cluster_name
  location                  = azurerm_resource_group.this.location
  resource_group_name       = azurerm_resource_group.this.name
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

  network_profile {
    network_plugin    = "azure"
    network_policy    = "azure"
    load_balancer_sku = "standard"
    outbound_type     = "loadBalancer"
    service_cidr      = var.service_cidr
    dns_service_ip    = var.dns_service_ip
  }

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }

  depends_on = [azurerm_role_assignment.aks_network_contributor]
}

# Creates a route table but leaves it unassociated until the firewall is healthy.
resource "azurerm_route_table" "firewall" {
  name                = "afc-firewall-routes"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = var.tags
}

# Directs default AKS subnet egress to the firewall during the second deployment phase.
resource "azurerm_route" "firewall_default" {
  count                  = var.enable_firewall_route ? 1 : 0
  name                   = "default-through-firewall"
  resource_group_name    = azurerm_resource_group.this.name
  route_table_name       = azurerm_route_table.firewall.name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = var.firewall_private_ip

  lifecycle {
    precondition {
      condition     = can(cidrnetmask("${var.firewall_private_ip}/32"))
      error_message = "Set firewall_private_ip to the private IPv4 address reported by the deployed AzureFirewall resource before enabling the firewall route."
    }
  }
}

# Associates the route only after the controller reports the firewall deployed.
resource "azurerm_subnet_route_table_association" "aks" {
  count          = var.enable_firewall_route ? 1 : 0
  subnet_id      = azurerm_subnet.aks.id
  route_table_id = azurerm_route_table.firewall.id

  depends_on = [
    azurerm_kubernetes_cluster.this,
    azurerm_route.firewall_default,
  ]
}

# Lets the controller service account exchange its AKS token for the managed identity.
resource "azurerm_federated_identity_credential" "controller" {
  name                = "afc-controller-federation"
  resource_group_name = azurerm_resource_group.this.name
  parent_id           = azurerm_user_assigned_identity.controller.id
  audience            = ["api://AzureADTokenExchange"]
  issuer              = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject             = "system:serviceaccount:firewall-namespace:azurefirewall-controller-sa"
}
