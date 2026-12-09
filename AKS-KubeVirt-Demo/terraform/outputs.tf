output "resource_group_name" {
  value = azurerm_resource_group.lab.name
}

output "cluster_name" {
  value = azurerm_kubernetes_cluster.lab.name
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}
