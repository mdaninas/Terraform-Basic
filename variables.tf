variable "project_id" {
  description = "ID project GCP"
  type        = string
  # tanpa default → wajib diisi
}

variable "region" {
  description = "Region default"
  type        = string
  default     = "asia-southeast2"
}

variable "zone" {
  description = "zone"
  type        = string
  default     = "asia-southeast2-a"
}

