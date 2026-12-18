##################################################################################
# internal-app — an LXC on hollowtree for an internal app behind Teleport
##################################################################################
#
# A blank Debian 13 host whose app is built by a separate LLM over LAN SSH.
# This layer owns the container, the Teleport join and the agent config; the
# LLM owns what runs on it.
#
# THE CONTRACT WITH WHATEVER CONFIGURES IT:
#   * Serve the app on 127.0.0.1:8080. Teleport's app_service proxies that as
#     `internal-app`; binding on the LAN would add a path around Teleport.
#   * Do not edit /etc/teleport.yaml. The next apply here overwrites it.
#
# LAN SSH, `deploy` with key auth and passwordless sudo, is a SECOND way in
# that Teleport does not see or audit. It is there because the configuring
# LLM was asked to use a local address. Remove the user when it is done:
#   ssh root@hollowtree 'pct exec 117 -- userdel -r deploy; pct exec 117 -- rm -f /etc/sudoers.d/deploy'
#
# PRE-FLIGHT:
#   source ~/github/teleport-zsh/lib/tfenv.zsh && tfenv heronwright
#   . ~/github/homelab/proxmox/vault-env.sh
#
# TWO-PHASE for a new host, see modules/proxmox-teleport-host/README.md.
# vmid 117 is in the vzdump job (homelab/proxmox/backups.tf).

terraform {
  backend "s3" {
    bucket                      = "tfstate"
    key                         = "teleport-terraform/data-plane/internal-app-proxmox/terraform.tfstate"
    region                      = "auto"
    profile                     = "r2-tfstate"
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
  }
  required_version = ">= 1.6.0"
  required_providers {
    teleport = { source = "terraform.releases.teleport.dev/gravitational/teleport", version = "~> 18.0" }
    proxmox  = { source = "bpg/proxmox", version = "~> 0.66" }
  }
}

provider "teleport" {}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = var.proxmox_api_token
  insecure  = var.proxmox_insecure
  ssh { agent = true }
}

locals {
  # Public half only. The private key is ~/.ssh/internal-app-llm on the
  # workstation that runs the configuring LLM.
  llm_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFhdMTDSqU7BAf0ZLv143W6YOxGHmVMq3WKuKIHVMv0a internal-app-llm"
}

module "internal_app" {
  source = "../../modules/proxmox-teleport-host"

  name  = "internal-app"
  vm_id = 117
  # DHCP: the router registers `internal-app`, so it resolves as
  # internal-app.localdomain and the name follows the host.
  ip_address = "dhcp"

  proxy_address = var.proxy_address

  # Node AND App, because the config enables both services.
  teleport_roles = ["Node", "App"]

  # prod + platform: the labels homelab-ssh (create_host_user_mode keep) and
  # homelab-apps grant on, the same shape as siem.
  labels = {
    env  = "prod"
    team = "platform"
    role = "app"
  }

  apps = [{
    name = "internal-app"
    uri  = "http://127.0.0.1:8080"
  }]

  # An app host of unknown weight. LXC caps are limits, not reservations.
  cores     = 2
  memory_mb = 2048
  disk_gb   = 16

  provision_script = <<-SH
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    apt-get install -y -qq openssh-server

    id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash deploy
    install -d -m 0700 -o deploy -g deploy /home/deploy/.ssh
    echo '${local.llm_public_key}' > /home/deploy/.ssh/authorized_keys
    chown deploy:deploy /home/deploy/.ssh/authorized_keys
    chmod 0600 /home/deploy/.ssh/authorized_keys

    echo 'deploy ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/deploy
    chmod 0440 /etc/sudoers.d/deploy
    visudo -cf /etc/sudoers.d/deploy

    # Keys only, no root. Teleport SSH does not go through sshd, so this
    # changes nothing for tsh.
    cat > /etc/ssh/sshd_config.d/10-keys-only.conf <<'CONF'
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PermitRootLogin no
    CONF
    sshd -t
    systemctl enable ssh
    systemctl restart ssh
    systemctl is-active ssh
  SH

  # PHASE 2 VALUE, generated ON the container.
  initial_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMQOhhxSJDS+MbdVKZED0PX1v2Mnce8yOTBQ2btFAMhF"
}
