# Platform Infrastructure

**AWS infrastructure foundation for Fouad's Platform.**

This repository provisions and manages the AWS infrastructure required to run Fouad's Platform, an enterprise-inspired Internal Developer Platform (IDP).

It uses Terraform to create reusable infrastructure components, manage environment configurations, and maintain remote state.

## Overview

The infrastructure is designed to support a shared Kubernetes platform on Amazon EKS, where multiple developers can eventually deploy workloads into isolated Kubernetes environments.

The repository provides:

- AWS networking and VPC infrastructure.
- Amazon EKS cluster provisioning.
- Managed Kubernetes worker nodes.
- IAM roles and policies.
- Essential EKS managed add-ons.
- Centralized Terraform remote state.
- Reusable Terraform modules.

**AWS Region:** `eu-north-1` (Europe/Stockholm)

## Technology Stack

| Category | Technology |
|---|---|
| Cloud Provider | AWS |
| Infrastructure as Code | Terraform |
| Container Orchestration | Amazon EKS |
| Networking | Amazon VPC |
| Compute | Amazon EC2 |
| Kubernetes Networking | AWS VPC CNI |
| Remote State | Amazon S3 |
| State Locking | S3 Lockfile |
| Container Runtime | containerd |

## Infrastructure Components

### 1. Networking

The networking module provisions an AWS VPC with public and private subnets distributed across two Availability Zones.

| Component | Configuration |
|---|---|
| VPC CIDR | `10.0.0.0/16` |
| Public Subnet 1 | `10.0.1.0/24` |
| Public Subnet 2 | `10.0.2.0/24` |
| Private Subnet 1 | `10.0.11.0/24` |
| Private Subnet 2 | `10.0.12.0/24` |
| Internet Gateway | Public connectivity |
| NAT Gateway | Private subnet outbound connectivity |

The EKS worker nodes are deployed in private subnets.

The development environment currently uses a single NAT Gateway as a cost-conscious configuration.

### 2. Amazon EKS

The EKS module provisions the Kubernetes control plane and its managed worker infrastructure.

| Component | Configuration |
|---|---|
| Cluster | `fouads-platform-dev` |
| Kubernetes Version | `1.36` |
| Node Group | EKS Managed Node Group |
| Instance Type | `t3.small` |
| Worker Placement | Private subnets |
| API Endpoint | Public and private access |
| Public API Access | Restricted by administrator IP CIDR |

Essential managed add-ons:

- AWS VPC CNI
- CoreDNS
- kube-proxy

IAM roles and policies are provisioned for the EKS control plane and worker nodes.

The cluster is intended to serve as shared Kubernetes infrastructure. Worker capacity can evolve as platform usage grows.

### 3. Terraform Remote State

Terraform state is stored in a centralized Amazon S3 bucket.

The bootstrap configuration creates and secures the state bucket.

Security and reliability features include:

- S3 bucket versioning.
- Server-side encryption using AES-256.
- S3 public access blocked.
- Bucket ownership controls.
- S3-based state locking.
- Protection against accidental bucket destruction.

Bootstrap and environment configurations use separate state files.

Current state organization:

```text
s3://fouads-platform-terraform-state-793892628442/
│
├── bootstrap/
│   └── terraform.tfstate
│
└── environments/
    └── dev/
        └── terraform.tfstate
```

Additional independently managed environments can use separate state keys while sharing the central bucket.

## Repository Structure

```text
platform-infrastructure/
├── .gitignore
├── README.md
└── terraform/
    ├── bootstrap/
    │   ├── backend.tf
    │   ├── main.tf
    │   ├── outputs.tf
    │   ├── providers.tf
    │   ├── variables.tf
    │   └── versions.tf
    │
    ├── environments/
    │   ├── dev/
    │   │   ├── main.tf
    │   │   ├── outputs.tf
    │   │   ├── providers.tf
    │   │   ├── variables.tf
    │   │   └── versions.tf
    │   │
    │   └── prod/
    │
    └── modules/
        ├── eks/
        │   ├── addons.tf
        │   ├── iam.tf
        │   ├── main.tf
        │   ├── outputs.tf
        │   └── variables.tf
        │
        └── networking/
            ├── main.tf
            ├── outputs.tf
            └── variables.tf
```

