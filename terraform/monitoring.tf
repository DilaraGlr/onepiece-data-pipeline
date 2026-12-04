resource "google_monitoring_notification_channel" "email" {
  display_name = "Email Dilara"
  type         = "email"

  labels = {
    email_address = "guler.dilara2000@gmail.com"
  }

  enabled = true
}

resource "google_monitoring_alert_policy" "cloud_run_job_failure" {
  display_name = "Cloud Run Job Failure"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Cloud Run Job execution failed"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result=\"failed\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  notification_channels = [
    google_monitoring_notification_channel.email.id
  ]

  alert_strategy {
    auto_close = "86400s"
  }

  documentation {
    content = <<-EOT
    ## Cloud Run Job Failure Alert

    Une exécution de Cloud Run job a échoué.

    **Jobs surveillés:**
    - onepiece-scraper-job
    - ocr-pipeline-job
    - nlp-pipeline-job

    **Actions à prendre:**
    1. Vérifier les logs du job dans Cloud Logging
    2. Identifier la cause de l'échec (erreur API, timeout, permissions, etc.)
    3. Corriger le problème et relancer manuellement si nécessaire

    **Liens utiles:**
    - [Cloud Run Jobs Console](https://console.cloud.google.com/run/jobs?project=${var.project_id})
    - [Cloud Logging](https://console.cloud.google.com/logs?project=${var.project_id})
    EOT
  }
}

resource "google_logging_metric" "cloud_run_job_errors" {
  name   = "cloud_run_job_errors"
  filter = <<-EOT
    resource.type="cloud_run_job"
    severity>=ERROR
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key         = "job_name"
      value_type  = "STRING"
      description = "Nom du Cloud Run job"
    }

    labels {
      key         = "severity"
      value_type  = "STRING"
      description = "Niveau de sévérité du log"
    }

    display_name = "Cloud Run Job Errors"
  }

  label_extractors = {
    "job_name" = "EXTRACT(resource.labels.job_name)"
    "severity" = "EXTRACT(severity)"
  }
}

resource "google_logging_metric" "roi_des_pirates_mentions" {
  name   = "roi_des_pirates_mentions"
  filter = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="nlp-pipeline-job"
    (textPayload=~"roi des pirates" OR jsonPayload.message=~"roi des pirates")
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key         = "chapter_number"
      value_type  = "STRING"
      description = "Numéro du chapitre traité"
    }

    display_name = "Mentions Roi des Pirates"
  }

  label_extractors = {
    "chapter_number" = "EXTRACT(jsonPayload.chapter_number)"
  }
}

resource "google_logging_project_sink" "cloud_run_jobs_to_bigquery" {
  name        = "cloud-run-jobs-to-bigquery"
  destination = "bigquery.googleapis.com/projects/${var.project_id}/datasets/${google_bigquery_dataset.pipeline_logs.dataset_id}"

  filter = <<-EOT
    resource.type="cloud_run_job"
    (resource.labels.job_name="onepiece-scraper-job" OR
     resource.labels.job_name="ocr-pipeline-job" OR
     resource.labels.job_name="nlp-pipeline-job")
  EOT

  unique_writer_identity = true

  bigquery_options {
    use_partitioned_tables = true
  }
}

resource "google_bigquery_dataset_iam_member" "pipeline_logs_writer" {
  dataset_id = google_bigquery_dataset.pipeline_logs.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.cloud_run_jobs_to_bigquery.writer_identity
}

resource "google_cloud_run_service_iam_member" "dashboard_uptime_invoker" {
  location = google_cloud_run_v2_service.dashboard.location
  service  = google_cloud_run_v2_service.dashboard.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:service-${data.google_project.current.number}@gcp-sa-monitoring-notification.iam.gserviceaccount.com"
}

resource "google_monitoring_uptime_check_config" "dashboard" {
  provider = google-beta

  display_name = "Dashboard Uptime Check"
  timeout      = "30s"
  period       = "60s"

  http_check {
    path    = "/"
    port    = 443
    use_ssl = true

    service_agent_authentication {
      type = "OIDC_TOKEN"
    }
  }

  monitored_resource {
    type = "cloud_run_revision"
    labels = {
      project_id   = var.project_id
      location     = google_cloud_run_v2_service.dashboard.location
      service_name = google_cloud_run_v2_service.dashboard.name
    }
  }

  lifecycle {
    ignore_changes = [monitored_resource[0].labels]
  }

  depends_on = [google_cloud_run_service_iam_member.dashboard_uptime_invoker]
}

