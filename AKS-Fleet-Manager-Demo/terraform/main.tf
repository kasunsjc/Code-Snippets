data "azurerm_client_config" "current" {}

locals {
  suffix = substr(replace(data.azurerm_client_config.current.subscription_id, "-", ""), 0, 6)

  member_clusters = {
    dev = {
      name        = "aks-fleet-upgrade-dev-${local.suffix}"
      environment = "development"
    }
    staging = {
      name        = "aks-fleet-upgrade-staging-${local.suffix}"
      environment = "staging"
    }
    prod = {
      name        = "aks-fleet-upgrade-prod-${local.suffix}"
      environment = "production"
    }
  }

  tags = {
    demo        = "aks-fleet-manager-upgrades"
    managed_by  = "terraform"
    environment = "demo"
  }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-aks-fleet-upgrade-${local.suffix}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_kubernetes_fleet_manager" "this" {
  name                = "fleet-upgrade-${local.suffix}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_kubernetes_cluster" "member" {
  for_each = local.member_clusters

  name                = each.value.name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  node_resource_group = "rg-aks-fleet-upgrade-${each.key}-${local.suffix}-nodes"
  dns_prefix          = each.value.name
  kubernetes_version  = var.kubernetes_version
  tags = {
    demo        = "aks-fleet-manager-upgrades"
    managed_by  = "terraform"
    environment = each.value.environment
  }

  default_node_pool {
    name       = "system"
    node_count = 1
    vm_size    = var.node_vm_size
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
    service_cidr        = "10.0.0.0/16"
    dns_service_ip      = "10.0.0.10"
    load_balancer_sku   = "standard"
  }
}

resource "azurerm_kubernetes_fleet_member" "member" {
  for_each = local.member_clusters

  name                  = "member-${each.key}"
  kubernetes_fleet_id   = azurerm_kubernetes_fleet_manager.this.id
  kubernetes_cluster_id = azurerm_kubernetes_cluster.member[each.key].id
  group                 = each.key
}

resource "azapi_resource" "update_strategy" {
  type      = "Microsoft.ContainerService/fleets/updateStrategies@2026-06-01"
  name      = "staged-upgrades"
  parent_id = azurerm_kubernetes_fleet_manager.this.id

  body = {
    properties = {
      strategy = {
        stages = [
          {
            name = "dev"
            groups = [
              {
                name = "dev"
              }
            ]
            afterStageWaitInSeconds = 300
          },
          {
            name = "staging"
            groups = [
              {
                name = "staging"
              }
            ]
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
            groups = [
              {
                name = "prod"
              }
            ]
          }
        ]
      }
    }
  }

  depends_on = [azurerm_kubernetes_fleet_member.member]
}
