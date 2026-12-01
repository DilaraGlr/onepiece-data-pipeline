resource "google_pubsub_topic" "budget_alerts" {
  name = "budget-alerts"
}

resource "google_pubsub_subscription" "budget_alerts_sub" {
  name  = "budget-alerts-subscription"
  topic = google_pubsub_topic.budget_alerts.name

  message_retention_duration = "604800s"

  ack_deadline_seconds = 10
}

data "google_project" "current" {
  project_id = var.project_id
}

resource "google_storage_bucket" "functions_source" {
  name          = "${var.project_id}-functions-source"
  location      = var.region
  force_destroy = true

  labels = {
    app = "onepiece"
  }

  uniform_bucket_level_access = true
}

data "archive_file" "budget_killer_source" {
  type        = "zip"
  source_dir  = "${path.module}/../functions/kill-billing"
  output_path = "${path.module}/../functions/kill-billing.zip"
}

resource "google_storage_bucket_object" "budget_killer_zip" {
  name   = "kill-billing-${data.archive_file.budget_killer_source.output_md5}.zip"
  bucket = google_storage_bucket.functions_source.name
  source = data.archive_file.budget_killer_source.output_path
}

resource "google_cloudfunctions2_function" "budget_killer" {
  name        = "budget-killer"
  location    = var.region
  description = "Detache la facturation du projet quand le budget atteint 100%"

  build_config {
    runtime     = "python312"
    entry_point = "stop_billing"

    source {
      storage_source {
        bucket = google_storage_bucket.functions_source.name
        object = google_storage_bucket_object.budget_killer_zip.name
      }
    }
  }

  service_config {
    max_instance_count = 1
    available_memory   = "256M"
    timeout_seconds    = 60

    service_account_email = google_service_account.budget_killer.email

    environment_variables = {
      GCP_PROJECT = var.project_id
    }
  }

  event_trigger {
    trigger_region        = var.region
    event_type            = "google.cloud.pubsub.topic.v1.messagePublished"
    pubsub_topic          = google_pubsub_topic.budget_alerts.id
    retry_policy          = "RETRY_POLICY_RETRY"
    service_account_email = google_service_account.budget_killer.email
  }

  labels = {
    app = "onepiece"
  }
}

resource "google_cloud_run_service_iam_member" "budget_killer_invoker" {
  location = google_cloudfunctions2_function.budget_killer.location
  service  = google_cloudfunctions2_function.budget_killer.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.budget_killer.email}"
}
