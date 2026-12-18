variable "resource_group_name" {
  description = "Resource group for the dedicated demo network, cluster, and firewall resources."
  type        = string
  default     = "rg-afc-demo"
}

variable "location" {
  description = "Azure region enabled for the Azure Firewall for Containers preview."
  type        = string
  default     = "westcentralus"
}

variable "cluster_name" {
  description = "Name of the AKS cluster."
  type        = string
  default     = "aks-afc-demo"
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version. Leave null to use the recommended version."
  type        = string
  default     = null
}

variable "node_vm_size" {
  description = "VM size for the AKS system node pool."
  type        = string
  default     = "Standard_D2s_v5"
}

variable "node_count" {
  description = "Initial and minimum AKS system node count."
  type        = number
  default     = 2
}

variable "node_max_count" {
  description = "Maximum AKS system node count."
  type        = number
  default     = 3
}

variable "vnet_name" {
  description = "Name of the dedicated virtual network."
  type        = string
  default     = "afc-vnet"
}

variable "vnet_cidr" {
  description = "Address space for the dedicated virtual network."
  type        = string
  default     = "10.224.0.0/12"
}

variable "aks_subnet_cidr" {
  description = "Address range for the Azure CNI AKS subnet."
  type        = string
  default     = "10.224.0.0/16"
}

variable "firewall_subnet_cidr" {
  description = "Address range for the AzureFirewallSubnet; must be at least /26."
  type        = string
  default     = "10.225.0.0/26"
}

variable "firewall_management_subnet_cidr" {
  description = "Address range for AzureFirewallManagementSubnet; must be at least /26."
  type        = string
  default     = "10.225.1.0/26"
}

variable "service_cidr" {
  description = "Service address range for AKS; must not overlap the virtual network."
  type        = string
  default     = "172.16.0.0/16"
}

variable "dns_service_ip" {
  description = "DNS service IP inside the AKS service CIDR."
  type        = string
  default     = "172.16.0.10"
}

variable "enable_firewall_route" {
  description = "Associate the AKS subnet with the firewall route table after the firewall is ready."
  type        = bool
  default     = false
}

variable "firewall_private_ip" {
  description = "Private IP reported by the controller-managed Azure Firewall; required when routing is enabled."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_firewall_route || (can(cidrhost("${var.firewall_private_ip}/32", 0)) && !strcontains(var.firewall_private_ip, ":"))
    error_message = "Set firewall_private_ip to the private IPv4 address reported by the deployed AzureFirewall resource before enabling the firewall route."
  }
}

variable "tags" {
  description = "Tags applied to demo resources."
  type        = map(string)
  default = {
    project     = "azure-firewall-containers"
    environment = "demo"
  }
}
