# Terraform + Ansible on GCP: Two Web Servers via IAP

A small end-to-end infrastructure project on Google Cloud:

- **Terraform** provisions the infrastructure: a custom VPC, subnet, firewall rules, and two Compute Engine VMs.
- **Ansible** configures the VMs: installs nginx and deploys a page that shows each host's name.
- SSH access goes **only through Identity-Aware Proxy (IAP)**. Port 22 is never exposed to the internet.

## Architecture

```
                        Internet
                           │  HTTP :80
                           ▼
              ┌──────── dev-allow-http ────────┐   (applies to tag "http")
              │                                 │
   ┌──────────┴───────── dev-vpc ──────────────┴──────────┐
   │   dev-subnet  10.30.1.0/24   (asia-southeast2)       │
   │                                                      │
   │     ┌────────────┐            ┌────────────┐         │
   │     │ dev-web-1  │            │ dev-web-2  │         │
   │     │ nginx      │            │ nginx      │         │
   │     └─────▲──────┘            └─────▲──────┘         │
   └───────────┼─────────────────────────┼────────────────┘
               │   SSH :22 only from IAP range 35.235.240.0/20
               │   (dev-allow-ssh-iap, applies to tag "ssh")
               │
        ┌──────┴───────┐               ┌───────────────────────┐
        │ Cloud Shell  │               │ GCS bucket            │
        │ Ansible →    │               │ Terraform remote state│
        │ IAP tunnel   │               │ prefix: proyek/dev    │
        └──────────────┘               └───────────────────────┘
```

## What gets created

| Resource | Name | Defined in |
|---|---|---|
| VPC network | `dev-vpc` | `modules/network` |
| Subnet | `dev-subnet` (10.30.1.0/24) | `modules/network` |
| Firewall: SSH from IAP | `dev-allow-ssh-iap` | `modules/network` |
| Firewall: HTTP from internet | `dev-allow-http` | `main.tf` |
| VMs (e2-micro, Debian 12) | `dev-web-1`, `dev-web-2` | `main.tf` (`for_each`) |

## Repository structure

```
.
├── backend.tf                 # Remote state in a GCS bucket
├── main.tf                    # Provider, locals, network module, VMs, HTTP firewall
├── variables.tf               # project_id, region, zone
├── outputs.tf                 # vm_ips: map of VM name → public IP
├── terraform.tfvars.example   # Copy to terraform.tfvars and fill in
├── modules/
│   └── network/               # Reusable VPC + subnet + IAP SSH firewall
│       ├── main.tf
│       ├── variables.tf
│       └── outputs.tf         # subnet_id, network_name
└── ansible/
    ├── ansible.cfg            # SSH through IAP via ProxyCommand
    ├── inventory.ini          # Hosts by instance name
    └── site.yml               # Install nginx + deploy index page
```

## Prerequisites

- A GCP project with the Compute Engine API enabled
- A GCS bucket for Terraform state
- `gcloud`, Terraform, and Ansible installed (Google Cloud Shell has `gcloud` and Terraform built in; Ansible can be installed with `pip install --user ansible`)

## Usage

**1. Configure variables and backend**

```bash
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars with your project ID
# edit backend.tf with your state bucket name
```

**2. Provision the infrastructure**

```bash
terraform init
terraform plan
terraform apply
```

The public IPs are printed at the end:

```
vm_ips = {
  "web-1" = "x.x.x.x"
  "web-2" = "y.y.y.y"
}
```

**3. Set up SSH through IAP (one time)**

This generates an SSH key at `~/.ssh/google_compute_engine` and registers it with the project:

```bash
gcloud compute ssh dev-web-1 --zone=asia-southeast2-a --tunnel-through-iap --command="hostname"
```

**4. Configure the VMs with Ansible**

Set `remote_user` in `ansible/ansible.cfg` to your own username, then:

```bash
cd ansible
ansible web -m ping
ansible-playbook site.yml
```

**5. Verify**

```bash
curl http://<vm-ip>
# <h1>Halo dari dev-web-1</h1>
```

