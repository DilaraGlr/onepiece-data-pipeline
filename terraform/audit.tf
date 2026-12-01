resource "google_project_iam_audit_config" "bigquery_audit" {
  project = var.project_id
  service = "bigquery.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }
  audit_log_config {
    log_type = "ADMIN_READ"
  }
}

resource "google_project_iam_audit_config" "storage_audit" {
  project = var.project_id
  service = "storage.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "DATA_WRITE"
  }
  audit_log_config {
    log_type = "ADMIN_READ"
  }
}

resource "google_project_iam_audit_config" "secretmanager_audit" {
  project = var.project_id
  service = "secretmanager.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
  audit_log_config {
    log_type = "ADMIN_READ"
  }
}

resource "google_project_iam_audit_config" "run_audit" {
  project = var.project_id
  service = "run.googleapis.com"

  audit_log_config {
    log_type = "ADMIN_READ"
  }
}

resource "google_logging_project_sink" "audit_logs_to_bigquery" {
  name        = "audit-logs-to-bigquery"
  description = "Exporte les audit logs vers BigQuery pour analyse et retention long terme"

  destination = "bigquery.googleapis.com/projects/${var.project_id}/datasets/${google_bigquery_dataset.audit_logs.dataset_id}"

  filter = <<-EOT
    protoPayload.serviceName=("bigquery.googleapis.com" OR "storage.googleapis.com" OR "secretmanager.googleapis.com")
    AND logName=~".*cloudaudit.googleapis.com.*data_access"
  EOT

  unique_writer_identity = true
}

resource "google_bigquery_dataset" "audit_logs" {
  dataset_id  = "audit_logs"
  location    = "EU"
  description = "Stockage des audit logs pour analyse et compliance"

  default_table_expiration_ms = 7776000000
}

resource "google_bigquery_dataset_iam_member" "audit_logs_writer" {
  dataset_id = google_bigquery_dataset.audit_logs.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.audit_logs_to_bigquery.writer_identity
}

output "audit_logs_dataset" {
  description = "Dataset BigQuery contenant les audit logs"
  value       = google_bigquery_dataset.audit_logs.dataset_id
}

output "audit_logs_sink" {
  description = "Sink pour exporter les audit logs vers BigQuery"
  value       = google_logging_project_sink.audit_logs_to_bigquery.name
}
