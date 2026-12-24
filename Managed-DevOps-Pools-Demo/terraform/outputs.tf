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
