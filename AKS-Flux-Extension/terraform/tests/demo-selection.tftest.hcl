mock_provider "azurerm" {}

variables {
  git_repository_url = "https://github.com/example/flux-demos.git"
}

run "setup_only" {
  command = plan
  variables {
    enabled_demos      = []
    git_repository_url = ""
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 0 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 0 && length(azurerm_kubernetes_flux_configuration.image_automation) == 0
    error_message = "Setup must provision no Flux configurations and require no Git repository."
  }
  assert {
    condition     = azurerm_kubernetes_cluster_extension.flux.configuration_settings["image-automation-controller.enabled"] == "false" && azurerm_kubernetes_cluster_extension.flux.configuration_settings["image-reflector-controller.enabled"] == "false"
    error_message = "Setup must not enable optional image controllers."
  }
}

run "kustomize_only" {
  command = plan
  variables {
    enabled_demos = ["kustomize"]
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 1 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 0
    error_message = "Kustomize must provision only cluster-config."
  }
}

run "helm_only" {
  command = plan
  variables {
    enabled_demos = ["helm"]
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 0 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 1
    error_message = "Helm must provision only helm-demo-config."
  }
}

run "both_demos" {
  command = plan
  variables {
    enabled_demos = ["helm", "kustomize"]
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 1 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 1
    error_message = "Both demos must have independent Flux configurations."
  }
}

run "image_automation_only" {
  command = plan
  variables {
    enabled_demos         = ["image-automation"]
    git_repository_url    = "https://github.com/example/custom-demos.git"
    git_branch            = "published"
    gitops_image_path     = "./lessons/images"
    image_push_branch     = "feature/custom-images"
    image_git_secret_name = "custom-git-auth"
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 0 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 0 && length(azurerm_kubernetes_flux_configuration.image_automation) == 1
    error_message = "The image lesson must create only its own configuration."
  }
  assert {
    condition     = azurerm_kubernetes_cluster_extension.flux.configuration_settings["image-automation-controller.enabled"] == "true" && azurerm_kubernetes_cluster_extension.flux.configuration_settings["image-reflector-controller.enabled"] == "true"
    error_message = "Image automation requires both managed controllers."
  }
  assert {
    condition = one(azurerm_kubernetes_flux_configuration.image_automation[0].kustomizations).post_build[0].substitute == tomap({
      IMAGE_GIT_URL         = "https://github.com/example/custom-demos.git"
      IMAGE_CHECKOUT_BRANCH = "published"
      IMAGE_PUSH_BRANCH     = "feature/custom-images"
      IMAGE_UPDATE_PATH     = "./lessons/images"
      IMAGE_GIT_SECRET      = "custom-git-auth"
    })
    error_message = "Image manifests must inherit the configured Git source, branches, path and Secret name."
  }
}

run "all_demos" {
  command = plan
  variables {
    enabled_demos = ["kustomize", "helm", "image-automation"]
  }
  assert {
    condition     = length(azurerm_kubernetes_flux_configuration.this) == 1 && length(azurerm_kubernetes_flux_configuration.kubeplay) == 1 && length(azurerm_kubernetes_flux_configuration.image_automation) == 1
    error_message = "All lessons must have independent configurations using the shared infrastructure."
  }
}

run "image_missing_repository" {
  command = plan
  variables {
    enabled_demos      = ["image-automation"]
    git_repository_url = ""
  }
  expect_failures = [azurerm_kubernetes_flux_configuration.image_automation[0]]
}

run "image_same_branch" {
  command = plan
  variables {
    enabled_demos = ["image-automation"]
    git_branch    = "feature/flux-image-updates"
  }
  expect_failures = [azurerm_kubernetes_flux_configuration.image_automation[0]]
}

run "image_root_path" {
  command = plan
  variables {
    gitops_image_path = "./"
  }
  expect_failures = [var.gitops_image_path]
}

run "image_traversal_path" {
  command = plan
  variables {
    gitops_image_path = "./lessons/../helm"
  }
  expect_failures = [var.gitops_image_path]
}
run "invalid_demo" {
  command = plan
  variables {
    enabled_demos = ["unknown"]
  }
  expect_failures = [var.enabled_demos]
}

run "missing_repository" {
  command = plan
  variables {
    enabled_demos      = ["helm"]
    git_repository_url = ""
  }
  expect_failures = [azurerm_kubernetes_flux_configuration.kubeplay[0]]
}

run "missing_helm_path" {
  command = plan
  variables {
    enabled_demos    = ["helm"]
    gitops_helm_path = null
  }
  expect_failures = [azurerm_kubernetes_flux_configuration.kubeplay[0]]
}
