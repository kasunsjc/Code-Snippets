output "pool_name" {
  description = "Managed DevOps Pool name to use in Azure Pipelines."
  value       = azapi_resource.pool.name
}

output "resource_group_name" {
  description = "Name of the dedicated resource group containing the demo."
  value       = azurerm_resource_group.demo.name
}

output "resource_group_id" {
  description = "Resource group ID used to verify the deployment subscription before cleanup."
  value       = azurerm_resource_group.demo.id
}

output "azure_devops_organization_url" {
  description = "Azure DevOps organization URL where the agent pool is registered."
  value       = "https://dev.azure.com/${var.azure_devops_organization}"
}

output "azure_devops_project" {
  description = "Azure DevOps project where the test repository and pipeline are created."
  value       = var.azure_devops_project
}
