
# -----------------------------------------
# DATA SOURCES
# -----------------------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# -----------------------------------------
# LOCALS
# -----------------------------------------

locals {
  availability_zones = slice(
    data.aws_availability_zones.available.names,
    0,
    3
  )

  subnet_cidrs = [
    "10.0.1.0/24",
    "10.0.2.0/24",
    "10.0.3.0/24"
  ]

  nodes = {
    master-1 = {
      role       = "control-plane"
      az_index   = 0
      private_ip = "10.0.1.10"
    }

    master-2 = {
      role       = "control-plane"
      az_index   = 1
      private_ip = "10.0.2.10"
    }

    master-3 = {
      role       = "control-plane"
      az_index   = 2
      private_ip = "10.0.3.10"
    }

    worker-1 = {
      role       = "worker"
      az_index   = 0
      private_ip = "10.0.1.20"
    }

    worker-2 = {
      role       = "worker"
      az_index   = 1
      private_ip = "10.0.2.20"
    }

    worker-3 = {
      role       = "worker"
      az_index   = 2
      private_ip = "10.0.3.20"
    }
  }
}

# -----------------------------------------
# VPC
# -----------------------------------------

resource "aws_vpc" "kubeadm_vpc" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

# -----------------------------------------
# INTERNET GATEWAY
# -----------------------------------------

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.kubeadm_vpc.id

  tags = {
    Name = "${var.project_name}-igw"
  }
}

# -----------------------------------------
# PUBLIC SUBNETS - 3 AZs
# -----------------------------------------

resource "aws_subnet" "public" {
  count = 3

  vpc_id                  = aws_vpc.kubeadm_vpc.id
  cidr_block              = local.subnet_cidrs[count.index]
  availability_zone       = local.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-subnet-${count.index + 1}"
  }
}

# -----------------------------------------
# ROUTE TABLE
# -----------------------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.kubeadm_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count = 3

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# -----------------------------------------
# SECURITY GROUP
# -----------------------------------------

resource "aws_security_group" "kubeadm_sg" {
  name        = "${var.project_name}-sg"
  description = "Security group for kubeadm cluster"
  vpc_id      = aws_vpc.kubeadm_vpc.id

  # SSH access from administrator IP
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  # Kubernetes API access from VPC
  ingress {
    description = "Kubernetes API"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Node-to-node communication
  ingress {
    description = "Internal cluster traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  # Allow outbound traffic
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-sg"
  }
}

# -----------------------------------------
# EC2 INSTANCES
# -----------------------------------------

resource "aws_instance" "kubernetes_nodes" {
  for_each = local.nodes

  ami           = data.aws_ami.ubuntu.id
  instance_type = var.instance_type

  key_name = var.key_name

  subnet_id = aws_subnet.public[each.value.az_index].id

  private_ip = each.value.private_ip

  associate_public_ip_address = true

  vpc_security_group_ids = [
    aws_security_group.kubeadm_sg.id
  ]

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = "gp3"
    delete_on_termination = true
    encrypted             = true
  }

  user_data = <<-EOF
    #!/bin/bash
    hostnamectl set-hostname ${each.key}
  EOF

  tags = {
    Name = each.key
    Role = each.value.role
    Project = var.project_name
  }
}

# -----------------------------------------
# INTERNAL NETWORK LOAD BALANCER
# -----------------------------------------

resource "aws_lb" "kubeadm_nlb" {
  name               = "kubeadm-api-nlb"
  internal           = true
  load_balancer_type = "network"

  subnets = aws_subnet.public[*].id

  enable_cross_zone_load_balancing = true

  tags = {
    Name = "${var.project_name}-nlb"
  }
}

# -----------------------------------------
# TARGET GROUP
# -----------------------------------------

resource "aws_lb_target_group" "api" {
  name        = "kubeadm-api-tg"
  port        = 6443
  protocol    = "TCP"
  target_type = "instance"
  vpc_id      = aws_vpc.kubeadm_vpc.id

  health_check {
    protocol = "TCP"
    port     = "6443"
  }

  tags = {
    Name = "${var.project_name}-api-tg"
  }
}

# Register only the three control-plane nodes
resource "aws_lb_target_group_attachment" "control_planes" {
  for_each = {
    for name, node in local.nodes :
    name => node if node.role == "control-plane"
  }

  target_group_arn = aws_lb_target_group.api.arn
  target_id        = aws_instance.kubernetes_nodes[each.key].id
  port             = 6443
}

# -----------------------------------------
# LOAD BALANCER LISTENER
# -----------------------------------------

resource "aws_lb_listener" "api" {
  load_balancer_arn = aws_lb.kubeadm_nlb.arn
  port              = 6443
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}
