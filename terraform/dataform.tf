resource "google_dataform_repository" "onepiece_transformations" {
  provider = google-beta

  name   = "onepiece-transformations"
  region = var.region

  workspace_compilation_overrides {
    default_database = var.project_id
    schema_suffix    = "_dev"
  }

}

resource "google_bigquery_dataset" "dataform_assertions" {
  dataset_id = "dataform_assertions"
  location   = "EU"

  labels = {
    app = "onepiece"
  }

  description = "Dataset pour stocker les assertions de qualité Dataform (unicité, non-nullité, etc.)"
}

resource "google_service_account" "dataform" {
  account_id   = "sa-dataform"
  display_name = "Service Account pour Dataform (transformations SQL)"
  description  = "Exécute les workflows Dataform : transformations SQL sur BigQuery"
}

resource "google_bigquery_dataset_iam_member" "dataform_onepiece_editor" {
  dataset_id = google_bigquery_dataset.onepiece.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.dataform.email}"
}

resource "google_bigquery_dataset_iam_member" "dataform_assertions_editor" {
  dataset_id = google_bigquery_dataset.dataform_assertions.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.dataform.email}"
}

resource "google_project_iam_member" "dataform_bq_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.dataform.email}"
}

resource "google_bigquery_dataset" "onepiece_dev" {
  dataset_id = "onepiece_dev"
  location   = "EU"

  labels = {
    app = "onepiece"
    env = "dev"
  }

  description = "Dataset de développement pour tester les transformations Dataform (suffix _dev)"
}

resource "google_bigquery_dataset" "dataform_assertions_dev" {
  dataset_id = "dataform_assertions_dev"
  location   = "EU"

  labels = {
    app = "onepiece"
    env = "dev"
  }

  description = "Dataset de développement pour les assertions de qualité Dataform (suffix _dev)"
}

resource "google_bigquery_dataset_iam_member" "dataform_onepiece_dev_editor" {
  dataset_id = google_bigquery_dataset.onepiece_dev.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.dataform.email}"
}

resource "google_bigquery_dataset_iam_member" "dataform_assertions_dev_editor" {
  dataset_id = google_bigquery_dataset.dataform_assertions_dev.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.dataform.email}"
}
