output "resource_group_name" {
  description = "Resource group containing the demo infrastructure."
  value       = azurerm_resource_group.this.name
}

output "cluster_name" {
  description = "Name of the provisioned AKS cluster."
  value       = azurerm_kubernetes_cluster.this.name
}

output "location" {
  description = "Azure region used by the demo."
  value       = azurerm_resource_group.this.location
}

output "vnet_name" {
  description = "Dedicated virtual network name."
  value       = azurerm_virtual_network.this.name
}

output "aks_subnet_name" {
  description = "Custom Azure CNI subnet name."
  value       = azurerm_subnet.aks.name
}

output "aks_subnet_id" {
  description = "Azure resource ID of the AKS subnet."
  value       = azurerm_subnet.aks.id
}

output "firewall_subnet_id" {
  description = "Azure resource ID of AzureFirewallSubnet."
  value       = azurerm_subnet.firewall.id
}

output "firewall_management_subnet_id" {
  description = "Azure resource ID of AzureFirewallManagementSubnet."
  value       = azurerm_subnet.firewall_management.id
}

output "firewall_public_ip_id" {
  description = "Azure resource ID of the firewall data-plane public IP."
  value       = azurerm_public_ip.firewall.id
}

output "firewall_management_public_ip_id" {
  description = "Azure resource ID of the firewall management public IP."
  value       = azurerm_public_ip.firewall_management.id
}

output "controller_identity_client_id" {
  description = "Client ID passed to the Azure Firewall Controller Helm chart."
  value       = azurerm_user_assigned_identity.controller.client_id
}

output "firewall_private_ip" {
  description = "Private IPv4 passed to the AKS route after firewall creation."
  value       = var.firewall_private_ip
}

output "firewall_route_enabled" {
  description = "Whether the AKS subnet is associated with the firewall route table."
  value       = var.enable_firewall_route
}
