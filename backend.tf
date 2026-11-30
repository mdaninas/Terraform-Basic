terraform {
  backend "gcs" {
    bucket = "openstack-lab-513503-tfstate"
    prefix = "proyek/dev"
  }
}
