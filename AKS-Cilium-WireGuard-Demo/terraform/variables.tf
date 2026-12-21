variable "resource_group_name" {
  description = "Name of the resource group for this disposable demo."
  type        = string
  default     = "rg-aks-wireguard-demo"
}

variable "location" {
  description = "Azure region for the AKS cluster."
  type        = string
  default     = "northeurope"
}

variable "cluster_name" {
  description = "Name of the AKS cluster."
  type        = string
  default     = "aks-wireguard-demo"
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version. Leave null to use the region's recommended version."
  type        = string
  default     = null
}

variable "node_vm_size" {
  description = "Linux VM size for each of the two system nodes."
  type        = string
  default     = "Standard_D4s_v3"
}

variable "pod_cidr" {
  description = "Non-overlapping CIDR used for Azure CNI Overlay pod addresses."
  type        = string
  default     = "192.168.0.0/16"
}

variable "tags" {
  description = "Tags applied to the resource group and cluster."
  type        = map(string)
  default = {
    project     = "aks-cilium-wireguard-demo"
    environment = "demo"
  }
}
