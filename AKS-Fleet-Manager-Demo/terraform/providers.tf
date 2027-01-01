terraform {
  required_version = ">= 1.6.0"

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
  features {
    resource_group {
      # The AKS monitoring add-on creates a ContainerInsights solution outside Terraform.
      prevent_deletion_if_contains_resources = false
    }
  }
}

provider "azapi" {}
