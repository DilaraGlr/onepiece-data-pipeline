resource "google_bigquery_dataset" "billing_export" {
  dataset_id                  = "billing_export"
  friendly_name               = "Billing Export Data"
  description                 = "Dataset pour les exports de facturation Google Cloud"
  location                    = "EU"
  default_table_expiration_ms = null

  access {
    role          = "roles/bigquery.dataEditor"
    special_group = "projectWriters"
  }

  access {
    role          = "OWNER"
    special_group = "projectOwners"
  }

  access {
    role          = "READER"
    special_group = "projectReaders"
  }

  labels = {
    environment = "production"
    managed_by  = "terraform"
    purpose     = "billing_export"
  }

  lifecycle {
    ignore_changes = [access]
  }
}
