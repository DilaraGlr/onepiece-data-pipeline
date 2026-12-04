variable "project_id" {
  description = "L'identifiant du projet Google Cloud"
  type        = string
}

variable "images_bucket_name" {
  description = "Nom du bucket GCS des images et des fichiers de statut"
  type        = string
}

variable "tf_state_bucket" {
  description = "Nom du bucket GCS du state Terraform (transmis au trigger Cloud Build)"
  type        = string
}

variable "source_url" {
  description = "URL de base du site source scrapé (jamais commitée)"
  type        = string
}

variable "enable_budget" {
  description = "Créer le budget de facturation (nécessite des droits sur le compte de facturation)"
  type        = bool
  default     = false
}

variable "region" {
  description = "La région Google Cloud utilisée pour tous les services"
  type        = string
  default     = "europe-west1"
}

variable "chapter_limit" {
  description = "Nombre de chapitres à scraper (0 = tous)"
  type        = string
  default     = "0"
}

variable "image_tag" {
  description = "Tag Docker des images (hash Git ou 'latest')"
  type        = string
  default     = "083eab3"
}

variable "billing_account_id" {
  description = "ID du compte de facturation Google Cloud (format: 012345-6789AB-CDEF01)"
  type        = string
}

variable "monthly_budget_amount" {
  description = "Montant du budget mensuel en EUR (ou USD selon votre devise)"
  type        = string
  default     = "50"
}
