terraform {
  required_version = ">= 1.16.0"
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm", version = "~> 5.16"
    }
  }
  backend "azurerm" {
    resource_group_name  = "rg-tfstate"
    storage_account_name = "sttfstate1791293035"
    container_name       = "tfstate-aks"
    key                  = "dev.terraform.tfstate"
    use_azuread_auth     = true
  }
}

provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
}

variable "acr_name" { type = string }
variable "node_count" {
  type    = number
  default = 1
}

data "azurerm_resource_group" "aks" {
  name = "rg-express-aks"
}

resource "azurerm_container_registry" "acr" {
  name                = var.acr_name
  resource_group_name = data.azurerm_resource_group.aks.name
  location            = data.azurerm_resource_group.aks.location
  sku                 = "Basic"
  admin_enabled       = false
}

resource "azurerm_kubernetes_cluster" "aks" {
  name                      = "aks-express-dev"
  resource_group_name       = data.azurerm_resource_group.aks.name
  location                  = data.azurerm_resource_group.aks.location
  dns_prefix                = "express-dev"
  sku_tier                  = "Free"
  kubernetes_version        = "1.36"
  workload_identity_enabled = true

  default_node_pool {
    name                        = "system"
    vm_size                     = "Standard_D2as_v6"
    node_count                  = var.node_count
    os_disk_size_gb             = 64
    temporary_name_for_rotation = "systemtmp"

    upgrade_settings {
      max_surge = "1"
    }
  }

  node_provisioning_profile {
    mode = "Manual"
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
  }
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                            = azurerm_container_registry.acr.id
  role_definition_name             = "AcrPull"
  principal_id                     = azurerm_kubernetes_cluster.aks.kubelet_identity[0].object_id
  skip_service_principal_aad_check = true
}
