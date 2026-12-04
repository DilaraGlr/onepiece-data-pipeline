resource "google_cloudbuild_trigger" "onepiece_deploy" {
  name        = "onepiece-deploy-main"
  description = "Déploiement automatique du pipeline One Piece à chaque push sur main"
  location    = "europe-west1"

  filename = "cloudbuild.yaml"

  github {
    owner = "DilaraGlr"
    name  = "onepiece-data-pipeline"

    push {
      branch = "^main$"
    }
  }

  service_account = google_service_account.cloudbuild.id

  substitutions = {
    _BILLING_ACCOUNT_ID = var.billing_account_id
    _TF_STATE_BUCKET    = var.tf_state_bucket
    _IMAGES_BUCKET      = var.images_bucket_name
    _SOURCE_URL         = var.source_url
  }
}

resource "google_service_account" "cloudbuild" {
  account_id   = "sa-cloudbuild"
  display_name = "Service Account for Cloud Build"
  description  = "SA utilisé par Cloud Build pour builder et déployer"
}

resource "google_project_iam_member" "cloudbuild_artifactregistry" {
  project = var.project_id
  role    = "roles/artifactregistry.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_run" {
  project = var.project_id
  role    = "roles/run.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_bigquery" {
  project = var.project_id
  role    = "roles/bigquery.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_storage" {
  project = var.project_id
  role    = "roles/storage.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_custom_role" "secretmanager_metadata_manager" {
  role_id     = "secretmanager_metadata_manager"
  title       = "Secret Manager Metadata Manager"
  description = "Permet de créer/gérer secrets et IAM sans accès aux valeurs secrètes"

  permissions = [
    "secretmanager.secrets.create",
    "secretmanager.secrets.get",
    "secretmanager.secrets.update",
    "secretmanager.secrets.delete",
    "secretmanager.secrets.list",
    "secretmanager.secrets.setIamPolicy",
    "secretmanager.secrets.getIamPolicy",
  ]
}

resource "google_project_iam_member" "cloudbuild_secretmanager" {
  project = var.project_id
  role    = google_project_iam_custom_role.secretmanager_metadata_manager.id
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_scheduler" {
  project = var.project_id
  role    = "roles/cloudscheduler.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_workflows" {
  project = var.project_id
  role    = "roles/workflows.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_pubsub" {
  project = var.project_id
  role    = "roles/pubsub.editor"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_functions" {
  project = var.project_id
  role    = "roles/cloudfunctions.developer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_monitoring" {
  project = var.project_id
  role    = "roles/monitoring.editor"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_logging" {
  project = var.project_id
  role    = "roles/logging.configWriter"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_service_usage" {
  project = var.project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_role_viewer" {
  project = var.project_id
  role    = "roles/iam.roleViewer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

locals {
  execution_service_accounts = {
    scheduler     = google_service_account.scheduler.name
    workflow      = google_service_account.workflow.name
    job_scraper   = google_service_account.job_scraper.name
    job_ocr       = google_service_account.job_ocr.name
    job_nlp       = google_service_account.job_nlp.name
    dashboard     = google_service_account.dashboard.name
    budget_killer = google_service_account.budget_killer.name
  }

  management_service_accounts = {
    dataform = google_service_account.dataform.name
  }
}

resource "google_service_account_iam_member" "cloudbuild_admin" {
  for_each = merge(local.execution_service_accounts, local.management_service_accounts)

  service_account_id = each.value
  role               = "roles/iam.serviceAccountAdmin"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_service_account_iam_member" "cloudbuild_user" {
  for_each = local.execution_service_accounts

  service_account_id = each.value
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_service_account_iam_member" "cloudbuild_self_viewer" {
  service_account_id = google_service_account.cloudbuild.name
  role               = "roles/iam.serviceAccountViewer"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

resource "google_project_iam_member" "cloudbuild_iam_admin" {
  project = var.project_id
  role    = "roles/resourcemanager.projectIamAdmin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

output "cloudbuild_service_account" {
  description = "Service account utilisé par Cloud Build"
  value       = google_service_account.cloudbuild.email
}
