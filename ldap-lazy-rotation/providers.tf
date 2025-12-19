terraform {
  required_providers {
    docker = {
      source = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.6"
    }
  }
}

# Configure the Docker Provider
provider "docker" {}

# Configure the Vault Provider
provider "vault" {
  address = var.vault_address
  token   = var.vault_token
}

