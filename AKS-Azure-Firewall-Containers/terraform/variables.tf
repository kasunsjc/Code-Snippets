variable "location" {
  description = "Azure region enabled for the Azure Firewall for Containers preview."
  type        = string
  default     = "uksouth"
}

variable "hub_resource_group_name" {
  description = "Resource group for the hub network, Azure Firewall, and firewall policy."
  type        = string
  default     = "rg-afc-hub"
}

variable "spoke_resource_group_name" {
  description = "Resource group for the spoke network, AKS cluster, and identities."
  type        = string
  default     = "rg-afc-spoke"
}

variable "hub_vnet_name" {
  description = "Name of the hub virtual network."
  type        = string
  default     = "vnet-afc-hub"
}

variable "hub_vnet_cidr" {
  description = "Address space for the hub virtual network."
  type        = string
  default     = "10.0.0.0/16"
}

variable "firewall_subnet_cidr" {
  description = "Address range for AzureFirewallSubnet in the hub; must be at least /26."
  type        = string
  default     = "10.0.1.0/26"
}

variable "firewall_name" {
  description = "Name of the hub Azure Firewall."
  type        = string
  default     = "afw-afc-hub"
}

variable "firewall_sku_tier" {
  description = "Hub firewall and policy tier. Standard supports label-based rules; Premium adds IDPS, TLS inspection, and URL filtering."
  type        = string
  default     = "Standard"

  validation {
    condition     = contains(["Standard", "Premium"], var.firewall_sku_tier)
    error_message = "firewall_sku_tier must be Standard or Premium."
  }
}

variable "spoke_vnet_name" {
  description = "Name of the spoke virtual network."
  type        = string
  default     = "vnet-afc-spoke"
}

variable "spoke_vnet_cidr" {
  description = "Address space for the spoke virtual network; must not overlap the hub."
  type        = string
  default     = "10.224.0.0/12"
}

variable "aks_subnet_cidr" {
  description = "Address range for the flat Azure CNI AKS subnet (nodes and pods)."
  type        = string
  default     = "10.224.0.0/16"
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
  description = "VM size for the AKS system node pool; choose a supported SKU with at least 4 vCPUs and 4 GB of memory."
  type        = string
  default     = "Standard_D4s_v5"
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

variable "service_cidr" {
  description = "Service address range for AKS; must not overlap the hub or spoke networks."
  type        = string
  default     = "172.16.0.0/16"
}

variable "dns_service_ip" {
  description = "DNS service IP inside the AKS service CIDR."
  type        = string
  default     = "172.16.0.10"
}

variable "tags" {
  description = "Tags applied to demo resources."
  type        = map(string)
  default = {
    project     = "azure-firewall-containers"
    environment = "demo"
  }
}
