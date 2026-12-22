output "resource_group_name" {
  description = "Resource group containing the demo cluster."
  value       = azurerm_resource_group.this.name
}

output "cluster_name" {
  description = "AKS cluster name."
  value       = azurerm_kubernetes_cluster.this.name
}

output "kubernetes_version" {
  description = "Kubernetes version selected by AKS."
  value       = azurerm_kubernetes_cluster.this.kubernetes_version
}

output "node_resource_group_name" {
  description = "Explicit AKS-managed resource group containing node resources."
  value       = azurerm_kubernetes_cluster.this.node_resource_group
}

output "network_data_plane" {
  description = "AKS network data plane (Cilium)."
  value       = azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane
}
