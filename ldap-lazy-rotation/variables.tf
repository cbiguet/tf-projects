# --- Vault Deployment Configuration ---
variable "vault_image" { 
  description = "The docker image to use for the Vault server."
  type        = string
  default     = "hashicorp/vault-enterprise:1.21.1-ent"
}

variable "vault_license_path" {
  description = "The path to the Vault Enterprise license."
  type        = string
}

# --- Vault Configuration ---
variable "vault_address" {
  description = "The URL of your Vault server"
  type        = string
  default     = "http://127.0.0.1:8200"
}

variable "vault_token" {
  description = "Token to authenticate Terraform to Vault"
  type        = string
  default = "root"
}

# --- LDAP Configuration ---
variable "ldap_organisation" {
  description = "The LDAP organisation name"
  type        = string
  default     = "example"
}

variable "ldap_admin_password" {
  description = "Password for the LDAP admin user"
  type        = string
  default     = "ldap_admin_password"
  sensitive   = true
}