resource "google_monitoring_alert_policy" "dashboard_downtime" {
  display_name = "Dashboard Downtime Alert"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Dashboard indisponible"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.dashboard.uptime_check_id}\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 1

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["metric.label.check_id"]
      }
    }
  }

  notification_channels = [
    google_monitoring_notification_channel.email.id
  ]

  alert_strategy {
    auto_close = "86400s"
  }

  documentation {
    content = <<-EOT
    ## Dashboard Downtime Alert

    Le dashboard One Piece est indisponible depuis plus de 5 minutes.

    **URL:** ${google_cloud_run_v2_service.dashboard.uri}

    **Actions à prendre:**
    1. Vérifier les logs du service Cloud Run
    2. Vérifier que le service est bien déployé et qu'il a des instances running
    3. Tester manuellement l'URL dans un navigateur
    4. Vérifier les quotas et limites du projet

    **Liens utiles:**
    - [Cloud Run Dashboard Console](https://console.cloud.google.com/run/detail/europe-west1/onepiece-dashboard?project=${var.project_id})
    - [Cloud Logging](https://console.cloud.google.com/logs?project=${var.project_id})
    - [Uptime Checks](https://console.cloud.google.com/monitoring/uptime?project=${var.project_id})
    EOT
  }
}

resource "google_monitoring_dashboard" "pipeline" {
  dashboard_json = jsonencode({
    displayName = "One Piece Pipeline Dashboard"

    mosaicLayout = {
      columns = 12

      tiles = [
        {
          width  = 6
          height = 4
          xPos   = 0
          yPos   = 0

          widget = {
            title = "Exécutions de jobs - Succès"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"succeeded\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Exécutions/sec"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 6
          height = 4
          xPos   = 6
          yPos   = 0

          widget = {
            title = "Exécutions de jobs - Échecs"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"failed\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Échecs/sec"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 12
          height = 4
          xPos   = 0
          yPos   = 4

          widget = {
            title = "Logs d'erreur par job (severity >= ERROR)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"logging.googleapis.com/user/cloud_run_job_errors\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["metric.label.job_name", "metric.label.severity"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Erreurs/sec"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 12
          height = 3
          xPos   = 0
          yPos   = 8

          widget = {
            title = "Dashboard Uptime Check"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.dashboard.uptime_check_id}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_FRACTION_TRUE"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Disponibilité (%)"
                scale = "LINEAR"
              }
              thresholds = [
                {
                  value = 0.95
                },
                {
                  value = 0.99
                }
              ]
            }
          }
        },

        {
          width  = 6
          height = 2
          xPos   = 0
          yPos   = 11

          widget = {
            title = "Total exécutions (24h)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\""
                  aggregation = {
                    alignmentPeriod    = "86400s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_LINE"
              }
            }
          }
        },

        {
          width  = 6
          height = 2
          xPos   = 6
          yPos   = 11

          widget = {
            title = "Taux succès (24h)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"succeeded\""
                  aggregation = {
                    alignmentPeriod    = "86400s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_LINE"
              }
            }
          }
        },

        {
          width  = 12
          height = 4
          xPos   = 0
          yPos   = 13

          widget = {
            title = "Durée d'exécution des jobs"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/execution_time\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Durée (secondes)"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 12
          height = 4
          xPos   = 0
          yPos   = 17

          widget = {
            title = "Mentions 'roi des pirates' détectées par le NLP"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"logging.googleapis.com/user/roi_des_pirates_mentions\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["metric.label.chapter_number"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Mentions/sec"
                scale = "LINEAR"
              }
            }
          }
        }
      ]
    }
  })
}

