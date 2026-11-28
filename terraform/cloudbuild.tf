# ============================================================
# CLOUD BUILD - CI/CD AUTOMATION
# ============================================================
# Ce fichier configure l'automatisation du déploiement via Cloud Build
# Déclenché à chaque git push sur la branche main du repo GitHub
#
# Architecture :
# git push main → GitHub → Cloud Build Trigger → cloudbuild.yaml
#   → Build Docker images → Push to Artifact Registry → Terraform apply
# ============================================================

# ============================================================
# CLOUD BUILD TRIGGER
# ============================================================
# Déclenche automatiquement le build à chaque push sur main
#
# ⚠️ CRÉATION MANUELLE REQUISE :
# Le repository GitHub est connecté via GitHub App (ancienne méthode)
# qui n'est pas directement supportée par Terraform.
#
# Pour créer le trigger manuellement :
# 1. Aller sur : https://console.cloud.google.com/cloud-build/triggers?project=YOUR_PROJECT_ID
# 2. Cliquer "CREATE TRIGGER"
# 3. Nom : onepiece-deploy-main
# 4. Event : Push to a branch
# 5. Repository : DilaraGlr/onepiece-pipeline (déjà connecté)
# 6. Branch : ^main$
# 7. Configuration : Cloud Build configuration file (YAML or JSON)
# 8. Location : Repository / cloudbuild.yaml
# 9. Cliquer "CREATE"
#
# Pour importer ensuite dans Terraform (optionnel) :
# terraform import google_cloudbuild_trigger.onepiece_deploy projects/YOUR_PROJECT_ID/locations/global/triggers/TRIGGER_ID

# ============================================================
# CLOUD BUILD TRIGGER - DÉPLOIEMENT AUTOMATIQUE
# ============================================================
# Trigger 1ère génération (connexion GitHub App existante)
# La connexion GitHub App ne peut pas être créée par Terraform
# (limitation GCP), mais le trigger lui-même est géré en IaC.
#
# Import du trigger existant :
# terraform import google_cloudbuild_trigger.onepiece_deploy \
#   projects/YOUR_PROJECT_ID/locations/europe-west1/triggers/e68773e5-aa26-42b9-bb35-8ca5a3c15638

resource "google_cloudbuild_trigger" "onepiece_deploy" {
  # Identité du trigger
  name        = "onepiece-deploy-main"
  description = "Déploiement automatique du pipeline One Piece à chaque push sur main"
  location    = "europe-west1"  # ⚠️ CRITIQUE : trigger régional, pas global

  # Fichier de configuration Cloud Build
  filename = "cloudbuild.yaml"

  # Configuration GitHub 1ère génération
  # Pointe vers une connexion GitHub App existante (créée manuellement)
  github {
    owner = "DilaraGlr"
    name  = "onepiece-pipeline"

    # Déclenche sur push vers la branche main
    push {
      branch = "^main$"
    }
  }

  # Service Account dédié pour les builds
  # Référence le SA créé dans ce même fichier (ligne 55)
  service_account = google_service_account.cloudbuild.id

  # Substitutions personnalisées pour cloudbuild.yaml
  # Variable utilisée dans terraform apply (étape 8 du cloudbuild.yaml)
  substitutions = {
    _BILLING_ACCOUNT_ID = var.billing_account_id
  }
}

# ============================================================
# SERVICE ACCOUNT CLOUD BUILD
# ============================================================
# Service account dédié pour Cloud Build (au lieu du SA système)
#
# Ce compte a besoin de permissions spécifiques pour :
# 1. Pusher les images Docker vers Artifact Registry
# 2. Déployer sur Cloud Run
# 3. Agir en tant que les service accounts des jobs
# 4. Lire/écrire le state Terraform dans GCS
# 5. Écrire les logs de build
# ============================================================

resource "google_service_account" "cloudbuild" {
  account_id   = "sa-cloudbuild"
  display_name = "Service Account for Cloud Build"
  description  = "SA utilisé par Cloud Build pour builder et déployer"
}

# ============================================================
# PERMISSIONS CLOUD BUILD - RÔLES PRÉCIS
# ============================================================
# Le SA Cloud Build utilise des rôles prédéfinis précis pour chaque service
# géré par Terraform, conformément au principe de moindre privilège (chapitre 2).
#
# Ce SA est utilisé UNIQUEMENT par le pipeline Cloud Build automatisé (jamais
# par un humain), ce qui limite les risques liés à ces permissions.

