# ----------------------------------------------------------------------------------
# 1. Variable and Local Definitions
# ----------------------------------------------------------------------------------

# Define local variables
locals {
  svc_lazy_dn           = "cn=svc-lazy,ou=users,dc=${var.ldap_organisation},dc=com"
  initial_svc_password  = "initial_svc_password"
}

# ----------------------------------------------------------------------------------
# 2. Container Setup (Vault and OpenLDAP)
# ----------------------------------------------------------------------------------

resource "docker_network" "vault_net" {
  name = "vault-ldap-network"
}

# OpenLDAP Server
resource "docker_container" "ldap_server" {
  name     = "openldap-server"
  image    = "osixia/openldap:1.5.0"
  hostname = "openldap"
  
  networks_advanced {
    name = docker_network.vault_net.name
    # Define an alias so Vault can reach it by name
    aliases = ["openldap"] 
  }

  ports {
    internal = 389
    external = 389
  }
  
  env = [
    "LDAP_ORGANISATION=${var.ldap_organisation}",
    "LDAP_DOMAIN=${var.ldap_organisation}.com",
    "LDAP_ADMIN_PASSWORD=${var.ldap_admin_password}",
    "LDAP_BASE_DN=dc=${var.ldap_organisation},dc=com",
    "LDAP_TLS=false",
    "LDAP_PORT=389" 
  ]
  # Wait for LDAP to start
  provisioner "local-exec" {
    command = "sleep 15"
  }
}

resource "docker_container" "vault_server" {
  name     = "vault-server-for-ldap"
  image    = var.vault_image
  
  networks_advanced {
    name = docker_network.vault_net.name
  }

  ports {
    internal = 8200
    external = 8200
  }

  command = ["server", "-dev", "-dev-root-token-id=${var.vault_token}"]
  env = [
    "VAULT_ADDR=http://0.0.0.0:8200",
    "VAULT_LICENSE_PATH=/vault/license/vault.hclic" # This points to where the license file will be mounted
  ]
  rm = true

  # Mount the license file into the container.
  mounts {
    type   = "bind"
    source = var.vault_license_path
    target = "/vault/license/vault.hclic"
  }

  # The provisioner ensures the container is indeed up and responsive on port 8200
  provisioner "local-exec" {
    command = <<EOT
      until curl -sS http://localhost:8200/v1/sys/health; do
        echo "Waiting for Vault to be ready..."
        sleep 2
      done
      echo "Vault is ready!"
    EOT
    interpreter = ["bash", "-c"]
  }
}

# ----------------------------------------------------------------------------------
# 3. LDAP Initial Provisioning (Create Service Account)
# ----------------------------------------------------------------------------------
resource "null_resource" "ldap_provisioning" {
  triggers = {
    container_id = docker_container.ldap_server.id
  }

  provisioner "local-exec" {
    environment = {
      LDIF_CONTENT = <<-EOT
            # Add admin user (required for ldap image v1.5.0+)
            dn: cn=admin,dc=${var.ldap_organisation},dc=com
            objectClass: simpleSecurityObject
            objectClass: organizationalRole
            cn: admin
            userPassword: ${var.ldap_admin_password}
            description: LDAP Administrator

            # Create users OU
            dn: ou=users,dc=${var.ldap_organisation},dc=com
            changetype: add
            objectClass: organizationalUnit
            ou: users

            # Create service account
            dn: ${local.svc_lazy_dn}
            changetype: add
            objectClass: inetOrgPerson
            objectClass: organizationalPerson
            cn: svc-lazy
            sn: LazyService
            givenName: Service
            uid: svc-lazy
            mail: svc-lazy@${var.ldap_organisation}.com
            userPassword: ${local.initial_svc_password}
            EOT
    }
    command = <<-EOT
      echo "$LDIF_CONTENT" | docker exec -i ${docker_container.ldap_server.name} \
        ldapadd -x -H ldap://127.0.0.1:389 \
        -D "cn=admin,dc=${var.ldap_organisation},dc=com" -w "${var.ldap_admin_password}"
    EOT
  }

  # Dependencies only need to ensure the LDAP server is up.
  depends_on = [docker_container.ldap_server]
}

# ----------------------------------------------------------------------------------
# 4. Vault Configuration (Secrets Engine and Dynamic Role)
# ----------------------------------------------------------------------------------

# Configure the LDAP connection details
resource "vault_ldap_secret_backend" "ldap_backend" {
  path = "ldap"
  
  url      = "ldap://openldap:389"
  binddn   = "cn=admin,dc=${var.ldap_organisation},dc=com"
  bindpass = var.ldap_admin_password
  
  userdn   = "ou=users,dc=${var.ldap_organisation},dc=com"
  schema   = "openldap"

  rotation_period = 3600

  depends_on = [docker_container.vault_server]
}

# Create the Dynamic Role with Custom LDIF for Lazy Rotation
resource "vault_ldap_secret_backend_dynamic_role" "lazy_role" {
  mount = vault_ldap_secret_backend.ldap_backend.path
  role_name = "lazy-svc-account"

  # Target the existing user
  username_template = "svc-lazy" 
  
  # CORE LOGIC: creation_ldif uses modify to rotate the password of the existing user
  creation_ldif = <<-EOT
    dn: ${local.svc_lazy_dn}
    changetype: modify
    replace: userPassword
    userPassword: {{.Password}}
    -
    EOT

  # CORE LOGIC: no-op deletion_ldif to prevent scheduled cleanup
  deletion_ldif =  <<-EOT
    dn: ${local.svc_lazy_dn}
    changetype: modify
    replace: sn
    sn: LazyService  # <-- Replaces the 'sn' attribute with its current value
    -
    EOT

  default_ttl = 3600
  max_ttl     = 86400

  depends_on = [vault_ldap_secret_backend.ldap_backend]
}

# ----------------------------------------------------------------------------------
# 5. Output for Testing
# ----------------------------------------------------------------------------------
output "vault_read_command_local" {
  value = "export VAULT_ADDR=http://127.0.0.1:8200 && export VAULT_TOKEN=${var.vault_token} && vault read ldap/creds/${vault_ldap_secret_backend_dynamic_role.lazy_role.role_name}"
  description = "Use this command from your host machine (assuming Vault CLI is installed) to trigger the lazy rotation."
}