resource "google_monitoring_dashboard" "weekly_summary" {
  dashboard_json = jsonencode({
    displayName = "One Piece - Santé du Run Hebdo"

    mosaicLayout = {
      columns = 12

      tiles = [
        {
          width  = 4
          height = 3
          xPos   = 0
          yPos   = 0

          widget = {
            title = "Scraper Job - Exécutions (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND resource.label.job_name=\"onepiece-scraper-job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                    groupByFields      = ["metric.label.result"]
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_BAR"
              }
            }
          }
        },

        {
          width  = 4
          height = 3
          xPos   = 4
          yPos   = 0

          widget = {
            title = "OCR Job - Exécutions (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND resource.label.job_name=\"ocr-pipeline-job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                    groupByFields      = ["metric.label.result"]
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_BAR"
              }
            }
          }
        },

        {
          width  = 4
          height = 3
          xPos   = 8
          yPos   = 0

          widget = {
            title = "NLP Job - Exécutions (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND resource.label.job_name=\"nlp-pipeline-job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                    groupByFields      = ["metric.label.result"]
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_BAR"
              }
            }
          }
        },

        {
          width  = 12
          height = 4
          xPos   = 0
          yPos   = 3

          widget = {
            title = "Durée moyenne d'exécution par job (7 derniers jours)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/execution_time\""
                      aggregation = {
                        alignmentPeriod    = "3600s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType   = "LINE"
                  targetAxis = "Y1"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Durée (secondes)"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 6
          height = 3
          xPos   = 0
          yPos   = 7

          widget = {
            title = "Erreurs OCR Job (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "metric.type=\"logging.googleapis.com/user/cloud_run_job_errors\" AND metric.label.job_name=\"ocr-pipeline-job\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_LINE"
              }
            }
          }
        },

        {
          width  = 6
          height = 3
          xPos   = 6
          yPos   = 7

          widget = {
            title = "Mentions 'roi des pirates' (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "metric.type=\"logging.googleapis.com/user/roi_des_pirates_mentions\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_LINE"
              }
            }
          }
        },

        {
          width  = 12
          height = 4
          xPos   = 0
          yPos   = 10

          widget = {
            title = "Exécutions: Succès vs Échecs (7 derniers jours)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"succeeded\""
                      aggregation = {
                        alignmentPeriod    = "3600s"
                        perSeriesAligner   = "ALIGN_SUM"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType       = "STACKED_AREA"
                  targetAxis     = "Y1"
                  legendTemplate = "$${resource.labels.job_name} - Succès"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"failed\""
                      aggregation = {
                        alignmentPeriod    = "3600s"
                        perSeriesAligner   = "ALIGN_SUM"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.job_name"]
                      }
                    }
                  }
                  plotType       = "STACKED_AREA"
                  targetAxis     = "Y1"
                  legendTemplate = "$${resource.labels.job_name} - Échecs"
                }
              ]
              timeshiftDuration = "0s"
              yAxis = {
                label = "Nombre d'exécutions"
                scale = "LINEAR"
              }
            }
          }
        },

        {
          width  = 12
          height = 3
          xPos   = 0
          yPos   = 14

          widget = {
            title = "Taux de succès global (7j)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_job\" AND metric.type=\"run.googleapis.com/job/completed_execution_count\" AND metric.label.result=\"succeeded\""
                  aggregation = {
                    alignmentPeriod    = "604800s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              sparkChartView = {
                sparkChartType = "SPARK_LINE"
              }
            }
          }
        }
      ]
    }
  })
}

output "notification_channel_email" {
  description = "ID du canal de notification email"
  value       = google_monitoring_notification_channel.email.id
}

output "alert_policy_job_failure" {
  description = "ID de la policy d'alerte pour les échecs de jobs"
  value       = google_monitoring_alert_policy.cloud_run_job_failure.id
}

output "log_metric_job_errors" {
  description = "Nom de la métrique log-based pour les erreurs de jobs"
  value       = google_logging_metric.cloud_run_job_errors.name
}

output "log_metric_roi_des_pirates" {
  description = "Nom de la métrique log-based pour les mentions 'roi des pirates'"
  value       = google_logging_metric.roi_des_pirates_mentions.name
}

output "uptime_check_dashboard" {
  description = "ID de l'uptime check pour le dashboard"
  value       = google_monitoring_uptime_check_config.dashboard.id
}