## Terraform Design

### Bootstrap

The bootstrap configuration is responsible for creating the S3 bucket used by Terraform remote state.

It is managed separately from the development environment because the state bucket must remain available even when application infrastructure is destroyed.

For a fresh deployment, the bucket must first be created using local state. The S3 backend can then be enabled and the local state migrated using:

```bash
terraform init -migrate-state
```

### Reusable Modules

**Networking module**

Creates the VPC, subnets, Internet Gateway, NAT Gateway, route tables, and subnet associations.

**EKS module**

Creates the EKS cluster, IAM roles, managed node group, and essential Kubernetes add-ons.

### Environment Configuration

The `environments` directory separates environment-specific configurations from reusable modules.

- `dev`: Development infrastructure.
- `prod`: Reserved for future production infrastructure.

## Prerequisites

Install the following tools:

- Terraform >= 1.10
- AWS CLI
- kubectl

Configure AWS credentials with the required permissions.

Verify your AWS identity:

```bash
aws sts get-caller-identity
```

## Deploying the Development Environment

Navigate to the development environment:

```bash
cd terraform/environments/dev
```

Create a local `terraform.tfvars` file:

```hcl
aws_region   = "eu-north-1"
environment  = "dev"
project_name = "fouads-platform"

admin_ip_cidr = "YOUR_PUBLIC_IP/32"

availability_zones = [
  "eu-north-1a",
  "eu-north-1b"
]
```

Initialize Terraform:

```bash
terraform init
```

Format and validate the configuration:

```bash
terraform fmt -recursive
terraform validate
```

Review the infrastructure changes:

```bash
terraform plan
```

Provision the infrastructure:

```bash
terraform apply
```

Always review the execution plan before approving changes.

## Connecting to Amazon EKS

Configure kubectl to access the cluster:

```bash
aws eks update-kubeconfig \
  --region eu-north-1 \
  --name fouads-platform-dev
```

Verify cluster connectivity:

```bash
kubectl cluster-info
kubectl get nodes
kubectl get pods -A
```

## Infrastructure Cleanup

Development infrastructure can be destroyed when it is no longer required.

Navigate to the development environment:

```bash
cd terraform/environments/dev
```

Review the resources that will be destroyed:

```bash
terraform plan -destroy
```

Destroy the development infrastructure:

```bash
terraform destroy
```

**Important:** Do not destroy the bootstrap resources or S3 state bucket when cleaning up the development environment. The remote state infrastructure must remain available.

## Cost Considerations

AWS resources can generate charges even when they are not actively serving workloads.

Resources to monitor include:

- Amazon EKS control plane.
- EC2 worker instances.
- NAT Gateway hourly and data processing charges.
- EBS volumes.
- Public IPv4 addresses.
- CloudWatch logging.

Development infrastructure should be destroyed when it is no longer needed. Persistent remote state infrastructure should remain available.

## Implementation Status

- [x] Terraform bootstrap configuration.
- [x] Centralized S3 remote state.
- [x] State versioning and encryption.
- [x] S3 state locking.
- [x] Reusable networking module.
- [x] Reusable EKS module.
- [x] Multi-AZ VPC networking.
- [x] Public and private subnet configuration.
- [x] Internet Gateway and NAT Gateway.
- [x] Amazon EKS development cluster.
- [x] EKS Managed Node Group.
- [x] Essential EKS managed add-ons.
- [x] Restricted public Kubernetes API access.
- [x] Kubernetes cluster connectivity verified.

## Future Improvements

- Production infrastructure environment.
- Expandable worker capacity.
- Karpenter for dynamic node provisioning.
- Improved IAM integration using EKS Pod Identity or IRSA.
- Additional infrastructure security controls.
- Integration with Crossplane for developer-facing cloud resources.
- Infrastructure lifecycle automation.

---

**Fouad's Platform**

*Build. Deploy. Operate. Secure.*
