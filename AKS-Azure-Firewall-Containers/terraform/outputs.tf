output "location" {
  description = "Azure region used by the demo."
  value       = var.location
}

output "hub_resource_group_name" {
  description = "Resource group containing the hub network and firewall."
  value       = azurerm_resource_group.hub.name
}

output "spoke_resource_group_name" {
  description = "Resource group containing the spoke network and AKS cluster."
  value       = azurerm_resource_group.spoke.name
}

output "cluster_name" {
  description = "Name of the AKS cluster."
  value       = azurerm_kubernetes_cluster.this.name
}

output "firewall_id" {
  description = "Azure resource ID of the existing hub firewall, referenced by the SecurityPolicyAttachment."
  value       = azurerm_firewall.hub.id
}

output "firewall_private_ip" {
  description = "Private IP of the hub firewall used as the spoke's default route next hop."
  value       = azurerm_firewall.hub.ip_configuration[0].private_ip_address
}

output "firewall_base_policy_id" {
  description = "Platform-owned base policy that the controller's child policy inherits from."
  value       = azurerm_firewall_policy.base.id
}

output "log_analytics_workspace_id" {
  description = "Workspace receiving Azure Firewall rule logs."
  value       = azurerm_log_analytics_workspace.hub.id
}

output "aks_subnet_id" {
  description = "Azure resource ID of the AKS workload subnet protected by the firewall."
  value       = azurerm_subnet.aks.id
}

output "controller_identity_client_id" {
  description = "Client ID passed to the Azure Firewall Controller Helm chart."
  value       = azurerm_user_assigned_identity.controller.client_id
}
