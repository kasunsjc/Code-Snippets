# Reconcile image automation independently on the same cluster and managed extension.
resource "azurerm_kubernetes_flux_configuration" "image_automation" {
  count                             = contains(var.enabled_demos, "image-automation") ? 1 : 0
  name                              = "image-demo-config"
  cluster_id                        = azurerm_kubernetes_cluster.this.id
  namespace                         = "image-demo-config"
  scope                             = "cluster"
  continuous_reconciliation_enabled = true

  git_repository {
    url                      = var.git_repository_url
    reference_type           = "branch"
    reference_value          = var.git_branch
    sync_interval_in_seconds = 60
    timeout_in_seconds       = 120
  }

  kustomizations {
    name                       = "images"
    path                       = var.gitops_image_path
    garbage_collection_enabled = true
    sync_interval_in_seconds   = 60
    retry_interval_in_seconds  = 30
    timeout_in_seconds         = 600

    post_build {
      substitute = {
        IMAGE_GIT_URL         = var.git_repository_url
        IMAGE_CHECKOUT_BRANCH = var.git_branch
        IMAGE_PUSH_BRANCH     = var.image_push_branch
        IMAGE_UPDATE_PATH     = var.gitops_image_path
        IMAGE_GIT_SECRET      = var.image_git_secret_name
      }
    }
  }

  depends_on = [azurerm_kubernetes_cluster_extension.flux]

  lifecycle {
    precondition {
      condition     = var.git_repository_url != "" && var.image_push_branch != var.git_branch
      error_message = "Image automation requires git_repository_url and a bot push branch different from the reconciled git_branch."
    }
  }
}
