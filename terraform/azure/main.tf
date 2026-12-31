# Azure infrastructure for the portfolio platform.
# Cost control first: ONE small AKS node, Basic ACR, budget alert.
# Everything lives in one resource group -> `terraform destroy` (or deleting
# the RG) stops all spend. See docs/RUNBOOK.md before applying.
terraform {
  required_version = ">= 1.6"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.0" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
  # Remote state (recommended once bootstrapped):
  # backend "azurerm" {
  #   resource_group_name  = "rg-tfstate"
  #   storage_account_name = "<unique>"
  #   container_name       = "tfstate"
  #   key                  = "portfolio.tfstate"
  # }
}

provider "azurerm" {
  features {}
}

variable "location" {
  type    = string
  default = "centralindia" # closest low-cost region to Hyderabad; check AKS quota
}
variable "node_vm_size" {
  type    = string
  default = "Standard_B2ms" # 2 vCPU / 8 GiB burstable; raise only if pods OOM
}
variable "budget_alert_email" {
  type        = string
  description = "Email for the monthly budget alert (set in terraform.tfvars, never commit it)"
}
variable "monthly_budget_usd" {
  type    = number
  default = 50
}

resource "random_string" "suffix" {
  length  = 6
  lower   = true
  numeric = true
  special = false
  upper   = false
}

locals {
  name = "pavan-portfolio"
  tags = { project = "devsecops-portfolio", owner = "pavan", env = "demo" }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}

# ---- Network: VNet + dedicated AKS subnet + NSG (deny inbound by default;
# the ingress LoadBalancer opens 80 through Azure's own rules) ----
resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}"
  address_space       = ["10.20.0.0/16"]
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_subnet" "aks" {
  name                 = "snet-aks"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.20.1.0/24"]
}

resource "azurerm_network_security_group" "aks" {
  name                = "nsg-aks"
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_subnet_network_security_group_association" "aks" {
  subnet_id                 = azurerm_subnet.aks.id
  network_security_group_id = azurerm_network_security_group.aks.id
}

# ---- Container registry (private; AKS pulls via managed identity, no admin user) ----
resource "azurerm_container_registry" "this" {
  name                = "acrpavanportfolio${random_string.suffix.result}"
  resource_group_name = azurerm_resource_group.this.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}

# ---- Log Analytics for AKS monitoring (Container Insights) ----
resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

# ---- Key Vault (RBAC mode) for platform secrets; app DB secret itself is
# delivered via Sealed Secrets, Key Vault is the cloud-side store of record ----
data "azurerm_client_config" "current" {}

resource "azurerm_key_vault" "this" {
  name                       = "kv-pavan-pf-${random_string.suffix.result}"
  location                   = var.location
  resource_group_name        = azurerm_resource_group.this.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = false # demo only; enable for real workloads
  tags                       = local.tags
}

# ---- AKS ----
resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${local.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = "aks-pavan-portfolio"
  sku_tier            = "Free" # no SLA; right for a demo, wrong for prod

  default_node_pool {
    name            = "system"
    node_count      = 1
    vm_size         = var.node_vm_size
    vnet_subnet_id  = azurerm_subnet.aks.id
    os_disk_size_gb = 30
    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity { type = "SystemAssigned" }

  network_profile {
    network_plugin    = "azure"
    network_policy    = "azure" # enforces the Helm NetworkPolicies
    service_cidr      = "10.30.0.0/16"
    dns_service_ip    = "10.30.0.10"
    load_balancer_sku = "standard"
  }

  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  azure_policy_enabled = true # Azure Policy add-on (cloud-side guardrails)

  tags = local.tags
}

# Least privilege: kubelet identity may only PULL from this ACR.
resource "azurerm_role_assignment" "acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.this.kubelet_identity[0].object_id
}

# ---- Budget alert: email at 50/80/100% of the monthly cap ----
resource "azurerm_consumption_budget_resource_group" "this" {
  name              = "budget-${local.name}"
  resource_group_id = azurerm_resource_group.this.id
  amount            = var.monthly_budget_usd
  time_grain        = "Monthly"

  time_period {
    start_date = "2027-01-01T00:00:00Z"
    end_date   = "2027-12-31T00:00:00Z"
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    contact_emails = [var.budget_alert_email]
  }
  notification {
    enabled        = true
    threshold      = 80
    operator       = "GreaterThan"
    contact_emails = [var.budget_alert_email]
  }
  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    contact_emails = [var.budget_alert_email]
  }
}

output "resource_group" { value = azurerm_resource_group.this.name }
output "aks_name" { value = azurerm_kubernetes_cluster.this.name }
output "acr_login_server" { value = azurerm_container_registry.this.login_server }
output "get_credentials_cmd" {
  value = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${azurerm_kubernetes_cluster.this.name}"
}
