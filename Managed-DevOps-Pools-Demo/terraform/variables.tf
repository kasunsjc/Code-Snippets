variable "resource_group_name" {
  description = "Base name of the new, dedicated resource group. A random suffix is appended."
  type        = string
}

variable "location" {
  description = "Azure region supporting Managed DevOps Pools and the selected VM SKU."
  type        = string
  default     = "eastus"
}

variable "dev_center_name" {
  description = "Base name of the new dev center. A random suffix is appended."
  type        = string

  validation {
    condition     = length(var.dev_center_name) <= 20
    error_message = "dev_center_name must be 20 characters or fewer so the suffixed name fits the 26-character limit."
  }
}

variable "dev_center_project_name" {
  description = "Name of the new dev center project."
  type        = string
}

variable "pool_name" {
  description = "Base name of the managed pool. A random suffix is appended."
  type        = string

  validation {
    condition     = length(var.pool_name) <= 38
    error_message = "pool_name must be 38 characters or fewer so the suffixed name fits the 44-character limit."
  }
}

variable "azure_devops_organization" {
  description = "Azure DevOps organization name, without the URL."
  type        = string
}

variable "azure_devops_project" {
  description = "Azure DevOps project name to grant access to the pool."
  type        = string
}

variable "vm_size" {
  description = "VM SKU for pool agents."
  type        = string
  default     = "Standard_D2ds_v6"
}

variable "image_name" {
  description = "Well-known Ubuntu 24.04 Gen 2 image. Use the -nvme variant for NVMe-only sizes such as Ddsv6."
  type        = string
  default     = "ubuntu-24.04-g2-nvme"

  validation {
    condition     = contains(["ubuntu-24.04-g2", "ubuntu-24.04-g2-nvme"], var.image_name)
    error_message = "image_name must be ubuntu-24.04-g2 or ubuntu-24.04-g2-nvme."
  }
}

variable "maximum_agents" {
  description = "Maximum number of agents the pool scales out to."
  type        = number
  default     = 3

  validation {
    condition     = var.maximum_agents >= 1 && var.maximum_agents <= 10000 && floor(var.maximum_agents) == var.maximum_agents
    error_message = "maximum_agents must be an integer between 1 and 10000."
  }
}

variable "prediction_preference" {
  description = "Automatic standby agent preference, from cost to performance."
  type        = string
  default     = "Balanced"

  validation {
    condition     = contains(["MostCostEffective", "MoreCostEffective", "Balanced", "MorePerformance", "BestPerformance"], var.prediction_preference)
    error_message = "prediction_preference must be MostCostEffective, MoreCostEffective, Balanced, MorePerformance or BestPerformance."
  }
}
