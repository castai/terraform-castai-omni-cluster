locals {
  edge_cpu_workload_name = "omni-edge-cpu"
}

resource "null_resource" "edge_cpu_workload" {
  triggers = {
    edge_location_name = module.castai_edge_location.edge_location_name
    node_template_name = castai_node_template.omni_edge.name
  }

  provisioner "local-exec" {
    environment = {
      KUBECONFIG = abspath(local_file.kubeconfig.filename)
    }

    command = <<-EOT
      set -e
      cat <<'YAML' | kubectl apply -f -
      apiVersion: apps/v1
      kind: Deployment
      metadata:
        name: ${local.edge_cpu_workload_name}
        namespace: omni-demo
      spec:
        replicas: 1
        selector:
          matchLabels:
            app: ${local.edge_cpu_workload_name}
        template:
          metadata:
            labels:
              app: ${local.edge_cpu_workload_name}
          spec:
            nodeSelector:
              scheduling.cast.ai/node-template: ${castai_node_template.omni_edge.name}
              omni.cast.ai/edge-location-name: ${module.castai_edge_location.edge_location_name}
            tolerations:
              - key: omni.cast.ai/edge
                operator: Exists
                effect: NoSchedule
            containers:
              - name: cpu
                image: public.ecr.aws/docker/library/busybox:1.36
                command: ["sh", "-c"]
                args:
                  - while true; do :; done
                resources:
                  requests:
                    cpu: 500m
                    memory: 32Mi
                  limits:
                    cpu: "1"
                    memory: 64Mi
      YAML
      echo
      echo "== the native-edge CPU workload is up =="
      echo "The first pod stays Pending until CAST AI provisions a matching native edge."
      echo "  kubectl -n omni-demo get pods -l app=${local.edge_cpu_workload_name} -w"
      echo "  kubectl get nodes -l omni.cast.ai/edge-location-name=${module.castai_edge_location.edge_location_name} -w"
    EOT
  }

  depends_on = [null_resource.demo, castai_node_template.omni_edge]
}
