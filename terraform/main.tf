terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 4.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 5.18, < 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "google" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

resource "google_bigquery_dataset" "onepiece" {
  dataset_id = "onepiece"
  location   = "EU"

  labels = {
    app = "onepiece"
  }
}

resource "google_bigquery_dataset" "pipeline_logs" {
  dataset_id = "pipeline_logs"
  location   = "EU"

  labels = {
    app = "onepiece"
  }

  description = "Dataset pour stocker les logs des Cloud Run jobs du pipeline"
}

resource "google_bigquery_table" "chapters" {
  dataset_id          = google_bigquery_dataset.onepiece.dataset_id
  table_id            = "chapters"
  deletion_protection = false

  labels = {
    app = "onepiece"
  }

  schema = jsonencode([
    { name = "scraped_at", type = "TIMESTAMP" },
    { name = "chapter_number", type = "INTEGER" },
    { name = "source", type = "STRING" },
    { name = "language", type = "STRING" },
    { name = "url", type = "STRING" },
    { name = "image_count", type = "INTEGER" }
  ])
}

resource "google_bigquery_table" "dialogues" {
  dataset_id          = google_bigquery_dataset.onepiece.dataset_id
  table_id            = "dialogues"
  deletion_protection = true

  labels = {
    app = "onepiece"
  }

  time_partitioning {
    type  = "DAY"
    field = "processed_at"
  }

  clustering = ["chapter_number"]

  schema = jsonencode([
    { name = "chapter_number", type = "INTEGER" },
    { name = "page_number", type = "INTEGER" },
    { name = "image_url", type = "STRING" },
    { name = "gcs_path", type = "STRING" },
    { name = "extracted_text", type = "STRING" },
    { name = "processed_at", type = "TIMESTAMP" }
  ])
}

resource "google_bigquery_table" "speakers" {
  dataset_id          = google_bigquery_dataset.onepiece.dataset_id
  table_id            = "speakers"
  deletion_protection = false

  labels = {
    app = "onepiece"
  }

  schema = jsonencode([
    { name = "chapter_number", type = "INTEGER" },
    { name = "page_number", type = "INTEGER" },
    { name = "speaker", type = "STRING" },
    { name = "phrase", type = "STRING" },
    { name = "luffy_says_it", type = "BOOLEAN" },
    { name = "about_luffy", type = "BOOLEAN" }
  ])
}

resource "google_bigquery_table" "failed_pages" {
  dataset_id          = google_bigquery_dataset.onepiece.dataset_id
  table_id            = "failed_pages"
  deletion_protection = true

  labels = {
    app = "onepiece"
  }

  schema = jsonencode([
    { name = "chapter_number", type = "INTEGER" },
    { name = "page_number", type = "INTEGER" },
    { name = "pipeline_step", type = "STRING" },
    { name = "error_type", type = "STRING" },
    { name = "error_message", type = "STRING" },
    { name = "source_url", type = "STRING" },
    { name = "failed_at", type = "TIMESTAMP" }
  ])
}

resource "google_storage_bucket" "manga_images" {
  name          = var.images_bucket_name
  location      = var.region
  force_destroy = false

  labels = {
    app = "onepiece"
  }

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
  }

  lifecycle_rule {
    condition {
      age = 90
    }
    action {
      type          = "SetStorageClass"
      storage_class = "COLDLINE"
    }
  }
}

resource "google_secret_manager_secret" "anthropic_api_key" {
  secret_id = "anthropic-api-key"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret" "gemini_api_key" {
  secret_id = "gemini-api-key"

  replication {
    auto {}
  }
}

resource "google_artifact_registry_repository" "onepiece_repo" {
  location      = var.region
  repository_id = "onepiece-repo"
  format        = "DOCKER"
}

resource "google_cloud_run_v2_job" "scraper" {
  name     = "onepiece-scraper-job"
  location = var.region

  labels = {
    app = "onepiece"
  }

  template {
    template {
      service_account = google_service_account.job_scraper.email

      containers {
        image = "europe-west1-docker.pkg.dev/${var.project_id}/onepiece-repo/scraper:${var.image_tag}"

        env {
          name  = "CHAPTER_LIMIT"
          value = var.chapter_limit
        }

        env {
          name  = "PROJECT_ID"
          value = var.project_id
        }

        env {
          name  = "BUCKET_NAME"
          value = var.images_bucket_name
        }

        env {
          name  = "SOURCE_URL"
          value = var.source_url
        }

        env {
          name  = "PIPELINE_MODE"
          value = "scraper"
        }
      }
      timeout = "3600s"
    }
  }
}

resource "google_cloud_run_v2_job" "ocr" {
  name     = "ocr-pipeline-job"
  location = var.region

  labels = {
    app = "onepiece"
  }

  template {
    template {
      service_account = google_service_account.job_ocr.email

      containers {
        image = "europe-west1-docker.pkg.dev/${var.project_id}/onepiece-repo/scraper:${var.image_tag}"

        env {
          name  = "PIPELINE_MODE"
          value = "ocr"
        }

        env {
          name  = "PROJECT_ID"
          value = var.project_id
        }

        env {
          name  = "BUCKET_NAME"
          value = var.images_bucket_name
        }

        env {
          name  = "SOURCE_URL"
          value = var.source_url
        }
      }
      timeout = "86400s"
    }
  }
}

resource "google_cloud_run_v2_job" "nlp" {
  name     = "nlp-pipeline-job"
  location = var.region

  labels = {
    app = "onepiece"
  }

  template {
    template {
      service_account = google_service_account.job_nlp.email

      containers {
        image = "europe-west1-docker.pkg.dev/${var.project_id}/onepiece-repo/nlp-pipeline:${var.image_tag}"

        env {
          name  = "PROJECT_ID"
          value = var.project_id
        }

        env {
          name  = "BUCKET_NAME"
          value = var.images_bucket_name
        }
      }
      timeout = "86400s"
    }
  }
}

resource "google_cloud_run_v2_service" "dashboard" {
  name     = "onepiece-dashboard"
  location = var.region

  labels = {
    app = "onepiece"
  }

  template {
    service_account = google_service_account.dashboard.email

    containers {
      image = "europe-west1-docker.pkg.dev/${var.project_id}/onepiece-repo/dashboard:${var.image_tag}"

      ports {
        container_port = 8080
      }

      env {
        name  = "PROJECT_ID"
        value = var.project_id
      }

      resources {
        limits = {
          memory = "512Mi"
          cpu    = "1"
        }
      }
    }

    scaling {
      min_instance_count = 0
      max_instance_count = 10
    }
  }

  traffic {
    type    = "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST"
    percent = 100
  }
}

resource "google_cloud_run_service_iam_member" "dashboard_restricted" {
  location = google_cloud_run_v2_service.dashboard.location
  service  = google_cloud_run_v2_service.dashboard.name
  role     = "roles/run.invoker"
  member   = "user:guler.dilara2000@gmail.com"
}

resource "google_cloud_scheduler_job" "weekly" {
  name     = "onepiece-scheduler"
  schedule = "0 9 * * 1"
  region   = var.region

  http_target {
    http_method = "POST"
    uri         = "https://workflowexecutions.googleapis.com/v1/projects/${var.project_id}/locations/${var.region}/workflows/onepiece-workflow/executions"

    oauth_token {
      service_account_email = google_service_account.scheduler.email
    }
  }
}