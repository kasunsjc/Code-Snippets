locals {
  # A new suffix per deployment avoids clashes with names still held by a recently deleted demo.
  resource_group_name = "${var.resource_group_name}-${random_string.suffix.result}"
  dev_center_name     = "${var.dev_center_name}-${random_string.suffix.result}"
  pool_name           = "${var.pool_name}-${random_string.suffix.result}"
}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
  numeric = true
}

resource "azurerm_resource_group" "demo" {
  name     = local.resource_group_name
  location = var.location
}

resource "azurerm_dev_center" "demo" {
  name                = local.dev_center_name
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
}

resource "azurerm_dev_center_project" "demo" {
  name                = var.dev_center_project_name
  dev_center_id       = azurerm_dev_center.demo.id
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
}

resource "azapi_resource" "pool" {
  type      = "Microsoft.DevOpsInfrastructure/pools@2024-10-19"
  name      = local.pool_name
  parent_id = azurerm_resource_group.demo.id
  location  = azurerm_resource_group.demo.location

  body = {
    properties = {
      devCenterProjectResourceId = azurerm_dev_center_project.demo.id
      maximumConcurrency         = var.maximum_agents
      organizationProfile = {
        kind = "AzureDevOps"
        organizations = [{
          url         = "https://dev.azure.com/${var.azure_devops_organization}"
          projects    = [var.azure_devops_project]
          parallelism = var.maximum_agents
        }]
        permissionProfile = {
          kind = "CreatorOnly"
        }
      }
      agentProfile = {
        kind = "Stateless"
        resourcePredictionsProfile = {
          kind                 = "Automatic"
          predictionPreference = var.prediction_preference
        }
      }
      fabricProfile = {
        kind = "Vmss"
        sku  = { name = var.vm_size }
        images = [{
          wellKnownImageName = "ubuntu-24.04-g2"
          buffer             = "*"
        }]
      }
    }
  }
}
