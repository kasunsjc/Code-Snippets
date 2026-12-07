terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
}

data "azurerm_client_config" "current" {}

# Keep the lab isolated from other resources.
resource "azurerm_resource_group" "lab" {
  name     = "rg-kubevirt-lab-dev"
  location = var.location
}

# Provide two nested-virtualization-capable nodes for KubeVirt labs.
resource "azurerm_kubernetes_cluster" "lab" {
  name                = "aks-kubevirt-lab-dev"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  node_resource_group = "rg-kubevirt-lab-dev-nodes"
  dns_prefix          = "aks-kubevirt-lab-dev"
  kubernetes_version  = "1.36"
  sku_tier            = "Free"

  default_node_pool {
    name            = "system"
    vm_size         = "Standard_D4s_v5"
    node_count      = 2
    os_sku          = "Ubuntu"
    os_disk_size_gb = 128

    upgrade_settings {
      max_surge = "1"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
  }
}
