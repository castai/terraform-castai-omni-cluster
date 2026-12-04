output "edges" {
  description = "Provisioned edges: name, public ip and the ssh user to reach them"
  value = [
    for edge in aws_instance.edge : {
      name      = edge.tags_all["Name"]
      public_ip = edge.public_ip
      ssh_user  = "ubuntu"
    }
  ]
}

output "image_id" {
  description = "Ubuntu AMI used by the manual edge VMs and native edge configuration"
  value       = data.aws_ami.ubuntu.id
}
