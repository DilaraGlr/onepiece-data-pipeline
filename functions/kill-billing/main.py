import base64
import json
import os
from typing import Any

from googleapiclient import discovery


def stop_billing(cloud_event: Any, context: Any = None) -> None:
    print(f"DEBUG - CloudEvent reçu (type: {type(cloud_event)})")
    print(f"DEBUG - CloudEvent content: {cloud_event}")

    pubsub_message = base64.b64decode(cloud_event["data"])

    print(f"DEBUG - Message décodé: {pubsub_message}")

    budget_notification = json.loads(pubsub_message)

    print(f"Budget notification reçue: {json.dumps(budget_notification, indent=2)}")

    cost_amount = budget_notification.get("costAmount", 0)
    budget_amount = budget_notification.get("budgetAmount", 0)

    if budget_amount == 0:
        print("Budget amount est 0, impossible de calculer le ratio. Abandon.")
        return

    cost_ratio = cost_amount / budget_amount
    print(f"Dépense actuelle: {cost_amount} / Budget: {budget_amount}")
    print(f"Ratio: {cost_ratio:.2%}")

    if cost_ratio < 1.0:
        print(f"Budget OK ({cost_ratio:.2%}). Aucune action nécessaire.")
        return

    print("ALERTE: Budget atteint à 100% ou plus!")
    print("Détachement de la facturation du projet...")

    project_id = os.environ.get("GCP_PROJECT")
    if not project_id:
        print("Erreur: GCP_PROJECT non défini dans l'environnement")
        return

    project_name = f"projects/{project_id}"

    try:
        billing = discovery.build(
            "cloudbilling",
            "v1",
            cache_discovery=False,
        )

        billing.projects().updateBillingInfo(
            name=project_name,
            body={"billingAccountName": ""},
        ).execute()

        print(f"Facturation détachée avec succès pour {project_name}")
        print("TOUTES les ressources Cloud sont maintenant arrêtées")
        print("Pour réactiver: GCP Console > Billing > Réattacher le compte")

    except Exception as e:
        print(f"Erreur lors du détachement de la facturation: {e}")
        raise
