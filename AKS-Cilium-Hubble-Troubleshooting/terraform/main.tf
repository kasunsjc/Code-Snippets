# ============================================================
# AKS with Azure CNI powered by Cilium + ACNS (Hubble)
# ------------------------------------------------------------
# - Azure CNI overlay + Cilium data plane / network policy
# - ACNS Container Network Observability (Hubble relay, flows)
# - ACNS Container Network Security (FQDN + L7 policies)
# ============================================================

locals {
  node_resource_group_name = "rg-${var.project}-${var.environment}-nodes"
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = var.cluster_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.cluster_name
  kubernetes_version  = var.kubernetes_version
  node_resource_group = local.node_resource_group_name
  tags                = var.tags

  default_node_pool {
    name                 = "system"
    vm_size              = var.node_vm_size
    node_count           = var.node_count
    auto_scaling_enabled = true
    min_count            = var.node_min_count
    max_count            = var.node_max_count

    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = var.pod_cidr

    advanced_networking {
      observability_enabled = true
      security_enabled      = true
    }
  }

  lifecycle {
    ignore_changes = [default_node_pool[0].node_count]
  }
}

# azurerm has no attribute for advancedNetworkPolicies yet; L7 is needed for
# Hubble DNS (FQDN policy) and HTTP (L7 policy) visibility.
# Older API versions (e.g. 2025-04-01) silently drop advancedNetworkPolicies.
resource "azapi_update_resource" "acns_l7_policy_mode" {
  type        = "Microsoft.ContainerService/managedClusters@2025-10-01"
  resource_id = azurerm_kubernetes_cluster.this.id

  body = {
    properties = {
      networkProfile = {
        advancedNetworking = {
          security = {
            advancedNetworkPolicies = "L7"
          }
        }
      }
    }
  }
}
