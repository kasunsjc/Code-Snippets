terraform {
  required_version = ">= 1.7.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.0"
    }
  }
}

provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
}

provider "azapi" {}

resource "azurerm_resource_group" "demo" {
  name     = var.resource_group_name
  location = var.location
}

resource "azurerm_dev_center" "demo" {
  name                = var.dev_center_name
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
  name      = var.pool_name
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

output "pool_name" {
  value = azapi_resource.pool.name
}

output "resource_group_name" {
  value = azurerm_resource_group.demo.name
}

output "resource_group_id" {
  value = azurerm_resource_group.demo.id
}