**6. Clean up**

```bash
cd ..
terraform destroy
```

## Design decisions

- **SSH only through IAP.** The SSH firewall rule allows only Google's IAP range (`35.235.240.0/20`). Ansible reaches the VMs through `gcloud compute start-iap-tunnel` as an SSH `ProxyCommand`, so no public SSH port is needed.
- **`for_each` instead of `count`.** VMs are keyed by name (`vm["web-1"]`) rather than by index. Removing one VM does not shift the others, so Terraform will not unexpectedly recreate them. Adding a VM is a one-line change in `locals`.
- **Generic module, specific rules outside it.** The network module contains only what every network needs (VPC, subnet, IAP SSH). The HTTP rule is application-specific, so it lives in `main.tf` and uses the module's `network_name` output. Reusing the module for a database network will not open port 80.
- **Tag-based firewall rules.** Rules target network tags (`ssh`, `http`) instead of individual VMs, so a new web server only needs the `http` tag.
- **Remote state in GCS.** State is not kept on a single machine and is separated by `prefix`, which leaves room for more environments later.
- **Inventory by instance name.** Public IPs change every time the VMs are recreated; instance names do not, and IAP addresses VMs by name.

## Possible improvements

- Generate the Ansible inventory from Terraform outputs
- Run the Ansible playbook from the pipeline after `apply`
- Separate `dev` and `prod` environments
- Put a load balancer in front of the two web servers
- Make the HTTP firewall an optional module feature through a variable

## CI/CD

Every push and pull request to `main` runs a GitHub Actions workflow (`.github/workflows/terraform.yml`): `fmt -check` → `init` → `validate` → `plan`, with the plan posted as a PR comment. After a merge to `main`, an `apply` job waits for manual approval in the `production` environment before changing any infrastructure.

- **Keyless authentication to GCP** using Workload Identity Federation. No service account key is stored in GitHub; the workflow exchanges its OIDC token for short-lived GCP credentials.
- **Least privilege**: the CI service account only has `roles/compute.viewer` on the project and `roles/storage.objectAdmin` on the state bucket. It can plan, but cannot apply. A separate apply service account (`roles/compute.admin`) can only be used by jobs running in the `production` environment. A separate apply service account (`roles/compute.admin`) can only be used by jobs running in the `production` environment.
- **Repository-scoped trust**: the identity provider only accepts tokens from `mdaninas/Terraform-Basic`.
- **Immutable OIDC subject**: the apply binding matches the immutable GitHub subject format (`repo:owner@<id>/repo@<id>:environment:production`), so a recreated repository with the same name cannot reuse the trust.
- **Immutable OIDC subject**: the apply binding matches the immutable GitHub subject format (`repo:owner@<id>/repo@<id>:environment:production`), so a recreated repository with the same name cannot reuse the trust.
- **Plan as PR comment**: on pull requests, the plan summary and full output are posted as a single comment that is updated on every push, so reviewers can see infrastructure changes before merging.


## Ansible in the pipeline

After `terraform apply`, the `apply` job configures the VMs with Ansible:

- **OS Login instead of metadata SSH keys.** VMs have `enable-oslogin = "TRUE"`, so SSH access is controlled by IAM. The CI service account has `roles/compute.osAdminLogin` and `roles/iap.tunnelResourceAccessor`.
- **Ephemeral SSH key.** Each run generates a new key and registers it with the service account's OS Login profile using a 1-hour TTL. No SSH key is stored in GitHub.
- **Inventory from Terraform.** `terraform output -json vm_names` is converted into `ansible/inventory.ini`, so the host list always matches what Terraform created.

To run Ansible manually from Cloud Shell, register your key with OS Login once and pass your OS Login username:

```bash
gcloud compute ssh dev-web-1 --zone=asia-southeast2-a --tunnel-through-iap --command="hostname"
cd ansible
ansible-playbook site.yml \
  -u "$(gcloud compute os-login describe-profile --format='value(posixAccounts[0].username)')" \
  --private-key ~/.ssh/google_compute_engine
```
