# The module's RETURN values. The caller reads them as module.team["boutique"].namespace.
# Returning the name from the resource (not var.name) also passes on the dependency: whatever uses this output
# waits until the namespace really exists.
output "namespace" {
  value = kubernetes_namespace_v1.this.metadata[0].name
}
