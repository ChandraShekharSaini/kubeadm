
output "vpc_id" {
  value = aws_vpc.kubeadm_vpc.id
}

output "control_plane_nodes" {
  value = {
    for name, instance in aws_instance.kubernetes_nodes :
    name => {
      public_ip  = instance.public_ip
      private_ip = instance.private_ip
    }
    if local.nodes[name].role == "control-plane"
  }
}

output "worker_nodes" {
  value = {
    for name, instance in aws_instance.kubernetes_nodes :
    name => {
      public_ip  = instance.public_ip
      private_ip = instance.private_ip
    }
    if local.nodes[name].role == "worker"
  }
}

output "load_balancer_dns" {
  value = aws_lb.kubeadm_nlb.dns_name
}

output "kubernetes_api_endpoint" {
  value = "${aws_lb.kubeadm_nlb.dns_name}:6443"
}

output "ssh_commands" {
  value = {
    for name, instance in aws_instance.kubernetes_nodes :
    name => "ssh -i <YOUR_KEY.pem> ubuntu@${instance.public_ip}"
  }
}
