data "azurerm_client_config" "current" {}

locals {
  # dev-2 is deployed outside the fleet so connect-cluster.sh can demo joining it.
  clusters = {
    "dev-1"  = { site = "site1", environment = "dev", fleet_member = true }
    "dev-2"  = { site = "site2", environment = "dev", fleet_member = false }
    "acc-1"  = { site = "site1", environment = "acc", fleet_member = true }
    "acc-2"  = { site = "site2", environment = "acc", fleet_member = true }
    "prod-1" = { site = "site1", environment = "prod", fleet_member = true }
    "prod-2" = { site = "site2", environment = "prod", fleet_member = true }
  }

  sites = {
    site1 = { location = var.cluster_locations.site1, address_space = "10.1.0.0/16", subnet = "10.1.0.0/22" }
    site2 = { location = var.cluster_locations.site2, address_space = "10.2.0.0/16", subnet = "10.2.0.0/22" }
  }

  tags = {
    Environment = "Demo"
    Project     = "AKS-Fleet-Manager"
    ManagedBy   = "Terraform"
  }
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "law-fleet-${var.environment_name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_virtual_network" "this" {
  for_each = local.sites

  name                = "vnet-fleet-${trimprefix(each.key, "site")}-${var.environment_name}"
  location            = each.value.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = [each.value.address_space]
  tags                = local.tags
}

resource "azurerm_subnet" "aks" {
  for_each = local.sites

  name                 = "aks-subnet"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this[each.key].name
  address_prefixes     = [each.value.subnet]
}

resource "azurerm_kubernetes_cluster" "this" {
  for_each = local.clusters

  name                = "aks-${each.key}-${var.environment_name}"
  location            = local.sites[each.value.site].location
  resource_group_name = azurerm_resource_group.this.name
  node_resource_group = "rg-aks-${each.key}-${var.environment_name}-nodes"
  dns_prefix          = "aks-${each.key}-${var.environment_name}"
  kubernetes_version  = var.kubernetes_version

  # Fleet update runs own Kubernetes and node image upgrades in this demo.
  node_os_upgrade_channel   = "None"
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  tags = merge(local.tags, {
    Environment = each.value.environment
    Cluster     = each.value.fleet_member ? each.key : "${each.key}-standalone"
    Region      = local.sites[each.value.site].location
  }, each.value.fleet_member ? {} : { Standalone = "true" })

  default_node_pool {
    name                 = "systempool"
    vm_size              = var.node_vm_size
    vnet_subnet_id       = azurerm_subnet.aks[each.value.site].id
    auto_scaling_enabled = true
    node_count           = 2
    min_count            = 1
    max_count            = 3
    max_pods             = 110

    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  # Manual is the AKS default (no node auto-provisioning); stated explicitly for clarity.
  node_provisioning_profile {
    mode = "Manual"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "172.16.0.0/22"
    dns_service_ip      = "172.16.0.10"
    load_balancer_sku   = "standard"
  }

  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  lifecycle {
    # Versions and node counts change through Fleet update runs and the autoscaler.
    ignore_changes = [
      kubernetes_version,
      default_node_pool[0].orchestrator_version,
      default_node_pool[0].node_count,
    ]
  }
}

# azapi is used because azurerm no longer sends hub_profile, and the demo needs a hub cluster.
resource "azapi_resource" "fleet" {
  type      = "Microsoft.ContainerService/fleets@2025-03-01"
  name      = "fleet-${var.environment_name}"
  parent_id = azurerm_resource_group.this.id
  location  = azurerm_resource_group.this.location
  tags      = local.tags

  body = {
    properties = {
      hubProfile = {
        dnsPrefix = "fleet-${var.environment_name}-hub"
      }
    }
  }
}

resource "azurerm_role_assignment" "fleet_admin" {
  scope                = azapi_resource.fleet.id
  role_definition_name = "Azure Kubernetes Fleet Manager RBAC Cluster Admin"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_kubernetes_fleet_member" "this" {
  for_each = { for k, v in local.clusters : k => v if v.fleet_member }

  name                  = "${azurerm_kubernetes_cluster.this[each.key].name}-member"
  kubernetes_fleet_id   = azapi_resource.fleet.id
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this[each.key].id
  group                 = each.value.environment
}

resource "azapi_resource" "update_strategy" {
  type      = "Microsoft.ContainerService/fleets/updateStrategies@2026-06-01"
  name      = "staged-upgrades"
  parent_id = azapi_resource.fleet.id

  body = {
    properties = {
      strategy = {
        stages = [
          {
            name                    = "dev"
            groups                  = [{ name = "dev" }]
            afterStageWaitInSeconds = 300
          },
          {
            name                    = "acc"
            groups                  = [{ name = "acc" }]
            afterStageWaitInSeconds = 900
          },
          {
            name = "prod"
            beforeGates = [
              {
                displayName = "Approve production upgrade"
                type        = "Approval"
              }
            ]
            groups = [{ name = "prod" }]
          }
        ]
      }
    }
  }

  depends_on = [azurerm_kubernetes_fleet_member.this]
}