output "alert_policy_dashboard_downtime" {
  description = "ID de la policy d'alerte pour l'indisponibilité du dashboard"
  value       = google_monitoring_alert_policy.dashboard_downtime.id
}

output "log_sink_cloud_run_jobs" {
  description = "Nom du log sink pour exporter les logs des Cloud Run jobs vers BigQuery"
  value       = google_logging_project_sink.cloud_run_jobs_to_bigquery.name
}

output "monitoring_dashboard" {
  description = "ID du dashboard de monitoring du pipeline"
  value       = google_monitoring_dashboard.pipeline.id
}

output "monitoring_dashboard_weekly" {
  description = "ID du dashboard de résumé hebdomadaire"
  value       = google_monitoring_dashboard.weekly_summary.id
}

resource "google_logging_metric" "iam_privilege_escalation" {
  name   = "iam_privilege_escalation"
  filter = <<-EOT
    protoPayload.serviceName="cloudresourcemanager.googleapis.com"
    AND protoPayload.methodName="SetIamPolicy"
    AND (
      protoPayload.serviceData.policyDelta.bindingDeltas.role="roles/owner"
      OR protoPayload.serviceData.policyDelta.bindingDeltas.role="roles/editor"
      OR protoPayload.serviceData.policyDelta.bindingDeltas.role="roles/resourcemanager.projectIamAdmin"
    )
    AND protoPayload.serviceData.policyDelta.bindingDeltas.action="ADD"
  EOT

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key         = "principal"
      value_type  = "STRING"
      description = "Principal qui a effectué la modification IAM"
    }

    labels {
      key         = "role"
      value_type  = "STRING"
      description = "Rôle ajouté (owner, editor, ou projectIamAdmin)"
    }

    labels {
      key         = "member"
      value_type  = "STRING"
      description = "Nouveau membre auquel le rôle a été attribué"
    }

    display_name = "IAM Privilege Escalation Attempts"
  }

  label_extractors = {
    "principal" = "EXTRACT(protoPayload.authenticationInfo.principalEmail)"
    "role"      = "EXTRACT(protoPayload.serviceData.policyDelta.bindingDeltas.role)"
    "member"    = "EXTRACT(protoPayload.serviceData.policyDelta.bindingDeltas.member)"
  }
}

