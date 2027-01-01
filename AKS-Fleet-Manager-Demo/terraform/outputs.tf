output "resource_group_name" {
  description = "Resource group containing the upgrade lab."
  value       = azurerm_resource_group.this.name
}

output "fleet_name" {
  description = "Fleet Manager name."
  value       = azurerm_kubernetes_fleet_manager.this.name
}

output "update_strategy_name" {
  description = "Reusable staged update strategy name."
  value       = azapi_resource.update_strategy.name
}

output "target_kubernetes_version" {
  description = "Default Kubernetes version for full-upgrade runs."
  value       = var.target_kubernetes_version
}
