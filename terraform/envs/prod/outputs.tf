output "team_namespaces" {
  value = { for k, m in module.team : k => m.namespace }
}
