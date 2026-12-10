# outputs.tf: values printed after apply and available via `terraform output`. In a child module, outputs
# are its return values; in a root module, they're for humans and for other tools or pipelines.
#
# A `for` expression, like LINQ: module.team.ToDictionary(kv => kv.Key, kv => kv.Value.namespace).
# module.team is a map (because of for_each): key = team name, value = that instance's outputs.
output "team_namespaces" {
  value = { for k, m in module.team : k => m.namespace }
}
