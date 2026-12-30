terraform {
  required_version = ">= 1.16.0"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.16" }
    azapi   = { source = "azure/azapi", version = "~> 2.14" }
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

variable "deploy_principal_id" {
  type        = string
  description = "Object ID of the github-deploy-aks service principal"
}

data "azurerm_resource_group" "aks" {
  name = "rg-express-aks"
}

data "azurerm_client_config" "current" {}

resource "azurerm_container_registry" "acr" {
  #checkov:skip=CKV_AZURE_163:Image scanning needs Defender for Containers, a paid plan; not worth it for a lab
  #checkov:skip=CKV_AZURE_164:Signed/trusted images need the Premium SKU; Basic is enough for a lab
  #checkov:skip=CKV_AZURE_165:Geo-replication needs Premium; the app runs in one region
  #checkov:skip=CKV_AZURE_166:Image quarantine needs Premium
  #checkov:skip=CKV_AZURE_167:Retention policy for untagged manifests needs Premium
  #checkov:skip=CKV_AZURE_233:Zone redundancy needs Premium
  #checkov:skip=CKV_AZURE_237:Dedicated data endpoints need Premium
  #checkov:skip=CKV_AZURE_139:Disabling public access needs Premium and private endpoints; GitHub-hosted runners must push over the internet
  name                = var.acr_name
  resource_group_name = data.azurerm_resource_group.aks.name
  location            = data.azurerm_resource_group.aks.location
  sku                 = "Basic"
  admin_enabled       = false
}

resource "azurerm_kubernetes_cluster" "aks" {
  #checkov:skip=CKV_AZURE_170:Paid SKU adds an uptime SLA (about $73/month); not needed for a lab
  #checkov:skip=CKV_AZURE_4:Log Analytics is billed per GB ingested; not worth it for a lab
  #checkov:skip=CKV_AZURE_232:A separate system pool would need a second node and double the VM cost
  #checkov:skip=CKV_AZURE_115:A private API server is unreachable from GitHub-hosted runners; would need a self-hosted runner in the VNet
  #checkov:skip=CKV_AZURE_6:GitHub-hosted runners use many changing IPs, so there is no stable range to allow
  #checkov:skip=CKV_AZURE_226:Standard_D2as_v6 has no local disk for an ephemeral OS disk
  #checkov:skip=CKV_AZURE_227:Encryption at host needs a subscription feature registration; disks are already encrypted at rest with platform keys
  #checkov:skip=CKV_AZURE_117:Customer-managed keys need a Key Vault; platform-managed keys are enough here
  #checkov:skip=CKV_AZURE_116:Azure Policy add-on pods take memory on a single small node; candidate for later
  #checkov:skip=CKV_AZURE_172:The Secrets Store CSI add-on is not used
  name                      = "aks-express-dev"
  resource_group_name       = data.azurerm_resource_group.aks.name
  location                  = data.azurerm_resource_group.aks.location
  dns_prefix                = "express-dev"
  sku_tier                  = "Free"
  kubernetes_version        = "1.36"
  workload_identity_enabled = true
  local_account_disabled    = true

  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
    tenant_id          = data.azurerm_client_config.current.tenant_id
  }
  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  default_node_pool {
    name                        = "system"
    vm_size                     = "Standard_D2as_v6"
    node_count                  = var.node_count
    os_disk_size_gb             = 64
    temporary_name_for_rotation = "systemtmp"
    max_pods                    = 110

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
    network_data_plane  = "cilium"
    network_policy      = "cilium"
  }
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                            = azurerm_container_registry.acr.id
  role_definition_name             = "AcrPull"
  principal_id                     = azurerm_kubernetes_cluster.aks.kubelet_identity[0].object_id
  skip_service_principal_aad_check = true
}

resource "azapi_resource" "ns_express_app" {
  type      = "Microsoft.ContainerService/managedClusters/managedNamespaces@2026-05-01"
  name      = "express-app"
  parent_id = azurerm_kubernetes_cluster.aks.id
  location  = data.azurerm_resource_group.aks.location

  body = {
    properties = {
      labels = { "app.kubernetes.io/name" = "express-app" }
      defaultResourceQuota = {
        cpuRequest    = "500m"
        cpuLimit      = "2000m"
        memoryRequest = "512Mi"
        memoryLimit   = "1Gi"
      }
      defaultNetworkPolicy = {
        ingress = "AllowAll"
        egress  = "AllowAll"
      }
      adoptionPolicy = "Never"
      deletePolicy   = "Delete"
    }
  }
}

resource "azurerm_role_assignment" "deploy_writer" {
  scope                = "${azurerm_kubernetes_cluster.aks.id}/namespaces/express-app"
  role_definition_name = "Azure Kubernetes Service RBAC Writer"
  principal_id         = var.deploy_principal_id
  principal_type       = "ServicePrincipal"
  depends_on           = [azapi_resource.ns_express_app]
}

