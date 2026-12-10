output "kubeconfig_command" {
  description = "Fetch the cluster kubeconfig with this command"
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.main.name} --region ${var.region}"
}

output "castai_cluster_id" {
  description = "CAST AI cluster ID created during EKS onboarding"
  value       = module.castai_eks_cluster.cluster_id
}

output "edge_node_template_name" {
  description = "Node template used to autoscale native omni-connect edges"
  value       = castai_node_template.omni_edge.name
}

output "dra_main_region_node_template_name" {
  description = "Node template for DRA GPUs in the main EKS region"
  value       = castai_node_template.dra_main_region.name
}

output "dra_us_edge_node_template_name" {
  description = "Node template for DRA GPUs on the US native edge"
  value       = castai_node_template.dra_us_edge.name
}

output "spot_only_main_and_edge_node_template_name" {
  description = "Spot-only DRA template spanning the main region and US edge"
  value       = castai_node_template.spot_only_main_and_edge.name
}