# ============================================================
# ARTIFACT REGISTRY
# ============================================================
# Nécessaire pour : cloudbuild.yaml étapes 1-6 (build et push des 3 images Docker)
# Permet de créer le repository onepiece-repo et pusher les images
resource "google_project_iam_member" "cloudbuild_artifactregistry" {
  project = var.project_id
  role    = "roles/artifactregistry.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# CLOUD RUN
# ============================================================
# Nécessaire pour : terraform apply sur google_cloud_run_v2_job (scraper, ocr, nlp)
# et google_cloud_run_v2_service (dashboard)
# Permet de créer, modifier, déployer les jobs et services Cloud Run
resource "google_project_iam_member" "cloudbuild_run" {
  project = var.project_id
  role    = "roles/run.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# BIGQUERY
# ============================================================
# Nécessaire pour : terraform apply sur google_bigquery_dataset (onepiece, pipeline_logs,
# billing_export) et google_bigquery_table (chapters, dialogues, speakers)
# Permet de créer et gérer les datasets et tables BigQuery
resource "google_project_iam_member" "cloudbuild_bigquery" {
  project = var.project_id
  role    = "roles/bigquery.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# GOOGLE CLOUD STORAGE
# ============================================================
# Nécessaire pour : terraform apply sur google_storage_bucket (manga_images,
# functions_source) et google_storage_bucket_object (budget_killer_zip)
# Permet de créer et gérer les buckets applicatifs
# NOTE : storage.buckets.create (nécessaire pour créer des buckets) n'est disponible
# que dans roles/storage.admin au niveau projet (pas de rôle prédéfini plus restreint)
resource "google_project_iam_member" "cloudbuild_storage" {
  project = var.project_id
  role    = "roles/storage.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# SECRET MANAGER
# ============================================================
# Custom role restreint pour la gestion des secrets (metadata uniquement)
# MOINDRE PRIVILÈGE (Chapitre 2) :
# - Permet de créer/gérer la structure des secrets (nom, réplication, labels, IAM)
# - INTERDIT explicitement l'accès aux valeurs secrètes :
#   * secretmanager.versions.add (créer versions avec valeur) → EXCLUS
#   * secretmanager.versions.access (lire valeur) → EXCLUS
#   * secretmanager.versions.destroy (détruire versions) → EXCLUS
# - Justification : l'audit a prouvé que sa-cloudbuild ne fait QUE des
#   opérations Terraform sur la metadata, jamais de lecture/écriture de valeurs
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

# Nécessaire pour : terraform apply sur google_secret_manager_secret (anthropic-api-key,
# gemini-api-key) et google_secret_manager_secret_iam_member (service_accounts.tf)
# Permet de créer les secrets (metadata uniquement, pas d'accès aux valeurs secrètes)
resource "google_project_iam_member" "cloudbuild_secretmanager" {
  project = var.project_id
  role    = google_project_iam_custom_role.secretmanager_metadata_manager.id
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# CLOUD SCHEDULER
# ============================================================
# Nécessaire pour : terraform apply sur google_cloud_scheduler_job (onepiece-scheduler)
# Permet de créer et gérer le scheduler hebdomadaire
resource "google_project_iam_member" "cloudbuild_scheduler" {
  project = var.project_id
  role    = "roles/cloudscheduler.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# CLOUD WORKFLOWS
# ============================================================
# Nécessaire pour : terraform apply sur google_workflows_workflow (onepiece-workflow)
# Permet de créer et déployer le workflow d'orchestration
resource "google_project_iam_member" "cloudbuild_workflows" {
  project = var.project_id
  role    = "roles/workflows.admin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# PUB/SUB
# ============================================================
# Nécessaire pour : terraform apply sur google_pubsub_topic.budget_alerts
# et google_pubsub_subscription.budget_alerts_sub (terraform/budget.tf)
# Permet de créer les topics et subscriptions Pub/Sub
# roles/pubsub.editor suffit (pas besoin de .admin car on ne gère pas l'IAM sur les topics)
resource "google_project_iam_member" "cloudbuild_pubsub" {
  project = var.project_id
  role    = "roles/pubsub.editor"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# CLOUD FUNCTIONS
# ============================================================
# Nécessaire pour : terraform apply sur google_cloudfunctions2_function.budget_killer
# (terraform/budget.tf)
# Permet de créer et déployer la Cloud Function v2
# roles/cloudfunctions.developer suffit (l'IAM sur le service Cloud Run de la fonction
# est géré par roles/run.admin, pas par cloudfunctions)
resource "google_project_iam_member" "cloudbuild_functions" {
  project = var.project_id
  role    = "roles/cloudfunctions.developer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# MONITORING
# ============================================================
# Nécessaire pour : terraform apply sur google_monitoring_notification_channel,
# google_monitoring_alert_policy, google_monitoring_uptime_check_config,
# google_monitoring_dashboard (terraform/monitoring.tf)
# Permet de créer et gérer les alertes et dashboards de monitoring
# roles/monitoring.editor suffit (pas de gestion IAM sur les ressources monitoring)
resource "google_project_iam_member" "cloudbuild_monitoring" {
  project = var.project_id
  role    = "roles/monitoring.editor"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# LOGGING
# ============================================================
# Nécessaire pour : terraform apply sur google_logging_metric (cloud_run_job_errors,
# roi_des_pirates_mentions) et google_logging_project_sink (cloud_run_jobs_to_bigquery,
# audit_logs_to_bigquery) dans terraform/monitoring.tf et terraform/audit.tf
# Permet de créer et gérer les log sinks et métriques log-based
# roles/logging.configWriter suffit (crée sinks et métriques ; l'IAM sur les datasets
# BigQuery cibles est géré via roles/resourcemanager.projectIamAdmin)
resource "google_project_iam_member" "cloudbuild_logging" {
  project = var.project_id
  role    = "roles/logging.configWriter"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# Nécessaire pour : écrire les logs des étapes Cloud Build dans Cloud Logging
# Permet au SA Cloud Build d'écrire les logs de terraform apply, docker build, etc.
# Sans ce rôle, les logs ne sont pas accessibles et le debugging est impossible
resource "google_project_iam_member" "cloudbuild_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# SERVICE USAGE & IAM ROLES
# ============================================================
# Nécessaire pour : terraform refresh sur les ressources Storage Buckets et custom IAM roles
# CONTEXTE : user_project_override = true dans provider.tf envoie les requêtes API avec
# le projet comme quota project, nécessitant serviceusage.services.use pour vérifier
# que l'API est activée. Terraform refresh lit TOUTES les ressources du state, même
# celles non modifiées (google_storage_bucket.manga_images, google_storage_bucket.functions_source,
# google_project_iam_custom_role.secretmanager_metadata_manager).
resource "google_project_iam_member" "cloudbuild_service_usage" {
  project = var.project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# Nécessaire pour : terraform refresh sur google_project_iam_custom_role.secretmanager_metadata_manager
# Permet à Cloud Build de lire les custom IAM roles (iam.roles.get)
# LIMITATION : roles/iam.roleViewer est en lecture seule. Toute modification du custom role
# secretmanager_metadata_manager (ajout/retrait de permissions) doit être appliquée EN LOCAL
# avec un compte ayant roles/iam.roleAdmin, puis committée. Cloud Build ne peut que lire.
resource "google_project_iam_member" "cloudbuild_role_viewer" {
  project = var.project_id
  role    = "roles/iam.roleViewer"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# SERVICE ACCOUNTS - CRÉATION
# ============================================================
# Nécessaire pour : terraform apply sur google_service_account et leurs bindings IAM
# Permet à Cloud Build de créer et gérer UNIQUEMENT les service accounts du pipeline One Piece
# MOINDRE PRIVILÈGE : Accorde admin sur chaque SA individuellement (pas au niveau projet)
#
# IMPORTANT : La CRÉATION d'un NOUVEAU service account nécessite une permission
# au niveau projet (iam.serviceAccounts.create). Si vous ajoutez un nouveau SA,
# exécutez cette commande en local UNE SEULE FOIS :
#   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID \
#     --member="serviceAccount:sa-cloudbuild@YOUR_PROJECT_ID.iam.gserviceaccount.com" \
#     --role="roles/iam.serviceAccountCreator" \
#     --condition=None
# Puis révoquez cette permission immédiatement après le terraform apply.

locals {
  # Service accounts d'exécution (nécessitent actAs pour Cloud Run/Functions)
  execution_service_accounts = {
    scheduler      = google_service_account.scheduler.name
    workflow       = google_service_account.workflow.name
    job_scraper    = google_service_account.job_scraper.name
    job_ocr        = google_service_account.job_ocr.name
    job_nlp        = google_service_account.job_nlp.name
    dashboard      = google_service_account.dashboard.name
    budget_killer  = google_service_account.budget_killer.name
  }

  # Service accounts de gestion (pas besoin d'actAs)
  management_service_accounts = {
    dataform   = google_service_account.dataform.name
  }
}

# roles/iam.serviceAccountAdmin par SA (lecture, modification, delete, setIamPolicy)
resource "google_service_account_iam_member" "cloudbuild_admin" {
  for_each = merge(local.execution_service_accounts, local.management_service_accounts)

  service_account_id = each.value
  role               = "roles/iam.serviceAccountAdmin"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# roles/iam.serviceAccountUser par SA d'exécution (actAs pour Cloud Run/Functions)
resource "google_service_account_iam_member" "cloudbuild_user" {
  for_each = local.execution_service_accounts

  service_account_id = each.value
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# roles/iam.serviceAccountViewer sur sa-cloudbuild lui-même (lecture seule)
resource "google_service_account_iam_member" "cloudbuild_self_viewer" {
  service_account_id = google_service_account.cloudbuild.name
  role               = "roles/iam.serviceAccountViewer"
  member             = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# IAM BINDINGS - GESTION DES PERMISSIONS DES SERVICE ACCOUNTS
# ============================================================
# Nécessaire pour : terraform apply sur google_project_iam_member et google_*_iam_member
# définis dans service_accounts.tf, budget.tf, monitoring.tf, audit.tf
# Permet de donner des rôles AUX service accounts (ex: bigquery.dataEditor au SA scraper)
# et de gérer les IAM bindings sur les ressources (buckets GCS, secrets, datasets BigQuery)
#
# LIMITATION TECHNIQUE DES CONDITIONS IAM :
# Il est IMPOSSIBLE de restreindre ce rôle pour qu'il ne puisse créer des bindings que
# pour certains membres (ex: uniquement les SA avec préfixe sa-). Les conditions IAM
# permettent de filtrer sur resource.* (la ressource affectée) mais PAS sur le membre
# cible du binding IAM. GCP ne fournit pas d'attribut request.member ou equivalent.
#
# CONSÉQUENCE : Le SA Cloud Build peut techniquement donner n'importe quel rôle à
# n'importe quel membre (y compris à lui-même ou à un compte externe).
#
# MITIGATIONS (chapitre 2 - moindre privilège) :
# 1. Ce SA est utilisé UNIQUEMENT par Cloud Build (pas par des humains)
# 2. Les builds sont déclenchés uniquement sur push main (code reviewé via PR)
# 3. Branch protection rules GitHub : require PR review avant merge sur main
# 4. Audit logs activés (audit.tf) pour tracer toutes les modifications IAM
# 5. Alternative rejetée : créer les bindings IAM manuellement (hors Terraform)
#    casse le principe "Infrastructure as Code"
resource "google_project_iam_member" "cloudbuild_iam_admin" {
  project = var.project_id
  role    = "roles/resourcemanager.projectIamAdmin"
  member  = "serviceAccount:${google_service_account.cloudbuild.email}"
}

# ============================================================
# OUTPUTS
# ============================================================

# Outputs commentés car le trigger est créé manuellement
# output "cloudbuild_trigger_name" {
#   description = "Nom du trigger Cloud Build"
#   value       = google_cloudbuild_trigger.onepiece_deploy.name
# }

# output "cloudbuild_trigger_id" {
#   description = "ID du trigger Cloud Build"
#   value       = google_cloudbuild_trigger.onepiece_deploy.trigger_id
# }

output "cloudbuild_service_account" {
  description = "Service account utilisé par Cloud Build"
  value       = google_service_account.cloudbuild.email
}

# ============================================================
# DOCUMENTATION
# ============================================================

# Comment voir les builds Cloud Build ?
#
# 1. Via la console GCP :
#    https://console.cloud.google.com/cloud-build/builds?project=YOUR_PROJECT_ID
#
# 2. Via gcloud CLI :
#    gcloud builds list --limit=10
#    gcloud builds log <BUILD_ID>
#
# 3. Déclencher un build manuellement :
#    gcloud builds triggers run onepiece-deploy-main --branch=main
#
# Comment connecter le repo GitHub ?
#
# 1. Aller sur : https://console.cloud.google.com/cloud-build/triggers
# 2. Cliquer "Connect Repository"
# 3. Sélectionner "GitHub (Cloud Build GitHub App)"
# 4. Autoriser l'accès au repo DilaraGlr/onepiece-pipeline
# 5. Le trigger sera automatiquement créé par Terraform après
#
# Sécurité :
# - Le SA Cloud Build a des permissions larges (admin sur plusieurs services)
# - C'est acceptable car il n'est utilisé QUE par Cloud Build (pas par des humains)
# - Les builds sont déclenchés uniquement sur push main (code reviewé)
# - Pour renforcer : utiliser des branch protection rules sur GitHub (require PR review)
