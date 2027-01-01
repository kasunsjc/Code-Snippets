output "resource_group_name" {
  description = "Resource group containing the Fleet Manager and clusters."
  value       = azurerm_resource_group.this.name
}

output "fleet_name" {
  description = "Fleet Manager name."
  value       = azapi_resource.fleet.name
}

output "cluster_names" {
  description = "Space-separated names of all six AKS clusters."
  value       = join(" ", [for c in azurerm_kubernetes_cluster.this : c.name])
}

output "standalone_cluster_name" {
  description = "Cluster deployed outside the fleet for the connect-cluster.sh demo."
  value       = azurerm_kubernetes_cluster.this["dev-2"].name
}

output "update_strategy_name" {
  description = "Reusable staged update strategy name."
  value       = azapi_resource.update_strategy.name
}

output "target_kubernetes_version" {
  description = "Default Kubernetes version for full-upgrade runs."
  value       = var.target_kubernetes_version
}

output "log_analytics_workspace_id" {
  description = "Log Analytics workspace used by Container Insights."
  value       = azurerm_log_analytics_workspace.this.id
}
