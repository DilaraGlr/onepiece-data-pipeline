variable "project_id" {
  description = "L'identifiant du projet Google Cloud"
  type        = string
  default     = "onepiece-pipeline"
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
  default     = "0"
}

variable "image_tag" {
  description = "Tag Docker des images (hash Git ou 'latest')"
  type        = string
  default     = "latest"
}