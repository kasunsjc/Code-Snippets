variable "location" {
  description = "Azure region for the resource group, Fleet Manager, and Log Analytics workspace."
  type        = string
  default     = "northeurope"
}

variable "cluster_locations" {
  description = "Regions for the two cluster sites. Site 1 hosts *-1 clusters and site 2 hosts *-2 clusters."
  type = object({
    site1 = string
    site2 = string
  })
  default = {
    site1 = "swedencentral"
    site2 = "northeurope"
  }
}

variable "environment_name" {
  description = "Suffix used in resource names."
  type        = string
  default     = "demo"
}

variable "resource_group_name" {
  description = "Resource group for the Fleet Manager and member clusters."
  type        = string
  default     = "rg-aks-fleet-demo"
}

variable "kubernetes_version" {
  description = "Older Kubernetes version deployed to every cluster so the update run has something to upgrade."
  type        = string
  default     = "1.35"
}

variable "target_kubernetes_version" {
  description = "Kubernetes version used by update-run.sh full upgrades by default."
  type        = string
  default     = "1.36"
}

variable "node_vm_size" {
  description = "VM size for the system node pool of each cluster."
  type        = string
  default     = "Standard_D2s_v3"
}
