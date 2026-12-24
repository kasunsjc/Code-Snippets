mock_provider "azurerm" {}
mock_provider "azapi" {}

variables {
  resource_group_name       = "rg-mdp-test"
  dev_center_name           = "dc-mdp-test"
  dev_center_project_name   = "project-mdp-test"
  pool_name                 = "mdp-test"
  azure_devops_organization = "example"
  azure_devops_project      = "Example Project"
}

run "pool_configuration" {
  command = plan

  assert {
    condition = (
      azapi_resource.pool.body.properties.maximumConcurrency == 10 &&
      azapi_resource.pool.body.properties.organizationProfile.organizations[0].parallelism == 10 &&
      azapi_resource.pool.body.properties.organizationProfile.organizations[0].projects == ["Example Project"] &&
      azapi_resource.pool.body.properties.agentProfile.kind == "Stateless" &&
      azapi_resource.pool.body.properties.agentProfile.resourcePredictionsProfile.kind == "Automatic" &&
      azapi_resource.pool.body.properties.agentProfile.resourcePredictionsProfile.predictionPreference == "MostCostEffective" &&
      length(azapi_resource.pool.body.properties.fabricProfile.images) == 1 &&
      azapi_resource.pool.body.properties.fabricProfile.images[0].wellKnownImageName == "ubuntu-24.04-g2"
    )
    error_message = "The pool must use the requested project, up to 10 stateless agents, automatic MostCostEffective standby, and only the prebuilt Ubuntu 24.04 Gen 2 image."
  }
}

run "reject_invalid_capacity" {
  command = plan

  variables {
    maximum_agents = 0
  }

  expect_failures = [var.maximum_agents]
}

run "reject_invalid_prediction_preference" {
  command = plan

  variables {
    prediction_preference = "Fastest"
  }

  expect_failures = [var.prediction_preference]
}
