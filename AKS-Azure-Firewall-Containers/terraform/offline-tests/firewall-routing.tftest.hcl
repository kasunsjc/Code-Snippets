mock_provider "azurerm" {}

run "bootstrap_without_firewall_route" {
  command = plan

  assert {
    condition     = length(azurerm_route.firewall_default) == 0 && length(azurerm_subnet_route_table_association.aks) == 0
    error_message = "Bootstrap must not route the AKS subnet through a firewall that is not ready."
  }
}

run "route_to_firewall_ipv4" {
  command = plan

  variables {
    enable_firewall_route = true
    firewall_private_ip   = "10.225.0.4"
  }

  assert {
    condition     = length(azurerm_subnet_route_table_association.aks) == 1 && azurerm_route.firewall_default[0].next_hop_in_ip_address == var.firewall_private_ip
    error_message = "Enabling routing must associate the route table and send egress to the firewall's reported IP."
  }
}

run "reject_missing_firewall_ip" {
  command = plan

  variables {
    enable_firewall_route = true
  }

  expect_failures = [azurerm_route.firewall_default[0]]
}

run "reject_ipv6_firewall_ip" {
  command = plan

  variables {
    enable_firewall_route = true
    firewall_private_ip   = "2001:db8::4"
  }

  expect_failures = [azurerm_route.firewall_default[0]]
}
