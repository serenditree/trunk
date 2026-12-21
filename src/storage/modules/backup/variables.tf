
########################################################################################################################
# Storage
########################################################################################################################
variable "backup_buckets" {
  description = "Buckets for backups."
  type        = set(string)
}

variable "retention_days" {
  description = "How long versions are kept and objects are locked."
  type        = number
}

variable "backup_lifecycle" {
  description = "Enable bucket lifecycle."
  type        = bool
}
