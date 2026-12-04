output "resource_group_name" {
  description = "Resource group containing the demo resources."
  value       = azurerm_resource_group.this.name
}

output "cluster_name" {
  description = "AKS cluster name."
  value       = azurerm_kubernetes_cluster.this.name
}

output "node_resource_group" {
  description = "Custom node resource group for the AKS cluster."
  value       = azurerm_kubernetes_cluster.this.node_resource_group
}

output "network_data_plane" {
  description = "Network data plane in use (should be cilium)."
  value       = azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane
}

output "get_credentials_command" {
  description = "Command to fetch kubeconfig credentials."
  value       = "az aks get-credentials --resource-group ${azurerm_resource_group.this.name} --name ${azurerm_kubernetes_cluster.this.name}"
}
