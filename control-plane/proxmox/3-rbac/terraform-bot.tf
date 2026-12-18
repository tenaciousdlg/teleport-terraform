##################################################################################
# TERRAFORM PROVIDER BOT
##################################################################################
#
# The Machine ID bot the Teleport Terraform provider authenticates as. Pre-flight
# for any layer using that provider is:
#
#   source ~/github/teleport-zsh/lib/tfenv.zsh && tfenv heronwright
#
# which re-certs this bot over its bound keypair and exports TF_TELEPORT_ADDR +
# TF_TELEPORT_IDENTITY_FILE_PATH, both documented provider arguments.
#
# `tfenv heronwright`, NOT `tfenv teleport` -- this line said the latter until
# 2026-09-28 and it was wrong. tfenv derives its tbot config name from the
# cluster's FIRST DNS LABEL, and both this cluster and the decommissioned one
# were `teleport.*`, so `tfenv teleport` loads the DEAD cluster's config and
# fails with `dial tcp: lookup ...: no such host`. That reads as a broken bot
# rather than the wrong file.
#
# `tctl terraform env` is deliberately NOT used, and note this is a local
# decision against the vendor default rather than something the docs forbid:
# Teleport's own local-auth guide recommends it. It mints a bot, a role and a
# token on every run -- three admin actions -- and the same doc notes tctl will
# prompt for MFA when MFA for administrative actions is enabled, which it is
# here. Bots are exempt from that gate, so a persistent one costs zero taps.
#
# NO CIRCULAR DEPENDENCY. These are operator CRs applied through the *kubectl*
# provider, which authenticates with the k3s kubeconfig. Terraform never needs a
# Teleport credential to manage the thing that issues its Teleport credential, so
# a broken apply cannot lock us out of fixing it.
#
# `terraform-provider` is a Teleport preset role and already exists on the
# cluster; it is not declared here.

resource "kubectl_manifest" "bot_terraform" {
  yaml_body = yamlencode({
    apiVersion = "resources.teleport.dev/v1"
    kind       = "TeleportBotV1"
    metadata = {
      name      = "terraform-local"
      namespace = data.kubernetes_namespace.teleport_cluster.metadata[0].name
    }
    spec = {
      roles = ["terraform-provider"]
    }
  })
}

resource "kubectl_manifest" "token_terraform" {
  yaml_body = yamlencode({
    apiVersion = "resources.teleport.dev/v2"
    kind       = "TeleportProvisionToken"
    metadata = {
      name      = "terraform-local"
      namespace = data.kubernetes_namespace.teleport_cluster.metadata[0].name
    }
    spec = {
      roles       = ["Bot"]
      bot_name    = "terraform-local"
      join_method = "bound_keypair"
      bound_keypair = {
        onboarding = {
          # A PUBLIC key, deliberately in the repo. Pre-registering it means no
          # registration secret exists anywhere -- not in tfvars, not in Vault,
          # not in state. Generated on the workstation with:
          #   tbot keypair create --proxy-server=teleport.heronwright.com:443 \
          #     --storage=file:///Users/dlg/.tbot/heronwright-terraform
          #
          # BOTH VALUES CORRECTED 2026-09-28. They named the decommissioned
          # cluster and its storage dir, so following this comment verbatim
          # would have written a new keypair into ~/.tbot/teleport-terraform --
          # a directory that still exists, still holds a DIFFERENT key, and is
          # bound to nothing. The storage dir must be per-cluster because
          # bound_keypair join state (bkp_state, bkp_key_history.json) is
          # per-cluster.
          #
          # It is workstation-specific: rebuild the Mac and this one line
          # changes. Recover a lost public key by re-running the command
          # WITHOUT --overwrite, which reprints the existing one. When
          # initial_public_key is set, registration_secret is ignored.
          initial_public_key = local.terraform_bot_keys["terraform-local"]
        }
        recovery = {
          # Each tfenv re-cert after identity expiry (1h TTL) consumes one
          # recovery, so this is sized for daily terraform use, not for
          # rebuilds. tfenv skips the re-cert while the identity is fresh
          # precisely to avoid burning these.
          # 30, the ONE documented exception to the estate's baseline of 20
          # (2026-09-27). This bot lives on the workstation, which is reset far
          # more often than any server here, and every `tbot keypair create`
          # re-run or Mac rebuild burns one. Higher churn, so a higher ceiling.
          limit = 30
          mode  = "standard"
        }
      }
    }
  })
  depends_on = [kubectl_manifest.bot_terraform]
}

# ── One bot, one token PER WORKSTATION (2026-12-17) ──────────────────────────
#
# A bound_keypair token binds exactly one key ("the public key is permanently
# bound to the token", bound-keypair concepts doc), and two laptops cannot
# share one bot's storage: join-state verification would see two sequence
# counters and lock the bot. The Machine ID architecture doc allows the other
# shape: "multiple tbot clients can join with a single Bot user". So each
# workstation gets its own token naming the same bot, and both get the same
# roles because the roles live on the bot.
#
# THE KEYS ARE IN THE REPO, NOT IN TFVARS. Until 2026-12-17 the key came from
# var.terraform_bot_public_key in each laptop's gitignored heronwright.tfvars,
# so an apply from one laptop rewrote the token to that laptop's key and cut
# off the other. That happened on 2026-12-07. Public keys are not secrets, so
# both laptops now plan from the same values.
#
# Add a workstation: `tbot keypair create --proxy-server
# teleport.heronwright.com:443 --storage file:///Users/dlg/.tbot/<dir>` on it,
# add its public half below and a token resource, and point its
# ~/.config/tbot/heronwright-terraform.yaml at that token and storage dir.
locals {
  terraform_bot_keys = {
    # M5 Pro. Live since the 2026-12-07 re-key [inferred: not the Air].
    "terraform-local" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAomQ38Xw3VYXxgd69Rdp/vkDHW6IGBUw90Z4SvtO0si"
    # M5 Air, storage ~/.tbot/heronwright-terraform-air. Replaces ...5AnlsiSv,
    # whose private half was exposed in a transcript on 2026-12-17.
    "terraform-local-air" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILpiZ9iy8VKL2iGAEnafdnNw8AdWQceIMGY4R8OY6+OD"
  }
}

resource "kubectl_manifest" "token_terraform_air" {
  yaml_body = yamlencode({
    apiVersion = "resources.teleport.dev/v2"
    kind       = "TeleportProvisionToken"
    metadata = {
      name      = "terraform-local-air"
      namespace = data.kubernetes_namespace.teleport_cluster.metadata[0].name
    }
    spec = {
      roles       = ["Bot"]
      bot_name    = "terraform-local"
      join_method = "bound_keypair"
      bound_keypair = {
        onboarding = {
          initial_public_key = local.terraform_bot_keys["terraform-local-air"]
        }
        # Same sizing and reasoning as token_terraform above.
        recovery = {
          limit = 30
          mode  = "standard"
        }
      }
    }
  })
  depends_on = [kubectl_manifest.bot_terraform]
}
