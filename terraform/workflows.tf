resource "google_workflows_workflow" "onepiece" {
  name        = "onepiece-workflow"
  region      = var.region
  description = "Orchestre l'execution sequentielle: Scraper -> OCR -> NLP"

  service_account = google_service_account.workflow.email

  source_contents = replace(
    replace(file("${path.module}/../scraper/workflow.yaml"), "YOUR_PROJECT_ID", var.project_id),
    "YOUR_IMAGES_BUCKET", var.images_bucket_name
  )

  depends_on = [
    google_service_account.workflow,
    google_cloud_run_v2_job.scraper,
    google_cloud_run_v2_job.ocr,
    google_cloud_run_v2_job.nlp,
    google_project_iam_member.workflow_run_invoker
  ]
}

output "workflow_name" {
  description = "Nom du workflow"
  value       = google_workflows_workflow.onepiece.name
}

output "workflow_url" {
  description = "URL pour déclencher le workflow manuellement"
  value       = "https://console.cloud.google.com/workflows/workflow/${var.region}/${google_workflows_workflow.onepiece.name}?project=${var.project_id}"
}
