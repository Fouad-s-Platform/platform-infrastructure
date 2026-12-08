# Platform Infrastructure

> AWS infrastructure foundation for **Fouad's Platform** — Build. Deploy. Operate. Secure.

![Terraform](https://img.shields.io/badge/IaC-Terraform-844FBA) ![AWS](https://img.shields.io/badge/Cloud-AWS-FF9900) ![Kubernetes](https://img.shields.io/badge/Kubernetes-1.36-326CE5) ![Environment](https://img.shields.io/badge/Environment-development-64748b)

This repository provisions the foundational AWS resources for an enterprise-inspired Internal Developer Platform (IDP). It uses reusable Terraform modules, independent environment configurations and remote state to make infrastructure reproducible, maintainable and cost-conscious.

## Architecture

![AWS development infrastructure architecture](docs/architecture/aws-infrastructure.svg)

The EKS control plane is managed by AWS. Workers run in private subnets across two Availability Zones. A single NAT gateway provides outbound connectivity. Terraform manages the infrastructure; S3 stores its state independently of the development cluster lifecycle.

## Infrastructure specifications

| Component | Development configuration |
|---|---|
| Region | `eu-north-1` (Stockholm) |
| VPC | `10.0.0.0/16` |
| Public subnets | `10.0.1.0/24`, `10.0.2.0/24` |
| Private subnets | `10.0.11.0/24`, `10.0.12.0/24` |
| Availability Zones | `eu-north-1a`, `eu-north-1b` |
| EKS cluster | `fouads-platform-dev` |
| Kubernetes | `1.36` |
| Managed node group | `fouads-platform-dev-workers` |
| Workers | 3 × `m7i-flex.large`, On-Demand |
| Scaling (min / desired / max) | 3 / 3 / 3 |
| Nominal compute capacity | 6 vCPUs, 24 GiB RAM (allocatable capacity is lower) |
| API endpoints | Private enabled; public restricted by administrator CIDR in Terraform |
| Remote state | S3, native lockfile |

### Managed Kubernetes add-ons

| Add-on | Kubernetes component | Responsibility |
|---|---|---|
| `vpc-cni` | `aws-node` DaemonSet | Pod networking and NetworkPolicy enforcement |
| `kube-proxy` | DaemonSet | Service traffic forwarding |
| `coredns` | Deployment | DNS and service discovery |

Native NetworkPolicy enforcement is configured declaratively in `terraform/modules/eks/addons.tf`:

```hcl
configuration_values = jsonencode({
  enableNetworkPolicy = "true"
})
```

The node agent uses eBPF to enforce supported Kubernetes NetworkPolicies. Enabling this capability does not automatically isolate tenants; policy resources and functional isolation tests are separate work.

AWS manages add-on installation and update operations. The platform team remains responsible for configuration, version selection, upgrade initiation and validation.

## Engineering decisions

| Decision | Rationale and trade-off |
|---|---|
| Managed EKS | Reduce control-plane operational overhead; accept AWS dependency and cost. |
| Private workers | Reduce direct internet exposure; require outbound connectivity. |
| Two Availability Zones | Establish multiple failure domains; application availability still requires appropriate scheduling. |
| Single NAT gateway | Reduce development cost; accept an AZ dependency and possible cross-AZ charges. |
| Fixed node capacity | Predictable development resources; dynamic scaling is deferred. |
| Managed add-ons | Simplify foundational networking lifecycle; retain responsibility for configuration and validation. |
| Independent bootstrap state | Preserve remote state when destroying development resources. |

## Repository structure

```text
platform-infrastructure/
├── README.md
├── docs/
│   └── architecture/
│       └── aws-infrastructure.svg
└── terraform/
    ├── bootstrap/          # S3 state infrastructure
    ├── environments/
    │   ├── dev/            # Development configuration
    │   └── prod/           # Reserved for future use
    └── modules/
        ├── networking/     # VPC, subnets, gateways, routes
        └── eks/            # EKS, IAM, workers, managed add-ons
```

### Remote state

The bootstrap configuration defines bucket versioning, AES-256 encryption, public access blocking, ownership controls and protection against accidental destruction. Native S3 lockfiles coordinate Terraform state operations.

```text
s3://<terraform-state-bucket>/
├── bootstrap/terraform.tfstate
└── environments/dev/terraform.tfstate
```

Never commit state files, credentials, saved plans or sensitive local variable files.

## Deployment

### Prerequisites

- Terraform >= 1.10 (subject to repository version constraints)
- AWS CLI, kubectl and Git
- AWS credentials with appropriate provisioning permissions
- An existing configured S3 state backend

```bash
aws sts get-caller-identity
git clone https://github.com/Fouad-s-Platform/platform-infrastructure.git
cd platform-infrastructure
```

### Bootstrap for a new account

Review `terraform/bootstrap/` and backend settings before deployment. Use a globally unique bucket name and adapt all backend references. Initially provision the bucket with local state (temporarily disable the S3 backend in the bootstrap configuration), then restore the backend configuration and run `terraform init -migrate-state` from the bootstrap directory. Do not recreate an existing state bucket. The complete fresh-account procedure has not yet been independently validated.

### Provision development infrastructure

From the repository root:

```bash
cd terraform/environments/dev
```

Create a local `terraform.tfvars` file:

```hcl
aws_region   = "eu-north-1"
environment  = "dev"
project_name = "fouads-platform"
admin_ip_cidr = "YOUR_PUBLIC_IP/32"
availability_zones = ["eu-north-1a", "eu-north-1b"]
```

Replace the placeholder with your authorized public IPv4 address. Review backend settings before initializing.

```bash
terraform init
terraform fmt -check -recursive ../..
terraform validate
terraform plan
terraform apply
```

Review the plan before approving any changes.

## Operational validation

```bash
aws eks update-kubeconfig --region eu-north-1 --name fouads-platform-dev
kubectl config current-context
kubectl cluster-info
kubectl get nodes -o wide
kubectl get pods -n kube-system -o wide
kubectl get deployments,daemonsets -n kube-system
```

Check node group health:

```bash
aws eks describe-nodegroup \
  --cluster-name fouads-platform-dev \
  --nodegroup-name fouads-platform-dev-workers \
  --region eu-north-1 \
  --query 'nodegroup.{Status:status,Scaling:scalingConfig,Health:health}'
```

Check managed add-ons:

```bash
for addon in vpc-cni coredns kube-proxy; do
  aws eks describe-addon --cluster-name fouads-platform-dev \
    --addon-name "$addon" --region eu-north-1 \
    --query 'addon.{Name:addonName,Status:status,Version:addonVersion,Health:health}'
done
```

Verify NetworkPolicy configuration:

```bash
aws eks describe-addon --cluster-name fouads-platform-dev \
  --addon-name vpc-cni --region eu-north-1 \
  --query 'addon.{Status:status,Configuration:configurationValues,Health:health}'
kubectl rollout status daemonset/aws-node -n kube-system --timeout=180s
kubectl get configmap amazon-vpc-cni -n kube-system \
  -o jsonpath='{.data.enable-network-policy-controller}{"\n"}'
kubectl get daemonset aws-node -n kube-system \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="aws-eks-nodeagent")].args}{"\n"}'
```

Expected: active add-on, no health issues, successful rollout, controller `true` and agent argument `--enable-network-policy=true`.

From `terraform/environments/dev`, run `terraform validate` and `terraform plan` to confirm configuration validity and infrastructure consistency. The last observed plan reported no changes.

## Lifecycle and cost management

Review and validate Terraform changes before applying them. Avoid unmanaged changes to Terraform-owned resources.

Development infrastructure incurs charges even when idle: EKS control plane, EC2, EBS, NAT gateway, public IPv4 addresses and data transfer are key cost drivers.

Before cleanup, remove workloads that provision external AWS resources, where applicable. From `terraform/environments/dev`:

```bash
terraform plan -destroy
terraform destroy
```

Review the destruction plan before approval and verify that no unexpected billable resources remain. **Preserve the bootstrap state infrastructure.**

## Implementation status

| Capability | Status |
|---|---|
| VPC, IAM, EKS and managed workers | Provisioned |
| Worker readiness and managed add-on health | Verified |
| VPC CNI NetworkPolicy configuration | Verified |
| Terraform validation and plan consistency | Verified |
| API endpoint security configuration | Configured; live review pending |
| Functional DNS and Service connectivity | Pending validation |
| Complete destroy/recreate procedure | Pending validation |
| Tenant-specific NetworkPolicy isolation | Planned in Kubernetes platform phase |

## Known limitations and roadmap

This is a development foundation, not a production-ready platform. The single NAT gateway and fixed node capacity limit resilience and elasticity. CoreDNS soft scheduling constraints do not guarantee replica separation. Add-on versions are not explicitly pinned, and dedicated workload identity is not yet implemented.

Planned infrastructure improvements include CI validation, workload identity, persistent storage integration, add-on version management, a production environment and Karpenter dynamic node provisioning.

Terraform owns foundational AWS resources. Future developer-facing cloud provisioning through Crossplane must not overlap with Terraform ownership. Kubernetes tenant policies, GitOps delivery and developer-facing services belong to their respective platform repositories.

---

**Fouad's Platform** · *Build. Deploy. Operate. Secure.*
