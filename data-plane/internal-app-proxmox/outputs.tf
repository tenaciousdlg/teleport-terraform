output "token_name" {
  value = module.internal_app.token_name
}

output "read_public_key_command" {
  description = "Phase-1 helper: prints the bound keypair's public half for initial_public_key."
  value       = module.internal_app.read_public_key_command
}

output "llm_ssh" {
  description = "The LAN SSH path handed to the configuring LLM."
  value       = "ssh -i ~/.ssh/internal-app-llm deploy@internal-app.localdomain"
}
