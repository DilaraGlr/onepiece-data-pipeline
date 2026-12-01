resource "google_service_account" "scheduler" {
  account_id   = "sa-scheduler"
  display_name = "SA du Cloud Scheduler One Piece"
  description  = "Declenche le workflow"
}

resource "google_project_iam_member" "scheduler_workflow_invoker" {
  project = var.project_id
  role    = "roles/workflows.invoker"
  member  = "serviceAccount:${google_service_account.scheduler.email}"
}


resource "google_service_account" "workflow" {
  account_id   = "sa-workflow"
  display_name = "SA du Workflow One Piece"
  description  = "Orchestre les jobs Cloud Run"
}

resource "google_project_iam_member" "workflow_run_invoker" {
  project = var.project_id
  role    = "roles/run.invoker"
  member  = "serviceAccount:${google_service_account.workflow.email}"
}

resource "google_project_iam_member" "workflow_run_viewer" {
  project = var.project_id
  role    = "roles/run.viewer"
  member  = "serviceAccount:${google_service_account.workflow.email}"
}

resource "google_project_iam_member" "workflow_logging_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.workflow.email}"
}

resource "google_storage_bucket_iam_member" "workflow_manga_images" {
  bucket = google_storage_bucket.manga_images.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.workflow.email}"
}


resource "google_service_account" "job_scraper" {
  account_id   = "sa-job-scraper"
  display_name = "SA du job Scraper One Piece"
  description  = "Scraper - acces BigQuery et GCS"
}

resource "google_bigquery_dataset_iam_member" "job_scraper_onepiece_editor" {
  dataset_id = google_bigquery_dataset.onepiece.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.job_scraper.email}"
}

resource "google_project_iam_member" "job_scraper_bq_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.job_scraper.email}"
}

resource "google_storage_bucket_iam_member" "job_scraper_manga_images" {
  bucket = google_storage_bucket.manga_images.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.job_scraper.email}"
}


resource "google_service_account" "job_ocr" {
  account_id   = "sa-job-ocr"
  display_name = "SA du job OCR One Piece"
  description  = "OCR - acces BigQuery et GCS"
}

resource "google_bigquery_dataset_iam_member" "job_ocr_onepiece_editor" {
  dataset_id = google_bigquery_dataset.onepiece.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.job_ocr.email}"
}

resource "google_project_iam_member" "job_ocr_bq_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.job_ocr.email}"
}

resource "google_storage_bucket_iam_member" "job_ocr_manga_images" {
  bucket = google_storage_bucket.manga_images.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.job_ocr.email}"
}


resource "google_service_account" "job_nlp" {
  account_id   = "sa-job-nlp"
  display_name = "SA du job NLP One Piece"
  description  = "Pipeline NLP - acces BigQuery et secret Anthropic"
}

resource "google_bigquery_dataset_iam_member" "job_nlp_onepiece_editor" {
  dataset_id = google_bigquery_dataset.onepiece.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.job_nlp.email}"
}

resource "google_project_iam_member" "job_nlp_bq_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.job_nlp.email}"
}

resource "google_secret_manager_secret_iam_member" "job_nlp_anthropic_access" {
  secret_id = google_secret_manager_secret.anthropic_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.job_nlp.email}"
}


resource "google_service_account" "dashboard" {
  account_id   = "sa-dashboard"
  display_name = "SA du Dashboard One Piece"
  description  = "Dashboard - lecture seule BigQuery"
}

resource "google_project_iam_member" "dashboard_bq_viewer" {
  project = var.project_id
  role    = "roles/bigquery.dataViewer"
  member  = "serviceAccount:${google_service_account.dashboard.email}"
}

resource "google_project_iam_member" "dashboard_bq_job_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.dashboard.email}"
}


resource "google_service_account" "budget_killer" {
  account_id   = "sa-budget-killer"
  display_name = "Service Account for Budget Killer Function"
  description  = "Detache la facturation quand le budget atteint 100%"
}

resource "google_project_iam_member" "budget_killer_billing_manager" {
  project = var.project_id
  role    = "roles/billing.projectManager"
  member  = "serviceAccount:${google_service_account.budget_killer.email}"
}
