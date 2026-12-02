terraform {
  required_providers {
    google = { source = "hashicorp/google" }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

locals {
  vms = {
    "web-1" = "e2-micro"
    "web-2" = "e2-micro"
  }
}

module "network" {
  source = "./modules/network"
  name   = "dev"
  region = var.region
  cidr   = "10.30.1.0/24"
}

resource "google_compute_instance" "vm" {
  for_each     = local.vms
  name         = "dev-${each.key}"
  machine_type = each.value
  zone         = var.zone
  tags         = ["ssh", "http"]

  metadata = {
    enable-oslogin = "TRUE"
  }

  boot_disk {
    initialize_params { image = "debian-cloud/debian-12" }
  }

  network_interface {
    subnetwork = module.network.subnet_id
    access_config {}
  }
}



resource "google_compute_firewall" "allow_http" {
  name    = "dev-allow-http"
  network = module.network.network_name

  allow {
    protocol = "tcp"
    ports    = ["80"]
  }
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["http"]
}
