
aws_region      = "us-east-1"
project_name    = "kubeadm-cluster"
vpc_cidr        = "10.0.0.0/16"

key_name        = "kubeadm-key"

# Replace with your actual public IP
admin_cidr      = "103.217.82.237/32"

instance_type   = "t3.medium"
root_volume_size = 30
