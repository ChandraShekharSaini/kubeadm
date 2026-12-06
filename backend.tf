terraform {
  backend "s3" {
    bucket         = "terraform-state-lock-file-v1"
    key            = "kubeadm-cluster/terraform.tfstate"
    region         = "us-east-1"
    use_lockfile   = true
  }
}