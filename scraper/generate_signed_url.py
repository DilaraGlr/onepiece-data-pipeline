import os
import sys
from datetime import datetime, timedelta, timezone

import google.auth
from google.auth import impersonated_credentials
from google.cloud import storage

PROJECT_ID = os.environ["PROJECT_ID"]
BUCKET_NAME = os.environ["BUCKET_NAME"]


def generate_signed_url(gcs_path: str, expiration_minutes: int = 15) -> str:
    service_account_email = os.environ["SIGNING_SERVICE_ACCOUNT"]

    source_credentials, _ = google.auth.default()

    target_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
    credentials = impersonated_credentials.Credentials(
        source_credentials=source_credentials,
        target_principal=service_account_email,
        target_scopes=target_scopes,
    )

    storage_client = storage.Client(project=PROJECT_ID, credentials=credentials)
    bucket = storage_client.bucket(BUCKET_NAME)
    blob = bucket.blob(gcs_path)

    if not blob.exists():
        raise FileNotFoundError(
            f"L'objet '{gcs_path}' n'existe pas dans le bucket '{BUCKET_NAME}'"
        )

    url = blob.generate_signed_url(
        version="v4",
        expiration=timedelta(minutes=expiration_minutes),
        method="GET",
        service_account_email=service_account_email,
    )

    return url


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: python generate_signed_url.py <gcs_path> [expiration_minutes]")
        print("")
        print("Arguments:")
        print("  gcs_path             Chemin de l'objet dans le bucket (ex: chapitre-1/page-001.jpg)")
        print("  expiration_minutes   Durée de validité en minutes (défaut: 15)")
        print("")
        print("Exemples:")
        print("  python generate_signed_url.py chapitre-1/page-001.jpg")
        print("  python generate_signed_url.py chapitre-1/page-001.jpg 60")
        sys.exit(1)

    gcs_path = sys.argv[1]
    expiration_minutes = int(sys.argv[2]) if len(sys.argv) > 2 else 15

    try:
        print(f"Génération d'une Signed URL pour : {gcs_path}")
        print(f"Expiration : {expiration_minutes} minutes")
        print("")

        url = generate_signed_url(gcs_path, expiration_minutes)

        expiration_time = datetime.now(timezone.utc) + timedelta(minutes=expiration_minutes)

        print("URL signée générée avec succès :")
        print("")
        print(url)
        print("")
        print(f"Expire le : {expiration_time.strftime('%Y-%m-%d %H:%M:%S UTC')}")
        print(f"Temps restant : {expiration_minutes} minutes")
        print("")
        print("Cette URL permet de télécharger l'image sans compte GCP.")
        print("Elle expirera automatiquement après la durée spécifiée.")

    except FileNotFoundError as e:
        print(f"Erreur : {e}")
        sys.exit(1)
    except Exception as e:
        print(f"Erreur lors de la génération de l'URL : {e}")
        sys.exit(1)
