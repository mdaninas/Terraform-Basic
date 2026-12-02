output "vm_ips" {
  value = {
    for name, vm in google_compute_instance.vm :
    name => vm.network_interface[0].access_config[0].nat_ip
  }
}

output "vm_names" {
  description = "Instance names, used as the Ansible inventory (IAP connects by name)"
  value       = [for vm in google_compute_instance.vm : vm.name]
}
