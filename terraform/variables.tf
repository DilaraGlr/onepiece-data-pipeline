variable "project_id" {
  description = "L'identifiant du projet Google Cloud"
  type        = string
  default     = "YOUR_PROJECT_ID"
}

variable "project_number" {
  description = "Le numéro du projet Google Cloud"
  type        = string
  default     = "YOUR_PROJECT_NUMBER"
}

variable "region" {
  description = "La région Google Cloud utilisée pour tous les services"
  type        = string
  default     = "europe-west1"
}

variable "chapter_limit" {
  description = "Nombre de chapitres à scraper (0 = tous)"
  type        = string
  default     = "3"
}

variable "image_tag" {
  description = "Tag Docker des images (hash Git ou 'latest')"
  type        = string
  # IMPORTANT: Cette valeur doit correspondre au tag ACTUELLEMENT déployé en production
  # pour éviter les rollbacks involontaires lors d'un terraform plan/apply.
  #
  # À METTRE À JOUR après chaque déploiement :
  # - Utilisez le SHA court du commit déployé (ex: "f10b3f4")
  # - JAMAIS "latest" : c'est un anti-pattern qui ne garantit pas la reproductibilité
  # - Le script deploy.sh override automatiquement cette valeur via -var="image_tag=${TAG}"
  #
  # Trouvez le tag actuellement déployé via :
  #   gcloud run services describe onepiece-dashboard --region=europe-west1 --format="value(spec.template.spec.containers[0].image)"
  default     = "f10b3f4"  # Tag actuellement en production (fix CI/CD billing_account_id)
}

variable "billing_account_id" {
  description = "ID du compte de facturation Google Cloud (format: 012345-6789AB-CDEF01)"
  type        = string
  # Pas de default : cette valeur ne doit jamais être commitée dans Git
  # Définissez-la dans terraform/terraform.tfvars (voir terraform.tfvars.example)
  # Trouvez votre Billing Account ID :
  # - Console: https://console.cloud.google.com/billing
  # - CLI: gcloud billing accounts list
}

variable "monthly_budget_amount" {
  description = "Montant du budget mensuel en EUR (ou USD selon votre devise)"
  type        = string
  default     = "50"  # 50 EUR par défaut - ajustez selon vos besoins
}