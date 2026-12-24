variable "resource_group_name" {
  description = "Name of the new, dedicated resource group."
  type        = string
}

variable "location" {
  description = "Azure region supporting Managed DevOps Pools and the selected VM SKU."
  type        = string
  default     = "eastus"
}

variable "dev_center_name" {
  description = "Name of the new dev center."
  type        = string
}

variable "dev_center_project_name" {
  description = "Name of the new dev center project."
  type        = string
}

variable "pool_name" {
  description = "Managed pool name, unique within the Azure DevOps organization."
  type        = string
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
  default     = "Standard_D2ads_v5"
}

variable "maximum_agents" {
  description = "Maximum number of agents running concurrently."
  type        = number
  default     = 1

  validation {
    condition     = var.maximum_agents >= 1 && var.maximum_agents <= 10000 && floor(var.maximum_agents) == var.maximum_agents
    error_message = "maximum_agents must be an integer between 1 and 10000."
  }
}
