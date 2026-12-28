variable "project" {
  description = "Short project name used in resource names."
  type        = string
  default     = "istio-mesh"
}

variable "environment" {
  description = "Environment short name (e.g. dev, demo, prod)."
  type        = string
  default     = "demo"
}

variable "location" {
  description = "Azure region. Check `az aks mesh get-revisions --location <region>` for Istio add-on availability."
  type        = string
  default     = "northeurope"
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version. Must be >= 1.23 for the Istio add-on; use a recent GA minor version."
  type        = string
  default     = "1.34"
}

variable "node_count" {
  description = "Default (system) node pool node count."
  type        = number
  default     = 3
}

variable "node_vm_size" {
  description = "VM size for the default node pool."
  type        = string
  default     = "Standard_D4ds_v5"
}

# --- Istio service mesh add-on -------------------------------------------------

variable "istio_revisions" {
  description = <<-EOT
    Istio control plane revision(s) to install (e.g. ["asm-1-24"]).
    When empty, deploy.sh uses the installed revision from existing Terraform
    state, or discovers the supported default for a new deployment, and saves
    it to terraform.tfvars before applying. Direct Terraform runs must configure
    a nonempty revision list in terraform.tfvars.
    Keep the selected revision configured after initial deployment; set it
    explicitly to change revisions.
    Set 2 revisions only while performing a canary minor-version upgrade.
  EOT
  type        = list(string)
  default     = []
}

variable "internal_ingress_gateway_enabled" {
  description = "Enable the AKS-managed internal Istio ingress gateway (ClusterIP/internal LB)."
  type        = bool
  default     = false
}

variable "external_ingress_gateway_enabled" {
  description = "Enable the AKS-managed external Istio ingress gateway (public Azure Load Balancer). The ingress, traffic-management, authorization and observability lessons send traffic through it; the internal gateway alone is not used by the demo manifests."
  type        = bool
  default     = true
}

# --- Observability --------------------------------------------------------------

variable "enable_monitoring" {
  description = "Provision Log Analytics + Azure Monitor managed Prometheus + Azure Managed Grafana, the officially verified observability path for the Istio add-on."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Extra tags applied to all resources."
  type        = map(string)
  default     = {}
}