resource "google_monitoring_alert_policy" "iam_privilege_escalation" {
  display_name = "IAM Privilege Escalation Detected"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Rôle privilégié ajouté à un membre"

    condition_threshold {
      filter          = "resource.type=\"global\" AND metric.type=\"logging.googleapis.com/user/iam_privilege_escalation\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  notification_channels = [
    google_monitoring_notification_channel.email.id
  ]

  alert_strategy {
    auto_close = "604800s"
  }

  documentation {
    content = <<-EOT
    ## ALERTE SÉCURITÉ : Escalade de Privilèges IAM Détectée

    Un principal a ajouté un rôle privilégié (owner, editor, ou projectIamAdmin)
    à un membre du projet.

    **Rôles surveillés :**
    - roles/owner (contrôle total du projet)
    - roles/editor (modification de toutes les ressources)
    - roles/resourcemanager.projectIamAdmin (gestion des IAM bindings)

    **Actions à prendre IMMÉDIATEMENT :**

    1. **Identifier le changement :**
       - Aller dans Cloud Logging : https://console.cloud.google.com/logs?project=${var.project_id}
       - Filtrer sur : protoPayload.methodName="SetIamPolicy"
       - Vérifier le principal, le rôle, et le membre cible

    2. **Valider la légitimité :**
       - Est-ce une modification prévue par le pipeline Terraform CI/CD ?
       - Vérifier le commit Git correspondant dans DilaraGlr/onepiece-data-pipeline
       - Vérifier les Pull Requests récentes mergées sur main

    3. **Si NON AUTORISÉ - Révoquer immédiatement :**
       ```bash
       # Révoquer le binding IAM suspecte
       gcloud projects remove-iam-policy-binding ${var.project_id} \
         --member="MEMBER_FROM_LOGS" \
         --role="ROLE_FROM_LOGS"
       ```

    4. **Si le SA Cloud Build s'est auto-attribué un rôle :**
       - TRÈS SUSPECT : le code Terraform ne devrait jamais faire ça
       - Analyser les changements récents dans terraform/cloudbuild.tf
       - Vérifier l'intégrité du repository Git (commits non autorisés ?)
       - Considérer la révocation temporaire de roles/resourcemanager.projectIamAdmin
         au SA Cloud Build pendant l'investigation

    **Contexte :**
    Cette alerte compense le fait que le SA Cloud Build a roles/resourcemanager.projectIamAdmin
    (nécessaire pour gérer les IAM bindings des service accounts applicatifs).
    Voir terraform/cloudbuild.tf et terraform/iam_deny_policy.tf pour plus de détails.

    **Liens utiles :**
    - [IAM Audit Logs](https://console.cloud.google.com/logs?project=${var.project_id})
    - [IAM Policies](https://console.cloud.google.com/iam-admin/iam?project=${var.project_id})
    - [Cloud Build History](https://console.cloud.google.com/cloud-build/builds?project=${var.project_id})
    - [GitHub Repository](https://github.com/DilaraGlr/onepiece-data-pipeline)
    EOT
  }
}

resource "google_logging_metric" "data_freshness_stale" {
  name   = "data_freshness_stale"
  filter = <<-EOT
    resource.type="cloud_run_job"
    resource.labels.job_name="onepiece-scraper-job"
    jsonPayload.event="data_freshness_stale"
    severity="WARNING"
  EOT

  metric_descriptor {
    metric_kind  = "DELTA"
    value_type   = "INT64"
    unit         = "1"
    display_name = "Data Freshness Stale Events"
  }
}

resource "google_monitoring_alert_policy" "data_freshness" {
  display_name = "One Piece - Data Freshness Alert"
  combiner     = "OR"
  enabled      = true

  depends_on = [google_logging_metric.data_freshness_stale]

  conditions {
    display_name = "Aucun nouveau chapitre depuis 21+ jours"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_job\" AND metric.type=\"logging.googleapis.com/user/data_freshness_stale\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  notification_channels = [
    google_monitoring_notification_channel.email.id
  ]

  alert_strategy {
    auto_close = "604800s"
  }

  documentation {
    content = <<-EOT
    ## Alerte : Fraîcheur des données One Piece

    Aucun nouveau chapitre One Piece n'a été ingéré dans BigQuery depuis plus de 21 jours.

    **Causes possibles :**
    1. Le manga est en pause (Weekly Shōnen Jump break)
    2. Le scraper échoue silencieusement
    3. Le site source a changé sa structure HTML
    4. Le Cloud Scheduler n'a pas déclenché le workflow

    **Actions à prendre :**
    1. Vérifier si One Piece est en pause officielle (Shōnen Jump break)
    2. Vérifier manuellement le site source (variable source_url)
    3. Consulter les logs du scraper dans Cloud Logging
    4. Vérifier les exécutions du Cloud Workflow : https://console.cloud.google.com/workflows
    5. Lancer manuellement le workflow si nécessaire

    **Liens utiles :**
    - [Cloud Logging](https://console.cloud.google.com/logs?project=${var.project_id})
    - [Cloud Workflows](https://console.cloud.google.com/workflows?project=${var.project_id})
    - [BigQuery - onepiece.chapters](https://console.cloud.google.com/bigquery?project=${var.project_id}&ws=!1m5!1m4!4m3!1s${var.project_id}!2sonepiece!3schapters)
    EOT
  }
}

output "log_metric_iam_escalation" {
  description = "Nom de la métrique log-based pour les escalades de privilèges IAM"
  value       = google_logging_metric.iam_privilege_escalation.name
}

output "alert_policy_iam_escalation" {
  description = "ID de la policy d'alerte pour les escalades de privilèges IAM"
  value       = google_monitoring_alert_policy.iam_privilege_escalation.id
}

output "log_metric_data_freshness" {
  description = "Nom de la métrique log-based pour la fraîcheur des données"
  value       = google_logging_metric.data_freshness_stale.name
}

output "alert_policy_data_freshness" {
  description = "ID de la policy d'alerte pour la fraîcheur des données"
  value       = google_monitoring_alert_policy.data_freshness.id
}
