# Backend GCS pour stocker le state Terraform de manière sécurisée
# Le bucket YOUR_TFSTATE_BUCKET a été créé avec versioning activé
# pour permettre la récupération en cas d'erreur.

terraform {
  backend "gcs" {
    bucket = "YOUR_TFSTATE_BUCKET"
    prefix = "terraform/state"
  }
}
